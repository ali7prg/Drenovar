"""lf_orc_warden ("Vargash") - captor of a forest cage, built one-to-one after the owner's painting
forest_rescue/qa/references/story/lf_orc_warden_reference.png (the same picture is his dialogue portrait,
godot/project/assets/story/portraits/orc_warden.png).

Read off the painting (front view, camera at his front-right, low): warm khaki-olive skin with a green
undertone, weathered, scars across his right brow and cheek; heavy brow, deep-set amber eyes, broad flat nose,
under-bite with two big lower tusks, grey-brown beard and moustache; pointed ears with metal rings; long black hair
slicked back, several thick braids over the chest with bronze rings; dark riveted lamellar of small rectangular
leather-and-iron plates (chest, layered shoulders - the right one larger, upper arms, bracers, long plated skirt);
wide leather belt with an iron ring under the buckle, hanging straps and a red-brown cloth strip at the front;
a huge dark fur cloak over his back and RIGHT shoulder (screen-left in the painting) falling to the knees; a
drinking horn with an engraved metal band at the right hip, his right hand resting on it.  No staff.

Metres, Blender world: X = character's left, -Y = forward, Z up; feet on Z = 0.
"""
import math

ID = "lf_orc_warden"
GROUP = "humans"
HEIGHT = 2.20
BUDGET = (20000, 8000, 3000)        # LOD0 / LOD1 / LOD2 triangles (all mesh objects of a LOD); LOD0 raised for round 3
TEX = 2048
VOXEL = 0.0032
PAINTED_LIGHT_MIX = 0.40
LIGHT = (-0.45, -0.55, 0.70)        # painted key light (to the light): upper-left of the front view

# --------------------------------------------------------------------------- skeleton joints
# upright warrior stance (the painting has the chest out, head only slightly forward)
SPINE = dict(Hips=(0.0, 0.030, 1.060), Spine=(0.0, 0.040, 1.240), Chest=(0.0, 0.040, 1.420),
             UpperChest=(0.0, 0.025, 1.600), Neck=(0.0, -0.005, 1.785), Head=(0.0, -0.045, 1.935),
             HeadTop=(0.0, -0.060, 2.180))
ARM = dict(Shoulder=(0.050, 0.012, 1.728), UpperArm=(0.290, 0.010, 1.708), LowerArm=(0.405, 0.045, 1.285),
           Hand=(0.470, -0.006, 0.908))
LEG = dict(UpperLeg=(0.150, 0.022, 1.040), LowerLeg=(0.176, -0.028, 0.585), Foot=(0.196, 0.048, 0.118))
FOOT = dict(length=0.345, width=0.150, toe_out_deg=11.0, heel_back=0.078)
HAND = dict(scale=1.42, palm_len=0.092, curl=(12.0, 22.0, 12.0))   # palm_len is scaled by `scale` (hv2_hand)

HEAD = dict(origin=(0.0, -0.090, 2.022), scale=0.97)

# --------------------------------------------------------------------------- body volumes
TORSO = [
    (0.900, 0.212, 0.135, 0.150, 0.035, 2.3),
    (0.975, 0.244, 0.158, 0.176, 0.035, 2.3),
    (1.060, 0.262, 0.172, 0.170, 0.036, 2.3),
    (1.160, 0.270, 0.192, 0.152, 0.040, 2.2),
    (1.280, 0.284, 0.200, 0.150, 0.042, 2.2),
    (1.400, 0.306, 0.204, 0.160, 0.042, 2.3),
    (1.520, 0.328, 0.200, 0.180, 0.038, 2.4),
    (1.620, 0.336, 0.182, 0.192, 0.026, 2.5),
    (1.700, 0.298, 0.155, 0.190, 0.014, 2.4),
    (1.770, 0.226, 0.124, 0.165, 0.000, 2.2),
    (1.830, 0.152, 0.102, 0.128, -0.018, 2.1),
    (1.885, 0.118, 0.092, 0.104, -0.035, 2.1),
]
UPPER_ARM = [(0.0, 0.104, 0.104), (0.30, 0.090, 0.094), (0.70, 0.080, 0.082), (1.0, 0.068, 0.066)]
FOREARM = [(0.0, 0.064, 0.060), (0.25, 0.068, 0.061), (0.70, 0.055, 0.047), (1.0, 0.045, 0.036)]
THIGH = [(0.0, 0.136, 0.142), (0.30, 0.126, 0.134), (0.70, 0.106, 0.110), (1.0, 0.090, 0.092)]
SHIN = [(0.0, 0.082, 0.084), (0.28, 0.090, 0.096), (0.62, 0.075, 0.078), (1.0, 0.064, 0.066)]

# --------------------------------------------------------------------------- armour, cloak, gear
CUIRASS = dict(z0=1.150, z1=1.865, rows=6, overlap=0.022, offset=0.024, flare=0.022, plate=0.086)   # separate plates
GAMBESON = dict(x0=-0.255, x1=-0.035, z0=1.470, z1=1.790)       # padded panel showing on his upper right chest
BALDRIC = dict(**{"from": (-0.165, 1.800), "to": (0.215, 1.250)}, width=0.050, buckles=(0.24, 0.64))
SPAULDER = dict(lames=5, radius=0.160, right_scale=1.08, cap_lift=-0.030, cap_rows=((-12.0, 30.0), (24.0, 62.0)),
                s0=-0.030, step=0.062, lame_h=0.098, r0=0.140, r_step=0.010, flare=0.020, half_deg=122.0, plate=0.086)
ARM_BANDS = dict(upper=[(0.70, 0.85), (0.83, 0.97)], fore=[(0.28, 0.44), (0.42, 0.58), (0.56, 0.72), (0.70, 0.86),
                                                              (0.84, 0.99)], n=14)
SKIRT = [dict(name="skirt_upper", z_top=1.100, hem=0.800, offset=0.030, flare=0.036),
         dict(name="skirt_lower", z_top=0.860, hem=0.505, offset=0.028, flare=0.045)]     # tassets to the knee
BELT = dict(z=1.112, height=0.105, offset=0.050)
# top edge height by azimuth (deg; 0 = front, -90 = his right, -180 = back): over the right pauldron, rising behind the
# neck to ear height on his right (the ruff), down behind the left shoulder blade
CLOAK = dict(top=[(-80.0, 1.90), (-100.0, 1.95), (-125.0, 1.99), (-165.0, 1.99), (-200.0, 1.88), (-235.0, 1.80)],
             phi0=-80.0, phi1=-235.0, hem=0.40, offset=0.020, thick=0.050, ruff=0.035, nu=30, nv=16)
HORN = dict(phi=-46.0, z=1.010, out=0.090, length=0.45, r_mouth=0.072)
BRAIDS = [  # side, root in the hair + point under the ear (head frame), chest mid / end (x, z) - over the front
    # of the shoulders down to mid chest / abdomen, two thick plaits per side
    dict(side=1, start=(0.066, 0.070, -0.015), ear=(0.126, 0.048, -0.112), mid=(0.150, 1.765), end=(0.150, 1.335)),
    dict(side=1, start=(0.078, 0.100, -0.012), ear=(0.138, 0.088, -0.098), mid=(0.212, 1.748), end=(0.222, 1.415)),
    dict(side=-1, start=(-0.066, 0.070, -0.015), ear=(-0.126, 0.048, -0.112), mid=(-0.152, 1.768), end=(-0.152, 1.350)),
    dict(side=-1, start=(-0.078, 0.100, -0.012), ear=(-0.138, 0.088, -0.098), mid=(-0.216, 1.746), end=(-0.224, 1.430)),
]

# --------------------------------------------------------------------------- painted palette (sRGB 0..1)
PALETTE = {
    # values are albedo: the painted shader + game sun show them ~1.6-1.9x brighter (measured on the Godot proofs),
    # so they sit well below the painting's lit colours to land on its dark, rich values
    "skin": (0.436, 0.355, 0.258),          # warm brown-olive (green only in the shadows)
    "skin_warm": (0.430, 0.338, 0.240),     # brow, nose, cheekbones, knuckles
    "skin_dark": (0.190, 0.150, 0.118),     # creases, wrinkles, under the brow (dark brown)
    "skin_green": (0.300, 0.284, 0.200),    # green undertone (shadows only)
    "lip": (0.245, 0.165, 0.120),
    "eye": (0.780, 0.520, 0.160),
    "tusk": (0.520, 0.405, 0.270),          # warm darker ivory (renders ~#a8875c)
    "tusk_base": (0.450, 0.342, 0.226),     # base ~#6b5236
    "hair": (0.090, 0.072, 0.064),          # dark brown (braids #3f332e on screen), wet
    "beard": (0.135, 0.112, 0.094),         # dark brown at the skin, greying out
    "fur": (0.105, 0.075, 0.050),
    "fur_tip": (0.300, 0.210, 0.130),
    "leather": (0.140, 0.090, 0.060),
    "leather_worn": (0.250, 0.170, 0.110),
    "plate_iron": (0.120, 0.105, 0.090),
    "plate_leather": (0.165, 0.110, 0.070),
    "rivet": (0.480, 0.360, 0.200),
    "rust": (0.330, 0.170, 0.080),
    "bronze": (0.240, 0.200, 0.170),         # dark engraved bronze (#63554b on screen)
    "horn": (0.395, 0.305, 0.190),          # warm ivory
    "horn_tip": (0.110, 0.072, 0.045),
    "cloth_dark": (0.085, 0.076, 0.068),      # dark wool trousers / sleeves under the armour
    "cloth_red": (0.205, 0.068, 0.058),      # dark worn crimson (renders ~#5a1e1a)
    "gold": (0.520, 0.380, 0.160),
    "boot": (0.085, 0.066, 0.052),
    "rune": (0.560, 0.900, 0.640),
}
GLOW = dict(color=(0.42, 1.0, 0.56), strength=0.35)   # faint resting rune glow; story_intro pulses it (set_glow)

MATERIAL_OF = {
    "skin": "body", "eye": "body", "tusk": "body",
    "hair": "hair", "beard": "hair", "fur": "hair",
    "cloth_dark": "cloth", "cloth_red": "cloth", "gambeson": "cloth",
    "leather": "gear", "lamellar": "gear", "bronze": "gear", "iron": "gear", "horn": "gear", "boot": "gear",
    "rune": "glow", "card": "hair_cards",
}
MATERIALS = ["body", "hair", "cloth", "gear", "glow", "hair_cards"]   # hair_cards: alpha-tested strand cards
ROUGH = {"body": 0.85, "hair": 0.95, "cloth": 0.95, "gear": 0.70, "glow": 0.35, "hair_cards": 1.0}

# --------------------------------------------------------------------------- clips (30 fps, in place)
CLIPS = [
    ("lf_orc_idle", 3.2, True),
    ("lf_orc_walk", 1.2, True),
    ("lf_orc_turn_left", 1.0, False),
    ("lf_orc_turn_right", 1.0, False),
    ("lf_orc_order_point", 2.6, False),
    ("lf_orc_order_point_left", 2.6, False),
    ("lf_orc_talk", 3.0, True),
    ("lf_orc_drain", 3.2, False),
    ("lf_orc_roar", 2.0, False),
    ("lf_orc_look", 2.4, False),
]
WALK_SPEED = 1.05
WALK_CYCLE = 1.2
POINT_DEG = 60.0


def deg(a):
    return math.radians(a)
