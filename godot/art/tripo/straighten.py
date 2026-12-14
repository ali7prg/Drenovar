"""A straight blade for the swordsman (numpy only, rewrites the Sword mesh of ENG-02 in place).

Build 1029, owner: «меч … как будто он у него изогнут. Он должен быть прямым». The Tripo sword's blade
is leaf-shaped and lopsided (one edge straight, the other swept, the middle wandering up to a few cm off
the hilt's line), so wherever the stage shows its flat it reads as a bent sabre. Moving its vertices
cannot fix an outline like that, so the blade is made anew, on the weapon's own bone in the bind pose
(every clip carries the same sword):

* the hilt stays as modelled (grip, guard, pommel: where the hand holds it); its line is the grip's own
  axis (through the middles of the grip's two ends);
* the old blade's faces (beyond the guard) go; the new one starts 1 cm inside the guard and runs on the
  hilt's line for the old blade's length: a diamond section (two edges, two ridges) as broad as the old
  blade typically was, both edges tapering evenly, the last 15 % narrowing to the point; the edges lie
  across the same way as the old blade's (along the guard);
* its UVs sit inside one steel-coloured triangle of the old blade's texture (a plain steel blade, the
  same tone), faces flat-shaded so the ridges read.

The rebuilt primitive's data is appended to the .bin; the old accessors stay unused.

    python3 straighten.py <ENG-02-lod1.gltf> [<ENG-02-lod2.gltf>] [--width 0.056] [--write]

(--width: the blade's breadth at the guard in metres, the same for both LODs; without it, measured on each
model — the decimated LOD2 blade measures narrower than it looks.)
"""
import json
import os
import sys

import numpy as np

from gltfio import Gltf
from lance import components, wood_triangle

RINGS = 9


def rebuild(path, write, width_m=None):
    gl = Gltf(path)
    g = gl.g
    node = [n for n in g["nodes"] if n.get("name") == "Sword"][0]
    mesh = g["meshes"][node["mesh"]]
    prim = mesh["primitives"][0]
    if mesh.get("extras", {}).get("blade"):
        raise SystemExit("%s: the blade was rebuilt already" % path)
    att = {k: np.array(gl.acc(v)) for k, v in prim["attributes"].items()}
    F = np.array(gl.acc(prim["indices"])).reshape(-1, 3).astype(np.int64)
    P = att["POSITION"].astype(float)
    c = P.mean(0)
    axis = np.linalg.svd(P - c, full_matrices=False)[2][0]
    s = (P - c) @ axis
    # the guard: the widest stretch across the axis; the blade is the longer side of it (made +s here)
    probe = np.linspace(s.min(), s.max(), 61)
    width = []
    for lo, hi in zip(probe[:-1], probe[1:]):
        sel = (s >= lo) & (s < hi)
        q = P[sel] - c
        off = q - np.outer(q @ axis, axis)
        width.append(np.linalg.norm(off - off.mean(0), axis=1).max() if sel.sum() >= 3 else 0.0)
    k = int(np.argmax(width))
    if probe[k] - s.min() > s.max() - probe[k + 1]:
        axis, s = -axis, -s
        probe = -probe[::-1]
        width = width[::-1]
        k = len(width) - 1 - k
    guard_hi = probe[k + 1]
    while k + 1 < len(width) and width[k + 1] > 0.5 * width[k]:   # the far face of the guard
        k += 1
        guard_hi = probe[k + 1]
    tip_s = s.max()
    blade_len = tip_s - guard_hi
    # the hilt's line: the axis of the grip (the largest piece wholly on the hilt side), through the
    # middles of its two ends (the pommel's rivets and the lopsided blade would pull a bounding box off it)
    label = components(P, F)
    hilt_pieces = [i for i in range(label.max() + 1) if s[label == i].max() < guard_hi]
    grip = max(hilt_pieces, key=lambda i: int((label == i).sum()))
    gs = s[label == grip]
    gP = P[label == grip]
    lo_end = gP[gs < gs.min() + 0.12 * (gs.max() - gs.min())]
    hi_end = gP[gs > gs.max() - 0.12 * (gs.max() - gs.min())]
    pommel_c = (lo_end.min(0) + lo_end.max(0)) / 2
    root_c = (hi_end.min(0) + hi_end.max(0)) / 2
    line = root_c - pommel_c
    line /= np.linalg.norm(line)
    near = P[(s > guard_hi + 0.02 * blade_len) & (s < guard_hi + 0.25 * blade_len)]
    # the old blade's width direction, width and thickness near the guard
    rel = near - root_c
    perp = rel - np.outer(rel @ line, line)
    wd = np.linalg.svd(perp, full_matrices=False)[2][0]
    td = np.cross(line, wd)
    # width: the old blade's typical breadth over its first 60 % (it is leaf-shaped, so the root alone is
    # too narrow); thickness at the ridge: 12 % of the width (the old one wanders through it, so its own
    # measure is no use)
    whole = P[(s > guard_hi) & (s < guard_hi + 0.6 * blade_len)] - root_c
    across = np.abs(whole @ wd)
    sw = s[(s > guard_hi) & (s < guard_hi + 0.6 * blade_len)]
    bins = np.linspace(sw.min(), sw.max(), 8)
    breadth = [across[(sw >= lo) & (sw < hi)].max() for lo, hi in zip(bins[:-1], bins[1:]) if ((sw >= lo) & (sw < hi)).any()]
    half_w = float(np.median(breadth)) if width_m is None else width_m / 2
    half_t = 0.12 * half_w
    # the new blade, from 1 cm inside the guard to as far as the old point reached
    base = pommel_c + line * ((c + axis * guard_hi - pommel_c) @ line - 0.01)
    length = float((c + axis * tip_s - base) @ line)
    corners = []
    for j in range(RINGS):
        u = j / (RINGS - 1)
        taper = (1.0 - 0.45 * u / 0.85) if u <= 0.85 else (0.55 * (1.0 - u) / 0.15)
        centre = base + line * (length * u)
        hw, ht = half_w * taper, half_t * (1.0 - 0.6 * u)
        corners.append([centre + wd * hw, centre + td * ht, centre - wd * hw, centre - td * ht])
    corners = np.array(corners)                     # (rings, 4, 3): edge, ridge, edge, ridge
    tri = wood_triangle(gl, prim, att, F, s > guard_hi + 0.1 * blade_len)
    new_P, new_N, new_UV, new_F = [], [], [], []
    for face in range(4):
        a, b = face, (face + 1) % 4
        normal = np.cross(corners[1, b] - corners[1, a], line)
        if normal @ ((corners[1, a] + corners[1, b]) / 2 - (base + line * (length / (RINGS - 1)))) < 0:
            normal = -normal
        normal /= np.linalg.norm(normal)
        first = len(new_P)
        for j in range(RINGS):
            for corner in (a, b):
                new_P.append(corners[j, corner])
                new_N.append(normal)
                b0 = 0.2 + 0.6 * ((j * 0.618 + corner * 0.31) % 1.0)
                b1 = (1.0 - b0) * (0.3 + 0.4 * ((j * 0.382 + face * 0.17) % 1.0))
                new_UV.append(tri[0] * b0 + tri[1] * b1 + tri[2] * (1.0 - b0 - b1))
        for j in range(RINGS - 1):
            p0, p1, q0, q1 = first + 2 * j, first + 2 * j + 1, first + 2 * j + 2, first + 2 * j + 3
            new_F += [[p0, p1, q1], [p0, q1, q0]]
    new_P, new_N, new_F = np.array(new_P), np.array(new_N), np.array(new_F, np.int64)
    # the model's own winding (a face's corner order against its vertex normals)
    f0 = F[0]
    own = np.cross(P[f0[1]] - P[f0[0]], P[f0[2]] - P[f0[0]]) @ att["NORMAL"][f0].astype(float).mean(0)
    area = np.cross(new_P[new_F[:, 1]] - new_P[new_F[:, 0]], new_P[new_F[:, 2]] - new_P[new_F[:, 0]])
    live = np.linalg.norm(area, axis=1) > 1e-12                    # the point's faces of zero size go
    new_F, area = new_F[live], area[live]
    turn = np.einsum("ij,ij->i", area, new_N[new_F[:, 0]])
    new_F = np.where(((turn > 0) == (own > 0))[:, None], new_F, new_F[:, ::-1])
    # drop the old blade (faces wholly beyond the guard) and append the new one
    keep_f = ~np.all(s[F] > guard_hi + 0.005, axis=1)
    used = np.unique(F[keep_f])
    remap = -np.ones(len(P), np.int64)
    remap[used] = np.arange(len(used))
    old_F = remap[F[keep_f]]
    one = int(np.where(s > guard_hi)[0][0])
    attrs = {}
    for key, v in att.items():
        if key == "POSITION":
            extra = new_P
        elif key == "NORMAL":
            extra = new_N
        elif key == "TEXCOORD_0":
            extra = np.array(new_UV)
        else:
            extra = np.repeat(v[one:one + 1], len(new_P), axis=0)
        attrs[key] = np.concatenate([v[used], extra.astype(v.dtype)])
    faces = np.concatenate([old_F, new_F + len(used)]).astype(np.uint32).ravel()
    old_tip = P[np.argmax(s)]
    new_tip = base + line * length
    print("%s: old blade %.2f m (%d faces) -> straight blade %.2f m on the hilt's line, %.1f cm wide, %.1f mm "
          "thick at the guard; the point moved %.1f cm; %d -> %d vertices" % (
              os.path.basename(path), blade_len, int((~keep_f).sum()), length, half_w * 200, half_t * 2000,
              np.linalg.norm(new_tip - old_tip) * 100, len(P), len(attrs["POSITION"])))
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

    kinds = {"POSITION": ("VEC3", 5126, "<f4"), "NORMAL": ("VEC3", 5126, "<f4"), "TEXCOORD_0": ("VEC2", 5126, "<f4"),
             "JOINTS_0": ("VEC4", 5123, "<u2"), "WEIGHTS_0": ("VEC4", 5126, "<f4")}
    for key in prim["attributes"]:
        kind, comp, dt = kinds[key]
        old = g["accessors"][prim["attributes"][key]]
        assert old["componentType"] == comp and old["type"] == kind and not old.get("normalized"), key
        prim["attributes"][key] = add(attrs[key].astype(dt), kind, comp, 34962, minmax=(key == "POSITION"))
    prim["indices"] = add(faces.astype("<u4"), "SCALAR", 5125, 34963)
    mesh.setdefault("extras", {})["blade"] = {"length": round(length, 3)}
    g["buffers"][0]["byteLength"] = len(blob)
    open(path, "w").write(json.dumps(g, separators=(",", ":"), ensure_ascii=False))
    open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


if __name__ == "__main__":
    args = sys.argv[1:]
    width = float(args[args.index("--width") + 1]) if "--width" in args else None
    for model in [a for a in args if a.endswith(".gltf")]:
        rebuild(model, "--write" in args, width)
