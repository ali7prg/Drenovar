import sys, numpy as np
sys.path.insert(0, __import__("os").path.dirname(__file__))
from gltfio import Gltf, Skeleton
S = sys.argv[1]
gn = Gltf(S + 'ENG-06-lod1.gltf'); sn = Skeleton(gn); go = Gltf('.orig/ENG-06-lod1.gltf'); so = Skeleton(go)
def pose(gl, sk, name, t):
    a = [x for x in gl.g['animations'] if x['name'] == name][0]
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
    return sk.fk(T, R)
J = np.load(S + 'ENG-06-fit.npz')['J']
for clip in ['Walk', 'Trot', 'Run']:
    a = [x for x in go.g['animations'] if x['name'] == clip][0]; L = max(go.acc(s['input']).max() for s in a['samplers'])
    for hoof in ['FrontLHoof', 'HindLHoof']:
        i = sn.index[hoof]; d = J[i] - so.world[i][:3, 3]
        errs = [np.linalg.norm(pose(gn, sn, clip, t)[i][:3, 3] - (pose(go, so, clip, t)[i][:3, 3] + d)) for t in np.linspace(0, L, 25)]
        print(clip, hoof, "ik err max %.3f mean %.3f" % (max(errs), np.mean(errs)))
