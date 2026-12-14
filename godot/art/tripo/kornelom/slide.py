"""Root slide on the ground: how far planted root tips drift in the world while they touch it.

python3 -I slide.py <kornelom_runtime.gltf> <clip_manifest.json> [clip ...] [--ground 0.02] [--lod 1]

The clip plays in place and the game carries the actor forward at the clip's speed_mps, so a point's world
position is its clip position + speed * t along +X (turn clips: rotated by the controller yaw instead).
A root vertex is planted while it is within `ground` of y = 0; for every vertex of a root leg (weight > 0.6 on
Root_<leg>_01/_02) and every unbroken run of planted frames, the drift is the largest distance from where it
was at the first frame of the run. Reported per leg: worst drift, the run it happened in, the number of runs.
"""
import json
import math
import os
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from gltfio import Gltf, Skeleton

LEGS = ["FL", "L", "BL", "B", "BR", "R", "FR"]


def load(path, lod=1):
    gl = Gltf(path); g = gl.g; sk = Skeleton(gl)
    ibm = gl.acc(g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
    node = [n for n in g["nodes"] if n.get("name", "").endswith(f"_LOD{lod}") and "mesh" in n][0]
    a = g["meshes"][node["mesh"]]["primitives"][0]["attributes"]
    P = gl.acc(a["POSITION"]).astype(np.float64)
    J = gl.acc(a["JOINTS_0"]).astype(np.int64); W = gl.acc(a["WEIGHTS_0"]).astype(np.float64)
    return gl, sk, ibm, P, J, W


def frames(gl, sk, anim, fps=30.0):
    chans = []
    n = None
    for ch in anim["channels"]:
        nd = ch["target"]["node"]
        if nd not in sk.joint_nodes:
            continue
        s = anim["samplers"][ch["sampler"]]
        vals = gl.acc(s["output"]).astype(np.float64)
        n = len(vals)
        chans.append((sk.joint_nodes.index(nd), ch["target"]["path"], vals))
    out = []
    for f in range(n):
        T = sk.t.copy(); Rr = sk.r.copy()
        for i, path, vals in chans:
            if path == "translation": T[i] = vals[f]
            else: Rr[i] = vals[f] / np.linalg.norm(vals[f])
        out.append((T, Rr))
    return out


def skin(sk, ibm, P, J, W, T, Rr):
    M = sk.fk(T, Rr) @ ibm
    Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
    acc = np.zeros((len(P), 3))
    for k in range(4):
        acc += W[:, k:k + 1] * np.einsum("nij,nj->ni", M[J[:, k]], Ph)[:, :3]
    return acc


def measure(path, manifest, clips, ground=0.02, lod=1):
    gl, sk, ibm, P, J, W = load(path, lod)
    names = sk.names
    legsets = {}
    for leg in LEGS:
        ids = [names.index(f"Root_{leg}_01"), names.index(f"Root_{leg}_02")]
        w = np.zeros(len(P))
        for k in range(4):
            w += np.where(np.isin(J[:, k], ids), W[:, k], 0.0)
        legsets[leg] = np.where(w > 0.6)[0]
    man = json.load(open(manifest))
    res = {}
    for clip in clips:
        row = man["clips"][clip]
        anim = [a for a in gl.g["animations"] if a["name"] == row["name"]][0]
        fr = frames(gl, sk, anim)
        v = float(row.get("speed_mps", 0.0))
        yaw = row.get("motion", {}).get("yaw") if isinstance(row.get("motion"), dict) else None
        idx = np.unique(np.concatenate(list(legsets.values())))
        pos = np.array([skin(sk, ibm, P[idx], J[idx], W[idx], T, Rr) for T, Rr in fr])   # (F, n, 3)
        world = pos.copy()
        for f in range(len(fr)):
            if yaw is not None:
                a = yaw[min(f, len(yaw) - 1)]
                c, s = math.cos(a), math.sin(a)
                x, z = world[f, :, 0].copy(), world[f, :, 2].copy()
                world[f, :, 0] = x * c + z * s
                world[f, :, 2] = -x * s + z * c
            world[f, :, 0] += v * f / 30.0
        lookup = {int(k): i for i, k in enumerate(idx)}
        out = {}
        for leg, vs in legsets.items():
            cols = [lookup[int(k)] for k in vs]
            Y = pos[:, cols, 1]
            Wp = world[:, cols]
            planted = Y < ground
            worst, runs, worst_at = 0.0, 0, None
            for j in range(len(cols)):
                f = 0
                while f < len(fr):
                    if not planted[f, j]:
                        f += 1
                        continue
                    g0 = f
                    while f < len(fr) and planted[f, j]:
                        f += 1
                    if f - g0 >= 2:
                        runs += 1
                        d = np.linalg.norm(Wp[g0:f, j] - Wp[g0, j], axis=1).max()
                        if d > worst:
                            worst, worst_at = d, (g0, f - 1)
            out[leg] = {"drift_cm": round(100 * worst, 1), "frames": worst_at, "planted_runs": runs,
                        "touches": bool(planted.any())}
        res[clip] = out
    return res


if __name__ == "__main__":
    args = [a for a in sys.argv[1:]]
    ground = 0.02
    lod = 1
    if "--ground" in args:
        i = args.index("--ground"); ground = float(args[i + 1]); del args[i:i + 2]
    if "--lod" in args:
        i = args.index("--lod"); lod = int(args[i + 1]); del args[i:i + 2]
    path, manifest = args[0], args[1]
    clips = args[2:] or ["walk", "run"]
    r = measure(path, manifest, clips, ground, lod)
    for clip, legs in r.items():
        worst = max(l["drift_cm"] for l in legs.values())
        print(f"{clip}: worst {worst:.1f} cm  " + "  ".join(
            f"{k}:{v['drift_cm']:.1f}{'' if v['touches'] else '(air)'}" for k, v in legs.items()))
    print(json.dumps(r))
