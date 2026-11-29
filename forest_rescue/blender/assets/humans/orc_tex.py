"""Hand-authored painted albedo for lf_orc_warden, after the owner's painting (no projection: the painting is a
single low 3/4 view in rain light, so it is used as the colour / material target, not as a texture source).

Per texel (rest-pose position P, normal N, texture class, piece, aux pattern coordinates, baked AO, curvature):
  1. class palette + material detail: weathered khaki-olive skin with a green undertone, wrinkles, scars across
     the right brow and cheek, amber eyes; black hair and braids; grey-brown beard; dark fur; riveted lamellar
     plates (iron / leather mix, gaps, overlap shadow, worn edges, rust), the gold-embroidered gambeson panel on
     the right chest; engraved bronze, horn with growth rings, belt leather, red-brown cloth, dark trousers;
  2. the painted light of the human atlases (warm key from the upper left of the front view), lightly baked;
  3. occlusion (Cycles AO), cavity / edge accents, dry-brush stroke variation.
All patterns are functions of 3-D position or of per-piece aux coordinates, so UV seams never show."""
import math

import numpy as np

import spec_lf_orc_warden as SP
from frlib import texproj

CLASSES = ["skin", "eye", "tusk", "hair", "beard", "fur", "leather", "lamellar", "bronze", "iron", "horn",
           "cloth_dark", "cloth_red", "boot", "rune", "gambeson", "card"]
CID = {c: i for i, c in enumerate(CLASSES)}


def C(name):
    return np.array(SP.PALETTE[name], float)


def unit(v):
    v = np.asarray(v, float)
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


def ss(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def mix(a, b, t):
    t = np.asarray(t, float)
    if t.ndim == 1:
        t = t[:, None]
    return a * (1 - t) + b * t


def fbm(P, f, oct_=3, seed=0, aniso=None):
    Q = P * (np.asarray(aniso, float) if aniso is not None else 1.0)
    return texproj.fbm(Q, freq=f, octaves=oct_, seed=seed)


def vnoise(P, f, seed=0):
    return texproj.value_noise(P, freq=f, seed=seed)


def flow_noise(P, flow, f_along, f_across, seed=0, oct_=2):
    flow = unit(flow)
    a = unit(np.cross(flow, np.array([0.31, 0.53, 0.79])))
    b = np.cross(flow, a)
    Q = np.stack([(P * flow).sum(1) * f_along, (P * a).sum(1) * f_across, (P * b).sum(1) * f_across], 1)
    return texproj.fbm(Q, freq=1.0, octaves=oct_, seed=seed)


def seg_dist(P, a, b):
    a, b = np.asarray(a, float), np.asarray(b, float)
    u = b - a
    t = np.clip(((P - a) @ u) / (u @ u), 0, 1)
    return np.linalg.norm(P - (a + t[:, None] * u), axis=1), t


def hash1(i, seed=0):
    return (np.abs(np.sin(i * 12.9898 + seed * 78.233)) * 43758.5453) % 1.0


def names_of(ctx, pid):
    return np.array(ctx["pieces"])[pid].astype(str)


# --------------------------------------------------------------------------- skin, eyes, tusks

def p_skin(P, N, aux, ao, cv, ctx, pid):
    o, s = ctx["head_o"], ctx["head_s"]
    q = (P - o) / s
    n = len(P)
    col = np.tile(C("skin"), (n, 1))
    m1 = fbm(P, 9.0, 4, 1)
    m2 = fbm(P, 2.4, 3, 2)
    col = mix(col, C("skin_warm"), ss(0.45, 0.80, m1) * 0.45)
    col = col * (0.88 + 0.22 * m2)[:, None]
    shadow = 1 - np.clip(N @ unit(np.array(SP.LIGHT)) * 0.5 + 0.5, 0, 1)
    col = mix(col, C("skin_green"), np.clip(shadow ** 1.3 * 0.65 + ss(0.55, 0.90, fbm(P, 5.0, 2, 3)) * 0.10, 0, 1))
    # weathering: fine wrinkle net + pores + small dark spots
    rid = 1.0 - np.abs(2.0 * fbm(P, 1.0, 3, 4, aniso=(140.0, 140.0, 60.0)) - 1.0)
    col = mix(col, C("skin_dark"), ss(0.86, 0.97, rid) * 0.30)
    col = col * (0.96 + 0.07 * vnoise(P, 420.0, 5))[:, None]
    col = mix(col, C("skin_dark"), ss(0.82, 0.92, vnoise(P, 160.0, 6)) * 0.20)
    head = (q[:, 2] > -0.30) & (np.abs(q[:, 0]) < 0.25) & (P[:, 2] > 1.82)
    warm = np.zeros(n)
    warm = np.maximum(warm, head * ss(0.088, 0.14, np.abs(q[:, 0])) * ss(-0.05, 0.03, q[:, 2]))           # ears
    warm = np.maximum(warm, head * np.exp(-((q[:, 0] / 0.035) ** 2 + ((q[:, 2] + 0.046) / 0.03) ** 2)) * (q[:, 1] < -0.10))
    warm = np.maximum(warm, head * np.exp(-(((np.abs(q[:, 0]) - 0.066) / 0.03) ** 2 + ((q[:, 2] + 0.03) / 0.025) ** 2)))
    warm = np.maximum(warm, head * ss(0.005, 0.03, q[:, 2]) * (1 - ss(0.04, 0.07, q[:, 2])) * (q[:, 1] < -0.08))  # brow
    for S in ("Left", "Right"):
        for tip in ctx["knuckles"][S]:
            d = np.linalg.norm(P - tip, axis=1)
            warm = np.maximum(warm, 0.8 * (1 - ss(0.010, 0.026, d)))
    col = mix(col, C("skin_warm") * np.array([1.05, 0.96, 0.92]), warm * 0.55)
    # scars: pale pinkish lines with darker rims
    front = head & (q[:, 1] < -0.03)
    segs = [(P, a, b, np.ones(n, bool)) for a, b in ctx["scars"]]
    segs += [(np.stack([q[:, 0], q[:, 2]], 1), a, b, front) for a, b in ctx.get("scars2d", [])]
    for Pp, a, b, msk in segs:
        d, t = seg_dist(Pp, a, b)
        d = np.where(msk, d, 1.0)
        L = float(np.linalg.norm(np.asarray(b) - np.asarray(a)))
        col = mix(col, C("skin_dark") * 0.8, (1 - ss(0.0016, 0.0036, d)) * 0.50)
        col = mix(col, np.array([0.30, 0.235, 0.17]), (1 - ss(0.0005, 0.0012, d)) * 0.60)
    if head.any():
        fr = head & (q[:, 1] < -0.06)
        for sx in (1.0, -1.0):
            de = np.sqrt((q[:, 0] - sx * 0.040) ** 2 + ((q[:, 2] + 0.004) / 0.8) ** 2)
            col = mix(col, C("skin_dark"), fr * (1 - ss(0.016, 0.032, de)) * 0.70)              # deep socket
            ub = np.exp(-(((q[:, 0] - sx * 0.046) / 0.030) ** 2 + ((q[:, 2] - 0.010) / 0.008) ** 2))
            col = mix(col, C("skin_dark"), fr * ub * 0.70)                                         # under the brow
            uc = np.exp(-(((q[:, 0] - sx * 0.074) / 0.026) ** 2 + ((q[:, 2] + 0.058) / 0.012) ** 2))
            col = mix(col, C("skin_dark"), fr * uc * 0.60)                                         # under the cheekbone
            lid = np.abs(q[:, 2] - 0.0002) < 0.0010                                               # upper lid line
            col = mix(col, np.array([0.10, 0.075, 0.055]), fr * lid * (1 - ss(0.010, 0.014, np.abs(q[:, 0] - sx * 0.040))) * 0.45)
            # crow's feet + bags
            cf = (np.abs(q[:, 0]) > 0.060) & (np.abs(q[:, 0]) < 0.085) & (np.abs(q[:, 2] + 0.004) < 0.022)
            wr = np.sin((q[:, 2] + 0.3 * np.abs(q[:, 0])) * 2 * math.pi / 0.008)
            col = mix(col, C("skin_dark"), fr * cf * ss(0.75, 0.98, wr) * 0.35)
            bag = np.abs(np.sqrt((q[:, 0] - sx * 0.040) ** 2 + (q[:, 2] + 0.006) ** 2) - 0.020)
            col = mix(col, C("skin_dark"), fr * (q[:, 2] < -0.012) * (1 - ss(0.0015, 0.0045, bag)) * 0.40)
            d_nl, _ = seg_dist(np.stack([q[:, 0], q[:, 2]], 1), np.array([sx * 0.030, -0.052]),
                               np.array([sx * 0.056, -0.112]))
            col = mix(col, C("skin_dark") * 0.85, fr * (q[:, 1] < -0.10) * (1 - ss(0.003, 0.011, d_nl)) * 0.80)
        # forehead wrinkles + the vertical furrow between the brows
        fw = (q[:, 2] > 0.040) & (q[:, 2] < 0.085) & (q[:, 1] < -0.04)
        wr_ = np.sin(q[:, 2] * 2 * math.pi / 0.0105 + 0.6 * np.sin(q[:, 0] * 40.0))
        col = mix(col, C("skin_dark"), head * fw * ss(0.78, 0.98, wr_) * (1 - ss(0.05, 0.09, np.abs(q[:, 0]))) * 0.65)
        fur_ = (1 - ss(0.0015, 0.0045, np.abs(q[:, 0]))) * (q[:, 2] > -0.004) * (q[:, 2] < 0.046) * (q[:, 1] < -0.09)
        col = mix(col, C("skin_dark") * 0.7, head * fur_ * 0.85)                                 # deep crease between the brows
        lipl = np.sqrt((q[:, 0] / 0.060) ** 2 + ((q[:, 1] + 0.156) / 0.030) ** 2 + ((q[:, 2] + 0.110) / 0.021) ** 2)
        lipu = np.sqrt((q[:, 0] / 0.050) ** 2 + ((q[:, 1] + 0.148) / 0.021) ** 2 + ((q[:, 2] + 0.088) / 0.0145) ** 2)
        col = mix(col, C("lip"), head * (1 - ss(0.85, 1.15, np.minimum(lipl, lipu))) * (q[:, 1] < -0.125) * 0.55)
        mz = -0.0975 - 0.008 * (q[:, 0] / 0.046) ** 2          # scowling mouth line, corners down
        mouth = (1 - ss(0.0018, 0.0036, np.abs(q[:, 2] - mz))) * (1 - ss(0.042, 0.050, np.abs(q[:, 0]))) * (q[:, 1] < -0.12)
        col = mix(col, np.array([0.08, 0.06, 0.05]), head * mouth * 0.90)
        for sx in (1.0, -1.0):
            dn = np.linalg.norm((q - np.array([sx * 0.021, -0.152, -0.064])) / np.array([1.0, 1.4, 1.0]), axis=1)
            col = mix(col, np.array([0.09, 0.07, 0.06]), head * (1 - ss(0.0045, 0.0080, dn)) * 0.85)
        # stubble where the hair / beard meets the skin
        stub = ss(0.45, 0.75, vnoise(P, 520.0, 9))
        hl_zone = head * ss(0.035, 0.070, q[:, 2]) * (q[:, 1] > -0.10)
        col = mix(col, np.array([0.17, 0.15, 0.11]), hl_zone * (0.2 + 0.25 * stub))
        jaw = head * ss(-0.100, -0.128, q[:, 2]) * (np.abs(np.arctan2(q[:, 0], -q[:, 1])) < 1.6)
        col = mix(col, np.array([0.12, 0.100, 0.075]), jaw * (0.15 + 0.20 * stub))
    for S in ("Left", "Right"):
        for tip, nback in ctx["tips"][S]:
            d = np.linalg.norm(P - tip, axis=1)
            nail = (1 - ss(0.010, 0.016, d)) * ((N @ nback) > -0.2)
            col = mix(col, np.array([0.30, 0.25, 0.16]), nail * 0.85)
    return col


def p_eye(P, N, aux, ao, cv, ctx, pid):
    """Narrowed, angry, deep-set eye: only a slit shows between the lids (painted onto the eyeball, so it reads the
    same whatever the decimated lids do) - the upper lid covers the top third of the iris and slants down toward the
    nose; dim sclera sliver, amber iris with a black pupil and one small glint; dark lid shadow above and below."""
    o, s = ctx["head_o"], ctx["head_s"]
    q = (P - o) / s
    sx = np.where(q[:, 0] > 0, 1.0, -1.0)
    dx = q[:, 0] - sx * 0.040
    dz = q[:, 2] + 0.0052                     # iris centre a little low: looking down
    r = np.sqrt(dx ** 2 + dz ** 2)
    col = np.tile(np.array([0.40, 0.355, 0.27]), (len(P), 1))          # dim sclera (renders ~#a89878)
    col = mix(col, C("eye"), 1 - ss(0.0042, 0.0054, r))
    col = mix(col, np.array([0.05, 0.04, 0.03]), 1 - ss(0.0016, 0.0024, r))
    col = mix(col, np.array([0.30, 0.17, 0.06]), (1 - ss(0.0048, 0.0058, r)) * ss(0.0040, 0.0050, r))
    col = mix(col, np.array([0.92, 0.80, 0.55]), 1 - ss(0.0005, 0.0010, np.sqrt((dx + 0.0016) ** 2 + (dz - 0.0006) ** 2)))
    # lids: the visible slit between upper(dx) and lower(dx); inward (toward the nose) the upper lid drops - anger
    inward = -sx * dx / 0.0145                # +1 at the inner corner
    upper = -0.0034 - 0.0030 * (dx / 0.0145) ** 2 - 0.0012 * inward
    lower = -0.0098 + 0.0022 * (dx / 0.0145) ** 2
    slit = ss(-0.0004, 0.0004, upper - q[:, 2]) * ss(-0.0004, 0.0004, q[:, 2] - lower)
    lid = np.array([0.075, 0.058, 0.044])
    col = mix(lid, col, slit)
    col = mix(col, np.array([0.03, 0.022, 0.016]), ss(0.0012, 0.0, np.abs(q[:, 2] - upper)) * 0.85)   # lash line
    return col


def p_tusk(P, N, aux, ao, cv, ctx, pid):
    t = np.clip(aux[:, 0] / 0.050, 0, 1)
    col = mix(np.tile(C("tusk_base"), (len(P), 1)), C("tusk"), ss(0.10, 0.80, t))
    col = col * (0.95 + 0.06 * np.sin(aux[:, 0] * 420.0))[:, None]
    crack = ss(0.90, 0.97, 1 - np.abs(2 * fbm(P, 1.0, 2, 12, aniso=(60.0, 60.0, 240.0)) - 1))
    return mix(col, np.array([0.34, 0.27, 0.19]), crack * 0.35)


# --------------------------------------------------------------------------- hair, beard, fur

def p_hair(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    names = names_of(ctx, pid)
    col = np.tile(C("hair"), (n, 1))
    braid = np.char.startswith(names, "braid")
    back = flow_noise(P, np.array([0.0, 1.0, -0.6]), 10.0, 220.0, seed=21)     # slicked back
    col = col * (0.75 + 0.65 * back)[:, None]
    # braids: a three-strand plait - chevrons (one V per crossing, 3 strands around), each strand lobe lit on top
    # and dark in the groove, wet highlights on the lobes; the plaits are a lighter dark brown than the scalp hair
    u, v = aux[:, 0], aux[:, 1]
    P_ = 0.032
    w3 = np.mod(v * 3.0, 1.0)
    ph = np.mod(u / P_ + np.abs(w3 - 0.5) * 1.1 + np.floor(v * 3.0) / 3.0, 1.0)
    lobe = np.sin(np.pi * ph)
    bcol = C("hair") * 1.75 * (0.45 + 0.75 * lobe)[:, None]
    bcol = mix(bcol, np.array([0.40, 0.37, 0.34]), (ss(0.80, 0.97, lobe) * ss(0.4, 0.8, back)) * 0.45)
    bcol = np.where(((ph < 0.07) | (ph > 0.93))[:, None], bcol * 0.30, bcol)
    col = np.where(braid[:, None], bcol, col)
    sheen = ss(0.45, 0.85, back) * ss(0.1, 0.7, N @ unit(np.array(SP.LIGHT)))
    col = mix(col, np.array([0.30, 0.30, 0.33]), sheen * 0.40)
    return col


def p_beard(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    col = np.tile(C("beard"), (n, 1))
    st = flow_noise(P, np.array([0.0, -0.2, -1.0]), 12.0, 260.0, seed=23)
    col = col * (0.70 + 0.55 * st)[:, None]
    grey = ss(0.6, 0.85, fbm(P, 30.0, 2, 24))
    col = mix(col, np.array([0.40, 0.37, 0.33]), grey * 0.30)
    col = mix(col, np.array([0.14, 0.11, 0.09]), (1 - ao) * 0.5)
    return col


def p_fur(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    col = np.tile(C("fur"), (n, 1))
    strands = flow_noise(P, np.array([0, 0, 1.0]), 8.0, 110.0, seed=31, oct_=3)
    fine = flow_noise(P, np.array([0, 0, 1.0]), 18.0, 300.0, seed=32, oct_=2)
    col = mix(col, C("fur_tip"), ss(0.45, 0.85, strands) * 0.65)
    col = col * (0.68 + 0.62 * fine)[:, None]
    f1, f2 = texproj.voronoi(P * np.array([1.0, 1.0, 0.40]), freq=20.0, seed=33)
    col = col * (1 - 0.32 * (1 - ss(0.0, 0.014, f2 - f1)))[:, None]
    tip = ss(0.80, 1.0, aux[:, 1]) + (1 - ss(0.0, 0.08, aux[:, 1])) * 0.6
    col = mix(col, C("fur_tip") * 1.12, np.clip(tip, 0, 1) * 0.40)
    grey = ss(0.74, 0.88, fbm(P, 10.0, 2, 34))
    g = col.mean(1, keepdims=True)
    col = mix(col, np.repeat(g, 3, 1) * 1.2, grey * 0.4)
    return col


# --------------------------------------------------------------------------- armour, leather, metal

PLATE_W = {"cuirass": 0.086, "spaulder": 0.086, "rerebrace": 0.050, "bracer": 0.044, "skirt": 0.080}   # metres
ROW_H = {"cuirass": 0.13, "spaulder": 0.10, "rerebrace": 0.10, "bracer": 0.07, "skirt": 0.13}
PER_PLATE = ("cuirass", "spaulder")      # separate-plate pieces: aux u = plate index + across fraction


def p_lamellar(P, N, aux, ao, cv, ctx, pid):
    """Lamellar: rows of small plates, each row overlapping the one below.  The relief is painted per plate: a dark
    shadow band under the row above, a lit top edge, the face darkening downward, a bevelled left/right edge and a
    dark gap, rounded lower corners, a worn copper lip, rivets, and wet speckle."""
    n = len(P)
    names = names_of(ctx, pid)
    w = np.full(n, 0.055)
    rh = np.full(n, 0.10)
    for k, v in PLATE_W.items():
        sel = np.char.startswith(names, k)
        w[sel] = v
        rh[sel] = ROW_H[k]
    u, v = aux[:, 0], aux[:, 1]
    per = np.zeros(n, bool)
    for k in PER_PLATE:
        per |= np.char.startswith(names, k)
    u = np.where(per, u * w, u)                  # plate units -> metres, so one formula serves both
    # skirt rows carry two plate courses per sheet (top / bottom half)
    sk = np.char.startswith(names, "skirt")
    v = np.where(sk, np.mod(v * 2.0, 1.0), v)
    stag = np.where(sk & (aux[:, 1] > 0.5), 0.5, 0.0)
    iu = np.floor(u / w + stag)
    fu = u / w + stag - iu
    h = hash1(iu + 31.0 * np.round(P[:, 2] * 12.0) + 7.0 * pid, 3)
    h2 = hash1(iu * 3.1 + 17.0 * np.round(P[:, 2] * 12.0) + pid, 5)
    col = mix(np.tile(C("plate_iron"), (n, 1)), C("plate_leather"), ss(0.55, 0.95, h) * 0.75)
    col = col * (0.88 + 0.22 * h2)[:, None]
    col = col * (0.90 + 0.18 * fbm(P, 22.0, 3, 51))[:, None]
    rust = ss(0.64, 0.82, fbm(P, 30.0, 3, 52))
    col = mix(col, C("rust"), rust * 0.40)
    # relief: lit top edge, face darkening downward, shadow under the row above
    face = 1.30 - 0.55 * ss(0.18, 1.0, v)
    col = col * face[:, None]
    top_edge = ss(0.13, 0.17, v) * (1 - ss(0.19, 0.25, v))
    col = mix(col, np.array([0.66, 0.52, 0.34]), top_edge * 0.60)          # wet lit edge
    col = col * (0.22 + 0.78 * ss(0.06, 0.15, v))[:, None]
    # plate sides: light bevel on the left, dark on the right, a black gap between plates
    col = col * (1 + 0.50 * (1 - ss(0.02, 0.10, fu)) - 0.45 * (1 - ss(0.02, 0.12, 1 - fu)))[:, None]
    tilt = hash1(iu * 5.3 + 11.0 * np.round(P[:, 2] * 12.0) + pid, 9) - 0.5           # plate-to-plate tilt in tone
    col = col * (1 + 0.30 * tilt * (1 - 2 * v))[:, None]
    gap = (1 - ss(0.0, 0.025, fu)) + (1 - ss(0.0, 0.025, 1 - fu))
    col = col * (1 - 0.80 * np.clip(gap, 0, 1))[:, None]
    # rounded lower corners (the gap opens there) and the worn copper lip along the bottom edge
    cr = 0.22
    cx_ = np.clip(fu, cr, 1 - cr)
    cz_ = 1 - cr * w / rh
    outc = (v > cz_) & (np.sqrt(((fu - cx_) * w) ** 2 + ((v - cz_) * rh) ** 2) > cr * w)
    col = np.where(outc[:, None], col * 0.25, col)
    lip = ss(0.88, 0.93, v) * (1 - ss(0.96, 0.99, v)) * (~outc)
    col = mix(col, np.array([0.50, 0.33, 0.17]), lip * 0.28)
    col = col * (1 - 0.6 * ss(0.985, 1.0, v))[:, None]
    scratch = ss(0.90, 0.97, 1 - np.abs(2 * fbm(P, 1.0, 2, 53, aniso=(40.0, 200.0, 200.0)) - 1))
    col = mix(col, np.array([0.42, 0.36, 0.30]), scratch * 0.30)
    # rivets: two below the top edge, one low in the middle
    for fu0, v0 in ((0.24, 0.27), (0.76, 0.27), (0.5, 0.82)):
        dd = np.sqrt(((fu - fu0) * w) ** 2 + ((v - v0) * rh) ** 2)
        rim = (1 - ss(0.0048, 0.0070, dd)) * ss(0.0032, 0.0048, dd)
        col = mix(col, np.array([0.05, 0.04, 0.035]), rim * 0.75)
        head = 1 - ss(0.0024, 0.0042, dd)
        hl = 1 - ss(0.0005, 0.0020, np.sqrt(((fu - fu0) * w + 0.0011) ** 2 + ((v - v0) * rh - 0.0011) ** 2))
        col = mix(col, C("rivet"), head * 0.85)
        col = mix(col, np.array([0.85, 0.74, 0.55]), hl * 0.65)
    # wet: small bright droplets and a faint sheen on the lit top of each plate
    drop = ss(0.80, 0.90, vnoise(P, 260.0, 57)) * ss(0.2, 0.6, fbm(P, 6.0, 2, 58))
    col = mix(col, np.array([0.55, 0.55, 0.56]), drop * 0.45)
    col = mix(col, np.array([0.40, 0.36, 0.32]), ss(0.18, 0.40, v) * (1 - ss(0.40, 0.65, v)) * 0.12)
    return col


def gold_scroll(X):
    a = np.sin(X[:, 0] * 70.0 + 2.6 * np.sin(X[:, 2] * 55.0 + 1.3))
    b = np.sin(X[:, 2] * 62.0 + 2.2 * np.sin(X[:, 0] * 48.0))
    return 1 - ss(0.03, 0.09, np.minimum(np.abs(a * b), np.abs(a) * 0.9 + 0.08))


def p_gambeson(P, N, aux, ao, cv, ctx, pid):
    """Dark padded gambeson on his upper right chest: diamond quilting, an embossed / embroidered gold ornament
    that wears off toward the edges, wet speckle."""
    n = len(P)
    g = SP.GAMBESON
    col = np.tile(np.array([0.085, 0.072, 0.062]), (n, 1)) * (0.85 + 0.30 * fbm(P, 30.0, 2, 54))[:, None]
    qa = np.abs(np.mod((P[:, 0] + P[:, 2]) / 0.045, 1.0) - 0.5)
    qb = np.abs(np.mod((P[:, 0] - P[:, 2]) / 0.045, 1.0) - 0.5)
    col = col * (1 - 0.45 * (1 - ss(0.0, 0.06, np.minimum(qa, qb))))[:, None]
    col = col * (0.92 + 0.16 * ss(0.10, 0.45, np.minimum(qa, qb)))[:, None]
    border = np.minimum.reduce([P[:, 0] - g["x0"], g["x1"] - P[:, 0], P[:, 2] - g["z0"], g["z1"] - P[:, 2]])
    g0 = gold_scroll(P) * ss(0.004, 0.022, border) * (0.55 + 0.45 * ss(0.30, 0.62, fbm(P, 16.0, 2, 59)))
    g1 = gold_scroll(P + np.array([0.0, 0.0, 0.0028]))
    pc = mix(col, C("gold") * 0.95, g0 * 0.92)
    pc = pc * (1 + 0.45 * np.clip(g1 - g0, 0, 1) - 0.40 * np.clip(g0 - g1, 0, 1))[:, None]       # embossed
    dq = ss(0.82, 0.92, vnoise(P, 260.0, 57))
    return mix(pc, np.array([0.50, 0.50, 0.52]), dq * 0.30)


def p_leather(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    names = names_of(ctx, pid)
    col = np.tile(C("leather"), (n, 1))
    col = col * (0.86 + 0.26 * fbm(P, 9.0, 3, 41))[:, None]
    col = col * (0.95 + 0.08 * vnoise(P, 600.0, 42))[:, None]
    edge = 1 - ss(0.05, 0.18, np.minimum(aux[:, 1], 1 - aux[:, 1]))
    col = mix(col, C("leather_worn"), np.clip(ss(0.15, 0.6, cv) * 0.7 + edge * 0.5, 0, 1))
    scratch = ss(0.88, 0.96, 1 - np.abs(2 * fbm(P, 1.0, 2, 43, aniso=(25.0, 160.0, 160.0)) - 1))
    col = mix(col, C("leather_worn") * 1.15, scratch * 0.30)
    belt = names == "belt"
    stud = np.sqrt(((np.mod(aux[:, 0] / 0.07, 1.0) - 0.5) / 0.16) ** 2 + ((aux[:, 1] - 0.5) / 0.14) ** 2) < 1.0
    col = mix(col, C("rivet") * 0.8, belt * stud * 0.70)
    strap = np.char.startswith(names, "strap")
    riv = (np.abs(np.mod(aux[:, 0] / 0.06, 1.0) - 0.5) < 0.13) & (np.abs(aux[:, 1] - 0.5) < 0.18)
    col = mix(col, C("rivet"), strap * riv * 0.8)
    return col


def p_bronze(P, N, aux, ao, cv, ctx, pid):
    """Engraved bronze: the horn band pale gold, braid rings / ear rings dark bronze with a lit rim."""
    n = len(P)
    nm = names_of(ctx, pid)
    band = np.char.startswith(nm, "horn_band")
    ring = np.char.startswith(nm, "braid")
    base = np.where(band[:, None], np.array([0.330, 0.235, 0.110])[None, :], C("bronze")[None, :])   # worn gold band
    col = base * (0.80 + 0.30 * fbm(P, 30.0, 2, 61))[:, None]
    knot = np.abs(np.sin(aux[:, 0] * 260.0 + 3.0 * np.sin(aux[:, 1] * 2 * math.pi * 3.0)))
    col = mix(col, np.array([0.09, 0.07, 0.055]), (1 - ss(0.10, 0.30, knot)) * 0.75)        # engraving
    rim = ring * (1 - ss(0.0012, 0.0030, np.minimum(aux[:, 0], 0.030 - aux[:, 0])))
    col = mix(col, np.array([0.50, 0.44, 0.36]), np.clip(rim * 0.6 + ss(0.4, 0.9, cv) * 0.15, 0, 1))
    col = mix(col, np.array([0.12, 0.11, 0.09]), (1 - ao) * 0.5)
    return col


def p_iron(P, N, aux, ao, cv, ctx, pid):
    """Dark iron (buckle, chain, ring, strap buckles): ~#3a3632 on screen, only the lit edges catch light."""
    n = len(P)
    col = np.tile(np.array([0.180, 0.168, 0.155]), (n, 1))
    col = col * (0.88 + 0.20 * fbm(P, 12.0, 3, 82))[:, None]
    rust = np.clip(ss(0.60, 0.78, fbm(P, 18.0, 3, 83)) + (1 - ao) * 0.3, 0, 1)
    col = mix(col, C("rust") * 0.6, rust * 0.25)
    lit = ss(0.55, 0.85, N @ unit(np.array(SP.LIGHT)))
    return mix(col, np.array([0.36, 0.33, 0.29]), np.clip(ss(0.45, 0.90, cv) * lit, 0, 1) * 0.55)


def p_horn(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    u, v = aux[:, 0], aux[:, 1]
    t = np.clip(u / 0.46, 0, 1)
    col = mix(np.tile(C("horn"), (n, 1)), C("horn_tip"), ss(0.45, 1.0, t))
    # lengthwise streaks (in horn space: around = v, along = u) + faint growth rings
    Q = np.stack([np.cos(v * 2 * math.pi) * 7.0, np.sin(v * 2 * math.pi) * 7.0, u * 9.0], 1)
    streak = texproj.fbm(Q, freq=1.0, octaves=3, seed=72)
    col = col * (0.72 + 0.42 * streak)[:, None]
    col = mix(col, np.array([0.13, 0.085, 0.055]), ss(0.52, 0.78, streak) * 0.75)          # dark streaks
    col = col * (0.96 + 0.05 * np.sin(u * 180.0))[:, None]
    inside = v < -0.5
    col[inside] = np.array([0.06, 0.045, 0.035])
    return col


# --------------------------------------------------------------------------- cloth, boots, runes

def p_cloth(base):
    def fn(P, N, aux, ao, cv, ctx, pid):
        n = len(P)
        names = names_of(ctx, pid)
        col = np.tile(C(base), (n, 1)) * (0.86 + 0.24 * fbm(P, 6.0, 3, 61))[:, None]
        weave = (np.sin(P[:, 0] * 900 + P[:, 1] * 900) * np.sin(P[:, 2] * 900)) * 0.03
        col = col * (1 + weave)[:, None]
        folds = flow_noise(P, np.array([0, 0, 1.0]), 3.0, 40.0, seed=62)
        col = col * (0.84 + 0.30 * folds)[:, None]
        if base == "cloth_red":
            fray = ss(0.0, 0.10, aux[:, 0] - np.max(aux[:, 0]) + 0.10)
            col = mix(col, np.array([0.20, 0.10, 0.08]), fray * 0.5)
            col = mix(col, np.array([0.30, 0.16, 0.12]), ss(0.65, 0.85, fbm(P, 14.0, 2, 63)) * 0.30)   # worn
        else:
            col = mix(col, np.array([0.28, 0.24, 0.18]), (1 - ss(0.25, 0.60, P[:, 2])) * 0.35)   # dirt on the shins
        return col
    return fn


def p_boot(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    col = np.tile(C("boot"), (n, 1)) * (0.88 + 0.24 * fbm(P, 10.0, 3, 51))[:, None]
    band = np.mod((P[:, 2] + 0.35 * (P[:, 1] + 0.1)) / 0.055, 1.0)
    strap = (band < 0.30) & (P[:, 2] > 0.06)
    col = mix(col, C("leather_worn") * 0.9, strap * 0.5)
    col = mix(col, np.array([0.08, 0.06, 0.04]), ((band < 0.04) | ((band > 0.28) & (band < 0.32))) * (P[:, 2] > 0.06) * 0.6)
    mud = 1 - ss(0.025, 0.075, P[:, 2] + 0.02 * fbm(P, 30.0, 2, 52))
    col = mix(col, np.array([0.28, 0.25, 0.20]), mud * 0.6)
    return mix(col, C("leather_worn"), ss(0.2, 0.6, cv) * 0.5)


def p_rune(P, N, aux, ao, cv, ctx, pid):
    n = len(P)
    u, v = aux[:, 0], aux[:, 1]
    col = np.tile(np.array([0.22, 0.30, 0.24]), (n, 1))
    strokes = np.minimum.reduce([np.abs(u - 0.5), np.abs(v - (0.2 + 0.6 * u)), np.abs((u - 0.2) - 0.4 * v),
                                 np.abs(v - 0.8) + (u > 0.7)])
    return mix(col, C("rune"), 1 - ss(0.05, 0.10, strokes))


PAINTERS = {
    "skin": p_skin, "eye": p_eye, "tusk": p_tusk, "hair": p_hair, "beard": p_beard, "fur": p_fur,
    "leather": p_leather, "lamellar": p_lamellar, "bronze": p_bronze, "iron": p_iron, "horn": p_horn,
    "cloth_dark": p_cloth("cloth_dark"), "cloth_red": p_cloth("cloth_red"), "boot": p_boot, "rune": p_rune,
    "gambeson": p_gambeson,
}
AO_K = {"skin": 1.0, "eye": 0.12, "tusk": 0.25, "hair": 0.8, "beard": 0.7, "fur": 1.0, "leather": 0.9,
        "lamellar": 0.9, "bronze": 0.7, "iron": 0.8, "horn": 0.6, "cloth_dark": 1.0, "cloth_red": 0.9, "boot": 0.9,
        "rune": 0.0, "gambeson": 1.0, "card": 0.0}
LIGHT_K = {c: 1.0 for c in CLASSES} | {"rune": 0.15, "eye": 0.5}


def paint(P, N, cls, pid, aux, ao, cv, ctx, log=print):
    n = len(P)
    col = np.zeros((n, 3))
    for name, fn in PAINTERS.items():
        m = cls == CID[name]
        if not m.any():
            continue
        col[m] = fn(P[m], N[m], aux[m], ao[m], cv[m], ctx, pid[m])
        log("  painted", name, int(m.sum()))
    Lw = unit(np.array(SP.LIGHT, float))
    lk = np.array([LIGHT_K[c] for c in CLASSES])[cls]
    ak = np.array([AO_K[c] for c in CLASSES])[cls]
    ak = np.where(np.char.startswith(names_of(ctx, pid), "cloak_fringe"), 0.25, ak)   # thin locks: AO would blacken them
    qh = (P - ctx["head_o"]) / ctx["head_s"]
    ears = (cls == CID["skin"]) & (P[:, 2] > 1.82) & (np.abs(qh[:, 0]) > 0.105)
    ak = np.where(ears, 0.35, ak)                                                       # thin ears likewise
    hands = (cls == CID["skin"]) & (P[:, 2] < 1.15)
    ak = np.where(hands, 0.45, ak)                                  # hands: same skin as the face, not sooty
    wrap = np.clip(N @ Lw * 0.5 + 0.5, 0, 1)
    shade = 0.70 + 0.40 * wrap ** 1.4 + 0.04 * np.clip(N[:, 2], 0, 1)
    shade = np.where(cls == CID["skin"], 0.52 + 0.68 * wrap ** 1.5 + 0.04 * np.clip(N[:, 2], 0, 1), shade)
    shade = 1 + (shade - 1) * lk
    tint = 1 + np.outer((wrap - 0.5) * lk * np.where(cls == CID["skin"], 0.25, 1.0), np.array([0.07, 0.02, -0.07]))
    col = col * shade[:, None] * tint
    occ = 0.40 + 0.60 * np.clip(ao, 0, 1) ** 0.85
    col = col * (1 + (occ - 1) * ak)[:, None]
    edge = np.clip(cv, -1, 1)
    cav = np.where(cls == CID["skin"], 0.40, 0.12)
    col = col * (1 + (0.10 * np.clip(edge, 0, 1) - cav * np.clip(-edge, 0, 1)) * ak)[:, None]
    brush = flow_noise(P, np.array([0.2, 0.1, 1.0]), 6.0, 45.0, seed=7)
    col = col * (0.965 + 0.07 * brush)[:, None]
    # fine detail taken from the owner's painting (de-lit), see orc_paintref
    import orc_paintref as PR
    col = PR.apply(np.clip(col, 0, 1), P, N, cls, pid, aux, ctx, CID, names_of, log=log)
    # skin: soft cap on the bright end - only true highlights pass ~#8a6a45 on screen under the game sun
    sk = cls == CID["skin"]
    if sk.any():
        L = col[sk] @ np.array([0.299, 0.587, 0.114])
        knee, cap = SKIN_KNEE, SKIN_CAP
        Lc = np.where(L > knee, knee + (cap - knee) * np.tanh((L - knee) / (cap - knee)), L)
        col[sk] = col[sk] * (Lc / np.maximum(L, 1e-6))[:, None]
    return np.clip(col, 0, 1)


SKIN_KNEE, SKIN_CAP = 0.300, 0.345      # albedo luminance (the face renders ~1.25x its albedo under the sun)


# --------------------------------------------------------------------------- strand cards (alpha-tested)

CARD_GRID = 4
CARD_KINDS = ["fur"] * 6 + ["hair"] * 4 + ["beard"] * 4 + ["fur"] * 2      # cell -> kind (row-major, top row first)
CARD_COLORS = {   # root, tip (albedo), wet / grey streak colour, strands per cell, root width px (at 256), tip points
    "fur": ((0.070, 0.050, 0.036), (0.105, 0.076, 0.054), (0.30, 0.23, 0.16), 170, 3.2, 5),
    "hair": ((0.070, 0.055, 0.046), (0.160, 0.128, 0.108), (0.36, 0.34, 0.33), 150, 2.4, 2),
    "beard": ((0.050, 0.040, 0.034), (0.215, 0.198, 0.180), (0.34, 0.32, 0.30), 230, 2.6, 2),
}


def card_atlas(size=1024, seed=91):
    """Strand-clump atlas for the alpha-tested cards (fur edge / ruff / pelt clumps, wet hair strands, the greying
    goatee): tapered strands from a root band at the top of each cell converging into 1-3 points at the bottom,
    dark at the root and lighter / greyer at the tips; colour bled into the transparent texels for clean mips."""
    from PIL import Image, ImageDraw
    from scipy import ndimage as ndi
    rng = np.random.default_rng(seed)
    S = size * 2
    cell = S // CARD_GRID
    rgb = Image.new("RGB", (S, S), (0, 0, 0))
    alp = Image.new("L", (S, S), 0)
    dr, da = ImageDraw.Draw(rgb), ImageDraw.Draw(alp)
    for ci, kind in enumerate(CARD_KINDS):
        cx0, cy0 = (ci % CARD_GRID) * cell, (ci // CARD_GRID) * cell
        root_c, tip_c, streak_c, nst, w0, ntips = CARD_COLORS[kind]
        tips = [(cx0 + cell * rng.uniform(0.30, 0.70), cy0 + cell * rng.uniform(0.80, 0.97)) for _ in range(ntips)]
        for _ in range(nst):
            rx = cx0 + cell * np.clip(rng.normal(0.5, 0.17), 0.06, 0.94)
            ry = cy0 + cell * rng.uniform(0.0, 0.10)
            tx, ty = tips[rng.integers(len(tips))]
            f = rng.uniform(0.55, 1.0)                         # strand length fraction toward its tip point
            tx = rx + (tx - rx) * f + rng.normal(0, cell * 0.03)
            ty = ry + (ty - ry) * f
            bend = rng.normal(0, cell * 0.05)
            tint = rng.uniform(0.80, 1.20)
            streak = rng.random() < 0.18
            n = 14
            pts = []
            for k in range(n + 1):
                t = k / n
                x = rx + (tx - rx) * t + bend * math.sin(math.pi * t)
                y = ry + (ty - ry) * t
                pts.append((x, y, t))
            for k in range(n):
                (x0, y0, t0), (x1, y1, t1) = pts[k], pts[k + 1]
                tm = 0.5 * (t0 + t1)
                c = np.array(root_c) + (np.array(tip_c) - np.array(root_c)) * tm ** 0.8
                if streak or kind == "fur":     # fur: lit mid-length, darker root and tips
                    c = c + (np.array(streak_c) - c) * (0.55 if streak else 0.30) * math.sin(math.pi * tm)
                c = np.clip(c * tint, 0, 1)
                wpx = max(1, int(round(w0 * 2 * (1 - 0.8 * tm))))
                dr.line([(x0, y0), (x1, y1)], fill=tuple(int(v * 255) for v in c), width=wpx)
                da.line([(x0, y0), (x1, y1)], fill=255, width=wpx)
    rgb = np.asarray(rgb.resize((size, size), Image.LANCZOS), np.float32) / 255.0
    a = np.asarray(alp.resize((size, size), Image.LANCZOS), np.float32) / 255.0
    # bleed colour outward into transparent texels (nearest covered texel)
    mask = a > 0.35
    idx = ndi.distance_transform_edt(~mask, return_distances=False, return_indices=True)
    rgb = rgb[idx[0], idx[1]]
    return np.dstack([rgb, np.clip(a * 1.25, 0, 1)])


def card_cells(kind):
    return [i for i, k in enumerate(CARD_KINDS) if k == kind]
