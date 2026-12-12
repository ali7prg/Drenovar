"""Root contact for Kornelom: roots that rest on the ground and stay planted where they touch it.

prepare(P, J, W) takes the LOD1 rest mesh (positions, joints, weights) and finds, per root leg,
  SETTLE   - how far Root_<leg>_01 is lowered so the leg's lowest point rests on the ground (y = -PRESS): the
             Tripo roots curl up at their tips and most of them ended 0.12-0.26 m above it;
  CONTACT  - the vertices of that leg (weight > 0.75 on its two bones) that then touch the ground.
pin(pose, leg, targets) solves the four root angles (Root_01 lift / sweep, Root_02 lift / sweep) that keep the
leg's contact vertices on their targets (least squares, Gauss-Newton with numeric derivatives): a planted root
stays where it touched the ground while the body rocks and travels above it.
"""
import numpy as np
import rigdef as R
import kskel
from kcommon import q_axis, q_mul

PRESS = 0.01
OUTER_R = 0.5      # contact vertices: farther than this from the root's pivot
SETTLE = {}
CONTACT = {}
FLOOR = {}
CLEAR = {}
CLEAR_H = 0.025    # height every other root vertex keeps while its root is planted
_MESH = {}


def lift_axis(leg):
    a = np.radians(dict(R.ROOT_LEGS)[leg])
    return np.array([-np.sin(a), 0.0, np.cos(a)])


def apply(pose, leg, ang):
    """ang = (lift01, sweep01, lift02, sweep02) in degrees [+ (x, y, z) shift of Root_01 in metres], on top of what
    the pose already has. The shift lets a planted root stay put where turning it on its pivots cannot (a root
    pointing along the walk): the root slides as a whole on its foot and only its join with the trunk flexes."""
    i1 = R.INDEX[f"Root_{leg}_01"]; i2 = R.INDEX[f"Root_{leg}_02"]
    la = lift_axis(leg)
    q1 = q_mul(q_axis((0, 1, 0), ang[1]), q_axis(la, ang[0]))
    q2 = q_mul(q_axis((0, 1, 0), ang[3]), q_axis(la, ang[2]))
    pose["q"][i1] = q_mul(q1, pose["q"][i1])
    pose["q"][i2] = q_mul(q2, pose["q"][i2])
    if len(ang) > 4:
        pose["t"][i1] = pose["t"][i1] + np.asarray(ang[4:7], float)


def _copy(pose):
    return {"q": pose["q"].copy(), "t": pose["t"].copy()}


def leg_vertices(P, J, W, leg, wmin=0.75):
    ids = [R.INDEX[f"Root_{leg}_01"], R.INDEX[f"Root_{leg}_02"]]
    w = np.zeros(len(P))
    for k in range(4):
        w += np.where(np.isin(J[:, k], ids), W[:, k], 0.0)
    return np.where(w > wmin)[0]


def prepare(P, J, W):
    _MESH.update(P=P, J=J, W=W)
    rest = kskel.identity_pose()
    for leg, _ in R.ROOT_LEGS:
        vs = leg_vertices(P, J, W, leg, 0.5)
        piv = R.HEAD[R.INDEX[f"Root_{leg}_01"]]
        vs = vs[np.hypot(P[vs, 0] - piv[0], P[vs, 2] - piv[2]) > OUTER_R]   # the root itself, not the trunk's foot
        lo, hi = -25.0, 6.0

        def low(a):
            p = _copy(rest)
            apply(p, leg, (a, 0, 0, 0))
            return kskel.skin(P[vs], J[vs], W[vs], p)[:, 1].min()
        for _ in range(30):
            mid = 0.5 * (lo + hi)
            if low(mid) > -PRESS:
                hi = mid
            else:
                lo = mid
        SETTLE[leg] = hi
        p = _copy(rest)
        apply(p, leg, (hi, 0, 0, 0))
        cv = leg_vertices(P, J, W, leg, 0.85)
        Y = kskel.skin(P[cv], J[cv], W[cv], p)
        # the vertices of the leg proper (weight > 0.85) that are on (or within 3.5 cm of) the ground once settled
        # are held when planted
        _, first = np.unique(np.round(Y, 4), axis=0, return_index=True)     # (UV-seam copies share a place)
        cv, Y = cv[np.sort(first)], Y[np.sort(first)]
        # (only the outer root: what lies at the foot of the trunk rides on the body and must clear the ground)
        piv = R.HEAD[R.INDEX[f"Root_{leg}_01"]]
        out = np.hypot(Y[:, 0] - piv[0], Y[:, 2] - piv[2]) > OUTER_R
        touch = cv[(Y[:, 1] < 0.035) & out]
        if len(touch) < 3:
            touch = cv[out][np.argsort(Y[out, 1])[:3]]
        CONTACT[leg] = touch
        # everything else of the root keeps clear of the ground while it is planted (a root blended with the
        # trunk's foot or a neighbour cannot be held exactly, so it must not touch); right beside a held vertex
        # the root may rest on the soil but not go into it
        fv = leg_vertices(P, J, W, leg, 0.3)
        own = leg_vertices(P, J, W, leg, 0.85)
        low = fv[kskel.skin(P[fv], J[fv], W[fv], p)[:, 1] < 0.06]               # every low vertex...
        fv = np.unique(np.concatenate([fv[:: max(1, len(fv) // 90)], low]))     # ...and a sample of the rest
        Ys = kskel.skin(P[fv], J[fv], W[fv], p)
        Yc = kskel.skin(P[touch], J[touch], W[touch], p)
        d = np.linalg.norm(Ys[:, None, :] - Yc[None, :, :], axis=2).min(1)
        near = (d < 0.12) & np.isin(fv, own)
        FLOOR[leg] = fv[near]
        CLEAR[leg] = fv[~near]
    return SETTLE, CONTACT


def settle(pose, k=1.0, legs=None):
    for leg, _ in R.ROOT_LEGS:
        if legs is None or leg in legs:
            if leg in SETTLE and k:
                apply(pose, leg, (SETTLE[leg] * k, 0, 0, 0))


def contact_points(pose, leg):
    P, J, W = _MESH["P"], _MESH["J"], _MESH["W"]
    c = CONTACT[leg]
    return kskel.skin(P[c], J[c], W[c], pose)


NDOF = 7
# per degree / per metre. Shifting a root on its foot along the walk is allowed (a root pointing along it cannot
# follow otherwise); up / out shifts would pull it off the trunk's foot, so they cost much more
REG = np.array([0.003, 0.003, 0.003, 0.003, 0.1, 0.6, 0.4])


def pin(pose, leg, targets, x0=None, reg=1.0, ref=None, floor=0.012):
    """Angles that put the leg's contact vertices on `targets` (n, 3); returns (angles, worst error m).
    A light pull toward `ref` (default: no extra rotation) picks the least turned of the equal solutions."""
    from scipy.optimize import least_squares
    # (a start exactly on the previous optimum can stall least_squares: nudge it)
    nud = np.array([0.02, -0.02, 0.02, -0.02, 1e-4, -1e-4, 1e-4])
    x0 = (np.zeros(NDOF) if x0 is None else np.asarray(x0, float)) + nud
    ref = np.zeros(NDOF) if ref is None else np.asarray(ref, float)
    lo = np.array([-70, -70, -70, -70, -0.25, -0.05, -0.08]); hi = -lo

    P, J, W = _MESH["P"], _MESH["J"], _MESH["W"]
    c, fl = CONTACT[leg], FLOOR[leg]
    both = np.concatenate([c, fl])

    def resid(xx):
        p = _copy(pose)
        apply(p, leg, xx)
        Y = kskel.skin(P[both], J[both], W[both], p)
        pins = (Y[:len(c)] - targets).reshape(-1)
        under = 3.0 * np.maximum(0.0, -floor - Y[len(c):, 1])
        return np.concatenate([pins, under, reg * REG * (xx - ref)])
    sol = least_squares(resid, np.clip(x0, lo + 1e-6, hi - 1e-6), diff_step=1e-3, bounds=(lo, hi), xtol=1e-8, ftol=1e-10)
    r = resid(sol.x)[:len(c) * 3].reshape(-1, 3)
    return sol.x, float(np.linalg.norm(r, axis=1).max())


def pin_many(pose, targets, x0=None, floor=0.012, use_clear=True, contacts=None):
    """Joint solve of several planted legs (their contact vertices can share bones with each other):
    targets {leg: (n, 3)} -> ({leg: angles}, worst error m). `contacts` replaces the held vertex sets."""
    from scipy.optimize import least_squares
    legs = list(targets)
    P, J, W = _MESH["P"], _MESH["J"], _MESH["W"]
    cs = [(contacts or CONTACT)[l] for l in legs]
    fls = np.unique(np.concatenate([FLOOR[l] for l in legs]))
    cls = np.unique(np.concatenate([CLEAR[l] for l in legs])) if use_clear else np.zeros(0, np.int64)
    allc = np.concatenate(cs)
    tg = np.concatenate([targets[l] for l in legs])
    both = np.concatenate([allc, fls, cls])
    nud = np.array([0.02, -0.02, 0.02, -0.02, 1e-4, -1e-4, 1e-4])
    lo1 = np.array([-70, -70, -70, -70, -0.25, -0.05, -0.08])
    x00 = np.concatenate([(np.zeros(NDOF) if x0 is None or l not in x0 else np.asarray(x0[l], float)) + nud for l in legs])
    lo = np.tile(lo1, len(legs)); hi = -lo

    def posed(xx):
        p = _copy(pose)
        for k, l in enumerate(legs):
            apply(p, l, xx[k * NDOF:(k + 1) * NDOF])
        return kskel.skin(P[both], J[both], W[both], p)

    def resid(xx):
        Y = posed(xx)
        nc, nf = len(allc), len(fls)
        pins = (Y[:nc] - tg).reshape(-1)
        under = 3.0 * np.maximum(0.0, -floor - Y[nc:nc + nf, 1])
        clear = 2.5 * np.maximum(0.0, CLEAR_H - Y[nc + nf:, 1])
        return np.concatenate([pins, under, clear, np.tile(REG, len(legs)) * xx])
    sol = least_squares(resid, np.clip(x00, lo + 1e-6, hi - 1e-6), diff_step=1e-3, bounds=(lo, hi), xtol=1e-8, ftol=1e-10)
    Y = posed(sol.x)
    err = float(np.linalg.norm(Y[:len(allc)] - tg, axis=1).max())
    return {l: sol.x[k * NDOF:(k + 1) * NDOF] for k, l in enumerate(legs)}, err


def resting(leg, pose=None, below=0.02):
    """Every vertex of the leg (weight > 0.6, one per place) that touches the ground in `pose` (default: rest)."""
    P, J, W = _MESH["P"], _MESH["J"], _MESH["W"]
    pose = kskel.identity_pose() if pose is None else pose
    cv = leg_vertices(P, J, W, leg, 0.6)
    Y = kskel.skin(P[cv], J[cv], W[cv], pose)
    _, first = np.unique(np.round(Y, 4), axis=0, return_index=True)
    cv, Y = cv[np.sort(first)], Y[np.sort(first)]
    return cv[Y[:, 1] < below]
