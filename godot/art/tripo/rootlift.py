"""Roots stay on the ground through Kornelom's turns (numpy, edits the installed .gltf/.bin).

Build 1030 QA: Древний Корнелом walks on his roots within a centimetre of the floor, but his 45° turn clips
press a root 5.6-9.8 cm into it (turn_left Root_BL_02, turn_right Root_FR_02). For every frame of the given
clips, each root chain (Root_<X>_01 and its children) whose skinned vertices go below the floor is turned
up at its first bone — about the level axis across the root — by just the angle that lifts its lowest
vertex back onto the floor, eased over neighbouring frames. A root that does not dip keeps its motion,
so the creature's walk on its roots keeps its character.

  python3 -I rootlift.py <kornelom_runtime.gltf> <clip,clip> [--write]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import mat_to_quat  # noqa: E402
from gaitcheck import Rig  # noqa: E402
from gaitfix import axis_angle  # noqa: E402

FLOOR = 0.0


def chain_low(rig, W, bones):
    M = W @ rig.ibm
    low, at = 1e9, None
    for m in rig.meshes:
        idx = np.nonzero(np.isin(m["dom"], bones))[0]
        if len(idx) == 0:
            continue
        V = m["V"][idx]
        Ph = np.concatenate([V, np.ones((len(V), 1))], 1)
        acc = np.zeros((len(V), 3))
        for k in range(4):
            acc += m["W"][idx, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][idx, k]], Ph)[:, :3]
        j = int(np.argmin(acc[:, 1]))
        if acc[j, 1] < low:
            low, at = float(acc[j, 1]), acc[j]
    return low, at


def main():
    path, clips = sys.argv[1], sys.argv[2].split(",")
    rig = Rig(path)
    sk = rig.sk
    chains = {}
    for i, n in enumerate(sk.names):
        if n.startswith("Root_"):
            key = n.rsplit("_", 1)[0]
            chains.setdefault(key, []).append(i)
    report = {}
    results = {}
    for clip in clips:
        a = rig.anims[clip]
        times = rig.times(a)
        TR = [rig.local(a, t) for t in times]
        R = [r.copy() for _, r in TR]
        lifted = {}
        for key, bones in chains.items():
            base = min(bones, key=lambda i: sk.names[i])
            for _ in range(3):
                need = np.zeros(len(times))
                geo = []
                for q in range(len(times)):
                    W = sk.fk(TR[q][0], R[q])
                    low, at = chain_low(rig, W, bones)
                    geo.append((W, at))
                    if at is not None and low < FLOOR:
                        r = max(0.2, float(np.linalg.norm((at - W[base][:3, 3])[[0, 2]])))
                        need[q] = float(np.arcsin(np.clip((FLOOR + 0.003 - low) / r, 0, 0.9)))
                if need.max() < 1e-4:
                    break
                k = np.maximum(np.convolve(np.pad(need, 2, mode="edge"), np.ones(5) / 5, mode="valid"), need)
                for q in range(len(times)):
                    if k[q] <= 0:
                        continue
                    W, at = geo[q]
                    d = (at if at is not None else W[base][:3, 3]) - W[base][:3, 3]
                    d[1] = 0.0
                    axis = np.cross(np.array([0.0, 1.0, 0.0]), d)
                    if np.linalg.norm(axis) < 1e-6:
                        continue
                    axis /= np.linalg.norm(axis)
                    # turning about up x d by -angle lifts the far end of d
                    Rw = axis_angle(axis, -k[q]) @ W[base][:3, :3]
                    R[q][base] = mat_to_quat(W[sk.parent[base]][:3, :3].T @ Rw)
                lifted[key] = round(float(np.degrees(k.max())), 2)
        lows = [min(chain_low(rig, sk.fk(TR[q][0], R[q]), b)[0] for b in chains.values()) for q in range(len(times))]
        report[clip] = {"lifted_deg": {k: v for k, v in lifted.items() if v > 0}, "lowest_after_m": round(min(lows), 4)}
        results[clip] = (times, R, sorted({min(b, key=lambda i: sk.names[i]) for b in chains.values()}))
    print(json.dumps(report, indent=1))
    if "--write" in sys.argv:
        g = rig.g
        blob = bytearray(rig.gl.blob)
        for clip, (times, R, bases) in results.items():
            a = rig.anims[clip]
            for b in bases:
                q = np.array([R[k][b] for k in range(len(times))], np.float64)
                for k in range(1, len(q)):
                    if q[k] @ q[k - 1] < 0:
                        q[k] = -q[k]
                q = (q / np.linalg.norm(q, axis=1, keepdims=True)).astype(np.float32)
                chan = next((c for c in a["channels"] if c["target"]["node"] == sk.joint_nodes[b] and c["target"]["path"] == "rotation"), None)
                s = a["samplers"][chan["sampler"]] if chan else None
                if s is not None and g["accessors"][s["output"]]["count"] == len(q) and len(rig.gl.acc(s["input"])) == len(times):
                    acc = g["accessors"][s["output"]]
                    bv = g["bufferViews"][acc["bufferView"]]
                    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
                    blob[off:off + q.nbytes] = q.tobytes()
                    continue
                inp = next(sm["input"] for sm in a["samplers"] if len(rig.gl.acc(sm["input"])) == len(times))
                while len(blob) % 4:
                    blob.append(0)
                g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": q.nbytes})
                blob += q.tobytes()
                g["accessors"].append({"bufferView": len(g["bufferViews"]) - 1, "componentType": 5126, "count": len(q), "type": "VEC4"})
                if chan:
                    s["output"] = len(g["accessors"]) - 1
                    s["input"] = inp
                else:
                    a["samplers"].append({"input": inp, "output": len(g["accessors"]) - 1, "interpolation": "LINEAR"})
                    a["channels"].append({"sampler": len(a["samplers"]) - 1, "target": {"node": sk.joint_nodes[b], "path": "rotation"}})
        g["buffers"][0]["byteLength"] = len(blob)
        open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))
        with open(path, "w") as f:
            json.dump(g, f, indent=1)
        print("WROTE", path)


if __name__ == "__main__":
    main()
