"""Landmark helpers: snap guesses to limb centres and write a full-skeleton overlay for view.py.

python -I landmarks.py snap <mesh.npz> <lm.json> <out.json> name:dir_from:dir_to[:radius] ...
python -I landmarks.py overlay <old.gltf> <lm.json> <kind> <out_overlay.json>
"""
import sys, json, os
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gltfio import Gltf, Skeleton
from fit import Fit, unit
import rigspec

def snap(V, p, d, r, h=0.006):
    d = unit(d)
    rel = V - p
    along = rel @ d
    perp = rel - np.outer(along, d)
    m = (np.abs(along) < h) & (np.linalg.norm(perp, axis=1) < r)
    if m.sum() < 6:
        return p, 0
    P = perp[m]
    # bbox centre in the slice plane (two axes orthogonal to d)
    e1 = unit(np.cross(d, [0, 1, 0] if abs(d[1]) < 0.9 else [1, 0, 0])); e2 = np.cross(d, e1)
    a, b = P @ e1, P @ e2
    c = p + e1 * (a.min() + a.max()) / 2 + e2 * (b.min() + b.max()) / 2
    return c, int(m.sum())

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "snap":
        V = np.load(sys.argv[2])["V"]; lm = json.load(open(sys.argv[3])); out = sys.argv[4]
        pts = lm["points"]
        for spec in sys.argv[5:]:
            parts = spec.split(":")
            name, a, b = parts[0], parts[1], parts[2]
            r = float(parts[3]) if len(parts) > 3 else 0.05
            p = np.array(pts[name]); d = np.array(pts[b]) - np.array(pts[a])
            for _ in range(3):
                p, cnt = snap(V, p, d, r)
            print(f"{name}: {np.round(pts[name],3).tolist()} -> {np.round(p,3).tolist()} ({cnt} verts)")
            pts[name] = [round(float(x), 4) for x in p]
        json.dump(lm, open(out, "w"), indent=1)
    elif cmd == "overlay":
        gl = Gltf(sys.argv[2]); sk = Skeleton(gl); lm = json.load(open(sys.argv[3])); kind = sys.argv[4]
        spec = rigspec.SPECS[kind]
        f = rigspec.make_fit(sk, lm, kind)
        pts = {}
        bones = []
        for i, n in enumerate(sk.names):
            if "finger" in n and not n.endswith("3-1.L") and not n.endswith("3-1.R"):
                continue
            pts[n] = f.J[i].tolist()
            p = sk.parent[i]
            if p >= 0 and sk.names[p] in pts:
                bones.append([sk.names[p], n])
        for t, lmn in spec.get("tails", {}).items():
            if lmn in lm["points"]:
                pts["~" + lmn] = lm["points"][lmn]; bones.append([t, "~" + lmn])
        # local axes of key bones (short ticks along fitted bone Z = forward-ish)
        json.dump({"points": pts, "bones": bones}, open(sys.argv[5], "w"))
        print("scale k=", round(f.k, 4))
