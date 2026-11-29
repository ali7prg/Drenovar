"""Body of lf_orc_warden (numpy only; Blender objects are made by orc_build).

One SDF field (hv2_fit.Field) of authored parts - superellipse torso stack, muscle masses, limb tubes,
an orc head template (heavy brow, deep sockets, broad flat nose, under-bite jaw, pointed ears), thick
neck, booted feet - meshed by marching cubes; hands from hv2_hand at 1.42x.  The torso, arms and legs
are labelled padded cloth (gambeson / trousers under the armour), the head, neck and hands skin.
Armour, cloak, hair, horn and belt are in orc_gear.  Shared helpers (Piece, rays, tubes, rings,
weight transfer) live here.

Every piece: Piece(name, V, F, cls, weights, aux) - cls = texture class (orc_tex), weights =
per-vertex {bone: w} (or None = transferred from the skinned body), aux = per-vertex (u, v)
coordinates for painted patterns (plates, straps, braids, horn)."""
import math

import numpy as np

import hv2_drape as HD
import hv2_fit as F
import hv2_hand as HH
import spec_lf_orc_warden as SP
from frlib import sdf as fsdf

SIDES = (("Left", "l", 1.0), ("Right", "r", -1.0))


def unit(v):
    v = np.asarray(v, float)
    return v / max(np.linalg.norm(v), 1e-12)


def mirror(p, sx):
    p = np.asarray(p, float)
    return np.array([p[0] * sx, p[1], p[2]])


def smoothstep(a, b, x):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0.0, 1.0)
    return t * t * (3 - 2 * t)


class Piece:
    def __init__(self, name, V, F_, cls, weights=None, aux=None, solid=None, flat=False, kind="acc",
                 decimate=None, cls_faces=None):
        self.name, self.V, self.F, self.cls = name, np.asarray(V, float), [list(map(int, f)) for f in F_], cls
        self.weights, self.aux, self.solid, self.flat, self.kind = weights, aux, solid, flat, kind
        self.decimate = decimate
        self.cls_faces = cls_faces      # optional per-face class names
        self.inner_ref = None           # solidified sheets: point the hidden side faces (default: torso axis)
        self.oriented = False           # faces already wound outward (orc_gear.orient): skip the normal recalc


# --------------------------------------------------------------------------- skeleton

def joints():
    J = {"Root": np.zeros(3)}
    for k, v in SP.SPINE.items():
        J[k] = np.array(v, float)
    for S, s, sx in SIDES:
        for k, v in SP.ARM.items():
            J[f"{S}{k}"] = mirror(v, sx)
        for k, v in SP.LEG.items():
            J[f"{S}{k}"] = mirror(v, sx)
        an = J[f"{S}Foot"]
        fl = SP.FOOT["length"]
        yaw = math.radians(SP.FOOT["toe_out_deg"]) * sx
        fwd = np.array([math.sin(yaw), -math.cos(yaw), 0.0])
        heel = an + np.array([0.0, SP.FOOT["heel_back"], 0.0])
        heel[2] = 0.0
        ball = heel + fwd * (0.72 * fl)
        ball[2] = 0.036
        toe = heel + fwd * fl
        toe[2] = 0.024
        J[f"{S}Toes"] = ball
        J[f"{S}ToeTip"] = toe
        J[f"{S}Heel"] = heel
        J[f"_{S}fwd"] = fwd
    return J


def head_frame():
    return np.array(SP.HEAD["origin"], float), float(SP.HEAD["scale"])


def H(p):
    o, s = head_frame()
    return o + np.asarray(p, float) * s


# --------------------------------------------------------------------------- body parts

def _part(prim, bone, label, k, op="union", name=""):
    return F.Part(prim.fn, prim.lo, prim.hi, bone=bone, label=label, k=k, op=op, name=name)


def torso_part():
    from scipy.interpolate import PchipInterpolator
    rows = np.array(SP.TORSO, float)
    zs = np.arange(rows[0, 0], rows[-1, 0] + 1e-6, 0.004)
    hw, fr, bk, cy, pw = (PchipInterpolator(rows[:, 0], rows[:, i])(zs) for i in range(1, 6))
    p = F.stack(zs, np.zeros_like(zs), hw, hw, cy, fr, bk, pw, label="cloth_dark", k=0.0, name="torso")
    p.bone = None
    prof = dict(zs=zs, hw=hw, front=fr, back=bk, cy=cy)
    return p, prof


def prof_at(prof, z, key):
    return float(np.interp(z, prof["zs"], prof[key]))


def limb(A, B, table, bone, k, name, extend=0.0, label="cloth_dark"):
    A, B = np.asarray(A, float), np.asarray(B, float)
    if extend:
        B = B + unit(B - A) * extend
    s = [r[0] for r in table]
    a = [r[1] for r in table]
    b = [r[2] for r in table]
    return F.tube(A, B, s, a, b, bone=bone, label=label, k=k, name=name)


EAR = dict(root=(0.094, 0.010, -0.020), tip=(0.216, 0.122, 0.118))     # head frame, his left (+x); mirrored


def head_parts():
    """Orc head in the eye-level head frame (metres, scaled by HEAD.scale)."""
    o, s = head_frame()
    P = []
    hb = "Head"

    def E(c, r, label="skin", k=0.02, op="union", name="", bone=hb):
        P.append(_part(fsdf.ellipsoid(H(c), np.asarray(r) * s), bone, label, k, op, name))

    def C(a, b, ra, rb, label="skin", k=0.02, name="", bone=hb):
        P.append(_part(fsdf.round_cone(H(a), H(b), ra * s, rb * s), bone, label, k, "union", name))

    E((0, 0.045, 0.046), (0.106, 0.118, 0.108), k=0.0, name="cranium")
    E((0, 0.082, -0.012), (0.096, 0.082, 0.090), k=0.03, name="occiput")
    E((0, -0.040, 0.044), (0.094, 0.064, 0.066), k=0.03, name="forehead")
    # one heavy brow ridge sloping DOWN toward the centre (an angry V) with a deep vertical crease between the brows
    for sx in (1, -1):
        ridge = fsdf.flat_capsule(H((sx * 0.090, -0.086, 0.040)), H((sx * 0.010, -0.119, -0.001)), 0.025 * s, 0.023 * s,
                                  0.62, up=(0.0, -0.94, 0.34))
        P.append(_part(ridge, hb, "skin", 0.026, name="brow"))
    crease = fsdf.ellipsoid(H((0.0, -0.124, 0.016)), np.array((0.0045, 0.016, 0.027)) * s)
    P.append(F.Part(crease.fn, crease.lo - 0.01, crease.hi + 0.01, bone=hb, label="skin", k=0.004, op="subtract",
                    name="crease"))
    for sx in (1, -1):
        # broad flat face: prominent, high cheekbones
        E((sx * 0.082, -0.086, -0.020), (0.042, 0.034, 0.028), k=0.018, name="cheekbone")
        # square massive jaw from below the ear to the chin, with a hard jaw angle
        C((sx * 0.096, 0.006, -0.052), (sx * 0.062, -0.112, -0.146), 0.044, 0.038, k=0.03, name="jaw")
        E((sx * 0.092, -0.030, -0.132), (0.028, 0.040, 0.026), k=0.016, name="jaw_angle")
        # cheek mass beside the deep nasolabial folds
        E((sx * 0.058, -0.124, -0.068), (0.026, 0.020, 0.026), k=0.016, name="cheek_fat")
    E((0, -0.090, -0.068), (0.080, 0.068, 0.064), k=0.03, name="muzzle")
    E((0, -0.122, -0.078), (0.062, 0.040, 0.034), k=0.02, name="maxilla")
    # under-bite: the chin pushed forward
    E((0, -0.142, -0.150), (0.070, 0.048, 0.042), k=0.024, name="chin")
    for sx in (1, -1):
        E((sx * 0.078, -0.080, -0.100), (0.028, 0.030, 0.034), k=0.022, name="jowl")
    # heavy set mouth: the thick lower lip pushed up and forward, corners pulled down; thinner upper lip
    E((0, -0.168, -0.110), (0.062, 0.028, 0.022), k=0.012, name="lip_l")
    for sx in (1, -1):
        E((sx * 0.052, -0.152, -0.117), (0.016, 0.016, 0.014), k=0.012, name="lip_corner")
    E((0, -0.152, -0.088), (0.046, 0.017, 0.011), k=0.010, name="lip_u")
    # broad flat nose: short low bridge, wide tip, flared nostril wings
    C((0, -0.120, 0.004), (0, -0.152, -0.040), 0.014, 0.022, k=0.012, name="nose_bridge")
    E((0, -0.157, -0.048), (0.031, 0.022, 0.021), k=0.012, name="nose_tip")
    for sx in (1, -1):
        E((sx * 0.033, -0.145, -0.056), (0.021, 0.018, 0.016), k=0.010, name="nostril")
    # deep-set eye sockets (subtract), the eyes narrowed by real lids but open: a lit slit about 1 cm tall
    for sx in (1, -1):
        prim = fsdf.ellipsoid(H((sx * 0.040, -0.115, -0.004)), np.array((0.020, 0.017, 0.0135)) * s)
        P.append(F.Part(prim.fn, prim.lo - 0.02, prim.hi + 0.02, bone=hb, label="skin", k=0.008, op="subtract",
                        name="socket"))
    # (the eyeballs are separate meshes - orc_gear.eyes - so the body decimation cannot eat them)
    for sx in (1, -1):
        E((sx * 0.040, -0.1055, 0.0040), (0.0200, 0.0115, 0.0074), k=0.005, name="lid_u")      # covers the top third
        E((sx * 0.040, -0.1050, -0.0142), (0.0190, 0.0108, 0.0054), k=0.004, name="lid_l")
    for sx in (1, -1):
        prim = fsdf.ellipsoid(H((sx * 0.023, -0.158, -0.066)), np.array((0.0065, 0.0070, 0.0048)) * s)
        P.append(F.Part(prim.fn, prim.lo - 0.01, prim.hi + 0.01, bone=hb, label="skin", k=0.004, op="subtract",
                        name="nostril_hole"))
    # long pointed ears swept up and back (~45 deg): a thin pinna with a hollow inner fold, a fleshy lobe
    for sx in (1, -1):
        a, b = EAR["root"], EAR["tip"]
        a = H((sx * a[0], a[1], a[2]))
        b = H((sx * b[0], b[1], b[2]))
        up = unit((sx * 0.80, -0.50, 0.33))
        ear = fsdf.flat_capsule(a, b, 0.040 * s, 0.004 * s, 0.22, up=up)
        P.append(_part(ear, hb, "skin", 0.010, name="ear"))
        fa = a + (b - a) * 0.20 + up * 0.0075 * s
        fb = a + (b - a) * 0.86 + up * 0.0060 * s
        fold = fsdf.flat_capsule(fa, fb, 0.025 * s, 0.003 * s, 0.30, up=up)
        P.append(F.Part(fold.fn, fold.lo - 0.01, fold.hi + 0.01, bone=hb, label="skin", k=0.003, op="subtract",
                        name="ear_fold"))
        lobe = fsdf.ellipsoid(H((sx * 0.095, 0.004, -0.044)), np.array((0.012, 0.015, 0.021)) * s)
        P.append(_part(lobe, hb, "skin", 0.012, name="earlobe"))
    # thick neck, merging into the traps
    neck = fsdf.round_cone(np.array([0.0, 0.028, 1.735]), np.array([0.0, -0.030, 1.955]), 0.134, 0.104)
    P.append(_part(neck, "Neck", "skin", 0.05, name="neck"))
    throat = fsdf.round_cone(np.array([0.0, -0.050, 1.800]), H((0, -0.060, -0.150)), 0.072, 0.052)
    P.append(_part(throat, "Neck", "skin", 0.05, name="throat"))
    return P


def body_parts(J, prof):
    P = []
    # muscle masses on the torso stack
    zc = 1.555
    for S, s, sx in SIDES:
        fy = prof_at(prof, zc, "cy") - prof_at(prof, zc, "front")
        P.append(_part(fsdf.ellipsoid((sx * 0.140, fy + 0.058, zc), (0.128, 0.062, 0.088)), "UpperChest", "cloth_dark",
                       0.05, name="pec"))
        P.append(_part(fsdf.round_cone((sx * 0.050, 0.035, 1.880), (sx * 0.250, 0.030, 1.775), 0.084, 0.064),
                       "UpperChest", "cloth_dark", 0.07, name="trap"))
        P.append(_part(fsdf.ellipsoid((sx * 0.205, 0.130, 1.500), (0.120, 0.090, 0.180)), "Chest", "cloth_dark", 0.06,
                       name="lat"))
        P.append(_part(fsdf.ellipsoid((sx * 0.115, 0.125, 0.985), (0.122, 0.090, 0.115)), "Hips", "cloth_dark", 0.05,
                       name="glute"))
    # arms
    for S, s, sx in SIDES:
        sh, el, wr = J[f"{S}UpperArm"], J[f"{S}LowerArm"], J[f"{S}Hand"]
        P.append(limb(sh, el, SP.UPPER_ARM, f"{S}UpperArm", 0.02, f"upperarm_{s}"))
        P.append(_part(fsdf.ellipsoid(sh + np.array([sx * 0.024, 0.0, 0.016]), (0.114, 0.110, 0.118)),
                       f"{S}UpperArm", "cloth_dark", 0.045, name=f"deltoid_{s}"))
        P.append(_part(fsdf.ellipsoid(sh + (el - sh) * 0.45 + np.array([0.0, -0.035, 0.0]), (0.070, 0.060, 0.110)),
                       f"{S}UpperArm", "cloth_dark", 0.04, name=f"bicep_{s}"))
        P.append(_part(fsdf.sphere(el, 0.066), f"{S}LowerArm", "cloth_dark", 0.03, name=f"elbow_{s}"))
        P.append(limb(el, wr, SP.FOREARM, f"{S}LowerArm", 0.02, f"forearm_{s}", extend=0.014))
    # legs
    for S, s, sx in SIDES:
        hp, kn, an = J[f"{S}UpperLeg"], J[f"{S}LowerLeg"], J[f"{S}Foot"]
        top = hp + np.array([sx * 0.006, 0.0, 0.07])
        P.append(limb(top, kn, SP.THIGH, f"{S}UpperLeg", 0.03, f"thigh_{s}"))
        P.append(_part(fsdf.sphere(kn + np.array([0, -0.01, 0]), 0.088), f"{S}LowerLeg", "cloth_dark", 0.03, name=f"knee_{s}"))
        P.append(limb(kn, an + np.array([0.0, 0.0, -0.03]), SP.SHIN, f"{S}LowerLeg", 0.025, f"shin_{s}"))
    P += boot_parts(J)
    return P


def boot_parts(J):
    P = []
    fl = SP.FOOT["length"]
    hw = SP.FOOT["width"] * 0.5
    k = fl / 0.27
    for S, s, sx in SIDES:
        an, heel = J[f"{S}Foot"], J[f"{S}Heel"]
        fwd = J[f"_{S}fwd"]
        yaw = math.atan2(fwd[0], -fwd[1])
        rot = np.array([[math.cos(yaw), -math.sin(yaw), 0], [math.sin(yaw), math.cos(yaw), 0], [0, 0, 1.0]])

        def ctr(u):
            return heel + fwd * (u * fl)
        P.append(_part(fsdf.ellipsoid(ctr(0.16) + [0, 0, 0.060], (hw * 0.84, 0.060 * k, 0.064), rot=rot),
                       f"{S}Foot", "boot", 0.02, name=f"heel_{s}"))
        P.append(_part(fsdf.ellipsoid(ctr(0.46) + [0, 0, 0.066], (hw * 0.95, 0.115 * k, 0.064), rot=rot),
                       f"{S}Foot", "boot", 0.025, name=f"arch_{s}"))
        P.append(_part(fsdf.ellipsoid(ctr(0.74) + [0, 0, 0.046], (hw * 1.0, 0.085 * k, 0.050), rot=rot),
                       f"{S}Toes", "boot", 0.025, name=f"ball_{s}"))
        P.append(_part(fsdf.ellipsoid(ctr(0.89) + [0, 0, 0.038], (hw * 0.88, 0.058 * k, 0.040), rot=rot),
                       f"{S}Toes", "boot", 0.02, name=f"toe_{s}"))
        P.append(_part(fsdf.box(ctr(0.52) + [0, 0, 0.015], (hw * 1.04, 0.50 * fl, 0.015), rot=rot, rounding=0.010),
                       f"{S}Foot", "boot", 0.012, name=f"sole_{s}"))
        P.append(_part(fsdf.round_cone(an + [0, 0.006, -0.05], an + [0, 0.0, 0.07], 0.070, 0.066),
                       f"{S}Foot", "boot", 0.02, name=f"ankle_{s}"))
        P.append(_part(fsdf.round_cone(an + [0, 0.0, 0.05], an + [0, -0.012, 0.205], 0.075, 0.078),
                       f"{S}LowerLeg", "boot", 0.02, name=f"shaft_{s}"))
    return P


def body_field(J, voxel):
    torso, prof = torso_part()
    parts = [torso] + body_parts(J, prof) + head_parts()
    lo = (-0.66, -0.36, -0.01)
    hi = (0.66, 0.34, 2.215)
    fld = F.Field(lo, hi, voxel)
    for p in parts:
        fld.apply(p)
    fld.clip_ground(0.0, k=0.002)
    return fld, parts, prof


def support_field(J, prof):
    """Torso + legs + boots + neck (no arms / head) for garment cross-sections."""
    torso, _ = torso_part()
    parts = [torso] + [p for p in body_parts(J, prof) if not p.name.startswith(("upperarm", "deltoid", "bicep",
                                                                                   "elbow", "forearm"))]
    fld = F.Field((-0.55, -0.36, -0.01), (0.55, 0.34, 1.95), 0.006)
    for p in parts:
        fld.apply(p)
    return fld


# --------------------------------------------------------------------------- weights

def body_weights(verts, parts, J, falloff=0.030):
    """hv2_rig.body_weights with orc-sized blend radii."""
    names, dists = [], []
    torso = None
    for p in parts:
        if p.name == "torso":
            torso = p
            continue
        if p.bone is None or p.op == "subtract":
            continue
        lo, hi = p.lo - 0.1, p.hi + 0.1
        d = np.full(len(verts), 9.0)
        sel = np.all((verts >= lo) & (verts <= hi), axis=1)
        if sel.any():
            d[sel] = p.fn(verts[sel])
        dists.append(d)
        names.append(p.bone)
    dt = torso.fn(verts)
    D = np.stack(dists, 1)
    dmin = np.minimum(D.min(1), dt)
    W = {}
    for j, n in enumerate(names):
        w = np.exp(-np.maximum(D[:, j] - dmin, 0) / falloff)
        W[n] = np.maximum(W.get(n, 0), w)
    wt = np.exp(-np.maximum(dt - dmin, 0) / falloff)
    sp = [("Hips", J["Hips"][2] - 0.05), ("Spine", J["Spine"][2] + 0.02), ("Chest", J["Chest"][2] + 0.03),
          ("UpperChest", J["UpperChest"][2] + 0.05), ("Neck", J["Neck"][2] + 0.04)]
    z = verts[:, 2]
    zs = np.array([v for _, v in sp])
    for i, (n, z0) in enumerate(sp):
        lo = zs[i - 1] if i > 0 else -9
        hi = zs[i + 1] if i + 1 < len(sp) else 9
        up = np.clip((z - lo) / max(z0 - lo, 1e-3), 0, 1) if i > 0 else np.ones_like(z)
        dn = np.clip((hi - z) / max(hi - z0, 1e-3), 0, 1) if i + 1 < len(sp) else np.ones_like(z)
        w = np.where(z < z0, up, dn) * wt
        W[n] = np.maximum(W.get(n, 0), w)
    for S, s, sx in SIDES:
        c = J[f"{S}UpperArm"]
        dd = np.linalg.norm(verts - c, axis=1)
        w = np.clip(1 - dd / 0.19, 0, 1) * (verts[:, 0] * sx > 0.09) * wt
        W[f"{S}Shoulder"] = np.maximum(W.get(f"{S}Shoulder", 0), w * 0.9)
        h = J[f"{S}UpperLeg"]
        dd = np.linalg.norm((verts - h) * np.array([1, 1, 1.4]), axis=1)
        w = np.clip(1 - dd / 0.19, 0, 1) * (verts[:, 2] < h[2] + 0.05) * (verts[:, 0] * sx > -0.01)
        W[f"{S}UpperLeg"] = np.maximum(W.get(f"{S}UpperLeg", 0), w * 0.8)
    return W


def transfer(V, src_V, names, M, k=6, power=2.0):
    """Inverse-distance weight transfer from the skinned body (accessories, mantle)."""
    from scipy.spatial import cKDTree
    d, i = cKDTree(src_V).query(np.asarray(V, float), k=k)
    w = 1.0 / np.maximum(d, 1e-4) ** power
    w /= w.sum(1, keepdims=True)
    Mt = (M[i] * w[..., None]).sum(1)
    out = []
    for row in Mt:
        out.append({names[j]: float(row[j]) for j in np.nonzero(row > 1e-3)[0]})
    return out


def label_of(verts, parts):
    who, _ = F.nearest_part_labels(verts, [p for p in parts if p.op != "subtract"])
    labs = np.array([p.label for p in parts if p.op != "subtract"])[np.maximum(who, 0)]
    # boots: everything below the boot cuff (the wraps start above it); the yoke between the cuirass top and the neck
    # is the dark leather of the armour's collar, not cloth
    V = np.asarray(verts)
    yoke = (labs == "cloth_dark") & (V[:, 2] > 1.76) & (np.abs(V[:, 0]) < 0.36)
    labs = np.where(yoke, "leather", labs)
    g = SP.GAMBESON
    gam = ((labs == "cloth_dark") | (labs == "leather")) & (V[:, 0] > g["x0"] - 0.02) & (V[:, 0] < g["x1"] + 0.02) \
        & (V[:, 2] > g["z0"] - 0.02) & (V[:, 2] < g["z1"] + 0.02) & (V[:, 1] < 0.0)
    labs = np.where(gam, "gambeson", labs)
    return np.where(V[:, 2] < 0.318, "boot", labs)


# --------------------------------------------------------------------------- hands

def hands(J):
    out = {}
    for S, s, sx in SIDES:
        el, wr = J[f"{S}LowerArm"], J[f"{S}Hand"]
        fa = unit(wr - el)
        medial = np.array([-sx, 0.0, 0.0])
        d = unit(fa + 0.06 * medial + np.array([0, -0.04, 0]))
        palm_n = medial * 0.96 + np.array([0, 0.22, 0])
        thumb_t = np.array([0, -1.0, 0.0])
        acc, bones = HH.build_hand(S, wr - fa * 0.010, d, palm_n, thumb_t, scale=SP.HAND["scale"],
                                   palm_len=SP.HAND["palm_len"], curl=SP.HAND["curl"])
        d_, t_, n_ = bones["_frame"]
        pl = SP.HAND["palm_len"] * SP.HAND["scale"]
        # grip channel of the closed fist (the hand_r / hand_l socket): in front of the palm, across the proximal phalanges
        bones["_grip"] = (wr - fa * 0.010) + d_ * (0.86 * pl) + n_ * (0.036 * SP.HAND["scale"] / 1.42)
        out[S] = (acc, bones)
    return out


# --------------------------------------------------------------------------- ray helpers

def cast_in(field, origin, direction, rmax=0.8, step=0.0015):
    """First surface point travelling from outside into the field along direction (or None)."""
    rs = np.arange(0.0, rmax, step)
    P = np.asarray(origin, float)[None] + rs[:, None] * unit(direction)[None]
    d = field.sample(P)
    idx = np.nonzero(d < 0)[0]
    if not len(idx):
        return None
    k = idx[0]
    if k == 0:
        return P[0]
    d0, d1 = d[k - 1], d[k]
    f = d0 / (d0 - d1) if d0 != d1 else 0.0
    return P[k - 1] + (P[k] - P[k - 1]) * f


def cast_out(field, origin, direction, rmax=0.4, step=0.0012):
    """First exit point travelling from inside outward (or origin + rmax)."""
    rs = np.arange(0.0, rmax, step)
    P = np.asarray(origin, float)[None] + rs[:, None] * unit(direction)[None]
    d = field.sample(P)
    idx = np.nonzero(d >= 0)[0]
    if not len(idx):
        return P[-1]
    return P[idx[0]]


def grad(field, p, eps=0.003):
    g = np.array([field.sample((p + np.eye(3)[a] * eps)[None])[0] - field.sample((p - np.eye(3)[a] * eps)[None])[0]
                  for a in range(3)])
    return unit(g)


# --------------------------------------------------------------------------- generic meshes

def grid_faces(nr, nc, wrap=False):
    f = []
    last = nc if wrap else nc - 1
    for i in range(nr - 1):
        for j in range(last):
            j2 = (j + 1) % nc
            f.append([i * nc + j, i * nc + j2, (i + 1) * nc + j2, (i + 1) * nc + j])
    return f


def tube_aux(pts, radii, sides=8, cap=True, twist=0.0):
    """Tube along pts with (u = arc length, v = angle fraction) aux per vertex."""
    pts = np.asarray(pts, float)
    V, Fc = HD.tube_mesh(pts, radii, sides=sides, cap=cap)
    m = len(pts)
    seg = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))])
    aux = np.zeros((len(V), 2))
    for i in range(m):
        for k in range(sides):
            aux[i * sides + k] = (seg[i], k / sides)
    if cap:
        aux[m * sides] = (0.0, 0.0)
        aux[m * sides + 1] = (seg[-1], 0.0)
    return V, Fc, aux


def sphere_mesh(center, radii, nu=14, nv=9):
    """Lat-long ellipsoid mesh (outward winding)."""
    c = np.asarray(center, float)
    r = np.asarray(radii, float)
    V = [c + np.array([0, 0, r[2]])]
    for i in range(1, nv):
        th = math.pi * i / nv
        for j in range(nu):
            ph = 2 * math.pi * j / nu
            V.append(c + np.array([math.sin(th) * math.cos(ph) * r[0], math.sin(th) * math.sin(ph) * r[1],
                                   math.cos(th) * r[2]]))
    V.append(c - np.array([0, 0, r[2]]))
    F = [[0, 1 + (j + 1) % nu, 1 + j] for j in range(nu)]
    for i in range(nv - 2):
        for j in range(nu):
            a0, a1 = 1 + i * nu + j, 1 + i * nu + (j + 1) % nu
            F.append([a0, a1, a1 + nu, a0 + nu])
    last = len(V) - 1
    F += [[last, 1 + (nv - 2) * nu + j, 1 + (nv - 2) * nu + (j + 1) % nu] for j in range(nu)]
    V = np.array(V)
    out = []
    for f in F:
        n = np.cross(V[f[1]] - V[f[0]], V[f[2]] - V[f[0]])
        out.append(f if n @ (V[f].mean(0) - c) >= 0 else f[::-1])
    return V, out


def bipyramid(center, axis, half_h, r, sides=6, ref=(1.0, 0.0, 0.0), squash=1.0):
    axis = unit(axis)
    e1 = unit(np.asarray(ref, float) - (np.asarray(ref, float) @ axis) * axis)
    e2 = np.cross(axis, e1)
    c = np.asarray(center, float)
    V = [c + axis * half_h, c - axis * half_h * 0.75]
    for k in range(sides):
        a = 2 * math.pi * k / sides
        rr = r * (1.0 if k % 2 == 0 else 0.86)
        V.append(c + axis * half_h * 0.12 + (e1 * math.cos(a) * squash + e2 * math.sin(a)) * rr)
    Fc = []
    for k in range(sides):
        k2 = (k + 1) % sides
        Fc.append([0, 2 + k, 2 + k2])
        Fc.append([1, 2 + k2, 2 + k])
    return np.array(V), Fc


def torus_mesh(center, axis, R, r, nu=16, nv=6, ref=(0.0, 0.0, 1.0)):
    axis = unit(axis)
    e1 = unit(np.asarray(ref, float) - (np.asarray(ref, float) @ axis) * axis)
    e2 = np.cross(axis, e1)
    V = []
    for i in range(nu):
        a = 2 * math.pi * i / nu
        d = e1 * math.cos(a) + e2 * math.sin(a)
        for j in range(nv):
            b = 2 * math.pi * j / nv
            V.append(np.asarray(center) + d * (R + r * math.cos(b)) + axis * r * math.sin(b))
    Fc = []
    for i in range(nu):
        for j in range(nv):
            i2, j2 = (i + 1) % nu, (j + 1) % nv
            Fc.append([i * nv + j, i2 * nv + j, i2 * nv + j2, i * nv + j2])
    return np.array(V), Fc


def mesh_field(fld):
    v, f = fld.mesh()
    return v, f


# --------------------------------------------------------------------------- cloth weights

def skirt_weights_fn(z_top, cx, cy, hem_lo, thigh=0.5):
    def fn(V):
        W = []
        for p in V.reshape(-1, 3):
            v = float(np.clip((z_top - p[2]) / max(z_top - hem_lo, 1e-3), 0, 1))
            phi = math.atan2(p[0] - cx, -(p[1] - cy))
            ap = abs(phi)
            wh = 1 - float(smoothstep(0.0, 0.30, v))
            rest = 1 - wh
            lvl2 = float(smoothstep(0.45, 0.8, v))
            facing = max(math.cos(phi), 0.0) if ap < math.pi / 2 else 0.6 * max(-math.cos(phi), 0.0)
            wt = thigh * float(smoothstep(0.1, 0.55, v)) * facing ** 0.5
            wl = wt * float(np.clip(0.5 + (p[0] - cx) / 0.16, 0, 1))
            wr = wt - wl
            rest2 = rest * (1 - wt)
            d = {"Hips": wh * (1 - wt)}
            if ap < math.radians(55):
                d["SkirtFront1"] = rest2 * (1 - lvl2)
                d["SkirtFront2"] = rest2 * lvl2
            elif ap > math.radians(125):
                d["SkirtBack1"] = rest2 * (1 - lvl2)
                d["SkirtBack2"] = rest2 * lvl2
            else:
                d["SkirtLeft" if phi > 0 else "SkirtRight"] = rest2
            d["LeftUpperLeg"] = wl
            d["RightUpperLeg"] = wr
            W.append({k: float(x) for k, x in d.items() if x > 1e-3})
        return W
    return fn


def _sheet_piece(sh, cls, thick):
    nv, nu = sh.shape
    aux = np.zeros((nv * nu, 2))
    for i in range(nv):
        for j in range(nu):
            aux[i * nu + j] = (j / max(nu - 1, 1), i / (nv - 1))
    return Piece(sh.name, sh.V, sh.faces(), cls, sh.weights, aux, solid=thick if not sh.closed_u else thick)
