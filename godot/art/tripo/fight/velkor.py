"""Лесной Велькор (antlered forest spirit): fight clips on the runtime rig. Frames, events and controller motion are
the manifest's."""
import numpy as np

from quad import Quad, Layers, breathing, shake, arc_step, body_step, path, Gallop, Retreat  # noqa: F401
from core import qz, bump, ease  # noqa: F401

FL, FR, HL, HR = ("Front", "L"), ("Front", "R"), ("Hind", "L"), ("Hind", "R")


def rig(body):
    q = Quad(body)
    q.chains = {"tail": (q.tail, 80.0, 8.0, 0.8, (0.0, 0.020, -0.026))}
    return q


def attack_antler_sweep(q):
    """45 f: windup 0-18, whoosh 19, contact 22, recovery 27. The spirit rears its crown high and cocks it to the
    right, then lowers it with the tines levelled while the weight sinks back; a full-body thrust (pelvis, chest and
    shoulders driving into it, the near forefoot stamping far ahead, the others following) carries the antlers forward in a hooking sweep from right to left that meets the target on frame
    22, rips up through it and swings on to the left; the head comes back, the foot steps back, the body settles."""
    b = q.b
    N = 45
    lay = Layers(breathing(34, 0.7)).keys({
        "px": [(0, 0.0), (7, -0.04), (15, -0.12), (18, -0.08), (22, 0.50), (25, 0.48), (31, 0.20), (38, 0.02),
               (45, 0.0)],
        "py": [(0, 0.0), (7, -0.03), (15, -0.11), (18, -0.09), (22, -0.11), (26, -0.05), (34, -0.03), (45, 0.0)],
        "pp": [(0, 0.0), (7, 0.02), (15, 0.03), (22, -0.09), (26, -0.02), (34, 0.0), (45, 0.0)],
        "pyw": [(0, 0.0), (7, -0.05), (16, -0.08), (22, 0.08), (27, 0.12), (36, 0.01), (45, 0.0)],
        "pr": [(0, 0.0), (16, 0.03), (22, -0.04), (27, -0.05), (36, 0.0), (45, 0.0)],
        "s1p": [(0, 0.0), (7, 0.02), (15, 0.05), (22, -0.08), (30, -0.01), (45, 0.0)],
        "cp": [(0, 0.0), (7, 0.02), (15, -0.06), (22, -0.07), (27, 0.04), (35, 0.0), (45, 0.0)],
        "cy": [(0, 0.0), (8, -0.10), (17, -0.14), (22, 0.12), (27, 0.20), (35, 0.03), (45, 0.0)],
        "cr": [(0, 0.0), (8, -0.08), (17, -0.10), (22, 0.12), (27, 0.10), (35, 0.0), (45, 0.0)],
        "n1p": [(0, 0.0), (7, 0.22), (11, 0.10), (16, -0.30), (19, -0.36), (22, -0.30), (25, 0.04), (28, 0.14),
                (34, 0.02), (45, 0.0)],
        "n2p": [(0, 0.0), (7, 0.08), (16, -0.10), (22, -0.10), (26, 0.06), (34, 0.0), (45, 0.0)],
        "hp": [(0, 0.0), (7, 0.10), (16, -0.28), (21, -0.30), (24, -0.10), (28, 0.10), (34, 0.0), (45, 0.0)],
        "n1y": [(0, 0.0), (7, -0.18), (16, -0.24), (19, -0.18), (22, 0.05), (25, 0.24), (29, 0.18), (36, 0.02),
                (45, 0.0)],
        "hy": [(0, 0.0), (7, -0.12), (17, -0.16), (22, 0.06), (26, 0.18), (30, 0.10), (38, 0.0), (45, 0.0)],
        "hr": [(0, 0.0), (8, 0.10), (17, 0.14), (22, -0.04), (26, -0.16), (32, -0.04), (45, 0.0)],
        "jaw": [(0, 0.0), (6, 0.12), (12, 0.28), (19, 0.20), (23, 0.34), (30, 0.06), (38, 0.0)],
        "earp": [(0, 0.0), (5, -0.4), (30, -0.3), (45, 0.0)],
        "mane": [(0, 0.0), (7, 0.08), (16, -0.06), (22, 0.12), (30, 0.0), (45, 0.0)],
        "gF": [(0, 0.0), (15, 0.06), (22, -0.08), (30, 0.0)],
        "tailp": [(0, 0.0), (8, -0.25), (22, -0.10), (32, 0.05), (45, 0.0)],
        "taily": [(0, 0.0), (16, 0.25), (24, -0.30), (34, 0.05), (45, 0.0)],
    })
    # the drive: the near forefoot stamps far into the hook, the others follow the thrust; all step back after
    steps = {FR: ([0.36, 0.0, -0.03], (15, 21), (31, 38)), FL: ([0.22, 0.0, 0.0], (17, 22), (33, 40)),
             HL: ([0.20, 0.0, 0.0], (18, 23), (32, 39)), HR: ([0.18, 0.0, 0.0], (19, 24), (34, 41))}

    def legs(fr, prm):
        out = q.stance()
        for key, (d, go, back) in steps.items():
            a = b.toe0(key)
            t = a + np.array(d)
            if fr <= go[1] + 2:
                p, w = body_step(a, t, go[0], go[1], fr, prm["px"], lay(go[0])["px"], lay(go[1])["px"], 0.14, flex=0.55)
            else:
                p, w = body_step(t, a, back[0], back[1], fr, prm["px"], lay(back[0])["px"], lay(back[1])["px"], 0.10,
                                 flex=0.45)
            out[key] = q.swing(key, p, w) if w > 0 else q.planted(key, p)
        return out
    return q.build(N, lay, legs)


def attack_charge(q):
    """66 f: launch 21, contact 34, brake 42, recovery 46; the controller carries the body 2.4 m from frame 21 to
    40, creeps on to 2.55 m by 46 and backs it to its place by 66 (manifest forward_m). The spirit lowers its crown
    and stamps, gathers on its haunches, then lunges into a bounding gallop with the antlers levelled, every hoof
    planted while it bears weight; on the contact the crown is driven through the target and tossed up; it brakes
    braced on its forelegs and bounds back to its place, every hoof held on its spot while on the ground, then
    settles."""
    b = q.b
    N = 66
    R0 = 46                 # the controller's farthest point: from here it carries the body back
    F = np.array(b.man["clips"]["attack_charge"]["motion"]["forward_m"], float)
    stride = 1.5
    gal = Gallop(q, F, start=21, skid=40, stride=stride, duty=0.40,
                 offsets={HL: 0.16, HR: 0.26, FL: 0.58, FR: 0.70}, lift=0.26, hold="world", creep_end=R0)
    ret = Retreat(q, F, R0, {k: gal.spot(k, R0) for k in b.legs}, reach_back={FL: 0.18, FR: 0.26, HL: 0.26, HR: 0.26},
                  reach_fwd={FL: 0.10, FR: 0.26, HL: 0.26, HR: 0.26}, flight=4,
                  lift=0.24, lag={HL: 0, HR: 0, FL: 1, FR: 1}, hop=0.08, land=0.07)

    def run_body(fr):
        if fr < 21 or fr > 42:
            return {}
        w = ease((fr - 21) / 5.0) * (1.0 - ease((fr - 37) / 5.0))
        ph = 2 * np.pi * gal.phase(fr, stride)
        return {"py": w * (0.07 * np.sin(ph - 0.6) - 0.03), "pp": w * 0.08 * np.sin(ph + 0.4),
                "s1p": w * -0.12 * np.sin(ph), "s2p": w * -0.08 * np.sin(ph), "cp": w * 0.05 * np.sin(ph + 0.3),
                "n1p": w * 0.06 * np.sin(ph + 0.9), "gF": w * 0.18 * np.sin(ph + 2.1), "gH": w * 0.14 * np.sin(ph),
                "tailp": w * 0.14 * np.sin(ph)}
    lay = Layers(breathing(34, 0.6)).keys({
        "px": [(0, 0.0), (8, -0.06), (16, -0.12), (20, -0.14), (24, 0.06), (34, 0.10), (37, 0.04), (40, -0.05),
               (44, -0.08), (46, -0.05), (50, 0.0), (66, 0.0)],
        "py": [(0, 0.0), (8, -0.04), (16, -0.12), (20, -0.14), (24, -0.04), (40, -0.06), (44, -0.10), (46, -0.06),
               (49, 0.0), (66, 0.0)],
        "pp": [(0, 0.0), (8, 0.03), (18, 0.05), (22, -0.04), (34, -0.06), (36, 0.08), (38, 0.12), (41, 0.06), (44, 0.06),
               (46, 0.03), (49, 0.0), (66, 0.0)],
        "n1p": [(0, 0.0), (8, -0.20), (16, -0.30), (21, -0.34), (32, -0.36), (34, -0.30), (36, 0.20), (39, 0.14),
                (44, 0.10), (48, 0.04), (56, -0.02), (66, 0.0)],
        "hp": [(0, 0.0), (8, -0.14), (16, -0.24), (32, -0.26), (34, -0.16), (36, 0.20), (40, 0.10), (48, 0.04),
               (66, 0.0)],
        "hr": [(0, 0.0), (34, 0.0), (36, -0.16), (39, 0.08), (44, 0.0)],
        "jaw": [(0, 0.0), (10, 0.12), (30, 0.10), (34, 0.30), (37, 0.34), (42, 0.10), (52, 0.04), (66, 0.0)],
        "earp": [(0, 0.0), (5, -0.45), (52, -0.35), (66, 0.0)],
        "tailp": [(0, 0.0), (10, -0.25), (40, -0.25), (48, -0.10), (66, 0.0)],
        "mane": [(0, 0.0), (20, -0.06), (34, 0.10), (46, 0.0), (66, 0.0)],
    }).add(run_body).add(lambda fr: ret.body(fr) if fr >= R0 else {}).add(
        shake(2, 12, 4.0, [0.06, 0.08], keys=("hy", "hr")))
    a = b.toe0(FR)
    stamp = path([(4, a), (8, a + [0.06, 0.18, 0.0]), (11, a), (14, a + [0.04, 0.12, 0.0]), (17, a)])
    rear = {FR: (34, 38, 42, 0.24), FL: (35, 39, 42, 0.20)}  # forefeet off the ground in the toss (f0, peak, f1, m)

    def legs(fr, prm):
        out = {}
        for k in b.legs:
            if fr < R0:
                spec = gal(fr, k)
                if k == FR and 4 < fr < 17:
                    p = stamp(fr)
                    spec = q.swing(FR, p, 0.5 * bump(4, 8, 11, fr) + 0.4 * bump(11, 14, 17, fr)) if p[1] > 0.004 else q.planted(FR, p)
                if k in rear and rear[k][0] < fr < rear[k][2]:
                    # the toss heaves the front end up through the target: both forefeet leave the ground and
                    # come down braced into the brake (one smooth arc from the gallop's spot at lift-off to its
                    # spot at touch-down, the swing's curl handed over gently)
                    f0, fp, f1, hgt = rear[k]
                    p0, p1 = np.asarray(gal(f0, k)["toe"], float), np.asarray(gal(f1, k)["toe"], float)
                    s_ = (fr - f0) / float(f1 - f0)
                    e = s_ * s_ * s_ * (s_ * (6 * s_ - 15) + 10)
                    h = bump(f0, fp, f1, fr)
                    spec = q.swing(k, p0 + (p1 - p0) * e + np.array([0.0, hgt * h, 0.0]),
                                   max(gal.flex(f0, k) * (1.0 - e), 0.35 * h))
                out[k] = spec
                continue
            out[k] = ret(fr, k)
        return out
    # (no swing easing: the gallop's own footfalls already keep the hooves under 50 deg/frame)
    return q.build(N, lay, legs, ctl=lambda fr: np.array([F[min(fr, N)], 0.0, 0.0]), swing_max_deg=None)


def hit(q):
    """18 f, hit on frame 2: the spirit recoils, crown tossed up and away, a groan, the weight thrown back onto the
    haunches, the near forefoot half a step back; recovery with a shake of the antlers."""
    b = q.b
    N = 18
    lay = Layers().keys({
        "px": [(0, 0.0), (2, -0.11), (5, -0.13), (10, -0.03), (14, 0.008), (18, 0.0)],
        "py": [(0, 0.0), (2, -0.03), (5, -0.06), (10, -0.02), (18, 0.0)],
        "pp": [(0, 0.0), (2, 0.06), (6, -0.02), (18, 0.0)],
        "pr": [(0, 0.0), (2, -0.05), (6, 0.03), (12, 0.0), (18, 0.0)],
        "cp": [(0, 0.0), (2, 0.06), (7, -0.02), (18, 0.0)],
        "n1p": [(0, 0.0), (2, 0.26), (5, 0.20), (10, -0.04), (14, 0.01), (18, 0.0)],
        "n1y": [(0, 0.0), (2, 0.14), (8, -0.03), (18, 0.0)],
        "hp": [(0, 0.0), (2, 0.10), (6, -0.08), (11, 0.02), (18, 0.0)],
        "hy": [(0, 0.0), (2, 0.16), (7, -0.06), (12, 0.02), (18, 0.0)],
        "hr": [(0, 0.0), (2, -0.18), (7, 0.08), (18, 0.0)],
        "jaw": [(0, 0.0), (1.5, 0.30), (5, 0.22), (10, 0.04), (18, 0.0)],
        "earp": [(0, 0.0), (1.5, -0.6), (12, -0.2), (18, 0.0)],
        "mane": [(0, 0.0), (2, 0.15), (7, -0.06), (18, 0.0)],
        "tailp": [(0, 0.0), (2, 0.25), (8, -0.10), (18, 0.0)],
    }).add(shake(9, 17, 5.0, [0.05, 0.07], keys=("hy", "hr")))
    a = b.toe0(FR)
    back = a + np.array([-0.12, 0.0, 0.0])

    def legs(fr, prm):
        out = q.stance()
        if fr <= 7:
            p, w = arc_step(a, back, 0.5, 5, fr, 0.08)
        else:
            p, w = arc_step(back, a, 9, 15, fr, 0.07)
        out[FR] = q.swing(FR, p, w) if w > 0 else q.planted(FR, p)
        return out
    return q.build(N, lay, legs)


def death(q):
    """84 f: collapse 10, ground_contact 40, dead 84. The crown is thrown back with a cry, the spirit staggers back
    a step; the forelegs fold and it drops onto its knees, the hind end sinks, then it rolls over onto its right
    side and lands on frame 40 (the trunk's real contact), the great antlers swinging down and striking the ground,
    the head rolling and turning over so the crown lies along the ground, no tine standing up; the legs fall out along the ground, a last breath, still."""
    from death import death as die
    N = 84
    lay = Layers().keys({
        "px": [(0, 0.0), (3, -0.10), (8, -0.06), (20, 0.06), (40, 0.10), (84, 0.10, "hold")],
        "py": [(0, 0.0), (3, 0.03), (10, -0.08), (18, -0.24), (26, -0.42), (34, -0.62), (40, -0.92), (84, -0.98, "hold")],
        "pp": [(0, 0.0), (3, 0.07), (10, -0.08), (18, -0.16), (28, -0.10), (40, -0.04), (84, -0.03, "hold")],
        "pr": [(0, 0.0), (8, 0.02), (16, 0.10), (24, 0.40), (32, 0.95), (37, 1.30), (40, 1.42), (46, 1.50),
               (84, 1.50, "hold")],
        "pyw": [(0, 0.0), (16, 0.04), (40, 0.08), (84, 0.08, "hold")],
        "s1p": [(0, 0.0), (10, 0.04), (40, -0.03), (84, -0.04, "hold")],
        "cr": [(0, 0.0), (16, 0.10), (34, 0.12), (84, 0.10, "hold")],
        "cp": [(0, 0.0), (3, 0.05), (14, -0.05), (84, -0.04, "hold")],
        "n1p": [(0, 0.0), (2, 0.32), (5, 0.26), (14, -0.08), (26, -0.18), (40, -0.22), (84, -0.22, "hold")],
        "n1r": [(0, 0.0), (20, 0.05), (40, 0.0), (46, -0.45), (84, -0.45, "hold")],
        "hr": [(0, 0.0), (36, 0.0), (41, -0.61), (47, -1.77), (52, -1.70), (84, -1.70, "hold")],
        "hy": [(0, 0.0), (36, 0.0), (47, 0.90), (84, 0.90, "hold")],
        "hp": [(0, 0.0), (2, 0.14), (12, -0.08), (40, -0.10), (47, 0.60), (84, 0.60, "hold")],
        "jaw": [(0, 0.0), (2, 0.40), (6, 0.32), (16, 0.18), (40, 0.12), (44, 0.18), (60, 0.10), (84, 0.10, "hold")],
        "earp": [(0, 0.0), (2, -0.6), (30, -0.35), (84, -0.35, "hold")],
        "mane": [(0, 0.0), (3, 0.15), (20, 0.0), (84, 0.0, "hold")],
        "tailp": [(0, 0.0), (10, 0.25), (40, 0.40), (84, 0.40, "hold")],
        "belly": [(0, 0.0), (46, 0.0), (56, 0.03), (64, -0.02), (70, 0.0), (84, 0.0, "hold")],
    })
    legs = {
        FR: dict(release=12, lie=34, pose=(0.30, -0.10, 0.10, -0.30), roll=0.35, settle=(42, 52)),
        HR: dict(release=14, lie=36, pose=(-0.25, 0.10, -0.10, -0.30), roll=0.35, settle=(42, 52)),
        FL: dict(release=20, lie=42, pose=(0.40, -0.15, 0.10, -0.40), roll=-0.50, settle=(40, 50)),
        HL: dict(release=23, lie=44, pose=(-0.30, 0.15, -0.10, -0.30), roll=-0.50, settle=(42, 52)),
    }
    return die(q, N, lay, 40, legs, bounce=lambda fr: 0.035 * bump(40, 43, 48, fr),
               twitch=lambda fr: {HL: (0.22 * bump(59, 63, 70, fr), -0.16 * bump(60, 64, 71, fr))}, hold=8,
               head_settle=(39, 47), tail_settle=(40, 52))


def roar(q):
    """72 f, sound on frame 16, rune_pulse 24 (the bellow that opens a fight). The spirit lowers its crown, then
    lifts it high and back with the chest thrown out and bellows to the sky; on the rune pulse it stamps a
    forefoot and the crown shudders; it holds the call, then brings the antlers down and settles."""
    b = q.b
    N = 72
    lay = Layers(breathing(34, 0.5)).keys({
        "px": [(0, 0.0), (9, 0.03), (16, -0.01), (24, 0.0), (50, -0.01), (62, 0.0), (72, 0.0)],
        "py": [(0, 0.0), (9, -0.05), (16, -0.04), (24, -0.07), (28, -0.04), (50, -0.04), (62, -0.01), (72, 0.0)],
        "pp": [(0, 0.0), (9, -0.03), (16, 0.03), (24, 0.015), (28, 0.025), (50, 0.025), (62, 0.0), (72, 0.0)],
        "cp": [(0, 0.0), (9, -0.05), (16, 0.07), (50, 0.05), (62, 0.0), (72, 0.0)],
        "n1p": [(0, 0.0), (9, -0.22), (13, 0.10), (17, 0.40), (24, 0.32), (28, 0.40), (50, 0.38), (58, 0.10),
                (66, -0.03), (72, 0.0)],
        "n2p": [(0, 0.0), (17, 0.14), (50, 0.12), (60, 0.0), (72, 0.0)],
        "hp": [(0, 0.0), (9, -0.10), (17, 0.30), (50, 0.28), (58, 0.06), (72, 0.0)],
        "jaw": [(0, 0.0), (10, 0.06), (14, 0.30), (17, 0.50), (46, 0.44), (52, 0.20), (58, 0.0), (72, 0.0)],
        "earp": [(0, 0.0), (9, 0.10), (16, -0.45), (52, -0.40), (64, 0.0), (72, 0.0)],
        "mane": [(0, 0.0), (16, 0.20), (24, 0.10), (50, 0.12), (62, 0.0)],
        "tailp": [(0, 0.0), (16, -0.20), (50, -0.18), (64, 0.0)],
    }).add(lambda fr: {"hy": 0.03 * np.sin(2 * np.pi * 4.0 * fr / 30.0) * bump(18, 26, 50, fr)}).add(
        shake(24, 34, 6.0, [0.06, 0.08], keys=("hy", "hr")))
    a = b.toe0(FR)

    def legs(fr, prm):
        out = q.stance()
        p, w = arc_step(a, a + np.array([0.05, 0.0, 0.0]), 18, 24, fr, 0.26)
        if fr >= 26:
            p, w = arc_step(a + np.array([0.05, 0.0, 0.0]), a, 54, 60, fr, 0.10)
        out[FR] = q.swing(FR, p, w) if w > 0 else q.planted(FR, p)
        return out
    return q.build(N, lay, legs)


CLIPS = {"attack_antler_sweep": attack_antler_sweep, "attack_charge": attack_charge, "hit": hit, "death": death,
         "roar": roar}


def clips(body, only=None):
    q = rig(body)
    return {k: f(q) for k, f in CLIPS.items() if only is None or k in only}
