"""Re-rig a Tripo mesh onto an existing DRENOVAR game skeleton and write the game glTF(s).

blender-python -I rerig.py -- <unit.json> <work_dir> <out_dir>

unit.json:
  src            prepared mesh folder name (work_dir/<src>/mesh.npz + albedo.png)
  old            old runtime glTF (rig, clips and the weapon meshes to align with)
  kind           rigspec kind ("human", ...)
  landmarks      landmark json (work-frame Tripo units)
  prefix         output base name, e.g. "ENG-01" -> ENG-01-lod1.gltf/.bin, ENG-01-textures/
  material       material name (warrior_visual.gd reads cloth/steel words from it)
  lods           {"lod1": {"tris": n, "tex": px}, ...}
  weapons        [{"name", "bone", "select": {...}, "old_mesh", "old_sign", "axis": [lm_a, lm_b]}]
  frames         {bone: {"weapon": name}}      hand frame from weapon axis + hand direction
  twists         {bone: {"weapon_normal": name}} twist so a flat weapon (shield) faces as before
  no_deform      bone-name substrings excluded from bone heat (fingers ...)
"""
import bpy, sys, os, json, shutil, struct
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import Gltf, Skeleton, Writer, mat_to_quat
from fit import unit, frame
import rigspec, skinning, comps
from PIL import Image

args = sys.argv[sys.argv.index("--") + 1:]
cfg_path, work, out_dir = args[0], args[1], args[2]
cfg = json.load(open(cfg_path))
base = os.path.dirname(os.path.abspath(cfg_path))
def rel(p): return p if os.path.isabs(p) else os.path.normpath(os.path.join(base, p))

bpy.ops.wm.read_factory_settings(use_empty=True)
d = np.load(os.path.join(work, cfg["src"], "mesh.npz"))
V0, F0, UV0 = d["V"].astype(np.float64), d["F"], d["UV"]
lm = json.load(open(rel(cfg["landmarks"])))
gl = Gltf(rel(cfg["old"])); sk = Skeleton(gl)
spec = rigspec.SPECS[cfg["kind"]]
pts = {k: np.asarray(v, float) for k, v in lm["points"].items()}

# ---------------------------------------------------------------- scale (Tripo units -> metres)
if "scale" in cfg:
    S = float(cfg["scale"])
elif cfg.get("scale_from") == "lengths":
    bo = spec["bone_of"]; rat = []
    for a_, b_ in [("hip", "knee"), ("knee", "ankle"), ("shoulder", "elbow"), ("elbow", "wrist"), ("pelvis", "chest")]:
        for sd in ([".L", ".R"] if a_ != "pelvis" else [""]):
            if a_ + sd in pts and b_ + sd in pts:
                rat.append(np.linalg.norm(sk.head(bo[a_ + sd]) - sk.head(bo[b_ + sd])) / np.linalg.norm(pts[a_ + sd] - pts[b_ + sd]))
    S = float(np.median(rat)); print("SCALE ratios", np.round(rat, 3))
else:
    a, b = cfg.get("scale_from", ["ankle", "head"])
    def lm_y(key):
        ks = [k for k in pts if k == key or k.startswith(key + ".")]
        return np.mean([pts[k][1] for k in ks])
    bo = spec["bone_of"]
    def old_y(key):
        ks = [k for k in bo if k == key or k.startswith(key + ".")]
        return np.mean([sk.head(bo[k])[1] for k in ks])
    S = (old_y(b) - old_y(a)) / (lm_y(b) - lm_y(a))
print("SCALE", round(S, 4))
V0 = V0 * S
pts = {k: v * S for k, v in pts.items()}
# recentre: the unit's anchor landmark sits where the old rig had that joint (x/z), so formations and
# battle placement keep the 0.6.0 footprint
rc = cfg.get("recenter", {"landmark": "pelvis", "bone": "spine05"})
if rc and rc["landmark"] in pts:
    off = sk.head(rc["bone"]) - pts[rc["landmark"]]; off[1] = 0
    V0 = V0 + off
    pts = {k: v + off for k, v in pts.items()}
    print("RECENTER", np.round(off, 3))
else:
    off = np.zeros(3)
OFF = off
def RAW(p):
    return np.asarray(p, float) * S + OFF

# ---------------------------------------------------------------- weapons: segmentation + axes
lab = comps.components(d["V"], F0)  # raw Tripo units: the same ids comps.py prints
part = np.zeros(len(V0), np.int64)  # 0 body, i+1 weapon i
def seg_capsule(sel):
    a = RAW(sel["capsule"][0]); b = RAW(sel["capsule"][1]); r = sel["r"] * S
    ab = b - a; t = np.clip(((V0 - a) @ ab) / (ab @ ab), -0.02, 1.02)
    dist = np.linalg.norm(V0 - (a + np.outer(t, ab)), axis=1)
    return dist < r
def seg_box(sel):
    lo = RAW(sel["box"][0]); hi = RAW(sel["box"][1])
    return np.all((V0 >= lo) & (V0 <= hi), 1)
def seg_plane(sel):
    seed = np.isin(lab, sel["plane_seed"])
    P = V0[seed]; c = P.mean(0); vt = np.linalg.svd(P - c, full_matrices=False)[2]
    dist = np.abs((V0 - c) @ vt[2])
    a, b = (V0 - c) @ vt[0], (V0 - c) @ vt[1]
    pa, pb = (P - c) @ vt[0], (P - c) @ vt[1]
    m = sel.get("margin", 0.01) * S
    return (dist < sel.get("tol", 0.03) * S) & (a > pa.min() - m) & (a < pa.max() + m) & (b > pb.min() - m) & (b < pb.max() + m)
for wi, w in enumerate(cfg.get("weapons", [])):
    sel = w["select"]
    inside = seg_capsule(sel) if "capsule" in sel else (seg_plane(sel) if "plane_seed" in sel else seg_box(sel))
    chosen = np.zeros(len(V0), bool)
    for c in np.unique(lab[inside]):
        m = lab == c
        frac = inside[m].mean()
        if frac >= sel.get("min_frac", 0.85) and c not in sel.get("exclude", []):
            chosen |= m
    for c in sel.get("include", []):
        chosen |= lab == c
    part[chosen & (part == 0)] = wi + 1
    # small loose pieces sitting on the weapon (rings, rivets, string loops) belong to it
    from scipy.spatial import cKDTree as _KD
    wt = _KD(V0[part == wi + 1])
    ids, cnt = np.unique(lab, return_counts=True)
    added = 0
    for c, n in zip(ids, cnt):
        if n > sel.get("attach_max", 400) or c in sel.get("exclude", []): continue
        m = (lab == c) & (part == 0)
        if not m.any(): continue
        if wt.query(V0[m])[0].max() < sel.get("attach_dist", 0.025) * S:
            part[m] = wi + 1; added += int(m.sum())
    print("WEAPON", w["name"], "verts", int((part == wi + 1).sum()), "attached", added)

REMOVED_FACES = np.zeros(len(F0), bool)
if cfg.get("drop_comps"):
    # stray Tripo fragments (rivet rows floating off the surface they belonged to)
    REMOVED_FACES |= np.isin(lab[F0[:, 0]], cfg["drop_comps"])
    print("DROP faces", int(REMOVED_FACES.sum()))
BS = cfg.get("bowstring")
if BS:
    bi_part = [i for i, w in enumerate(cfg["weapons"]) if w["name"] == BS["bow"]][0] + 1
    ta, tb = pts[BS["tips"][0]], pts[BS["tips"][1]]
    # refine the tips: extreme bow vertices along the chord
    Pb_idx = np.nonzero(part == bi_part)[0]; ax_ = unit(tb - ta)
    tproj = (V0[Pb_idx] - ta) @ ax_
    ta, tb = V0[Pb_idx[tproj.argmin()]], V0[Pb_idx[tproj.argmax()]]
    ab_ = tb - ta
    tt_ = ((V0 - ta) @ ab_) / (ab_ @ ab_)
    dd_ = np.linalg.norm(V0 - (ta + np.outer(np.clip(tt_, 0, 1), ab_)), axis=1)
    fv = F0
    near_chord = np.all(dd_[fv] < 0.008 * S, 1)
    span = tt_[fv].max(1) - tt_[fv].min(1)
    REMOVED_FACES = near_chord & (span > 0.15)
    STRING_UV = UV0[REMOVED_FACES].reshape(-1, 2).mean(0) if REMOVED_FACES.any() else np.array([0.5, 0.5])
    print("BOWSTRING removed faces", int(REMOVED_FACES.sum()), "uv", STRING_UV.round(3))
    BS_TIPS = (ta, tb)

def old_mesh_points(name):
    g = gl.g
    for n in g["nodes"]:
        if n.get("name") == name and "mesh" in n:
            P = [gl.acc(p["attributes"]["POSITION"]) for p in g["meshes"][n["mesh"]]["primitives"]]
            return np.concatenate(P).astype(np.float64)
    raise KeyError(name)

def pca(P):
    c = P.mean(0); u, s, vt = np.linalg.svd(P - c, full_matrices=False)
    return c, vt  # rows: major .. minor
SIGN = {"+x": [1, 0, 0], "-x": [-1, 0, 0], "+y": [0, 1, 0], "-y": [0, -1, 0], "+z": [0, 0, 1], "-z": [0, 0, -1]}
wdata = {}
for wi, w in enumerate(cfg.get("weapons", [])):
    Pn = V0[part == wi + 1]
    info = {}
    if "old_mesh" in w:
        Po = old_mesh_points(w["old_mesh"])
        co, vo = pca(Po)
        cn, vn = pca(Pn)
        bi0 = sk.index[w["bone"]]
        if w.get("old_sign") == "far":
            t = (Po - co) @ vo[0]; hb = sk.world[bi0][:3, 3]
            far_end = co + vo[0] * (t.max() if np.linalg.norm(co + vo[0] * t.max() - hb) > np.linalg.norm(co + vo[0] * t.min() - hb) else t.min())
            ax_o = vo[0] * np.sign(vo[0] @ (far_end - co))
        else:
            ax_o = vo[0] * np.sign(vo[0] @ SIGN[w.get("old_sign", "+y")])
        if "old_axis" in w:
            ax_o = unit(np.asarray(w["old_axis"], float))
        if "axis" in w:
            ax_n = unit(pts[w["axis"][1]] - pts[w["axis"][0]])
        else:
            ax_n = vn[0] * np.sign(vn[0] @ SIGN[w.get("new_sign", "+y")])
        # flat weapons: normal = minor axis, pointing away from the holding bone
        bi = sk.index[w["bone"]]
        nrm_o = vo[2] * np.sign(vo[2] @ (co - sk.world[bi][:3, 3]))
        info.update(axis_old=ax_o, axis_new=ax_n, normal_old=nrm_o, centre_old=co, centre_new=cn, vn=vn, vo=vo, pts_old=Po)
    wdata[w["name"]] = info

IBM_OLD = gl.acc(gl.g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
OLD_ANIMS = {a["name"]: a for a in gl.g.get("animations", [])}

def clip_length(a):
    return max(float(gl.acc(s_["input"]).max()) for s_ in a["samplers"])

def old_local(a, t):
    T = sk.t.copy(); R = sk.r.copy()
    for ch in a["channels"]:
        node = ch["target"]["node"]
        if node not in sk.joint_nodes: continue
        i = sk.joint_nodes.index(node); s_ = a["samplers"][ch["sampler"]]
        times = gl.acc(s_["input"]); vals = gl.acc(s_["output"]).astype(np.float64)
        k = min(max(int(np.searchsorted(times, t)), 1), len(times) - 1)
        u = np.clip((t - times[k - 1]) / max(times[k] - times[k - 1], 1e-9), 0, 1)
        v = vals[k - 1] * (1 - u) + vals[k] * u
        if ch["target"]["path"] == "translation": T[i] = v
        elif ch["target"]["path"] == "rotation": R[i] = v / np.linalg.norm(v)
    return T, R

# ---------------------------------------------------------------- skeleton fit
frames, twists = {}, {}
for bone, f in cfg.get("frames", {}).items():
    wd = wdata[f["weapon"]]
    bi = sk.index[bone]
    tail_lm = spec["tails"].get(bone)
    kids = [c for c in sk.children[bi]]
    # old hand direction: wrist -> middle knuckle (finger3-1) or the old bone's +Y
    ref = [c for c in kids if "finger3-1" in sk.names[c]]
    h_old = sk.world[ref[0]][:3, 3] - sk.world[bi][:3, 3] if ref else sk.world[bi][:3, :3] @ [0, 1, 0]
    h_new = pts[tail_lm] - pts[[k for k, v in spec["bone_of"].items() if v == bone][0]]
    if f.get("secondary") == "draw":
        # string side of the bow = where the draw hand pulls: old from the old draw clip, new from the arrow nock
        clip = f.get("draw_clip", "Bow_Draw"); a_ = OLD_ANIMS[clip]; L_ = clip_length(a_)
        dh = sk.index[f.get("draw_hand", "wrist.R")]
        best = None
        for t in np.linspace(0, L_, 60):
            Wa = sk.fk(*old_local(a_, t))
            M = Wa[bi] @ IBM_OLD[bi]
            c_w = M[:3, :3] @ wd["centre_old"] + M[:3, 3]
            dist = np.linalg.norm(Wa[dh][:3, 3] - c_w)
            if best is None or dist > best[0]: best = (dist, M, c_w, Wa[dh][:3, 3])
        _, M, c_w, hand_w = best
        d_old = M[:3, :3].T @ (hand_w - c_w); d_old = d_old - (d_old @ wd["axis_old"]) * wd["axis_old"]
        nockp = pts[f["nock"]]; mid_n = (pts[f["tips"][0]] + pts[f["tips"][1]]) / 2
        d_new = nockp - mid_n; d_new = d_new - (d_new @ wd["axis_new"]) * wd["axis_new"]
        h_old, h_new = -unit(d_old), -unit(d_new)
        print("FRAME draw", bone, "full draw %.2f m" % best[0], np.round(h_old, 3), np.round(h_new, 3))
    elif f.get("secondary") == "bow_back":
        def back_dir(P, axis):
            t = (P - P.mean(0)) @ axis
            lo, hi = P[t.argmin()], P[t.argmax()]
            mid = (lo + hi) / 2; off = P.mean(0) - mid; off = off - (off @ axis) * axis
            return unit(off)
        Pn_ = V0[part == [i for i, w in enumerate(cfg["weapons"]) if w["name"] == f["weapon"]][0] + 1]
        h_old, h_new = back_dir(wd["pts_old"], wd["axis_old"]), back_dir(Pn_, wd["axis_new"])
        print("FRAME bow_back", bone, np.round(h_old, 3), np.round(h_new, 3))
    elif f.get("secondary") == "fit":
        # roll (and direction) of the weapon about its axis by shape matching against the old weapon
        from scipy.spatial import cKDTree as _KD
        from fit import axis_angle
        rng = np.random.default_rng(0)
        Pn = V0[part == [i for i, w in enumerate(cfg["weapons"]) if w["name"] == f["weapon"]][0] + 1]
        Pn = Pn[rng.choice(len(Pn), min(2000, len(Pn)), replace=False)]
        Po_ = wd["pts_old"][rng.choice(len(wd["pts_old"]), min(2000, len(wd["pts_old"])), replace=False)]
        Po_c = Po_ - Po_.mean(0); tree_o = _KD(Po_c)
        hb = pts[[k for k, v in spec["bone_of"].items() if v == bone][0]]
        best = None
        for sgn in ((1, -1) if f.get("allow_flip") else (1,)):
            an = wd["axis_new"] * sgn
            for th in np.radians(np.arange(0, 360, 4)):
                Rw = axis_angle(an, th) @ frame(an, h_new) @ frame(wd["axis_old"], h_old).T  # old rest -> new
                Q = (Rw.T @ (Pn - hb).T).T
                Qc = Q - Q.mean(0)
                d1 = tree_o.query(Qc)[0].mean(); d2 = _KD(Qc).query(Po_c)[0].mean()
                cost = d1 + d2
                if best is None or cost < best[0]: best = (cost, sgn, th, Rw)
        cost, sgn, th, Rw = best
        print("FRAME fit", bone, "cost %.4f" % cost, "flip", sgn, "roll", round(np.degrees(th)))
        frames[bone] = {"R": Rw}
        continue
    if f.get("secondary") == "up":
        clip, frac = f.get("old_up_clip", ["Attack", 0.4])
        a_ = OLD_ANIMS[clip]; Wa = sk.fk(*old_local(a_, clip_length(a_) * frac))
        Mo = Wa[bi] @ IBM_OLD[bi]
        up_o = wd["vo"][2] * np.sign((Mo[:3, :3] @ wd["vo"][2])[1])
        up_n = wd["vn"][2] * np.sign(wd["vn"][2][1])
        h_old, h_new = up_o, up_n
        print("FRAME up", bone, np.round(up_o, 3), np.round(up_n, 3))
    elif f.get("secondary") == "offset":
        # the weapon line relative to the holding bone (where the fist sits on the stock)
        wn = [w for w in cfg["weapons"] if w["name"] == f["weapon"]][0]
        a0 = pts[wn["axis"][0]]
        hb_new = pts[[k for k, v in spec["bone_of"].items() if v == bone][0]]
        d_new = (a0 - hb_new); d_new = d_new - (d_new @ wd["axis_new"]) * wd["axis_new"]
        hb_old = sk.world[bi][:3, 3]
        d_old = (wd["centre_old"] - hb_old); d_old = d_old - (d_old @ wd["axis_old"]) * wd["axis_old"]
        h_old, h_new = -d_old, -d_new
        print("FRAME offset", bone, "old", np.round(d_old, 3), "new", np.round(d_new, 3))
    frames[bone] = {"old": [wd["axis_old"], h_old], "new": [wd["axis_new"], h_new]}
lmj = {"points": {k: v.tolist() for k, v in pts.items()}, "frames": {b: ({"R": f["R"].tolist()} if "R" in f else {"old": [x.tolist() for x in f["old"]], "new": [x.tolist() for x in f["new"]]}) for b, f in frames.items()}}
REF_WORLD = None
if cfg.get("ref_clip"):
    _a = {a["name"]: a for a in gl.g["animations"]}[cfg["ref_clip"]]
    REF_WORLD = sk.fk(*old_local(_a, 0.0))
    print("REF pose from", cfg["ref_clip"])
fit0 = rigspec.make_fit(sk, lmj, cfg["kind"], ref_world=REF_WORLD)
for bone, t in cfg.get("twists", {}).items():
    wd = wdata[t["weapon_normal"]]
    bi = sk.index[bone]
    vn = wd["vn"][2]
    # new normal pointing away from the fitted bone head
    vn = vn * np.sign(vn @ (wd["centre_new"] - fit0.J[bi]))
    twists[bone] = {"old": wd["normal_old"].tolist(), "new": vn.tolist()}
lmj["twists"] = twists
fit = rigspec.make_fit(sk, lmj, cfg["kind"], ref_world=REF_WORLD)
J, Wfit = fit.J, fit.Wfit
nb = len(sk.names)
from gltfio import quat_to_mat
DELTA = cfg.get("retarget") == "delta"
# delta retarget: new local = new rest local * (old rest local^-1 * old local(t)); the new rest is the
# bind (Tripo) pose itself, so a clip frame equal to the old rest shows the model exactly as modelled
R_NEW_REST = np.array(sk.r)
if DELTA:
    for i in range(nb):
        p_ = sk.parent[i]
        Pm = Wfit[p_] if p_ >= 0 else sk.base[i][:3, :3]
        R_NEW_REST[i] = mat_to_quat(Pm.T @ Wfit[i])
def qmul_(a, b):
    x1, y1, z1, w1 = a; x2, y2, z2, w2 = b
    return np.array([w1*x2 + x1*w2 + y1*z2 - z1*y2, w1*y2 - x1*z2 + y1*w2 + z1*x2, w1*z2 + x1*y2 - y1*x2 + z1*w2, w1*w2 - x1*x2 - y1*y2 - z1*z2])
def qinv_(q): return np.array([-q[0], -q[1], -q[2], q[3]])
DELTA_REF = np.array(sk.r)
if DELTA and cfg.get("delta_ref_clip"):
    # the modelled (Tripo) pose stands for this clip's first frame (the idle stance), not the bind rest
    _a = {a["name"]: a for a in gl.g["animations"]}[cfg["delta_ref_clip"]]
    DELTA_REF = old_local(_a, 0.0)[1]
def retarget_rot(i, q):
    """old local rotation (xyzw) -> exported local rotation."""
    if not DELTA: return q
    d = qmul_(qinv_(DELTA_REF[i]), q)
    for key, f in cfg.get("delta_scale", {}).items():
        if key in sk.names[i]:
            if d[3] < 0: d = -d
            d = np.array([0, 0, 0, 1.0]) * (1 - f) + d * f; d /= np.linalg.norm(d)
    out = qmul_(R_NEW_REST[i], d)
    return out / np.linalg.norm(out)
GROUND_DY = 0.0
gcfg = cfg.get("ground")
if gcfg:
    a_ = {a["name"]: a for a in gl.g["animations"]}[gcfg["clip"]]
    To, Ro = old_local(a_, 0.0)
    Ro = np.array([retarget_rot(i, Ro[i]) for i in range(nb)])
    Tn = np.array(fit.t_new)
    Wg = sk.fk(Tn, Ro)
    feet = [sk.index[n] for n in gcfg["joints"] if n in sk.index]
    low = min(Wg[i][1, 3] for i in feet)
    tgt = gcfg.get("target_y", 0.06)
    if tgt == "bind":   # the clip's first frame stands where the modelled feet stand
        tgt = min(J[i][1] for i in feet)
    GROUND_DY = tgt - low
    print("GROUND lowest foot joint %.3f -> lift %.3f m" % (low, GROUND_DY))

# ---------------------------------------------------------------- per-LOD meshes and weights
deform = np.array([not any(s in n for s in cfg.get("no_deform", ["finger"])) for n in sk.names])
tails = np.zeros_like(J)
for i in range(nb):
    kids = [c for c in sk.children[i] if np.linalg.norm(J[c] - J[i]) > 1e-3]
    if kids:
        c = max(kids, key=lambda c: np.linalg.norm(sk.world[c][:3, 3] - sk.world[i][:3, 3]))
        tails[i] = J[c]
    else:
        tails[i] = J[i] + Wfit[i] @ np.array([0, 0.05 * fit.k, 0])
    if np.linalg.norm(tails[i] - J[i]) < 1e-3:
        tails[i] = J[i] + Wfit[i] @ np.array([0, 0.02, 0])
body_faces = np.all(part[F0] == 0, 1) & ~REMOVED_FACES
PV, PW = skinning.heat_weights(V0, F0[body_faces], J, tails, sk.parent, deform, voxel=cfg.get("voxel", 0.009))

# ---- old-model weights posed into the new mesh's pose (artist weights, no arm/torso bleeding)
def old_posed():
    g = gl.g
    IBMo = gl.acc(g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
    Bf = fit.bind_matrices()
    T = np.einsum("nij,njk->nik", Bf, IBMo)  # old bind -> fitted pose, per joint
    Ps, Ns, Ws = [], [], []
    skip = cfg.get("old_skip_meshes", [])
    for n in g["nodes"]:
        if "mesh" not in n or n.get("name") in skip: continue
        if any(n.get("name") == w.get("old_mesh") for w in cfg.get("weapons", [])): continue
        for p in g["meshes"][n["mesh"]]["primitives"]:
            a = p["attributes"]
            P = gl.acc(a["POSITION"]).astype(np.float64); N = gl.acc(a["NORMAL"]).astype(np.float64)
            Jn = gl.acc(a["JOINTS_0"]).astype(np.int64); Wt = gl.acc(a["WEIGHTS_0"]).astype(np.float64)
            Wt = Wt / np.maximum(Wt.sum(1, keepdims=True), 1e-9)
            Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
            M = np.einsum("nk,nkij->nij", Wt, T[Jn])
            Ps.append(np.einsum("nij,nj->ni", M, Ph)[:, :3])
            Nn = np.einsum("nij,nj->ni", M[:, :3, :3], N); Ns.append(Nn / np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9))
            Wd = np.zeros((len(P), nb), np.float32)
            np.add.at(Wd, (np.repeat(np.arange(len(P)), 4), Jn.reshape(-1)), Wt.reshape(-1))
            Ws.append(Wd)
    return np.concatenate(Ps), np.concatenate(Ns), np.concatenate(Ws)
OP, ON, OW = old_posed()
# fingers of the old weights fold into the wrist (finger bones do not deform the fused Tripo hands)
for i, nme in enumerate(sk.names):
    if not deform[i]:
        j = i
        while j >= 0 and not deform[j]: j = sk.parent[j]
        OW[:, j] += OW[:, i]; OW[:, i] = 0
print("OLD posed verts", len(OP))
from scipy.spatial import cKDTree
OT = cKDTree(OP)

def seg_dist(P, a, b):
    ab = b - a; t = np.clip(((P - a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
    return np.linalg.norm(P - (a + np.outer(t, ab)), axis=1)

ARM_INSIDE = {}
def arm_segmentation(Vd, Fd, Wd):
    """Arms by geometry: a vertex inside the capsule around shoulder->elbow->wrist that sees the arm axis
    from the inside belongs to the arm; its weights run along the chain with soft joints. Everything
    else loses its arm share (to the shoulder girdle)."""
    rad = cfg["arm_segmentation"].get("radius", 0.065)
    bvh = BVHTree.FromPolygons([tuple(v) for v in Vd], [tuple(int(x) for x in f) for f in Fd], all_triangles=True)
    out = Wd.copy()
    for side in ("L", "R"):
        S_, E_, W_ = J[sk.index["upperarm01." + side]], J[sk.index["lowerarm01." + side]], J[sk.index["wrist." + side]]
        U2 = J[sk.index["upperarm02." + side]]; L2 = J[sk.index["lowerarm02." + side]]
        ids = {n: sk.index[n + "." + side] for n in ("upperarm01", "upperarm02", "lowerarm01", "lowerarm02", "wrist", "shoulder01", "clavicle")}
        armset = [ids[n] for n in ("upperarm01", "upperarm02", "lowerarm01", "lowerarm02", "wrist")]
        lu, lf = np.linalg.norm(E_ - S_), np.linalg.norm(W_ - E_)
        def proj(P, a, b):
            ab = b - a; t = ((P - a) @ ab) / (ab @ ab); q = a + np.outer(np.clip(t, 0, 1), ab)
            return t, np.linalg.norm(P - q, axis=1), q
        tu, du, qu = proj(Vd, S_, E_); tf, df, qf = proj(Vd, E_, W_)
        dmin = np.minimum(du, df)
        cand = (dmin < rad) & (tu > -0.25) & (tf < 1.15)
        inside = np.zeros(len(Vd), bool)
        for i in np.nonzero(cand)[0]:
            q = qu[i] if du[i] <= df[i] else qf[i]
            dv = q - Vd[i]; L = np.linalg.norm(dv)
            if L < 0.012: inside[i] = True; continue
            dirv = Vector(dv / L)
            inside[i] = bvh.ray_cast(Vector(Vd[i]) + dirv * 0.004, dirv, L - 0.008)[0] is None
        # soften the capsule border (radius) and the shoulder end
        k = np.clip((rad - dmin) / (0.25 * rad), 0, 1) * inside
        k *= np.clip((tu + 0.25) / 0.3, 0, 1)
        # chain weights along the arm
        Wc = np.zeros((len(Vd), out.shape[1]), np.float32)
        s_u2 = np.linalg.norm(U2 - S_) / lu; s_l2 = np.linalg.norm(L2 - E_) / lf
        use_fore = (df < du) | (tu > 1.0)
        def blend(x, a, w): return np.clip((x - a) / w + 0.5, 0, 1)
        # upper arm: shoulder01 -> upperarm01 -> upperarm02 -> elbow blend
        b1 = blend(tu, 0.02, 0.12)               # shoulder01 -> upperarm01
        b2 = blend(tu, s_u2, 0.2)                # upperarm01 -> upperarm02
        e = np.where(use_fore, blend(tf * lf, 0.0, 0.07), blend((tu - 1) * lu, 0.0, 0.07))  # elbow
        b3 = blend(tf, s_l2, 0.25)               # lowerarm01 -> lowerarm02
        b4 = blend(tf, 0.97, 0.08)               # -> wrist
        up_w = 1 - e; fo_w = e
        Wc[:, ids["shoulder01"]] += up_w * (1 - b1)
        Wc[:, ids["upperarm01"]] += up_w * b1 * (1 - b2)
        Wc[:, ids["upperarm02"]] += up_w * b1 * b2
        Wc[:, ids["lowerarm01"]] += fo_w * (1 - b3)
        Wc[:, ids["lowerarm02"]] += fo_w * b3 * (1 - b4)
        Wc[:, ids["wrist"]] += fo_w * b3 * b4
        # non-arm vertices: arm share moves to the shoulder girdle
        not_arm = ~inside
        moved = out[not_arm][:, armset].sum(1)
        tmp = out[not_arm]; tmp[:, armset] = 0
        sh = cfg["arm_segmentation"].get("shoulder_share", 0.5)
        tmp[:, ids["shoulder01"]] += moved * sh; tmp[:, sk.index["spine01"]] += moved * (1 - sh)
        out[not_arm] = tmp
        out = out * (1 - k[:, None]) + Wc * k[:, None]
        print("ARMSEG", side, "arm verts", int(inside.sum()))
        ARM_INSIDE[side] = inside
    s_ = out.sum(1, keepdims=True)
    return out / np.maximum(s_, 1e-9)

def knight_weights(Vd, Fd, Wd):
    """Mounted unit: split rider / horse by the nearest visible bone; horse by regions (legs as chains,
    body + caparison rigid on HorseBack like the 0.6.0 horse cloth, neck/head chain, tail chain);
    rider keeps the old soldier weights restricted to rider bones."""
    kc = cfg["knight_regions"]
    rider_root = sk.index["root"]
    rider = np.zeros(nb, bool)
    stack = [rider_root]
    while stack:
        b = stack.pop(); rider[b] = True; stack += sk.children[b]
    bvh = BVHTree.FromPolygons([tuple(v) for v in Vd], [tuple(int(x) for x in f) for f in Fd], all_triangles=True)
    def vis(i, q):
        dv = q - Vd[i]; L = np.linalg.norm(dv)
        if L < 0.015: return True
        dirv = Vector(dv / L)
        return bvh.ray_cast(Vector(Vd[i]) + dirv * 0.005, dirv, L - 0.01)[0] is None
    def proj(P, a, b):
        ab = b - a; t = ((P - a) @ ab) / max(ab @ ab, 1e-12); q = a + np.outer(np.clip(t, 0, 1), ab)
        return t, np.linalg.norm(P - q, axis=1), q
    H = lambda n: J[sk.index[n]]
    # rider vs horse
    rb = [b for b in range(nb) if rider[b] and deform[b] and np.linalg.norm(tails[b] - J[b]) > 1e-3]
    Dr = np.stack([seg_dist(Vd, J[b], tails[b]) for b in rb], 1)
    near_r = np.array(rb)[Dr.argmin(1)]; dr = Dr.min(1)
    body_seg = proj(Vd, H("HorseBack"), H("HorseNeck"))
    dh = body_seg[1] - kc.get("body_radius", 0.35)
    # rider / horse split from the old soldier's own weights posed into this pose
    is_rider = (Wd * rider[None, :]).sum(1) > 0.5
    out = np.zeros_like(Wd)
    # rider: old weights restricted to rider bones
    wr_ = Wd[is_rider] * rider[None, :]
    srow = wr_.sum(1, keepdims=True)
    fb = (srow[:, 0] < 0.3)
    wr_ = np.where(srow > 1e-6, wr_ / np.maximum(srow, 1e-9), 0)
    if fb.any():
        Dsub = Dr[is_rider][fb]; idx = np.argsort(Dsub, 1)[:, :2]
        ww = 1 / np.maximum(np.take_along_axis(Dsub, idx, 1), 0.01) ** 4; ww /= ww.sum(1, keepdims=True)
        tmp = np.zeros((fb.sum(), nb)); np.put_along_axis(tmp, np.array(rb)[idx], ww, 1); wr_[fb] = tmp
    out[is_rider] = wr_
    # horse regions
    hv = ~is_rider
    Wh = np.zeros((len(Vd), nb), np.float32)
    back, neckb, headb = sk.index["HorseBack"], sk.index["HorseNeck"], sk.index["HorseHead"]
    zb, zn = H("HorseBack")[2], H("HorseNeck")[2]
    # body: rigid HorseBack, soft toward the neck around the withers
    f_neck = np.clip((Vd[:, 2] - (zn - 0.12)) / 0.24, 0, 1)
    Wh[:, back] = 1 - f_neck; Wh[:, neckb] = f_neck
    # neck / head chain
    tn, dn, _ = proj(Vd, H("HorseNeck"), H("HorseHead"))
    th, dhd, _ = proj(Vd, H("HorseHead"), pts["horse_nose"])
    neck_zone = (Vd[:, 2] > zn) & (np.minimum(dn, dhd) < kc.get("neck_radius", 0.32))
    w_head = np.clip((tn - 0.75) / 0.25, 0, 1)
    w_head = np.where(th > 0.0, 1.0, w_head)
    Wn = np.zeros_like(Wh); Wn[:, neckb] = 1 - w_head; Wn[:, headb] = w_head
    Wh = np.where(neck_zone[:, None], Wn, Wh)
    # tail
    # tail: one smooth run along base -> mid -> tip (hair strands spread wide, so a generous radius)
    tl0, tl1, tl2 = H("TailBase"), H("TailMid"), pts["tail_tip"]
    ta_, da_, _ = proj(Vd, tl0, tl1); tb_, db_, _ = proj(Vd, tl1, tl2)
    dmin_t = np.minimum(da_, db_)
    u = np.where(da_ <= db_, ta_ * 0.5, 0.5 + np.clip(tb_, 0, 1) * 0.5)   # 0 at the base .. 1 at the tip
    tail_zone = (Vd[:, 2] < zb - 0.02) & (dmin_t < kc.get("tail_radius", 0.28))
    w_mid = np.clip((u - 0.2) / 0.5, 0, 1)
    Wt = np.zeros_like(Wh); Wt[:, sk.index["TailBase"]] = 1 - w_mid; Wt[:, sk.index["TailMid"]] = w_mid
    k_t = np.clip((Vd[:, 2] - (zb - 0.02)) / -0.12, 0, 1) * tail_zone
    Wh = np.where(neck_zone[:, None], Wh, Wh * (1 - k_t[:, None]) + Wt * k_t[:, None])
    # legs (chains): each vertex belongs to its nearest leg only; generous radius below the knee
    # (fetlock feathering), visibility only above the knee (caparison / belly confusion)
    rl = kc.get("leg_radius", 0.12); rl_low = kc.get("leg_radius_low", 0.2)
    chains = (["FrontLUpper", "FrontLKnee", "FrontLHoof"], ["FrontRUpper", "FrontRKnee", "FrontRHoof"],
              ["HindLStifle", "HindLHock", "HindLHoof"], ["HindRStifle", "HindRHock", "HindRHoof"])
    data = []
    for chain in chains:
        A_, B_, C_ = H(chain[0]), H(chain[1]), H(chain[2])
        tip = C_ + np.array([0, -0.08, 0])
        t1, d1, q1 = proj(Vd, A_, B_); t2, d2, q2 = proj(Vd, B_, C_); t3, d3, q3 = proj(Vd, C_, tip)
        dmin = np.minimum(np.minimum(d1, d2), d3)
        data.append((chain, A_, B_, C_, t1, d1, q1, t2, d2, q2, d3, q3, dmin))
    nearest = np.argmin(np.stack([d[-1] for d in data], 1), 1)
    def bl(x, w): return np.clip(x / w + 0.5, 0, 1)
    for ci, (chain, A_, B_, C_, t1, d1, q1, t2, d2, q2, d3, q3, dmin) in enumerate(data):
        rad = np.where(Vd[:, 1] < B_[1], rl_low, rl)
        cand = (nearest == ci) & (dmin < rad) & (Vd[:, 1] < A_[1] + 0.05)
        for i in np.nonzero(cand & (Vd[:, 1] > B_[1]))[0]:
            q = (q1, q2, q3)[int(np.argmin([d1[i], d2[i], d3[i]]))][i]
            if not vis(i, q): cand[i] = False
        seg = np.argmin(np.stack([d1, d2, d3], 1), 1)
        Wl = np.zeros_like(Wh)
        e1 = np.where(seg == 0, bl((t1 - 1) * np.linalg.norm(B_ - A_), 0.12), 1.0)
        e2 = np.where(seg == 2, 1.0, np.where(seg == 1, bl((t2 - 1) * np.linalg.norm(C_ - B_), 0.08), 0.0))
        Wl[:, sk.index[chain[0]]] = 1 - e1
        Wl[:, sk.index[chain[1]]] = e1 * (1 - e2)
        Wl[:, sk.index[chain[2]]] = e1 * e2
        top_w = np.clip((Vd[:, 1] - (A_[1] - 0.1)) / 0.2, 0, 1)   # upper leg fades into the body
        k = np.clip((rad - dmin) / (0.3 * rad), 0, 1) * cand * (1 - top_w)
        Wh = Wh * (1 - k[:, None]) + Wl * k[:, None]
    out[hv] = Wh[hv]
    s_ = out.sum(1, keepdims=True)
    out = out / np.maximum(s_, 1e-9)
    print("KNIGHT rider verts", int(is_rider.sum()), "horse verts", int(hv.sum()))
    return out

def chain_param(P, pts_):
    """Closest point on a polyline: (distance, u = segment index + t)."""
    best_d = np.full(len(P), 1e9); best_u = np.zeros(len(P))
    for k in range(len(pts_) - 1):
        a, b = pts_[k], pts_[k + 1]; ab = b - a
        t = np.clip(((P - a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
        d = np.linalg.norm(P - (a + np.outer(t, ab)), axis=1)
        m = d < best_d
        best_d[m] = d[m]; best_u[m] = k + t[m]
    return best_d, best_u

def chain_weights(u, bones, delta=0.22):
    """Hat weights along a chain: bone j owns segment j (joint j -> j+1), 50/50 at the joints."""
    n = len(bones)
    W = np.zeros((len(u), nb), np.float32)
    j = np.clip(np.floor(u).astype(int), 0, n - 1); t = u - j
    j = np.minimum(j, n - 1); t = np.where(np.floor(u) >= n, 1.0, t)
    wj = np.ones(len(u))
    lo = t < delta; hi = t > 1 - delta
    wj = np.where(lo & (j > 0), 0.5 + t / (2 * delta), wj)
    wj = np.where(hi & (j < n - 1), 0.5 + (1 - t) / (2 * delta), wj)
    for idx in range(len(u)):
        W[idx, bones[j[idx]]] += wj[idx]
        if lo[idx] and j[idx] > 0: W[idx, bones[j[idx] - 1]] += 1 - wj[idx]
        elif hi[idx] and j[idx] < n - 1: W[idx, bones[j[idx] + 1]] += 1 - wj[idx]
        elif wj[idx] < 1: W[idx, bones[j[idx]]] += 1 - wj[idx]
    return W

HOPS = None
def bone_hops():
    global HOPS
    if HOPS is None:
        n = len(sk.names); HOPS = np.full((n, n), 99, np.int32)
        adj = [[] for _ in range(n)]
        for i, p_ in enumerate(sk.parent):
            if p_ >= 0: adj[i].append(p_); adj[p_].append(i)
        for s0 in range(n):
            HOPS[s0, s0] = 0; fr = [s0]
            while fr:
                nx = []
                for a_ in fr:
                    for b_ in adj[a_]:
                        if HOPS[s0, b_] > HOPS[s0, a_] + 1:
                            HOPS[s0, b_] = HOPS[s0, a_] + 1; nx.append(b_)
                fr = nx
    return HOPS

def prune_hops(W, max_hops=2):
    """Keep only bones within max_hops of the vertex's dominant bone along the skeleton (smoothing over
    welded fur / touching parts must not tie a leg to the neck or a hoof to the pelvis)."""
    H = bone_hops()
    nbw = W.shape[1]
    dom = W[:, :len(sk.names)].argmax(1)
    keep = H[dom][:, :nbw] <= max_hops if nbw == len(sk.names) else np.pad(H[dom] <= max_hops, ((0, 0), (0, nbw - len(sk.names))), constant_values=True)
    out = np.where(keep, W, 0)
    return out / np.maximum(out.sum(1, keepdims=True), 1e-9)

def cape_relax_chains(Vd, Wd):
    """Generic cape relax: arm weights fade out beyond r0..r1 from the arm axis (capes, fur mantles and
    coat skirts must not swing with a raised arm); the share goes to the shoulder and the chest."""
    ac = cfg["arm_chains"]
    r0, r1 = ac.get("r", [0.12, 0.2])
    for side, ch in ac["sides"].items():
        bones = [sk.index[b] for b in ch["arm"]]
        pts_ = [J[b] for b in bones] + [pts["hand." + side]]
        D_ = np.stack([seg_dist(Vd, pts_[k], pts_[k + 1]) for k in range(len(pts_) - 1)], 1)
        dist = D_.min(1)
        keep = np.clip((r1 - dist) / (r1 - r0), 0, 1)
        # the hand (last segment) keeps its weights within the hand radius
        hand_zone = ((D_.argmin(1) == len(pts_) - 2) & (dist < ac.get("hand_r", 0.11))) | (Wd[:, bones[-1]] > 0.25)
        keep[hand_zone] = 1.0
        moved = Wd[:, bones].sum(1) * (1 - keep)
        Wd[:, bones] *= keep[:, None]
        Wd[:, sk.index[ch["shoulder"]]] += moved * 0.4
        Wd[:, sk.index[ch["spine"]]] += moved * 0.6
    return Wd

def rigid_hands(Vd, Fd, Wd):
    """Fused Tripo hands move rigidly with the hand bone (soft at the cuff); vertices inside the hand
    capsule that cannot see its axis (thigh, coat behind the hand) are left alone."""
    hc = cfg["hands"]
    bvh_h = BVHTree.FromPolygons([tuple(v) for v in Vd], [tuple(int(x) for x in f) for f in Fd], all_triangles=True)
    for side, bone in hc["bones"].items():
        wi = sk.index[bone]
        a_, b_ = J[wi], pts["hand." + side]
        ab = b_ - a_
        t = ((Vd - a_) @ ab) / (ab @ ab)
        q = a_ + np.outer(np.clip(t, 0, 1), ab)
        r = np.linalg.norm(Vd - q, axis=1)
        rad = hc.get("radius", 0.06)
        inside = (r < rad) & (t > -0.3) & (t < 1.5)
        inside &= bone_hops()[Wd[:, :len(sk.names)].argmax(1), wi] <= 2
        for vi in np.nonzero(inside)[0]:
            dv = q[vi] - Vd[vi]; L = np.linalg.norm(dv)
            if L < 0.012: continue
            dirv = Vector(dv / L)
            if bvh_h.ray_cast(Vector(Vd[vi]) + dirv * 0.004, dirv, L - 0.008)[0] is not None:
                inside[vi] = False
        k = np.clip((t + 0.3) / 0.35, 0, 1) * np.clip((rad - r) / 0.015, 0, 1)
        k = np.where(inside, k, 0)[:, None]
        rigid = np.zeros_like(Wd); rigid[:, wi] = 1
        Wd = Wd * (1 - k) + rigid * k
    return Wd

def quad_small_parts(Vd, Fd, W):
    """Rigid head parts on their bones: jaw below the mouth line, ears, tusks, antler crowns."""
    qc = cfg["quad_regions"]; I = sk.index; Jp = lambda n: J[I[n]]
    W = W.copy()
    if "Jaw" in I and "jaw" in pts and qc.get("jaw_radius", 0) > 0:
        hj, jw, ns = Jp("Head"), pts["jaw"], pts.get("nose", Jp("Head"))
        mouth_y = (hj[1] + ns[1]) / 2 - qc.get("mouth_drop", 0.0)
        dj = np.linalg.norm(Vd - jw, axis=1)
        m = (Vd[:, 0] > hj[0] - 0.05) & (Vd[:, 1] < mouth_y) & (dj < qc["jaw_radius"]) & (Vd[:, 1] > jw[1] - qc.get("jaw_below", 0.1))
        head_share = W[m][:, [I[b] for b in ("Head", "Neck_02") if b in I]].sum(1) > 0.5
        idx = np.nonzero(m)[0][head_share]
        W[idx] = 0; W[idx, I["Jaw"]] = 1
    for nm, lmk in (("Ear_L", "ear.L"), ("Ear_R", "ear.R"), ("Tusk_L", "tusk.L"), ("Tusk_R", "tusk.R"), ("Antler_L", "antler.L"), ("Antler_R", "antler.R")):
        if nm in I and lmk in pts:
            key = nm.split("_")[0].lower() + "_radius"
            if "Antler" in nm:
                side = -1 if nm.endswith("_L") else 1
                m = (Vd[:, 1] > pts[lmk][1] - 0.05) & (np.sign(Vd[:, 2] + 1e-6) == side) & (Vd[:, 0] > Jp("Head")[0] - qc.get("antler_back", 0.6))
            else:
                if qc.get(key, 0) <= 0: continue
                m = (np.linalg.norm(Vd - pts[lmk], axis=1) < qc[key]) & (Vd[:, 1] > pts[lmk][1] - (0.03 if "Ear" in nm else 0.25))
            W[m] = 0; W[m, I[nm]] = 1
    return W

def quad_weights(Vd, Fd):
    """Quadruped by regions (no old-model transfer): spine/neck/head chain, four leg chains (nearest
    leg, visible from its axis above the elbow/stifle), tail chain, jaw / ears / tusks / antlers."""
    qc = cfg["quad_regions"]
    I = sk.index; Jp = lambda n: J[I[n]]
    bvh = BVHTree.FromPolygons([tuple(v) for v in Vd], [tuple(int(x) for x in f) for f in Fd], all_triangles=True)
    spine_b = [b for b in ["Pelvis", "Spine_01", "Spine_02", "Chest", "Neck_01", "Neck_02", "Head"] if b in I]
    spine_p = [Jp(b) for b in spine_b] + [pts.get("nose", Jp("Nose") if "Nose" in I else Jp("Head"))]
    tail_b = [b for b in ["Tail_01", "Tail_02", "Tail_03", "Tail_04", "Tail_05"] if b in I]
    tail_p = [Jp(b) for b in tail_b]; tail_p.append(tail_p[-1] + (tail_p[-1] - tail_p[-2]) * qc.get("tail_tip", 0.8))
    ds, us = chain_param(Vd, spine_p)
    W = chain_weights(us, [I[b] for b in spine_b])
    # chest ruff / throat fur hanging below the jaw follows the chest and the neck base, never the head
    if "jaw" in pts and "Chest" in I:
        Dl = np.min(np.stack([chain_param(Vd, [Jp(f"UpperLeg_{k_}_{s_}"), Jp(f"LowerLeg_{k_}_{s_}"), Jp(f"Foot_{k_}_{s_}"), Jp(f"Toe_{k_}_{s_}")])[0]
                              for k_ in ("Front", "Hind") for s_ in ("L", "R")], 1), 1)
        low = (Vd[:, 1] < pts["jaw"][1] - qc.get("ruff_margin", 0.12)) & (us > spine_b.index("Neck_01") + 0.5) & (Dl > qc.get("ruff_leg_clear", 0.12))
        sub = [b for b in ["Spine_02", "Chest", "Neck_01"] if b in I]
        d2, u2 = chain_param(Vd[low], [Jp(b) for b in sub] + [Jp("Neck_02")])
        W[low] = chain_weights(u2, [I[b] for b in sub])
        ds[low] = d2
    # legs
    legs = []
    for side in ("L", "R"):
        for kind_ in ("Front", "Hind"):
            top = f"Shoulder_{side}" if kind_ == "Front" else f"Hip_{side}"
            bones = [top, f"UpperLeg_{kind_}_{side}", f"LowerLeg_{kind_}_{side}", f"Foot_{kind_}_{side}", f"Toe_{kind_}_{side}"]
            P_ = [Jp(b) for b in bones]; P_.append(P_[-1] + (P_[-1] - P_[-2]) * 0.6)
            dl, ul = chain_param(Vd, P_)
            legs.append((bones, P_, dl, ul))
    D = np.stack([l[2] for l in legs], 1); near = D.argmin(1)
    LEGS = []
    r_top, r_low = qc.get("leg_radius_top", 0.3), qc.get("leg_radius_low", 0.16)
    for li, (bones, P_, dl, ul) in enumerate(legs):
        y_top, y_mid = P_[1][1], P_[2][1]
        rad = np.interp(Vd[:, 1], [0, y_mid, y_top], [r_low, r_low, r_top])
        below = Vd[:, 1] < y_mid + qc.get("leg_own_above_knee", 0.12)   # under the elbow/stifle only legs reach
        cand = (near == li) & (dl < rad) & (ul > 0.6) & ((dl < ds * qc.get("leg_vs_body", 0.9)) | below)
        # visibility (above the elbow / stifle: belly, chest and the other legs are close)
        for i in np.nonzero(cand & (Vd[:, 1] > y_mid))[0]:
            u = ul[i]; k = min(int(u), len(P_) - 2); t = u - k
            q = P_[k] + (P_[k + 1] - P_[k]) * t
            dv = q - Vd[i]; L = np.linalg.norm(dv)
            if L > 0.02:
                dirv = Vector(dv / L)
                if bvh.ray_cast(Vector(Vd[i]) + dirv * 0.005, dirv, L - 0.01)[0] is not None: cand[i] = False
        Wl = chain_weights(np.clip(ul, 0, len(bones) - 1e-6), [I[b] for b in bones])
        # fade the leg's top into the body
        k = np.clip((ul - 0.6) / 0.6, 0, 1) * cand
        LEGS.append((k, Wl))
    # tail
    dt, ut = chain_param(Vd, tail_p)
    behind = Vd[:, 0] < Jp("Pelvis")[0] + qc.get("tail_front", 0.05)
    tcand = behind & (dt < qc.get("tail_radius", 0.35)) & (dt < ds)
    Wt = chain_weights(np.clip(ut, 0, len(tail_b) - 1e-6), [I[b] for b in tail_b])
    kt = np.clip((Jp("Pelvis")[0] + qc.get("tail_front", 0.05) - Vd[:, 0]) / 0.15, 0, 1) * tcand
    W = W * (1 - kt[:, None]) + Wt * kt[:, None]
    # jaw: below the mouth line, in front of the head joint
    if "Jaw" in I and "jaw" in pts:
        hj, jw, ns = Jp("Head"), pts["jaw"], pts.get("nose", Jp("Head"))
        mouth_y = (hj[1] + ns[1]) / 2 - qc.get("mouth_drop", 0.0)
        dj = np.linalg.norm(Vd - jw, axis=1)
        m = (Vd[:, 0] > hj[0] - 0.05) & (Vd[:, 1] < mouth_y) & (dj < qc.get("jaw_radius", 0.25)) & (Vd[:, 1] > Jp("LowerLeg_Front_L")[1]) \
            & (Vd[:, 1] > jw[1] - qc.get("jaw_below", 0.1))
        W[m] = 0; W[m, I["Jaw"]] = 1
    for nm, lmk, rad in (("Ear_L", "ear.L", 0.14), ("Ear_R", "ear.R", 0.14), ("Tusk_L", "tusk.L", 0.12), ("Tusk_R", "tusk.R", 0.12),
                         ("Antler_L", "antler.L", None), ("Antler_R", "antler.R", None)):
        if nm in I and lmk in pts:
            r_ = qc.get(nm.split("_")[0].lower() + "_radius", rad or 0.4)
            d_ = np.linalg.norm(Vd - pts[lmk], axis=1)
            above = Vd[:, 1] > pts[lmk][1] - (0.02 if "Ear" in nm or "Antler" in nm else 0.2)
            m = (d_ < r_) & above
            if "Antler" in nm:  # the whole antler crown on this side
                side = -1 if nm.endswith("_L") else 1
                m = (Vd[:, 1] > pts[lmk][1] - 0.05) & (np.sign(Vd[:, 2] + 1e-6) == side) & (Vd[:, 0] > Jp("Head")[0] - 0.6)
            W[m] = 0; W[m, I[nm]] = 1
    legk = np.zeros(len(Vd))
    for k, Wl in LEGS:
        W = W * (1 - k[:, None]) + Wl * k[:, None]
        legk = np.maximum(legk, k)
    W = skinning.smooth(W, Fd, len(Vd), iters=qc.get("smooth", 3))
    W = prune_hops(W, qc.get("max_hops", 2))
    print("QUAD legs", [int((near == li).sum()) for li in range(4)], "tail", int(tcand.sum()))
    return W

def cape_relax(Vd, Wd):
    """Garment layers far from an arm (capelets, tunic sides) must not take the arm's full rotation:
    beyond r0 the arm share fades out (r1) into the shoulder girdle of that side."""
    r0, r1 = cfg.get("cape_r", [0.075, 0.13])
    for side in ("L", "R"):
        arm = [sk.index[n] for n in sk.names if n.endswith("." + side) and n.split(".")[0] in ("upperarm01", "upperarm02", "lowerarm01", "lowerarm02", "wrist")]
        if not arm: continue
        segs = [(J[sk.index["upperarm01." + side]], J[sk.index["lowerarm01." + side]]), (J[sk.index["lowerarm01." + side]], J[sk.index["wrist." + side]])]
        dist = np.min([seg_dist(Vd, a, b) for a, b in segs], 0)
        keep = np.clip((r1 - dist) / (r1 - r0), 0, 1)
        moved = Wd[:, arm].sum(1) * (1 - keep)
        Wd[:, arm] *= keep[:, None]
        Wd[:, sk.index["shoulder01." + side]] += moved * 0.5
        Wd[:, sk.index["spine01"]] += moved * 0.5
    return Wd

from mathutils.bvhtree import BVHTree
from mathutils import Vector

def visibility_filter(Vd, Fd, Wd):
    """Drop bones the vertex cannot 'see' through the mesh (a sleeve does not see the hip, a tunic side
    under a hanging arm does not see the arm); vertices left with almost nothing take the visible
    nearest bones."""
    bvh = BVHTree.FromPolygons([tuple(v) for v in Vd], [tuple(int(x) for x in f) for f in Fd], all_triangles=True)
    heads = J; tl = tails
    dmat = np.stack([seg_dist(Vd, heads[b], tl[b]) if deform[b] else np.full(len(Vd), 9.0) for b in range(nb)], 1)
    out = Wd.copy(); fixed = 0; dropped = 0
    near = np.argsort(dmat, 1)[:, :4]
    for i in range(len(Vd)):
        cand = set(np.nonzero(Wd[i] > 0.02)[0].tolist()) | set(near[i].tolist())
        vis = {}
        p = Vector(Vd[i])
        for b in cand:
            a_, b_ = heads[b], tl[b]; ab = b_ - a_
            t = np.clip(((Vd[i] - a_) @ ab) / max(ab @ ab, 1e-12), 0, 1); q = a_ + t * ab
            dv = q - Vd[i]; L = np.linalg.norm(dv)
            if L < 0.02: vis[b] = True; continue
            dirv = Vector(dv / L)
            hit = bvh.ray_cast(p + dirv * 0.006, dirv, L - 0.012)
            vis[b] = hit[0] is None
        for b, ok in vis.items():
            if not ok and out[i, b] > 0:
                out[i, b] = 0; dropped += 1
        if out[i].sum() < 0.35:
            vb = [b for b, ok in vis.items() if ok and deform[b]]
            if vb:
                w = np.array([1.0 / max(dmat[i, b], 0.01) ** 4 for b in vb])
                out[i] = 0; out[i, vb] = w / w.sum(); fixed += 1
    print("VIS dropped", dropped, "refilled", fixed)
    s_ = out.sum(1, keepdims=True)
    return np.where(s_ > 1e-6, out / np.maximum(s_, 1e-9), Wd)

def old_weights(Vd, Fd):
    N = np.zeros_like(Vd)
    fn = np.cross(Vd[Fd[:, 1]] - Vd[Fd[:, 0]], Vd[Fd[:, 2]] - Vd[Fd[:, 0]])
    for k in range(3): np.add.at(N, Fd[:, k], fn)
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)
    d, idx = OT.query(Vd, k=12)
    agree = np.einsum("nkj,nj->nk", ON[idx], N)
    score = d * (1.6 - 0.6 * agree)
    best = np.argmin(score, 1)
    j = idx[np.arange(len(Vd)), best]; dd = d[np.arange(len(Vd)), best]
    return OW[j].copy(), dd

W_glob = None
os.makedirs(out_dir, exist_ok=True)
texdir = os.path.join(out_dir, cfg.get("texdir_name", cfg["prefix"] + "-textures"))
if os.path.isdir(texdir): shutil.rmtree(texdir)
os.makedirs(texdir)
albedo = Image.open(os.path.join(work, cfg["src"], "albedo.png")).convert("RGB")

JIDX0 = dict(sk.index); JIDX0.update({n: len(sk.names) + i for i, n in enumerate(cfg.get("extra_joints", []))})
def build_lod(lod, lcfg):
    budget = lcfg["tris"]
    parts_out = []
    groups = [(0, "body", None)] + [(i + 1, w["name"], w["bone"]) for i, w in enumerate(cfg.get("weapons", []))]
    total = len(F0)
    for pid, pname, pbone in groups:
        fm = np.all(part[F0] == pid, 1) & ~REMOVED_FACES
        if not fm.any(): continue
        Fp = F0[fm]; UVp = UV0[fm]
        used = np.unique(Fp); remap = -np.ones(len(V0), np.int64); remap[used] = np.arange(len(used))
        Vp = V0[used]; Fp = remap[Fp]
        target = max(int(budget * len(Fp) / total), 40)
        Vd, Fd, UVd = skinning.decimate(Vp, Fp, UVp, target, name=f"{lod}_{pname}")
        if pid == 0 and cfg.get("weights") == "heat":
            Wd = skinning.transfer(PV, PW, Vd)
            Wd[:, ~deform] = 0
            Wd = Wd / np.maximum(Wd.sum(1, keepdims=True), 1e-9)
            Wd = prune_hops(Wd, cfg.get("max_hops", cfg.get("quad_regions", {}).get("max_hops", 2)))
            Wd = skinning.smooth(Wd, Fd, len(Vd), iters=cfg.get("smooth", 2))
            if cfg.get("quad_regions"):
                Wd = quad_small_parts(Vd, Fd, Wd)
            if cfg.get("arm_chains"):
                Wd = cape_relax_chains(Vd, Wd)
            if cfg.get("hands"):
                Wd = rigid_hands(Vd, Fd, Wd)
            # rivets, rings, studs: rigid with the surface they sit on
            cl = comps.components(Vd, Fd, weld=1e-7)
            ids, cnt = np.unique(cl, return_counts=True)
            for c in ids[cnt < cfg.get("glue_below", 64)]:
                m = cl == c
                if (~m).any():
                    dd_, jj = cKDTree(Vd[~m]).query(Vd[m])
                    Wd[m] = Wd[~m][jj[int(np.argmin(dd_))]]
        elif pid == 0 and cfg.get("quad_regions"):
            Wd = quad_weights(Vd, Fd)
        elif pid == 0:
            Wh = skinning.transfer(PV, PW, Vd)
            if cfg.get("weights", "old") == "old":
                Wo, dd = old_weights(Vd, Fd)
                far = cfg.get("old_far", 0.06)
                blend = np.clip((dd - far) / far, 0, 1)[:, None]  # far from every old surface: bone heat
                Wd = (1 - blend) * Wo + blend * Wh
                if cfg.get("visibility", True):
                    Wd = visibility_filter(Vd, Fd, Wd)
                print("OLDW", lod, pname, "far verts", int((blend[:, 0] > 0.5).sum()), "of", len(Vd))
            else:
                Wd = Wh
            Wd = skinning.smooth(Wd, Fd, len(Vd), iters=cfg.get("smooth", 3))
            Wd = prune_hops(Wd, cfg.get("max_hops", 3))   # no left-shoulder weight on a right hand
            if cfg.get("knight_regions"):
                Wd = knight_weights(Vd, Fd, Wd)
                Wd = skinning.smooth(Wd, Fd, len(Vd), iters=2)
            if cfg.get("arm_segmentation"):
                Wd = arm_segmentation(Vd, Fd, Wd)
            # fused Tripo hands: rigid on the wrist (fingers cannot bend around a fused grip), soft cuff
            for side in ("L", "R"):
                wi = sk.index.get("wrist." + side)
                if wi is None or ("hand." + side) not in pts: continue
                a_, b_ = J[wi], pts["hand." + side]
                hl = np.linalg.norm(b_ - a_)
                ab = b_ - a_
                t = ((Vd - a_) @ ab) / (ab @ ab)
                q = a_ + np.outer(np.clip(t, 0, 1), ab)
                r = np.linalg.norm(Vd - q, axis=1)
                rad = cfg.get("hand_radius", 0.055)
                inside = (r < rad) & (t > -0.35) & (t < 1.6)
                # only vertices that already belong to this arm (a hand resting on the other shoulder must
                # not pull the collar along)
                Hh = bone_hops()
                dom_ = Wd[:, :len(sk.names)].argmax(1)
                inside &= Hh[dom_, wi] <= 2
                if inside.any():
                    bvh_h = BVHTree.FromPolygons([tuple(v) for v in Vd], [tuple(int(x) for x in f) for f in Fd], all_triangles=True)
                    for vi in np.nonzero(inside)[0]:
                        dv = q[vi] - Vd[vi]; L = np.linalg.norm(dv)
                        if L < 0.012: continue
                        dirv = Vector(dv / L)
                        if bvh_h.ray_cast(Vector(Vd[vi]) + dirv * 0.004, dirv, L - 0.008)[0] is not None:
                            inside[vi] = False
                k = np.clip((t + 0.35) / 0.4, 0, 1) * np.clip((rad - r) / 0.015, 0, 1)
                k = np.where(inside, k, 0)[:, None]
                rigid = np.zeros_like(Wd); rigid[:, wi] = 1
                Wd = Wd * (1 - k) + rigid * k
            if cfg.get("cape_relax"):
                Wd = cape_relax(Vd, Wd)
            Wd[:, ~deform] = 0
            Wd = prune_hops(Wd, cfg.get("max_hops", 3))
            # tear: faces spanning far-apart bones (a hand fused onto the other shoulder, a fist fused to the
            # hip) would stretch into membranes; they are dropped and the cut edges stay with their bones
            dom_ = Wd[:, :len(sk.names)].argmax(1); Hh = bone_hops()
            far = (Hh[dom_[Fd[:, 0]], dom_[Fd[:, 1]]] > cfg.get("tear_hops", 4)) | (Hh[dom_[Fd[:, 1]], dom_[Fd[:, 2]]] > cfg.get("tear_hops", 4)) \
                | (Hh[dom_[Fd[:, 0]], dom_[Fd[:, 2]]] > cfg.get("tear_hops", 4))
            if far.any():
                print("TEAR faces", int(far.sum()), "of", len(Fd))
                Fd = Fd[~far]; UVd = UVd[~far]
            # rivets / studs / buckles: rigid with the piece they sit on (nearest vertex of any other component)
            cl = comps.components(Vd, Fd, weld=1e-7)
            ids, cnt = np.unique(cl, return_counts=True)
            big = np.isin(cl, ids[cnt >= cfg.get("glue_target_min", 300)])
            if big.any():
                bt = cKDTree(Vd[big]); Wbig = Wd[big]
                for c in ids[cnt < cfg.get("glue_below", 64)]:
                    m = cl == c
                    dd_, jj = bt.query(Vd[m])
                    Wd[m] = Wbig[jj[int(np.argmin(dd_))]]
            # whole Tripo pieces that must never follow an arm (hoods, capes draped over a raised arm)
            if cfg.get("no_arm_comps"):
                cl_d = comps.components(Vd, Fd, weld=1e-7)
                # map decimated vertices to source components by nearest source vertex
                src_tree = cKDTree(V0); _, sj = src_tree.query(Vd)
                m = np.isin(lab[sj], cfg["no_arm_comps"])
                arm_all = [i for i, n in enumerate(sk.names) if n.split(".")[0] in ("upperarm01", "upperarm02", "lowerarm01", "lowerarm02", "wrist") or n.startswith("finger")]
                moved = Wd[m][:, arm_all].sum(1)
                tmp = Wd[m]; tmp[:, arm_all] = 0
                tmp[:, sk.index["spine01"]] += moved * 0.5; tmp[:, sk.index["neck01"]] += moved * 0.5
                Wd[m] = tmp
                Wd = skinning.smooth(Wd, Fd, len(Vd), iters=2, frozen=None)
                print("NOARM verts", int(m.sum()), "arm share moved %.1f" % moved.sum())
            for rc in cfg.get("rigid_comps", []):
                src_tree = cKDTree(V0); _, sj = src_tree.query(Vd)
                m = np.isin(lab[sj], rc["comps"])
                Wd[m] = 0; Wd[m, sk.index[rc["bone"]]] = 1
                print("RIGIDC", rc["bone"], int(m.sum()))
            for rr in cfg.get("rigid", []):
                lo, hi = RAW(rr["box"][0]), RAW(rr["box"][1])
                m = np.all((Vd >= lo) & (Vd <= hi), 1)
                for side in ("L", "R"):
                    if side in ARM_INSIDE and len(ARM_INSIDE[side]) == len(Vd): m &= ~ARM_INSIDE[side]
                Wd[m] = 0; Wd[m, sk.index[rr["bone"]]] = 1
                print("RIGID", rr["bone"], int(m.sum()))
            for rb in cfg.get("rigid_below", []):
                bi_ = sk.index[rb["bone"]]
                m = (Vd[:, 1] < J[bi_][1] + rb.get("up", 0.05)) & (np.linalg.norm((Vd - J[bi_])[:, [0, 2]], axis=1) < rb.get("r", 0.15))
                Wd[m] = 0; Wd[m, bi_] = 1
        else:
            Wd = np.zeros((len(Vd), nb + len(cfg.get("extra_joints", []))), np.float32); Wd[:, JIDX0[pbone]] = 1
        parts_out.append((pname, Vd, Fd, UVd, Wd))
    return parts_out

def qmul(a, b):
    x1, y1, z1, w1 = a; x2, y2, z2, w2 = b
    return np.array([w1*x2 + x1*w2 + y1*z2 - z1*y2, w1*y2 - x1*z2 + y1*w2 + z1*x2, w1*z2 + x1*y2 - y1*x2 + z1*w2, w1*w2 - x1*x2 - y1*y2 - z1*z2])

def offhand_locks():
    """Second hand on a two-handed weapon: in every frame where the OLD model's off hand is on its
    weapon, the new off hand is solved (two-bone IK) onto its grip on the new weapon, i.e. the same
    place relative to the weapon hand as in the Tripo pose. Returns {clip: {bones, rot: {i: f(times)}}}."""
    out = {}
    spec_l = cfg.get("offhand")
    if not spec_l: return out
    from gltfio import quat_to_mat
    side = spec_l["side"]; holder = sk.index[spec_l["holder"]]
    up = sk.index[f"upperarm01.{side}"]; el = sk.index[f"lowerarm01.{side}"]; wr = sk.index[f"wrist.{side}"]
    wname = spec_l["weapon"]; Po = wdata[wname]["pts_old"]
    Bf = fit.bind_matrices()
    rel = np.linalg.inv(Bf[holder]) @ Bf[wr]
    near, far = spec_l.get("near", 0.07), spec_l.get("far", 0.14)
    for name, a in OLD_ANIMS.items():
        if name in spec_l.get("skip", []): continue
        # key times of this clip (all channels share the baked timeline)
        times = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]]))
        rows = {up: [], el: [], wr: []}
        any_lock = False
        for t in times:
            To, Ro = old_local(a, t)
            Wo = sk.fk(To, Ro)
            Mo = Wo[holder] @ IBM_OLD[holder]
            Q = (Mo[:3, :3] @ Po.T).T + Mo[:3, 3]
            d = np.linalg.norm(Q - Wo[wr][:3, 3], axis=1).min()
            w = float(np.clip((far - d) / (far - near), 0, 1)); w = w * w * (3 - 2 * w)
            Tn = fit.t_new.copy(); Rn = Ro.copy()
            if w > 0.001:
                any_lock = True
                Wn = sk.fk(Tn, Rn)
                target = Wn[holder] @ rel
                Rn = solve_arm(Tn, Rn, up, el, wr, target, w)
            for b in rows: rows[b].append(Rn[b])
        if any_lock:
            fns = {}
            for b, qs in rows.items():
                qs = np.array(qs)
                for k in range(1, len(qs)):
                    if qs[k] @ qs[k - 1] < 0: qs[k] = -qs[k]
                fns[b] = (lambda tt, qs=qs, times=times: np.array([qs[min(int(np.searchsorted(times, x - 1e-6)), len(qs) - 1)] for x in tt]))
            out[name] = {"bones": set(rows), "rot": fns}
            print("OFFHAND", name, "locked frames", int(sum(1 for _ in times)))
    return out

def rot_quat(M):
    return mat_to_quat(M)

def solve_arm(T, R, up, el, wr, target, w):
    """Two-bone IK (shoulder->elbow->wrist) toward target position, then the wrist rotation; blended by w."""
    from gltfio import quat_to_mat
    R = R.copy()
    W = sk.fk(T, R)
    A, B, C = W[up][:3, 3], W[el][:3, 3], W[wr][:3, 3]
    goal = C + w * (target[:3, 3] - C)
    a, b = np.linalg.norm(B - A), np.linalg.norm(C - B)
    dist = np.clip(np.linalg.norm(goal - A), abs(a - b) + 1e-4, a + b - 1e-4)
    # elbow: bend so |C - A| == dist
    n = np.cross(B - A, C - B)
    if np.linalg.norm(n) < 1e-6: n = np.cross(B - A, [0, 0, 1])
    n = unit(n)
    cur = np.arccos(np.clip(np.dot(unit(A - B), unit(C - B)), -1, 1))
    want = np.arccos(np.clip((a * a + b * b - dist * dist) / (2 * a * b), -1, 1))
    from fit import axis_angle, rot_between
    dR = axis_angle(n, -(want - cur))
    Pw = W[sk.parent[el]][:3, :3]
    Lw = W[el][:3, :3]
    R[el] = mat_to_quat(Pw.T @ dR @ Lw)
    W = sk.fk(T, R)
    C2 = W[wr][:3, 3]
    dR2 = rot_between(C2 - A, goal - A)
    Pu = W[sk.parent[up]][:3, :3]
    R[up] = mat_to_quat(Pu.T @ dR2 @ W[up][:3, :3])
    W = sk.fk(T, R)
    # wrist orientation: slerp toward the grip
    cur_r = W[wr][:3, :3]; tgt = target[:3, :3]
    q0, q1 = mat_to_quat(cur_r), mat_to_quat(tgt)
    if q0 @ q1 < 0: q1 = -q1
    q = q0 * (1 - w) + q1 * w; q /= np.linalg.norm(q)
    R[wr] = mat_to_quat(W[sk.parent[wr]][:3, :3].T @ quat_to_mat(q))
    return R

def vertex_normals(V, F):
    fn = np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]])
    N = np.zeros_like(V)
    for k in range(3): np.add.at(N, F[:, k], fn)
    return N / np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)

def split_uv(V, F, UV):
    """Unique (vertex, uv) pairs -> glTF vertex arrays."""
    key = np.concatenate([F.reshape(-1, 1).astype(np.float64), np.round(UV.reshape(-1, 2), 6)], 1)
    u, inv = np.unique(key, axis=0, return_inverse=True)
    return u[:, 0].astype(np.int64), u[:, 1:], inv.reshape(-1, 3)

g_old = gl.g
summary = {}
LOCKS = offhand_locks()
hip_i = sk.index[spec["bone_of"].get("pelvis", sk.names[sk.order[0]])]
K_MOTION = float(J[hip_i][1] / sk.world[hip_i][1, 3]) if sk.world[hip_i][1, 3] > 0.05 else fit.k
const_t = {}
def new_local(a, t):
    """Local T/R of the exported clip at time t (same translation rule as the export; locks applied)."""
    To, Ro = old_local(a, t)
    Tn = np.array(fit.t_new)
    for i in range(nb):
        key = (a["name"], i)
        if key not in const_t:
            const_t[key] = True
            for ch in a["channels"]:
                if ch["target"]["path"] == "translation" and ch["target"]["node"] == sk.joint_nodes[i]:
                    v = gl.acc(a["samplers"][ch["sampler"]]["output"])
                    const_t[key] = np.abs(v - v[0]).max() < 1e-4
        if not const_t[key]:
            Tn[i] = fit.t_new[i] + (To[i] - sk.t[i]) * K_MOTION
    Ro = np.array([retarget_rot(i, Ro[i]) for i in range(nb)])
    lk = LOCKS.get(a["name"])
    if lk is not None:
        for b in lk["bones"]:
            Ro[b] = lk["rot"][b](np.array([t]))[0]
    return Tn, Ro

def leg_locks():
    """Legs whose segment lengths changed (horse): per frame two-bone IK so each hoof follows the old
    hoof path (plus the constant stance offset between the two rigs) with the old hoof orientation:
    planted hooves stay planted, the knee bends in the animation's own plane."""
    global GROUND_DY
    out = {}
    root_i = [i for i in range(nb) if sk.parent[i] < 0][0]
    if cfg.get("leg_ik"):
        # the modelled legs stand almost straight; the old clips keep a little knee give at rest. Lower
        # the body so the new legs keep the same fraction of their length as the old ones in the idle stance.
        a0 = OLD_ANIMS.get(cfg.get("leg_ik_ref", "Idle"))
        To, Ro = old_local(a0, 0.0); Wo = sk.fk(To, Ro)
        Tn, Rn = new_local(a0, 0.0); Wn = sk.fk(Tn, Rn)
        drops = []
        for chain in cfg["leg_ik"]:
            up, el, ft = (sk.index[b] for b in chain)
            Lo = np.linalg.norm(sk.world[el][:3, 3] - sk.world[up][:3, 3]) + np.linalg.norm(sk.world[ft][:3, 3] - sk.world[el][:3, 3])
            Ln = np.linalg.norm(J[el] - J[up]) + np.linalg.norm(J[ft] - J[el])
            ratio = np.linalg.norm(Wo[ft][:3, 3] - Wo[up][:3, 3]) / Lo
            tgt = Wo[ft][:3, 3] + (J[ft] - sk.world[ft][:3, 3])
            v = Wn[up][:3, 3] - tgt
            # lower the hip/shoulder until |v| == ratio * Ln
            need = ratio * Ln; h = np.linalg.norm(v[[0, 2]])
            y_ok = np.sqrt(max(need * need - h * h, 0.0))
            drops.append(v[1] - y_ok)
        # and every locomotion frame must stay within reach (99% of full extension)
        for name in cfg.get("leg_ik_clips", ["Walk", "Trot", "Run"]):
            a1 = OLD_ANIMS.get(name)
            if a1 is None: continue
            L1 = clip_length(a1)
            for t in np.linspace(0, L1, 40):
                To, Ro = old_local(a1, t); Wo = sk.fk(To, Ro)
                Tn, Rn = new_local(a1, t); Wn = sk.fk(Tn, Rn)
                for chain in cfg["leg_ik"]:
                    up, el, ft = (sk.index[b] for b in chain)
                    Ln = (np.linalg.norm(J[el] - J[up]) + np.linalg.norm(J[ft] - J[el])) * 0.985
                    v = Wn[up][:3, 3] - (Wo[ft][:3, 3] + (J[ft] - sk.world[ft][:3, 3]))
                    h = np.linalg.norm(v[[0, 2]])
                    drops.append(v[1] - np.sqrt(max(Ln * Ln - h * h, 0.0)))
        GROUND_DY = -float(max(np.mean(drops[:len(cfg["leg_ik"])]), np.percentile(drops, 97)))
        print("LEGIK body lowered by %.3f m (old knee give)" % -GROUND_DY)
    for chain in cfg.get("leg_ik", []):
        up, el, ft = (sk.index[b] for b in chain)
        d = J[ft] - sk.world[ft][:3, 3]
        for name, a in OLD_ANIMS.items():
            times = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]]))
            rows = {up: [], el: [], ft: []}
            for t in times:
                To, Ro = old_local(a, t)
                Wo = sk.fk(To, Ro)
                Tn, Rn = new_local(a, t)
                Tn[root_i] = Tn[root_i] + np.linalg.inv(sk.base[root_i][:3, :3]) @ np.array([0, GROUND_DY, 0])
                target = np.eye(4); target[:3, :3] = Wo[ft][:3, :3]; target[:3, 3] = Wo[ft][:3, 3] + d
                Rn = solve_arm(Tn, Rn, up, el, ft, target, 1.0)
                for b in rows: rows[b].append(Rn[b])
            entry = out.setdefault(name, {"bones": set(), "rot": {}})
            for b, qs in rows.items():
                qs = np.array(qs)
                for k in range(1, len(qs)):
                    if qs[k] @ qs[k - 1] < 0: qs[k] = -qs[k]
                entry["bones"].add(b)
                entry["rot"][b] = (lambda tt, qs=qs, times=times: np.array([qs[min(int(np.searchsorted(times, x - 1e-6)), len(qs) - 1)] for x in tt]))
    if out: print("LEGIK clips", len(out), "chains", len(cfg.get("leg_ik", [])))
    return out

def unsplay_locks():
    """Lying clips (death, rest): the modelled stance spreads the legs; when the animal falls on its side
    those legs would stab into the ground. Over the fall the leg chains blend from the modelled stance
    (delta retarget) to the old clip's own leg directions, which lie along the ground."""
    us = cfg.get("unsplay")
    out = {}
    if not us or not DELTA: return out
    legs = [i for i, n in enumerate(sk.names) if any(n.startswith(p_) for p_ in us["bones_prefix"])]
    legs.sort(key=lambda i: sk.order.index(i))
    for name, a in OLD_ANIMS.items():
        if not any(k in name for k in us["clips"]): continue
        times = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]]))
        L = clip_length(a)
        rows = {b: [] for b in legs}
        for t in times:
            w = np.clip((t / L - us.get("from", 0.15)) / (us.get("to", 0.55) - us.get("from", 0.15)), 0, 1)
            w = w * w * (3 - 2 * w) * us.get("amount", 1.0)
            To, Ro = old_local(a, t); Wo = sk.fk(To, Ro)
            Tn, Rn = new_local(a, t)
            Wd = sk.fk(Tn, Rn)
            Rn2 = Rn.copy()
            Wcur = {}
            for b in legs:
                p_ = sk.parent[b]
                Wp = Wcur.get(p_, Wd[p_][:3, :3]) if p_ >= 0 else np.eye(3)
                q0 = mat_to_quat(Wd[b][:3, :3]); q1 = mat_to_quat(Wo[b][:3, :3])
                if q0 @ q1 < 0: q1 = -q1
                q = q0 * (1 - w) + q1 * w; q /= np.linalg.norm(q)
                Wb = quat_to_mat(q)
                Wcur[b] = Wb
                Rn2[b] = mat_to_quat(Wp.T @ Wb)
                rows[b].append(Rn2[b])
        entry = out.setdefault(name, {"bones": set(), "rot": {}})
        for b, qs in rows.items():
            qs = np.array(qs)
            for k in range(1, len(qs)):
                if qs[k] @ qs[k - 1] < 0: qs[k] = -qs[k]
            entry["bones"].add(b)
            entry["rot"][b] = (lambda tt, qs=qs, times=times: np.array([qs[min(int(np.searchsorted(times, x - 1e-6)), len(qs) - 1)] for x in tt]))
        print("UNSPLAY", name, len(legs), "bones")
    return out

for _name, _e in unsplay_locks().items():
    _l = LOCKS.setdefault(_name, {"bones": set(), "rot": {}})
    _l["bones"] |= _e["bones"]; _l["rot"].update(_e["rot"])

for _name, _e in leg_locks().items():
    _l = LOCKS.setdefault(_name, {"bones": set(), "rot": {}})
    _l["bones"] |= _e["bones"]; _l["rot"].update(_e["rot"])

EXTRA = []        # [name, parent joint index, bind world 4x4, rest local t, anims {clip: {path: (times, vals)}}]
STRING_MESH = None
if BS:
    wl, wr = sk.index[BS["hand"]], sk.index[BS["draw_hand"]]
    arrow_i = [i for i, w_ in enumerate(cfg["weapons"]) if w_["name"] == "Arrow"][0] + 1
    PA = V0[part == arrow_i]
    nk = pts[BS["nock"]]
    nock = PA[np.argmin(np.linalg.norm(PA - nk, axis=1))]
    tipA = PA[np.argmax(np.linalg.norm(PA - nock, axis=1))]
    adir = unit(tipA - nock)
    ta, tb = BS_TIPS
    # chord point at the arrow's height: closest chord point to the arrow line
    ab_ = tb - ta
    best = None
    for u_ in np.linspace(0, 1, 400):
        q = ta + u_ * ab_; d_ = np.linalg.norm(np.cross(q - nock, adir))
        if best is None or d_ < best[0]: best = (d_, q)
    chord = best[1]
    grip = pts[BS.get("grip", "hand." + BS["hand"].split(".")[1])]
    arest = nock + adir * ((grip - nock) @ adir)
    Rl, Rr = Wfit[wl], Wfit[wr]
    B_bs = np.eye(4); B_bs[:3, :3] = Rl; B_bs[:3, 3] = chord
    B_ar = np.eye(4); B_ar[:3, :3] = Rr; B_ar[:3, 3] = nock
    t_bs = Rl.T @ (chord - J[wl]); t_ar = Rr.T @ (nock - J[wr])
    chord_l = t_bs; axis_l = Rl.T @ unit(nock - chord); arest_l = Rl.T @ (arest - J[wl]); ax_j = Rr.T @ adir
    pinch_l = t_ar
    anims_bs, anims_ar = {}, {}
    from fit import rot_between, axis_angle
    bax_l = Rl.T @ unit(tb - ta)
    grip_l = Rl.T @ (grip - J[wl])
    def draw_weight(p_l):
        d_ = p_l - chord_l; along = d_ @ axis_l; lat = np.linalg.norm(d_ - along * axis_l)
        w_ = np.clip((BS.get("lat_max", 0.5) - lat) / 0.15, 0, 1) * np.clip((along + 0.02) / 0.08, 0, 1)
        return w_ * w_ * (3 - 2 * w_)
    # 1) bow-hand twist: turn the bow about its own long axis so the drawing fingers lie in the bow plane
    for name, a in OLD_ANIMS.items():
        times = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]]))
        rows, any_ = [], False
        for t in times:
            Tn, Rn = new_local(a, t); W = sk.fk(Tn, Rn)
            pinch_w = W[wr][:3, :3] @ pinch_l + W[wr][:3, 3]
            p_l = W[wl][:3, :3].T @ (pinch_w - W[wl][:3, 3])
            w_ = draw_weight(p_l)
            v1 = p_l - grip_l; v1 -= (v1 @ bax_l) * bax_l
            v0 = (chord_l + axis_l * 0.3) - grip_l; v0 -= (v0 @ bax_l) * bax_l
            th = np.arctan2(np.cross(v0, v1) @ bax_l, v0 @ v1) if np.linalg.norm(v1) > 1e-4 else 0.0
            q = Rn[wl]
            if w_ > 0.001:
                any_ = True
                Rm = quat_to_mat(q) @ axis_angle(bax_l, th * w_)
                q = mat_to_quat(Rm)
            rows.append(q)
        if any_:
            qs = np.array(rows)
            for k in range(1, len(qs)):
                if qs[k] @ qs[k - 1] < 0: qs[k] = -qs[k]
            lk = LOCKS.setdefault(name, {"bones": set(), "rot": {}})
            lk["bones"].add(wl)
            lk["rot"][wl] = (lambda tt, qs=qs, times=times: np.array([qs[min(int(np.searchsorted(times, x - 1e-6)), len(qs) - 1)] for x in tt]))
            print("BOWTWIST", name)
    for name, a in OLD_ANIMS.items():
        times = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]]))
        tb_, ta_, ra_, sa_, ws = [], [], [], [], []
        for t in times:
            Tn, Rn = new_local(a, t); W = sk.fk(Tn, Rn)
            pinch_w = W[wr][:3, :3] @ pinch_l + W[wr][:3, 3]
            p_l = W[wl][:3, :3].T @ (pinch_w - W[wl][:3, 3])
            w_ = draw_weight(p_l)
            nock_l = chord_l + w_ * (p_l - chord_l)
            tb_.append(nock_l); ws.append(w_)
            # arrow: rigid in the draw hand, aimed from the nock through the rest on the bow while drawn
            nock_w = W[wl][:3, :3] @ nock_l + W[wl][:3, 3]
            rest_w = W[wl][:3, :3] @ arest_l + W[wl][:3, 3]
            Rw_hand = W[wr][:3, :3]
            R_aim = rot_between(Rw_hand @ ax_j, rest_w - nock_w) @ Rw_hand
            loc_aim = Rw_hand.T @ R_aim
            q0 = np.array([0, 0, 0, 1.0]); q1 = mat_to_quat(loc_aim)
            if q1[3] < 0: q1 = -q1
            q = q0 * (1 - w_) + q1 * w_; q /= np.linalg.norm(q)
            pos = t_ar * (1 - w_) + (Rw_hand.T @ (nock_w - W[wr][:3, 3])) * w_
            ta_.append(pos); ra_.append(q)
        ws = np.array(ws); vis = np.ones(len(times))
        # arrow on the string: gone at each release (draw weight falls from >0.6 to <0.35),
        # back when the next draw starts (a new arrow is nocked)
        shown = True
        for k in range(len(ws)):
            if k > 0 and shown and ws[k - 1] > 0.6 and ws[k] < 0.35:
                shown = False
                print("BOWSTRING", name, "release at %.2fs" % times[k])
            elif not shown and ws[k] > 0.5:
                shown = True
            vis[k] = 1.0 if shown else 0.0005

        if os.environ.get("BS_DEBUG"):
            for k in range(0, len(times), max(1, len(times) // 8)):
                Tn, Rn = new_local(a, times[k]); W = sk.fk(Tn, Rn)
                pinch_w = W[wr][:3, :3] @ pinch_l + W[wr][:3, 3]
                p_l = W[wl][:3, :3].T @ (pinch_w - W[wl][:3, 3]); d_ = p_l - chord_l; along = d_ @ axis_l
                print("  dbg", name, round(float(times[k]), 2), "along %.3f lat %.3f" % (along, np.linalg.norm(d_ - along * axis_l)))
        print("BOWSTRING", name, "max draw weight %.2f" % ws.max())
        anims_bs[name] = {"translation": (times, np.array(tb_))}
        anims_ar[name] = {"translation": (times, np.array(ta_)), "rotation": (times, np.array(ra_)), "scale": (times, np.tile(vis[:, None], (1, 3)))}
    EXTRA = [["bowstring", wl, B_bs, t_bs, anims_bs], ["nocked_arrow", wr, B_ar, t_ar, anims_ar]]
    # the new string: two straight runs tip -> nock -> tip, a thin 6-sided tube
    r_ = BS.get("radius", 0.0022)
    ring = 6; segs = 6
    Vs, Ws, Fs = [], [], []
    for tip in (ta, tb):
        d_ = chord - tip; u_ = unit(d_)
        e1 = unit(np.cross(u_, [1, 0, 0] if abs(u_[0]) < 0.9 else [0, 1, 0])); e2 = np.cross(u_, e1)
        base_i = len(Vs)
        for k in range(segs + 1):
            t = k / segs
            for j in range(ring):
                an = 2 * np.pi * j / ring
                Vs.append(tip + d_ * t + (e1 * np.cos(an) + e2 * np.sin(an)) * r_)
                Ws.append(t)
        for k in range(segs):
            for j in range(ring):
                a0 = base_i + k * ring + j; a1 = base_i + k * ring + (j + 1) % ring
                b0, b1 = a0 + ring, a1 + ring
                Fs += [[a0, b0, a1], [a1, b0, b1]]
    Vs = np.array(Vs); Fs = np.array(Fs); Ws = np.array(Ws)
    STRING_MESH = (Vs, Fs, Ws)

NBX = nb + len(EXTRA)
JIDX = dict(sk.index); JIDX.update({e[0]: nb + i for i, e in enumerate(EXTRA)})

# the lift is in the root joint's parent space (armature node: identity for every rig here)
ROOT_LIFT = np.array([0.0, GROUND_DY, 0.0])
RT = cfg.get("runtime")   # creatures-v2: one runtime glTF with every LOD on one skeleton

def lod_parts(lod, lcfg):
    parts_out = build_lod(lod, lcfg)
    parts_out = [(pn, Vd, Fd, UVd, np.pad(Wd, ((0, 0), (0, NBX - Wd.shape[1])))) for pn, Vd, Fd, UVd, Wd in parts_out]
    if STRING_MESH is not None:
        Vs, Fs, Ws = STRING_MESH
        Wst = np.zeros((len(Vs), NBX), np.float32)
        Wst[:, sk.index[BS["hand"]]] = 1 - Ws; Wst[:, JIDX["bowstring"]] = Ws
        UVs = np.tile(STRING_UV, (len(Fs), 3, 1))
        parts_out.append(("Bowstring", Vs, Fs, UVs, Wst))
    return parts_out

def extra_maps(lcfg):
    """ORM (AO 1, roughness, metallic 0) and an emission map from the albedo (creatures)."""
    out = {}
    if not RT: return out
    n = lcfg["tex"]
    orm = Image.new("RGB", (64, 64), (255, int(255 * RT.get("roughness", 0.86)), 0))
    out["orm"] = f"{RT['file']}_orm.png"; orm.save(os.path.join(texdir, out["orm"]))
    em = RT.get("emission")
    if em:
        A = np.asarray(albedo.resize((n, n), Image.LANCZOS)).astype(np.float32) / 255.0
        r, g, b = A[..., 0], A[..., 1], A[..., 2]
        lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if em["rule"] == "blue": m = np.clip(((b - np.maximum(r, g)) - em.get("t", 0.08)) / 0.12, 0, 1) * np.clip((lum - 0.18) / 0.2, 0, 1)
        elif em["rule"] == "green": m = np.clip(((g - np.maximum(r, b)) - em.get("t", 0.12)) / 0.12, 0, 1) * np.clip((lum - 0.25) / 0.2, 0, 1)
        else: m = np.zeros_like(lum)
        E = (A * m[..., None] * em.get("gain", 1.6)).clip(0, 1)
        out["emission"] = f"{RT['file']}_emission_{n}.png"
        Image.fromarray((E * 255).astype(np.uint8)).save(os.path.join(texdir, out["emission"]))
        out["mask_r"] = m
    return out

def write_gltf(base, items):
    """items: [(lod, lcfg, parts_out, mesh_node_name or None)]"""
    w = Writer()
    keep = [i for i, n in enumerate(g_old["nodes"]) if "mesh" not in n]
    remap = {o: i for i, o in enumerate(keep)}
    nodes = []
    for o in keep:
        n = {k: v for k, v in g_old["nodes"][o].items() if k not in ("children",)}
        ch = [remap[c] for c in g_old["nodes"][o].get("children", []) if c in remap]
        if ch: n["children"] = ch
        nodes.append(n)
    jnodes = [remap[j] for j in sk.joint_nodes]
    for i, nd in enumerate(jnodes):
        nodes[nd]["translation"] = [float(x) for x in fit.t_new[i] + (ROOT_LIFT if sk.parent[i] < 0 else 0)]
        nodes[nd]["rotation"] = [float(x) for x in R_NEW_REST[i]]
        nodes[nd].pop("scale", None)
    extra_nodes = []
    for ename, par, B_, t_, _ in EXTRA:
        nodes.append({"name": ename, "translation": [float(x) for x in t_], "rotation": [0.0, 0.0, 0.0, 1.0]})
        nodes[jnodes[par]].setdefault("children", []).append(len(nodes) - 1)
        extra_nodes.append(len(nodes) - 1)
    rig_root = remap[sk.node_parent[sk.joint_nodes[sk.order[0]]]] if sk.joint_nodes[sk.order[0]] in sk.node_parent else None
    meshes, materials, textures, images = [], [], [], []
    def image(uri):
        for k_, im_ in enumerate(images):
            if im_.get("uri") == uri:
                return [t_["source"] for t_ in textures].index(k_)
        images.append({"uri": uri}); textures.append({"sampler": 0, "source": len(images) - 1}); return len(textures) - 1
    tris = {}
    for lod, lcfg, parts_out, node_name in items:
        tex_name = f"{cfg['prefix']}_tripo_albedo_{lcfg['tex']}.jpg"
        albedo.resize((lcfg["tex"], lcfg["tex"]), Image.LANCZOS).save(os.path.join(texdir, tex_name), quality=90, optimize=True)
        tdir = os.path.basename(texdir)
        mat = {"name": (RT["material"] + "_" + lod.upper()) if RT else cfg["material"],
               "pbrMetallicRoughness": {"baseColorTexture": {"index": image(f"{tdir}/{tex_name}")}, "metallicFactor": 0.0, "roughnessFactor": cfg.get("roughness", 0.82)}}
        ex = extra_maps(lcfg)
        # tangent-space detail normal map from the albedo's luminance (Tripo exports colour only)
        nname = f"{cfg['prefix']}_tripo_normal_{lcfg['tex']}.jpg"
        if not os.path.exists(os.path.join(texdir, nname)):
            from scipy import ndimage
            A = np.asarray(albedo.resize((lcfg["tex"], lcfg["tex"]), Image.LANCZOS)).astype(np.float32) / 255.0
            h = ndimage.gaussian_filter(A @ np.array([0.2126, 0.7152, 0.0722], np.float32), 0.8 * lcfg["tex"] / 1024)
            k = cfg.get("normal_strength", 2.2) * lcfg["tex"] / 1024
            dx = ndimage.sobel(h, 1) / 8.0; dy = ndimage.sobel(h, 0) / 8.0
            n = np.stack([-k * dx, k * dy, np.ones_like(h)], -1)
            n /= np.linalg.norm(n, axis=-1, keepdims=True)
            Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8)).save(os.path.join(texdir, nname), quality=92)
        mat["normalTexture"] = {"index": image(f"{tdir}/{nname}"), "scale": 1.0}
        if "orm" in ex:
            ti = image(f"{tdir}/{ex['orm']}")
            mat["pbrMetallicRoughness"].update({"metallicRoughnessTexture": {"index": ti}, "roughnessFactor": 1.0})
            mat["occlusionTexture"] = {"index": ti, "strength": 1.0}
        if "emission" in ex:
            mat["emissiveTexture"] = {"index": image(f"{tdir}/{ex['emission']}")}; mat["emissiveFactor"] = [1.0, 1.0, 1.0]
        if RT:
            mask = np.zeros((lcfg["tex"], lcfg["tex"], 3), np.uint8)
            if "mask_r" in ex: mask[..., 0] = (ex["mask_r"] * 255).astype(np.uint8)
            if RT.get("mask_g"):
                A = np.asarray(albedo.resize((lcfg["tex"], lcfg["tex"]), Image.LANCZOS)).astype(np.float32) / 255.0
                r, g, b = A[..., 0], A[..., 1], A[..., 2]
                lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                rule = RT["mask_g"]
                if rule == "fur": mg = np.clip((0.55 - abs(lum - 0.35) * 1.5), 0, 1)
                elif rule == "cool": mg = np.clip(((b - r) + 0.02) / 0.08, 0, 1) * np.clip((lum - 0.2) / 0.2, 0, 1)
                elif rule == "moss": mg = np.clip(((g - r) - 0.0) / 0.08, 0, 1) * np.clip((lum - 0.15) / 0.2, 0, 1)
                else: mg = np.clip((lum - 0.1) / 0.3, 0, 1)
                mask[..., 1] = (mg * 255).astype(np.uint8)
            lodn = lod.replace("lod", "")
            Image.fromarray(mask).save(os.path.join(out_dir, f"{RT['file'].replace('_runtime', '')}_body_lod{lodn}_variant.png"))
        materials.append(mat)
        mi = len(materials) - 1
        tris[lod] = 0
        for pname, Vd, Fd, UVd, Wd in parts_out:
            vid, uv, Fi = split_uv(Vd, Fd, UVd)
            N = vertex_normals(Vd, Fd)
            P = Vd[vid].astype(np.float32); Nn = N[vid].astype(np.float32)
            T = np.stack([uv[:, 0], 1.0 - uv[:, 1]], 1).astype(np.float32)
            ji, wj = skinning.limit4(Wd[vid])
            attrs = {"POSITION": w.add(P, "VEC3", 34962, minmax=True), "NORMAL": w.add(Nn, "VEC3", 34962),
                     "TEXCOORD_0": w.add(T, "VEC2", 34962), "JOINTS_0": w.add(ji, "VEC4", 34962), "WEIGHTS_0": w.add(wj, "VEC4", 34962)}
            idx = w.add(Fi.reshape(-1).astype(np.uint32), "SCALAR", 34963)
            nm = node_name if (node_name and pname == "body") else (pname if pname != "body" else cfg["prefix"].replace("-", "") + "_Body")
            if node_name and pname != "body": nm = node_name.replace("_Body_", "_" + pname + "_")
            meshes.append({"name": nm, "primitives": [{"attributes": attrs, "indices": idx, "material": mi}]})
            nodes.append({"name": nm, "mesh": len(meshes) - 1, "skin": 0})
            if rig_root is not None:
                nodes[rig_root].setdefault("children", []).append(len(nodes) - 1)
            tris[lod] += len(Fd)
    # old meshes kept as they were (e.g. the orc's drain-glow bands), carried into the new bind pose
    keep_names = cfg.get("keep_old_meshes", [])
    if keep_names:
        Bf = fit.bind_matrices()
        Tm = np.einsum("nij,njk->nik", Bf, IBM_OLD)
        for n_old in gl.g["nodes"]:
            if n_old.get("name") not in keep_names: continue
            om = gl.g["meshes"][n_old["mesh"]]
            prims = []
            for p_old in om["primitives"]:
                a_ = p_old["attributes"]
                P = gl.acc(a_["POSITION"]).astype(np.float64); Nn = gl.acc(a_["NORMAL"]).astype(np.float64)
                Jn = gl.acc(a_["JOINTS_0"]).astype(np.int64); Wt = gl.acc(a_["WEIGHTS_0"]).astype(np.float64)
                Wt = Wt / np.maximum(Wt.sum(1, keepdims=True), 1e-9)
                M = np.einsum("nk,nkij->nij", Wt, Tm[Jn])
                P2 = np.einsum("nij,nj->ni", M, np.c_[P, np.ones(len(P))])[:, :3]
                N2 = np.einsum("nij,nj->ni", M[:, :3, :3], Nn); N2 /= np.maximum(np.linalg.norm(N2, axis=1, keepdims=True), 1e-9)
                om_mat = gl.g["materials"][p_old.get("material", 0)]
                mat = {"name": om_mat["name"], "pbrMetallicRoughness": {"baseColorFactor": cfg.get("keep_color", [0.35, 0.8, 0.45, 1.0]),
                       "metallicFactor": 0.0, "roughnessFactor": 0.35}, "emissiveFactor": om_mat.get("emissiveFactor", [0, 0, 0])}
                materials.append(mat)
                attrs = {"POSITION": w.add(P2.astype(np.float32), "VEC3", 34962, minmax=True), "NORMAL": w.add(N2.astype(np.float32), "VEC3", 34962),
                         "JOINTS_0": w.add(Jn.astype(np.uint16), "VEC4", 34962), "WEIGHTS_0": w.add(Wt.astype(np.float32), "VEC4", 34962)}
                if "TEXCOORD_0" in a_: attrs["TEXCOORD_0"] = w.add(gl.acc(a_["TEXCOORD_0"]).astype(np.float32), "VEC2", 34962)
                prims.append({"attributes": attrs, "indices": w.add(gl.acc(p_old["indices"]).astype(np.uint32), "SCALAR", 34963), "material": len(materials) - 1})
            meshes.append({"name": n_old["name"], "primitives": prims})
            nodes.append({"name": n_old["name"], "mesh": len(meshes) - 1, "skin": 0})
            if rig_root is not None: nodes[rig_root].setdefault("children", []).append(len(nodes) - 1)
    BM = fit.bind_matrices()
    if EXTRA: BM = np.concatenate([BM, np.array([e[2] for e in EXTRA])])
    IBM = np.linalg.inv(BM).astype(np.float32)
    ibm_acc = w.add(np.ascontiguousarray(IBM.transpose(0, 2, 1)).reshape(-1, 16), "MAT4")
    anims = []
    for a in g_old.get("animations", []):
        samplers, channels = [], []
        lockR = LOCKS.get(a["name"])
        for ch in a["channels"]:
            s_ = a["samplers"][ch["sampler"]]
            node = ch["target"]["node"]; path = ch["target"]["path"]
            if node not in remap: continue
            times = gl.acc(s_["input"]).astype(np.float32)
            vals = gl.acc(s_["output"]).astype(np.float32)
            if DELTA and node in sk.joint_nodes and path == "rotation":
                i = sk.joint_nodes.index(node)
                vals = np.array([retarget_rot(i, v / np.linalg.norm(v)) for v in vals.astype(np.float64)], np.float32)
            if lockR is not None and node in sk.joint_nodes and path == "rotation" and sk.joint_nodes.index(node) in lockR["bones"]:
                vals = lockR["rot"][sk.joint_nodes.index(node)](times).astype(np.float32)
            if node in sk.joint_nodes and path == "translation":
                i = sk.joint_nodes.index(node)
                if np.abs(vals - vals[0]).max() < 1e-4:
                    vals = np.tile(fit.t_new[i].astype(np.float32), (len(vals), 1))
                else:
                    vals = (fit.t_new[i] + (vals - sk.t[i]) * K_MOTION).astype(np.float32)
                if sk.parent[i] < 0:
                    vals = (vals + ROOT_LIFT).astype(np.float32)
                    if a["name"] in GROUND_CURVES:
                        gt, gy = GROUND_CURVES[a["name"]]
                        if len(vals) == 1 or len(times) != len(gt) or np.abs(times - gt).max() > 1e-4:
                            base_v = np.array([np.interp(gt, times, vals[:, k]) for k in range(3)]).T if len(vals) > 1 else np.tile(vals[0], (len(gt), 1))
                            times = gt.astype(np.float32); vals = base_v.astype(np.float32)
                        vals = vals + np.outer(gy, np.linalg.inv(sk.base[i][:3, :3]) @ np.array([0, 1.0, 0])).astype(np.float32)
            ia = w.add(times, "SCALAR", minmax=True)
            oa = w.add(np.ascontiguousarray(vals), {1: "SCALAR", 3: "VEC3", 4: "VEC4"}[vals.shape[1] if vals.ndim > 1 else 1])
            samplers.append({"input": ia, "output": oa, "interpolation": s_.get("interpolation", "LINEAR")})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": remap[node], "path": path}})
        # locked bones (IK, unsplay) without a rotation channel of their own in the source clip
        if lockR is not None:
            have = {ch["target"]["node"] for ch in a["channels"] if ch["target"]["path"] == "rotation"}
            ktimes = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]])).astype(np.float32)
            for b in sorted(lockR["bones"]):
                if sk.joint_nodes[b] in have: continue
                vals = lockR["rot"][b](ktimes).astype(np.float32)
                ia = w.add(ktimes, "SCALAR", minmax=True); oa = w.add(np.ascontiguousarray(vals), "VEC4")
                samplers.append({"input": ia, "output": oa, "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": remap[sk.joint_nodes[b]], "path": "rotation"}})
        for (ename, par, B_, t_, an_), nd in zip(EXTRA, extra_nodes):
            for path, (times, vals) in an_.get(a["name"], {}).items():
                ia = w.add(np.asarray(times, np.float32), "SCALAR", minmax=True)
                vv = np.ascontiguousarray(np.asarray(vals, np.float32))
                oa = w.add(vv, {3: "VEC3", 4: "VEC4"}[vv.shape[1]])
                samplers.append({"input": ia, "output": oa, "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": nd, "path": path}})
        anims.append({"name": a["name"], "samplers": samplers, "channels": channels})
    out = {"asset": {"generator": "DRENOVAR godot/art/tripo/rerig.py", "version": "2.0"},
           "scene": 0, "scenes": [{"name": "Scene", "nodes": [remap[i] for i in g_old["scenes"][0]["nodes"] if i in remap]}],
           "nodes": nodes, "meshes": meshes, "materials": materials,
           "textures": textures, "samplers": [{"magFilter": 9729, "minFilter": 9987}], "images": images,
           "skins": [{"name": g_old["skins"][0].get("name", "Rig"), "joints": jnodes + extra_nodes, "inverseBindMatrices": ibm_acc}],
           "animations": anims, "accessors": w.accessors, "bufferViews": w.views,
           "buffers": [{"uri": base + ".bin", "byteLength": len(w.bin)}]}
    if g_old.get("extensionsUsed"):
        out["extensionsUsed"] = [e for e in g_old["extensionsUsed"] if e != "KHR_materials_emissive_strength"]
    if cfg.get("glb"):
        # self-contained GLB: images go into the binary chunk
        for im in images:
            im_uri = im.pop("uri")
            data = open(os.path.join(out_dir, im_uri), "rb").read()
            while len(w.bin) % 4: w.bin.append(0)
            w.views.append({"buffer": 0, "byteOffset": len(w.bin), "byteLength": len(data)})
            w.bin += data
            im["bufferView"] = len(w.views) - 1
            im["mimeType"] = "image/jpeg" if data[:2] == b"\xff\xd8" else "image/png"
            bn_ = os.path.basename(im_uri)
            im["name"] = cfg["glb"].get("image_name", "color").replace("_color", "") + ("_normal" if "normal" in bn_ else "_orm" if "orm" in bn_ else "_color")
        out["buffers"] = [{"byteLength": len(w.bin)}]
        js = json.dumps(out, separators=(",", ":")).encode()
        js += b" " * ((4 - len(js) % 4) % 4)
        while len(w.bin) % 4: w.bin.append(0)
        blob = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(w.bin)) + struct.pack("<II", len(js), 0x4E4F534A) + js \
            + struct.pack("<II", len(w.bin), 0x004E4942) + bytes(w.bin)
        open(os.path.join(out_dir, base + ".glb"), "wb").write(blob)
    else:
        open(os.path.join(out_dir, base + ".bin"), "wb").write(bytes(w.bin))
        json.dump(out, open(os.path.join(out_dir, base + ".gltf"), "w"), separators=(",", ":"))
    print("WROTE", base, "tris", tris)
    return tris

GROUND_CURVES = {}   # clip -> (times, lift_y): lying poses rest on the ground, never in it

def ground_curves(parts_out):
    gc = cfg.get("ground_clips")
    if not gc: return
    P = np.concatenate([p[1] for p in parts_out]); Wv = np.concatenate([p[4][:, :nb] for p in parts_out])
    sel = np.random.default_rng(1).choice(len(P), min(4000, len(P)), replace=False)
    P = P[sel]; Wv = Wv[sel]
    idx = np.argsort(-Wv, 1)[:, :4]; ww = np.take_along_axis(Wv, idx, 1); ww /= np.maximum(ww.sum(1, keepdims=True), 1e-9)
    Bm = fit.bind_matrices(); IB = np.linalg.inv(Bm)
    Ph = np.c_[P, np.ones(len(P))]
    root_i = [i for i in range(nb) if sk.parent[i] < 0][0]
    for name, a in OLD_ANIMS.items():
        if not any(k in name for k in gc): continue
        times = np.unique(np.concatenate([gl.acc(s_["input"]) for s_ in a["samplers"]]))
        lift = []
        for t in times:
            Tn, Rn = new_local(a, t)
            Tn[root_i] = Tn[root_i] + ROOT_LIFT
            M = sk.fk(Tn, Rn) @ IB
            Q = np.zeros((len(P), 3))
            for k in range(4): Q += ww[:, k:k+1] * np.einsum("nij,nj->ni", M[idx[:, k]], Ph)[:, :3]
            low = np.percentile(Q[:, 1], cfg.get("ground_pct", 0.5))
            Wb = sk.fk(Tn, Rn)
            low_b = min(Wb[i][1, 3] for i in range(nb) if sk.parent[i] >= 0)   # no bone inside the ground
            lift.append(max(0.0, cfg.get("ground_sink", 0.02) * -1 - low, cfg.get("bone_floor", 0.03) - low_b))
            if os.environ.get("GC_DEBUG") and abs(t - times[-1]) < 1e-6:
                ib = min(range(nb), key=lambda i: Wb[i][1, 3] if sk.parent[i] >= 0 else 9)
                print("  GCDBG", name, "root y %.3f" % Wb[root_i][1, 3], "lowest", sk.names[ib], "%.3f" % Wb[ib][1, 3], "vert %.3f" % low)
        lift = np.array(lift)
        # smooth (no pops) but never below the needed lift by more than a centimetre
        sm = np.convolve(np.pad(lift, 3, mode="edge"), np.ones(7) / 7, mode="valid")
        lift = np.maximum(sm, lift - 0.01)
        if lift.max() > 0.005:
            GROUND_CURVES[name] = (times, lift)
            print("GROUNDCLIP", name, "max lift %.3f m" % lift.max())

summary = {}
if RT:
    items = [(lod, lcfg, lod_parts(lod, lcfg), f"{RT['mesh']}_{lod.upper()}") for lod, lcfg in cfg["lods"].items()]
    ground_curves(items[-1][2])
    summary = write_gltf(RT["file"], items)
else:
    for lod, lcfg in cfg["lods"].items():
        summary.update(write_gltf(f"{cfg['prefix']}-{lod}", [(lod, lcfg, lod_parts(lod, lcfg), None)]))
# fitted data for previews / checks
np.savez(os.path.join(out_dir, cfg["prefix"] + "-fit.npz"), J=J, Wfit=Wfit, t_new=fit.t_new, S=S, part=part)
json.dump({"scale": S, "k": fit.k, "triangles": summary}, open(os.path.join(out_dir, cfg["prefix"] + "-fit.json"), "w"), indent=1)
