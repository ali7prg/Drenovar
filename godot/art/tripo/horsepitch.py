"""Build 1032: the knight's horse (ENG-06) stands on all four hooves (numpy only, edits the .gltf/.bin).

The 1030/1031 QA left the field horse's front hooves 2.6-3.1 cm in the ground in every clip (Idle, Walk,
Trot, Run, Attack, Hit, Mounted_Drill), the hind ones 0.3 cm: the Tripo sculpt's front hooves reach lower
under their joints than the hind ones. The legs move as they should; only the stance sits nose-down.

This pass pitches the whole rig (horse and rider together, so nothing deforms) about the hind hooves'
contact line by the small angle that brings the front soles onto the floor, and lifts it by the hind
remainder: HorseRoot's rest pose and every key of its rotation and translation tracks. 1.4° of pitch is
below what the eye reads on a mounted figure; the clips' motion, lengths and events are untouched.
Recruit_Showcase (the recruitment stage pose, already on the floor) is left as it is.

  python3 -I horsepitch.py <ENG-06-lod1.gltf> --write --params-out units/ENG-06-horsepitch.json
  python3 -I horsepitch.py <ENG-06-lod2.gltf> --write --params-in units/ENG-06-horsepitch.json
  ([--skip Recruit_Showcase] is the default; without --write the result goes to a dry-run folder)
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import quat_to_mat, mat_to_quat  # noqa: E402
from gaitcheck import Rig  # noqa: E402
from rootlift import chain_low  # noqa: E402

CHAINS = ["FrontL", "FrontR", "HindL", "HindR"]
MARGIN = 0.002   # the lowest front sole ends this far above the floor


def lows(rig, clip, chains, R_override=None):
    a = rig.anims[clip]
    out = {k: 1e9 for k in chains}
    times = rig.times(a)
    for t in times[::max(1, len(times) // 48)]:
        T, R = rig.local(a, t)
        W = rig.sk.fk(T, R)
        for k, bones in chains.items():
            out[k] = min(out[k], chain_low(rig, W, bones)[0])
    return out


def correction(phi, pivot_z, dy):
    c, s = np.cos(phi), np.sin(phi)
    Rx = np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    p = np.array([0.0, 0.0, pivot_z])
    return Rx, (lambda t: Rx @ (np.asarray(t, float) - p) + p + np.array([0.0, dy, 0.0]))


def samples(rig, clip, chains):
    """The lowest skinned point (y, z) of each leg on each frame of the clip."""
    a = rig.anims[clip]
    out = []
    for t in rig.times(a):
        T, R = rig.local(a, t)
        W = rig.sk.fk(T, R)
        for bones in chains.values():
            low, at = chain_low(rig, W, bones)
            if at is not None:
                out.append((low, float(at[2])))
    return np.array(out)


def lift_for(points, phi):
    """The least lift that keeps every sample on or above the floor after pitching by phi about z = 0."""
    return float(np.max(-points[:, 0] * np.cos(phi) + points[:, 1] * np.sin(phi))) + MARGIN


def best_phi(groups):
    grid = np.radians(np.arange(-3.0, 1.0001, 0.01))
    cost = [sum(max(0.0, lift_for(pts, f)) for pts in groups) for f in grid]
    return float(grid[int(np.argmin(cost))])


def main():
    path = sys.argv[1]
    skip = set(sys.argv[sys.argv.index("--skip") + 1].split(",")) if "--skip" in sys.argv else {"Recruit_Showcase"}
    rig = Rig(path)
    sk = rig.sk
    chains = {k: [i for i, n in enumerate(sk.names) if n.startswith(k)] for k in CHAINS}
    root = sk.index["HorseRoot"]
    clips = [c for c in rig.anims if c not in skip]
    pts = {c: samples(rig, c, chains) for c in clips}
    before = {c: lows(rig, c, chains) for c in clips}
    has_rot = {c: any(ch["target"]["node"] == sk.joint_nodes[root] and ch["target"]["path"] == "rotation"
                      for ch in rig.anims[c]["channels"]) for c in clips}
    # Clips without a rotation track take the rest pose's pitch: one angle shared by all of them.
    shared = [c for c in clips if not has_rot[c]]
    rest_phi = best_phi([pts[c] for c in shared]) if shared else 0.0
    params = {}
    for c in clips:
        phi = best_phi([pts[c]]) if has_rot[c] else rest_phi
        if c == "Death":
            # the fall: only lift the standing part of it; no pitch on a body that lies down
            phi = 0.0
        params[c] = (phi, max(0.0, lift_for(pts[c], phi)) if c != "Death" else 0.0)
    if "--params-in" in sys.argv:
        # the other LOD takes the same pitch and lift, so a LOD switch does not move the horse
        saved = json.load(open(sys.argv[sys.argv.index("--params-in") + 1]))
        rest_phi = float(saved["rest_phi"])
        params = {c: (float(v[0]), float(v[1])) for c, v in saved["clips"].items() if c in params}
    if "--params-out" in sys.argv:
        json.dump({"rest_phi": rest_phi, "clips": {c: list(v) for c, v in params.items()}},
                  open(sys.argv[sys.argv.index("--params-out") + 1], "w"), indent=1)
    print(json.dumps({c: {"pitch_deg": round(float(np.degrees(v[0])), 2), "lift_cm": round(v[1] * 100, 2)} for c, v in params.items()}))
    g = rig.g
    blob = bytearray(rig.gl.blob)
    node = g["nodes"][sk.joint_nodes[root]]
    rest_r = np.array(node.get("rotation", [0, 0, 0, 1]), float)
    Rrest, _ = correction(rest_phi, 0.0, 0.0)
    node["rotation"] = [float(x) for x in mat_to_quat(Rrest @ quat_to_mat(rest_r))]
    for clip in clips:
        phi, dy = params[clip]
        if phi == 0.0 and dy == 0.0:
            continue
        Rx, move = correction(phi, 0.0, dy)
        a = rig.anims[clip]
        for ch in a["channels"]:
            if ch["target"]["node"] != sk.joint_nodes[root] or ch["target"]["path"] not in ("rotation", "translation"):
                continue
            acc = g["accessors"][a["samplers"][ch["sampler"]]["output"]]
            bv = g["bufferViews"][acc["bufferView"]]
            off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
            width = 4 if ch["target"]["path"] == "rotation" else 3
            stride = bv.get("byteStride", 4 * width)
            for k in range(acc["count"]):
                at = off + k * stride
                v = np.frombuffer(bytes(blob[at:at + 4 * width]), np.float32).astype(float)
                if width == 4:
                    q = mat_to_quat(Rx @ quat_to_mat(v / np.linalg.norm(v)))
                    q = q if q @ v >= 0 else -q
                    new = np.asarray(q, np.float32)
                else:
                    new = np.asarray(move(v), np.float32)
                blob[at:at + 4 * width] = new.tobytes()
            if "min" in acc and width == 3:
                vals = np.frombuffer(bytes(blob[off:off + acc["count"] * stride]), np.float32).reshape(acc["count"], -1)[:, :3]
                acc["min"] = [float(x) for x in vals.min(0)]
                acc["max"] = [float(x) for x in vals.max(0)]
    dry = os.environ.get("HORSEPITCH_DRY_DIR", os.path.join(os.path.dirname(path), ".horsepitch-dry"))
    if "--write" not in sys.argv:
        os.makedirs(dry, exist_ok=True)
    out = path if "--write" in sys.argv else os.path.join(dry, os.path.basename(path))
    open(os.path.join(os.path.dirname(out), g["buffers"][0]["uri"]), "wb").write(bytes(blob))
    with open(out, "w") as f:
        json.dump(g, f, separators=(",", ":"))
    after_rig = Rig(out)
    for c in clips:
        b = before[c]
        a_ = lows(after_rig, c, chains)
        print(c.ljust(14), "  ".join("%s %+.1f→%+.1f cm" % (k, b[k] * 100, a_[k] * 100) for k in CHAINS))
    print("WROTE" if "--write" in sys.argv else "DRY", out)


if __name__ == "__main__":
    main()
