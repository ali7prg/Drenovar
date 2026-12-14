"""Weapon axis (PCA) in world space for a clip frame, old vs new. python -I weaponcheck.py old.gltf new.gltf mesh clip frac"""
import sys, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__file__))
from gltfio import Gltf, Skeleton
def frame(path, mesh, clip, frac):
    gl = Gltf(path); sk = Skeleton(gl); g = gl.g
    IBM = gl.acc(g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
    a = [x for x in g["animations"] if x["name"] == clip][0]
    L = max(gl.acc(s["input"]).max() for s in a["samplers"]); t = L * frac
    T = sk.t.copy(); R = sk.r.copy()
    for ch in a["channels"]:
        node = ch["target"]["node"]
        if node not in sk.joint_nodes: continue
        i = sk.joint_nodes.index(node); s = a["samplers"][ch["sampler"]]
        times = gl.acc(s["input"]); vals = gl.acc(s["output"]).astype(float)
        k = min(max(np.searchsorted(times, t), 1), len(times) - 1); u = np.clip((t - times[k-1]) / max(times[k] - times[k-1], 1e-9), 0, 1)
        v = vals[k-1] * (1 - u) + vals[k] * u
        if ch["target"]["path"] == "translation": T[i] = v
        elif ch["target"]["path"] == "rotation": R[i] = v / np.linalg.norm(v)
    W = sk.fk(T, R); M = W @ IBM
    for n in g["nodes"]:
        if n.get("name") == mesh:
            p = g["meshes"][n["mesh"]]["primitives"][0]
            P = gl.acc(p["attributes"]["POSITION"]).astype(float); Jn = gl.acc(p["attributes"]["JOINTS_0"]); Wt = gl.acc(p["attributes"]["WEIGHTS_0"])
            Q = np.zeros((len(P), 3))
            for k in range(4): Q += Wt[:, k:k+1] * np.einsum("nij,nj->ni", M[Jn[:, k]], np.c_[P, np.ones(len(P))])[:, :3]
            c = Q.mean(0); vt = np.linalg.svd(Q - c, full_matrices=False)[2]
            t_ = (Q - c) @ vt[0]
            return c, vt, Q[t_.argmax()], Q[t_.argmin()], W
for clip, frac in [(sys.argv[4], float(sys.argv[5]))]:
    for path in sys.argv[1:3]:
        c, vt, e1, e2, W = frame(path, sys.argv[3], clip, frac)
        print(path.split("/")[-1], clip, frac, "centre", c.round(2), "axis", vt[0].round(2), "minor", vt[2].round(2), "ends", e1.round(2), e2.round(2))
