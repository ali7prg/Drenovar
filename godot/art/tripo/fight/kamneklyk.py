"""Камнеклык (armoured boar): fight clips on the runtime rig. Frames, events and controller motion are the
manifest's."""
import numpy as np

from quad import Quad, Layers, breathing, shake, arc_step, body_step, path, Gallop, Retreat  # noqa: F401
from core import qz, bump, ease  # noqa: F401

FL, FR, HL, HR = ("Front", "L"), ("Front", "R"), ("Hind", "L"), ("Hind", "R")


def rig(body):
    q = Quad(body)
    q.chains = {"tail": (q.tail, 110.0, 9.0, 0.8, (0.0, 0.018, -0.022))}
    return q


def attack_tusk(q):
    """36 f: windup 0-12, whoosh 13, contact 15, recovery 18. A snort and a toss of the head; then the head and
    tusks are driven down to the ground and the weight is loaded onto the forelegs, the hind legs bunched to push;
    the boar explodes forward (both forefeet step in, the hind legs drive and stretch, the pelvis covers a third of a
    metre and more) and gores low on the contact, then rips up through the target: head and neck heave up and across,
    the front end lifts with them and both forefeet leave the ground; it crashes back down onto them with a grunt,
    the armour shudders and it backs off step by step into the idle."""
    b = q.b
    N = 36
    lay = Layers(breathing(26, 0.8)).keys({
        "px": [(0, 0.0), (4, -0.03), (9, 0.04), (11, 0.03), (13, 0.40), (15, 0.68), (17, 0.71), (20, 0.69),
               (23, 0.62), (27, 0.35), (31, 0.09), (34, -0.01), (36, 0.0)],
        "py": [(0, 0.0), (4, 0.01), (9, -0.06), (11, -0.07), (13, -0.08), (15, -0.08), (18, -0.05), (21, -0.05),
               (24, -0.12), (26, -0.09), (30, -0.03), (36, 0.0)],
        "pp": [(0, 0.0), (4, 0.03), (9, -0.06), (11, -0.07), (13, -0.06), (15, -0.04), (17, 0.05), (19, 0.13),
               (21, 0.13), (24, 0.01), (26, -0.04), (30, -0.01), (36, 0.0)],
        "s1p": [(0, 0.0), (9, -0.04), (13, -0.02), (15, 0.0), (19, 0.06), (24, -0.02), (30, 0.0), (36, 0.0)],
        "cp": [(0, 0.0), (9, -0.10), (13, -0.06), (15, -0.04), (18, 0.12), (21, 0.10), (24, -0.04), (30, 0.0),
               (36, 0.0)],
        "n1p": [(0, 0.0), (2, 0.10), (4, 0.06), (9, -0.60), (12, -0.64), (15, -0.46), (17, 0.30), (19, 0.48),
                (22, 0.24), (25, -0.06), (30, 0.02), (36, 0.0)],
        "hp": [(0, 0.0), (2, 0.08), (9, -0.26), (12, -0.24), (15, -0.04), (17, 0.26), (19, 0.34), (22, 0.12),
               (26, -0.04), (31, 0.0), (36, 0.0)],
        "hr": [(0, 0.0), (15, 0.0), (17, -0.22), (19, -0.32), (22, 0.12), (26, -0.04), (31, 0.0), (36, 0.0)],
        "n1y": [(0, 0.0), (15, -0.04), (18, 0.16), (21, 0.10), (26, -0.03), (36, 0.0)],
        "cr": [(0, 0.0), (15, 0.0), (18, -0.10), (21, -0.06), (25, 0.03), (36, 0.0)],
        "pr": [(0, 0.0), (15, 0.0), (19, -0.05), (23, 0.02), (30, 0.0)],
        "jaw": [(0, 0.0), (2, 0.18), (5, 0.04), (10, 0.12), (15, 0.30), (19, 0.42), (23, 0.10), (36, 0.0)],
        "earp": [(0, 0.0), (4, -0.5), (28, -0.3), (36, 0.0)],
        "tailp": [(0, 0.0), (6, -0.35), (15, -0.15), (19, -0.40), (24, 0.05), (36, 0.0)],
        "gF": [(0, 0.0), (9, 0.10), (13, -0.06), (15, -0.10), (19, 0.10), (23, -0.06), (30, 0.0), (36, 0.0)],
        "gH": [(0, 0.0), (9, -0.10), (13, 0.12), (16, 0.06), (24, -0.04), (36, 0.0)],
    }).add(shake(1, 8, 6.0, [0.10, 0.12], keys=("hy", "hr"))).add(
        shake(22, 34, 6.5, [0.06, 0.05, 0.10], keys=("cp", "hy", "hr"), phase=(0.0, 0.7, 1.4)))
    # (lift-off frame, peak, touch-down, height) of the forefeet thrown up by the rip; then the steps back
    steps_in = {FR: ([0.38, 0.0, 0.0], (10, 15)), FL: ([0.32, 0.0, 0.0], (11, 16)),
                HL: ([0.46, 0.0, 0.0], (11, 16)), HR: ([0.43, 0.0, 0.0], (12, 17))}
    rear = {FR: (15, 19, 25, 0.14), FL: (15, 20, 25, 0.11)}
    back = {FR: (24, 30), FL: (26, 32), HL: (25, 31), HR: (27, 33)}

    def legs(fr, prm):
        out = q.stance()
        for key, (d, go) in steps_in.items():
            a = b.toe0(key)
            t = a + np.array(d)
            if key in rear and rear[key][0] < fr < rear[key][2]:
                # the rip heaves the front end up: the forefoot leaves the ground as the shoulder rises
                h = bump(rear[key][0], rear[key][1], rear[key][2], fr)
                p, w = t + np.array([0.02 * h, rear[key][3] * h, 0.0]), 0.3 * h
            elif fr <= go[1] + 1:
                p, w = body_step(a, t, go[0], go[1], fr, prm["px"], lay(go[0])["px"], lay(go[1])["px"], 0.10,
                                 flex=0.5)
            else:
                f0, f1 = back[key]
                p, w = body_step(t, a, f0, f1, fr, prm["px"], lay(f0)["px"], lay(f1)["px"], 0.08, flex=0.45)
            out[key] = q.swing(key, p, w) if w > 0 else q.planted(key, p)
        return out
    return q.build(N, lay, legs, body_clear=0.02)        # the chest fur skims over the ground, never on it


def attack_stomp(q):
    """54 f: windup 0-27, contact = dust 28, recovery 31. The weight rocks back onto the hind legs, the front end
    rears up with the forefeet tucked and a roar, hangs at the top, then crashes down and forward onto the target:
    the hind legs drive, both forefeet slam into the ground on frame 28 half a metre ahead, the chest and head
    drive down through the impact and the armour shudders; the hind feet follow, then all four step back and the
    boar settles."""
    b = q.b
    N = 54
    lay = Layers(breathing(26, 0.6)).keys({
        "px": [(0, 0.0), (8, -0.12), (18, -0.14), (23, -0.05), (28, 0.53), (32, 0.51), (40, 0.34), (47, 0.07),
               (51, 0.0), (54, 0.0)],
        "py": [(0, 0.0), (8, -0.08), (18, -0.05), (23, -0.01), (28, -0.11), (32, -0.10), (40, -0.03), (54, 0.0)],
        "pp": [(0, 0.0), (8, 0.07), (14, 0.22), (19, 0.31), (23, 0.28), (28, -0.03), (31, -0.03), (38, 0.02),
               (46, 0.0), (54, 0.0)],
        "s1p": [(0, 0.0), (14, 0.07), (20, 0.09), (28, -0.02), (36, 0.0), (54, 0.0)],
        "cp": [(0, 0.0), (14, 0.04), (20, 0.06), (28, -0.03), (34, 0.0), (54, 0.0)],
        "n1p": [(0, 0.0), (8, 0.10), (18, 0.02), (22, 0.06), (27, -0.28), (29, -0.36), (33, -0.20), (40, -0.04),
                (54, 0.0)],
        "hp": [(0, 0.0), (14, 0.10), (22, 0.12), (28, -0.08), (36, 0.0), (54, 0.0)],
        "jaw": [(0, 0.0), (12, 0.15), (19, 0.50), (24, 0.40), (28, 0.20), (32, 0.10), (40, 0.0), (54, 0.0)],
        "earp": [(0, 0.0), (6, -0.4), (40, -0.3), (54, 0.0)],
        "tailp": [(0, 0.0), (14, 0.25), (24, 0.10), (28, -0.25), (36, 0.0), (54, 0.0)],
        "mane": [(0, 0.0), (19, -0.12), (29, 0.10), (38, 0.0), (54, 0.0)],
        "gF": [(0, 0.0), (16, -0.15), (28, 0.10), (34, 0.0), (54, 0.0)],
        "gH": [(0, 0.0), (18, 0.10), (28, -0.06), (40, 0.0), (54, 0.0)],
    }).add(shake(28, 39, 7.0, [0.035, 0.05, 0.05], keys=("cp", "n1p", "hr"), phase=(0.0, 0.8, 1.6)))
    land = {FL: 0.50, FR: 0.56}
    back = {FL: (38, 45), FR: (41, 48)}
    hind = {HL: ([0.42, 0.0, 0.0], (24, 30), (40, 47)), HR: ([0.40, 0.0, 0.0], (25, 31), (42, 49))}
    rear = {}
    for key, f0 in ((FL, 9), (FR, 10)):
        a = b.toe0(key)
        rear[key] = (f0, path([(f0, a), (f0 + 5, a + [0.10, 0.45, 0.0]), (f0 + 10, a + [0.06, 0.76, 0.0]),
                               (23, a + [0.26, 0.66, 0.0]), (26, a + [0.45, 0.26, 0.0]), (28, a + [land[key], 0.0, 0.0])]))
    flex = Layers().keys({"w": [(9, 0.0), (14, 0.9), (22, 0.8), (26, 0.3), (28, 0.0)]})

    def legs(fr, prm):
        out = q.stance()
        for key, (d, go, bk) in hind.items():
            a = b.toe0(key)
            t = a + np.array(d)
            if fr <= go[1] + 2:
                p, w = body_step(a, t, go[0], go[1], fr, prm["px"], lay(go[0])["px"], lay(go[1])["px"], 0.10, flex=0.5)
            else:
                p, w = body_step(t, a, bk[0], bk[1], fr, prm["px"], lay(bk[0])["px"], lay(bk[1])["px"], 0.08, flex=0.45)
            out[key] = q.swing(key, p, w) if w > 0 else q.planted(key, p)
        for key in (FL, FR):
            f0, pth = rear[key]
            a = b.toe0(key)
            if f0 < fr < 28:
                w = flex(fr)["w"]
                spec = q.swing(key, pth(fr), w)
                out[key] = spec
            elif fr >= 28:
                f0, f1 = back[key]
                p, w = body_step(a + [land[key], 0.0, 0.0], a, f0, f1, fr, prm["px"], lay(f0)["px"], lay(f1)["px"], 0.09,
                                 flex=0.5)
                out[key] = q.swing(key, p, w) if w > 0 else q.planted(key, p)
        return out
    return q.build(N, lay, legs)


def hit(q):
    """18 f, hit on frame 2: the boar flinches back and away with a squeal, head jerked up and aside, the tail
    jerking, a shudder through the armour, back to the idle (the hump has no track: Body.set_budget)."""
    N = 18
    lay = Layers().keys({
        "px": [(0, 0.0), (2, -0.09), (5, -0.10), (10, -0.02), (14, 0.008), (18, 0.0)],
        "py": [(0, 0.0), (2, -0.03), (5, -0.05), (10, -0.01), (18, 0.0)],
        "pr": [(0, 0.0), (2, 0.05), (6, -0.03), (12, 0.0), (18, 0.0)],
        "cr": [(0, 0.0), (2, 0.05), (6, -0.02), (18, 0.0)],
        "n1p": [(0, 0.0), (2, 0.22), (5, 0.16), (10, -0.04), (14, 0.01), (18, 0.0)],
        "hp": [(0, 0.0), (2, 0.10), (6, -0.06), (18, 0.0)],
        "hy": [(0, 0.0), (2, -0.18), (7, 0.06), (18, 0.0)],
        "n1y": [(0, 0.0), (2, -0.08), (8, 0.02), (18, 0.0)],
        "jaw": [(0, 0.0), (1.5, 0.35), (5, 0.25), (10, 0.05), (18, 0.0)],
        "earp": [(0, 0.0), (1.5, -0.6), (12, -0.2), (18, 0.0)],
        "mane": [(0, 0.0), (2, -0.15), (8, 0.05), (18, 0.0)],
        "tailp": [(0, 0.0), (2, 0.3), (8, -0.1), (18, 0.0)],
    }).add(shake(3, 14, 8.0, [0.03, 0.04], keys=("cp", "hr")))
    return q.build(N, lay)


def death(q):
    """84 f: collapse 10, ground_contact 44, dead 84. A last squeal with the head thrown up, a stagger from side to
    side as the legs weaken; then the right legs give way and the heavy armoured body topples over sideways, gathering
    speed, and crashes onto its right flank and plates on frame 44 (the trunk's real contact), rebounds a little, the
    head and tusks drop onto the ground, the legs fold up against the belly and the upper ones sag onto the
    ground, a last breath and a kick, then still."""
    from death import death as die
    N = 84
    lay = Layers().keys({
        "px": [(0, 0.0), (3, -0.08), (9, -0.05), (20, 0.02), (36, 0.05), (44, 0.06), (84, 0.06, "hold")],
        "pz": [(0, 0.0), (9, -0.04), (16, 0.03), (30, 0.05), (84, 0.05, "hold")],
        "py": [(0, 0.0), (3, 0.02), (10, -0.03), (20, -0.06), (30, -0.08), (36, -0.10), (44, -0.15), (84, -0.17, "hold")],
        "pp": [(0, 0.0), (3, 0.06), (12, 0.0), (30, -0.03), (44, -0.03), (84, -0.02, "hold")],
        "pr": [(0, 0.0), (4, -0.03), (9, -0.07), (15, 0.05), (22, 0.10), (28, 0.16), (34, 0.32), (39, 0.66),
               (42, 0.98), (44, 1.26), (50, 1.42), (84, 1.42, "hold")],
        "pyw": [(0, 0.0), (20, 0.03), (44, 0.06), (84, 0.06, "hold")],
        "cr": [(0, 0.0), (9, -0.04), (20, 0.05), (44, 0.10), (84, 0.10, "hold")],
        "cp": [(0, 0.0), (3, 0.05), (14, -0.03), (44, -0.05), (84, -0.04, "hold")],
        "n1p": [(0, 0.0), (2, 0.28), (5, 0.20), (14, -0.10), (26, -0.14), (36, -0.16), (44, -0.24), (84, -0.26, "hold")],
        "n1y": [(0, 0.0), (6, 0.08), (14, -0.05), (24, 0.0), (84, 0.0, "hold")],
        "n1r": [(0, 0.0), (30, 0.05), (46, 0.18), (84, 0.18, "hold")],
        "hp": [(0, 0.0), (2, 0.12), (12, -0.06), (44, -0.10), (84, -0.08, "hold")],
        "jaw": [(0, 0.0), (2, 0.42), (6, 0.32), (16, 0.18), (44, 0.12), (48, 0.20), (60, 0.10), (84, 0.10, "hold")],
        "earp": [(0, 0.0), (2, -0.6), (30, -0.35), (84, -0.35, "hold")],
        "mane": [(0, 0.0), (2, -0.15), (20, 0.05), (84, 0.05, "hold")],
        "tailp": [(0, 0.0), (10, 0.3), (44, 0.45), (84, 0.45, "hold")],
        "belly": [(0, 0.0), (50, 0.0), (60, 0.03), (68, -0.02), (74, 0.0), (84, 0.0, "hold")],
    })
    legs = {
        FR: dict(release=27, lie=43, pose=(0.30, -0.80, -0.40, -0.30), roll=0.30, settle=(44, 52)),
        HR: dict(release=29, lie=44, pose=(0.40, -1.00, 0.70, -0.20), roll=0.30, settle=(44, 52)),
        FL: dict(release=32, lie=50, pose=(0.30, -1.10, -0.60, -0.30), roll=-0.85, settle=(46, 58)),
        HL: dict(release=34, lie=52, pose=(0.55, -1.30, 0.90, -0.20), roll=-0.85, settle=(48, 60)),
    }
    return die(q, N, lay, 44, legs, bounce=lambda fr: 0.03 * bump(44, 47, 52, fr),
               twitch=lambda fr: {HL: (0.20 * bump(63, 67, 74, fr), -0.15 * bump(64, 68, 75, fr))}, hold=8,
               head_settle=(44, 52), tail_settle=(44, 54))


def attack_charge(q):
    """75 f: scrape 9 and 16, launch 27, contact 40, brake = recovery 51; the controller carries the body 3.0 m
    from frame 27 to 48, creeps on to 3.18 m by 56 and backs it to its place by 75 (manifest forward_m). The boar
    lowers its head and paws the ground twice with the near forefoot, snorting, the weight rocking back; it bursts
    into a gallop, every hoof planted on the ground while it carries weight, head low and tusks levelled; on the
    contact it rams and tosses its head up through the target, the front end heaving; it brakes hard on braced
    forefeet, then bounds back to its place, every hoof held on its spot while it is on the ground, and settles."""
    b = q.b
    N = 75
    R0 = 56                 # the controller's farthest point: from here it carries the body back
    F = np.array(b.man["clips"]["attack_charge"]["motion"]["forward_m"], float)
    stride = 1.9
    gal = Gallop(q, F, start=27, skid=48, stride=stride, duty=0.40,
                 offsets={HL: 0.16, HR: 0.26, FL: 0.58, FR: 0.70}, lift=0.20, reach={"Front": 0.26, "Hind": 0.18},
                 hold="world", creep_end=R0)
    ret = Retreat(q, F, R0, {k: gal.spot(k, R0) for k in b.legs}, reach_back=0.24,
                  reach_fwd={FL: 0.18, FR: 0.26, HL: 0.26, HR: 0.26}, flight=4,
                  lift=0.20, lag={HL: 0, HR: 0, FL: 1, FR: 1}, hop=0.07, land=0.07)

    def run_body(fr):
        if fr < 27 or fr > 50:
            return {}
        w = ease((fr - 27) / 5.0) * (1.0 - ease((fr - 45) / 5.0))
        ph = 2 * np.pi * gal.phase(fr, stride)
        return {"py": w * (0.04 * np.sin(ph - 0.6) - 0.01), "pp": w * 0.06 * np.sin(ph + 0.4),
                "s1p": w * -0.05 * np.sin(ph), "s2p": w * -0.03 * np.sin(ph), "cp": w * 0.04 * np.sin(ph + 0.3),
                "n1p": w * 0.06 * np.sin(ph + 0.9), "gF": w * 0.16 * np.sin(ph + 2.1), "gH": w * 0.12 * np.sin(ph),
                "tailp": w * 0.12 * np.sin(ph)}
    lay = Layers(breathing(26, 0.6)).keys({
        "px": [(0, 0.0), (6, -0.05), (9, 0.03), (13, -0.05), (16, 0.03), (22, -0.10), (26, -0.12), (30, 0.04),
               (36, 0.04), (38, 0.05), (40, 0.10), (43, 0.04), (48, -0.06), (53, -0.10), (56, -0.06), (60, 0.0),
               (75, 0.0)],
        "py": [(0, 0.0), (6, -0.06), (22, -0.10), (26, -0.12), (30, -0.04), (48, -0.06), (53, -0.10), (56, -0.06),
               (59, 0.0), (75, 0.0)],
        "pp": [(0, 0.0), (8, 0.04), (16, 0.04), (24, 0.06), (28, -0.03), (40, -0.04), (42, 0.09), (44, 0.12), (48, 0.06),
               (53, 0.08), (56, 0.04), (59, 0.0), (75, 0.0)],
        "n1p": [(0, 0.0), (6, -0.18), (10, -0.08), (13, -0.20), (17, -0.08), (22, -0.24), (27, -0.28), (38, -0.30),
                (40, -0.24), (42, 0.24), (45, 0.14), (50, 0.08), (54, 0.12), (58, 0.04), (64, -0.04), (75, 0.0)],
        "hp": [(0, 0.0), (6, -0.06), (22, -0.10), (38, -0.10), (40, -0.02), (42, 0.22), (46, 0.10), (54, 0.06),
               (64, 0.0), (75, 0.0)],
        "hr": [(0, 0.0), (40, 0.0), (42, -0.20), (45, 0.10), (50, 0.0)],
        "jaw": [(0, 0.0), (8, 0.15), (11, 0.05), (15, 0.15), (18, 0.05), (36, 0.10), (40, 0.30), (43, 0.36),
                (48, 0.10), (60, 0.04), (75, 0.0)],
        "earp": [(0, 0.0), (5, -0.5), (60, -0.4), (75, 0.0)],
        "tailp": [(0, 0.0), (8, -0.35), (48, -0.30), (56, -0.20), (75, 0.0)],
        "mane": [(0, 0.0), (20, -0.12), (40, 0.08), (56, 0.0), (75, 0.0)],
    }).add(run_body).add(lambda fr: ret.body(fr) if fr >= R0 else {}).add(
        shake(4, 12, 6.5, [0.06, 0.08], keys=("hy", "hr"))).add(
        shake(13, 21, 6.5, [0.06, 0.08], keys=("hy", "hr")))
    a = b.toe0(FR)
    scrape = path([(2, a), (6, a + [0.20, 0.13, 0.0]), (9, a + [0.18, 0.0, 0.0]), (12, a + [-0.12, 0.0, 0.0]),
                   (14, a + [0.02, 0.12, 0.0]), (16, a + [0.16, 0.0, 0.0]), (19, a + [-0.12, 0.0, 0.0]),
                   (22, a + [0.0, 0.08, 0.0]), (24, a)])
    rear = {FR: (39, 44, 48, 0.20), FL: (40, 45, 48, 0.16)}  # forefeet off the ground in the toss (f0, peak, f1, m)

    def legs(fr, prm):
        out = {}
        for k in b.legs:
            if fr < R0:
                spec = gal(fr, k)
                if k == FR and 2 < fr < 24:
                    p = scrape(fr)
                    spec = q.swing(FR, p, 0.6 * bump(2, 5, 9, fr) + 0.6 * bump(12, 14, 16, fr)) if p[1] > 0.004 else q.planted(FR, p)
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


def roar(q):
    """60 f, sound on frame 14 (the roar that opens a fight). The boar lowers its head and grunts, then throws it up
    with the jaws wide in a squealing roar, ears pinned back, thrashing its head from side to side with a stamp
    of a forefoot; it shakes off the roar and settles."""
    b = q.b
    N = 60
    lay = Layers(breathing(26, 0.5)).keys({
        "px": [(0, 0.0), (8, 0.03), (14, -0.02), (40, -0.02), (50, -0.01), (60, 0.0)],
        "py": [(0, 0.0), (8, -0.05), (14, -0.04), (40, -0.04), (50, -0.02), (60, 0.0)],
        "pp": [(0, 0.0), (8, -0.03), (14, 0.03), (40, 0.025), (50, 0.0), (60, 0.0)],
        "cp": [(0, 0.0), (8, -0.06), (14, 0.06), (40, 0.04), (50, 0.0), (60, 0.0)],
        "n1p": [(0, 0.0), (8, -0.22), (12, 0.10), (15, 0.34), (40, 0.30), (47, 0.04), (54, -0.04), (60, 0.0)],
        "hp": [(0, 0.0), (8, -0.08), (15, 0.24), (40, 0.22), (48, 0.0), (60, 0.0)],
        "jaw": [(0, 0.0), (8, 0.08), (12, 0.30), (15, 0.46), (38, 0.40), (44, 0.12), (50, 0.0), (60, 0.0)],
        "earp": [(0, 0.0), (8, 0.10), (14, -0.55), (42, -0.45), (54, 0.0), (60, 0.0)],
        "mane": [(0, 0.0), (10, -0.05), (15, -0.18), (40, -0.15), (52, 0.0), (60, 0.0)],
        "tailp": [(0, 0.0), (10, -0.20), (15, -0.40), (42, -0.35), (56, 0.0), (60, 0.0)],
    }).add(lambda fr: {"hy": 0.16 * np.sin(2 * np.pi * 2.6 * (fr - 16) / 30.0) * bump(15, 22, 40, fr),
                       "n1y": 0.10 * np.sin(2 * np.pi * 2.6 * (fr - 17) / 30.0) * bump(15, 22, 40, fr),
                       "hr": 0.12 * np.sin(2 * np.pi * 2.6 * (fr - 16) / 30.0 + 0.5) * bump(15, 22, 40, fr)}).add(
        shake(44, 54, 7.0, [0.08, 0.10], keys=("hy", "hr")))
    a = b.toe0(FL)

    def legs(fr, prm):
        out = q.stance()
        p, w = arc_step(a, a + np.array([0.04, 0.0, 0.0]), 18, 24, fr, 0.20)
        out[FL] = q.swing(FL, p, w) if w > 0 else q.planted(FL, p)
        if fr >= 24:
            p, w = arc_step(a + np.array([0.04, 0.0, 0.0]), a, 30, 36, fr, 0.16)
            out[FL] = q.swing(FL, p, w) if w > 0 else q.planted(FL, p)
        return out
    return q.build(N, lay, legs)


CLIPS = {"attack_tusk": attack_tusk, "attack_stomp": attack_stomp, "attack_charge": attack_charge, "hit": hit,
         "death": death, "roar": roar}


def clips(body, only=None):
    q = rig(body)
    return {k: f(q) for k, f in CLIPS.items() if only is None or k in only}
