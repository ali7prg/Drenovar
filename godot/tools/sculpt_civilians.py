"""From godot/project run python ../tools/sculpt_civilians.py ORIGINAL_DIRECTORY.
Use the six unmodified GLBs from desktop-v0.6.0-b1035-pc1 as input. Requires NumPy and SciPy.
The original body UVs, drape morphs and distance meshes are preserved.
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


from scipy.spatial.transform import Rotation


def turn(angles):
    return Rotation.from_euler("xyz", angles, degrees=True).as_matrix()


def align(source, target):
    # Shortest arc with no axial twist, including the near-parallel case.
    a = source / np.linalg.norm(source)
    b = target / np.linalg.norm(target)
    return Rotation.from_quat([*np.cross(a, b), 1 + a @ b]).as_matrix()


def smooth(t):
    u = min(1.0, max(0.0, t))
    return u * u * (3 - 2 * u)


def gait(anim, speed, loaded):
    # In-place locomotion. Solve both feet in the same frame, in metres.
    # Contact starts on the heel and ends on the ball of the foot.
    channels = {
        (d["nodes"][c["target"]["node"]]["name"], c["target"]["path"]): anim[
            "samplers"
        ][c["sampler"]]
        for c in anim["channels"]
        if "node" in c["target"]
    }
    root = channels["Hips", "translation"]
    times = arr(root["input"])[:, 0].astype(float)
    times = np.linspace(0, times[-1], 2 * (len(times) - 1) + 1)
    sample_input = add(times, "SCALAR")
    period = 1.12 if anim["name"] == "lf_civilian_exit" else times[-1]
    stride = period * speed
    stance = 0.60
    values = {}

    def write(n, k, val):
        key = (n, k)
        if key not in channels:
            return
        values.setdefault(key, []).append(val)

    def orientation(n, parent, delta):
        r = delta @ rest[n][:3, :3]
        local = r if parent is None else (world[parent]).T @ r
        world[n] = r
        write(n, "rotation", Rotation.from_matrix(local).as_quat())

    for time in times:
        phase = (time / period) % 1
        cycle = phase * 2 * pi
        world = {}
        rock = sin(cycle - 0.15)
        hip = turn([0, -4.5 * cos(cycle), -1.65 * rock])
        orientation("Hips", None, hip)
        pelvis = origin("Hips") + np.array(
            [0.021 * rock, -0.027 - 0.019 * cos(cycle * 2 - 0.65), 0.0]
        )
        if loaded:
            pelvis[1] -= 0.012
        legs = []
        for side, sign in [("Left", 1), ("Right", -1)]:
            thigh, knee, foot = [side + k for k in ("UpperLeg", "LowerLeg", "Foot")]
            h = hip @ (origin(thigh) - origin("Hips"))
            upper = origin(knee) - origin(thigh)
            lower = origin(foot) - origin(knee)
            a, bone = np.linalg.norm(upper), np.linalg.norm(lower)
            t = (phase + (0 if sign == 1 else 0.5)) % 1
            progress = (t - stance) / (1 - stance)
            z = stride * (0.275 - t)
            lift = 0.0
            if t <= stance:
                pitch = -11 * (1 - smooth(t / 0.105)) + 30 * smooth((t - 0.432) / 0.168)
            else:
                z += stride * smooth(progress)
                pitch = (
                    30
                    + 7 * smooth(progress / 0.24)
                    - 48 * smooth((progress - 0.24) / 0.7)
                )
                lift = (0.049 if loaded else 0.060) * sin(pi * progress) ** 2
            # Rotate about the contact patch, keeping it planted while the pelvis advances.
            rot = turn([pitch, 0, 0])
            pivot = np.array([0, -origin(foot)[1], 0.158 if pitch >= 0 else -0.056])
            ankle = (
                np.array(
                    [
                        sign * (0.091 if idx in (2, 3) else 0.078),
                        origin(foot)[1] + lift,
                        z - 0.025,
                    ]
                )
                + pivot
                - rot @ pivot
            )
            reach = ankle - pelvis - h
            vertical = np.sqrt(
                max(0.01, (a + bone - 0.004) ** 2 - reach[0] ** 2 - reach[2] ** 2)
            )
            pelvis[1] = min(pelvis[1], ankle[1] - h[1] + vertical)
            legs.append((side, sign, h, ankle, upper, lower, a, bone, rot, pitch))
        write("Hips", "translation", pelvis)
        angles = []
        for side, sign, h, ankle, upper, lower, a, bone, rot, pitch in legs:
            reach = ankle - pelvis - h
            dist = np.linalg.norm(reach)
            axis = reach / dist
            pole = np.array([0.085 * sign, 0.0, 1.0])
            pole -= axis * (axis @ pole)
            straight = (a * a - bone * bone + dist * dist) / (2 * dist)
            bend = np.sqrt(max(0.0, a * a - straight * straight))
            upper_pose = axis * straight + pole * (bend / np.linalg.norm(pole))
            lower_pose = reach - upper_pose
            angles.append(np.degrees(np.arctan2(upper_pose[2], -upper_pose[1])))
            orientation(side + "UpperLeg", "Hips", align(upper, upper_pose))
            orientation(side + "LowerLeg", side + "UpperLeg", align(lower, lower_pose))
            orientation(side + "Foot", side + "LowerLeg", rot)
            orientation(
                side + "Toes", side + "Foot", turn([max(0, pitch - 22) * 0.5, 0, 0])
            )
        # Counter-rotate the chest. The head stays almost level while the shoulders swing.
        lean = 10 if loaded else 6
        for joint, parent, f in [
            ("Spine", "Hips", 0.34),
            ("Chest", "Spine", 0.7),
            ("UpperChest", "Chest", 1),
            ("Neck", "UpperChest", 0.73),
            ("Head", "Neck", 0.57),
        ]:
            orientation(
                joint,
                parent,
                turn([lean * f, (8 * f - 4.5) * cos(cycle), (-1.65 + 2 * f) * rock]),
            )
        for side, sign in [("Left", 1), ("Right", -1)]:
            orientation(
                side + "Shoulder",
                "UpperChest",
                turn([lean, 3.5 * cos(cycle), 0.35 * rock]),
            )
            swing = -sign * cos(cycle - 0.2)
            shoulder = (9 if loaded else 16) * swing - 6
            elbow = 19 + 5 * swing + (7 if loaded else 0)

            def direction(angle, spread):
                return turn([-angle, 0, sign * spread]) @ np.array([0.0, -1.0, 0.0])

            u = origin(side + "LowerArm") - origin(side + "UpperArm")
            l = origin(side + "Hand") - origin(side + "LowerArm")
            up = align(u, direction(shoulder, 14 if idx != 3 else 19))
            fore = align(l, direction(shoulder + elbow, 5))
            orientation(side + "UpperArm", side + "Shoulder", up)
            orientation(side + "LowerArm", side + "UpperArm", fore)
            orientation(
                side + "Hand", side + "LowerArm", fore @ turn([4, -sign * 8, 0])
            )
        front = max(0, max(angles))
        rear = min(0, min(angles))
        for part, angle in [
            ("Front1", front),
            ("Front2", front * 0.87),
            ("Back1", rear),
            ("Back2", rear * 0.83),
            ("Left", angles[0] * 0.76),
            ("Right", angles[1] * 0.76),
        ]:
            orientation(
                "Skirt" + part,
                "Skirt" + part[:-1] + "1" if part.endswith("2") else "Hips",
                hip @ turn([-angle, 0, 0]),
            )
    for key, samples in values.items():
        sampler = channels[key]
        sampler["input"] = sample_input
        if key[1] == "rotation":
            for i in range(1, len(samples)):
                if samples[i] @ samples[i - 1] < 0:
                    samples[i] *= -1
        sampler["output"] = add(samples, "VEC4" if key[1] == "rotation" else "VEC3")


for idx, role in enumerate(
    ["quarry_worker", "courier", "ferryman", "miller", "cooper", "herbalist"]
):
    name = "lf_civilian_" + role
    read(Path(sys.argv[1]) / (name + ".glb"))
    assert not any(m["name"].endswith("_portrait") for m in d["materials"])
    s = d["skins"][0]
    names = [d["nodes"][i]["name"] for i in s["joints"]]
    rest = {
        n: np.linalg.inv(mat.reshape(4, 4).T.astype(float))
        for n, mat in zip(names, arr(s["inverseBindMatrices"]))
    }

    def origin(n):
        return rest[n][:3, 3]

    for anim in d["animations"]:
        if anim["name"] in [
            "lf_civilian_follow",
            "lf_civilian_follow_tired",
            "lf_civilian_exit",
        ]:
            loaded = anim["name"].endswith("_tired")
            gait(
                anim,
                0.95 if loaded else (1.0 if anim["name"].endswith("_exit") else 1.2),
                loaded,
            )
    head = names.index("Head")
    neck = names.index("Neck")
    y = float(np.linalg.inv(arr(s["inverseBindMatrices"])[head].reshape(4, 4))[3, 1])
    d["materials"].append(dict(name=name + "_portrait", doubleSided=True))
    for level, mesh in enumerate(d["meshes"][:2]):
        p = mesh["primitives"][0]
        a = p["attributes"]
        v = arr(a["POSITION"])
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
            if idx == 0:
                # This vest was bound as a skirt all the way to the clavicles.
                upper = (labels == panel) & (v[:, 1] >= 0.99)
                spine = [
                    names.index(n) for n in ("Hips", "Spine", "Chest", "UpperChest")
                ]
                span = np.array([0.99, 1.09, 1.23, 1.34])
                blend = np.interp(v[upper, 1], span, np.arange(4))
                joint[upper] = spine
                weight[upper] = np.maximum(
                    0.0, 1.0 - np.abs(blend[:, None] - np.arange(4))
                )
                panel_x = v[labels == panel, 0]
                v[labels == panel, 0] = np.sign(panel_x) * np.minimum(
                    abs(panel_x), 0.187 + 0.15 * np.maximum(0.0, abs(panel_x) - 0.187)
                )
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
        # Keep the quarry belt fitted to the vest through hip rotation.
        if idx == 0:
            hips = (weight * (joint == names.index("Hips"))).sum(1)
            belt = (hips > 0.98) & (v[:, 1] > 0.90) & (v[:, 1] < 0.99)
            v[belt, 0] = np.clip(v[belt, 0], -0.195, 0.195)
        # Remove the old disconnected palms and digits by connected component.
        digits = [
            i
            for i, n in enumerate(names)
            if any(
                tag in n
                for tag in ("Hand", "Thumb", "Index", "Middle", "Ring", "Pinky")
            )
        ]
        hand_weights = (weight * np.isin(joint, digits)).sum(1)
        hand_labels = [
            k
            for k in np.unique(labels[hand_weights > 0.5])
            if hand_weights[labels == k].mean() > 0.45
        ]
        tri = tri[~np.isin(labels[tri[:, 0]], hand_labels)]
        # Close the sleeve around the anatomical forearm, moving the cuff with
        # the actual wrist joint. The torso retains its own weights.
        for side in ["Left", "Right"]:
            arm = names.index(side + "LowerArm")
            wrist = origin(side + "Hand")
            elbow = origin(side + "LowerArm")
            along = np.clip((v[:, 1] - wrist[1]) / (elbow[1] - wrist[1]), 0.0, 1.0)
            center = wrist + (elbow - wrist) * along[:, None]
            amount = (weight * (joint == arm)).sum(1)
            near = (amount > 0.38) & (along < 0.96)
            # Centre each sleeve section on its own radius, then taper from
            # the elbow to the carpal joint. Sharing weights at the cut avoids
            # a step in the silhouette when the forearm turns.
            for bin_index in range(8):
                section = near & (np.floor(along * 8) == bin_index)
                if not section.any():
                    continue
                sample = near & (np.abs(along - (bin_index + 0.5) / 8) < 0.15)
                for axis in (0, 2):
                    values = v[sample, axis] - center[sample, axis]
                    mid = (np.percentile(values, 3) + np.percentile(values, 97)) * 0.5
                    v[section, axis] -= mid * np.clip((1 - along[section]) * 2, 0, 1)
            # Tuck the last ring completely into the cuff.
            v[near, 1] = np.maximum(v[near, 1], wrist[1] + 0.012)
            joint[near] = [arm, names.index(side + "UpperArm"), 0, 0]
            f = np.clip((along[near] - 0.71) * 1.65, 0, 0.45)
            weight[near] = np.column_stack([1 - f, f, 0 * f, 0 * f])
            offset = v[:, [0, 2]] - center[:, [0, 2]]
            radius = np.linalg.norm(offset, axis=1)
            cap = 0.017 + 0.036 * along
            offset *= np.minimum(1.0, cap / np.maximum(radius, 0.0001))[:, None]
            v[near, 0] = center[near, 0] + offset[near, 0]
            v[near, 2] = center[near, 2] + offset[near, 1]
        a["JOINTS_0"] = add(joint, "VEC4", 5123)
        a["WEIGHTS_0"] = add(weight, "VEC4")
        # Shape the torso around its spine, and narrow the old oversized boots
        # about each ankle, keeping the positions of both soles unchanged.
        arm_ids = [i for i, n in enumerate(names) if n.endswith("Arm")]
        arm_weight = (weight * np.isin(joint, arm_ids)).sum(1)
        bulk = [0.90, 0.97, 0.92, 0.89, 0.94, 0.98][idx]
        body = (1 - arm_weight) * np.clip((v[:, 1] - 0.48) / 0.36, 0, 1)
        v[:, 0] *= 1 - (1 - bulk) * body
        v[:, 2] *= 1 - 0.065 * body
        foot = np.clip((0.34 - v[:, 1]) / 0.18, 0, 1)
        v[:, 0] -= 0.12 * foot * (v[:, 0] - np.sign(v[:, 0]) * origin("LeftFoot")[0])
        v[:, 2] -= 0.07 * foot * (v[:, 2] - 0.035)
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
        # Continuous carpal bridge and tapered metacarpals, then five separate
        # digits per hand. Each phalanx blends over the knuckle, never to the
        # neighbouring finger. Rest palm faces the thigh, thumb toward +Z.
        for side, sign in [("Left", 1), ("Right", -1)]:
            palm = names.index(side + "Hand")
            arm = names.index(side + "LowerArm")
            wrist = origin(side + "Hand")
            skin = rgb(
                ["b7805e", "c79475", "ac7954", "b88365", "b57e5c", "ad795c"][idx]
            )
            size = [0.99, 0.92, 1.05, 1.04, 0.99, 0.91][idx]
            axis = origin(side + "LowerArm") - wrist

            def rings(rows, bones, base, segments=12):
                start = len(V)
                n = segments if level == 0 else max(6, segments // 2)
                # y, lateral, forward, two radii, value, weight on second bone
                for row, (h, x, z, rx, rz, value, factor) in enumerate(rows):
                    for i in range(n):
                        angle = 2 * pi * i / n
                        off = np.array(
                            [sign * (x + rx * sin(angle)), h, z + rz * cos(angle)]
                        )
                        delta = off * (0.001 * size)
                        if h > 0:
                            delta += axis * (delta[1] / axis[1]) - np.array(
                                [0, delta[1], 0]
                            )
                        V.append(wrist + delta)
                        C.append(
                            base
                            * value
                            * (0.91 + 0.10 * sin(angle) + 0.04 * cos(angle))
                        )
                        joints.append([bones[0], bones[1], 0, 0])
                        weights.append([1 - factor, factor, 0, 0])
                        if row:
                            a = start + (row - 1) * n + i
                            c = start + (row - 1) * n + (i + 1) % n
                            faces = [a, c, a + n, c, c + n, a + n]
                            F.extend(faces if sign > 0 else faces[::-1])

            rings(
                [
                    (-101, 0, 4, 2, 15, 0.77, 0),
                    (-93, 0, 3, 12, 33, 0.90, 0),
                    (-86, 1, 3, 16, 39, 1.08, 0),
                    (-71, 1, 3, 18, 41, 1, 0),
                    (-50, -1, 4, 21, 39, 1.05, 0.04),
                    (-28, -1, 2, 20, 32, 0.94, 0.13),
                    (-16, 0, 0, 19, 28, 0.92, 0.26),
                    (0, 0, 0, 20, 29, 0.96, 0.5),
                    (24, -1, 0, 23, 31, 1, 0.82),
                    (49, 0, 0, 20, 23, 0.94, 1),
                    (78, 0, 0, 16, 18, 0.82, 1),
                    (94, 0, 0, 5, 5, 0.74, 1),
                ],
                (palm, arm),
                skin,
                16,
            )
            rings(
                [
                    (-10, 0, 0, 22, 31, 0.64, 0.28),
                    (-6, 0, 0, 24, 33, 0.86, 0.34),
                    (0, 0, 0, 25, 34, 1, 0.5),
                    (22, -2, -1, 27, 36, 0.79, 0.85),
                    (26, -2, -1, 28, 36, 1, 0.88),
                    (32, 0, 0, 30, 38, 0.7, 0.94),
                    (43, 0, 0, 32, 39, 0.89, 1),
                    (46, 0, 0, 31, 38, 0.66, 1),
                ],
                (palm, arm),
                rgb("76462d"),
            )
            for finger, z, length, radius, tilt in [
                ("Index", 32, 72, 9.3, 2),
                ("Middle", 12, 80, 9.7, 1),
                ("Ring", -8, 73, 9.1, -1),
                ("Pinky", -26, 57, 7.7, -3),
            ]:
                first = names.index(side + finger + "1")
                second = (
                    names.index(side + finger + "2")
                    if finger in ("Index", "Middle")
                    else first
                )
                start = len(V)
                base = -84 if finger != "Pinky" else -79
                rows = []
                for t, r, shade in [
                    (1, 0.15, 0.84),
                    (0.966, 0.68, 0.95),
                    (0.90, 0.79, 1.08),
                    (0.78, 0.76, 1),
                    (0.72, 0.85, 0.92),
                    (0.64, 0.80, 1),
                    (0.49, 0.95, 0.94),
                    (0.44, 1, 1.09),
                    (0.32, 0.92, 1),
                    (0.13, 1, 1),
                    (0.02, 1.1, 1.04),
                    (-0.1, 0.8, 0.89),
                ]:
                    rows.append(
                        (
                            base - t * length,
                            1 - 5 * t * t,
                            z + t * tilt,
                            radius * r,
                            radius * r * 0.95,
                            shade,
                            smooth((t - 0.28) / 0.33),
                        )
                    )
                rings(rows, (first, second), skin, 10)
                for i in range(start, len(V)):
                    at = (base - (V[i][1] - wrist[1]) * 1000 / size) / length
                    if at < 0.2:
                        amount = smooth((at + 0.09) / 0.29)
                        joints[i] = [palm, first, 0, 0]
                        weights[i] = [1 - amount, amount, 0, 0]
                if level == 0:
                    start = len(V)
                    oval(
                        (sign * 5.2, base - 0.851 * length, z + tilt * 0.84),
                        (1.8, 7.4, 5.55),
                        skin * 1.07,
                        n=8,
                        m=4,
                    )
                    for i in range(start, len(V)):
                        V[i] = wrist + V[i] * 0.001 * size
                        joints.append([second, 0, 0, 0])
                        weights.append([1, 0, 0, 0])
            thumb = names.index(side + "Thumb1")
            tip = names.index(side + "Thumb2")
            rings(
                [
                    (-92, -26, 60, 2, 2, 0.9, 1),
                    (-88, -25, 60, 8, 8, 1.04, 1),
                    (-79, -23, 61, 10, 11, 1, 1),
                    (-65, -20, 58, 10, 11, 0.94, 0.68),
                    (-53, -17, 53, 12, 12, 1.06, 0.4),
                    (-38, -13, 43, 14, 15, 1, 0.13),
                    (-22, -9, 32, 14, 16, 0.94, 0),
                    (-12, -5, 20, 11, 10, 0.88, 0),
                ],
                (thumb, tip),
                skin,
            )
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
    for key in ("lf_civilian_follow", "lf_civilian_follow_tired", "lf_civilian_exit"):
        clip = info["clips"][key]
        for old in ("footSlip_mm", "loopSeamMaxQuatDiff", "ikOverreach_m"):
            clip.pop(old, None)
        if key == "lf_civilian_follow_tired":
            clip["seconds"] = 38 / 30
            clip["strideLength_m"] = 0.95 * 38 / 30
    info["originalBodyBudget"] = info.pop("budget", info.get("originalBodyBudget"))
    for level, mesh in enumerate(d["meshes"][:2]):
        info["tris"]["LOD" + str(level)] = sum(
            d["accessors"][p["indices"]]["count"] // 3 for p in mesh["primitives"]
        )
    meta.write_text(json.dumps(info, indent=2, ensure_ascii=False) + "\n")
