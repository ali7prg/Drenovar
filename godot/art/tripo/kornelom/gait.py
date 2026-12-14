"""Kornelom root walk: planted roots stay where they touched the ground (root IK on the mesh contacts).

The oak walks on seven root legs. While a leg is planted, the vertices of it that touch the ground are held on their
footprint: the game carries the in-place body forward at speed_mps, so in clip space a footprint moves back at
that speed, and rootik.pin_many solves, frame by frame and for all planted legs together, the root angles (lift and
sweep at the pivot and at the knee) and the small shift of each root on its foot that keep them there, while the
rest of each planted root keeps clear of the soil. A swinging leg lifts and curls; it leaves the ground and lands
at the planted velocity (Hermite ease between lift-off and touch-down), so it never skids on contact.

The root plate stays level and rides a few centimetres up on the roots (its foot shares vertices with every root),
and the trunk above it rocks onto the side that carries (the waddle of a heavy tree). Measured with slide.py:
planted root vertices drift under 1 cm per stance at the clips' speed_mps.
"""
import math
import numpy as np
import rigdef as R
import kskel
import rootik
import clips as C

FPS = C.FPS
TAU = 2 * math.pi
LEGS = [leg for leg, _ in R.ROOT_LEGS]
# plant phase within a step period and stance fraction per leg. A side's roots step together (their outer
# roots share vertices: one planted, the next swinging would drag them): the left roots plant at 0, the right
# ones at 0.5, each stays down a little longer than half a period, so both sides are down at every change of
# weight; the back root (between the two sides) touches down exactly then, twice per period.
PHASE = {"FL": 0.0, "L": 0.0, "BL": 0.0, "FR": 0.5, "R": 0.5, "BR": 0.5, "B": 0.5}
DUTY = {"FL": 0.62, "L": 0.62, "BL": 0.62, "FR": 0.62, "R": 0.62, "BR": 0.62, "B": 0.12}
REPEAT = {"B": 2}          # steps per period (the others: 1)

GAITS = {
    # frames, steps per side per loop, speed (m/s), swing lift / curl (deg), trunk rock / lean (deg), crown and arm
    # sway (deg), heave of the trunk, root plate clearance (m)
    "walk": dict(frames=60, K=2, speed=0.45, lift=12.0, curl=16.0, rock=3.2, lean=2.0, crown=2.4, arm=6.0, heavy=1.0, clear=0.05),
    "run": dict(frames=36, K=3, speed=0.75, lift=16.0, curl=20.0, rock=4.2, lean=6.0, crown=4.5, arm=10.0, heavy=1.8, clear=0.12),
}


def body(t, T, g):
    """The in-place body without its roots (settled on the ground)."""
    p = C.P()
    K = g["K"]
    w = TAU * K * t / T                      # one rock per step period
    rock, lean, heavy = g["rock"], g["lean"], g["heavy"]
    load = math.sin(w + 1.15)                # +1 while the left roots carry (they plant at phase 0)
    # The root plate itself stays level and still (the planted roots and the trunk's foot share its vertices);
    # it rides up on the roots, clear of the soil, and the trunk above it does the rocking.
    p.move("Base", (0.0, g["clear"], 0.0))
    p.pitch("Base", -0.3 * lean)
    p.pitch("Jaw", 5.0)
    p.roll("Trunk", -rock * load).pitch("Trunk", -0.6 * lean + 0.9 * heavy * math.sin(2 * w - 0.4))
    p.yaw("Trunk", 0.5 * rock * math.sin(w + 0.2))
    p.roll("Head", 0.5 * rock * math.sin(w - 0.4)).pitch("Head", -0.4 * lean + 1.6 + 1.2 * heavy * math.sin(2 * w - 1.1))
    p.yaw("Head", 0.7 * rock * math.sin(w - 1.0))
    a = g["arm"]
    p.yaw("Arm_L_01", -a * math.sin(w + 0.1)).roll("Arm_L_01", 0.5 * a * math.sin(2 * w - 1.0))
    p.yaw("Arm_L_02", -0.6 * a * math.sin(w - 0.5)).roll("Arm_L_02", 0.7 * a * math.sin(2 * w - 1.4))
    p.roll("Arm_L_03", 0.9 * a * math.sin(2 * w - 1.9))
    p.pitch("Arm_R_01", 0.6 * a * math.sin(w + 3.1)).roll("Arm_R_01", -0.4 * a * math.sin(2 * w - 0.6))
    C.crown_sway(p, t, T, g["crown"], k=2 * K, lag=0.8)
    C.crown_sway(p, t, T, g["crown"] * 0.6, k=K, lag=0.3)
    pose = p.arrays()
    rootik.settle(pose)
    return pose


def schedule(g, leg):
    """Plant frames (and lift-off frames) of a leg over one loop, cyclic."""
    n = g["frames"]
    rep = REPEAT.get(leg, 1)
    per = n / (g["K"] * rep)
    out = []
    for k in range(g["K"] * rep):
        f0 = (PHASE[leg] * rep % 1.0 + k) * per
        f1 = f0 + DUTY[leg] * rep * per
        out.append((f0, f1))
    return out


def stance_of(g, leg, f):
    """(stance index, fraction through it) if the leg is planted at frame f, else None."""
    n = g["frames"]
    for k, (f0, f1) in enumerate(schedule(g, leg)):
        d = (f - f0) % n
        if d <= (f1 - f0) + 1e-6:
            return k, d / (f1 - f0)
    return None


def sample(name):
    g = GAITS[name]
    n = g["frames"]
    T = n / FPS
    v = g["speed"]
    bodies = [body(f / FPS, T, g) for f in range(n)]
    rest = kskel.identity_pose()
    rootik.settle(rest)
    home = {leg: rootik.contact_points(rest, leg) for leg in LEGS}     # footprints under the settled rest pose
    ang = {leg: np.zeros((n, rootik.NDOF)) for leg in LEGS}

    def pose_at(f):
        p = {"q": bodies[f]["q"].copy(), "t": bodies[f]["t"].copy()}
        for leg in LEGS:
            rootik.apply(p, leg, ang[leg][f])
        return p

    def solve_stances(passes):
        """Every frame: all planted legs together (their roots share vertices), warm-started from the last frame."""
        for _ in range(passes):
            prev = {}
            for f in range(n):
                tg = {}
                for leg in LEGS:
                    st = stance_of(g, leg, f)
                    if st is None:
                        continue
                    k, u = st
                    f0, f1 = schedule(g, leg)[k]
                    stance_t = (f1 - f0) / FPS
                    tg[leg] = home[leg] + np.array([v * stance_t * (0.5 - u), 0.0, 0.0])
                if not tg:
                    continue
                base = {"q": bodies[f]["q"].copy(), "t": bodies[f]["t"].copy()}
                for leg in LEGS:
                    if leg not in tg:
                        rootik.apply(base, leg, ang[leg][f])
                x0 = {leg: prev.get(leg, ang[leg][f]) for leg in tg}
                sol, err = rootik.pin_many(base, tg, x0)
                for leg, x in sol.items():
                    ang[leg][f] = x
                prev = sol

    def fill_swings():
        for leg in LEGS:
            sched = schedule(g, leg)
            for k, (f0, f1) in enumerate(sched):
                n0 = sched[(k + 1) % len(sched)][0] + (n if k + 1 == len(sched) else 0)
                a_lo = int(math.floor(f1)); b_lo = int(math.ceil(n0))
                A = ang[leg][a_lo % n].copy(); B = ang[leg][b_lo % n].copy()
                # leave and arrive at the planted velocity (still in the world): a root that reached its footprint
                # at rest in clip space would land sliding forward with the body
                dA = ang[leg][a_lo % n] - ang[leg][(a_lo - 1) % n]
                dB = ang[leg][(b_lo + 1) % n] - ang[leg][b_lo % n]
                L = b_lo - a_lo
                for fi in range(a_lo + 1, b_lo):
                    s = (fi - a_lo) / L
                    h00, h10 = 2 * s ** 3 - 3 * s ** 2 + 1, s ** 3 - 2 * s ** 2 + s
                    h01, h11 = -2 * s ** 3 + 3 * s ** 2, s ** 3 - s ** 2
                    x = h00 * A + h10 * L * dA + h01 * B + h11 * L * dB
                    x[0] += g["lift"] * math.sin(math.pi * s) ** 0.8
                    x[2] += g["curl"] * math.sin(math.pi * min(1.0, s * 1.1)) ** 1.2
                    ang[leg][fi % n] = x
    fill_swings()             # (swinging legs first at rest, so the planted ones are solved beside them)
    solve_stances(1)
    fill_swings()
    solve_stances(1)          # again with the swinging roots where they now are (the root sectors blend a little)
    fill_swings()
    poses = [pose_at(f) for f in range(n)] + [pose_at(0)]
    events = []
    for leg in LEGS:
        for f0, _ in schedule(g, leg):
            fr = int(round(f0)) % n
            events.append({"event": "footstep", "frame": fr, "time": fr / FPS, "foot": "root_" + leg.lower()})
    events.sort(key=lambda e: (e["frame"], e["foot"]))
    return poses, events
