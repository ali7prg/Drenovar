"""Kornelom (Древний Корнелом) build: shared constants, the oriented mesh and small math helpers.

Work frame = glTF frame: +Y up, metres, floor at y = 0, the creature looks along +X (its left at -Z).
"""
import math
import os
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TRIPO = os.path.dirname(HERE)

SPECIES = "kornelom"
ID = "KORNELOM"
# The prepared Tripo mesh (tripo/prep.py, turn -90) looks along yaw 38 deg (from +X toward +Z):
# turning it +38 deg about +Y puts the maw on +X.
FACE_YAW_DEG = 38.0
# The Tripo tree stands on a slope: its back roots float ~0.45 m above the front ones. A least-squares plane
# through the lowest root points (15 deg sectors, r > 1 m) rises 4.85 deg toward -X; one pitch about +Z levels it.
GROUND_TILT_DEG = 4.85
HEIGHT_M = 4.4          # authored height (lowest root point to the top of the crown) in metres
# Even level, the curled root tips end 0-0.44 m above the lowest one (median 0.26 m): the ground (y = 0) is put
# 0.10 m above the lowest point, so the low roots sit in the soil and the others reach down to it.
FLOOR_SINK = 0.10
FPS = 30


def rot_y(deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    # x' = x c + z s ; z' = -x s + z c   (right-handed rotation about +Y by +a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rot_z(deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def load_world(npz_path):
    """Prepared Tripo mesh -> (V metres, F, UV per corner (v up), scale)."""
    d = np.load(npz_path)
    V, F, UV = d["V"].astype(np.float64), d["F"].astype(np.int64), d["UV"].astype(np.float64)
    R = rot_z(GROUND_TILT_DEG) @ rot_y(FACE_YAW_DEG)
    V = V @ R.T
    s = HEIGHT_M / (V[:, 1].max() - V[:, 1].min())
    V = V * s
    V[:, 1] -= V[:, 1].min() + FLOOR_SINK
    # centre the trunk (not the bounding box) on the origin: trunk = vertices 0.6-1.6 m up near the middle
    band = (V[:, 1] > 0.6) & (V[:, 1] < 1.6)
    P = V[band]
    c = np.median(P[:, [0, 2]], axis=0)
    V[:, 0] -= c[0]
    V[:, 2] -= c[1]
    return V, F, UV, s


# ------------------------------------------------------------------ quaternions (x, y, z, w)
def q_axis(axis, deg):
    axis = np.asarray(axis, float)
    axis = axis / np.linalg.norm(axis)
    h = math.radians(deg) * 0.5
    return np.array([*(axis * math.sin(h)), math.cos(h)])


def q_mul(a, b):
    ax, ay, az, aw = a
    bx, by, bz, bw = b
    return np.array([aw * bx + ax * bw + ay * bz - az * by,
                     aw * by - ax * bz + ay * bw + az * bx,
                     aw * bz + ax * by - ay * bx + az * bw,
                     aw * bw - ax * bx - ay * by - az * bz])


def q_euler(x=0.0, y=0.0, z=0.0):
    """Degrees, applied X then Y then Z in the parent frame (q = qz * qy * qx)."""
    return q_mul(q_axis((0, 0, 1), z), q_mul(q_axis((0, 1, 0), y), q_axis((1, 0, 0), x)))


def q_norm(q):
    return q / np.linalg.norm(q)


def q_slerp(a, b, t):
    a = q_norm(a); b = q_norm(b)
    d = float(np.dot(a, b))
    if d < 0:
        b = -b; d = -d
    if d > 0.9995:
        return q_norm(a + (b - a) * t)
    th = math.acos(d)
    return (a * math.sin((1 - t) * th) + b * math.sin(t * th)) / math.sin(th)


def q_to_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
