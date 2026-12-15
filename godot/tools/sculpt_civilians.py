"""From godot/project run python ../tools/sculpt_civilians.py ORIGINAL_DIRECTORY.
Use the six unmodified GLBs from desktop-v0.6.0-b1035-pc1 as input. Requires NumPy.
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


def lock(path, w, col):
    def fn(a, t):
        u = t * (len(path) - 1)
        i = min(int(u), len(path) - 2)
        center = np.array(path[i]) * (1 - u + i) + np.array(path[i + 1]) * (u - i)
        r = w * (0.15 + 0.85 * sin(t * pi) ** 0.65)
        return center + [r * sin(a), 0, r * cos(a)], col * (
            0.65 + 0.45 * t + 0.18 * sin(a * 2)
        )

    surface(fn, 7, 6)


def sculpt():
    old = role in ("herbalist", "cooper")
    woman = role in ("herbalist", "courier")
    beard = role in ("cooper", "miller", "ferryman")
    skin = rgb(["c29071", "dba382", "bc8866", "c79373", "d2a384", "c89876"][idx])
    hair = rgb(["573325", "813d21", "452619", "744122", "b0a397", "c7baaa"][idx])
    dark = rgb("331d19")
    # Jaw, cheeks, temples, cranium. All coordinates in mm.
    profile = [
        (-45, 5, 8, 63),
        (-41, 34, 39, 43),
        (-25, 57, 70, 18),
        (0, 72, 92, 2),
        (22, 78, 94, 0),
        (43, 81, 96, -2),
        (58, 82, 95, -4),
        (75, 82, 99, -3),
        (98, 80, 96, -5),
        (121, 76, 86, -8),
        (146, 61, 70, -10),
        (165, 32, 39, -12),
        (170, 1, 1, -12),
    ]

    def face(a, t):
        y, w, r, cz = profile[round(t * 12)]
        x = w * sin(a)
        z = cz + r * cos(a)
        socket = exp(-(((abs(x) - 34) / 24) ** 2) - ((y - 56) / 16) ** 2) * max(
            cos(a), 0
        )
        return [x, y, z - 6 * socket], skin * (
            0.72 + 0.28 * max(0, cos(a)) + 0.12 * t - 0.34 * socket - 0.08 * (y < 0)
        )

    surface(face, 32, 12)
    oval((0, -52, -12), (58, 75, 61), skin * 0.8)
    for s in (-1, 1):
        oval((s * 80, 34, -1), (15, 29, 15), skin)
        oval((s * 85, 36, 10), (8, 17, 6), skin * 0.68)
        if idx == 5:
            oval((s * 86, 8, 8), (5, 8, 5), rgb("ffcc65"))
        # sclera, iris, pupil, catchlight, upper lid and brow
        x = (33 if woman else 34) * s
        oval((x, 55, 78), (16, 6, 8), rgb("ffe3bf"), s * 0.07)
        oval((x, 56, 85), (6.5, 6.6, 2.5), rgb("425851") if idx % 2 else rgb("65402b"))
        oval((x, 56, 87), (3.8, 4.4, 1.6), dark * 0.4)
        oval((x - 2, 58, 89), (1.8, 1.8, 1), rgb("fffbe3"), n=6, m=4)
        oval((x, 61, 83), (18, 2, 4), dark, s * 0.08)
        oval(
            (x, 76, 91),
            (24, 4 if woman else 6, 5),
            hair * 0.68,
            s * (0.07 if idx in (1, 4, 5) else 0.16),
        )
        oval((s * 49, 74, 82), (11, 3, 5), hair * 0.7, -s * 0.34)
        oval((s * 10, 22, 97), (9, 7, 9), skin * 0.91)
        oval((s * 10, 18, 104), (5, 2.4, 3), dark)
    oval((0, 43, 92), (9, 29, 11), skin * 1.04)
    oval((0, 26, 101), (11, 9, 10), skin * 1.04)
    oval((0, -5, 93), (21, 5, 5), rgb("a74e43") if woman else rgb("a15840"))
    oval((0, -4, 98), (21, 1.7, 2), dark)
    if beard:
        oval((0, -29, 53), (69, 40, 49), hair)
        for s in (-1, 1):
            oval((s * 56, -1, 52), (19, 45, 22), hair, -s * 0.35)
            oval((s * 19, 4, 99), (22, 8, 9), hair, -s * 0.3)
            for i in range(4):
                x = s * (i * 13 + 6)
                lock(
                    [
                        (x, -72 + i * 6, 68 - i * 5),
                        (x, -38, 93 - i * 6),
                        (x, -13, 94 - i * 5),
                    ],
                    10,
                    hair * (0.9 + i * 0.06),
                )
    # Layered crown, swept fringe and temple locks
    oval((0, 101, -34), (95, 89, 96), hair)
    oval((0, 136, 6), (88, 53, 87), hair * 1.08)
    for s in (-1, 1):
        oval((s * 72, 97, -9), (23, 53, 66), hair)
        for i in range(4):
            x = s * (70 + i * 5)
            lock(
                [
                    (x, 33 - i * 6, 35 - 23 * i),
                    (x, 86, 54 - 26 * i),
                    (x * 0.92, 132, 44 - 21 * i),
                    (x * 0.45, 179, 14 - 18 * i),
                ],
                13,
                hair * (1 + 0.11 * i),
            )
    for i in range(-5, 6):
        x = i * 14
        lift = [8, 15, -3, 8, 22, 13][idx]
        lock(
            [
                (
                    x,
                    111 - abs(i) * 5 + lift + 10 * sin(i * 0.73 + idx),
                    86 - i * i * 0.99,
                ),
                (x + [-13, 14, -7, -16, 10, 18][idx], 148, 85 - i * i * 0.91),
                (x * 0.75 + [-22, 22, -12, -18, 12, 20][idx], 172, 59 - i * i * 0.65),
                (x * 0.4, 188, 11),
            ],
            15,
            hair * (1 + 0.17 * cos(i * 4)),
        )
    if woman:
        for sign in (-1, 1):
            for i in range(3):
                lock(
                    [
                        (sign * (83 + i * 4), -24 - i * 10, -43),
                        (sign * 87, 14, -48 + i * 8),
                        (sign * 85, 88, -40 + i * 14),
                        (sign * 57, 152, -63),
                    ],
                    17,
                    hair * (0.85 + 0.1 * i),
                )
        oval((0, 118, -119), (58, 58, 58), hair)
        if idx == 1:
            for i in range(5):
                oval(
                    (8 * sin(i * 3), 71 - i * 29, -126),
                    (32 - i * 3, 30, 32 - i * 3),
                    hair,
                )
    if idx == 4:
        oval((0, 146, -12), (105, 58, 115), rgb("a46a29"), 0.1)
    if idx == 3:
        oval((0, 147, -14), (106, 58, 115), rgb("dbb48b"), -0.14)
    # A folded collar covers the seam at the root of the neck
    cloth = rgb(["375778", "95392a", "3b6968", "975434", "76412a", "496342"][idx])
    for y, r, color in [
        (-93, 108, cloth * 0.68),
        (-78, 98, cloth),
        (-68, 89, cloth * 1.1),
        (-64, 86, rgb("d7a658")),
    ]:
        oval((0, y, -9), (r, 6 if y == -64 else 21, r * 0.97), color, 0.06)
    oval((4, -88, 97), (15, 15, 6), rgb("e2ad53"))
    oval((4, -88, 103), (9, 9, 4), rgb("3e776d"))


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
        tri = arr(p["indices"]).reshape(-1, 3)
        tri = tri[v[tri, 1].mean(axis=1) < y - 0.073]
        p["indices"] = add(tri, "SCALAR", 5123)
        V = []
        C = []
        F = []
        sculpt()
        pts = np.array(V) * [0.00113 if idx != 1 else 0.00106, 0.00106, 0.0011] + [
            0,
            y - 0.009,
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
            TEXCOORD_0=add(pts[:, :2], "VEC2"),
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
