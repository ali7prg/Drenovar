"""Kornelom skeleton: joints in the work frame (metres, +X forward, +Y up, its left at -Z).

The bones follow the oak's limbs as read from a geodesic Reeb graph of the mesh (distance over the surface
from the trunk) and its height slices:
  trunk and maw  - Base (root flare), Trunk, Head (upper jaw, crest and the crown's junction), Jaw (the toothed
                   root ridge lying on the ground in front of the maw)
  arms           - Arm_L: the long limb hanging from the left of the trunk, its twig hand turned up;
                   Arm_R: the curved limb rising on the right behind the crest
  crown          - Crown_L (big limb to the left and up), Crown_B (limbs to the back, a hanging branch)
  root legs      - seven sectors of the root plate, two segments each (inner, outer); the back one (B) drags

Each bone: name, parent, head (pivot), tail, kind, tau.
  kind "geo"  - skinned by geodesic distance over the surface from the bone's own core (rig.py)
  kind "root" - root leg: roots outside the base cylinder by azimuth sector
  tau         - softness of the weight blend at this bone's borders (m); small = rigid wood
"""
import numpy as np

ROOT_R1 = 1.35      # base cylinder radius (from ROOT_CENTRE): roots start outside it (below ROOT_Y)
ROOT_Y = 0.75
ROOT_R2 = 2.0       # outer root segment beyond this radius
ROOT_SIGMA = 20.0   # angular blend between neighbouring root legs (deg)

B = [
    ("MotionRoot", None, (0.0, 0.0, 0.0), (0.0, 0.3, 0.0), None, 0),
    ("Base", "MotionRoot", (-0.45, 0.3, 0.0), (-0.5, 0.95, 0.0), "geo", 0.12),
    ("Trunk", "Base", (-0.5, 0.95, 0.0), (-0.6, 1.75, 0.0), "geo", 0.12),
    ("Head", "Trunk", (-0.6, 1.75, 0.0), (-0.75, 2.65, -0.05), "geo", 0.12),
    ("Jaw", "Base", (0.45, 0.62, 0.0), (2.75, 0.32, 0.05), "geo", 0.08),
    ("Arm_L_01", "Head", (-0.75, 2.3, -0.9), (-0.85, 1.95, -1.75), "geo", 0.06),
    ("Arm_L_02", "Arm_L_01", (-0.85, 1.95, -1.75), (-1.0, 1.85, -2.75), "geo", 0.06),
    ("Arm_L_03", "Arm_L_02", (-1.0, 1.85, -2.75), (-0.35, 2.4, -3.25), "geo", 0.05),
    ("Arm_R_01", "Head", (-0.95, 2.7, 0.3), (-1.65, 3.1, 0.85), "geo", 0.06),
    ("Arm_R_02", "Arm_R_01", (-1.65, 3.1, 0.85), (-2.0, 3.45, 1.0), "geo", 0.06),
    ("Arm_R_03", "Arm_R_02", (-2.0, 3.45, 1.0), (-2.1, 3.85, 0.45), "geo", 0.05),
    ("Crown_L_01", "Head", (-1.0, 2.62, -0.8), (-1.25, 2.8, -1.5), "geo", 0.06),
    ("Crown_L_02", "Crown_L_01", (-1.25, 2.8, -1.5), (-1.65, 3.05, -2.2), "geo", 0.06),
    ("Crown_L_03", "Crown_L_02", (-1.65, 3.05, -2.2), (-1.55, 3.7, -2.95), "geo", 0.05),
    ("Crown_L_04", "Crown_L_02", (-1.65, 3.05, -2.2), (-2.6, 3.85, -1.6), "geo", 0.05),
    ("Crown_B_01", "Head", (-1.75, 2.55, 0.3), (-2.1, 2.65, 0.5), "geo", 0.06),
    ("Crown_B_02", "Crown_B_01", (-2.1, 2.65, 0.5), (-2.95, 2.7, 0.95), "geo", 0.05),
    ("Crown_B_03", "Crown_B_01", (-2.1, 2.65, 0.5), (-3.0, 3.95, -0.1), "geo", 0.05),
    ("Crown_Hang", "Crown_B_01", (-2.1, 2.55, 0.75), (-2.25, 1.35, 1.15), "geo", 0.05),
]
# root legs (azimuth sectors, front = 0, right = +90 deg)
ROOT_LEGS = [("FL", -60.0), ("L", -95.0), ("BL", -130.0), ("B", 180.0), ("BR", 130.0), ("R", 95.0), ("FR", 60.0)]
for leg, az_deg in ROOT_LEGS:
    az = np.radians(az_deg)
    d = np.array([np.cos(az), 0.0, np.sin(az)])
    c = np.array([-0.1, 0.0, 0.0])
    h1 = c + d * ROOT_R1 + np.array([0, 0.36, 0])
    h2 = c + d * ROOT_R2 + np.array([0, 0.16, 0])
    t2 = c + d * 2.7 + np.array([0, 0.06, 0])
    B.append((f"Root_{leg}_01", "Base", tuple(h1), tuple(h2), "root", 0.1))
    B.append((f"Root_{leg}_02", f"Root_{leg}_01", tuple(h2), tuple(t2), "root", 0.1))
ROOT_CENTRE = np.array([-0.1, 0.0, 0.0])

NAMES = [b[0] for b in B]
INDEX = {n: i for i, n in enumerate(NAMES)}
PARENT = [INDEX[b[1]] if b[1] else -1 for b in B]
HEAD = np.array([b[2] for b in B], float)
TAIL = np.array([b[3] for b in B], float)


def depth(i):
    d = 0
    while PARENT[i] >= 0:
        i = PARENT[i]; d += 1
    return d
