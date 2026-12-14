"""Patches for the holes in the troop meshes, for the recruitment stage (adds a StageFill mesh and its texture).

Build 1030, owner: «вижу дырки в этих наших воинах, которые просвечиваются … у конного рыцаря … где поясница,
там вообще просвечивается», and of a first try that filled them in plain colours: «просто закрашивать нельзя,
надо смотреть, что за ткань, что за текстура … чтобы никто не заметил». The Tripo shells have holes wherever
`rerig.py` cut them: faces spanning far-apart bones were torn (so a fist on the hip or a skirt over the thigh
never stretches into a membrane), weapons were split off the arm that held them, decimation left slits. Seen
from behind on the stage the backdrop showed through them (the shell is hollow and one-sided).

Finding them: the rim edges (one face, none the other way) of the welded mesh are walked into loops the way
their faces run (clockwise round a hole seen from outside); where holes touch at a vertex the walk takes the
sharpest right turn, a walk that comes back to a vertex is cut into simple loops there, and one stuck on a
non-manifold edge keeps the loops it closed. A loop whose rim nearly meets itself (a hole opening into a long
tear through a slit) is bridged across the narrowest place (BRIDGE*). A loop is patched unless it is longer
than MAX_PERIMETER, its faces lie inside it (the outline of a flap or a separate piece: no hole) or a bone runs
through the patch (it rings a limb, the neck or the waist: an opening such as a sleeve or a hem).

Patching: triangles over the loop's own vertices (ear clipping in the plane of the hole, or a fan round its
middle where the projection folds), wound like the faces round them; each corner copies the rim vertex it stands
on (position, normal, joints, weights), so in the bind pose the patch is seamless and moves with the rim. Its
texture is the cloth round the hole carried on into it: the faces near the hole's plane are laid flat into an
image at the model's own texel density and the hole is filled by shift-map inpainting (OpenCV xphoto: patches of
the surrounding weave, mail rings and painted edges moved in; Telea where it finds none). The tiles go into one
atlas next to the model's textures, <id>_stagefill_albedo.jpg.

The patches are one extra mesh node, StageFill (same skin, its own material). Torn faces were torn for the
moving clips, so the game shows it only where the soldier keeps his stance: `WarriorVisual.prepare` hides it,
`UnitStage.stage_materials` (the stage and the card bake) shows it again. LOD1 only (the stage model).

    pip install opencv-contrib-python-headless pillow
    python3 holes.py <ENG-XX-lod1.gltf ...> [--write]
"""
import json
import os
import sys

import numpy as np

from gltfio import Gltf

WELD = 2e-5          # metres: copies of a vertex split at UV seams
MAX_LOOP = 4000
MAX_PERIMETER = 1.2  # metres
BRIDGE = 0.03        # metres: rims closer than this ...
BRIDGE_ARC = 0.05    # ... and further apart than this along the rim ...
BRIDGE_RATIO = 0.25  # ... and than 1 / BRIDGE_RATIO times their gap are bridged
DEPTH = 0.03         # metres: faces this close to a hole's plane give its patch texture
MAX_TILE = 320       # pixels: the longest side of a hole's texture tile
PAD = 6              # pixels round a hole kept in its tile
SKIP = ("Bowstring", "Arrow", "Sword")   # thin rigged parts and the rebuilt blade (straighten.py)


def weld(P):
    q = np.round(P / WELD).astype(np.int64)
    _, first, inv = np.unique(q, axis=0, return_index=True, return_inverse=True)
    return first, inv.ravel()


def loops(F, inv, X, NX):
    """Boundary loops of the welded mesh, each a list of (welded vertex, face, corner) in the direction its rim
    faces run (clockwise round a hole seen from outside, the hole on the right). Where several rim edges leave
    a vertex (holes touching there), the walk takes the sharpest right turn about the vertex normal: the edge
    that keeps the same hole on its right. A walk that gets stuck (the rim runs into a non-manifold or
    inconsistently wound edge) keeps only the loops it closed on the way."""
    Fw = inv[F]
    half = {}
    for f, tri in enumerate(Fw):
        if tri[0] == tri[1] or tri[1] == tri[2] or tri[2] == tri[0]:
            continue
        for c in range(3):
            half.setdefault((int(tri[c]), int(tri[(c + 1) % 3])), []).append((f, c))
    ways = {}
    for e, faces in half.items():
        if len(faces) == 1 and e[::-1] not in half:
            ways.setdefault(e[0], []).append(e[1])
    out = []
    used = set()
    for a in list(ways):
        for b in ways[a]:
            if (a, b) in used:
                continue
            loop = []
            walked = set()
            e = (a, b)
            ok = False
            while len(loop) < MAX_LOOP:
                if e in walked or e in used:
                    ok = e == (a, b) and len(loop) >= 3
                    break
                walked.add(e)
                f, c = half[e][0]
                loop.append((e[0], f, c))
                u, v = e
                left = [w for w in ways.get(v, []) if ((v, w) not in used and (v, w) not in walked) or (v, w) == (a, b)]
                if not left:
                    break
                if len(left) > 1:
                    d_in = X[v] - X[u]

                    def turn(w):
                        d_out = X[w] - X[v]
                        return np.arctan2(np.cross(d_in, d_out) @ NX[v], d_in @ d_out)
                    left.sort(key=turn)
                e = (v, left[0])
            # a walk stuck where the rim is unbalanced (more edges in than out) keeps the loops it closed on
            # the way; the rest of its edges stay free for other walks
            parts = simple(loop, ok)
            for part in parts:
                for i in range(len(part)):
                    used.add((part[i][0], part[(i + 1) % len(part)][0]))
            out.extend(parts)
    return out


def simple(loop, closed=True):
    """A walk that passes a vertex more than once, cut into simple loops there (an open walk: only the loops it
    closed on the way)."""
    out = []
    stack = []
    at = {}
    for item in loop:
        v = item[0]
        if v in at:
            k = at[v]
            part = stack[k:]
            for w, _, _ in part:
                at.pop(w, None)
            del stack[k:]
            if len(part) >= 3:
                out.append(part)
        at[v] = len(stack)
        stack.append(item)
    if closed and len(stack) >= 3:
        out.append(stack)
    return out


def split(loop, X):
    """Loops cut apart where their rim nearly meets itself (a hole opening into a long tear through a slit, the
    two lips of a tear): bridged across the narrowest place, again and again."""
    n = len(loop)
    if n < 6:
        return [loop]
    pts = X[[v for v, _, _ in loop]]
    step = np.linalg.norm(pts - np.roll(pts, -1, 0), axis=1)
    arc = np.concatenate([[0.0], np.cumsum(step)[:-1]])
    total = step.sum()
    gap = np.linalg.norm(pts[:, None] - pts[None], axis=2)
    along = np.abs(arc[:, None] - arc[None])
    along = np.minimum(along, total - along)
    ratio = np.where((along > BRIDGE_ARC) & (gap < BRIDGE) & (gap < BRIDGE_RATIO * along),
                     gap / np.maximum(along, 1e-9), np.inf)
    i, j = np.unravel_index(np.argmin(ratio), ratio.shape)
    if not np.isfinite(ratio[i, j]):
        return [loop]
    i, j = min(i, j), max(i, j)
    return split(loop[i:j + 1], X) + split(loop[j:] + loop[:i + 1], X)


def ear_clip(Q):
    """Triangles (index triples into Q, a 2D polygon in CCW order), or None when it is not simple."""
    n = len(Q)
    idx = list(range(n))
    tris = []

    def cross(o, a, b):
        return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0])

    def inside(p, a, b, c):
        return cross(a, b, p) >= -1e-12 and cross(b, c, p) >= -1e-12 and cross(c, a, p) >= -1e-12

    guard = 0
    while len(idx) > 3 and guard < 4 * n * n:
        guard += 1
        m = len(idx)
        clipped = False
        for k in range(m):
            i, j, l = idx[k - 1], idx[k], idx[(k + 1) % m]
            if cross(Q[i], Q[j], Q[l]) <= 1e-12:
                continue
            if any(inside(Q[o], Q[i], Q[j], Q[l]) for o in idx if o not in (i, j, l)):
                continue
            tris.append((i, j, l))
            idx.pop(k)
            clipped = True
            break
        if not clipped:
            return None
    if len(idx) == 3:
        tris.append(tuple(idx))
    return tris


def segments_cross(Q):
    n = len(Q)
    for i in range(n):
        a, b = Q[i], Q[(i + 1) % n]
        for j in range(i + 2, n):
            if i == 0 and j == n - 1:
                continue
            c, d = Q[j], Q[(j + 1) % n]
            d1 = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
            d2 = (b[0] - a[0]) * (d[1] - a[1]) - (b[1] - a[1]) * (d[0] - a[0])
            d3 = (d[0] - c[0]) * (a[1] - c[1]) - (d[1] - c[1]) * (a[0] - c[0])
            d4 = (d[0] - c[0]) * (b[1] - c[1]) - (d[1] - c[1]) * (b[0] - c[0])
            if d1 * d2 < 0 and d3 * d4 < 0:
                return True
    return False


def albedo(gl, prim):
    """The material's colour texture (sRGB, 0..1)."""
    from PIL import Image
    g = gl.g
    material = g["materials"][prim.get("material", 0)]
    image = g["images"][g["textures"][material["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]
    path = os.path.join(os.path.dirname(gl.path), image["uri"])
    return np.asarray(Image.open(path).convert("RGB"), dtype=np.float32) / 255.0


def bilinear(tex, uv):
    h, w = tex.shape[:2]
    x = (uv[:, 0] % 1.0) * w - 0.5
    y = (uv[:, 1] % 1.0) * h - 0.5
    x0 = np.floor(x).astype(int)
    y0 = np.floor(y).astype(int)
    fx = (x - x0)[:, None]
    fy = (y - y0)[:, None]
    x0 %= w
    y0 %= h
    x1 = (x0 + 1) % w
    y1 = (y0 + 1) % h
    return (tex[y0, x0] * (1 - fx) * (1 - fy) + tex[y0, x1] * fx * (1 - fy)
            + tex[y1, x0] * (1 - fx) * fy + tex[y1, x1] * fx * fy)


def unwrap(mesh, Q, frame, size):
    """The cloth round a hole laid flat in the hole's plane and carried on into it.

    The faces of the mesh near the plane (facing its way, within DEPTH of it, the nearest to it where layers
    overlap) are drawn into an image of the plane at the texture's own density there, each pixel sampled from
    the texture at its point of the face. What no face covers, the hole above all, is filled by shift-map
    inpainting (OpenCV xphoto: patches of the cloth round it moved in, so the weave, the mail rings and the
    edges of a painted cross carry on through the hole). Returns the image (uint8 RGB) and the pixel position of
    every point of Q in it."""
    import cv2
    P, F, UV, centres, normals, tex, ppm_faces = mesh
    c, u, v, n = frame
    span = np.ptp(Q, 0).max()
    margin = max(0.6 * span, 0.02)
    lo = Q.min(0) - margin
    hi = Q.max(0) + margin
    near = np.linalg.norm(centres - c, axis=1) < span + margin
    ppm = float(np.median(ppm_faces[near])) if near.any() else float(np.median(ppm_faces))
    res = min(ppm, MAX_TILE / float((hi - lo).max()))
    w = max(4, int(np.ceil((hi - lo)[0] * res)))
    h = max(4, int(np.ceil((hi - lo)[1] * res)))
    img = np.zeros((h, w, 3), np.float32)
    best = np.full((h, w), np.inf)
    rel = centres - c
    reach = float((hi - lo).max())
    cand = np.where((np.abs(rel @ n) < DEPTH) & (normals @ n > 0.3) & (np.abs(rel @ u) < reach)
                    & (np.abs(rel @ v) < reach))[0]
    for f in cand:
        tri = P[F[f]] - c
        q = np.stack([(tri @ u - lo[0]) * res, (tri @ v - lo[1]) * res], 1)
        d = tri @ n
        x0, y0 = np.maximum(np.floor(q.min(0)).astype(int), 0)
        x1, y1 = np.minimum(np.ceil(q.max(0)).astype(int), [w - 1, h - 1])
        if x1 < x0 or y1 < y0:
            continue
        m = np.array([q[1] - q[0], q[2] - q[0]]).T
        if abs(np.linalg.det(m)) < 1e-9:
            continue
        xs, ys = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        pp = np.stack([xs.ravel(), ys.ravel()], 1)
        l = np.linalg.solve(m, (pp - q[0]).T).T
        bary = np.stack([1 - l[:, 0] - l[:, 1], l[:, 0], l[:, 1]], 1)
        inside = (bary >= -1e-6).all(1)
        if not inside.any():
            continue
        bary = bary[inside]
        px = pp[inside].astype(int)
        gap = np.abs(bary @ d)
        closer = gap < best[px[:, 1], px[:, 0]]
        px = px[closer]
        best[px[:, 1], px[:, 0]] = gap[closer]
        img[px[:, 1], px[:, 0]] = bilinear(tex, bary[closer] @ UV[F[f]])
    known = np.isfinite(best)
    src = (np.clip(img, 0, 1) * 255).astype(np.uint8)
    if known.all():
        pass
    elif known.mean() < 0.05:
        # nothing round it lies in its plane (a cap inside a sleeve): the colour of its rim
        src[:] = np.median(src[known], 0) if known.any() else 128
    else:
        lab = cv2.cvtColor(src, cv2.COLOR_RGB2Lab)
        out = np.zeros_like(lab)
        cv2.xphoto.inpaint(lab, known.astype(np.uint8), out, cv2.xphoto.INPAINT_SHIFTMAP)
        # shift-map leaves what it found no patch for unwritten: those pixels take a smooth fill (Telea)
        left = ~known & (out == 0).all(-1)
        out[known] = lab[known]
        filled = cv2.cvtColor(out, cv2.COLOR_Lab2RGB)
        if left.any():
            smooth = cv2.inpaint(src, (~known).astype(np.uint8) * 255, 5, cv2.INPAINT_TELEA)
            filled[left] = smooth[left]
        src = filled
    at = (Q - lo) * res
    # keep the hole and a rim of PAD pixels (filtering and mipmaps read round it)
    a = np.maximum(np.floor(at.min(0)).astype(int) - PAD, 0)
    b = np.minimum(np.ceil(at.max(0)).astype(int) + PAD, [w, h])
    return src[a[1]:b[1], a[0]:b[0]].copy(), at - a


def pack(tiles):
    """Shelf packing of the tiles into the smallest square power-of-two atlas: (atlas, tile origins)."""
    order = sorted(range(len(tiles)), key=lambda i: -tiles[i].shape[0])
    side = 256
    while True:
        spots = [None] * len(tiles)
        x = y = row = 0
        fits = True
        for i in order:
            th, tw = tiles[i].shape[:2]
            if tw > side:
                fits = False
                break
            if x + tw > side:
                x, y, row = 0, y + row + 1, 0
            if y + th > side:
                fits = False
                break
            spots[i] = (x, y)
            x += tw + 1
            row = max(row, th)
        if fits:
            break
        side *= 2
    atlas = np.full((side, side, 3), 128, np.uint8)
    for tile, (x, y) in zip(tiles, spots):
        atlas[y:y + tile.shape[0], x:x + tile.shape[1]] = tile
    return atlas, spots


def bones(gl):
    """Bind-pose bone segments (parent joint -> joint) of the skin."""
    g = gl.g
    skin = g["skins"][0]
    ibm = gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(float)
    at = {j: np.linalg.inv(ibm[k])[:3, 3] for k, j in enumerate(skin["joints"])}
    segs = []
    for p, node in enumerate(g["nodes"]):
        for c in node.get("children", []):
            if p in at and c in at:
                segs.append((at[p], at[c]))
    return np.array(segs)


def pierced(tris3, segs):
    """Does a bone run through the patch (the loop rings a limb, the neck or the waist)?"""
    for a, b, c in tris3:
        n = np.cross(b - a, c - a)
        da = (segs[:, 0] - a) @ n
        db = (segs[:, 1] - a) @ n
        cut = da * db < 0
        if not cut.any():
            continue
        t = da[cut] / (da[cut] - db[cut])
        x = segs[cut, 0] + (segs[cut, 1] - segs[cut, 0]) * t[:, None]
        e0 = np.cross(b - a, x - a) @ n
        e1 = np.cross(c - b, x - b) @ n
        e2 = np.cross(a - c, x - c) @ n
        if np.any((e0 >= 0) & (e1 >= 0) & (e2 >= 0)):
            return True
    return False


def patch(gl, prim, segs, tex):
    att = {k: np.array(gl.acc(v)) for k, v in prim["attributes"].items()}
    F = np.array(gl.acc(prim["indices"])).reshape(-1, 3).astype(np.int64)
    P = att["POSITION"].astype(float)
    N = att["NORMAL"].astype(float)
    UV = att["TEXCOORD_0"].astype(float)
    _, inv = weld(P)
    normals = np.cross(P[F[:, 1]] - P[F[:, 0]], P[F[:, 2]] - P[F[:, 0]])
    normals /= np.maximum(np.linalg.norm(normals, axis=1), 1e-12)[:, None]
    e3 = np.linalg.norm(P[F[:, 1]] - P[F[:, 0]], axis=1)
    e2 = np.linalg.norm((UV[F[:, 1]] - UV[F[:, 0]]) * [tex.shape[1], tex.shape[0]], axis=1)
    ppm_faces = np.where(e3 > 1e-6, e2 / np.maximum(e3, 1e-6), np.nan)
    ppm_faces = np.where(np.isfinite(ppm_faces), ppm_faces, np.nanmedian(ppm_faces))
    mesh = (P, F, UV, P[F].mean(1), normals, tex, ppm_faces)
    keys = [k for k in att if k != "TEXCOORD_0"]
    verts = {k: [] for k in keys}
    faces = []
    tiles = []
    spots = []            # per patch vertex: (tile, x, y) in tile pixels
    report = []
    skipped = {"outline": 0, "ring": 0, "long": 0}
    X = np.zeros((inv.max() + 1, 3))
    X[inv] = P
    NX = np.zeros_like(X)
    np.add.at(NX, inv, N)
    pieces = [part for loop in loops(F, inv, X, NX) for part in split(loop, X)]
    for loop in pieces:
        # the rim runs a->b in its faces; the patch runs the other way round
        corners = [int(F[f, c]) for _, f, c in loop][::-1]
        pts = P[corners]
        perimeter = float(np.linalg.norm(pts - np.roll(pts, -1, 0), axis=1).sum())
        if perimeter > MAX_PERIMETER:
            skipped["long"] += 1
            continue
        newell = np.zeros(3)
        for i in range(len(pts)):
            newell += np.cross(pts[i], pts[(i + 1) % len(pts)])
        if newell @ N[corners].sum(0) <= 0:
            # the faces lie inside the loop: the outline of a flap or a separate piece, no hole
            skipped["outline"] += 1
            continue
        centre = pts.mean(0)
        normal = newell / np.linalg.norm(newell)
        flat = pts - centre - np.outer((pts - centre) @ normal, normal)
        u = np.linalg.svd(flat, full_matrices=False)[2][0]
        v = np.cross(normal, u)
        Q = np.stack([(pts - centre) @ u, (pts - centre) @ v], 1)
        area2 = float(np.sum(Q[:, 0] * np.roll(Q[:, 1], -1) - np.roll(Q[:, 0], -1) * Q[:, 1]))
        if abs(area2) < 1e-10:
            continue
        order = list(range(len(Q))) if area2 > 0 else list(range(len(Q)))[::-1]
        tris = None if segments_cross(Q) else ear_clip(Q[order])
        if tris is not None:
            tris = [[order[i], order[j], order[l]] for i, j, l in tris]
            tris = [t[::-1] if area2 < 0 else t for t in tris]
            shape = [pts[t] for t in tris]
            kind = "clip"
        else:
            hub = len(corners)
            tris = [[i, (i + 1) % hub, hub] for i in range(hub)]
            ring = np.vstack([pts, centre])
            shape = [ring[t] for t in tris]
            kind = "fan"
            Q = np.vstack([Q, [[0.0, 0.0]]])
        if len(segs) and pierced(shape, segs):
            skipped["ring"] += 1
            continue
        tile, at = unwrap(mesh, Q, (centre, u, v, normal), np.ptp(Q, 0).max())
        tiles.append(tile)
        spots.extend([(len(tiles) - 1, x, y) for x, y in at])
        base = len(verts["POSITION"])
        for k in keys:
            verts[k].extend(att[k][corners])
        if kind == "fan":
            # the centre takes the attributes of the corner nearest to it
            near = corners[int(np.argmin(np.linalg.norm(pts - centre, axis=1)))]
            for k in keys:
                verts[k].append(centre.astype(att[k].dtype) if k == "POSITION" else att[k][near].copy())
        faces.extend([[base + i for i in t] for t in tris])
        report.append((len(corners), perimeter, kind, centre))
    return verts, faces, report, skipped, tiles, spots


def fill(path, write):
    gl = Gltf(path)
    g = gl.g
    if any(n.get("name") == "StageFill" for n in g["nodes"]):
        raise SystemExit("%s: StageFill is there already" % path)
    body = None
    merged = None
    segs = bones(gl)
    total = []
    tiles = []
    spots = []
    for node in g["nodes"]:
        if "mesh" not in node or node.get("name") in SKIP or "skin" not in node:
            continue
        prim = g["meshes"][node["mesh"]]["primitives"][0]
        verts, faces, report, skipped, part_tiles, part_spots = patch(gl, prim, segs, albedo(gl, prim))
        if body is None:
            body = node
        if merged is None:
            merged = {k: [] for k in verts}, [], prim
        offset = len(merged[0]["POSITION"])
        for k in verts:
            merged[0][k].extend(verts[k])
        merged[1].extend([[a + offset, b + offset, c + offset] for a, b, c in faces])
        spots.extend([(t + len(tiles), x, y) for t, x, y in part_spots])
        tiles.extend(part_tiles)
        holes = len(report)
        fans = sum(1 for r in report if r[2] == "fan")
        print("  %-12s %3d holes patched (%d fans), %d triangles, largest %.0f cm round; left: %d outlines, "
              "%d rings round a bone, %d longer than %.1f m" % (
                  node.get("name"), holes, fans, len(faces), 100 * max([r[1] for r in report] or [0]),
                  skipped["outline"], skipped["ring"], skipped["long"], MAX_PERIMETER))
        total += report
    verts, faces, prim = merged
    print("%s: %d holes, %d patch triangles" % (os.path.basename(path), len(total), len(faces)))
    atlas, origins = pack(tiles)
    side = atlas.shape[0]
    verts["TEXCOORD_0"] = [((origins[t][0] + x) / side, (origins[t][1] + y) / side) for t, x, y in spots]
    print("  patch texture %dx%d, %d tiles" % (side, side, len(tiles)))
    if not write or not faces:
        return
    from PIL import Image
    cloth = g["materials"][prim.get("material", 0)]
    source = g["images"][g["textures"][cloth["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]["uri"]
    uri = os.path.join(os.path.dirname(source), os.path.basename(path).split("-lod")[0] + "_stagefill_albedo.jpg")
    Image.fromarray(atlas).save(os.path.join(os.path.dirname(path), uri), quality=92)
    blob = bytearray(gl.blob)

    def add(arr, kind, comp, target, minmax=False):
        arr = np.ascontiguousarray(arr)
        while len(blob) % 4:
            blob.append(0)
        g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": arr.nbytes, "target": target})
        blob.extend(arr.tobytes())
        acc = {"bufferView": len(g["bufferViews"]) - 1, "componentType": comp, "count": int(arr.shape[0]), "type": kind}
        if minmax:
            acc["min"] = arr.min(0).tolist()
            acc["max"] = arr.max(0).tolist()
        g["accessors"].append(acc)
        return len(g["accessors"]) - 1

    kinds = {"POSITION": ("VEC3", 5126, "<f4"), "NORMAL": ("VEC3", 5126, "<f4"), "TEXCOORD_0": ("VEC2", 5126, "<f4"),
             "JOINTS_0": ("VEC4", 5123, "<u2"), "WEIGHTS_0": ("VEC4", 5126, "<f4")}
    attributes = {}
    for key in verts:
        kind, comp, dt = kinds[key]
        if key in prim["attributes"]:
            old = g["accessors"][prim["attributes"][key]]
            assert old["componentType"] == comp and old["type"] == kind and not old.get("normalized"), key
        attributes[key] = add(np.array(verts[key]).astype(dt), kind, comp, 34962, minmax=(key == "POSITION"))
    index = add(np.array(faces, np.uint32).ravel().astype("<u4"), "SCALAR", 5125, 34963)
    # the cloth of the patches: their own texture (the inpainted tiles), the shine of the model's cloth
    g["images"].append({"uri": uri})
    g["textures"].append({"sampler": g["textures"][0].get("sampler", 0), "source": len(g["images"]) - 1})
    g["materials"].append({"name": "StageFill_cloth", "pbrMetallicRoughness": {
        "baseColorTexture": {"index": len(g["textures"]) - 1},
        "metallicFactor": cloth["pbrMetallicRoughness"].get("metallicFactor", 0.0),
        "roughnessFactor": cloth["pbrMetallicRoughness"].get("roughnessFactor", 0.82)}})
    g["meshes"].append({"name": "StageFill", "primitives": [{"attributes": attributes, "indices": index,
                                                              "material": len(g["materials"]) - 1}],
                        "extras": {"holes": len(total)}})
    g["nodes"].append({"name": "StageFill", "mesh": len(g["meshes"]) - 1, "skin": body["skin"]})
    new = len(g["nodes"]) - 1
    parent = [n for n in g["nodes"] if g["nodes"].index(body) in n.get("children", [])]
    if parent:
        parent[0]["children"].append(new)
    else:
        g["scenes"][g.get("scene", 0)]["nodes"].append(new)
    g["buffers"][0]["byteLength"] = len(blob)
    open(path, "w").write(json.dumps(g, separators=(",", ":"), ensure_ascii=False))
    open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


if __name__ == "__main__":
    for model in [a for a in sys.argv[1:] if a.endswith(".gltf")]:
        fill(model, "--write" in sys.argv)
