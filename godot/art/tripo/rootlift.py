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


def yaw_curve(man, clip):
    row = man["clips"].get(clip, {})
    c = row.get("motion", {}).get("yaw", [])
    fps = float(row.get("fps", 30.0))

    def f(t):
        if not c:
            return 0.0
        x = min(max(t * fps, 0.0), len(c) - 1.0)
        i = int(np.floor(x))
        j = min(i + 1, len(c) - 1)
        return float(c[i] + (c[j] - c[i]) * (x - i))
    return f


def ymat(a):
    c, s = np.cos(a), np.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def pin_turn(rig, man, clip, TR, R, chains, ground=0.02):
    """Turn clips: the creature turns about its origin by the manifest's yaw curve. A root touching the
    ground keeps its contact vertex on one WORLD point over each run of frames it touches: its first bone
    is turned (about the vertical: sweep, about the level axis across it: lift) by the least-squares
    angles that hold that vertex there (Gauss-Newton, numeric derivatives), the rest of it follows."""
    sk = rig.sk
    yaw = yaw_curve(man, clip)
    times = rig.times(rig.anims[clip])
    n = len(times)
    out = {}
    for key, bones in chains.items():
        base = min(bones, key=lambda i: sk.names[i])
        lows, ats = [], []
        for q in range(n):
            low, at = chain_low(rig, sk.fk(TR[q][0], R[q]), bones)
            lows.append(low)
            ats.append(at)
        touch = np.array(lows) < ground
        q = 0
        drift_before = 0.0
        while q < n:
            if not touch[q]:
                q += 1
                continue
            r = q
            while r + 1 < n and touch[r + 1]:
                r += 1
            if r > q:
                # the contact vertex: lowest of this root at the run's first frame, followed by index
                W0 = sk.fk(TR[q][0], R[q])
                vid = contact_vertex(rig, W0, bones)
                world = ymat(yaw(times[q])) @ skin_one(rig, W0, vid)
                for f in range(q + 1, r + 1):
                    target = ymat(-yaw(times[f])) @ world
                    Wf = sk.fk(TR[f][0], R[f])
                    drift_before = max(drift_before, float(np.linalg.norm((skin_one(rig, Wf, vid) - target)[[0, 2]])))
                    R[f] = solve_pin(rig, TR[f][0], R[f], base, vid, target)
            q = r + 1
        out[key] = round(drift_before, 3)
    return out


def contact_vertex(rig, W, bones):
    best = (1e9, None)
    M = W @ rig.ibm
    for mi, m in enumerate(rig.meshes):
        if m["lod"] != 1:
            continue
        idx = np.nonzero(np.isin(m["dom"], bones))[0]
        V = m["V"][idx]
        Ph = np.concatenate([V, np.ones((len(V), 1))], 1)
        acc = np.zeros((len(V), 3))
        for k in range(4):
            acc += m["W"][idx, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][idx, k]], Ph)[:, :3]
        j = int(np.argmin(acc[:, 1]))
        if acc[j, 1] < best[0]:
            best = (acc[j, 1], (mi, int(idx[j])))
    return best[1]


def skin_one(rig, W, vid):
    mi, v = vid
    m = rig.meshes[mi]
    M = W @ rig.ibm
    p = np.append(m["V"][v], 1.0)
    return sum(m["W"][v, k] * (M[m["J"][v, k]] @ p)[:3] for k in range(4))


def solve_pin(rig, T, R, base, vid, target):
    sk = rig.sk
    par = sk.parent[base]

    def pose(x):
        Rq = R.copy()
        W = sk.fk(T, R)
        P = W[par][:3, :3]
        cur = W[base][:3, :3]
        d = skin_one(rig, W, vid) - W[base][:3, 3]
        d[1] = 0.0
        across = np.cross(np.array([0.0, 1.0, 0.0]), d)
        across = across / np.linalg.norm(across) if np.linalg.norm(across) > 1e-6 else np.array([1.0, 0, 0])
        Rw = axis_angle(np.array([0.0, 1.0, 0.0]), x[0]) @ axis_angle(across, x[1]) @ cur
        Rq[base] = mat_to_quat(P.T @ Rw)
        return Rq
    x = np.zeros(2)
    for _ in range(8):
        Rq = pose(x)
        e = skin_one(rig, sk.fk(T, Rq), vid) - target
        if np.linalg.norm(e) < 0.002:
            break
        J = np.zeros((3, 2))
        for k in range(2):
            dx = np.zeros(2)
            dx[k] = 1e-3
            J[:, k] = (skin_one(rig, sk.fk(T, pose(x + dx)), vid) - skin_one(rig, sk.fk(T, Rq), vid)) / 1e-3
        step = np.linalg.lstsq(J.T @ J + 1e-4 * np.eye(2), -J.T @ e, rcond=None)[0]
        x = np.clip(x + step, -1.2, 1.2)
    return pose(x)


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
    man = json.load(open(os.path.join(os.path.dirname(path), "clip_manifest.json")))
    for clip in clips:
        a = rig.anims[clip]
        times = rig.times(a)
        TR = [rig.local(a, t) for t in times]
        R = [r.copy() for _, r in TR]
        lifted = {}
        if "--pin-turns" in sys.argv and man["clips"].get(clip, {}).get("motion", {}).get("yaw"):
            # (a run of contact found after one pass may start where another vertex took over: repeat)
            for _ in range(3):
                report.setdefault("pinned_drift_before_m", {})[clip] = pin_turn(rig, man, clip, TR, R, chains)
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
