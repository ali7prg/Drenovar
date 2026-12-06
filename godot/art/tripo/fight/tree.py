"""Древний Корнелом (walking ancient oak, own rig): fight clips on the runtime rig.

Same conventions as the quadrupeds (core.Body: virtual rotations in the creature frame over the idle's frame 0),
with the oak's own parts: Base (root plate), Trunk, Head (maw, crest, crown junction), Jaw (the toothed root ridge
in front of the maw), Arm_L (the long hanging limb with the twig fist), Arm_R (the limb rising behind the crest),
the crown limbs and seven root legs. A limb is turned about its own axes: `lift` raises its tip (about
dir x up), `swing` turns it about the vertical (+ toward the front). The root plate never moves in an attack, so
the two roots resting on the soil (BL, FR) stay exactly on their footprints; the free roots lift, claw and dig.
Limbs that would go into the ground are turned up onto it per frame (the slam's fist lands exactly on the
floor; in the death the crown and arms come to rest on it).
"""
import numpy as np

from core import Keys, I4, q_mul, q_conj, q_rotate, q_normalize, q_euler, unit, bump, ease, FPS
from qmath import q_axis
from death import world_lift_rot, pre_world

ROOTS = ("FL", "L", "BL", "B", "BR", "R", "FR")
PINNED = ("BL", "FR")
CROWN = ["Crown_L_01", "Crown_L_02", "Crown_L_03", "Crown_L_04", "Crown_B_01", "Crown_B_02", "Crown_B_03",
         "Crown_Hang", "Arm_R_02", "Arm_R_03"]
OUTER = {"Crown_L_01": 0.5, "Crown_B_01": 0.5, "Crown_L_02": 0.8, "Crown_L_03": 1.0, "Crown_L_04": 1.0,
         "Crown_B_02": 1.0, "Crown_B_03": 1.0, "Crown_Hang": 1.2, "Arm_R_02": 0.6, "Arm_R_03": 0.9}
PHASE = {b: 0.9 * i for i, b in enumerate(CROWN)}
TAU = 2 * np.pi


def ring(fr, f0, freq, decay, amp=1.0):
    """Damped oscillation starting at frame f0 (freq in Hz, decay per second)."""
    if fr < f0:
        return 0.0
    t = (fr - f0) / FPS
    return amp * np.sin(TAU * freq * t) * np.exp(-decay * t)


class Tree:
    def __init__(self, body):
        b = self.b = body
        self.axes = {}
        for n in b.names:
            i = b.ix[n]
            kids = [j for j, p in enumerate(b.par) if p == i]
            if kids:
                d = b.P0[kids[0]] - b.P0[i]
            else:
                d = b.P0[i] - b.P0[b.par[i]]
            d = unit(d)
            a = np.cross(d, [0.0, 1.0, 0.0])
            if np.linalg.norm(a) < 1e-3:
                a = np.array([1.0, 0.0, 0.0])
            self.axes[n] = (unit(a), d)

    def limb(self, rot, bone, lift=0.0, swing=0.0):
        """lift: tip up; swing: tip toward the front (+X) about the vertical."""
        a, d = self.axes[bone]
        q = rot.get(bone, I4)
        if lift:
            q = q_mul(q_axis(a, lift), q)
        if swing:
            s = 1.0 if d[2] >= 0 else -1.0       # (Y x d).x = d.z: the turn about +Y that brings the tip forward
            q = q_mul(q_axis([0.0, 1.0, 0.0], s * swing), q)
        rot[bone] = q_normalize(q)

    def root(self, rot, leg, lift=0.0, curl=0.0, sweep=0.0):
        self.limb(rot, f"Root_{leg}_01", lift, sweep)
        self.limb(rot, f"Root_{leg}_02", curl)

    def compose(self, p, fr, extra=None):
        """p: {bp, byw, br, bx, by, bz, tp, ty, tr, hp, hy, hr, jp, jr, aL1, aL1s, aL2, aL3, aR1, aR1s, aR2, aR3,
        crown, cl_<leg>, cc_<leg>} (radians, metres)."""
        g = lambda k: float(p.get(k, 0.0))  # noqa: E731
        rot, off = {}, {}
        rot["Base"] = q_euler(g("bp"), g("byw"), g("br"))
        off["Base"] = np.array([g("bx"), g("by"), g("bz")])
        rot["Trunk"] = q_euler(g("tp"), g("ty"), g("tr"))
        rot["Head"] = q_euler(g("hp"), g("hy"), g("hr"))
        rot["Jaw"] = q_euler(g("jp"), 0.0, g("jr"))
        self.limb(rot, "Arm_L_01", g("aL1"), g("aL1s"))
        self.limb(rot, "Arm_L_02", g("aL2"))
        self.limb(rot, "Arm_L_03", g("aL3"))
        self.limb(rot, "Arm_R_01", g("aR1"), g("aR1s"))
        self.limb(rot, "Arm_R_02", g("aR2"))
        self.limb(rot, "Arm_R_03", g("aR3"))
        for b in CROWN:
            if b.startswith("Crown"):
                self.limb(rot, b, g("crown") * OUTER[b])
        for leg in ROOTS:
            self.root(rot, leg, g("cl_" + leg), g("cc_" + leg))
        if extra:
            for b, q in extra.items():
                rot[b] = q_mul(rot.get(b, I4), q)
        return rot, off

    def crown_sway(self, rot, fr, period, amp, lag=0.0, k=1):
        for b in CROWN:
            ph = PHASE[b] + lag * OUTER[b] * 2.0
            s = amp * OUTER[b]
            self.limb(rot, b, s * np.sin(TAU * k * fr / period + ph), 0.6 * s * np.sin(TAU * k * fr / period + ph * 1.7 + 0.8))

    def shake(self, rot, fr, f0, amp, freq=3.2, decay=3.0):
        """Leaves and twigs shiver after a blow or an impact."""
        for b in CROWN + ["Arm_L_03", "Arm_L_02"]:
            o = OUTER.get(b, 0.8)
            self.limb(rot, b, amp * o * ring(fr, f0 + 1.0 * PHASE.get(b, 1.0), freq * (1.0 + 0.07 * PHASE.get(b, 1.0)), decay),
                      0.5 * amp * o * ring(fr, f0 + 1.5, freq * 1.3, decay))

    # ------------------------------------------------------------------ baking with ground contact
    def bake(self, N, pose_fn, contact=None, settle=None, clear=0.02, lift_fn=None, hold=0, roots=False, despike_deg=None,
             despike_last=None, root_clear=None):
        """pose_fn(fr) -> (rot, off). Per frame: limbs (arms, crown) turned up wherever they go under the floor;
        `settle` {chain_root: (f0, f1)}: from f1 on that limb is brought down onto the floor (eased in from f0).
        roots: True (every root) or a list of roots corrected the same way (with root_clear, default clear).
        lift_fn(fr, T, R) -> lift of the whole model (death)."""
        b = self.b
        T_out, R_out = [], []
        chains = {"Arm_L_01": ("Arm_L_01", "Arm_L_02", "Arm_L_03"), "Arm_R_01": ("Arm_R_01", "Arm_R_02", "Arm_R_03"),
                  "Crown_L_01": ("Crown_L_01", "Crown_L_02", "Crown_L_03", "Crown_L_04"),
                  "Crown_B_01": ("Crown_B_01", "Crown_B_02", "Crown_B_03", "Crown_Hang")}
        limit = {}
        if roots:
            for leg in (ROOTS if roots is True else roots):
                chains[f"Root_{leg}_01"] = (f"Root_{leg}_01", f"Root_{leg}_02")
                limit[f"Root_{leg}_01"] = clear if root_clear is None else root_clear
        masks = {}
        for root, bones in chains.items():
            ids = [b.ix[n] for n in bones]
            masks[root] = [np.isin(m["dom"], ids) for m in b.rig.meshes]
        settle = settle or {}
        for fr in range(N + 1):
            rot, off = pose_fn(fr)
            T, R, P, Q = b.solve(rot, off)
            lift = lift_fn(fr, T, R) if lift_fn else 0.0
            if lift:
                T = b.lift_root(T, lift)
            for root in chains:
                win = settle.get(root)
                for it in range(4):
                    Ps = b.skin(T, R)
                    best, pt = 1e9, None
                    for Pm, mk in zip(Ps, masks[root]):
                        if mk.any():
                            j = np.nonzero(mk)[0][int(np.argmin(Pm[mk, 1]))]
                            if Pm[j, 1] < best:
                                best, pt = float(Pm[j, 1]), Pm[j].copy()
                    need = limit.get(root, clear) - best
                    if need < 0:
                        w = 0.0 if win is None else ease((fr - win[0]) / float(max(1, win[1] - win[0])))
                        need *= w
                    if abs(need) < 0.003 or pt is None:
                        break
                    Pw = b.sk.fk(T, R)
                    Rw = world_lift_rot(Pw[b.ix[root]][:3, 3], pt, need)
                    par = b.par[b.ix[root]]
                    Vpar = q_mul(Q[par], q_conj(b.B[par]))
                    rot[root] = pre_world(Vpar, Rw, rot.get(root, I4))
                    T, R, P, Q = b.solve(rot, off)
                    if lift:
                        T = b.lift_root(T, lift)
            T_out.append(T)
            R_out.append(R)
        T_out = np.array(T_out)
        R_out = np.array(R_out)
        if despike_deg:
            from death import despike
            R_out = despike(R_out, list(range(b.J)), despike_last or (N - hold if hold else N), max_deg=despike_deg)
        if hold:
            for k in range(N - hold + 1, N + 1):
                T_out[k] = T_out[N - hold]
                R_out[k] = R_out[N - hold]
        for k in range(1, len(R_out)):
            flip = np.einsum("ij,ij->i", R_out[k], R_out[k - 1]) < 0
            R_out[k][flip] *= -1
        return {"T": T_out, "R": R_out, "frames": N, "ik_err": {}}


def rig(body):
    return Tree(body)


D = np.radians


def attack_slam(t):
    """60 f: windup 0-26, whoosh 27, contact = dust 31, recovery 38. The long twig-fisted arm is hauled up high
    and back over the crown while the trunk leans back and twists away, the maw gapes, the rising arm lifts too;
    a held instant at the top; then the trunk whips forward and round and both arms come down: the fist swings
    in front of the trunk and smashes into the ground ahead of it on frame 31, the trunk bowed hard over it, the maw snapping shut; the crown thrashes, the arm
    lies a moment, drags back up and the oak settles."""
    N = 60
    k = Keys({
        "tp": [(0, 0.0), (10, D(6)), (22, D(13)), (26, D(12)), (29, D(-20)), (31, D(-50)), (34, D(-46)), (38, D(-38)),
               (46, D(-12)), (60, 0.0)],
        "ty": [(0, 0.0), (12, D(-7)), (24, D(-13)), (26, D(-12)), (31, D(6)), (36, D(5)), (48, D(1)), (60, 0.0)],
        "tr": [(0, 0.0), (22, D(5)), (31, D(-7)), (40, D(-2)), (60, 0.0)],
        "hp": [(0, 0.0), (10, D(8)), (22, D(17)), (26, D(16)), (30, D(-12)), (32, D(-22)), (38, D(-14)), (50, 0.0)],
        "hy": [(0, 0.0), (22, D(-5)), (31, D(6)), (45, 0.0)],
        "jp": [(0, 0.0), (14, D(4)), (24, D(7)), (30, D(5)), (32, D(-3)), (38, 0.0)],
        "aL1": [(0, 0.0), (8, D(25)), (18, D(62)), (24, D(74)), (26, D(72)), (28, D(50)), (29, D(36)), (31, D(20)),
                (37, D(16)), (46, D(4)), (60, 0.0)],
        "aL1s": [(0, 0.0), (10, D(-12)), (22, D(-26)), (26, D(-24)), (28, D(30)), (29, D(64)), (31, D(105)), (38, D(96)),
                 (48, D(40)), (60, 0.0)],
        "aL2": [(0, 0.0), (18, D(16)), (26, D(18)), (29, D(22)), (31, D(40)), (40, D(22)), (60, 0.0)],
        "aL3": [(0, 0.0), (18, D(22)), (26, D(24)), (29, D(0)), (31, D(10)), (40, D(4)), (60, 0.0)],
        "aR1": [(0, 0.0), (14, D(14)), (24, D(26)), (27, D(18)), (31, D(-26)), (38, D(-20)), (50, D(-4)), (60, 0.0)],
        "aR1s": [(0, 0.0), (24, D(-14)), (31, D(28)), (40, D(14)), (60, 0.0)],
        "aR2": [(0, 0.0), (24, D(10)), (31, D(-12)), (40, D(-4)), (60, 0.0)],
        "crown": [(0, 0.0), (22, D(5)), (29, D(4)), (32, D(-8)), (40, D(-2)), (60, 0.0)],
        "cc_FL": [(0, 0.0), (18, D(-4)), (31, D(-6)), (45, 0.0)], "cc_L": [(0, 0.0), (18, D(-4)), (31, D(-6)), (45, 0.0)],
        "cl_R": [(0, 0.0), (14, D(6)), (31, D(-3)), (42, 0.0)], "cl_BR": [(0, 0.0), (14, D(5)), (31, D(-3)), (42, 0.0)],
        "cl_B": [(0, 0.0), (20, D(5)), (31, D(-2)), (44, 0.0)],
    })

    def pose(fr):
        p = k(fr)
        rot, off = t.compose(p, fr)
        t.crown_sway(rot, fr, N, D(1.4), lag=0.6)
        t.shake(rot, fr, 31, D(6.5), freq=3.4, decay=2.4)
        t.limb(rot, "Head", D(2.5) * ring(fr, 31, 2.5, 3.0))
        return rot, off
    return t.bake(N, pose, roots=PINNED, root_clear=0.0)


def attack_roots(t):
    """84 f: roots_tear 18, contact = shockwave = dust 42, roots_erupt 45, recovery 50. The oak gathers, leaning
    back, arms rising; on frame 18 its free roots tear up out of the earth with a jolt that runs up the trunk; it
    rears, arched back, arms high and wide, maw agape, roots writhing in the air; then everything comes down at once
    on frame 42 - trunk bowed, arms flung down, roots driven down onto the soil - and three frames later the outer root
    ends burst up out of the ground around it; a long settle with the crown still shivering. The two roots that rest
    on the soil (BL, FR) and the root plate never move."""
    N = 84
    free = [r for r in ROOTS if r not in PINNED]
    k = Keys({
        "tp": [(0, 0.0), (14, D(6)), (18, D(10)), (24, D(13)), (34, D(15)), (38, D(12)), (40, D(-6)), (42, D(-16)),
               (47, D(-13)), (58, D(-4)), (84, 0.0)],
        "tr": [(0, 0.0), (18, D(-3)), (30, D(3)), (42, D(-2)), (60, 0.0)],
        "hp": [(0, 0.0), (14, D(6)), (18, D(12)), (26, D(17)), (36, D(18)), (40, D(-4)), (42, D(-14)), (48, D(-10)),
               (62, D(-2)), (84, 0.0)],
        "hy": [(0, 0.0), (20, D(4)), (30, D(-4)), (38, D(2)), (50, 0.0)],
        "jp": [(0, 0.0), (16, D(3)), (22, D(8)), (36, D(9)), (40, D(4)), (42, D(-3)), (50, 0.0)],
        "aL1": [(0, 0.0), (14, D(28)), (22, D(52)), (34, D(64)), (38, D(58)), (42, D(-24)), (48, D(-20)), (62, D(-5)),
                (84, 0.0)],
        "aL1s": [(0, 0.0), (22, D(-14)), (36, D(-18)), (42, D(18)), (52, D(8)), (84, 0.0)],
        "aL2": [(0, 0.0), (22, D(14)), (36, D(18)), (42, D(-8)), (55, D(-2)), (84, 0.0)],
        "aL3": [(0, 0.0), (22, D(16)), (36, D(22)), (42, D(-16)), (55, D(-4)), (84, 0.0)],
        "aR1": [(0, 0.0), (14, D(14)), (24, D(26)), (36, D(30)), (40, D(18)), (42, D(-22)), (48, D(-18)), (62, D(-4)),
                (84, 0.0)],
        "aR1s": [(0, 0.0), (24, D(-10)), (42, D(18)), (56, D(4)), (84, 0.0)],
        "aR2": [(0, 0.0), (24, D(10)), (36, D(14)), (42, D(-10)), (56, D(-2)), (84, 0.0)],
        "crown": [(0, 0.0), (24, D(6)), (38, D(6)), (42, D(-9)), (50, D(-3)), (84, 0.0)],
    })
    tear = Keys({"v": [(0, 0.0), (14, 0.15), (17, 0.35), (19, 1.0), (24, 1.15), (34, 1.2), (38, 1.0), (41, -0.2),
                       (42, -0.45), (46, -0.4), (56, -0.1), (84, 0.0)]})
    erupt = Keys({"v": [(0, 0.0), (43, 0.0), (45, 0.7), (47, 1.0), (52, 0.8), (62, 0.2), (76, 0.0), (84, 0.0)]})

    def pose(fr):
        p = k(fr)
        rv = tear(fr)["v"]
        er = erupt(fr)["v"]
        for i, leg in enumerate(free):
            wr = 0.06 * np.sin(TAU * 1.6 * fr / FPS + 1.3 * i) * bump(19, 28, 39, fr)
            p["cl_" + leg] = D(17) * rv + D(5) * er + wr
            p["cc_" + leg] = D(24) * max(rv, 0.0) + D(12) * min(rv, 0.0) + D(44) * er * (1.0 if i % 2 == 0 else 0.75) + 1.5 * wr
        rot, off = t.compose(p, fr)
        t.crown_sway(rot, fr, N, D(1.0), lag=0.5)
        t.shake(rot, fr, 18, D(3.0), freq=4.0, decay=3.0)
        t.shake(rot, fr, 42, D(7.0), freq=3.0, decay=2.0)
        t.limb(rot, "Head", D(3.0) * ring(fr, 42, 2.2, 2.5))
        return rot, off
    # every root stays on (not in) the soil: the resting ones when the trunk drives down on the slam (their skin
    # follows the trunk), the free ones when they are driven back down onto it
    return t.bake(N, pose, roots=True, root_clear=0.003)


def hit(t):
    """24 f, hit on frame 2: the trunk recoils with a creak, the head and maw jerk, the arms jolt, every twig
    shivers; it swings back past its rest and settles."""
    N = 24

    def pose(fr):
        h = ring(fr, 1.0, 1.4, 4.5)
        p = {"tp": D(12.0) * h, "tr": D(-4.5) * ring(fr, 1.5, 1.7, 4.0), "hp": D(14.0) * ring(fr, 2.0, 1.5, 4.0),
             "hr": D(-6.0) * ring(fr, 2.5, 1.7, 4.0), "hy": D(6.0) * ring(fr, 2.0, 1.2, 4.0),
             "aL1": D(14.0) * ring(fr, 2.5, 1.6, 4.0), "aL2": D(10.0) * ring(fr, 3.5, 1.8, 3.5),
             "aR1": D(12.0) * ring(fr, 2.5, 1.5, 4.0), "aR2": D(8.0) * ring(fr, 3.5, 1.8, 3.5),
             "jp": D(-3.0) * ring(fr, 1.5, 2.0, 5.0) + D(5.0) * bump(1, 3, 10, fr)}
        rot, off = t.compose(p, fr)
        t.shake(rot, fr, 2, D(10.0), freq=3.8, decay=3.2)
        return rot, off
    return t.bake(N, pose)


DEATH_PIVOT = np.array([-0.4, 0.0, 1.35])


def death(t):
    """120 f: creak 4, crack 22, collapse 30, roots_tear 36, ground_contact = dust 64, glow_fade 70, dead 120. The oak
    shudders and creaks, its arms and head sag; a crack jolts through the trunk; it starts to lean over to its
    right, slowly, then faster, the left roots and the ground jaw tearing out of the earth and the right ones folding
    flat under it; the crown and trunk crash onto the ground on frame 64 (the real contact), rebound, whip and settle,
    the arms and crown limbs coming to rest along the ground (the upper arm flops over and down onto it);
    leaves shiver a while, then nothing moves."""
    b = t.b
    N = 120
    base0 = b.P0[b.ix["Base"]]
    fall = Keys({"v": [(0, 0.0), (30, 0.0), (34, 0.02), (42, 0.11), (50, 0.30), (57, 0.58), (61, 0.80), (64, 1.0),
                       (67, 0.955), (71, 1.01), (75, 0.993), (80, 1.0), (120, 1.0, "hold")]})
    k = Keys({
        "hp": [(0, 0.0), (18, D(-4)), (22, D(-2)), (40, D(-6)), (64, D(-8)), (120, D(-8), "hold")],
        "aL1": [(0, 0.0), (20, D(-8)), (40, D(-14)), (64, D(-26)), (67, D(-50)), (72, D(-120)), (76, D(-158)),
                (79, D(-150)), (120, D(-152), "hold")],
        "aL2": [(0, 0.0), (20, D(-6)), (64, D(-10)), (120, D(-10), "hold")],
        "aR1": [(0, 0.0), (20, D(-6)), (64, D(-18)), (120, D(-18), "hold")],
        "tr": [(0, 0.0), (40, D(2)), (64, D(5)), (120, D(5), "hold")],
        "hr": [(0, 0.0), (40, D(2)), (64, D(6)), (120, D(6), "hold")],
        "jp": [(0, 0.0), (36, D(2)), (64, D(6)), (120, D(6), "hold")],
        "jr": [(0, 0.0), (36, D(3)), (64, D(10)), (120, D(10), "hold")],
    })

    def pose(fr):
        p = k(fr)
        f = fall(fr)["v"]
        ang = D(80.0) * f
        shud = (0.8 * np.sin(TAU * 7.0 * fr / FPS) + 0.5 * np.sin(TAU * 11.0 * fr / FPS + 1.0)) * bump(0, 10, 26, fr)
        p["tr"] = p.get("tr", 0.0) + D(0.9) * shud + D(3.0) * ring(fr, 22, 2.5, 5.0)
        p["hp"] = p.get("hp", 0.0) + D(0.8) * shud + D(2.5) * ring(fr, 22, 2.5, 5.0)
        land = ring(fr, 64, 2.0, 3.2)
        p["tr"] += D(2.0) * land
        p["hr"] = p.get("hr", 0.0) + D(3.0) * land
        tearw = ease((fr - 33) / 31.0)
        for leg in ("R", "FR", "BR"):
            p["cl_" + leg] = ang * 1.05
            p["cc_" + leg] = D(12) * tearw
        for leg in ("L", "FL", "BL", "B"):
            p["cl_" + leg] = D(-16) * tearw + D(5) * land
            p["cc_" + leg] = D(-20) * tearw + D(6) * land
        p["crown"] = D(7.0) * land
        rot, off = t.compose(p, fr)
        q = q_euler(0.0, D(-8.0) * f, ang)
        rot["Base"] = q
        off["Base"] = DEATH_PIVOT + q_rotate(q, base0 - DEATH_PIVOT) - base0
        t.shake(rot, fr, 64, D(5.0), freq=3.0, decay=2.4)
        t.shake(rot, fr, 22, D(2.0), freq=4.0, decay=4.0)
        return rot, off
    trunk_ids = [b.ix[n] for n in ("Base", "Trunk", "Head")]
    masks = [np.isin(m["dom"], trunk_ids) for m in b.rig.meshes]

    def lift_fn(fr, T, R):
        Ps = b.skin(T, R)
        low = min(float(Pm[mk, 1].min()) for Pm, mk in zip(Ps, masks))
        return max(0.0, -low) if fr < 64 else -low
    settle = {"Arm_R_01": (62, 70), "Crown_L_01": (62, 70), "Crown_B_01": (62, 72), "Arm_L_01": (74, 82)}
    out = t.bake(N, pose, settle=settle, lift_fn=lift_fn, hold=12, roots=True, despike_deg=16.0)
    # what is still deeper than 2.5 cm under the floor (the folded right roots near the trunk): the whole oak is raised
    # by it, spread and smoothed over neighbouring frames (the crown and arms rest on the floor by their own correction)
    from death import _smooth_spread
    limb = [b.ix[n] for n in b.names if n.startswith(("Crown", "Arm_"))]
    keep = [~np.isin(m["dom"], limb) for m in b.rig.meshes]
    under = np.zeros(N + 1)
    for fr in range(N + 1):
        Ps = b.skin(out["T"][fr], out["R"][fr])
        low = min(float(Pm[k, 1].min()) for Pm, k in zip(Ps, keep))
        under[fr] = max(0.0, -0.025 - low)          # roots may sink 2.5 cm into the soil under the falling trunk
    extra = _smooth_spread(under, 2)
    for fr in range(N + 1):
        if extra[fr] > 0:
            out["T"][fr] = b.lift_root(out["T"][fr], extra[fr])
    return out


def roar(t):
    """75 f: sound 16, glow_flare 22. The oak gathers, then arches back with its maw gaping to the sky, arms flung
    wide and up, roots clenching, the crown thrashing as it bellows; it holds the roar, then settles."""
    N = 75
    arch = Keys({"v": [(0, 0.0), (8, -0.25), (16, 1.0), (22, 1.1), (46, 1.0), (60, 0.25), (75, 0.0)]})

    def pose(fr):
        a = arch(fr)["v"]
        ap = max(a, 0.0)
        p = {"tp": D(5.0) * a, "hp": D(14.0) * a + D(2.0) * ring(fr, 16, 2.2, 1.6), "jp": D(7.0) * ap,
             "hy": D(4.0) * np.sin(TAU * 1.1 * fr / FPS) * bump(14, 30, 56, fr),
             "aL1": D(48.0) * ap + D(5.0) * ring(fr, 17, 1.6, 1.8), "aL1s": D(-14.0) * ap, "aL2": D(16.0) * ap,
             "aL3": D(20.0) * ap + D(6.0) * ring(fr, 18, 2.0, 1.8), "aR1": D(24.0) * ap, "aR1s": D(-12.0) * ap,
             "aR2": D(12.0) * ap, "crown": D(6.0) * ap}
        for i, leg in enumerate(ROOTS):
            if leg not in PINNED:
                p["cc_" + leg] = D(12.0) * bump(10, 24, 50, fr) * (1.0 if i % 2 == 0 else 0.7)
        rot, off = t.compose(p, fr)
        thrash = bump(12, 30, 66, fr)
        for bn in CROWN:
            o = OUTER[bn]
            t.limb(rot, bn, D(7.0) * o * thrash * np.sin(TAU * 2.4 * fr / FPS + PHASE[bn]),
                   D(5.0) * o * thrash * np.sin(TAU * 1.7 * fr / FPS + 1.3 * PHASE[bn]))
        t.shake(rot, fr, 16, D(3.0), freq=4.0, decay=1.5)
        return rot, off
    return t.bake(N, pose)


CLIPS = {"attack_slam": attack_slam, "attack_roots": attack_roots, "hit": hit, "death": death, "roar": roar}


def clips(body, only=None):
    t = rig(body)
    return {k: f(t) for k, f in CLIPS.items() if only is None or k in only}
