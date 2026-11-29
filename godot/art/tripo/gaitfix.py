"""Weight transfer between the paws: planted feet for the Tripo creatures' clips (numpy only, edits the .bin).

Build 1030 QA: Велькор, Тенерис and Камнеклык walked with paws 14-43 cm under the floor while another paw hung
in the air. `rerig.py` retargets the old clips as deltas from the old rig's first idle frame (`retarget: delta`,
`delta_ref_clip`), and that frame stands staggered (Velkor's right hind paw 0.8 m ahead of the left): every
leg of every clip carries its own offset, the hind legs a scaled one (`delta_scale`). Nothing holds a paw on
the ground.

This pass rebuilds the four leg chains (UpperLeg, LowerLeg, Foot, Toe) of each standing clip:

* the paw path is the old rig's (`.orig/<species>_runtime.gltf`, its foot_check-clean clips) moved onto the new
  legs: walking clips about the symmetric bind stance, standing clips about the old idle stance, so frame 0 of
  idle stays the model as modelled;
* stance phases come from the old paw (low and still in the world frame of the controller: speed_mps for the
  loops, the manifest's forward/side/yaw curves for charge, pounce, dodge and turns); while a paw carries
  weight it is held at one world point and its toe stays flat, the metatarsus keeps the old roll (heel up
  before lift-off);
* the swing keeps the old arc (lift, reach, timing), re-anchored between the new footfalls;
* hip/shoulder to ankle by two-bone IK in the leg's own bending plane, the metatarsus tilted further about
  the toe only when the ankle is out of reach;
* then the skinned paw itself (both LODs) is measured: a planted paw is lowered or raised until its sole
  touches y = 0, a swinging paw is kept above it.

The body (pelvis, spine, neck, tail, girdles) keeps its clip. Clip lengths, events and server timing are
untouched; speed_mps stays the clip's own (the planted paws travel exactly at it).

  python3 -I gaitfix.py <new.gltf> <old.gltf> <clip_manifest.json> [--clips walk,run,...] [--write] [--report out.json]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import quat_to_mat, mat_to_quat  # noqa: E402
from gaitcheck import Rig  # noqa: E402

SIDES = ["Front_L", "Front_R", "Hind_L", "Hind_R"]
LOOPED_REF = "rest"       # cycles step about the symmetric bind stance
STAND_REF = "idle0"       # clips that start and end standing keep the modelled stance
SKIP = {"death", "rest"}  # lying clips: rerig.py ground_clips / unsplay


def unit(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def axis_angle(axis, ang):
    axis = unit(np.asarray(axis, float))
    x, y, z = axis
    c, s = np.cos(ang), np.sin(ang)
    C = 1 - c
    return np.array([[c + x * x * C, x * y * C - z * s, x * z * C + y * s],
                     [y * x * C + z * s, c + y * y * C, y * z * C - x * s],
                     [z * x * C - y * s, z * y * C + x * s, c + z * z * C]])


def rot_between(a, b):
    a, b = unit(a), unit(b)
    v = np.cross(a, b)
    c = float(np.clip(a @ b, -1, 1))
    if np.linalg.norm(v) < 1e-9:
        if c > 0:
            return np.eye(3)
        perp = unit(np.cross(a, [1, 0, 0] if abs(a[0]) < 0.9 else [0, 1, 0]))
        return axis_angle(perp, np.pi)
    return axis_angle(v, np.arctan2(np.linalg.norm(v), c))


def yaw_mat(a):
    c, s = np.cos(a), np.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def smooth(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


class Controller:
    """World placement of the model frame along a clip (what landscape/actor code does with the manifest)."""

    def __init__(self, row, loop):
        self.speed = float(row.get("speed_mps", 0.0))
        m = row.get("motion", {})
        self.fps = float(row.get("fps", 30.0))
        self.fwd = np.array(m.get("forward_m", []), float)
        self.side = np.array(m.get("side_m", []), float)
        self.yaw_c = np.array(m.get("yaw", []), float)
        self.loop = loop
        self.length = float(row.get("length_s", 1.0))

    def _curve(self, c, t):
        if len(c) == 0:
            return 0.0
        f = np.clip(t * self.fps, 0, len(c) - 1)
        i = int(np.floor(f))
        j = min(i + 1, len(c) - 1)
        return float(c[i] + (c[j] - c[i]) * (f - i))

    def yaw(self, t):
        return self._curve(self.yaw_c, t)

    def origin(self, t):
        # forward along the model's +X turned by the yaw, side along the model's left (-Z)
        f = self.speed * t + self._curve(self.fwd, t)
        s = self._curve(self.side, t)
        return np.array([f, 0.0, -s])

    def to_world(self, t, p):
        return self.origin(t) + yaw_mat(self.yaw(t)) @ p

    def to_model(self, t, P):
        return yaw_mat(-self.yaw(t)) @ (P - self.origin(t))


class Fixer:
    def __init__(self, new_path, old_path, man_path):
        self.new = Rig(new_path)
        self.old = Rig(old_path)
        self.man = json.load(open(man_path))
        sk = self.new.sk
        self.chains = {}
        for side in SIDES:
            names = ["UpperLeg_" + side, "LowerLeg_" + side, "Foot_" + side, "Toe_" + side]
            if all(n in sk.index for n in names) and all(n in self.old.sk.index for n in names):
                self.chains[side] = [sk.index[n] for n in names]
        # vertices of each paw (and its lower leg) on every mesh, for the contact measurement
        self.leg_verts = []
        for m in self.new.meshes:
            d = {}
            for side, ch in self.chains.items():
                bones = list(ch)
                # digits/claws hanging off the paw (Dragor-like rigs) count with it
                for i, n in enumerate(sk.names):
                    if side in n and i not in bones and ("Digit" in n or "Claw" in n):
                        bones.append(i)
                d[side] = np.nonzero(np.isin(m["dom"], bones[1:]))[0]
            self.leg_verts.append(d)
        a0 = self.old.anims["idle"]
        T, R = self.old.local(a0, 0.0)
        self.old_idle0 = self.old.sk.fk(T, R)
        self.old_rest = self.old.sk.world
        self.new_rest = sk.world

    # ------------------------------------------------------------------ old paw paths
    def old_frames(self, clip, times):
        a = self.old.anims[clip]
        return [self.old.sk.fk(*self.old.local(a, t)) for t in times]

    def offsets(self, ref):
        """Model-space shift old -> new paw (toe joint) per leg, and the reference world rotations."""
        out = {}
        Wref = self.old_rest if ref == LOOPED_REF else self.old_idle0
        for side, ch in self.chains.items():
            to = ch[3]
            d = self.new_rest[to][:3, 3] - Wref[to][:3, 3]
            out[side] = d
        if ref == LOOPED_REF:
            # left/right mirror images (the bind stances are symmetric; keep the result symmetric)
            for pair in (("Front_L", "Front_R"), ("Hind_L", "Hind_R")):
                if all(p in out for p in pair):
                    l, r = out[pair[0]], out[pair[1]]
                    m = (l + r * np.array([1, 1, -1])) / 2
                    out[pair[0]] = m
                    out[pair[1]] = m * np.array([1, 1, -1])
        return out, Wref

    # ------------------------------------------------------------------ the pass for one clip
    def fix_clip(self, clip, verbose=True):
        new, old, sk = self.new, self.old, self.new.sk
        a = new.anims[clip]
        row = self.man["clips"][clip]
        loop = bool(row.get("loop", False))
        times = new.times(a)
        n = len(times)
        L = float(times[-1])
        ctl = Controller(row, loop)
        ref = LOOPED_REF if loop and ctl.speed > 0 else STAND_REF
        off, Wref = self.offsets(ref)
        # body pose of the new clip; leg chains to be replaced
        TR = [new.local(a, t) for t in times]
        Wo = self.old_frames(clip, times)
        out_R = [r.copy() for _, r in TR]
        report = {"clip": clip, "ref": ref, "legs": {}}
        # tile loops so a stance across the seam is one interval
        reps = 3 if loop else 1
        for side, ch in self.chains.items():
            up, lo, ft, to = ch
            # old paw path in the controller's world frame, moved onto the new leg
            P = []
            for k in range(reps * (n - 1) + 1 if loop else n):
                rep, j = divmod(k, n - 1) if loop else (0, k)
                if loop and j == 0 and k > 0 and rep > 0:
                    pass
                t = times[j] + (rep - 1) * L if loop else times[j]
                p = Wo[j][to][:3, 3] + off[side]
                P.append(ctl.to_world(t, p) if not loop else ctl.to_world(times[j], p) + np.array([ctl.speed * (rep - 1) * L, 0, 0]))
            P = np.array(P)
            tt = np.array([times[k % (n - 1)] + (k // (n - 1) - 1) * L for k in range(len(P))]) if loop else times.copy()
            # stance: low and (nearly) still in the world frame
            y = P[:, 1]
            low = np.percentile(y, 5)
            dt = np.gradient(tt)
            v = np.linalg.norm(np.gradient(P[:, [0, 2]], axis=0), axis=1) / np.maximum(dt, 1e-6)
            vlim = max(0.45, 0.22 * ctl.speed)
            stance = (y < low + 0.03) & (v < vlim)
            # close one-frame gaps, drop one-frame stances
            for i in range(1, len(stance) - 1):
                if not stance[i] and stance[i - 1] and stance[i + 1]:
                    stance[i] = True
            for i in range(1, len(stance) - 1):
                if stance[i] and not stance[i - 1] and not stance[i + 1]:
                    stance[i] = False
            # intervals
            ivs = []
            i = 0
            while i < len(stance):
                if stance[i]:
                    j = i
                    while j + 1 < len(stance) and stance[j + 1]:
                        j += 1
                    ivs.append((i, j))
                    i = j + 1
                else:
                    i += 1
            target = P.copy()
            anchors = []
            for (i, j) in ivs:
                anchor = P[i:j + 1].mean(0)
                anchor[1] = self.new_rest[to][1, 3]  # the toe joint's height when the paw stands flat
                target[i:j + 1] = anchor
                anchors.append((i, j, anchor))
            # swing between footfalls: the old arc, its ends moved onto the anchors
            for (i0, j0, a0), (i1, j1, a1) in zip(anchors, anchors[1:]):
                if i1 - j0 < 2:
                    continue
                e0 = a0 - P[j0]
                e1 = a1 - P[i1]
                for k in range(j0 + 1, i1):
                    s = smooth((k - j0) / (i1 - j0))
                    target[k] = P[k] + e0 * (1 - s) + e1 * s
            # before the first / after the last footfall (non-loop clips): carry the nearest correction
            if anchors:
                i0, j0, a0 = anchors[0]
                target[:i0] = P[:i0] + (a0 - P[i0])
                i1, j1, a1 = anchors[-1]
                target[j1 + 1:] = P[j1 + 1:] + (a1 - P[j1])
            planted = np.zeros(len(P), bool)
            for (i, j, _) in anchors:
                planted[i:j + 1] = True
            # back to the clip's own frames, model space
            if loop:
                sel = list(range(n - 1, 2 * (n - 1) + 1))
            else:
                sel = list(range(n))
            tgt = np.array([ctl.to_model(times[q], target[k] - (np.array([ctl.speed * L, 0, 0]) if loop else 0)) for q, k in enumerate(sel)])
            pl = planted[sel]
            # orientation of the paw: old world rotation delta onto the new rest; frozen (in the world) while planted
            Gw = []
            Fw = []
            for q in range(n):
                Do = Wo[q][to][:3, :3] @ Wref[to][:3, :3].T
                Df = Wo[q][ft][:3, :3] @ Wref[ft][:3, :3].T
                Gw.append(Do @ self.new_rest[to][:3, :3])
                Fw.append(Df @ self.new_rest[ft][:3, :3])
            Gw, Fw = np.array(Gw), np.array(Fw)
            # planted toe: flat as modelled, turned with the controller yaw at its footfall
            for (i, j, _) in anchors:
                ks = [q for q, k in enumerate(sel) if i <= k <= j]
                if not ks:
                    continue
                for q in ks:
                    # world-fixed flat toe: the rest toe turned by the yaw of the footfall, seen from this frame
                    t_mid = times[ks[len(ks) // 2]]
                    Gw[q] = yaw_mat(ctl.yaw(t_mid) - ctl.yaw(times[q])) @ self.new_rest[to][:3, :3]
            report["legs"][side] = {"stances": len(anchors), "planted_frames": int(pl.sum())}
            self._targets = getattr(self, "_targets", {})
            self._targets[(clip, side)] = (tgt, pl, Gw, Fw)
        # ---------------------------------------------------------- solve, measure, correct
        dy = {side: np.zeros(n) for side in self.chains}
        for it in range(4):
            for q in range(n):
                T = TR[q][0]
                R = TR[q][1].copy()
                for side, ch in self.chains.items():
                    tgt, pl, Gw, Fw = self._targets[(clip, side)]
                    goal = tgt[q] + np.array([0, dy[side][q], 0])
                    R = self.solve_leg(T, R, ch, goal, Fw[q], Gw[q])
                out_R[q] = R
            # measure the skinned paws
            worst = {}
            for side in self.chains:
                tgt, pl, Gw, Fw = self._targets[(clip, side)]
                low = self.paw_low(TR, out_R, side)
                corr = np.zeros(n)
                for q in range(n):
                    if pl[q]:
                        corr[q] = -low[q] + 0.002
                    elif low[q] < 0.004:
                        corr[q] = 0.004 - low[q]
                # planted runs share one correction (the paw must not slide vertically either)
                q = 0
                while q < n:
                    if pl[q]:
                        r = q
                        while r + 1 < n and pl[r + 1]:
                            r += 1
                        corr[q:r + 1] = np.max(corr[q:r + 1]) if np.max(corr[q:r + 1]) > 0 else np.mean(corr[q:r + 1])
                        q = r + 1
                    else:
                        q += 1
                # swing frames next to a planted run take its correction, fading out
                c2 = corr.copy()
                for q in range(n):
                    if not pl[q]:
                        prev = next((r for r in range(q, -1, -1) if pl[r]), None)
                        nxt = next((r for r in range(q, n) if pl[r]), None)
                        a_ = corr[prev] if prev is not None else 0.0
                        b_ = corr[nxt] if nxt is not None else 0.0
                        if prev is not None and nxt is not None:
                            s = (q - prev) / max(nxt - prev, 1)
                            base = a_ * (1 - s) + b_ * s
                        else:
                            base = a_ if prev is not None else b_
                        c2[q] = max(base, base + corr[q]) if corr[q] > 0 else base
                dy[side] += c2
                worst[side] = float(low.min())
            if verbose:
                print("  %s iter %d lowest paw %s" % (clip, it, " ".join("%s %+.3f" % (s[:1] + s[-1], v) for s, v in worst.items())))
        if loop:
            out_R[-1] = out_R[0].copy()
        self.result = getattr(self, "result", {})
        self.result[clip] = out_R
        return report

    def solve_leg(self, T, R, ch, toe_goal, Fw, Gw):
        sk = self.new.sk
        up, lo, ft, to = ch
        R = R.copy()
        # start the chain from the old rotations moved onto the new rest (keeps the knee's bending plane)
        W = sk.fk(T, R)
        hip = W[up][:3, 3]
        t_toe = sk.t[to]
        ankle = toe_goal - Fw @ t_toe
        a = np.linalg.norm(sk.t[lo])
        b = np.linalg.norm(sk.t[ft])
        reach = (a + b) * 0.995
        d = ankle - hip
        if np.linalg.norm(d) > reach:
            # tilt the metatarsus about the toe towards the hip until the ankle is in reach
            arm = ankle - toe_goal
            lo_ang, hi_ang = 0.0, np.pi * 0.6
            axis = unit(np.cross(arm, hip - toe_goal))
            for _ in range(30):
                mid = (lo_ang + hi_ang) / 2
                an = toe_goal + axis_angle(axis, mid) @ arm
                if np.linalg.norm(an - hip) > reach:
                    lo_ang = mid
                else:
                    hi_ang = mid
            Rt = axis_angle(axis, hi_ang)
            ankle = toe_goal + Rt @ arm
            Fw = Rt @ Fw
        # knee: bend so |ankle - hip| is met, in the plane of the current leg
        A, B, C = W[up][:3, 3], W[lo][:3, 3], W[ft][:3, 3]
        dist = np.clip(np.linalg.norm(ankle - A), abs(a - b) + 1e-4, a + b - 1e-4)
        nrm = np.cross(B - A, C - B)
        if np.linalg.norm(nrm) < 1e-6:
            nrm = np.cross(B - A, [0, 0, 1])
        nrm = unit(nrm)
        cur = np.arccos(np.clip(np.dot(unit(A - B), unit(C - B)), -1, 1))
        want = np.arccos(np.clip((a * a + b * b - dist * dist) / (2 * a * b), -1, 1))
        dR = axis_angle(nrm, -(want - cur))
        R[lo] = mat_to_quat(W[sk.parent[lo]][:3, :3].T @ dR @ W[lo][:3, :3])
        W = sk.fk(T, R)
        dR2 = rot_between(W[ft][:3, 3] - A, ankle - A)
        R[up] = mat_to_quat(W[sk.parent[up]][:3, :3].T @ dR2 @ W[up][:3, :3])
        W = sk.fk(T, R)
        # metatarsus: aim the foot so the toe joint lands on the goal, rolling as the old foot did
        cur_dir = Fw @ t_toe
        Fw2 = rot_between(cur_dir, toe_goal - W[ft][:3, 3]) @ Fw
        R[ft] = mat_to_quat(W[sk.parent[ft]][:3, :3].T @ Fw2)
        W = sk.fk(T, R)
        R[to] = mat_to_quat(W[ft][:3, :3].T @ Gw)
        return R

    def paw_low(self, TR, out_R, side):
        new = self.new
        n = len(TR)
        low = np.zeros(n)
        for q in range(n):
            W = new.sk.fk(TR[q][0], out_R[q])
            M = W @ new.ibm
            best = 1e9
            for mi, m in enumerate(new.meshes):
                idx = self.leg_verts[mi][side]
                if len(idx) == 0:
                    continue
                V = m["V"][idx]
                Ph = np.concatenate([V, np.ones((len(V), 1))], 1)
                acc = np.zeros((len(V), 3))
                for k in range(4):
                    acc += m["W"][idx, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][idx, k]], Ph)[:, :3]
                best = min(best, float(acc[:, 1].min()))
            low[q] = best
        return low

    # ------------------------------------------------------------------ write back
    def write(self, path):
        gl = self.new.gl
        g = gl.g
        blob = bytearray(gl.blob)
        sk = self.new.sk
        node_of = {i: nd for i, nd in enumerate(sk.joint_nodes)}
        for clip, out_R in self.result.items():
            a = self.new.anims[clip]
            times = self.new.times(a)
            bones = sorted({b for ch in self.chains.values() for b in ch})
            any_in = None
            for ch_ in a["channels"]:
                s = a["samplers"][ch_["sampler"]]
                if len(gl.acc(s["input"])) == len(times):
                    any_in = s["input"]
                    break
            for b in bones:
                q = np.array([out_R[k][b] for k in range(len(times))], np.float64)
                for k in range(1, len(q)):
                    if q[k] @ q[k - 1] < 0:
                        q[k] = -q[k]
                q = (q / np.linalg.norm(q, axis=1, keepdims=True)).astype(np.float32)
                chan = next((c for c in a["channels"] if c["target"]["node"] == node_of[b] and c["target"]["path"] == "rotation"), None)
                if chan is not None:
                    s = a["samplers"][chan["sampler"]]
                    acc = g["accessors"][s["output"]]
                    if acc["count"] == len(q) and len(gl.acc(s["input"])) == len(times):
                        bv = g["bufferViews"][acc["bufferView"]]
                        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
                        blob[off:off + q.nbytes] = q.tobytes()
                        continue
                # new accessor at the end of the buffer
                while len(blob) % 4:
                    blob.append(0)
                g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": q.nbytes})
                blob += q.tobytes()
                g["accessors"].append({"bufferView": len(g["bufferViews"]) - 1, "componentType": 5126, "count": len(q), "type": "VEC4"})
                out_acc = len(g["accessors"]) - 1
                if chan is not None:
                    s = a["samplers"][chan["sampler"]]
                    s["output"] = out_acc
                    s["input"] = any_in
                else:
                    a["samplers"].append({"input": any_in, "output": out_acc, "interpolation": "LINEAR"})
                    a["channels"].append({"sampler": len(a["samplers"]) - 1, "target": {"node": node_of[b], "path": "rotation"}})
        g["buffers"][0]["byteLength"] = len(blob)
        uri = g["buffers"][0]["uri"]
        open(os.path.join(os.path.dirname(path), uri), "wb").write(bytes(blob))
        with open(path, "w") as f:
            json.dump(g, f, indent=1)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    fx = Fixer(args[0], args[1], args[2])
    clips = opts.get("clips")
    clips = clips.split(",") if clips else [c for c in fx.new.anims if c not in SKIP and c in fx.old.anims]
    reports = {}
    for c in clips:
        reports[c] = fx.fix_clip(c)
        print(c, reports[c])
    if opts.get("write"):
        fx.write(args[0])
        print("WROTE", args[0])
    if opts.get("report"):
        json.dump(reports, open(opts["report"], "w"), indent=1)


if __name__ == "__main__":
    main()
