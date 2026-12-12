"""A whole lance for the mounted knight (numpy only, rewrites the Lance mesh of ENG-06 in place).

Build 1029, owner's screenshots of the training window: the knight held a stub. The Tripo lance is a
0.98 m pole with the pennant hanging along most of it, the rider's hand closed in the middle of the cloth,
and the shaft has an 18 cm hole under the hand (the butt cap is a separate piece). Rebuilt here, on its own
bone (wrist.R) in the bind pose, so every clip carries the same lance:

* the butt cap goes `--below` metres down, the pennant, the spearhead and the shaft inside the cloth go
  `--above` metres up (the hand now holds bare wood under the pennant, the pennant flies above the helmet);
* the shaft between them is tiled from the longest bare shaft piece of the model (its own wood texture),
  following the line from the butt to the shaft under the pennant.

The other attributes keep their kind (positions, normals, UVs, joints, weights; uint32 indices); the
rebuilt primitive's data is appended to the .bin and the old accessors stay unused.

    python3 lance.py <ENG-06-lod1.gltf> [<ENG-06-lod2.gltf>] [--below 0.4] [--above 0.75] [--write]
"""
import json
import os
import sys

import numpy as np

from gltfio import Gltf

THIN = 0.035          # a bare shaft piece: no vertex further than this from its own line
SIDES = 10
RING = 0.12


def wood_triangle(gl, prim, att, F, sel):
    """UV corners of the largest triangle of `sel` (the bare shaft, a blade) whose texels are all close to
    its median colour."""
    from PIL import Image
    g = gl.g
    mat = g["materials"][prim.get("material", 0)]
    image = g["images"][g["textures"][mat["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]
    tex = np.asarray(Image.open(os.path.join(os.path.dirname(gl.path), image["uri"])).convert("RGB"), float)
    uv = att["TEXCOORD_0"].astype(float)
    h, w = tex.shape[:2]

    def colour(p):
        return tex[int(np.clip(p[1] * h, 0, h - 1)), int(np.clip(p[0] * w, 0, w - 1))]

    tris = F[np.all(sel[F], axis=1)]
    corners = uv[tris]                                       # (n, 3, 2)
    centres = corners.mean(1)
    cols = np.array([colour(p) for p in centres])
    median = np.median(cols, 0)
    best, area_best, closest, closest_dev = None, -1.0, None, np.inf
    for tri_uv, col in zip(corners, cols):
        e1, e2 = tri_uv[1] - tri_uv[0], tri_uv[2] - tri_uv[0]
        area = abs(e1[0] * e2[1] - e1[1] * e2[0]) * 0.5
        samples = [colour(tri_uv[0] * a + tri_uv[1] * b + tri_uv[2] * (1 - a - b)) for a, b in ((0.6, 0.2), (0.2, 0.6), (0.2, 0.2), (0.34, 0.33))]
        dev = max(np.abs(x - median).max() for x in samples)
        if area > 1e-7 and dev < closest_dev:
            closest, closest_dev = tri_uv, dev
        if dev > 40:
            continue
        if area > area_best:
            best, area_best = tri_uv, area
    # (a small, busy texture: the triangle whose texels are closest to the median colour)
    assert best is not None or closest is not None, "no triangle to take the colour from"
    return best if best is not None else closest


def components(P, F):
    """Connected pieces of a mesh (vertices welded by position)."""
    key = np.round(P, 5)
    _, weld = np.unique(key, axis=0, return_inverse=True)
    weld = weld.ravel()
    parent = np.arange(weld.max() + 1)

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    for a, b, c in weld[F]:
        for x, y in ((a, b), (b, c)):
            rx, ry = find(x), find(y)
            if rx != ry:
                parent[ry] = rx
    roots = np.array([find(w) for w in weld])
    _, label = np.unique(roots, return_inverse=True)
    return label.ravel()


def rebuild(path, below, above, write):
    gl = Gltf(path)
    g = gl.g
    node = [n for n in g["nodes"] if n.get("name") == "Lance"][0]
    mesh = g["meshes"][node["mesh"]]
    prim = mesh["primitives"][0]
    if mesh.get("extras", {}).get("lance"):
        raise SystemExit("%s: the lance was rebuilt already (%s)" % (path, mesh["extras"]["lance"]))
    att = {k: np.array(gl.acc(v)) for k, v in prim["attributes"].items()}
    F = np.array(gl.acc(prim["indices"])).reshape(-1, 3).astype(np.int64)
    P = att["POSITION"].astype(float)
    skin = g["skins"][0]
    names = [g["nodes"][j]["name"] for j in skin["joints"]]
    ibm = gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(float)
    bind = {n: np.linalg.inv(ibm[k]) for k, n in enumerate(names)}
    hand = np.mean([bind["wrist.R"][:3, 3]] + [bind["finger%d-1.R" % k][:3, 3] for k in (2, 3, 4, 5)], 0)

    c = P.mean(0)
    axis = np.linalg.svd(P - c, full_matrices=False)[2][0]
    axis = axis if axis[1] > 0 else -axis
    s = (P - c) @ axis
    s_hand = (hand - c) @ axis
    label = components(P, F)
    # the hole under the hand: the widest empty stretch of the axis below the grip
    low = np.sort(s[s < s_hand])
    k = int(np.argmax(np.diff(low)))
    gap_lo, gap_hi = low[k], low[k + 1]
    pieces = {}
    for i in range(label.max() + 1):
        sel = label == i
        q = P[sel] - c
        off = q - np.outer(q @ axis, axis)
        line = np.median(off, 0)
        pieces[i] = {"sel": sel, "lo": s[sel].min(), "hi": s[sel].max(), "line": line,
                     "radius": np.linalg.norm(off - line, axis=1).max()}
    butt = [i for i, p in pieces.items() if p["hi"] <= gap_lo + 1e-6]
    upper = [i for i in pieces if i not in butt]
    shafts = [i for i in upper if pieces[i]["radius"] < THIN]
    template = max(shafts, key=lambda i: pieces[i]["hi"] - pieces[i]["lo"])
    lowest_shaft = min(shafts, key=lambda i: pieces[i]["lo"])

    move = np.zeros(len(P))
    for i in butt:
        move[pieces[i]["sel"]] = -below
    for i in upper:
        move[pieces[i]["sel"]] = above
    out_P = P + np.outer(move, axis)

    # the new shaft: from the top of the butt cap to the foot of the shaft under the pennant
    start = gap_lo - below
    end = pieces[lowest_shaft]["lo"] + above
    line_lo = np.mean([pieces[i]["line"] for i in butt], 0)
    line_hi = pieces[lowest_shaft]["line"]
    # a plain round shaft (tiling the model's own short pieces left a joint every 22 cm): SIDES sides,
    # the radius of the bare pieces, a ring every RING m, all UVs inside one wood-coloured triangle of the
    # pieces' own texture, so the shaft is the same wood as the rest of the lance
    radius = float(np.median([np.median(np.linalg.norm((P[pieces[i]["sel"]] - c) - np.outer((P[pieces[i]["sel"]] - c) @ axis, axis)
                                                       - pieces[i]["line"], axis=1)) for i in shafts]))
    start -= 0.01
    end += 0.01
    rings = max(2, int(np.ceil((end - start) / RING)) + 1)
    side = np.cross(axis, [0.0, 0.0, 1.0] if abs(axis[2]) < 0.9 else [1.0, 0.0, 0.0])
    side /= np.linalg.norm(side)
    other = np.cross(axis, side)
    tri = wood_triangle(gl, prim, att, F, pieces[template]["sel"])
    cyl_P, cyl_N, cyl_UV = [], [], []
    for j in range(rings):
        a = start + (end - start) * j / (rings - 1)
        w = (a - start) / max(end - start, 1e-9)
        centre = c + np.outer([a], axis)[0] + line_lo * (1 - w) + line_hi * w
        for k in range(SIDES):
            ang = 2 * np.pi * k / SIDES
            n = np.cos(ang) * side + np.sin(ang) * other
            cyl_P.append(centre + radius * n)
            cyl_N.append(n)
            b0 = 0.2 + 0.6 * ((k * 0.618) % 1.0)
            b1 = (1.0 - b0) * (0.25 + 0.5 * ((j * 0.382) % 1.0))
            cyl_UV.append(tri[0] * b0 + tri[1] * b1 + tri[2] * (1.0 - b0 - b1))
    # the model's own winding: a shaft face's normal (by its corners) against its vertices' normals
    tf = F[np.all(pieces[template]["sel"][F], axis=1)][0]
    face_n = np.cross(P[tf[1]] - P[tf[0]], P[tf[2]] - P[tf[0]])
    WINDING = 1 if face_n @ att["NORMAL"][tf].astype(float).mean(0) > 0 else -1
    cyl_F = []
    for j in range(rings - 1):
        for k in range(SIDES):
            a0, a1 = j * SIDES + k, j * SIDES + (k + 1) % SIDES
            b0, b1 = a0 + SIDES, a1 + SIDES
            cyl_F += [[a0, a1, b1], [a0, b1, b0]]
    cyl_F = np.array(cyl_F, np.int64)
    Pc, Nc = np.array(cyl_P), np.array(cyl_N)
    turn = np.einsum("ij,ij->i", np.cross(Pc[cyl_F[:, 1]] - Pc[cyl_F[:, 0]], Pc[cyl_F[:, 2]] - Pc[cyl_F[:, 0]]), Nc[cyl_F].mean(1))
    assert (turn > 0).all() or (turn < 0).all()
    if (turn[0] > 0) != (WINDING > 0):
        cyl_F = cyl_F[:, ::-1]
    base = len(P)
    new_P = [out_P, np.array(cyl_P)]
    new_F = [F, cyl_F + base]
    one = np.where(pieces[template]["sel"])[0][0]
    new_att = {}
    for key, v in att.items():
        if key == "POSITION":
            continue
        if key == "NORMAL":
            extra = np.array(cyl_N)
        elif key == "TEXCOORD_0":
            extra = np.array(cyl_UV)
        else:
            extra = np.repeat(v[one:one + 1], len(cyl_P), axis=0)
        new_att[key] = [v, extra.astype(v.dtype)]
    out = np.concatenate(new_P).astype(np.float32)
    faces = np.concatenate(new_F).astype(np.uint32).ravel()
    attrs = {"POSITION": out}
    for key, parts in new_att.items():
        attrs[key] = np.concatenate(parts).astype(att[key].dtype)
    s_out = (out - c) @ axis
    print("%s: lance %.2f m -> %.2f m (grip %.2f m above the butt, %.2f m under the tip); shaft hole %.2f..%.2f "
          "under the grip; new shaft %.2f m, radius %.1f cm, %d rings; %d -> %d vertices" % (
              os.path.basename(path), s.max() - s.min(), s_out.max() - s_out.min(), s_hand - s_out.min(),
              s_out.max() - s_hand, gap_lo, gap_hi, end - start, radius * 100, rings, len(P), len(out)))
    if not write:
        return
    blob = bytearray(gl.blob)

    def add(arr, kind, comp, target, minmax=False):
        arr = np.ascontiguousarray(arr)
        while len(blob) % 4:
            blob.append(0)
        g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": arr.nbytes, "target": target})
        blob.extend(arr.tobytes())
        acc = {"bufferView": len(g["bufferViews"]) - 1, "componentType": comp, "count": int(arr.shape[0]), "type": kind}
        if minmax:
            acc["min"] = arr.min(0).tolist(); acc["max"] = arr.max(0).tolist()
        g["accessors"].append(acc)
        return len(g["accessors"]) - 1

    kinds = {"POSITION": ("VEC3", 5126), "NORMAL": ("VEC3", 5126), "TEXCOORD_0": ("VEC2", 5126),
             "JOINTS_0": ("VEC4", 5123), "WEIGHTS_0": ("VEC4", 5126)}
    for key in prim["attributes"]:
        kind, comp = kinds[key]
        old = g["accessors"][prim["attributes"][key]]
        assert old["componentType"] == comp and old["type"] == kind and not old.get("normalized"), key
        data = attrs[key].astype({5126: "<f4", 5123: "<u2"}[comp])
        prim["attributes"][key] = add(data, kind, comp, 34962, minmax=(key == "POSITION"))
    prim["indices"] = add(faces.astype("<u4"), "SCALAR", 5125, 34963)
    mesh.setdefault("extras", {})["lance"] = {"below": below, "above": above}
    g["buffers"][0]["byteLength"] = len(blob)
    open(path, "w").write(json.dumps(g, separators=(",", ":"), ensure_ascii=False))
    open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


if __name__ == "__main__":
    args = sys.argv[1:]
    def opt(flag, default):
        return float(args[args.index(flag) + 1]) if flag in args else default
    for model in [a for a in args if a.endswith(".gltf")]:
        rebuild(model, opt("--below", 0.4), opt("--above", 0.75), "--write" in args)
