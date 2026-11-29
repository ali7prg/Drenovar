"""Detail taken from the owner's painting of lf_orc_warden (forest_rescue/qa/references/story/
lf_orc_warden_reference.png) for the painted atlas.

* De-lighting: the painting is divided by a blurred copy of itself (per channel) - the warm lamp, the form
  shading and the orange cast go, the fine detail stays (wrinkles, scars, pores, rivets, wet speckle, plate edges,
  plait crossings).  The result is a detail ratio around 1 that multiplies the atlas colour, so every material keeps
  its own target albedo.
* Face and head: a pinhole camera fitted to landmarks (eyes, glabella, nose tip, tusk tips, mouth, chin, ear tip,
  ear lobe) projects head texels into the painting; texels on his left (the side the painting does not show) are
  mirrored onto his right.  The painted eyes, mouth, nostrils and tusks are masked out (the model has its own), and
  so are the scars on the mirrored side (the scars stay only where the painting has them).
* Plates, pauldrons, braids, braid rings, belt, horn band and fur: exemplar crops of the painting mapped through each
  piece's own surface coordinates (per plate, along the braid / belt, around the band, tiled over the pelt).

Pixel boxes and landmarks were read off the painting (1122 x 1402) on gridded crops."""
import math
import os

import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
REF = os.path.normpath(os.path.join(HERE, "..", "..", "..", "qa", "references", "story", "lf_orc_warden_reference.png"))

# head landmarks: head frame (his right = -x) -> painting pixel (x, y)
HEAD_LM = [
    ((-0.040, -0.111, -0.005), (617.0, 155.0)),   # right eye
    ((0.040, -0.111, -0.005), (692.0, 182.0)),    # left eye
    ((0.000, -0.122, 0.018), (655.0, 145.0)),     # glabella
    ((0.000, -0.179, -0.050), (655.0, 195.0)),    # nose tip
    ((-0.066, -0.176, -0.054), (622.0, 200.0)),   # right tusk tip
    ((0.066, -0.176, -0.054), (705.0, 227.0)),    # left tusk tip
    ((0.000, -0.172, -0.099), (655.0, 237.0)),    # mouth centre
    ((0.000, -0.170, -0.140), (660.0, 280.0)),    # chin under the lip
    ((-0.216, 0.122, 0.118), (452.0, 120.0)),     # right ear tip
    ((-0.095, 0.004, -0.060), (505.0, 197.0)),    # right ear lobe
]
# painted features the model draws itself: (x, y, radius) circles in painting pixels
FEATURES = [(617, 155, 30), (692, 182, 28), (655, 192, 22), (640, 198, 14), (622, 215, 16), (700, 240, 18),
            (655, 238, 26), (612, 240, 14), (690, 252, 14)]
SCARS = [[(622, 62), (600, 100), (578, 140), (562, 175), (548, 205), (535, 232)], [(585, 92), (566, 128)]]
EXEMPLARS = {
    "plate": [(622, 511, 666, 586), (666, 514, 710, 580), (616, 586, 660, 655), (660, 586, 704, 655),
              (604, 661, 654, 730), (654, 661, 697, 730), (604, 730, 654, 800)],
    "braid": (705, 455, 740, 640),
    "ring": [(579, 520, 619, 546), (782, 614, 816, 639)],
    "belt": (671, 862, 771, 908),
    "horn_band": (366, 1030, 438, 1110),
    "fur": (10, 600, 130, 880),
}
F_PX = 2400.0          # focal length (px) of the fitted pinhole; the painting is a long-lens portrait


def load():
    from PIL import Image
    return np.asarray(Image.open(REF).convert("RGB"), np.float32) / 255.0


def detail(img, sigma):
    """img / blur(img): the lamp, the orange cast and the large-scale shading divided out, fine detail kept."""
    from scipy import ndimage as ndi
    lo = np.stack([ndi.gaussian_filter(img[..., c], sigma) for c in range(3)], -1)
    d = (img + 0.01) / (lo + 0.01)
    return np.clip(d, 0.2, 3.0)


def bilinear(img, x, y):
    H, W = img.shape[:2]
    x = np.clip(x, 0, W - 1.001)
    y = np.clip(y, 0, H - 1.001)
    x0, y0 = np.floor(x).astype(int), np.floor(y).astype(int)
    fx, fy = (x - x0)[:, None], (y - y0)[:, None]
    return (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy) + img[y0 + 1, x0] * (1 - fx) * fy
            + img[y0 + 1, x0 + 1] * fx * fy)


# --------------------------------------------------------------------------- camera fit

def rodrigues(r):
    th = np.linalg.norm(r)
    if th < 1e-12:
        return np.eye(3)
    k = r / th
    K = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    return np.eye(3) + math.sin(th) * K + (1 - math.cos(th)) * K @ K


def project(X, cam):
    R, C, f, cx, cy = cam
    Xc = (np.asarray(X) - C) @ R.T
    z = np.maximum(Xc[:, 2], 1e-6)
    return np.stack([cx + f * Xc[:, 0] / z, cy + f * Xc[:, 1] / z], 1), Xc[:, 2]


def look_rot(C, target, up=(0, 0, 1)):
    z = target - C
    z = z / np.linalg.norm(z)
    x = np.cross(z, up)
    x = x / np.linalg.norm(x)
    y = np.cross(z, x)
    return np.stack([x, y, z])          # rows: camera x (right), y (down), z (forward) in world coords


def fit_camera(X3, x2, size=(1122, 1402), f=F_PX, C0=None, free_f=False):
    from scipy.optimize import least_squares
    from scipy.spatial.transform import Rotation
    X3, x2 = np.asarray(X3, float), np.asarray(x2, float)
    cx, cy = size[0] / 2.0, size[1] / 2.0
    tgt = X3.mean(0)
    C0 = np.asarray(C0, float) if C0 is not None else tgt + np.array([-1.4, -2.6, -0.7])
    r0 = Rotation.from_matrix(look_rot(C0, tgt)).as_rotvec()

    def unpack(p):
        R = Rotation.from_rotvec(p[:3]).as_matrix()
        return R, p[3:6], (p[6] if free_f else f)

    def res(p):
        R, C, ff = unpack(p)
        uv, z = project(X3, (R, C, ff, cx, cy))
        return (uv - x2).ravel()
    p0 = np.r_[r0, C0, [f] if free_f else []]
    sol = least_squares(res, p0, loss="soft_l1", f_scale=15.0)
    R, C, ff = unpack(sol.x)
    err = np.linalg.norm(res(sol.x).reshape(-1, 2), axis=1)
    return (R, C, ff, cx, cy), err


def head_camera():
    """Camera in the REST head frame's world coordinates (the bake works on rest-pose texels)."""
    import orc_geo as G
    X = np.array([G.H(p) for p, _ in HEAD_LM])
    x = np.array([q for _, q in HEAD_LM])
    return fit_camera(X, x, C0=G.H((-0.9, -2.3, -0.5)))


# --------------------------------------------------------------------------- masks in painting space

def seg_mask(px, poly, width):
    m = np.zeros(len(px), bool)
    for a, b in zip(poly[:-1], poly[1:]):
        a, b = np.array(a, float), np.array(b, float)
        u = b - a
        t = np.clip(((px - a) @ u) / (u @ u), 0, 1)
        m |= np.linalg.norm(px - (a + t[:, None] * u), axis=1) < width
    return m


def feature_weight(px):
    w = np.ones(len(px))
    for x, y, r in FEATURES:
        d = np.hypot(px[:, 0] - x, px[:, 1] - y)
        w *= np.clip((d - r) / 8.0, 0, 1)
    return w


# --------------------------------------------------------------------------- application

class PaintRef:
    def __init__(self, log=print):
        self.img = load()
        from scipy import ndimage as ndi
        L = self.img @ np.array([0.30, 0.59, 0.11], np.float32)
        self.skin_lum = np.repeat(ndi.gaussian_filter(L, 4.0)[..., None], 3, -1)
        fd = detail(self.img, 9.0)
        lum = fd @ np.array([0.30, 0.59, 0.11], np.float32)
        self.face_d = np.repeat(lum[..., None], 3, -1)      # luminance only: no painted hue on the skin
        self.cam, err = head_camera()
        log("paintref head camera: landmark error px mean %.1f max %.1f, f %.0f, C %s" % (
            err.mean(), err.max(), self.cam[2], np.round(self.cam[1], 3)))
        self.ex = {}
        for k, boxes in EXEMPLARS.items():
            bl = boxes if isinstance(boxes, list) else [boxes]
            self.ex[k] = []
            for (x0, y0, x1, y1) in bl:
                crop = self.img[y0:y1, x0:x1]
                sig = max(3.0, min(crop.shape[:2]) / 3.5)
                self.ex[k].append(detail(crop, sig))

    def face(self, P, N, head_o, head_s):
        """Detail ratio for head skin texels (1 where the painting gives nothing)."""
        q = (P - head_o) / head_s
        mirror = q[:, 0] > 0.0
        qm = q.copy()
        qm[mirror, 0] *= -1.0
        Nm = N.copy()
        Nm[mirror, 0] *= -1.0
        Xw = head_o + qm * head_s
        px, z = project(Xw, self.cam)
        view = self.cam[1][None] - Xw
        view /= np.linalg.norm(view, axis=1, keepdims=True)
        facing = np.clip(((Nm * view).sum(1) - 0.10) / 0.35, 0, 1)
        w = facing * feature_weight(px) * (np.abs(q[:, 0]) < 0.105)       # not the ears (their own paint)
        eye_d = np.hypot(np.abs(q[:, 0]) - 0.040, q[:, 2] + 0.004)              # nor the model's own eyes / lids
        w = w * np.clip((eye_d - 0.016) / 0.010, 0, 1)
        # scars only where the painting has them: none mirrored onto his left side
        for poly in SCARS:
            w = np.where(mirror & seg_mask(px, poly, 9.0), 0.0, w)
        H, W = self.img.shape[:2]
        inside = (px[:, 0] > 2) & (px[:, 0] < W - 3) & (px[:, 1] > 2) & (px[:, 1] < H - 3)
        w = w * inside
        # only where the painting shows skin: its hair / the dark background would scribble onto the forehead
        lum = bilinear(self.skin_lum, px[:, 0], px[:, 1])[:, 0]
        w = w * np.clip((lum - 0.16) / 0.08, 0, 1) * np.clip((0.080 - q[:, 2]) / 0.020, 0, 1)
        d = bilinear(self.face_d, px[:, 0], px[:, 1])
        return d, w

    def exemplar(self, kind, idx, fu, fv):
        """Sample exemplar `kind` (variant idx per texel) at fractional coords fu (across) / fv (down)."""
        out = np.ones((len(fu), 3), np.float32)
        exs = self.ex[kind]
        idx = np.asarray(idx) % len(exs)
        for k, e in enumerate(exs):
            m = idx == k
            if not m.any():
                continue
            h, w = e.shape[:2]
            out[m] = bilinear(e, np.clip(fu[m], 0, 1) * (w - 1), np.clip(fv[m], 0, 1) * (h - 1))
        return out


def mirror_tile(t):
    """Tile coordinate that mirrors every other repeat (no seams)."""
    k = np.floor(t)
    f = t - k
    return np.where(np.mod(k, 2) == 0, f, 1 - f)


def apply(col, P, N, cls, pid, aux, ctx, CID, names_of, strength=None, log=print):
    """Multiply the lit atlas colours by the painting's detail where it applies (returns the new colours)."""
    pr = ctx.get("paintref")
    if pr is None:
        pr = ctx["paintref"] = PaintRef(log)
    s = dict(face=0.80, plate=0.70, braid=0.65, ring=0.70, belt=0.25, horn_band=0.80, fur=0.55)
    if strength:
        s.update(strength)
    names = names_of(ctx, pid)
    out = col.copy()

    def mul(m, d, k, w=None):
        g = k if w is None else k * w[:, None]
        out[m] = np.clip(out[m] * np.power(np.clip(d, 0.25, 2.5), g), 0, 1)

    o, sc = ctx["head_o"], ctx["head_s"]
    q = (P - o) / sc
    head = (cls == CID["skin"]) & (P[:, 2] > 1.80) & (np.abs(q[:, 0]) < 0.25)
    if head.any():
        d, w = pr.face(P[head], N[head], o, sc)
        mul(head, np.minimum(d, 1.30), s["face"], w)        # wrinkles / scars darken; no painted lamp highlights
    lam = cls == CID["lamellar"]
    if lam.any():
        u, v = aux[lam, 0], aux[lam, 1]
        per = np.zeros(lam.sum(), bool)
        for k_ in ("cuirass", "spaulder"):
            per |= np.char.startswith(names[lam], k_)
        iu = np.where(per, np.floor(u), np.floor(u / 0.07))
        fu = np.where(per, u - np.floor(u), u / 0.07 - np.floor(u / 0.07))
        sk = np.char.startswith(names[lam], "skirt")
        fv = np.where(sk, np.mod(v * 2.0, 1.0), v)
        idx = (iu * 7 + np.round(P[lam, 2] * 9.0) * 3 + pid[lam]).astype(int)
        mul(lam, pr.exemplar("plate", idx, fu, fv), s["plate"])
    braid = (cls == CID["hair"]) & np.char.startswith(names, "braid")
    if braid.any():
        u, v = aux[braid, 0], aux[braid, 1]
        mul(braid, pr.exemplar("braid", np.zeros(braid.sum(), int), 0.5 + 0.48 * np.sin(2 * math.pi * v),
                               mirror_tile(u / 0.11)), s["braid"])
    br = cls == CID["bronze"]
    if br.any():
        nm = names[br]
        ring = np.char.startswith(nm, "braid")
        band = np.char.startswith(nm, "horn_band")
        u, v = aux[br, 0], aux[br, 1]
        if ring.any():
            m = np.zeros(len(col), bool)
            m[np.nonzero(br)[0][ring]] = True
            mul(m, pr.exemplar("ring", (np.floor(P[m, 2] * 50)).astype(int), mirror_tile(v[ring] * 2.0),
                               np.clip(u[ring] / 0.03, 0, 1)), s["ring"])
        if band.any():
            m = np.zeros(len(col), bool)
            m[np.nonzero(br)[0][band]] = True
            mul(m, pr.exemplar("horn_band", np.zeros(band.sum(), int), mirror_tile(v[band] * 2.0),
                               mirror_tile(u[band] / 0.06)), s["horn_band"])
    belt = (cls == CID["leather"]) & (names == "belt")
    if belt.any():
        u, v = aux[belt, 0], aux[belt, 1]
        mul(belt, pr.exemplar("belt", np.zeros(belt.sum(), int), mirror_tile(u / 0.10), np.clip(v, 0, 1)), s["belt"])
    fur = (cls == CID["fur"]) & np.char.startswith(names, "cloak")
    if fur.any():
        u, v = aux[fur, 0], aux[fur, 1]
        mul(fur, pr.exemplar("fur", np.zeros(fur.sum(), int), mirror_tile(u * 9.0), mirror_tile(v * 4.0)), s["fur"])
    return out


if __name__ == "__main__":
    # python orc_paintref.py fit <landmarks.json> <out.json>  (blender-venv python: needs scipy)
    import json
    if sys.argv[1] == "fit":
        lm = json.load(open(sys.argv[2]))
        X = np.array([m["world"] for m in lm])
        x = np.array([m["px"] for m in lm])
        # head points count double (the face is what is compared); a portrait focal length, not a wide angle
        hw = np.array([3 if i >= 6 else 1 for i in range(len(X))])
        Xw, xw = np.repeat(X, hw, 0), np.repeat(x, hw, 0)
        cam, _ = fit_camera(Xw, xw, C0=X.mean(0) + np.array([-1.8, -3.6, -0.6]), f=2600.0)
        uv, z = project(X, cam)
        err = np.linalg.norm(uv - x, axis=1)
        R, C, f, cx, cy = cam
        json.dump(dict(R=R.tolist(), C=[float(c) for c in C], f=float(f), err=[float(e) for e in err]),
                  open(sys.argv[3], "w"))
