"""Connected components of a prepared mesh (shared-position welding), with bbox listing / region query."""
import sys, json
import numpy as np

def components(V, F, weld=1e-6):
    # weld coincident positions (Tripo splits vertices along UV seams)
    q = np.round(V / weld).astype(np.int64)
    _, rep = np.unique(q, axis=0, return_inverse=True)
    rep = rep.reshape(-1)
    n = rep.max() + 1
    parent = np.arange(n)
    def find(a):
        r = a
        while parent[r] != r: r = parent[r]
        while parent[a] != r:
            parent[a], a = r, parent[a]
        return r
    E = np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]])
    for a, b in rep[E]:
        ra, rb = find(a), find(b)
        if ra != rb: parent[ra] = rb
    roots = np.array([find(i) for i in range(n)])
    _, lab = np.unique(roots, return_inverse=True)
    return lab[rep]

if __name__ == "__main__":
    d = np.load(sys.argv[1]); V, F = d["V"], d["F"]
    lab = components(V, F)
    box = json.loads(sys.argv[2]) if len(sys.argv) > 2 else None
    ids, cnt = np.unique(lab, return_counts=True)
    print("components", len(ids))
    for i in ids[np.argsort(-cnt)]:
        m = lab == i
        mn, mx = V[m].min(0), V[m].max(0)
        if box:
            lo, hi = np.array(box[0]), np.array(box[1])
            inside = np.all((V[m] >= lo) & (V[m] <= hi), 1).mean()
            if inside < 0.5: continue
            print(f"  comp {i} n={m.sum()} inside={inside:.2f} min={mn.round(3)} max={mx.round(3)}")
        elif m.sum() > 300:
            print(f"  comp {i} n={m.sum()} min={mn.round(3)} max={mx.round(3)}")
