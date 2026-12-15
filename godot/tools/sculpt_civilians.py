"""From godot/project run python ../tools/sculpt_civilians.py ORIGINAL_DIRECTORY.
Use the six unmodified GLBs from desktop-v0.6.0-b1035-pc1 as input. Requires NumPy and SciPy.
The original animation buffers, body UVs, drape morphs and distance meshes are preserved.
"""

import numpy as np
import json, struct, sys


def read(p):
    global d, b
    f = open(p, "rb")
    f.seek(12)
    n = struct.unpack("<I", f.read(4))[0]
    f.read(4)
    d = json.loads(f.read(n))
    f.read(8)
    b = bytearray(f.read())


def arr(i):
    a = d["accessors"][i]
    v = d["bufferViews"][a["bufferView"]]
    return (
        np.frombuffer(
            b,
            {5126: "<f4", 5123: "<u2", 5121: "u1", 5125: "<u4"}[a["componentType"]],
            offset=v.get("byteOffset", 0) + a.get("byteOffset", 0),
            count=a["count"]
            * dict(SCALAR=1, VEC3=3, VEC2=2, VEC4=4, MAT4=16)[a["type"]],
        )
        .reshape(a["count"], -1)
        .copy()
    )


from math import sin, cos, pi, exp
from pathlib import Path


def add(a, t, kind=5126):
    a = np.array(a, dtype={5126: "<f4", 5123: "<u2"}[kind]).reshape(
        -1, dict(SCALAR=1, VEC3=3, VEC2=2, VEC4=4)[t]
    )
    b.extend(bytes(-len(b) % 4))
    d["bufferViews"].append(dict(buffer=0, byteOffset=len(b), byteLength=a.nbytes))
    b.extend(a.tobytes())
    d["accessors"].append(
        dict(
            bufferView=len(d["bufferViews"]) - 1,
            componentType=kind,
            type=t,
            count=len(a),
            min=a.min(0).tolist(),
            max=a.max(0).tolist(),
        )
    )
    return len(d["accessors"]) - 1


def rgb(s):
    return np.array(list(bytes.fromhex(s)), float) / 255


def surface(fn, n=10, m=6):
    if level == 1:
        n = max(4, n // 2)
        m = m if m == 12 else max(3, m // 2)
    start = len(V)
    for j in range(m + 1):
        for i in range(n):
            pos, col = fn(2 * pi * i / n, j / m)
            V.append(pos)
            C.append(np.clip(col, 0, 1))
            if j:
                a = start + (j - 1) * n + i
                c = start + (j - 1) * n + (i + 1) % n
                F.extend([a, c, a + n, c, c + n, a + n])


def oval(center, r, color, tilt=0, n=10, m=6):
    def fn(a, t):
        x, y, z = np.array(r) * [
            sin(a) * sin(t * pi),
            -cos(t * pi),
            cos(a) * sin(t * pi),
        ]
        return np.array(center) + [
            x * cos(tilt) - y * sin(tilt),
            y * cos(tilt) + x * sin(tilt),
            z,
        ], color * (0.72 + 0.36 * t + 0.08 * cos(a))

    surface(fn, n, m)


# The eight portraits share horizontal features but have different hairlines and jaw lengths.
# Atlas landmarks in pixels: centre x, crown, eyes, nose base, lips, chin, half eye spacing.
marks = [
    (231, 12, 203, 275, 316, 399, 53),
    (667, 14, 204, 277, 318, 389, 53),
    (1110, 11, 188, 257, 300, 405, 54),
    (1560, 12, 190, 253, 297, 414, 55),
    (236, 454, 626, 700, 746, 849, 54),
    (666, 453, 630, 704, 747, 820, 54),
    (1108, 460, 648, 713, 755, 823, 52),
    (1564, 456, 637, 703, 752, 828, 55),
]


def project(k, x, y, back, a):
    cx, top, eye, nose, mouth, chin, half = marks[k]
    if back:
        # Occiput and side locks sample the hair (or hood), away from facial landmarks.
        if k == 5:
            u, v = 491 + 14 * sin(a * 4), 675 + 0.64 * (y - 55)
        elif k == 4:
            u, v = 201 + 92 * sin(a * 2), 493 + 0.22 * (y - 60)
        else:
            u, v = cx + 87 * sin(a * 2), top + 43 - 0.23 * (y - 60)
    else:
        v = np.interp(y, [-54, -5, 20, 57, 177], [chin, mouth, nose, eye, top])
        u = cx + x * half / 32
        if y > 118:
            u = cx + (u - cx) * (0.98 - 0.18 * (y - 118) / 59)
    return [u / 1774, v / 887]


def sculpt():
    # Horizontal skull sections, with an independent forward jaw and occipital volume.
    # The shared rest origin is at the upper neck. All dimensions below are mm.
    profile = [
        (-54, 1, 2, 56),
        (-48, 29, 36, 43),
        (-39, 45, 51, 33),
        (-20, 60, 70, 17),
        (0, 68, 83, 5),
        (26, 73, 96, -6),
        (43, 77, 102, -11),
        (60, 77, 105, -13),
        (78, 79, 108, -13),
        (105, 82, 108, -14),
        (125, 81, 102, -14),
        (145, 72, 91, -13),
        (161, 55, 70, -12),
        (172, 32, 42, -10),
        (177, 1, 1, -8),
    ]
    alt = {0: 7, 1: 6}.get(idx, idx)
    count = [36, 20, 10][level]
    heights = [
        [
            -54,
            -48,
            -39,
            -29,
            -20,
            -13,
            -7,
            -3,
            1,
            6,
            11,
            16,
            20,
            24,
            29,
            35,
            42,
            49,
            56,
            63,
            69,
            74,
            80,
            88,
            99,
            109,
            118,
            128,
            138,
            148,
            157,
            165,
            172,
            177,
        ],
        [
            -54,
            -46,
            -34,
            -20,
            -7,
            0,
            11,
            20,
            26,
            36,
            47,
            56,
            65,
            75,
            90,
            106,
            124,
            143,
            158,
            171,
            177,
        ],
        [-54, -35, -8, 22, 45, 72, 108, 142, 166, 177],
    ][level]
    rows = np.array(profile)
    for back in [False, True]:
        start = len(V)
        for j, h in enumerate(heights):
            w, r, z0 = [np.interp(h, rows[:, 0], rows[:, i]) for i in (1, 2, 3)]
            for i in range(count + 1):
                a = pi * (i / count - 0.5) + (pi if back else 0)
                x = w * sin(a)
                z = z0 + r * cos(a)
                if not back:
                    # Orbital rim, recessed sockets, cheekbones and the nasal bridge/tip.
                    def g(cx, cy, sx, sy):
                        return exp(-(((abs(x) - cx) / sx) ** 2) - ((h - cy) / sy) ** 2)

                    dz = (
                        6 * g(32, 74, 27, 10)
                        - 7 * g(32, 56, 19, 10)
                        + 7 * g(42, 36, 18, 14)
                    )
                    dz += (
                        14 * g(0, 44, 10, 26)
                        + 23 * g(0, 25, 12, 10)
                        + 8 * g(12, 21, 7, 6)
                    )
                    dz += (
                        5 * g(0, -3, 26, 5)
                        + 4 * g(0, -11, 17, 5)
                        + 6 * g(0, -32, 22, 11)
                    )
                    z += dz * cos(a)
                if h > 88 or (back and h > 12):
                    relief = (
                        sin(a * 13 + h * 0.04 + idx) + 0.7 * cos(a * 19 - h * 0.07)
                    ) * min(1, (h - 88) / 35 if h > 88 else 1)
                    x += relief * sin(a) * 1.5
                    z += relief * cos(a) * 1.5
                V.append([x, h, z])
                C.append([1, 1, 1])
                uv.append(project(idx, x, h, back, a))
                uv2.append(project(alt, x, h, back, a))
                if i and j:
                    t = len(V) - 1
                    F.extend(
                        [t - count - 2, t - count - 1, t - 1, t - count - 1, t, t - 1]
                    )
    # Rear volume of long hair, tied bun and hood.
    if idx in (1, 2, 5):
        start = len(V)
        if idx == 1:
            oval((0, 89, -108), (42, 43, 37), np.ones(3))
        elif idx == 2:
            oval((0, 12, -71), (85, 89, 57), np.ones(3))
        else:
            oval((0, 22, -68), (99, 131, 71), np.ones(3))
        for x, h, z in V[start:]:
            uv.append(project(idx, x, h, True, x * 0.018))
            uv2.append(project(alt, x, h, True, x * 0.018))
    # Distinct ear, tragus and helix silhouettes on the sides of the head.
    if level < 2:
        for side in (-1, 1):
            start = len(V)
            oval((side * 74, 31, -5), (12, 25, 14), np.ones(3), -0.14 * side)
            for x, h, z in V[start:]:
                uv.append(project(idx, side * (72 + z * 0.29), h, False, 0))
                uv2.append(project(alt, side * (72 + z * 0.29), h, False, 0))
    # Sideburns soften the transition between the face and the back of the skull.
    if idx not in (4, 5):
        for side in (-1, 1):
            for i in range(3 if level == 0 else 1):
                start = len(V)
                oval(
                    (side * (74 + i * 2), 78 + i * 6, 2 - i * 17),
                    (9, 40 + i * 6, 17),
                    np.ones(3),
                    0.08 * side,
                )
                for x, h, z in V[start:]:
                    uv.append(project(idx, x, h, True, z * 0.02))
                    uv2.append(project(alt, x, h, True, z * 0.02))
    oval((0, -49, -12), (54, 77, 59), rgb("a47155"))
    cloth = rgb(["544636", "824633", "514739", "82422c", "674129", "44462b"][idx])
    for y, r, color in [
        (-95, 113, cloth * 0.7),
        (-84, 105, cloth),
        (-77, 98, cloth * 0.88),
        (-71, 89, cloth * 1.18),
    ]:
        oval((0, y, -9), (r, 14, r * 0.96), color, 0.06)


for idx, role in enumerate(
    ["quarry_worker", "courier", "ferryman", "miller", "cooper", "herbalist"]
):
    name = "lf_civilian_" + role
    read(Path(sys.argv[1]) / (name + ".glb"))
    assert not any(m["name"].endswith("_portrait") for m in d["materials"])
    s = d["skins"][0]
    names = [d["nodes"][i]["name"] for i in s["joints"]]
    head = names.index("Head")
    neck = names.index("Neck")
    y = float(np.linalg.inv(arr(s["inverseBindMatrices"])[head].reshape(4, 4))[3, 1])
    d["materials"].append(dict(name=name + "_portrait", doubleSided=True))
    for level, mesh in enumerate(d["meshes"][:2]):
        p = mesh["primitives"][0]
        a = p["attributes"]
        v = arr(a["POSITION"])
        # The quarry tunic's original "skirt" extended up to the shoulders.
        # Transfer those vertices to the same limb/spine controls as the skin
        # directly underneath. Preserve skirt motion below the belt.
        if idx == 0:
            from scipy.spatial import cKDTree

            joint = arr(a["JOINTS_0"])
            weight = arr(a["WEIGHTS_0"])
            skirt = np.isin(
                joint, [i for i, n in enumerate(names) if n.startswith("Skirt")]
            )
            cloth = (weight * skirt).sum(1) > 0.1
            body = np.isin(
                joint,
                [
                    i
                    for i, n in enumerate(names)
                    if n
                    in (
                        "Hips",
                        "Spine",
                        "Chest",
                        "UpperChest",
                        "LeftUpperArm",
                        "RightUpperArm",
                        "LeftLowerArm",
                        "RightLowerArm",
                        "LeftHand",
                        "RightHand",
                    )
                ],
            )
            good = (weight * body).sum(1) > 0.8
            allowed = np.flatnonzero(good & ~cloth & (v[:, 1] > 0.80))
            match = cKDTree(v[allowed])
            affected = np.flatnonzero(
                cloth & ((v[:, 1] > 0.96) | (abs(v[:, 0]) > 0.245))
            )
            distance, ids = match.query(v[affected], k=6)
            for i, near, dist in zip(affected, allowed[ids], distance):
                amount = (
                    min(1.0, max(0.0, (v[i, 1] - 0.96) / 0.075))
                    if abs(v[i, 0]) < 0.245
                    else 1.0
                )
                blend = np.bincount(
                    joint[near].flatten(),
                    (weight[near] / (0.001 + dist[:, None]) ** 2).flatten(),
                    minlength=len(names),
                )
                blend *= amount / blend.sum()
                np.add.at(blend, joint[i], weight[i] * (1 - amount))
                joint[i] = np.argsort(-blend)[:4]
                weight[i] = blend[joint[i]] / blend[joint[i]].sum()
            a["JOINTS_0"] = add(joint, "VEC4", 5123)
            a["WEIGHTS_0"] = add(weight, "VEC4")
        tri = arr(p["indices"]).reshape(-1, 3)
        # Reweight complete garment panels (including seam duplicates), not
        # individual triangles. Fade from the belt to the authored swing at the hem.
        from scipy.sparse import coo_matrix
        from scipy.sparse.csgraph import connected_components

        joint, weight = arr(a["JOINTS_0"]), arr(a["WEIGHTS_0"])
        points, inverse = np.unique(v.round(5), axis=0, return_inverse=True)
        inverse = inverse.flatten()
        faces = inverse[tri]
        graph = coo_matrix(
            (np.ones(faces.size), (faces.flatten(), np.roll(faces, 1, 1).flatten())),
            shape=(len(points), len(points)),
        )
        _, labels = connected_components(graph, directed=False)
        labels = labels[inverse]
        controls = [i for i, n in enumerate(names) if n.startswith("Skirt")]
        garment = (weight * np.isin(joint, controls)).sum(1)
        for panel in np.unique(labels[garment > 0.25]):
            mask = (labels == panel) & (v[:, 1] < 0.99)
            if not mask.any():
                continue
            x, height, z = v[mask].T
            amount = np.clip((0.99 - height) / 0.29, 0, 1)
            amount *= [0.13, 0.28, 0.91, 0.75, 0.93, 0.90][idx]
            # Follow the leading thigh across the apron and let the back trail.
            front = np.clip(0.52 + z * 3.6, 0, 1)
            side = np.clip(1 - abs(z) * 5, 0, 1) * np.clip((abs(x) - 0.06) * 6, 0, 1)
            side_bone = np.where(
                x >= 0, names.index("SkirtLeft"), names.index("SkirtRight")
            )
            joint[mask] = np.column_stack(
                [
                    np.full(len(x), names.index("Hips")),
                    np.full(len(x), names.index("SkirtFront1")),
                    np.full(len(x), names.index("SkirtBack1")),
                    side_bone,
                ]
            )
            weight[mask] = np.column_stack(
                [
                    1 - amount,
                    amount * (1 - side) * front,
                    amount * (1 - side) * (1 - front),
                    amount * side,
                ]
            )
        a["JOINTS_0"] = add(joint, "VEC4", 5123)
        a["WEIGHTS_0"] = add(weight, "VEC4")
        centres = v[tri].mean(axis=1)
        tri = tri[
            centres[:, 1] < y - 0.056 + np.clip(abs(centres[:, 0]) - 0.075, 0, 0.04)
        ]
        # Tuck the cut edges into the new neck so rotating the head cannot
        # expose the old silhouette as spikes above the collar.
        edge = np.clip((v[:, 1] - y + 0.111) / 0.048, 0, 1)
        edge *= np.clip((0.185 - np.abs(v[:, 0])) / 0.060, 0, 1)
        radius = np.linalg.norm(v[:, [0, 2]] + [0, 0.012], axis=1)
        shrink = np.minimum(1, 0.038 / np.maximum(0.001, radius))
        scale = 1 - edge * (1 - shrink)
        v[:, 0] *= scale
        v[:, 2] = (v[:, 2] + 0.012) * scale - 0.012
        v[:, 1] = np.minimum(v[:, 1], y - 0.068 + (1 - edge) * 0.12)
        a["POSITION"] = add(v, "VEC3")
        p["indices"] = add(tri, "SCALAR", 5123)
        V = []
        C = []
        F = []
        uv = []
        uv2 = []
        sculpt()
        pts = np.array(V) * [0.00108 if idx != 1 else 0.00103, 0.00105, 0.00106] + [
            0,
            y - 0.004,
            0.003,
        ]
        wt = np.clip((pts[:, 1] - y + 0.069) / 0.045, 0, 1)
        zero = np.zeros(len(V))
        joints = [[head, neck, 0, 0]] * len(V)
        weights = np.stack([wt, 1 - wt, zero, zero], axis=1).tolist()
        # Bridge the open sleeve ends to the hands, following wrist flexion.
        for side in ["Left", "Right"]:
            hand = names.index(side + "Hand")
            arm = names.index(side + "LowerArm")
            pivot = np.linalg.inv(arr(s["inverseBindMatrices"])[hand].reshape(4, 4))[
                3, :3
            ]
            start = len(V)
            for h, width, r, col in [
                (13, 33, 46, "553426"),
                (-11, 10, 48, "975a32"),
                (34, 9, 49, "a96c38"),
                (27, 5, 50, "e1b764"),
            ]:
                oval((0, h, 0), (r * 0.84, width, r), rgb(col), n=12, m=4)
            oval((0, -39, 0), (29, 55, 41), rgb("ba805e"))
            for i in range(start, len(V)):
                V[i] = np.array(V[i]) * 0.001 + pivot
                joints.append([hand, arm, 0, 0])
                blend = np.clip((V[i][1] - pivot[1] + 0.035) / 0.07, 0, 1)
                weights.append([1 - blend, blend, 0, 0])
        pts = np.vstack([pts, V[len(pts) :]])
        f = np.array(F).reshape(-1, 3)
        q = pts[f]
        normals = np.zeros_like(pts)
        cross = np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0])
        for i in range(3):
            np.add.at(normals, f[:, i], cross)
        norms = np.linalg.norm(normals, axis=1)
        normals[norms < 1e-10] = [0, 1, 0]
        normals /= np.linalg.norm(normals, axis=1)[:, None]
        attr = dict(
            TEXCOORD_0=add(uv + [[0, 0]] * (len(pts) - len(uv)), "VEC2"),
            TEXCOORD_1=add(uv2 + [[0, 0]] * (len(pts) - len(uv2)), "VEC2"),
            POSITION=add(pts, "VEC3"),
            NORMAL=add(normals, "VEC3"),
            COLOR_0=add(C, "VEC3"),
            JOINTS_0=add(joints, "VEC4", 5123),
            WEIGHTS_0=add(weights, "VEC4"),
        )
        extra = dict(
            attributes=attr,
            indices=add(F, "SCALAR", 5123),
            material=len(d["materials"]) - 1,
        )
        if p.get("targets"):
            extra["targets"] = [dict(POSITION=add(np.zeros_like(pts), "VEC3"))]
        mesh["primitives"] = [p, extra]
        print(name, level, len(f))
    b.extend(bytes(-len(b) % 4))
    d["buffers"][0]["byteLength"] = len(b)
    j = json.dumps(d, separators=(",", ":")).encode()
    j += b" " * (-len(j) % 4)
    Path("assets/forest_rescue/humans/" + name + ".glb").write_bytes(
        struct.pack("<4sIII4s", b"glTF", 2, 28 + len(j) + len(b), len(j), b"JSON")
        + j
        + struct.pack("<I4s", len(b), b"BIN\0")
        + b
    )

    meta = Path("assets/forest_rescue/humans/" + name + ".meta.json")
    info = json.loads(meta.read_text())
    info["generation"] = "v3 skinned portrait and wrist geometry on painted v2 body"
    info["originalBodyBudget"] = info.pop("budget", info.get("originalBodyBudget"))
    for level, mesh in enumerate(d["meshes"][:2]):
        info["tris"]["LOD" + str(level)] = sum(
            d["accessors"][p["indices"]]["count"] // 3 for p in mesh["primitives"]
        )
    meta.write_text(json.dumps(info, indent=2, ensure_ascii=False) + "\n")
