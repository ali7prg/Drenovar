"""A two-handed stance for the re-rigged crossbowman (numpy only, edits the model's .bin in place).

Build 1028, QA №11: rerig.py's off-hand lock follows the OLD model — it holds the new off hand on the
weapon only in the frames where the old one was on it (the aimed part of Attack). The old crossbowman
carried the bow in one hand at the hip in Idle, so the new one stood with the left palm turned up over the
stock (7 cm from its surface, the wrist 27 cm from its grip), on the recruit card and as the guard stance
of a fight. In that carry the grip is out of the arm's reach (0.76 m from the shoulder, the arm is 0.49 m),
so the hand cannot simply be put on it: the stance itself becomes the ready stance of the Attack clip —
the frame where both hands have the bow in front of the body on its way up to the aim.

* ready pose = the arms (clavicle … fingers, both sides) of `--from <clip>:<time>`, the off hand solved
  onto its grip of the modelled two-handed pose (two-bone IK; the grip = the off wrist in the weapon hand's
  frame in the bind pose). Both arms hang off the same spine joint, so the hold stays exact on any torso.
* `--stance` clips (Idle): the arms hold the ready pose for the whole clip; the body keeps its own motion.
* `--from` clip (Attack): it starts and ends in the ready pose (held up to the frame it was taken from,
  blended back into it over the last BLEND_S after the aim comes down).
* `--ends` clips (Crossbow_Reload, Hit): they start and end in the stance; the arms leave the ready pose
  and come back to it over BLEND_S.

    python3 offhand.py <model.gltf> --side L --holder wrist.R --from Attack:0.2333 --stance Idle --ends Crossbow_Reload,Hit [--write]
"""
import sys
import numpy as np
from gltfio import Gltf, quat_to_mat, mat_to_quat

BLEND_S = 0.25
BLEND_LONG_S = 0.4


def unit(v):
    return v / max(np.linalg.norm(v), 1e-12)


def axis_angle(axis, angle):
    x, y, z = unit(axis)
    c, s = np.cos(angle), np.sin(angle)
    return np.array([[c + x * x * (1 - c), x * y * (1 - c) - z * s, x * z * (1 - c) + y * s],
                     [y * x * (1 - c) + z * s, c + y * y * (1 - c), y * z * (1 - c) - x * s],
                     [z * x * (1 - c) - y * s, z * y * (1 - c) + x * s, c + z * z * (1 - c)]])


def rot_between(a, b):
    a, b = unit(a), unit(b)
    axis = np.cross(a, b)
    n = np.linalg.norm(axis)
    if n < 1e-9:
        return np.eye(3)
    return axis_angle(axis / n, np.arctan2(n, float(a @ b)))


def slerp(q0, q1, w):
    if q0 @ q1 < 0:
        q1 = -q1
    d = np.clip(q0 @ q1, -1, 1)
    if d > 0.9995:
        q = q0 + (q1 - q0) * w
        return q / np.linalg.norm(q)
    th = np.arccos(d)
    return (np.sin((1 - w) * th) * q0 + np.sin(w * th) * q1) / np.sin(th)


class Rig:
    def __init__(self, gl):
        self.gl = gl
        g = gl.g
        self.names = [n.get("name", "") for n in g["nodes"]]
        self.index = {n: i for i, n in enumerate(self.names)}
        self.parent = {}
        for i, n in enumerate(g["nodes"]):
            for c in n.get("children", []):
                self.parent[c] = i
        self.rest = [(np.array(n.get("translation", [0, 0, 0]), float), np.array(n.get("rotation", [0, 0, 0, 1]), float),
                      np.array(n.get("scale", [1, 1, 1]), float)) for n in g["nodes"]]

    def clip(self, name):
        for a in self.gl.g["animations"]:
            if a.get("name") == name:
                return a
        return None

    def tracks(self, anim):
        out = {}
        for ch in anim["channels"]:
            s = anim["samplers"][ch["sampler"]]
            out[(ch["target"]["node"], ch["target"]["path"])] = s
        return out

    def sample(self, sampler, t, rot):
        times = self.gl.acc(sampler["input"]); vals = self.gl.acc(sampler["output"])
        if t <= times[0]: return np.array(vals[0], float)
        if t >= times[-1]: return np.array(vals[-1], float)
        i = int(np.searchsorted(times, t)); w = (t - times[i - 1]) / (times[i] - times[i - 1])
        if rot:
            return slerp(np.array(vals[i - 1], float), np.array(vals[i], float), w)
        return np.array(vals[i - 1], float) * (1 - w) + np.array(vals[i], float) * w

    def local(self, tracks, t):
        loc = []
        for i, (T, R, S) in enumerate(self.rest):
            if (i, "translation") in tracks: T = self.sample(tracks[(i, "translation")], t, False)
            if (i, "rotation") in tracks: R = self.sample(tracks[(i, "rotation")], t, True)
            if (i, "scale") in tracks: S = self.sample(tracks[(i, "scale")], t, False)
            loc.append([T, R, S])
        return loc

    def world(self, loc, i, cache):
        if i in cache: return cache[i]
        T, R, S = loc[i]
        m = np.eye(4); m[:3, :3] = quat_to_mat(R) * S[None, :]; m[:3, 3] = T
        if i in self.parent:
            m = self.world(loc, self.parent[i], cache) @ m
        cache[i] = m
        return m

    def rot_of(self, m):
        r = m[:3, :3].copy()
        for c in range(3): r[:, c] = unit(r[:, c])
        return r


def solve(rig, loc, up, el, wr, target, w):
    """Two-bone IK of the chain up -> el -> wr toward `target` (4x4, world), blended by w; returns the three local rotations."""
    def fk():
        cache = {}
        return [rig.world(loc, b, cache) for b in (up, el, wr)], cache
    (Wu, We, Ww), cache = fk()
    A, B, C = Wu[:3, 3], We[:3, 3], Ww[:3, 3]
    goal = C + w * (target[:3, 3] - C)
    a, b = np.linalg.norm(B - A), np.linalg.norm(C - B)
    dist = np.clip(np.linalg.norm(goal - A), abs(a - b) + 1e-4, a + b - 1e-4)
    n = np.cross(B - A, C - B)
    if np.linalg.norm(n) < 1e-6: n = np.cross(B - A, [0, 0, 1])
    n = unit(n)
    cur = np.arccos(np.clip(unit(A - B) @ unit(C - B), -1, 1))
    want = np.arccos(np.clip((a * a + b * b - dist * dist) / (2 * a * b), -1, 1))
    Pe = rig.rot_of(rig.world(loc, rig.parent[el], cache))
    loc[el][1] = mat_to_quat(Pe.T @ axis_angle(n, -(want - cur)) @ rig.rot_of(We))
    (Wu, We, Ww), cache = fk()
    Pu = rig.rot_of(rig.world(loc, rig.parent[up], cache))
    loc[up][1] = mat_to_quat(Pu.T @ rot_between(Ww[:3, 3] - A, goal - A) @ rig.rot_of(Wu))
    (Wu, We, Ww), cache = fk()
    Pw = rig.rot_of(rig.world(loc, rig.parent[wr], cache))
    grip = mat_to_quat(Pw.T @ rig.rot_of(target))
    loc[wr][1] = slerp(np.array(loc[wr][1], float), grip, w)
    return loc[up][1], loc[el][1], loc[wr][1]


ARM_PARTS = ("clavicle.", "shoulder01.", "upperarm01.", "upperarm02.", "lowerarm01.", "lowerarm02.", "wrist.", "finger")


def ready_stance(path, side, holder, source, stance, ends, write):
    gl = Gltf(path)
    g = gl.g
    blob = bytearray(gl.blob)
    rig = Rig(gl)
    skin = g["skins"][0]
    joints = [rig.names[j] for j in skin["joints"]]
    ibm = gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
    bind = {n: np.linalg.inv(ibm[k]) for k, n in enumerate(joints)}
    off = "wrist." + side
    rel = np.linalg.inv(bind[holder]) @ bind[off]         # the modelled grip: off wrist in the weapon hand's frame
    up, el, wr, hold = rig.index["upperarm01." + side], rig.index["lowerarm01." + side], rig.index[off], rig.index[holder]
    arms = [i for i, n in enumerate(rig.names) if n.endswith((".L", ".R")) and n.startswith(ARM_PARTS)]
    clip_name, at = source.split(":")
    at = float(at)
    src_tracks = rig.tracks(rig.clip(clip_name))
    loc = rig.local(src_tracks, at)
    cache = {}
    target = rig.world(loc, hold, cache) @ rel
    before = np.linalg.norm(rig.world(loc, wr, cache)[:3, 3] - target[:3, 3])
    solve(rig, loc, up, el, wr, target, 1.0)
    after = np.linalg.norm(rig.world(loc, wr, {})[:3, 3] - (rig.world(loc, hold, {}) @ rel)[:3, 3])
    ready = {i: np.array(loc[i][1], float) for i in arms}
    print("%s ready pose from %s at %.3f s: off wrist %.1f cm from its grip -> %.2f cm; weapon hand %.2f m up" % (
        path.split("/")[-1], clip_name, at, before * 100, after * 100, rig.world(loc, hold, {})[1, 3]))
    assert after < 0.005, "the grip is out of reach in the ready pose"

    def rewrite(name, weight):
        """weight(t, length) -> share of the ready pose (1 = ready, 0 = the clip's own arms)."""
        anim = rig.clip(name)
        if anim is None:
            print("no clip", name); return
        tracks = rig.tracks(anim)
        changed = 0
        for i in arms:
            sampler = tracks.get((i, "rotation"))
            if sampler is None:
                continue
            times = gl.acc(sampler["input"]); vals = np.array(gl.acc(sampler["output"]), float)
            length = float(times[-1])
            out = []
            for k, t in enumerate(times):
                w = float(np.clip(weight(float(t), length), 0.0, 1.0))
                q = slerp(vals[k] / np.linalg.norm(vals[k]), ready[i], w) if w > 0.0 else vals[k]
                if out and out[-1] @ q < 0: q = -q
                out.append(q)
            if write:
                acc = g["accessors"][sampler["output"]]
                view = g["bufferViews"][acc["bufferView"]]
                assert acc["componentType"] == 5126 and acc["type"] == "VEC4" and not view.get("byteStride")
                start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
                data = np.array(out, dtype="<f4")
                blob[start: start + data.nbytes] = data.tobytes()
            changed += 1
        print("%s %s: %d arm tracks" % (path.split("/")[-1], name, changed))

    def ease(x):
        x = float(np.clip(x, 0.0, 1.0))
        return x * x * (3 - 2 * x)

    for name in stance:
        rewrite(name, lambda t, length: 1.0)
    # The source clip: ready up to the frame the pose was taken from, its own motion through the aim,
    # ready again from the mirrored frame at its end.
    rewrite(clip_name, lambda t, length: max(1.0 - ease((t - at) / 0.067), ease((t - (length - at - 0.067)) / 0.067)))
    for name in ends:
        # (a quarter of a second, a little longer for a long clip: the reload lowers the bow from the chest)
        span = float(gl.acc(rig.tracks(rig.clip(name))[(wr, "rotation")]["input"])[-1])
        blend = min(BLEND_S if span < 1.5 else BLEND_LONG_S, 0.3 * span)
        rewrite(name, lambda t, length, blend=blend: max(1.0 - ease(t / blend), ease((t - (length - blend)) / blend)))
    if write:
        import os
        open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


if __name__ == "__main__":
    args = sys.argv[1:]
    def opt(flag, default=""):
        return args[args.index(flag) + 1] if flag in args else default
    for model in [a for a in args if a.endswith(".gltf")]:
        ready_stance(model, opt("--side", "L"), opt("--holder", "wrist.R"), opt("--from", "Attack:0.2333"),
            [c for c in opt("--stance", "Idle").split(",") if c], [c for c in opt("--ends").split(",") if c], "--write" in args)
