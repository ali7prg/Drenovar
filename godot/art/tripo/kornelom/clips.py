"""Kornelom clips: keyed poses + procedural sway, sampled at 30 fps (in place, like every creatures-v2 clip).

Axes (every joint frame is world-aligned at rest): X forward, Y up, Z to the oak's right.
  pitch = about Z, positive leans back (the maw opens upward)
  roll  = about X, positive leans to the right (the left side rises)
  yaw   = about Y, positive turns left
An ancient oak moves heavily: long anticipation, late follow-through in the crown, nothing snaps back.
"""
import math
import numpy as np
import rigdef as R
import kskel
import rootik
from kcommon import q_axis, q_mul, FPS

TAU = 2 * math.pi
LEG_AZ = {leg: a for leg, a in R.ROOT_LEGS}
# the oak waddles: it rocks onto its left roots while the right ones step, then the other way
GROUP_A = ["FL", "L", "BL"]
GROUP_B = ["FR", "R", "BR"]
# small stagger inside a root group: the shuffle rolls from the front roots to the back ones
STAGGER = {"FL": 0.0, "L": 0.06, "BL": 0.12, "FR": 0.0, "R": 0.06, "BR": 0.12, "B": 0.0}


# ------------------------------------------------------------------ pose builder
class P:
    def __init__(self):
        self.q = {}
        self.t = {}

    def rot(self, bone, axis, deg):
        if deg == 0:
            return self
        self.q[bone] = q_mul(q_axis(axis, deg), self.q.get(bone, np.array([0.0, 0, 0, 1])))
        return self

    def pitch(self, bone, deg): return self.rot(bone, (0, 0, 1), deg)
    def roll(self, bone, deg): return self.rot(bone, (1, 0, 0), deg)
    def yaw(self, bone, deg): return self.rot(bone, (0, 1, 0), deg)

    def move(self, bone, v):
        self.t[bone] = self.t.get(bone, np.zeros(3)) + np.asarray(v, float)
        return self

    def arrays(self):
        pose = kskel.identity_pose()
        for b, q in self.q.items():
            pose["q"][R.INDEX[b]] = q / np.linalg.norm(q)
        for b, t in self.t.items():
            pose["t"][R.INDEX[b]] = t
        return pose


# ------------------------------------------------------------------ curves
def smooth(x):
    x = min(max(x, 0.0), 1.0)
    return x * x * (3 - 2 * x)


def smoother(x):
    x = min(max(x, 0.0), 1.0)
    return x * x * x * (x * (6 * x - 15) + 10)


def keys(track, t):
    """Catmull-Rom through (time, value) keys (values scalar or tuples); held outside the range."""
    ts = [k[0] for k in track]
    vs = [np.asarray(k[1], float) for k in track]
    if t <= ts[0]:
        return vs[0]
    if t >= ts[-1]:
        return vs[-1]
    i = max(j for j in range(len(ts) - 1) if ts[j] <= t)
    t0, t1 = ts[i], ts[i + 1]
    u = (t - t0) / (t1 - t0)
    p0, p1 = vs[i], vs[i + 1]
    # tangents (finite differences, zero at the ends: a heavy body starts and stops softly)
    m0 = (vs[i + 1] - vs[i - 1]) / (ts[i + 1] - ts[i - 1]) * (t1 - t0) if i > 0 else np.zeros_like(p0)
    m1 = (vs[i + 2] - vs[i]) / (ts[i + 2] - ts[i]) * (t1 - t0) if i + 2 < len(ts) else np.zeros_like(p0)
    h00 = 2 * u ** 3 - 3 * u ** 2 + 1
    h10 = u ** 3 - 2 * u ** 2 + u
    h01 = -2 * u ** 3 + 3 * u ** 2
    h11 = u ** 3 - u ** 2
    return h00 * p0 + h10 * m0 + h01 * p1 + h11 * m1


def ring(t, t0, freq, decay, amp=1.0):
    """Damped oscillation started at t0 (impacts, shakes)."""
    if t < t0:
        return 0.0
    d = t - t0
    return amp * math.sin(TAU * freq * d) * math.exp(-decay * d)


def bump(t, t0, t1):
    """0 -> 1 -> 0 over [t0, t1] (sine)."""
    if t <= t0 or t >= t1:
        return 0.0
    return math.sin(math.pi * (t - t0) / (t1 - t0))


# ------------------------------------------------------------------ body parts
def limb_axes(bone):
    """Swing axes of a limb: across it (lifts / lowers the tip) and vertical (swings it sideways)."""
    i = R.INDEX[bone]
    d = R.TAIL[i] - R.HEAD[i]
    d = d / np.linalg.norm(d)
    a = np.cross(d, (0, 1, 0))
    if np.linalg.norm(a) < 1e-3:
        a = np.array([1.0, 0, 0])
    return a / np.linalg.norm(a), np.array([0.0, 1, 0])


def lift_axis(leg):
    a = math.radians(LEG_AZ[leg])
    return (-math.sin(a), 0.0, math.cos(a))


def root_leg(p, leg, lift=0.0, sweep=0.0, curl=0.0):
    """lift: tip up (deg); sweep: tip moves backward (deg about the vertical); curl: outer root segment up."""
    side = 1.0 if LEG_AZ[leg] < 0 else -1.0
    p.rot(f"Root_{leg}_01", lift_axis(leg), lift)
    p.rot(f"Root_{leg}_01", (0, 1, 0), side * sweep)
    p.rot(f"Root_{leg}_02", lift_axis(leg), curl)


CROWN = ["Crown_L_01", "Crown_L_02", "Crown_L_03", "Crown_L_04", "Crown_B_01", "Crown_B_02", "Crown_B_03",
         "Crown_Hang", "Arm_R_02", "Arm_R_03"]
PHASE = {b: 0.9 * i for i, b in enumerate(CROWN)}
OUTER = {"Crown_L_01": 0.5, "Crown_B_01": 0.5, "Crown_L_02": 0.8, "Crown_L_03": 1.0, "Crown_L_04": 1.0,
         "Crown_B_02": 1.0, "Crown_B_03": 1.0, "Crown_Hang": 1.2, "Arm_R_02": 0.6, "Arm_R_03": 0.9}


def crown_sway(p, t, period, amp, k=1, lag=0.0, extra=None):
    """Branches swaying in the wind / with the body: outer segments larger and later (a wave out to the twigs).
    `period` is the loop length; k integer harmonics keep the loop seamless."""
    for b in CROWN:
        a1, a2 = limb_axes(b)
        ph = PHASE[b] + lag * OUTER[b] * 2.0
        s = amp * OUTER[b] * (extra.get(b, 1.0) if extra else 1.0)
        p.rot(b, a1, s * math.sin(TAU * k * t / period + ph))
        p.rot(b, a2, 0.6 * s * math.sin(TAU * k * t / period + ph * 1.7 + 0.8))


def shake(p, t, t0, amp, freq=3.2, decay=3.0):
    """Leaves and twigs shiver after a blow or an impact."""
    for b in CROWN + ["Arm_L_03", "Arm_L_02"]:
        a1, a2 = limb_axes(b)
        o = OUTER.get(b, 0.8)
        p.rot(b, a1, amp * o * ring(t, t0 + 0.03 * PHASE.get(b, 1.0), freq * (1.0 + 0.07 * PHASE.get(b, 1.0)), decay))
        p.rot(b, a2, 0.5 * amp * o * ring(t, t0 + 0.05, freq * 1.3, decay))


# ------------------------------------------------------------------ clips
def idle(t, T):
    p = P()
    w = TAU * t / T
    # slow breathing creak: the trunk leans and the maw opens a little
    p.pitch("Trunk", 0.9 * math.sin(w)).roll("Trunk", 0.6 * math.sin(w + 1.3))
    p.pitch("Head", 1.6 + 1.6 * math.sin(w - 0.7)).roll("Head", 0.8 * math.sin(w + 2.0)).yaw("Head", 1.5 * math.sin(w + 0.4))
    p.pitch("Jaw", -0.25 * math.sin(w - 0.7))
    # the hanging arm sways and its twig hand flexes
    p.roll("Arm_L_01", 2.5 * math.sin(w + 0.5)).yaw("Arm_L_01", 2.0 * math.sin(w + 1.6))
    p.roll("Arm_L_02", 3.0 * math.sin(w + 1.1)).yaw("Arm_L_02", 2.0 * math.sin(w + 2.2))
    p.roll("Arm_L_03", 4.0 * math.sin(2 * w + 1.5))
    p.pitch("Arm_R_01", 2.0 * math.sin(w + 0.9)).roll("Arm_R_01", -1.5 * math.sin(w + 2.4))
    crown_sway(p, t, T, 2.6, k=1)
    crown_sway(p, t, T, 1.0, k=3, lag=0.5)
    # root tips tighten their grip with the breath (planted: tiny)
    for leg in LEG_AZ:
        p.rot(f"Root_{leg}_02", lift_axis(leg), 0.8 * math.sin(w + LEG_AZ[leg] / 40.0))
    return p


def alert(t, T):
    p = P()
    a = smoother(t / 0.7)
    # straightens, rises on its roots, the maw parts, the arms come up; the crown shivers
    p.move("Base", (0.0, 0.04 * a, 0.0))
    p.pitch("Trunk", -2.0 * a).pitch("Head", 5.0 * a + 1.5 * ring(t, 0.35, 1.3, 2.5))
    p.yaw("Head", keys([(0, 0), (0.5, 7), (1.0, -3), (1.4, 0)], t))
    p.pitch("Jaw", 2.0 * a)
    p.roll("Arm_L_01", 14.0 * a).yaw("Arm_L_01", -8.0 * a).roll("Arm_L_02", 9.0 * a).roll("Arm_L_03", 12.0 * a)
    p.pitch("Arm_R_01", -7.0 * a).roll("Arm_R_01", -4.0 * a)
    for leg in LEG_AZ:
        p.rot(f"Root_{leg}_02", lift_axis(leg), -2.0 * a)    # grip
    shake(p, t, 0.25, 4.0, freq=3.5, decay=2.2)
    crown_sway(p, t, 4.0, 1.2 * a, k=1)
    return p


def turn(t, T, sign):
    """In-place turn by 45 deg: the controller turns the body (motion yaw). Each root keeps a footprint on the
    ground; planted roots counter-rotate by the controller yaw, group A swings to its final footprint in the
    first half, group B in the second; the trunk and head lead into the turn."""
    p = P()
    total = 45.0 * sign
    yc = total * smoother(t / T)
    for grp, (s0, s1) in ((GROUP_A, (0.04, 0.5)), (GROUP_B, (0.5, 0.96))):
        u = (t / T - s0) / (s1 - s0)
        foot = total * smoother(u)
        lft = 10.0 * math.sin(math.pi * u) if 0.0 < u < 1.0 else -2.0 * bump(t, 0.0, T)
        for leg in grp:
            p.rot(f"Root_{leg}_01", lift_axis(leg), lft)
            p.rot(f"Root_{leg}_01", (0, 1, 0), foot - yc)
            p.rot(f"Root_{leg}_02", lift_axis(leg), 0.8 * lft)
    lead = 7.0 * sign * bump(t, 0.0, T * 0.85)
    p.yaw("Trunk", lead).yaw("Head", 0.8 * lead + 3.0 * sign * bump(t, 0.15, T))
    p.roll("Base", -1.5 * sign * bump(t, 0.1, T * 0.9))
    p.pitch("Jaw", 1.5 * bump(t, 0.0, T))
    p.yaw("Arm_L_01", -7.0 * sign * bump(t, 0.2, T)).roll("Arm_L_02", 4.0 * bump(t, 0.3, T))
    crown_sway(p, t, T, 2.0, k=1, lag=0.6)
    shake(p, t, 0.2, 1.5, freq=2.5, decay=2.0)
    p.motion_yaw = yc
    return p


def roar(t, T):
    p = P()
    # gather (0-0.4), arch back with the maw wide open (0.4-0.8), thrash (0.8-1.6), settle
    arch = keys([(0, 0), (0.35, -0.25), (0.8, 1.0), (1.55, 1.0), (2.1, 0.25), (T, 0)], t)
    arch = float(arch)
    p.move("Base", (0.0, 0.05 * max(arch, 0), 0.0))
    p.pitch("Base", 1.0 * arch)
    p.pitch("Trunk", 3.0 * arch).pitch("Head", 10.0 * arch + 1.5 * ring(t, 0.8, 2.2, 1.6))
    p.yaw("Head", 3.0 * math.sin(TAU * 1.1 * t) * bump(t, 0.7, 1.9))
    p.pitch("Jaw", 4.0 * max(arch, 0))
    # arms flung wide and up
    p.roll("Arm_L_01", 32.0 * max(arch, 0)).yaw("Arm_L_01", 12.0 * max(arch, 0))
    p.roll("Arm_L_02", 14.0 * max(arch, 0) + 4.0 * ring(t, 0.85, 1.6, 1.8))
    p.roll("Arm_L_03", 18.0 * max(arch, 0) + 6.0 * ring(t, 0.9, 2.0, 1.8))
    p.pitch("Arm_R_01", -6.0 * max(arch, 0)).roll("Arm_R_01", -18.0 * max(arch, 0))
    p.roll("Arm_R_02", -8.0 * max(arch, 0))
    # roots clench: the outer roots rise and claw back down
    for leg in LEG_AZ:
        p.rot(f"Root_{leg}_02", lift_axis(leg), 9.0 * bump(t, 0.5, 1.7) * (1 if leg in GROUP_A else 0.7))
    # the crown thrashes
    thrash = bump(t, 0.6, 2.2)
    for b in CROWN:
        a1, a2 = limb_axes(b)
        o = OUTER[b]
        p.rot(b, a1, 5.0 * o * max(arch, 0) + 7.0 * o * thrash * math.sin(TAU * 2.4 * t + PHASE[b]))
        p.rot(b, a2, 5.0 * o * thrash * math.sin(TAU * 1.7 * t + 1.3 * PHASE[b]))
    shake(p, t, 0.75, 2.5, freq=4.0, decay=1.5)
    return p


def attack_slam(t, T):
    """Branch-fist slam: the long left arm is hauled up high and back over the crown while the trunk twists away,
    then the trunk unwinds and the arm comes down forward onto the ground in front-left (twig fist first);
    the leaves shake on impact and the arm drags back up."""
    p = P()
    tc = CONTACT["attack_slam"]
    up = float(keys([(0, 0), (0.4, 0.55), (0.78, 1.0), (0.86, 1.0), (tc - 0.07, 0.15), (tc, -1.0), (tc + 0.22, -0.95),
                     (1.55, -0.3), (T, 0)], t))
    fwd = float(keys([(0, 0), (0.45, -0.6), (0.8, -1.0), (0.88, -0.95), (tc - 0.06, 0.6), (tc, 1.0), (tc + 0.25, 0.95),
                      (1.6, 0.3), (T, 0)], t))
    twist = float(keys([(0, 0), (0.75, 1.0), (0.88, 1.0), (tc - 0.03, -0.7), (tc + 0.06, -1.0), (1.5, -0.35), (T, 0)], t))
    lean = float(keys([(0, 0), (0.75, 1.0), (0.88, 1.0), (tc, -1.0), (tc + 0.4, -0.85), (1.7, -0.1), (T, 0)], t))
    p.yaw("Trunk", 8.0 * twist).yaw("Head", 5.0 * twist)
    p.pitch("Trunk", 4.0 * lean).pitch("Head", 7.0 * lean + 2.5 * ring(t, tc, 2.5, 3.0))
    p.roll("Base", 1.5 * lean).pitch("Base", 1.0 * lean)
    p.move("Base", (0.0, 0.04 * max(lean, 0), 0.0))
    p.pitch("Jaw", 3.0 * max(lean, 0) - 1.5 * bump(t, tc, tc + 0.3))
    # the arm: up (roll +) and back (yaw +) at the top of the windup, forward (yaw -) and down (roll -) at contact
    p.roll("Arm_L_01", 58.0 * max(up, 0) - 40.0 * max(-up, 0)).yaw("Arm_L_01", 26.0 * max(-fwd, 0) - 70.0 * max(fwd, 0))
    p.roll("Arm_L_02", 14.0 * max(up, 0) - 12.0 * max(-up, 0) + 4.0 * ring(t, tc, 3.0, 4.0))
    p.yaw("Arm_L_02", -12.0 * max(fwd, 0))
    p.roll("Arm_L_03", 20.0 * max(up, 0) - 30.0 * max(-up, 0) + 6.0 * ring(t, tc + 0.02, 3.2, 3.5))
    # the right arm counters, the roots brace
    p.pitch("Arm_R_01", 9.0 * lean).roll("Arm_R_01", -7.0 * max(up, 0))
    for leg in ("FL", "L", "BL"):
        p.rot(f"Root_{leg}_02", lift_axis(leg), -3.0 * bump(t, 0.5, 1.6))
    for leg in ("FR", "R", "BR"):
        p.rot(f"Root_{leg}_02", lift_axis(leg), 3.0 * bump(t, 0.4, 1.4))
    crown_sway(p, t, T, 1.6, k=1, lag=0.6)
    shake(p, t, tc, 5.0, freq=3.4, decay=2.6)
    return p


def attack_roots(t, T):
    """Special (shockwave): rears up on its anchor roots, tears the others half out of the ground, then slams
    everything down - trunk, arms and roots - and the outer roots burst up through the earth around it. The anchor
    roots (the two that rest on the ground, PINNED_ROOTS) hold their footprints throughout: the oak never floats."""
    p = P()
    tc = CONTACT["attack_roots"]
    rear = float(keys([(0, 0), (0.6, 0.55), (1.15, 1.0), (tc - 0.08, 0.8), (tc, -0.55), (tc + 0.3, -0.45),
                       (2.2, -0.05), (T, 0)], t))
    rr = max(rear, 0.0)
    p.pitch("Base", 2.5 * rear)
    p.pitch("Trunk", 4.0 * rear).pitch("Head", 9.0 * rear + 3.0 * ring(t, tc, 2.2, 2.5))
    p.pitch("Jaw", 7.0 * rr - 3.0 * bump(t, tc, tc + 0.25))
    # both arms up high, then down
    p.roll("Arm_L_01", 40.0 * rr - 18.0 * max(-rear, 0)).yaw("Arm_L_01", -20.0 * max(-rear, 0))
    p.roll("Arm_L_02", 15.0 * rr + 5.0 * ring(t, tc, 2.8, 3.0)).roll("Arm_L_03", 20.0 * rr - 10.0 * max(-rear, 0))
    p.pitch("Arm_R_01", 18.0 * rr - 40.0 * max(-rear, 0)).roll("Arm_R_01", -12.0 * rr)
    p.pitch("Arm_R_02", -12.0 * max(-rear, 0))
    # roots: lifted (torn up) while rearing, stamped down at contact, then the outer roots erupt
    erupt = float(keys([(0, 0), (tc, 0), (tc + 0.12, 1.0), (tc + 0.45, 0.85), (2.3, 0.1), (T, 0)], t))
    for i, leg in enumerate(LEG_AZ):
        if leg in PINNED_ROOTS:
            continue          # these stay on the ground (pinned in sample())
        d = 0.03 * i
        root_leg(p, leg, lift=6.0 * erupt + 11.0 * float(keys([(0, 0), (0.7 + d, 0.6), (1.15, 1.0), (tc - 0.05, 0.9), (tc + d, -0.15),
                                                  (tc + 0.4, 0.0), (T, 0)], t)),
                 curl=14.0 * rr + 46.0 * erupt * (1.0 if i % 2 == 0 else 0.75))
    for b in CROWN:
        a1, a2 = limb_axes(b)
        p.rot(b, a1, 3.0 * OUTER[b] * rear)
    shake(p, t, tc, 6.0, freq=3.0, decay=2.2)
    crown_sway(p, t, T, 1.0, k=1, lag=0.5)
    return p


def hit(t, T):
    p = P()
    h = ring(t, 0.06, 1.4, 4.5)
    p.pitch("Trunk", 6.0 * h).pitch("Head", 8.0 * ring(t, 0.09, 1.5, 4.0)).roll("Head", -3.0 * ring(t, 0.1, 1.7, 4.0))
    p.yaw("Head", 3.0 * ring(t, 0.08, 1.2, 4.0))
    p.roll("Arm_L_01", 7.0 * ring(t, 0.1, 1.6, 4.0)).roll("Arm_L_02", 6.0 * ring(t, 0.14, 1.8, 3.5))
    p.pitch("Arm_R_01", 5.0 * ring(t, 0.1, 1.5, 4.0))
    p.pitch("Jaw", -1.0 * ring(t, 0.06, 2.0, 5.0))
    shake(p, t, 0.08, 9.0, freq=3.8, decay=3.2)
    return p


def death(t, T):
    """Creaks and shudders, a crack, then it topples onto its right flank, rolling about the edge of its trunk
    base: the left roots and the ground jaw tear out of the earth, the right roots fold flat under it, the crown
    crashes down, bounces and settles. Nothing ends below the ground (per-frame contact, build.py)."""
    p = P()
    shud = (0.8 * math.sin(TAU * 7.0 * t) + 0.5 * math.sin(TAU * 11.0 * t + 1.0)) * bump(t, 0.0, 0.8)
    p.roll("Trunk", 0.9 * shud).pitch("Head", -3.0 * smooth(t / 0.6) + 0.8 * shud)
    p.roll("Arm_L_01", -8.0 * smooth(t / 0.7)).roll("Arm_L_02", -6.0 * smooth(t / 0.8))
    crack = ring(t, 0.75, 2.5, 5.0)
    p.roll("Trunk", 2.5 * crack).pitch("Head", 2.0 * crack)
    tg = GROUND["death"]
    fall = float(keys([(0, 0), (0.75, 0.0), (1.0, 0.05), (1.4, 0.3), (tg, 1.0), (tg + 0.17, 0.95), (tg + 0.4, 1.0),
                       (tg + 0.58, 0.985), (tg + 0.8, 1.0), (T, 1.0)], t))
    ang = DEATH_ROLL * fall
    twist = -8.0 * fall
    p.roll("Base", ang).yaw("Base", twist)
    from kcommon import q_to_mat
    Rm = q_to_mat(p.q.get("Base", np.array([0.0, 0, 0, 1])))
    base0 = R.HEAD[R.INDEX["Base"]]
    p.move("Base", DEATH_PIVOT + Rm @ (base0 - DEATH_PIVOT) - base0)
    land = ring(t, tg, 2.0, 3.2)
    lean = smooth((t - 1.0) / (tg - 1.0))
    # the trunk and head sag onto the ground, the crown flexes as it lands and whips back
    p.roll("Trunk", 4.0 * lean + 2.0 * land).roll("Head", 5.0 * lean + 3.0 * land).pitch("Head", -6.0 * lean)
    for b in CROWN:
        a1, a2 = limb_axes(b)
        o = OUTER[b]
        p.rot(b, a1, 7.0 * o * land)
        p.rot(b, a2, 4.0 * o * ring(t, tg + 0.05, 1.6, 2.5))
    p.roll("Arm_R_01", -22.0 * lean).pitch("Arm_R_01", 10.0 * lean + 4.0 * land)
    p.roll("Arm_L_01", -16.0 * lean + 6.0 * land).roll("Arm_L_02", -8.0 * lean + 5.0 * ring(t, tg + 0.05, 2.2, 3.0))
    p.roll("Crown_Hang", -18.0 * lean)
    # roots: the right ones fold flat (they hinge with the roll), the left ones and the jaw tear out and hang
    tear = smooth((t - 0.9) / (tg - 0.9))
    for leg in ("R", "FR", "BR"):
        root_leg(p, leg, lift=ang * 1.05, curl=12.0 * tear)
    for leg in ("L", "FL", "BL", "B"):
        root_leg(p, leg, lift=-16.0 * tear + 5.0 * land, curl=-20.0 * tear + 6.0 * land)
    p.pitch("Jaw", 6.0 * tear).roll("Jaw", 10.0 * tear + 3.0 * land)
    shake(p, t, tg, 5.0, freq=3.0, decay=2.4)
    return p


DEATH_ROLL = 82.0
DEATH_PIVOT = np.array([-0.4, 0.0, 1.35])
PINNED_ROOTS = ("BL", "FR")
# standing clips whose body moves enough to drag the two roots that rest on the soil: those roots stay pinned
ANCHORED = ("attack_roots", "attack_slam", "roar", "alert")
SPEED = {"walk": 0.45, "run": 0.75}     # = gait.GAITS speeds
EVENTS = {}
CONTACT = {"attack_slam": 31 / FPS, "attack_roots": 42 / FPS}
GROUND = {"death": 64 / FPS}

# name: (fn, frames, loop)
CLIPS = {
    "idle": (idle, 120, True),
    "walk": (None, 60, True),      # gait.py (root IK on the planted contacts)
    "run": (None, 36, True),
    "alert": (alert, 42, False),
    "turn_left": (lambda t, T: turn(t, T, 1.0), 42, False),
    "turn_right": (lambda t, T: turn(t, T, -1.0), 42, False),
    "roar": (roar, 75, False),
    "attack_slam": (attack_slam, 60, False),
    "attack_roots": (attack_roots, 84, False),
    "hit": (hit, 24, False),
    "death": (death, 120, False),
}


def sample(name):
    """-> list of pose arrays for frames 0..N (inclusive), and the controller yaw (turns) per frame.
    walk / run and the root pins of attack_roots need the contact vertices (rootik.prepare) first."""
    if name in ("walk", "run"):
        import gait
        poses, EVENTS[name] = gait.sample(name)
        return poses, [None] * len(poses)
    fn, frames, loop = CLIPS[name]
    T = frames / FPS
    poses, yaw = [], []
    for f in range(frames + 1):
        t = f / FPS
        pp = fn(t, T)
        poses.append(pp.arrays())
        yaw.append(getattr(pp, "motion_yaw", None))
    if name in ANCHORED and rootik.CONTACT:
        # the anchor roots hold their footprints (where they rest in idle) through the whole clip
        rest = kskel.identity_pose()
        # BL: all of it that rests on the soil (its foot is part of the root plate); FR: its outer root (the rest of
        # it is shared with the ground jaw, which opens and shuts in these clips)
        held = {"BL": rootik.resting("BL"), "FR": rootik.CONTACT["FR"]}
        P0, J0, W0 = rootik._MESH["P"], rootik._MESH["J"], rootik._MESH["W"]
        home = {leg: kskel.skin(P0[v], J0[v], W0[v], rest) for leg, v in held.items()}
        x = None
        for pose in poses:
            x, _ = rootik.pin_many(pose, home, x, use_clear=False, contacts=held)
            for leg, a in x.items():
                rootik.apply(pose, leg, a)
    return poses, yaw
