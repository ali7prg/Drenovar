import sys, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__file__))
from gltfio import Gltf, Skeleton
gl = Gltf(sys.argv[1]); sk = Skeleton(gl); clip = sys.argv[2]
a = [x for x in gl.g['animations'] if x['name'] == clip][0]
L = max(gl.acc(s['input']).max() for s in a['samplers'])
for t in np.linspace(0, L, 9):
    T = sk.t.copy(); R = sk.r.copy()
    for ch in a['channels']:
        node = ch['target']['node']
        if node not in sk.joint_nodes: continue
        i = sk.joint_nodes.index(node); s = a['samplers'][ch['sampler']]
        times = gl.acc(s['input']); vals = gl.acc(s['output']).astype(float)
        k = min(max(np.searchsorted(times, t), 1), len(times) - 1); u = np.clip((t - times[k-1]) / max(times[k] - times[k-1], 1e-9), 0, 1)
        v = vals[k-1] * (1 - u) + vals[k] * u
        if ch['target']['path'] == 'translation': T[i] = v
        elif ch['target']['path'] == 'rotation': R[i] = v / np.linalg.norm(v)
    W = sk.fk(T, R)
    low = min((W[i][1, 3], n) for i, n in enumerate(sk.names) if sk.parent[i] >= 0)
    print("t=%.2f root y %.3f lowest %s %.3f" % (t, W[0][1, 3], low[1], low[0]))
