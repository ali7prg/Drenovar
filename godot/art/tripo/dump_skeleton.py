import sys, json
sys.path.insert(0, __import__("os").path.dirname(__file__))
from gltfio import Gltf, Skeleton
gl = Gltf(sys.argv[1]); sk = Skeleton(gl)
out = {}
for i, n in enumerate(sk.names):
    p = sk.parent[i]
    out[n] = {"parent": sk.names[p] if p >= 0 else None, "head": [round(float(v), 4) for v in sk.world[i][:3, 3]]}
json.dump(out, open(sys.argv[2], "w"), indent=0)
for n, v in out.items(): print(n, v["parent"], v["head"])
