"""Recruit_Showcase for the foot soldiers: the pose the recruitment stage and the card portraits show
(numpy only, appends one clip to the model's .gltf/.bin).

Build 1029, owner's screenshots of the training window: the stage played Idle, a fight's guard stance
re-targeted from the old rigs — slouched, the head down, the ankles rolled, the longbowman's arrow in the
plinth, the swordsman's blade across his legs, the spearman's butt in the plinth. The owner chose the
combat stance each model was made in (the Tripo sculpt: the bind pose) for the window, with the archer's
string drawn.

Recruit_Showcase = the bind pose of the whole body (every joint as modelled: upright, the feet flat on the
ground, the weapons in the hands that hold them), breathing: the chest rises and falls by BREATH degrees
over the clip while the neck keeps the head still. `string` draws the longbow: the string joint (a child of
the bow hand) goes onto the nock of the modelled arrow at the draw hand, so the string runs from both tips
to the fingers. `yaw` turns the whole figure on the plinth (degrees about the vertical through its feet)
for the side the stage shows first. The clip loops (its first and last keys are the same pose).

    python3 showcase.py <ENG-0X-lod1.gltf> [...] [--write]

Without --write it reports the lowest point of every part (the plinth top is y = 0) and, for the bow, how
far the string was drawn. Re-running replaces the clip (the data it appended last time is cut off the .bin
first). The knight keeps the Recruit_Showcase of his rig (turn_arms below).
"""
import json
import os
import sys

import numpy as np

from gltfio import Gltf, mat_to_quat
from offhand import Rig, axis_angle

CLIP = "Recruit_Showcase"

# Model space: y up, the soldier faces +z, his left hand is +x.
BREATH = 0.9            # degrees the chest turns about the lateral axis at the top of a breath
KEYS = 31
SPECS = {
    "ENG-01": {},                                     # spear upright by the right foot, shield before him
    "ENG-02": {},                                     # sword down and forward in the right hand, shield up
    # at full draw; turned on the plinth so the stage's first view shows the draw from the side (straight
    # on, the bow hid his face and body and the arrow pointed at the viewer)
    "ENG-03": {"string": {"bone": "bowstring", "arrow": "Arrow", "draw": "wrist.R"}, "yaw": 55.0},
    # crossbow at the hip in both hands, pointing ahead (a little turned, so it is not end-on)
    "ENG-04": {"yaw": 30.0},
}

# The knight keeps the Recruit_Showcase of his rig (the lance raised in the right hand, the left on the
# reins); the Tripo shield on the left forearm lay flat in it, its face to the sky like a tray, and from
# the stage's 3/4 view it showed its rim under the rider's chin. The left arm turns about its
# shoulder–wrist line (the hand stays on the reins) until the shield hangs on the forearm with its face
# out to the left front, the cross toward the viewer.
SPECS["ENG-06"] = {"swivel": {"L": -40.0}}


class Model:
    def __init__(self, path):
        self.path = path
        self.gl = Gltf(path)
        self.g = self.gl.g
        self.rig = Rig(self.gl)
        skin = self.g["skins"][0]
        self.joints = list(skin["joints"])
        self.ibm = self.gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(float)
        self.parts = {}
        for n in self.g["nodes"]:
            if "mesh" not in n:
                continue
            p = self.g["meshes"][n["mesh"]]["primitives"][0]["attributes"]
            self.parts[n["name"]] = (self.gl.acc(p["POSITION"]).astype(float), self.gl.acc(p["JOINTS_0"]).astype(int),
                                     self.gl.acc(p["WEIGHTS_0"]).astype(float))

    def idx(self, name):
        return self.rig.index[name]

    def world(self, loc, name):
        return self.rig.world(loc, self.idx(name), {})

    def skin(self, loc, part):
        cache = {}
        M = np.array([self.rig.world(loc, j, cache) for j in self.joints]) @ self.ibm
        P, J, W = self.parts[part]
        Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
        out = np.zeros((len(P), 3))
        for k in range(4):
            out += W[:, k:k + 1] * np.einsum("nij,nj->ni", M[J[:, k]], Ph)[:, :3]
        return out


def swivel(m, loc, side, angle):
    """Turns the arm about the shoulder–wrist line (the elbow goes round), the hand keeps its world rotation."""
    if abs(angle) < 1e-6:
        return
    up, wr = m.idx("upperarm01." + side), m.idx("wrist." + side)
    keep = m.rig.world(loc, wr, {}).copy()
    A = m.rig.world(loc, up, {})[:3, 3]
    C = keep[:3, 3]
    turn = axis_angle(C - A, np.radians(angle))
    cache = {}
    Wu = m.rig.world(loc, up, cache)
    Pu = m.rig.rot_of(m.rig.world(loc, m.rig.parent[up], cache))
    loc[up][1] = mat_to_quat(Pu.T @ turn @ m.rig.rot_of(Wu))
    cache = {}
    Pw = m.rig.rot_of(m.rig.world(loc, m.rig.parent[wr], cache))
    loc[wr][1] = mat_to_quat(Pw.T @ m.rig.rot_of(keep))


def bind_pose(m):
    """Local TRS of every node with the skin's joints as modelled (the inverse bind matrices); the joints'
    translations are their rest translations already, so only rotations change."""
    skin = m.g["skins"][0]
    bind = {j: np.linalg.inv(m.ibm[k]) for k, j in enumerate(skin["joints"])}
    loc = [[t.copy(), r.copy(), sc.copy()] for t, r, sc in m.rig.rest]
    for j in skin["joints"]:
        parent = m.rig.parent.get(j)
        PW = bind[parent] if parent in bind else m.rig.world(loc, parent, {})
        L = np.linalg.inv(PW) @ bind[j]
        assert np.linalg.norm(L[:3, 3] - loc[j][0]) < 1e-4, "the bind pose moves joint %s" % m.rig.names[j]
        loc[j][1] = mat_to_quat(m.rig.rot_of(L))
    return loc


def stance(m, spec):
    """The showcase pose at the top of the clip: the bind pose, the string drawn. Returns (loc, report)."""
    loc = bind_pose(m)
    report = ["the bind pose"]
    if spec.get("yaw"):
        # the whole figure turned about the vertical through the middle of its feet
        root = m.idx("root")
        feet = (m.world(loc, "foot.L")[:3, 3] + m.world(loc, "foot.R")[:3, 3]) / 2
        turn = np.eye(4); turn[:3, :3] = axis_angle([0.0, 1.0, 0.0], np.radians(spec["yaw"]))
        about = np.eye(4); about[[0, 2], 3] = feet[[0, 2]]
        W = about @ turn @ np.linalg.inv(about) @ m.rig.world(loc, root, {})
        L = np.linalg.inv(m.rig.world(loc, m.rig.parent[root], {})) @ W
        loc[root][0], loc[root][1] = L[:3, 3], mat_to_quat(m.rig.rot_of(L))
        report.append("turned %+.0f deg" % spec["yaw"])
    if "string" in spec:
        st = spec["string"]
        bone = m.idx(st["bone"])
        A = m.skin(loc, st["arrow"])
        c = A.mean(0)
        axis = np.linalg.svd(A - c, full_matrices=False)[2][0]
        reach = (A - c) @ axis
        ends = A[reach.argmin()], A[reach.argmax()]
        hand = m.world(loc, st["draw"])[:3, 3]
        nock = min(ends, key=lambda e: np.linalg.norm(e - hand))
        before = m.rig.world(loc, bone, {})[:3, 3]
        parent = m.rig.world(loc, m.rig.parent[bone], {})
        loc[bone][0] = (np.linalg.inv(parent) @ np.append(nock, 1.0))[:3]
        report.append("string drawn %.2f m back to the arrow's nock" % np.linalg.norm(nock - before))
    return loc, report


def appended_bytes(g):
    marks = [a.get("extras", {}).get("showcase") for a in g.get("animations", []) if a.get("name") == CLIP]
    return marks[0] if marks and marks[0] else None


def build(path, spec, write):
    m = Model(path)
    g = m.g
    blob = bytearray(m.gl.blob)
    old = appended_bytes(g)
    if old is not None:
        # a previous run: cut its data off the end (it appended the last views and accessors)
        del blob[old["bin"]:]
        del g["bufferViews"][old["views"]:]
        del g["accessors"][old["accessors"]:]
        g["animations"] = [a for a in g["animations"] if a.get("name") != CLIP]
    elif any(a.get("name") == CLIP for a in g.get("animations", [])):
        raise SystemExit("%s already has a %s it did not make" % (path, CLIP))
    m.gl.blob = bytes(blob)
    m.rig = Rig(m.gl)
    pose, report = stance(m, spec)
    idle = m.rig.clip("Idle")
    length = max(float(m.gl.acc(sm["input"])[-1]) for sm in idle["samplers"])
    mark = {"bin": len(blob), "views": len(g["bufferViews"]), "accessors": len(g["accessors"])}

    def add(arr, kind, minmax=False):
        arr = np.ascontiguousarray(arr, dtype="<f4")
        while len(blob) % 4:
            blob.append(0)
        g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": arr.nbytes})
        blob.extend(arr.tobytes())
        acc = {"bufferView": len(g["bufferViews"]) - 1, "componentType": 5126, "count": int(arr.shape[0]), "type": kind}
        if minmax:
            flat = arr.reshape(arr.shape[0], -1)
            acc["min"] = flat.min(0).tolist(); acc["max"] = flat.max(0).tolist()
        g["accessors"].append(acc)
        return len(g["accessors"]) - 1

    # breathing: the chest (spine02) turns about the body's lateral axis, the neck turns it back
    chest, neck = m.idx("spine02"), m.idx("neck01")
    lateral = axis_angle([0.0, 1.0, 0.0], np.radians(spec.get("yaw", 0.0))) @ np.array([1.0, 0.0, 0.0])
    times = np.linspace(0.0, length, KEYS)
    turned = {chest: [], neck: []}
    for t in times:
        angle = np.radians(BREATH) * 0.5 * (1.0 - np.cos(2.0 * np.pi * t / length))
        loc = [[a.copy(), b.copy(), c.copy()] for a, b, c in pose]
        for joint, sign in ((chest, 1.0), (neck, -1.0)):
            W = m.rig.world(loc, joint, {})
            P = m.rig.rot_of(m.rig.world(loc, m.rig.parent[joint], {}))
            q = mat_to_quat(P.T @ axis_angle(lateral, sign * angle) @ m.rig.rot_of(W))
            if turned[joint] and turned[joint][-1] @ q < 0:
                q = -q
            turned[joint].append(q)
            loc[joint][1] = q
    two_keys = add(np.array([0.0, length]), "SCALAR", minmax=True)
    all_keys = add(times, "SCALAR", minmax=True)
    samplers, channels = [], []
    skin_joints = list(g["skins"][0]["joints"])
    for joint in skin_joints:
        if joint in turned:
            samplers.append({"input": all_keys, "output": add(np.array(turned[joint]), "VEC4"), "interpolation": "LINEAR"})
        else:
            samplers.append({"input": two_keys, "output": add(np.tile(pose[joint][1], (2, 1)), "VEC4"), "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": joint, "path": "rotation"}})
        moved = np.linalg.norm(pose[joint][0] - m.rig.rest[joint][0]) > 1e-6
        if moved or m.rig.parent.get(joint) not in skin_joints:
            samplers.append({"input": two_keys, "output": add(np.tile(pose[joint][0], (2, 1)), "VEC3"), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": joint, "path": "translation"}})
    anim = {"name": CLIP, "channels": channels, "samplers": samplers, "extras": {"showcase": mark}}
    # after Idle, so the clip order of the other clips stays as it was
    names = [a.get("name") for a in g["animations"]]
    g["animations"].insert(names.index("Idle") + 1 if "Idle" in names else len(names), anim)
    g["buffers"][0]["byteLength"] = len(blob)
    m.gl.blob = bytes(blob)
    m.rig = Rig(m.gl)

    # report on the new clip
    show = m.rig.clip(CLIP)
    st = m.rig.tracks(show)
    lines = ["%s: %s" % (os.path.basename(path), "; ".join(report))]
    for n in m.parts:
        low = [m.skin(m.rig.local(st, float(t)), n)[:, 1].min() for t in np.linspace(0.0, length, 5)]
        lines.append("  %s: lowest %.3f..%.3f m over the clip" % (n, min(low), max(low)))
    print("\n".join(lines))
    if write:
        open(path, "w").write(json.dumps(g, separators=(",", ":"), ensure_ascii=False))
        open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


def turn_arms(path, spec, write):
    """A clip the model already has (the knight's Recruit_Showcase): each arm in `spec["swivel"]` turned
    about its shoulder–wrist line at every key, the hand where it was. Rewrites the tracks in place."""
    m = Model(path)
    g = m.g
    blob = bytearray(m.gl.blob)
    anim = m.rig.clip(CLIP)
    tracks = m.rig.tracks(anim)
    for side, angle in spec["swivel"].items():
        up, wr = m.idx("upperarm01." + side), m.idx("wrist." + side)
        su, sw = tracks[(up, "rotation")], tracks[(wr, "rotation")]
        times = np.array(m.gl.acc(su["input"]), float)
        assert np.allclose(times, m.gl.acc(sw["input"])), "the arm's tracks do not share their keys"
        outs = {up: [], wr: []}
        for t in times:
            loc = m.rig.local(tracks, float(t))
            hand = m.rig.world(loc, wr, {}).copy()
            swivel(m, loc, side, angle)
            assert np.linalg.norm(m.rig.world(loc, wr, {})[:3, 3] - hand[:3, 3]) < 1e-4
            for j in (up, wr):
                q = np.array(loc[j][1], float)
                if outs[j] and outs[j][-1] @ q < 0:
                    q = -q
                outs[j].append(q)
        for j, sampler in ((up, su), (wr, sw)):
            acc = g["accessors"][sampler["output"]]
            view = g["bufferViews"][acc["bufferView"]]
            assert acc["componentType"] == 5126 and acc["type"] == "VEC4" and not view.get("byteStride")
            start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
            data = np.array(outs[j], dtype="<f4")
            blob[start: start + data.nbytes] = data.tobytes()
        print("%s %s: %s arm turned %+.0f deg about the shoulder-wrist line at %d keys" % (
            os.path.basename(path), CLIP, side, angle, len(times)))
    if write:
        open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


if __name__ == "__main__":
    args = sys.argv[1:]
    for model in [a for a in args if a.endswith(".gltf")]:
        unit_id = os.path.basename(model)[:6]
        if "swivel" in SPECS[unit_id]:
            turn_arms(model, SPECS[unit_id], "--write" in args)
        else:
            build(model, SPECS[unit_id], "--write" in args)
