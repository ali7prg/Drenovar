"""Kornelom skeleton: rest frames, forward kinematics and linear blend skinning (numpy).

Rest rotations are identity (every joint frame is world-aligned at rest, as in the creatures-v2 rigs), so a
local rotation is authored in world axes: X forward, Y up, Z to the creature's right.
"""
import numpy as np
import rigdef as R
from kcommon import q_to_mat, q_mul

NB = len(R.NAMES)
PARENT = np.array(R.PARENT)
HEAD = R.HEAD.copy()
REST_T = np.array([HEAD[i] - (HEAD[R.PARENT[i]] if R.PARENT[i] >= 0 else 0.0) for i in range(NB)])
ORDER = sorted(range(NB), key=R.depth)


def identity_pose():
    return {"q": np.tile(np.array([0.0, 0.0, 0.0, 1.0]), (NB, 1)), "t": np.zeros((NB, 3))}


def fk(pose):
    """pose: q (NB,4) local rotations, t (NB,3) local translation offsets -> world rotation (NB,3,3), position (NB,3)."""
    Rw = np.zeros((NB, 3, 3))
    Pw = np.zeros((NB, 3))
    for i in ORDER:
        Rl = q_to_mat(pose["q"][i])
        tl = REST_T[i] + pose["t"][i]
        p = R.PARENT[i]
        if p < 0:
            Rw[i] = Rl
            Pw[i] = tl
        else:
            Rw[i] = Rw[p] @ Rl
            Pw[i] = Pw[p] + Rw[p] @ tl
    return Rw, Pw


def skin(V, J, W, pose):
    """V (n,3) rest positions, J (n,4) joint indices, W (n,4) weights -> posed positions."""
    Rw, Pw = fk(pose)
    out = np.zeros_like(V)
    for k in range(J.shape[1]):
        b = J[:, k]
        loc = V - HEAD[b]
        out += W[:, k:k + 1] * (np.einsum("nij,nj->ni", Rw[b], loc) + Pw[b])
    return out


def world_quats(pose):
    """World rotation quaternions per bone (for exporting world-aligned checks)."""
    Q = np.zeros((NB, 4))
    for i in ORDER:
        p = R.PARENT[i]
        Q[i] = pose["q"][i] if p < 0 else q_mul(Q[p], pose["q"][i])
    return Q


def limit4(Wfull):
    idx = np.argsort(-Wfull, axis=1)[:, :4]
    w = np.take_along_axis(Wfull, idx, 1)
    w = np.where(w < 0.01, 0, w)
    s = w.sum(1, keepdims=True)
    w = np.where(s > 0, w / np.maximum(s, 1e-9), np.array([1, 0, 0, 0], np.float32))
    return idx.astype(np.int64), w.astype(np.float64)
