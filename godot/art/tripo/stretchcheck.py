"""Find skinned vertices that stray far from every bone in a clip frame (stretch artefacts) and list
their bone weights. python -I stretchcheck.py file.gltf clip frac [node_filter]"""
import sys, numpy as np
from collections import Counter
sys.path.insert(0, __import__("os").path.dirname(__file__))
from gltfio import Gltf, Skeleton
gl = Gltf(sys.argv[1]); sk = Skeleton(gl); g = gl.g
clip, frac = sys.argv[2], float(sys.argv[3]); filt = sys.argv[4] if len(sys.argv) > 4 else ""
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
    if "mesh" not in n or filt not in n.get("name", ""): continue
    p = g["meshes"][n["mesh"]]["primitives"][0]
    P = gl.acc(p["attributes"]["POSITION"]).astype(float); Jn = gl.acc(p["attributes"]["JOINTS_0"]); Wt = gl.acc(p["attributes"]["WEIGHTS_0"])
    Ph = np.c_[P, np.ones(len(P))]; Q = np.zeros((len(P), 3))
    for k in range(4): Q += Wt[:, k:k+1] * np.einsum("nij,nj->ni", M[Jn[:, k]], Ph)[:, :3]
    # rigid prediction by the dominant bone; a big gap = stretched vertex
    dom = Jn[np.arange(len(P)), Wt.argmax(1)]
    Qd = np.einsum("nij,nj->ni", M[dom], Ph)[:, :3]
    gap = np.linalg.norm(Q - Qd, axis=1)
    bad = gap > float(sys.argv[5]) if len(sys.argv) > 5 else gap > 0.15
    print(n["name"], "verts", len(P), "stretched", int(bad.sum()), "max gap %.2f" % gap.max())
    pairs = Counter()
    for i in np.nonzero(bad)[0]:
        bs = tuple(sorted(sk.names[Jn[i, k]] for k in range(4) if Wt[i, k] > 0.1))
        pairs[bs] += 1
    for k_, v_ in pairs.most_common(8): print("   ", v_, k_)
