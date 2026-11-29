"""Skin weights for the Kornelom mesh (full resolution, work frame): rigid wood that bends at its joints.

The Tripo surface is one fused shell (leaves and limbs touch and merge), so limbs cannot be cut apart by
connectivity. Instead every bone grows over the surface from its own core (the vertices nearest to its segment)
and owns what it reaches first: a geodesic Voronoi split of the bark. Weights are a soft-min of those geodesic
distances with a short, per-bone softness (tau), so each limb segment moves as one piece and the blend stays in a
narrow band where two bones meet. Roots outside the base cylinder are shared by the root legs of their azimuth
(blended over ROOT_SIGMA), inner/outer segment by radius. Loose islands (shelf fungi, twig pieces) copy the
weights under their centre and stay rigid.

python -I rig.py <mesh.npz> <out rig.npz>
"""
import os
import sys
import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components, dijkstra
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import kcommon
import rigdef as R

CORE = {"Base": 0.9, "Trunk": 0.85, "Head": 0.8, "Jaw": 0.45}
CORE_LIMB = 0.32


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def edges_of(F):
    E = np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]])
    return np.unique(np.sort(E, 1), axis=0)


def seg_dist(P, a, b):
    ab = b - a
    t = np.clip(((P - a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
    return np.linalg.norm(P - (a + np.outer(t, ab)), axis=1)


def build(V, F, verbose=True):
    n = len(V)
    nb = len(R.NAMES)
    E = edges_of(F)
    L = np.linalg.norm(V[E[:, 0]] - V[E[:, 1]], axis=1)
    G = coo_matrix((L, (E[:, 0], E[:, 1])), shape=(n, n)).tocsr()
    G = G + G.T
    _, comp = connected_components(G, directed=False)
    main = np.bincount(comp).argmax()
    M = comp == main
    geo = [i for i, b in enumerate(R.B) if b[4] == "geo"]
    Dseg = np.stack([seg_dist(V, R.HEAD[i], R.TAIL[i]) for i in geo], 1)
    near = np.argmin(Dseg, 1)
    D = np.full((n, nb), np.inf)
    for k, i in enumerate(geo):
        core = M & (near == k) & (Dseg[:, k] < CORE.get(R.NAMES[i], CORE_LIMB))
        if R.NAMES[i] == "Base":
            # the whole root flare ring (inside the root cylinder, low)
            rr = np.hypot(V[:, 0] - R.ROOT_CENTRE[0], V[:, 2] - R.ROOT_CENTRE[2])
            core |= M & (rr < R.ROOT_R1 + 0.05) & (V[:, 1] < 0.85)
        if R.NAMES[i] == "Jaw":
            core &= V[:, 0] > 0.55
        core = np.where(core)[0]
        if len(core) == 0:
            # the segment lies off the surface: take the closest vertices to it
            core = np.where(M)[0][np.argsort(Dseg[M, k])[:20]]
        D[:, i] = dijkstra(G, indices=core, min_only=True)
        if verbose:
            print("RIG %-12s core %5d" % (R.NAMES[i], len(core)))
    tau = np.array([b[5] if b[5] else 0.1 for b in R.B])
    dmin = D.min(1, keepdims=True)
    # soft-min: a pair of bones blends over ~tau of geodesic distance (the softer of the two sets the band)
    W = np.where(np.isfinite(D), np.exp(-(D - dmin) / tau[None, :]), 0.0)
    W[~M] = 0.0
    W /= np.maximum(W.sum(1, keepdims=True), 1e-12)
    # ---- root legs
    c = R.ROOT_CENTRE
    r = np.hypot(V[:, 0] - c[0], V[:, 2] - c[2])
    az = np.degrees(np.arctan2(V[:, 2] - c[2], V[:, 0] - c[0]))
    jaw = R.INDEX["Jaw"]
    ramp = smoothstep(R.ROOT_R1 - 0.12, R.ROOT_R1 + 0.12, r) * (1 - smoothstep(R.ROOT_Y - 0.2, R.ROOT_Y, V[:, 1]))
    ramp *= 1.0 - W[:, jaw]          # the jaw ridge keeps its own roots
    legs = np.zeros((n, len(R.ROOT_LEGS)))
    for k, (leg, a) in enumerate(R.ROOT_LEGS):
        da = (az - a + 180.0) % 360.0 - 180.0
        legs[:, k] = np.exp(-(da / R.ROOT_SIGMA) ** 2)
    legs /= legs.sum(1, keepdims=True)
    outer = smoothstep(R.ROOT_R2 - 0.15, R.ROOT_R2 + 0.15, r)
    Wroot = np.zeros_like(W)
    for k, (leg, a) in enumerate(R.ROOT_LEGS):
        Wroot[:, R.INDEX[f"Root_{leg}_01"]] = legs[:, k] * (1 - outer)
        Wroot[:, R.INDEX[f"Root_{leg}_02"]] = legs[:, k] * outer
    W = W * (1 - ramp[:, None]) + Wroot * ramp[:, None]
    # ---- light smoothing over the surface (removes stair steps of the geodesic split)
    W = smooth(W, E, n, iters=2, lam=0.5)
    # ---- loose islands: rigid copy of the weights under their centre
    tree = cKDTree(V[M]); mid = np.where(M)[0]
    for cc in np.unique(comp):
        if cc == main:
            continue
        vv = np.where(comp == cc)[0]
        _, j = tree.query(V[vv].mean(0))
        W[vv] = W[mid[j]]
    W /= W.sum(1, keepdims=True)
    return W.astype(np.float32)


def smooth(W, E, n, iters=2, lam=0.5):
    EE = np.concatenate([E, E[:, ::-1]])
    deg = np.bincount(EE[:, 0], minlength=n).astype(np.float64)
    for _ in range(iters):
        acc = np.zeros_like(W)
        np.add.at(acc, EE[:, 0], W[EE[:, 1]])
        W = (1 - lam) * W + lam * acc / np.maximum(deg, 1)[:, None]
    return W


if __name__ == "__main__":
    V, F, UV, s = kcommon.load_world(sys.argv[1])
    W = build(V, F)
    label = W.argmax(1)
    np.savez_compressed(sys.argv[2], W=W, label=label)
    cnt = np.bincount(label, minlength=len(R.NAMES))
    for i, nm in enumerate(R.NAMES):
        print("BONE %-14s dominant verts %6d" % (nm, cnt[i]))
