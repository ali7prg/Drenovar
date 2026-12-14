"""Тенерис (dire wolf): fight clips on the runtime rig. Frames, events and controller motion are the manifest's."""
import numpy as np

from quad import Quad, Layers, breathing, shake, arc_step, body_step, front_flex, path  # noqa: F401
from core import qz, qy, qx, ease, ss, bump, q_mul, I4  # noqa: F401

FL, FR, HL, HR = ("Front", "L"), ("Front", "R"), ("Hind", "L"), ("Hind", "R")


def rig(body):
    q = Quad(body)
    q.chains = {
        "tail": (q.tail, 70.0, 8.0, 0.8, (0.0, 0.020, -0.028)),
        "ears": ([n for n, _ in q.ears][:1], 260.0, 16.0, 0.0, (0.004, 0.0, 0.0)),
    }
    q.chains = {"tail": q.chains["tail"]}
    return q


def attack_bite(q):
    """24 f: windup 0-8, whoosh 8, contact 10, recovery 12. Coil back onto the haunches with the head up and the
    jaws opening, then a full-length lunge: both forepaws step far into it (the near one last, landing with the
    bite), the hind legs drive and stretch, the spine stretches long, the chest sinks low and the head shoots out
    well past the forepaws to snap on the contact; a tearing head shake, the forepaws step back, settle into the
    idle."""
    b = q.b
    N = 24
    lay = Layers(breathing(30, 0.6)).keys({
        "px": [(0, 0.0), (5, -0.07), (6, -0.04), (8, 0.36), (10, 0.70), (12, 0.68), (15, 0.50), (19, 0.14), (22, -0.01),
               (24, 0.0)],
        "py": [(0, 0.0), (5, -0.12), (7, -0.10), (10, -0.17), (13, -0.15), (17, -0.06), (24, 0.0)],
        "pp": [(0, 0.0), (5, 0.02), (7, 0.0), (10, -0.05), (13, -0.04), (18, -0.01), (24, 0.0)],
        "s1p": [(0, 0.0), (5, 0.08), (7, 0.03), (10, -0.06), (14, -0.03), (24, 0.0)],
        "s2p": [(0, 0.0), (5, 0.06), (7, 0.02), (10, -0.05), (14, -0.02), (24, 0.0)],
        "cp": [(0, 0.0), (5, -0.10), (8, -0.04), (10, -0.06), (14, -0.03), (24, 0.0)],
        "n1p": [(0, 0.0), (5, 0.40), (7, 0.24), (10, -0.10), (13, -0.07), (18, 0.0), (24, 0.0)],
        "n2p": [(0, 0.0), (5, 0.14), (7, 0.08), (10, -0.04), (14, 0.0), (24, 0.0)],
        "hp": [(0, 0.0), (5, -0.30), (7, -0.12), (10, 0.36), (13, 0.26), (17, 0.04), (24, 0.0)],
        "jaw": [(0, 0.0), (3, 0.10), (6, 0.42), (8.5, 0.64), (10, -0.03), (14, -0.02), (17, 0.14), (21, 0.02),
                (24, 0.0)],
        "earp": [(0, 0.0), (3, -0.55), (18, -0.45), (24, 0.0)],
        "gF": [(0, 0.0), (5, 0.07), (10, -0.12), (15, -0.04), (24, 0.0)],
        "gH": [(0, 0.0), (5, -0.08), (10, 0.10), (15, 0.03), (24, 0.0)],
        "tailp": [(0, 0.0), (5, -0.30), (10, 0.05), (14, -0.10), (24, 0.0)],
    }).add(shake(11, 19, 5.2, [0.24, 0.36, 0.12], keys=("hy", "hr", "n1y"), phase=(0.0, 1.3, 0.4)))
    steps = {FR: ([0.24, 0.0, -0.02], (3, 10), (14, 20)), FL: ([0.22, 0.0, 0.0], (2, 9), (16, 22)),
             HL: ([0.20, 0.0, 0.0], (7, 12), (17, 23)), HR: ([0.16, 0.0, 0.0], (8, 13), (16, 22))}

    def legs(fr, prm):
        out = q.stance()
        for key, (d, go, back) in steps.items():
            a = b.toe0(key)
            t = a + np.array(d)
            if fr <= go[1] + 2:
                p, w = body_step(a, t, go[0], go[1], fr, prm["px"], lay(go[0])["px"], lay(go[1])["px"], 0.11, flex=0.5)
            else:
                p, w = body_step(t, a, back[0], back[1], fr, prm["px"], lay(back[0])["px"], lay(back[1])["px"], 0.10,
                                 flex=0.5)
            out[key] = q.swing(key, p, w) if w > 0 else q.planted(key, p)
        return out
    return q.build(N, lay, legs)


def attack_claw(q):
    """30 f: windup 0-10, whoosh 11, contact 13, recovery 16. The near (right) forepaw cocks high and out while the
    weight goes back onto the bracing left forepaw, then a raking swipe forward, down and across with the shoulder,
    chest and head driving into it; the paw comes back down on its spot, the body unwinds past the idle and
    settles."""
    b = q.b
    N = 30
    lay = Layers(breathing(30, 0.6)).keys({
        "px": [(0, 0.0), (8, -0.08), (10, 0.02), (13, 0.42), (15, 0.44), (19, 0.20), (25, 0.0), (30, 0.0)],
        "pz": [(0, 0.0), (8, -0.07), (13, 0.03), (20, 0.0), (30, 0.0)],
        "py": [(0, 0.0), (8, -0.02), (11, -0.04), (14, -0.13), (20, -0.04), (30, 0.0)],
        "pp": [(0, 0.0), (8, 0.06), (11, 0.02), (14, -0.08), (20, -0.01), (30, 0.0)],
        "s1p": [(0, 0.0), (8, 0.05), (11, 0.02), (14, -0.05), (22, 0.0), (30, 0.0)],
        "pr": [(0, 0.0), (8, -0.07), (13, 0.07), (20, 0.01), (30, 0.0)],
        "pyw": [(0, 0.0), (8, -0.05), (13, 0.06), (22, 0.0), (30, 0.0)],
        "s2y": [(0, 0.0), (8, -0.07), (13, 0.08), (22, 0.0), (30, 0.0)],
        "cy": [(0, 0.0), (8, -0.13), (13, 0.15), (18, 0.05), (26, -0.01), (30, 0.0)],
        "cr": [(0, 0.0), (8, -0.16), (13, 0.13), (19, 0.02), (30, 0.0)],
        "cp": [(0, 0.0), (8, 0.05), (13, -0.07), (20, 0.0), (30, 0.0)],
        "n1p": [(0, 0.0), (8, 0.22), (13, -0.06), (18, 0.0), (30, 0.0)],
        "n1y": [(0, 0.0), (8, -0.12), (13, 0.14), (20, 0.02), (30, 0.0)],
        "hp": [(0, 0.0), (8, -0.14), (13, 0.12), (20, 0.0), (30, 0.0)],
        "hy": [(0, 0.0), (8, -0.10), (13, 0.12), (30, 0.0)],
        "hr": [(0, 0.0), (8, 0.10), (13, -0.12), (20, 0.0), (30, 0.0)],
        "jaw": [(0, 0.0), (5, 0.22), (11, 0.48), (14, 0.34), (20, 0.08), (26, 0.0)],
        "earp": [(0, 0.0), (4, -0.6), (22, -0.4), (30, 0.0)],
        "gFR": [(0, 0.0), (8, 0.30), (11, 0.12), (13, -0.14), (18, -0.05), (30, 0.0)],
        "gFL": [(0, 0.0), (8, -0.04), (13, 0.07), (24, 0.0)],
        "tailp": [(0, 0.0), (8, -0.25), (14, -0.10), (30, 0.0)],
        "taily": [(0, 0.0), (8, -0.25), (13, 0.35), (20, -0.10), (30, 0.0)],
    })
    a = b.toe0(FR)
    swipe = path([(1, a), (8, a + [-0.02, 0.92, 0.20]), (10, a + [0.30, 0.80, 0.10]), (12, a + [0.60, 0.32, -0.08]),
                  (13, a + [0.66, 0.11, -0.18]), (15, a + [0.60, 0.07, -0.30]), (18, a + [0.40, 0.14, -0.24]),
                  (21, a + [0.12, 0.12, -0.08]), (24, a)])
    paw = Layers().keys({"paw": [(1, 0.0), (5, -1.0), (8, -0.8), (10, 0.40), (11, 0.30), (12, 0.05), (13, -0.25),
                                 (14, -0.48), (15, -0.6), (18, -0.7), (21, -0.4), (24, 0.0)],
                         "meta": [(1, 0.0), (5, -0.9), (8, -0.7), (10, 0.15), (13, -0.2), (17, -0.5), (21, -0.3),
                                  (24, 0.0)]})

    steps = {FL: ([0.20, 0.0, 0.0], (8, 12), (19, 25)), HL: ([0.14, 0.0, 0.0], (10, 14), (20, 26)),
             HR: ([0.12, 0.0, 0.0], (11, 15), (21, 27))}

    def legs(fr, prm):
        out = q.stance()
        for key, (d, go, back) in steps.items():
            a_ = b.toe0(key)
            t = a_ + np.array(d)
            if fr <= go[1] + 2:
                p, w = body_step(a_, t, go[0], go[1], fr, prm["px"], lay(go[0])["px"], lay(go[1])["px"], 0.09, flex=0.45)
            else:
                p, w = body_step(t, a_, back[0], back[1], fr, prm["px"], lay(back[0])["px"], lay(back[1])["px"], 0.08,
                                 flex=0.4)
            out[key] = q.swing(key, p, w) if w > 0 else q.planted(key, p)
        if 1 < fr < 24:
            k = paw(fr)
            spec = q.planted(FR, swipe(fr), paw=qz(k.get("paw", 0.0)), meta=qz(k.get("meta", 0.0)))
            spec["swing"] = True
            out[FR] = spec
        return out
    return q.build(N, lay, legs)


def attack_pounce(q):
    """48 f: windup 0-31 (takeoff 15), contact = land 32, recovery 35; the controller carries the body 3.2 m from
    frame 15 to 31 (manifest forward_m). A deep crouch with the hind end gathering and a hunter's wiggle, an
    explosive take-off (forepaws first, hind paws push until the body is under way), a long stretched flight with
    the forepaws reaching, jaws wide; the forepaws land first and the near one slams down on the contact with the
    bite, the chest sinks deep into the landing, the hind paws land and absorb, a tearing shake, then the paws
    step back under the body and it rises."""
    b = q.b
    N = 48
    fwd = np.array(b.man["clips"]["attack_pounce"]["motion"]["forward_m"], float)

    def F(fr):
        return float(np.interp(fr, np.arange(len(fwd)), fwd))
    lay = Layers().keys({
        "py": [(0, 0.0), (9, -0.42), (13, -0.48), (15, -0.34), (17, -0.10), (19, 0.10), (21, 0.26), (24, 0.30), (28, 0.13),
               (31, -0.08), (32, -0.15), (34, -0.27), (36, -0.33), (40, -0.20), (44, -0.05), (48, 0.0)],
        "px": [(0, 0.0), (9, -0.18), (14, -0.23), (17, -0.06), (24, 0.04), (31, 0.10), (34, 0.20), (38, 0.13),
               (44, 0.02), (48, 0.0)],
        "pp": [(0, 0.0), (9, -0.07), (12, -0.09), (14, 0.0), (16, 0.14), (18, 0.14), (23, 0.0), (28, -0.13), (31, -0.18),
               (34, -0.10), (38, 0.02), (44, 0.0), (48, 0.0)],
        "s1p": [(0, 0.0), (9, 0.03), (14, 0.02), (18, -0.08), (22, -0.15), (27, -0.10), (31, 0.02), (34, 0.09),
                (40, 0.02), (48, 0.0)],
        "s2p": [(0, 0.0), (9, 0.03), (14, 0.02), (18, -0.06), (22, -0.13), (27, -0.08), (31, 0.02), (34, 0.07),
                (40, 0.01), (48, 0.0)],
        "cp": [(0, 0.0), (9, -0.07), (14, -0.06), (18, 0.04), (22, 0.07), (28, 0.02), (32, -0.10), (36, -0.06),
               (42, 0.0), (48, 0.0)],
        "n1p": [(0, 0.0), (9, -0.16), (14, -0.12), (18, 0.06), (24, 0.06), (29, -0.06), (32, -0.26), (36, -0.18),
                (42, -0.04), (48, 0.0)],
        "n2p": [(0, 0.0), (9, -0.04), (18, 0.04), (32, -0.08), (40, 0.0), (48, 0.0)],
        "hp": [(0, 0.0), (9, 0.22), (14, 0.18), (18, 0.0), (26, 0.06), (30, 0.16), (32, 0.20), (36, 0.08),
               (42, 0.02), (48, 0.0)],
        "jaw": [(0, 0.0), (9, 0.10), (14, 0.16), (20, 0.42), (27, 0.68), (30, 0.74), (31, 0.38), (32, -0.03), (36, 0.0),
                (39, 0.16), (44, 0.02), (48, 0.0)],
        "earp": [(0, 0.0), (5, -0.6), (40, -0.5), (48, 0.0)],
        "gF": [(0, 0.0), (9, 0.08), (15, 0.04), (20, -0.18), (26, -0.22), (31, -0.06), (33, 0.12), (38, 0.04),
               (48, 0.0)],
        "gH": [(0, 0.0), (9, -0.10), (15, -0.04), (19, 0.20), (25, 0.10), (31, -0.10), (35, -0.06), (42, 0.0)],
        "tailp": [(0, 0.0), (9, 0.05), (16, -0.20), (24, -0.40), (30, -0.30), (33, 0.15), (38, 0.05), (48, 0.0)],
        "belly": [(0, 0.0), (9, 0.03), (20, -0.03), (33, 0.03), (48, 0.0)],
    }).add(lambda fr: {"pyw": 0.06 * np.sin(2 * np.pi * (fr - 4) / 7.5) * bump(4, 8, 13, fr),
                       "taily": 0.20 * np.sin(2 * np.pi * (fr - 4) / 7.5 - 0.8) * bump(4, 8, 14, fr)}).add(
        shake(33, 42, 4.6, [0.20, 0.30, 0.10], keys=("hy", "hr", "n1y"), phase=(0.0, 1.3, 0.4)))

    def body_off(fr):
        p = lay(fr)
        return np.array([p["px"], p["py"], 0.0])

    def world_planted(key, fr, Wx):
        """Model point of a paw planted at world x offset Wx from its base spot."""
        return b.toe0(key) + np.array([Wx - F(fr), 0.0, 0.0])

    land = {FL: 0.24, FR: 0.32, HL: 0.20, HR: 0.22}
    plan = {  # lift, land, flight keys relative to the body (frame, offset from the base spot)
        FL: (13, 31, [(16, [0.16, 0.40, 0.0]), (21, [0.56, 0.58, 0.0]), (25, [0.62, 0.46, 0.0]), (29, [0.32, 0.17, 0.0])]),
        FR: (14, 32, [(17, [0.16, 0.42, 0.0]), (22, [0.58, 0.60, 0.0]), (26, [0.64, 0.48, 0.0]), (30, [0.36, 0.20, 0.0])]),
        HL: (17, 34, [(20, [-0.92, 0.30, 0.0]), (24, [-0.78, 0.44, 0.0]), (29, [-0.10, 0.40, 0.0]), (32, [0.20, 0.14, 0.0])]),
        HR: (18, 35, [(21, [-0.92, 0.30, 0.0]), (25, [-0.76, 0.44, 0.0]), (30, [-0.08, 0.40, 0.0]), (33, [0.22, 0.14, 0.0])]),
    }
    back = {FR: (37, 42), FL: (39, 44), HL: (40, 45), HR: (41, 46)}
    paths = {}
    for key, (f0, f1, mid) in plan.items():
        keys = [(f0, world_planted(key, f0, 0.0))]
        for f, o in mid:
            keys.append((f, b.toe0(key) + body_off(f) + np.array(o)))
        keys.append((f1, world_planted(key, f1, F(N) + land[key])))
        paths[key] = path(keys)

    def legs(fr, prm):
        out = {}
        for key, (f0, f1, mid) in plan.items():
            if fr <= f0:
                out[key] = q.planted(key, world_planted(key, fr, 0.0))
            elif fr < f1:
                s = (fr - f0) / (f1 - f0)
                w = np.sin(np.pi * s) ** 0.7
                kind = key[0]
                spec = q.planted(key, paths[key](fr), paw=qz((-0.7 if kind == "Front" else -0.6) * w),
                                 meta=qz((-0.6 if kind == "Front" else 0.5) * w))
                spec["swing"] = True
                out[key] = spec
            else:
                g0, g1 = back[key]
                a = world_planted(key, fr, F(N) + land[key])
                p, w = arc_step(a, b.toe0(key), g0, g1, fr, 0.09)
                out[key] = q.swing(key, p, w) if 0 < w else q.planted(key, p)
        return out
    return q.build(N, lay, legs, ctl=lambda fr: np.array([F(fr), 0.0, 0.0]))


def hit(q):
    """15 f, hit on frame 2: a sharp flinch away (body jolts back and down, head thrown up and aside, ears flat,
    a yelp), the near forepaw staggers half a step back, recovery with a shake of the head, back to the idle."""
    b = q.b
    N = 15
    lay = Layers().keys({
        "px": [(0, 0.0), (2, -0.10), (4, -0.12), (8, -0.03), (12, 0.008), (15, 0.0)],
        "py": [(0, 0.0), (2, -0.03), (4, -0.06), (9, -0.02), (15, 0.0)],
        "pr": [(0, 0.0), (2, -0.06), (5, 0.03), (10, -0.01), (15, 0.0)],
        "pp": [(0, 0.0), (2, 0.05), (6, -0.02), (15, 0.0)],
        "cp": [(0, 0.0), (2, 0.06), (6, -0.02), (15, 0.0)],
        "cr": [(0, 0.0), (2, 0.06), (6, -0.02), (15, 0.0)],
        "n1p": [(0, 0.0), (2, 0.28), (4, 0.22), (8, -0.04), (12, 0.02), (15, 0.0)],
        "n1y": [(0, 0.0), (2, 0.10), (7, 0.03), (15, 0.0)],
        "hp": [(0, 0.0), (2, 0.12), (5, -0.10), (9, 0.02), (15, 0.0)],
        "hy": [(0, 0.0), (2, 0.20), (6, 0.08), (10, -0.04), (15, 0.0)],
        "hr": [(0, 0.0), (2, -0.15), (6, 0.06), (15, 0.0)],
        "jaw": [(0, 0.0), (1.5, 0.36), (4, 0.28), (8, 0.05), (15, 0.0)],
        "earp": [(0, 0.0), (1.5, -0.7), (10, -0.3), (15, 0.0)],
        "tailp": [(0, 0.0), (2, 0.2), (6, -0.1), (15, 0.0)],
        "belly": [(0, 0.0), (2, 0.03), (15, 0.0)],
    })
    a = b.toe0(FR)
    back = a + np.array([-0.10, 0.0, 0.01])

    def legs(fr, prm):
        out = q.stance()
        if fr <= 6:
            p, w = arc_step(a, back, 0.5, 4.5, fr, 0.07)
        else:
            p, w = arc_step(back, a, 8, 13, fr, 0.06)
        out[FR] = q.swing(FR, p, w) if w > 0 else q.planted(FR, p)
        return out
    return q.build(N, lay, legs)


def death(q):
    """72 f: collapse 10, ground_contact 34, dead 72. The killing blow throws the head up with a cry, the body
    staggers back, the near forepaw gives way and the front pitches down, the hind legs buckle, the wolf rolls onto
    its right side and slams into the ground on frame 34 (the trunk's real contact), rebounds a little, head and
    tail drop onto the floor, the upper legs flop over, a last breath and a twitch of the hind leg, then still."""
    from death import death as die
    N = 72
    lay = Layers().keys({
        "px": [(0, 0.0), (3, -0.05), (8, -0.05), (20, 0.04), (34, 0.10), (72, 0.10, "hold")],
        "py": [(0, 0.0), (3, 0.02), (8, -0.08), (14, -0.19), (22, -0.33), (28, -0.46), (31, -0.56), (34, -0.78), (72, -0.86, "hold")],
        "pp": [(0, 0.0), (3, 0.07), (10, -0.12), (20, -0.15), (34, -0.04), (72, -0.02, "hold")],
        "pr": [(0, 0.0), (6, 0.02), (12, 0.12), (20, 0.50), (28, 1.02), (34, 1.40), (40, 1.50), (72, 1.50, "hold")],
        "pyw": [(0, 0.0), (12, 0.04), (34, 0.10), (72, 0.10, "hold")],
        "s1p": [(0, 0.0), (10, 0.05), (34, -0.03), (72, -0.05, "hold")],
        "s2p": [(0, 0.0), (10, 0.04), (34, -0.03), (72, -0.04, "hold")],
        "s1r": [(0, 0.0), (20, 0.10), (34, 0.04), (72, 0.04, "hold")],
        "cr": [(0, 0.0), (14, 0.12), (30, 0.14), (72, 0.10, "hold")],
        "cp": [(0, 0.0), (3, 0.05), (14, -0.06), (72, -0.04, "hold")],
        "n1p": [(0, 0.0), (2, 0.30), (5, 0.24), (12, -0.10), (24, -0.24), (34, -0.30), (72, -0.30, "hold")],
        "n1r": [(0, 0.0), (20, 0.06), (36, 0.22), (72, 0.22, "hold")],
        "hp": [(0, 0.0), (2, 0.12), (10, -0.10), (34, -0.14), (72, -0.12, "hold")],
        "jaw": [(0, 0.0), (2, 0.50), (6, 0.40), (14, 0.24), (34, 0.14), (38, 0.24), (50, 0.12), (72, 0.12, "hold")],
        "earp": [(0, 0.0), (2, -0.65), (24, -0.35), (60, -0.40), (72, -0.40, "hold")],
        "tailp": [(0, 0.0), (10, 0.25), (34, 0.45), (72, 0.45, "hold")],
        "belly": [(0, 0.0), (40, 0.0), (50, 0.03), (58, -0.02), (64, 0.0), (72, 0.0, "hold")],
        "gF": [(0, 0.0), (10, -0.06), (30, 0.04), (72, 0.04, "hold")],
    })
    legs = {
        FR: dict(release=12, lie=30, pose=(0.30, -0.10, 0.10, -0.35), roll=0.35, settle=(36, 46)),
        HR: dict(release=13, lie=33, pose=(-0.25, 0.10, -0.10, -0.30), roll=0.35, settle=(36, 46)),
        FL: dict(release=19, lie=36, pose=(0.40, -0.15, 0.10, -0.45), roll=-0.55, settle=(34, 44)),
        HL: dict(release=22, lie=38, pose=(-0.30, 0.15, -0.10, -0.35), roll=-0.55, settle=(36, 46)),
    }
    return die(q, N, lay, 34, legs, bounce=lambda fr: 0.035 * bump(34, 37, 42, fr),
               twitch=lambda fr: {HL: (0.22 * bump(53, 57, 64, fr), -0.18 * bump(54, 58, 65, fr))}, hold=8,
               head_settle=(33, 40), tail_settle=(34, 46))


def howl(q):
    """75 f, sound on frame 18 (the roar that opens a fight and telegraphs the pounce). The wolf drops its head and
    draws breath, then rises on its forelegs with the chest thrown out, neck stretched up and head raised to the
    sky, jaws wide, ears flat; it holds the howl with a tremble through the head and the breath going out of the
    chest, then comes down into the idle with a snort."""
    N = 75
    lay = Layers(breathing(30, 0.4)).keys({
        "px": [(0, 0.0), (9, 0.03), (17, 0.0), (50, 0.0), (62, 0.0), (75, 0.0)],
        "py": [(0, 0.0), (9, -0.06), (17, -0.09), (50, -0.08), (62, -0.02), (75, 0.0)],
        "pp": [(0, 0.0), (9, -0.03), (17, 0.05), (50, 0.045), (62, 0.0), (75, 0.0)],
        "s1p": [(0, 0.0), (9, -0.02), (17, 0.02), (50, 0.02), (62, 0.0), (75, 0.0)],
        "cp": [(0, 0.0), (9, -0.05), (17, 0.06), (50, 0.04), (62, 0.0), (75, 0.0)],
        "n1p": [(0, 0.0), (9, -0.18), (14, 0.30), (18, 0.56), (50, 0.54), (58, 0.20), (66, -0.04), (75, 0.0)],
        "n2p": [(0, 0.0), (9, -0.06), (18, 0.20), (50, 0.18), (60, 0.02), (75, 0.0)],
        "hp": [(0, 0.0), (9, 0.08), (15, 0.22), (19, 0.40), (50, 0.38), (58, 0.12), (66, -0.04), (75, 0.0)],
        "jaw": [(0, 0.0), (9, 0.06), (15, 0.28), (19, 0.56), (46, 0.50), (52, 0.30), (58, 0.06), (64, 0.12),
                (68, 0.0), (75, 0.0)],
        "tongue": [(0, 0.0), (18, 0.10), (50, 0.10), (60, 0.0)],
        "earp": [(0, 0.0), (8, 0.10), (16, -0.45), (52, -0.40), (66, 0.0), (75, 0.0)],
        "belly": [(0, 0.0), (9, -0.03), (17, -0.02), (50, 0.03), (62, 0.0), (75, 0.0)],
        "mane": [(0, 0.0), (14, -0.15), (50, -0.12), (64, 0.0)],
        "tailp": [(0, 0.0), (10, 0.10), (18, 0.30), (50, 0.28), (66, 0.0), (75, 0.0)],
        "gF": [(0, 0.0), (17, -0.06), (50, -0.05), (62, 0.0)],
    }).add(lambda fr: {"hy": 0.025 * np.sin(2 * np.pi * 6.0 * fr / 30.0) * bump(19, 26, 50, fr),
                       "hr": 0.02 * np.sin(2 * np.pi * 5.0 * fr / 30.0 + 1.0) * bump(19, 26, 50, fr)}).add(
        shake(62, 70, 6.0, [0.07, 0.09], keys=("hy", "hr")))
    return q.build(N, lay)


CLIPS = {"attack_bite": attack_bite, "attack_claw": attack_claw, "attack_pounce": attack_pounce, "hit": hit,
         "death": death, "howl": howl}


def clips(body, only=None):
    q = rig(body)
    return {k: f(q) for k, f in CLIPS.items() if only is None or k in only}
