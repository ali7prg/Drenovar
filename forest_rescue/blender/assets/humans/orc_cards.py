"""Alpha-tested strand cards for lf_orc_warden: the pelt's hairy outline (hem, free edges, the ruff behind the neck,
clumps over the surface), loose wet strands behind and around the ears, and the long pointed goatee.

Cards are single quads (double-sided material `lf_orc_warden_hair_cards`, alphaMode MASK 0.5) cut from the strand
atlas of orc_tex.card_atlas.  They are made after the main atlas is painted and joined into LOD0 (and copied to
LOD1; LOD2 keeps the shells).  Roots are found on the finished LOD0 surface with a BVH ray cast, so every card
starts on the pelt / hair / beard it belongs to."""
import math

import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

import orc_gear as OG
import orc_geo as G
import orc_tex as OT
import spec_lf_orc_warden as SP

unit = G.unit


def bvh_of(obj):
    me = obj.data
    me.calc_loop_triangles()
    V = [v.co.copy() for v in me.vertices]
    T = [tuple(t.vertices) for t in me.loop_triangles]
    return BVHTree.FromPolygons(V, T)


def hit(bvh, origin, direction, dist=1.0):
    loc, nrm, idx, d = bvh.ray_cast(Vector(origin), Vector(unit(direction)), dist)
    if loc is None:
        return None, None
    return np.array(loc), np.array(nrm)


def quad(root, d, wdir, L, w, taper=0.85):
    d, wdir = unit(d), unit(wdir)
    wdir = unit(wdir - (wdir @ d) * d)
    return np.array([root - wdir * w / 2, root + wdir * w / 2, root + d * L + wdir * w * taper / 2,
                     root + d * L - wdir * w * taper / 2])


def cell_uv(ci, flip):
    g = OT.CARD_GRID
    cx, cy = ci % g, ci // g
    u0, u1 = cx / g + 0.004, (cx + 1) / g - 0.004
    v1, v0 = 1 - cy / g - 0.004, 1 - (cy + 1) / g + 0.004    # image row 0 = top -> UV v = 1 at the root band
    if flip:
        u0, u1 = u1, u0
    return [(u0, v1), (u1, v1), (u1, v0), (u0, v0)]


class Cards:
    def __init__(self, seed=7):
        self.V, self.F, self.UV, self.W = [], [], [], []
        self.rng = np.random.default_rng(seed)

    def add(self, Q, kind, weights):
        ci = int(self.rng.choice(OT.card_cells(kind)))
        base = len(self.V)
        self.V += list(Q)
        self.F.append([base, base + 1, base + 2, base + 3])
        self.UV += cell_uv(ci, bool(self.rng.random() < 0.5))
        self.W += list(weights) if isinstance(weights, list) else [weights] * 4


def pelt_cards(C, bvh, grid):
    """Hem, free edges, ruff / shoulder top, and clumps over the outer surface."""
    V, phis = grid["V"], grid["phis"]
    nv, nu = V.shape[:2]
    rng = C.rng
    down = np.array([0.0, 0.0, -1.0])

    def radial(p):
        r = np.array([p[0], p[1] - 0.035, 0.0])
        return r / max(np.linalg.norm(r), 1e-6)

    def snap(p, out=0.008):
        """Move a sheet point onto the actual outer pelt surface (ray from outside, radially inward)."""
        r = radial(p)
        q, n = hit(bvh, p + r * 0.20, -r, 0.40)
        return (q + r * out) if q is not None else p

    wf = OG.cloak_weights

    def clumps(n):
        """Irregular clumps along an edge of n samples: (position, length scale) - 2-5 locks per clump, the middle
        lock longest, uneven gaps between clumps (no comb of equal spikes)."""
        out, j = [], rng.uniform(0.0, 0.8)
        while j < n - 1:
            size = int(rng.integers(2, 6))
            L0 = rng.uniform(0.45, 1.45)
            for c in range(size):
                pos = j + c * rng.uniform(0.30, 0.55)
                f = 1 - abs((c - (size - 1) / 2) / max(size / 2, 1))
                out.append((min(pos, n - 1.001), L0 * (0.55 + 0.65 * f) * rng.uniform(0.75, 1.25)))
            j += size * 0.42 + rng.uniform(0.2, 1.6)
        return out

    def at(row, jf):
        j0 = int(jf)
        f = jf - j0
        return row[j0] * (1 - f) + row[min(j0 + 1, len(row) - 1)] * f

    def jitter(d, axis, deg):
        a = math.radians(rng.normal(0.0, deg))
        axis = unit(axis)
        return d * math.cos(a) + np.cross(axis, d) * math.sin(a) + axis * (axis @ d) * (1 - math.cos(a))
    # hem: clumps in two staggered rows
    for i_off in (0, 1):
        row = V[-1 - i_off]
        for jf, sc in clumps(nu):
            p = at(row, jf)
            t = at(row, min(jf + 0.5, nu - 1)) - at(row, max(jf - 0.5, 0))
            root = snap(p + np.array([0, 0, 0.045 + 0.05 * i_off]))
            d = jitter(down * 0.95 + radial(p) * 0.18, radial(p), 18.0)
            Q = quad(root, d, t, 0.15 * sc * (1.0 if i_off == 0 else 0.7), rng.uniform(0.07, 0.12))
            C.add(Q, "fur", wf(Q))
    # free edges: outward and drooping, in clumps
    for j, jn in ((0, 1), (nu - 1, nu - 2)):
        col_ = V[1:, j]
        for jf, sc in clumps(nv - 1):
            i = int(jf) + 1
            p = at(col_, jf)
            o = unit(V[i, j] - V[i, jn])
            along = V[min(i + 1, nv - 1), j] - V[i - 1, j]
            root = snap(p - o * 0.03)
            d = jitter(o * 0.75 + down * 0.65, along, 15.0)
            Q = quad(root, d, along, 0.12 * sc, rng.uniform(0.07, 0.11))
            C.add(Q, "fur", wf(Q))
    # top edge: the ruff behind the neck stands up and out; over the shoulder it spills outward
    deg = np.degrees(phis)
    for j in range(nu):
        for i in (0, 1):
            p = V[i, j]
            r = radial(p)
            t = V[i, min(j + 1, nu - 1)] - V[i, max(j - 1, 0)]
            ruff = (deg[j] < -105.0) and (deg[j] > -205.0)
            d = (r * 0.55 + np.array([0, 0, 0.85])) if ruff else (r * 0.85 + down * 0.45)
            root = snap(p - np.array([0, 0, 0.02 + 0.03 * i]))
            L = rng.uniform(0.09, 0.14) * (1.0 if i == 0 else 0.8)
            Q = quad(root, d, t, L, rng.uniform(0.08, 0.11))
            C.add(Q, "fur", wf(Q))
    # clumps over the outer surface, lying along it and hanging
    for _ in range(90):
        i = rng.uniform(1.5, nv - 2.0)
        j = rng.uniform(0.5, nu - 1.5)
        i0, j0 = int(i), int(j)
        fi, fj = i - i0, j - j0
        p = (V[i0, j0] * (1 - fi) * (1 - fj) + V[i0 + 1, j0] * fi * (1 - fj) + V[i0, j0 + 1] * (1 - fi) * fj
             + V[i0 + 1, j0 + 1] * fi * fj)
        r = radial(p)
        t = V[i0, min(j0 + 1, nu - 1)] - V[i0, j0]
        root = snap(p, 0.010)
        tw = unit(t) * math.cos(rng.normal(0, 0.5)) + np.array([0, 0, 1.0]) * math.sin(rng.normal(0, 0.5)) * 0.3
        Q = quad(root, down * 0.92 + r * 0.22 + unit(t) * rng.normal(0, 0.15), tw, rng.uniform(0.10, 0.22),
                 rng.uniform(0.08, 0.14))
        C.add(Q, "fur", wf(Q))


def hair_cards(C, bvh):
    """Loose wet strands behind and around the ears and down the back of the head."""
    o, s = G.head_frame()
    rng = C.rng
    for sx in (1, -1):
        for k in range(18):
            az = rng.uniform(1.45, 2.75)                   # behind the ear root to the back
            zq = rng.uniform(-0.04, 0.07)
            dirh = np.array([sx * math.sin(az), -math.cos(az), 0.0])
            start = G.H((0.0, 0.03, zq)) + dirh * 0.30
            q, n = hit(bvh, start, -dirh, 0.40)
            if q is None:
                continue
            root = q + n * 0.004
            d = unit(np.array([sx * 0.10, 0.35, -1.0]))
            wdir = np.cross(n, d)
            L = rng.uniform(0.11, 0.21)
            Q = quad(root, d, wdir, L, rng.uniform(0.045, 0.065), taper=0.7)
            w = [{"Head": 0.75, "Neck": 0.25}] * 4
            C.add(Q, "hair", w)
    for k in range(34):                                     # wet strands pulled flat back over the crown
        x = rng.uniform(-0.085, 0.085)
        yq = rng.uniform(-0.06, 0.10)
        start = G.H((x, yq, 0.40))
        q, n = hit(bvh, start, (0, 0, -1.0), 0.40)
        if q is None:
            continue
        back = np.array([x * 0.6, 1.0, -0.35])
        d = unit(back - (back @ n) * n)
        Q = quad(q + n * 0.003, d, np.cross(n, d), rng.uniform(0.045, 0.075), rng.uniform(0.040, 0.060), taper=0.75)
        C.add(Q, "hair", [{"Head": 1.0}] * 4)
    for k in range(8):                                      # down the back of the head
        az = math.pi + rng.uniform(-0.6, 0.6)
        start = G.H((0.0, 0.03, rng.uniform(-0.08, 0.02))) + np.array([math.sin(az), -math.cos(az), 0.0]) * 0.30
        q, n = hit(bvh, start, -np.array([math.sin(az), -math.cos(az), 0.0]), 0.40)
        if q is None:
            continue
        d = unit(np.array([0.0, 0.25, -1.0]))
        Q = quad(q + n * 0.004, d, np.cross(n, d), rng.uniform(0.12, 0.20), rng.uniform(0.04, 0.055), taper=0.7)
        C.add(Q, "hair", [{"Head": 0.7, "Neck": 0.3}] * 4)


def beard_cards(C, bvh):
    """The long pointed goatee (strand cards converging under the chin) and short wisps along the jaw."""
    o, s = G.head_frame()
    rng = C.rng
    tip = G.H((0.0, -0.120, -0.335))
    for k in range(26):
        x = rng.uniform(-0.055, 0.055)
        start = G.H((x, -0.118 + rng.uniform(-0.02, 0.02), -0.30))
        q, n = hit(bvh, start, (0, 0, 1.0), 0.20)
        if q is None:
            continue
        root = q + np.array([0, 0, 0.012])
        d = unit(tip + np.array([rng.normal(0, 0.008), rng.normal(0, 0.008), 0]) - root)
        wdir = np.array([1.0, 0.0, 0.0]) if rng.random() < 0.6 else np.array([0.0, 1.0, 0.0])
        Q = quad(root, d, wdir, np.linalg.norm(tip - root) * rng.uniform(0.85, 1.08), rng.uniform(0.060, 0.085), 0.50)
        C.add(Q, "beard", [{"Head": 1.0}] * 4)
    for sx in (1, -1):
        for k in range(9):
            f = (k + 0.5) / 9
            x, y = sx * (0.050 + 0.040 * f), -0.110 + 0.100 * f
            start = G.H((x, y, -0.30))
            q, n = hit(bvh, start, (0, 0, 1.0), 0.25)
            if q is None:
                continue
            d = unit(np.array([0.0, -0.20, -1.0]))
            Q = quad(q + np.array([0, 0, 0.022]), d, np.array([1.0, 0.0, 0.0]), rng.uniform(0.06, 0.095),
                     rng.uniform(0.035, 0.050), 0.6)
            C.add(Q, "beard", [{"Head": 1.0}] * 4)


def build(lo0, info, slots):
    """Card object (same material slots as LOD0, cards on the hair_cards slot), to be joined into LOD0."""
    from frlib import core
    import hv2_rig as HR
    bvh = bvh_of(lo0)
    C = Cards()
    pelt_cards(C, bvh, info["cloak"])
    hair_cards(C, bvh)
    beard_cards(C, bvh)
    V = np.array(C.V)
    me = bpy.data.meshes.new(f"{SP.ID}_cards")
    me.from_pydata([tuple(v) for v in V], [], [tuple(f) for f in C.F])
    me.update()
    ob = bpy.data.objects.new(f"{SP.ID}_cards", me)
    core.link(ob)
    uv = me.uv_layers.new(name=lo0.data.uv_layers.active.name)
    for poly in me.polygons:
        for li, vi in zip(poly.loop_indices, poly.vertices):
            uv.data[li].uv = C.UV[vi]
    for m in slots:
        me.materials.append(m)
    ci = SP.MATERIALS.index("hair_cards")
    me.polygons.foreach_set("material_index", np.full(len(me.polygons), ci, np.int32))
    me.polygons.foreach_set("use_smooth", np.zeros(len(me.polygons), bool))
    HR.groups_from_dicts(ob, C.W)
    import hv2_blender as HBL
    HBL.face_attr(ob, "cls", np.full(len(me.polygons), OT.CID["card"], np.int32))
    me.update()
    return ob, len(C.F)
