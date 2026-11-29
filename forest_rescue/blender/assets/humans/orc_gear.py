"""Gear of lf_orc_warden after the owner's painting: hair + braids with bronze rings, beard, tusks, ear
rings, lamellar armour (cuirass rows, layered shoulders - larger on the right -, rerebraces, bracers with small
rune inlays, two-row plated skirt), wide belt with buckle, iron ring, hanging straps and a red-brown cloth
strip, the drinking horn at the right hip, and the huge fur cloak over the back and right shoulder.

Lamellar rows are single-sided bands hugging the body (their inside is never seen from the game camera);
their aux (u = arc length around, v = 0 top .. 1 bottom) drives the painted plates, rivets and gaps."""
import math

import numpy as np

import hv2_drape as HD
import hv2_fit as F
import orc_geo as G
import spec_lf_orc_warden as SP
from frlib import sdf as fsdf
from frlib import texproj

Piece = G.Piece
unit = G.unit
ss = G.smoothstep
SIDES = G.SIDES


def orient(V, Fc, out_fn):
    """Faces wound so their normal points along out_fn(face centre)."""
    V = np.asarray(V, float)
    res = []
    for f in Fc:
        a, b, c = V[f[0]], V[f[1]], V[f[2]]
        n = np.cross(b - a, c - a)
        res.append(list(f) if n @ out_fn(V[list(f)].mean(0)) >= 0 else list(f)[::-1])
    return res


def radial(cy=0.035):
    return lambda p: np.array([p[0], p[1] - cy, 0.0])


def torso_weights(body_ref):
    """Transfer from the body, with arm / hand bones folded onto the shoulder girdle (lamellar must not stretch
    with the upper arm)."""
    def fn(V):
        out = []
        for w in G.transfer(V, *body_ref):
            d = {}
            for k, v in w.items():
                side = "Left" if k.startswith("Left") else ("Right" if k.startswith("Right") else None)
                if side and not k.endswith(("UpperLeg", "LowerLeg", "Foot", "Toes", "Shoulder")):
                    d[f"{side}Shoulder"] = d.get(f"{side}Shoulder", 0) + 0.4 * v
                    d["UpperChest"] = d.get("UpperChest", 0) + 0.6 * v
                else:
                    d[k] = d.get(k, 0) + v
            out.append(d)
        return out
    return fn


# --------------------------------------------------------------------------- head: hair, beard, tusks, rings

# hairline height (head frame, eye level = 0) by |azimuth| from the face: pulled back off the forehead, temples, the
# ear roots (the ears themselves are carved free of the shell), then down behind them to the nape
HAIRLINE = ([0.0, 0.80, 1.15, 1.32, 1.95, 2.18, 2.50, math.pi], [0.106, 0.096, 0.064, 0.040, 0.024, -0.070, -0.170,
                                                                   -0.215])


def hair(body):
    """Long dark hair pulled back off the forehead: volume on top and at the back, strand grooves running back over
    the skull, hanging down the nape behind the neck (the braids grow out of it behind the ears).  The shell is built
    over the skull without the ears, and the pointed ears are carved free so they come out of the hair."""
    o, s = G.head_frame()
    lo = o + np.array([-0.225, -0.20, -0.30])
    hi = o + np.array([0.225, 0.26, 0.24])
    fld = F.Field(lo, hi, 0.0028)
    skull = F.Field(lo, hi, 0.0028)
    ears = []
    for p in G.head_parts():
        if p.name in ("ear", "earlobe"):
            ears.append(p)
        elif p.name in ("cranium", "occiput", "forehead", "neck", "throat"):
            # only the skull volumes (the face lies below the hairline), with true distances well outside their
            # boxes (Field.apply only evaluates inside; the flattened brow capsules are not metric away from
            # themselves and would puff the hair out at the temples)
            skull.apply(F.Part(p.fn, p.lo - 0.07, p.hi + 0.07, bone=p.bone, label=p.label, k=p.k, op=p.op,
                               name=p.name))
    P = fld.points(np.zeros(3, int), fld.n)
    shp = P.shape[:3]
    Pf = P.reshape(-1, 3)
    dfull = body.sample(Pf).reshape(shp)
    db = skull.d
    dear = np.min(np.stack([e.fn(P) for e in ears]), 0)
    q = (P - o) / s
    aphi = np.abs(np.arctan2(q[..., 0], -q[..., 1]))
    hl = np.interp(aphi, *HAIRLINE)
    above = q[..., 2] - hl
    back = ss(1.9, 2.7, aphi)
    # wet hair pulled flat back over the crown (a thin layer), volume only at the back of the head and the nape
    t = 0.0015 + ss(0.0, 0.05, above) * (0.0045 + 0.020 * back * ss(0.04, -0.12, q[..., 2]))
    # strands pulled straight back: grooves along lines of constant angle about the front-back axis
    th = np.arctan2(q[..., 0], q[..., 2] + 0.05)
    wob = texproj.fbm(Pf * np.array([25.0, 8.0, 25.0]), freq=1.0, octaves=2, seed=41).reshape(shp)
    groove = np.sin(th * 22.0 + 3.0 * wob)
    t = t + 0.0018 * groove * ss(0.01, 0.05, above)
    t = t * (0.85 + 0.30 * wob)
    d = np.maximum(db - t, -dfull - 0.003)
    d = np.maximum(d, -above * s)
    z_cut = 1.80 - 0.07 * back
    d = np.maximum(d, (z_cut - P[..., 2]))
    d = F.smax(d, -(dear - 0.0045), 0.004)                  # ears stand free of the hair
    fld.d = d.astype(np.float32)
    return fld.mesh()


def beard(body):
    """Dark brown, greying beard: short along the jawline, a full scraggly goatee hanging from the chin in ragged
    strands, a thin moustache over the upper lip.  Lips and tusks stay free."""
    o, s = G.head_frame()
    lo = o + np.array([-0.140, -0.225, -0.36])
    hi = o + np.array([0.140, 0.06, -0.05])
    fld = F.Field(lo, hi, 0.0026)
    P = fld.points(np.zeros(3, int), fld.n)
    shp = P.shape[:3]
    Pf = P.reshape(-1, 3)
    db = body.sample(Pf).reshape(shp)
    q = (P - o) / s
    x, y, z = q[..., 0], q[..., 1], q[..., 2]
    aphi = np.abs(np.arctan2(x, -y))
    top = np.interp(aphi, [0.0, 0.35, 0.75, 1.15, 1.55], [-0.118, -0.120, -0.116, -0.098, -0.088])   # along the jaw
    bottom = np.interp(aphi, [0.0, 0.5, 1.0, 1.55], [-0.200, -0.190, -0.160, -0.115])
    below = top - z
    t = 0.0030 + 0.0170 * np.exp(-(x / 0.055) ** 2) * ss(0.0, 0.06, below)
    clump = texproj.fbm(Pf * np.array([60.0, 60.0, 25.0]), freq=1.0, octaves=2, seed=43).reshape(shp)
    t = t * (0.70 + 0.6 * clump) * ss(0.0, 0.045, below)      # soft top edge on the cheeks
    d = np.maximum(db - t, -db - 0.003)
    d = np.maximum(d, (aphi - 1.50) * 0.05)
    d = np.maximum(d, -below * s)
    d = np.maximum(d, (bottom - z) * s)                        # the shell stops at the jaw line
    # a short chin core for the goatee cards to grow from (the long pointed goatee itself is strand cards)
    gm = fsdf.round_cone(G.H((0.0, -0.130, -0.178)), G.H((0.0, -0.122, -0.214)), 0.040 * s, 0.026 * s)
    d = F.smin(d, gm.fn(P).astype(np.float32), 0.016)
    # thin moustache over the upper lip, drooping at the mouth corners (inside the tusks)
    for sx in (1.0, -1.0):
        for a_, b_, ra, rb in (((sx * 0.010, -0.172, -0.075), (sx * 0.036, -0.166, -0.084), 0.0050, 0.0045),
                               ((sx * 0.036, -0.166, -0.084), (sx * 0.044, -0.160, -0.106), 0.0045, 0.0025)):
            pr = fsdf.round_cone(G.H(a_), G.H(b_), ra * s, rb * s)
            d = F.smin(d, pr.fn(P).astype(np.float32), 0.004)
    # keep the lips and the tusks free
    lips = np.sqrt((x / 0.060) ** 2 + ((z + 0.099) / 0.024) ** 2) < 1.0
    d = np.where(lips & (y < -0.10), np.maximum(d, 0.003), d)
    for sx in (1.0, -1.0):
        tk = fsdf.round_cone(G.H((sx * 0.051, -0.176, -0.132)), G.H((sx * 0.066, -0.180, -0.070)), 0.019 * s, 0.006 * s)
        d = np.maximum(d, -tk.fn(P).astype(np.float32))
    fld.d = d.astype(np.float32)
    return fld.mesh()


def tusks():
    """Lower-jaw tusks: rooted outside the lower lip at the mouth corners, about 3 cm thick at the base, short -
    curving up and out to the bottom of the nostrils."""
    out = []
    o, s = G.head_frame()
    for sx in (1, -1):
        pts = np.array([G.H(p) for p in ((sx * 0.050, -0.172, -0.136), (sx * 0.053, -0.180, -0.122),
                                         (sx * 0.058, -0.186, -0.098), (sx * 0.063, -0.184, -0.082),
                                         (sx * 0.067, -0.178, -0.072))])
        V, Fc, aux = G.tube_aux(pts, [0.0155 * s, 0.0158 * s, 0.0128 * s, 0.0078 * s, 0.0018], sides=9)
        out.append(Piece(f"tusk_{'l' if sx > 0 else 'r'}", V, Fc, "tusk", [{"Head": 1.0}] * len(V), aux))
    return out


def eyes():
    """Eyeballs as their own meshes in the sockets (amber iris, lit sclera sliver between the narrowed lids)."""
    o, s = G.head_frame()
    out = []
    for sx in (1, -1):
        V, Fc = G.sphere_mesh(G.H((sx * 0.040, -0.1030, -0.004)), np.array((0.0165, 0.0102, 0.0120)) * s)
        pc = Piece(f"eye_{'l' if sx > 0 else 'r'}", V, Fc, "eye", [{"Head": 1.0}] * len(V))
        pc.oriented = True
        out.append(pc)
    return out


def ear_rings():
    """Round bronze rings through the lobe and the lower rim of each ear (real tori, hanging)."""
    out = []
    for sx in (1, -1):
        for k, (c, R, r) in enumerate((((sx * 0.100, -0.002, -0.068), 0.0125, 0.0030),
                                       ((sx * 0.122, 0.020, -0.046), 0.0105, 0.0026))):
            V, Fc = G.torus_mesh(G.H(c), (sx * 0.85, -0.45, 0.10), R, r, nu=12, nv=6, ref=(0, 0, 1))
            out.append(Piece(f"earring_{'l' if sx > 0 else 'r'}{k}", V, Fc, "bronze", [{"Head": 1.0}] * len(V)))
    return out


# --------------------------------------------------------------------------- braids

def braid_paths(env):
    """Each braid grows out of the hair behind the ear, passes under the ear behind the jaw, then lies on the
    front of the armour over the chest (kept a braid radius clear of the armour envelope below the jaw)."""
    from scipy.interpolate import CubicSpline
    paths = []
    for bd in SP.BRAIDS:
        sx = bd["side"]
        ctrl = [G.H(bd["start"]), G.H(bd["ear"])]
        xm, zm = bd["mid"]
        xe, ze = bd["end"]
        xn = 0.5 * (ctrl[1][0] + xm)
        for x, z, gap in ((xn, 1.850, 0.010), (xm, zm, 0.020), (0.5 * (xm + xe), 0.5 * (zm + ze), 0.022), (xe, ze, 0.022)):
            hit = G.cast_in(env, (x, -0.7, z), (0, 1.0, 0))
            y = (hit[1] if hit is not None else -0.25) - gap
            ctrl.append(np.array([x, y, z]))
        ctrl = np.array(ctrl)
        seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(ctrl, axis=0), axis=1))]
        cs = CubicSpline(seg, ctrl, bc_type="natural")
        n = int(seg[-1] / 0.0225) + 1
        pts = cs(np.linspace(0, seg[-1], n))
        for rnd in range(3):                 # keep a braid radius clear of the armour (not near the head)
            for i in range(len(pts)):
                if pts[i][2] > 1.86:
                    continue
                for _ in range(3):
                    dd = float(env.sample(pts[i][None])[0])
                    if dd >= 0.020:
                        break
                    pts[i] = pts[i] + G.grad(env, pts[i]) * (0.020 - dd)
            if rnd < 2:                      # relax the kinks the push leaves
                pts[1:-1] = 0.5 * pts[1:-1] + 0.25 * (pts[:-2] + pts[2:])
        paths.append((sx, pts))
    return paths


BRAID_SIDES = 6


def braids(env):
    """Two thick three-strand plaits per side: the tube wobbles side to side and swells once per crossing, so the
    plait's chevron outline reads even from the game camera; the weave itself is painted from aux (u = length,
    v = around).  Two or three engraved bronze rings each, unevenly spaced."""
    pieces = []
    rng = np.random.default_rng(13)
    for k, (sx, pts) in enumerate(braid_paths(env)):
        seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
        L = seg[-1]
        # resample finely (two samples per crossing) and wobble across the braid's face
        n = int(L / 0.016) + 1
        su = np.linspace(0, L, n)
        P = np.stack([np.interp(su, seg, pts[:, i]) for i in range(3)], 1)
        side = np.array([1.0, 0.0, 0.0])
        rad = []
        for i, sv in enumerate(su):
            f = sv / L
            r = 0.0225 - 0.0060 * f
            r *= 1.10 if i % 2 else 0.90
            if sv > L - 0.06:
                r *= max(0.22, (L - sv) / 0.06)
            if 0 < i < n - 1:
                P[i] = P[i] + side * (0.0045 if i % 2 else -0.0045) * (1 - f * 0.5)
            rad.append(r)
        rad[-1] = 0.003
        V, Fc, aux = G.tube_aux(P, rad, sides=BRAID_SIDES)
        W = []
        for p in V:
            sv = float(su[int(np.argmin(np.linalg.norm(P - p, axis=1)))])
            h = 1 - ss(0.05, 0.20, sv)
            w = {"Head": h * 0.8, "Neck": h * 0.2, "UpperChest": (1 - h) * (0.65 if p[2] > 1.55 else 0.45),
                 "Chest": (1 - h) * (0.35 if p[2] > 1.55 else 0.55)}
            W.append({a: b for a, b in w.items() if b > 1e-3})
        pieces.append(Piece(f"braid{k}", V, Fc, "hair", W, aux))
        fs = [0.30 + rng.uniform(-0.04, 0.04), 0.52 + rng.uniform(-0.05, 0.05)]
        if k % 2 == 0:
            fs.append(0.78 + rng.uniform(-0.04, 0.04))
        for j, f in enumerate(fs):
            i = int(np.clip(np.searchsorted(su, f * L), 1, n - 2))
            c = P[i]
            tdir = unit(P[i + 1] - P[i - 1])
            rr = max(rad[i], rad[i - 1], rad[i + 1]) * 1.04 + 0.004
            Vr, Fr, ar = G.tube_aux(np.array([c - tdir * 0.015, c + tdir * 0.015]), rr, sides=10)
            wv = W[min(i * BRAID_SIDES, len(W) - 1)]
            pieces.append(Piece(f"braid{k}_ring{j}", Vr, Fr, "bronze", [wv] * len(Vr), ar))
    return pieces


# --------------------------------------------------------------------------- lamellar

def band_rings(T, z_top, z_bot, off_top, off_bot, n):
    phis = np.linspace(-math.pi, math.pi, n, endpoint=False)
    V, aux = [], []
    Rm = float(np.mean(T.hull(np.full(n, 0.5 * (z_top + z_bot)), phis))) + off_top
    for z, off, v in ((z_top, off_top, 0.0), (z_bot, off_bot, 1.0)):
        r = T.hull(np.full(n, z), phis) + off
        for ph, rr in zip(phis, r):
            V.append([T.cx + rr * math.sin(ph), T.cy - rr * math.cos(ph), z])
            aux.append((ph * Rm, v))
    Fc = G.grid_faces(2, n, wrap=True)
    return np.array(V), Fc, np.array(aux)


def plate_row(edge_fn, nplates, name, cls, weights, rng, tilt=(0.002, 0.011), skip=None, bow=0.003):
    """One row of separate lamellar plates.  edge_fn(t, v) -> (point, outward normal, row tangent) for t in [0, 1]
    across the whole row and v = 0 (top) / 1 (bottom).  Each plate is 2 quads wide, its lower edge tilted out by a
    random amount and skewed a little sideways, so plates catch the light differently and the gaps between them
    are real.  aux = (plate index + across fraction, down fraction)."""
    V, Fc, aux, Ns = [], [], [], []
    for k in range(nplates):
        t0, t1 = (k + 0.035) / nplates, (k + 0.965) / nplates
        tm = 0.5 * (t0 + t1)
        if skip is not None and skip(edge_fn(tm, 0.5)[0]):
            continue
        tl = rng.uniform(*tilt)
        sk = rng.normal(0.0, 0.0025)
        tt = rng.normal(0.0, 0.0015)
        base = len(V)
        for v in (0.0, 1.0):
            for j, t in enumerate((t0, tm, t1)):
                q, n_, tg = edge_fn(t, v)
                q = q + n_ * (tt + (tl * v) + (bow if j == 1 else 0.0)) + tg * (sk * v)
                V.append(q)
                Ns.append(n_)
                aux.append((k + j * 0.5, v))
        Fc += [[base, base + 1, base + 4, base + 3], [base + 1, base + 2, base + 5, base + 4]]
    if not V:
        return None
    V = np.array(V)
    Ns = np.array(Ns)
    Fo = []
    for f in Fc:
        nf = np.cross(V[f[1]] - V[f[0]], V[f[2]] - V[f[0]])
        Fo.append(f if nf @ Ns[f].sum(0) >= 0 else f[::-1])
    W = weights(V) if callable(weights) else [weights] * len(V)
    pc = Piece(name, V, Fo, cls, W, np.array(aux))
    pc.oriented = True
    return pc


def gambeson_gap(p):
    """The padded gambeson panel on his upper right chest shows through the plates (as painted)."""
    g = SP.GAMBESON
    return g["x0"] < p[0] < g["x1"] and g["z0"] < p[2] < g["z1"] and p[1] < -0.02


def cuirass(T, body_ref):
    """Six overlapping rows of separate plates from the collar to the belt (about 8.5 x 12 cm each)."""
    C = SP.CUIRASS
    nr, ov = C["rows"], C["overlap"]
    hr = (C["z1"] - C["z0"] + (nr - 1) * ov) / nr
    rng = np.random.default_rng(61)
    out = []
    for k in range(nr):
        zb = C["z0"] + k * (hr - ov)
        zt = zb + hr
        zm = 0.5 * (zb + zt)
        circ = float(np.sum(T.hull(np.full(72, zm), np.linspace(-math.pi, math.pi, 72, endpoint=False)))) * 2 * math.pi / 72
        n = max(8, int(round((circ + 2 * math.pi * C["offset"]) / C["plate"])))

        # brick bond: even rows have a plate centred on the front line, odd rows a joint there (half a plate shift,
        # independent of each row's plate count)
        off = 0.5 - (math.floor(n / 2) + (0.5 if k % 2 == 0 else 0.0)) / n

        def edge(t, v, zt=zt, zb=zb, off=off):
            ph = -math.pi + 2 * math.pi * (t + off)
            z = zt + (zb - zt) * v
            r = float(T.hull(np.array([z]), np.array([ph]))[0]) + C["offset"] + C["flare"] * v
            nrm = np.array([math.sin(ph), -math.cos(ph), 0.0])
            return (np.array([T.cx + r * math.sin(ph), T.cy - r * math.cos(ph), z]), nrm,
                    np.array([math.cos(ph), math.sin(ph), 0.0]))
        pc = plate_row(edge, n, f"cuirass{k}", "lamellar", torso_weights(body_ref), rng, skip=gambeson_gap)
        if pc is not None:
            out.append(pc)
    return out


def arc_band(c, axis, out_dir, s0, s1, r0, r1, half_deg, n, name, weights, cls="lamellar"):
    """Partial cone frustum around `axis` from s0 to s1 (radius r0 -> r1), centred on out_dir."""
    axis = unit(axis)
    e1 = unit(out_dir - (out_dir @ axis) * axis)
    e2 = np.cross(axis, e1)
    V, aux = [], []
    angs = np.radians(np.linspace(-half_deg, half_deg, n))
    for sv, r, v in ((s0, r0, 0.0), (s1, r1, 1.0)):
        for a in angs:
            d = e1 * math.cos(a) + e2 * math.sin(a)
            V.append(c + axis * sv + d * r)
            aux.append((a * r0, v))
    V = np.array(V)
    Fc = G.grid_faces(2, n)
    Fc = orient(V, Fc, lambda p: (p - c) - ((p - c) @ axis) * axis)
    pc = Piece(name, V, Fc, cls, weights, np.array(aux))
    pc.oriented = True
    return pc


def spaulders(J):
    """Pauldrons: a plated cap over the shoulder top reaching in to the collar, then five stepped lames of separate
    plates down over the deltoid to the middle of the upper arm (the right one larger) - the shoulders are the
    widest point of the figure, as painted."""
    S_ = SP.SPAULDER
    out = []
    rng = np.random.default_rng(67)
    for S, s, sx in SIDES:
        k = S_["right_scale"] if S == "Right" else 1.0
        sh, el = J[f"{S}UpperArm"], J[f"{S}LowerArm"]
        axis = unit(el - sh)
        lateral = np.array([sx, 0.0, 0.30])
        # cap over the shoulder top: two shingled rows of plates running front to back, from the collar side out
        # to the first lame (no dome pole - from above it reads as rows of plates, not a disc)
        c = sh + np.array([-sx * 0.020, 0.0, S_["cap_lift"]])
        R = S_["radius"] * k
        for ri, (a0, a1) in enumerate(S_["cap_rows"]):
            def cap_edge(t, v, a0=a0, a1=a1, c=c, R=R, sx=sx):
                b = math.radians(-58.0 + 116.0 * t)
                a = math.radians(a0 + (a1 - a0) * v)
                d = np.array([sx * math.sin(a), -math.sin(b) * math.cos(a), math.cos(b) * math.cos(a)])
                d = d / np.linalg.norm(d)
                tg = np.array([0.0, -math.cos(b), -math.sin(b)])
                return c + d * R * (1.0 + 0.05 * ri), d, tg
            arc = math.radians(116.0) * R * math.cos(math.radians(0.5 * (a0 + a1)))
            out.append(plate_row(cap_edge, max(5, int(round(arc / S_["plate"]))), f"spaulder_cap_{s}{ri}", "lamellar",
                                 {f"{S}Shoulder": 0.65, f"{S}UpperArm": 0.35}, rng, tilt=(0.003, 0.010)))
        e1l = unit(lateral - (lateral @ axis) * axis)
        e2l = np.cross(axis, e1l)
        for li in range(S_["lames"]):
            s0 = S_["s0"] + li * S_["step"] * k
            s1 = s0 + S_["lame_h"] * k
            r0 = (S_["r0"] + S_["r_step"] * li) * k
            r1 = r0 + S_["flare"] * k
            half = math.radians(S_["half_deg"])
            n = max(5, int(round(2 * half * r0 / S_["plate"])))
            wu = min(0.45 + 0.13 * li, 0.95)

            def edge(t, v, s0=s0, s1=s1, r0=r0, r1=r1, half=half):
                ang = -half + 2 * half * t
                d = e1l * math.cos(ang) + e2l * math.sin(ang)
                sv = s0 + (s1 - s0) * v
                r = r0 + (r1 - r0) * v
                tg = -e1l * math.sin(ang) + e2l * math.cos(ang)
                return sh + axis * sv + d * r, d, tg
            out.append(plate_row(edge, n, f"spaulder_{s}{li}", "lamellar",
                                 {f"{S}Shoulder": 1 - wu, f"{S}UpperArm": wu}, rng, tilt=(0.003, 0.012)))
    return out


def front_point(T, x, z):
    """Point on the front of the body table at height z whose x is given, and its radial normal."""
    ph = math.asin(max(-0.95, min(0.95, (x - T.cx) / 0.25)))
    for _ in range(8):
        r = float(T.hull(np.array([z]), np.array([ph]))[0])
        ph = math.asin(max(-0.98, min(0.98, (x - T.cx) / max(r, 1e-3))))
    r = float(T.hull(np.array([z]), np.array([ph]))[0])
    return (np.array([T.cx + r * math.sin(ph), T.cy - r * math.cos(ph), z]),
            np.array([math.sin(ph), -math.cos(ph), 0.0]))


def baldric(T, body_ref):
    """The leather strap across the chest from his right shoulder, with two square iron buckles (as painted)."""
    Bd = SP.BALDRIC
    pts, nrm = [], []
    a, b = np.array(Bd["from"]), np.array(Bd["to"])
    for u in np.linspace(0, 1, 12):
        x, z = a + (b - a) * u
        q, n_ = front_point(T, x, z)
        pts.append(q + n_ * (SP.CUIRASS["offset"] + SP.CUIRASS["flare"] + 0.012))
        nrm.append(n_)
    pts, nrm = np.array(pts), np.array(nrm)
    sh = HD.strip("baldric", pts, nrm, Bd["width"])
    seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    aux = np.array([(seg[i], float(j)) for i in range(len(pts)) for j in range(2)])
    out = [Piece("baldric", sh.V, sh.faces(), "leather", torso_weights(body_ref), aux, solid=0.006)]
    for i, u in enumerate(Bd["buckles"]):
        j = int(u * (len(pts) - 1))
        c = pts[j] + nrm[j] * 0.008
        tg = unit(pts[min(j + 1, len(pts) - 1)] - pts[max(j - 1, 0)])
        out += buckle_frame(c, tg, nrm[j], 0.040, 0.050, 0.006, f"baldric_buckle{i}", torso_weights(body_ref))
    return out


def buckle_frame(c, along, normal, w, h, bar, name, weights):
    """Rectangular iron buckle: four bars (w along the strap, h across) and a prong."""
    along = unit(along)
    normal = unit(normal)
    across = unit(np.cross(normal, along))
    out = []
    bars = [(c + across * (h / 2), along, w), (c - across * (h / 2), along, w),
            (c + along * (w / 2), across, h), (c - along * (w / 2), across, h)]
    Vs, Fs = [], []
    for ctr, d, L in bars:
        ctr = np.asarray(ctr)
        e3 = unit(np.cross(d, normal))
        base = len(Vs)
        for sz in (-1, 1):
            for sy in (-1, 1):
                for sxx in (-1, 1):
                    Vs.append(ctr + d * sxx * (L / 2 + bar / 2) + e3 * sy * bar / 2 + normal * (sz * bar / 2))
        for f in ([0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]):
            Fs.append([base + q for q in f])
    V = np.array(Vs)
    Fs = orient(V, Fs, lambda p: p - c + normal * 0.002)
    W = weights(V) if callable(weights) else [weights] * len(V)
    pc = Piece(name, V, Fs, "iron", W, None, flat=True)
    pc.oriented = True
    out.append(pc)
    return out


def limb_band(body, A, B, t0, t1, off0, off1, n, name, weights_fn, cls="lamellar"):
    A, B = np.asarray(A, float), np.asarray(B, float)
    ax = unit(B - A)
    e1 = unit(np.cross(ax, (0, 1.0, 0)))
    e2 = np.cross(ax, e1)
    V, aux = [], []
    L = np.linalg.norm(B - A)
    for t, off, v in ((t0, off0, 0.0), (t1, off1, 1.0)):
        c = A + (B - A) * t
        for j in range(n):
            a = 2 * math.pi * j / n
            d = e1 * math.cos(a) + e2 * math.sin(a)
            V.append(G.cast_out(body, c, d, rmax=0.25) + d * off)
            aux.append((a * 0.075, v))
    V = np.array(V)
    Fc = G.grid_faces(2, n, wrap=True)
    Fc = orient(V, Fc, lambda p: (p - A) - ((p - A) @ ax) * ax)
    pc = Piece(name, V, Fc, cls, weights_fn(V), np.array(aux))
    pc.oriented = True
    return pc


def arm_bands(body, J, hand_bones):
    B = SP.ARM_BANDS
    out = []
    for S, s, sx in SIDES:
        sh, el, wr = J[f"{S}UpperArm"], J[f"{S}LowerArm"], J[f"{S}Hand"]
        for i, (t0, t1) in enumerate(B["upper"]):
            out.append(limb_band(body, sh, el, t0, t1, 0.012, 0.024, B["n"], f"rerebrace_{s}{i}",
                                 lambda V, S=S: [{f"{S}UpperArm": 1.0}] * len(V)))
        for i, (t0, t1) in enumerate(B["fore"]):
            def wf(V, S=S, el=el, wr=wr):
                ax = wr - el
                t = np.clip(((V - el) @ ax) / (ax @ ax), 0, 1.2)
                return [{f"{S}LowerArm": float(1 - 0.4 * ss(0.92, 1.02, tt)), f"{S}Hand": float(0.4 * ss(0.92, 1.02, tt))}
                        for tt in t]
            out.append(limb_band(body, el, wr, t0, t1, 0.011, 0.020, B["n"], f"bracer_{s}{i}", wf))
        # rune inlay on the back of the forearm (band 1): the faint glow the intro pulses during the drain
        d_, t_, n_ = hand_bones[S]["_frame"]
        dors = unit(-n_ - ((-n_) @ unit(wr - el)) * unit(wr - el))
        ax = unit(wr - el)
        side = np.cross(ax, dors)
        c = el + (wr - el) * 0.50
        surf = G.cast_out(body, c, dors, rmax=0.25) + dors * 0.019
        V, aux = [], []
        for i, u in enumerate(np.linspace(-0.026, 0.026, 3)):
            for j, w in enumerate(np.linspace(-0.017, 0.017, 3)):
                V.append(surf + ax * u + side * w - dors * (w * w) * 4.0)
                aux.append((j / 2, i / 2))
        V = np.array(V)
        Fc = orient(V, G.grid_faces(3, 3), lambda p, dors=dors: dors)
        out.append(Piece(f"rune_{s}", V, Fc, "rune", [{f"{S}LowerArm": 1.0}] * len(V), np.array(aux), flat=True))
        out[-1].oriented = True
    return out


def skirt(T):
    out = []
    for sd in SP.SKIRT:
        wfn = G.skirt_weights_fn(SP.SKIRT[0]["z_top"], T.cx, T.cy, sd["hem"], thigh=0.55)
        sh = HD.drape_skirt(sd["name"], T, None, sd["z_top"], lambda p, h=sd["hem"]: h + 0.02 * math.cos(p) ** 2,
                            -math.pi, math.pi, offset=sd["offset"], flare=sd["flare"], fit=None, nu=30, nv=3,
                            closed=True, weights_fn=wfn, ragged=0.0, slope=0.10, seed=5)
        nv, nu = sh.shape
        aux = np.zeros((nv * nu, 2))
        for i in range(nv):
            for j in range(nu):
                aux[i * nu + j] = ((j / nu) * 2 * math.pi * 0.36, i / (nv - 1))
        out.append(Piece(sd["name"], sh.V, sh.faces(), "lamellar", sh.weights, aux, solid=0.006))
    return out


def skirt_radius(T, z, phi):
    """Outer radius of the plated skirt at (z, phi) (for straps / strips lying on it)."""
    best = 0.0
    for sd in SP.SKIRT:
        if sd["hem"] - 0.01 <= z <= sd["z_top"]:
            v = (sd["z_top"] - z) / (sd["z_top"] - sd["hem"])
            r = float(T.hull(np.array([z]), np.array([phi]))[0]) + sd["offset"] + sd["flare"] * v ** 1.5
            best = max(best, r)
    return best if best > 0 else float(T.hull(np.array([z]), np.array([phi]))[0]) + 0.03


def belt(sup, T):
    B = SP.BELT
    out = []
    for name, z, h, off in (("belt", B["z"], B["height"], B["offset"]),):
        sh = HD.band_ring(name, sup, (0.0, T.cy, z), (0, 0, 1), (0, -1, 0), rad_guess=0.34, width=h, offset=off,
                          n=32, rows=2, thickness=0.008)
        nv, nu = sh.shape
        aux = np.array([((j / nu) * 2 * math.pi * 0.37, i / (nv - 1)) for i in range(nv) for j in range(nu)])
        out.append(Piece(name, sh.V, sh.faces(), "leather", [{"Hips": 1.0}] * len(sh.V), aux, solid=0.009))
    fy = T.cy - float(T.hull(np.array([B["z"]]), np.array([0.0]))[0]) - B["offset"] - 0.012
    # rectangular iron buckle (a frame of four bars with a prong), an iron ring on a short chain below it
    c = np.array([0.0, fy, B["z"]])
    out += buckle_frame(c, (1.0, 0.0, 0.0), (0.0, -1.0, 0.0), 0.050, 0.042, 0.009, "buckle", {"Hips": 1.0})
    V, Fc = HD.box_mesh(c + np.array([0.0, -0.003, 0.0]), (0.0035, 0.003, 0.022), bevel=0.3, nseg=0)
    out.append(Piece("buckle_prong", V, Fc, "iron", [{"Hips": 1.0}] * len(V), None, flat=True))
    links = [(c + np.array([0.0, -0.002, -0.040]), (1.0, 0.0, 0.0)), (c + np.array([0.0, -0.004, -0.064]), (0.0, -1.0, 0.0))]
    for i, (lc, ax) in enumerate(links):
        V, Fc = G.torus_mesh(lc, ax, 0.013, 0.0036, nu=8, nv=4)
        out.append(Piece(f"chain{i}", V, Fc, "iron", [{"Hips": 0.7, "SkirtFront1": 0.3}] * len(V)))
    rc = c + np.array([0.0, -0.006, -0.110])
    V, Fc = G.torus_mesh(rc, (0.0, -1.0, 0.20), 0.034, 0.0075, nu=14, nv=5)
    out.append(Piece("belt_ring", V, Fc, "iron", [{"Hips": 0.5, "SkirtFront1": 0.5}] * len(V)))

    def hanging(name, phi_deg, z0, z1, width, cls, extra, under=False):
        ph = math.radians(phi_deg)
        pts, nrm = [], []
        rmax = 0.0
        lo = SP.SKIRT[-1]
        for z in np.linspace(z0, z1, 10):
            if under:      # under the upper tassets, over the lower ones: half hidden, as painted
                hz = float(T.hull(np.array([z]), np.array([ph]))[0])
                if lo["hem"] - 0.01 <= z <= lo["z_top"]:
                    v = (lo["z_top"] - z) / (lo["z_top"] - lo["hem"])
                    rr = hz + lo["offset"] + lo["flare"] * v ** 1.5 + 0.004
                else:
                    rr = hz + 0.018
                rmax = max(rmax, rr)
            else:
                rmax = max(rmax, skirt_radius(T, z, ph))
            r = rmax + extra
            pts.append([T.cx + r * math.sin(ph), T.cy - r * math.cos(ph), z])
            nrm.append([math.sin(ph), -math.cos(ph), 0.0])
        pts = np.array(pts)
        sh = HD.strip(name, pts, np.array(nrm), width)
        seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
        aux = np.array([(seg[i], float(j)) for i in range(len(pts)) for j in range(2)])
        wfn = G.skirt_weights_fn(SP.SKIRT[0]["z_top"], T.cx, T.cy, z1, thigh=0.5)
        return Piece(name, sh.V, sh.faces(), cls, wfn(sh.V), aux, solid=0.006)
    for i, (ph, z1) in enumerate(((-12.0, 0.60), (11.0, 0.55), (46.0, 0.64))):
        out.append(hanging(f"strap{i}", ph, B["z"] - 0.03, z1, 0.034, "leather", 0.012 + 0.004 * i))
    # the dark crimson cloth to his left of the buckle, half under the tassets, and a thinner strip beside it
    out.append(hanging("red_strip", 25.0, B["z"] - 0.02, 0.44, 0.140, "cloth_red", 0.0, under=True))
    out.append(hanging("red_strip2", 37.0, B["z"] - 0.02, 0.50, 0.050, "cloth_red", 0.003, under=True))
    return out


def horn(T):
    Hn = SP.HORN
    ph = math.radians(Hn["phi"])
    r = float(T.hull(np.array([Hn["z"]]), np.array([ph]))[0]) + Hn["out"]
    H0 = np.array([T.cx + r * math.sin(ph), T.cy - r * math.cos(ph), Hn["z"]])
    # mouth up at the hip under his hand, curving down and forward to the tip (as painted)
    ctrl = np.array([H0, H0 + [0.004, -0.022, -0.120], H0 + [0.018, -0.065, -0.235], H0 + [0.040, -0.128, -0.322],
                     H0 + [0.064, -0.198, -0.362]])
    from scipy.interpolate import CubicSpline
    seg = np.r_[0, np.cumsum(np.linalg.norm(np.diff(ctrl, axis=0), axis=1))]
    cs = CubicSpline(seg, ctrl)
    pts = cs(np.linspace(0, seg[-1], 14))
    f = np.linspace(0, 1, 14)
    rad = Hn["r_mouth"] * (1 - 0.90 * f ** 1.15)
    rad[-1] = 0.005
    V, Fc, aux = G.tube_aux(pts, rad, sides=10, cap=False)
    W = [{"Hips": 1.0}]
    out = [Piece("horn", V, Fc, "horn", W * len(V), aux)]
    # dark mouth (recessed disc) + engraved metal band + carrying strap to the belt
    ctr = H0 + np.array([0, 0, -0.012])
    ring = [ctr + np.array([math.cos(a), math.sin(a), 0.0]) * Hn["r_mouth"] * 0.95
            for a in np.linspace(0, 2 * math.pi, 10, endpoint=False)]
    V = np.array([ctr - [0, 0, 0.02]] + ring)
    Fc = [[0, 1 + (j + 1) % 10, 1 + j] for j in range(10)]
    Fc = orient(V, Fc, lambda p: np.array([0, 0, 1.0]))
    out.append(Piece("horn_mouth", V, Fc, "horn", W * len(V), np.tile([0.0, -1.0], (len(V), 1))))
    out[-1].oriented = True
    V, Fc, aux = G.tube_aux(np.array([H0 + [0, 0, 0.010], H0 + [0.001, -0.005, -0.062]]), Hn["r_mouth"] + 0.006,
                            sides=12, cap=False)
    out.append(Piece("horn_band", V, Fc, "bronze", W * len(V), aux))
    b0 = np.array([T.cx + (r - 0.03) * math.sin(ph + 0.10), T.cy - (r - 0.03) * math.cos(ph + 0.10), SP.BELT["z"] - 0.04])
    spts = np.array([b0 + (H0 + [0, 0, 0.0] - b0) * u for u in np.linspace(0, 1, 5)])
    sh = HD.strip("horn_strap", spts, np.tile([math.sin(ph), -math.cos(ph), 0.0], (5, 1)), 0.026)
    out.append(Piece("horn_strap", sh.V, sh.faces(), "leather", W * len(sh.V), None, solid=0.005))
    return out, H0 + np.array([0.0, 0.0, 0.012])


# --------------------------------------------------------------------------- cloak

def envelope_field(J, prof, shoulders=True):
    """Body + armour envelope (torso, neck, upper arms, shoulders) for the cloak drape; without the shoulder
    volumes it is the braids' clearance surface (the braids lie on the chest in front of the shoulders)."""
    torso, _ = G.torso_part()
    parts = [torso] + [p for p in G.body_parts(J, prof) if p.name.startswith(("pec", "trap", "lat", "glute", "upperarm",
                                                                              "deltoid", "bicep", "thigh"))]
    for p in G.head_parts():
        if p.name in ("neck", "throat") or (shoulders and p.name in ("cranium", "occiput", "jaw")):
            parts.append(p)
    for S, s, sx in (SIDES if shoulders else ()):
        k = SP.SPAULDER["right_scale"] if S == "Right" else 1.0
        sh, el = J[f"{S}UpperArm"], J[f"{S}LowerArm"]
        parts.append(G._part(fsdf.round_cone(sh + [0, 0, 0.030], sh + unit(el - sh) * 0.31, 0.172 * k, 0.205 * k), None,
                             "x", 0.05, name="spaulder_env"))
    fld = F.Field((-0.85, -0.50, 0.30), (0.85, 0.50, 2.12), 0.008)
    for p in parts:
        fld.apply(p)
    # lamellar thickness
    fld.d = fld.d - 0.03
    return fld


def cloak(env):
    """Thick shaggy pelt riding ON the right shoulder and pauldron (screen-left in the painting) and wrapping the
    back to the left shoulder blade, with a fur ruff rising behind the neck to ear height on his right.  It hangs
    straight to mid-calf along his right side and back, close to the arm - no flare (running max of the armour +
    head envelope radius from the top down, a small offset) - in clumps and hanging locks; fur cards (added after
    the atlas, see fur_cards) break the outline."""
    Ck = SP.CLOAK
    Tc = HD.BodyTable(env, 0.0, 0.035, 0.30, 2.06, dz=0.01)
    nu, nv = Ck["nu"], Ck["nv"]
    phis = np.radians(np.linspace(Ck["phi0"], Ck["phi1"], nu))
    hem_deg = [(Ck["phi0"], Ck["hem"] + 0.03), (-180.0, Ck["hem"]), (Ck["phi1"], Ck["hem"] + 0.20)]
    top_deg, top_z = zip(*Ck["top"])
    vs = np.linspace(0.0, 1.0, nv) ** 1.45
    rng = np.random.default_rng(17)
    V = np.zeros((nv, nu, 3))
    for j, ph in enumerate(phis):
        dg = math.degrees(ph)
        hem = float(np.interp(dg, [h[0] for h in hem_deg][::-1], [h[1] for h in hem_deg][::-1]))
        z_top = float(np.interp(dg, top_deg[::-1], top_z[::-1]))
        zf = np.arange(z_top, hem - 0.03, -0.005)
        rh = Tc.hull(zf, np.full_like(zf, ph)) + Ck["offset"]
        r = np.maximum.accumulate(rh)
        fold = math.sin(j * 2 * math.pi / 5.5 + 0.7)
        for i, v in enumerate(vs):
            z = z_top - v * (z_top - hem)
            ruff = Ck["ruff"] * math.exp(-((v - 0.05) / 0.07) ** 2)
            rr = float(np.interp(-z, -zf, r)) + 0.012 * v + 0.022 * fold * v ** 1.1 + ruff
            V[i, j] = (Tc.cx + rr * math.sin(ph), Tc.cy - rr * math.cos(ph), z)
    # fur clumps: hanging locks (vertical ridges) + lumps, growing toward the hem
    Vr = V.reshape(-1, 3)
    lump = texproj.fbm(Vr * np.array([12.0, 12.0, 5.0]), freq=1.0, octaves=2, seed=19).reshape(nv, nu)
    lockn = texproj.fbm(Vr * np.array([3.0, 3.0, 1.0]), freq=1.0, octaves=1, seed=29).reshape(nv, nu)
    for i in range(1, nv):
        for j in range(nu):
            rdir = np.array([V[i, j, 0], V[i, j, 1] - 0.035, 0.0])
            rdir = rdir / max(np.linalg.norm(rdir), 1e-6)
            lock = math.sin(j * 2 * math.pi / 2.0 + 3.0 * lockn[i, j])
            amp = min(1.0, i / 3)
            V[i, j] += rdir * (0.050 * (lump[i, j] - 0.45) + 0.018 * lock * (0.4 + 0.6 * vs[i])) * amp
    # ragged edges: tufted hem, serrated free edges (front-right and back-left), shaggy top
    tuft = rng.uniform(0.03, 0.09, nu) * (np.arange(nu) % 2 == 1) + rng.uniform(0.0, 0.025, nu)
    V[-1, :, 2] -= tuft
    V[-2, :, 2] -= tuft * 0.30
    for i in range(3, nv):
        for j, jn in ((0, 1), (nu - 1, nu - 2)):
            t = V[i, j] - V[i, jn]
            t[2] = 0.0
            t /= max(np.linalg.norm(t), 1e-6)
            V[i, j] += t * (rng.uniform(0.012, 0.035) if i % 2 else rng.uniform(-0.008, 0.008))
    for j in range(1, nu - 1, 2):            # shaggy top edge: small radial jitter (lowering it would fold the sheet)
        rdir = np.array([V[0, j, 0], V[0, j, 1] - 0.035, 0.0])
        V[0, j] += rdir / max(np.linalg.norm(rdir), 1e-6) * rng.uniform(-0.008, 0.012)
    Vf = V.reshape(-1, 3)

    wfn = cloak_weights
    Fc = G.grid_faces(nv, nu)
    Fc = orient(Vf, Fc, lambda p: np.array([p[0], p[1] - 0.035, 0.0]))
    aux = np.array([(j / (nu - 1), vs[i]) for i in range(nv) for j in range(nu)])
    p = Piece("cloak", Vf, Fc, "fur", wfn(Vf), aux, solid=Ck["thick"])
    LAST_CLOAK.update(V=V.copy(), phis=phis.copy())         # for the fur cards (orc_cards), added after the atlas
    return [p], Tc


LAST_CLOAK = {}


def cloak_weights(Vx):
    """Pelt skinning: shoulders / neck at the top (the ruff partly follows the neck), Cloak1 / Cloak2 below."""
    out = []
    for p in Vx:
        z = p[2]
        phi = math.degrees(math.atan2(p[0], -(p[1] - 0.035)))
        top = float(ss(1.52, 1.80, z))
        low = 1 - float(ss(0.95, 1.30, z))
        nk = float(ss(1.86, 1.96, z))           # the ruff behind the neck follows the neck partly
        w = {"UpperChest": 0.9 * top * (1 - 0.5 * nk), "Neck": 0.1 * top + 0.45 * nk * top,
             "Cloak1": (1 - top) * (1 - low), "Cloak2": (1 - top) * low}
        if -130.0 < phi < -60.0 and nk < 0.5:
            m = 0.45 * w["UpperChest"]
            w["UpperChest"] -= m
            w["RightShoulder"] = m
        out.append({a: b for a, b in w.items() if b > 1e-3})
    return out
