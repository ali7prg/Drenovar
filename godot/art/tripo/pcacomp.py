"""PCA of selected components: python -I pcacomp.py mesh.npz 7 4,15 158 ... (plane distances to the last 'plane:ID')"""
import numpy as np, sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
import comps
d = np.load(sys.argv[1]); V, F = d["V"], d["F"]
lab = comps.components(V, F)
plane = None
for arg in sys.argv[2:]:
    if arg.startswith("plane:"):
        ids = [int(x) for x in arg[6:].split(",")]; P = V[np.isin(lab, ids)]
        c = P.mean(0); n = np.linalg.svd(P - c)[2][2]; plane = (c, n); print("plane", c.round(3), n.round(3)); continue
    ids = [int(x) for x in arg.split(",")]
    P = V[np.isin(lab, ids)]; c = P.mean(0); vt = np.linalg.svd(P - c, full_matrices=False)[2]
    t = (P - c) @ vt[0]
    extra = ""
    if plane is not None:
        dd = (P - plane[0]) @ plane[1]; extra = f" planedist {dd.min():.3f}..{dd.max():.3f}"
    print(ids, len(P), "centroid", c.round(3), "axis", vt[0].round(3), "ends", (c + vt[0] * t.min()).round(3), (c + vt[0] * t.max()).round(3), extra)
