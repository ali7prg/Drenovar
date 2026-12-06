"""Камнеклык (armoured boar): fight clips on the runtime rig. Frames, events and controller motion are the
manifest's."""
import numpy as np

from quad import Quad, Layers, breathing, shake, arc_step, path, Gallop  # noqa: F401
from core import qz, bump, ease  # noqa: F401

FL, FR, HL, HR = ("Front", "L"), ("Front", "R"), ("Hind", "L"), ("Hind", "R")


def rig(body):
    q = Quad(body)
    q.chains = {"tail": (q.tail, 110.0, 9.0, 0.8, (0.0, 0.018, -0.022))}
    return q


def attack_tusk(q):
    """36 f: windup 0-12, whoosh 13, contact 15, recovery 18. A snort and a toss of the head, then the head goes
    down low with the tusks levelled, the weight rocks back onto the haunches; the boar drives forward with a
    stamp of the near forefoot, gores low on the contact and rips up and across with neck and shoulders, the
    front end lifting with the rip; the head comes down with a grunting shake and the foot steps back."""
    b = q.b
    N = 36
    lay = Layers(breathing(26, 0.8)).keys({
        "px": [(0, 0.0), (4, -0.03), (10, -0.12), (12, -0.10), (15, 0.20), (18, 0.18), (24, 0.06), (30, -0.012),
               (36, 0.0)],
        "py": [(0, 0.0), (10, -0.07), (15, -0.04), (18, -0.01), (24, -0.02), (36, 0.0)],
        "pp": [(0, 0.0), (10, 0.04), (15, -0.05), (18, 0.02), (24, 0.0), (36, 0.0)],
        "s1p": [(0, 0.0), (10, 0.05), (15, -0.04), (19, 0.02), (28, 0.0), (36, 0.0)],
        "cp": [(0, 0.0), (10, -0.08), (15, -0.02), (19, 0.06), (25, 0.0), (36, 0.0)],
        "n1p": [(0, 0.0), (3, 0.08), (6, -0.08), (10, -0.20), (13, -0.24), (15, -0.18), (18, 0.28), (21, 0.22),
                (27, 0.0), (36, 0.0)],
        "n2p": [(0, 0.0), (10, -0.06), (15, -0.04), (18, 0.14), (24, 0.0), (36, 0.0)],
        "hp": [(0, 0.0), (10, -0.08), (13, -0.04), (15, 0.0), (18, 0.24), (21, 0.16), (28, 0.0), (36, 0.0)],
        "hr": [(0, 0.0), (15, 0.0), (18, -0.26), (22, 0.15), (27, -0.05), (32, 0.0), (36, 0.0)],
        "n1y": [(0, 0.0), (15, 0.0), (18, 0.13), (24, -0.04), (36, 0.0)],
        "cr": [(0, 0.0), (15, 0.0), (18, -0.08), (24, 0.03), (36, 0.0)],
        "jaw": [(0, 0.0), (8, 0.10), (15, 0.25), (18, 0.36), (24, 0.05), (36, 0.0)],
        "earp": [(0, 0.0), (4, -0.5), (28, -0.3), (36, 0.0)],
        "tailp": [(0, 0.0), (6, -0.35), (18, -0.20), (36, 0.0)],
        "mane": [(0, 0.0), (10, -0.10), (18, 0.08), (28, 0.0), (36, 0.0)],
        "gF": [(0, 0.0), (10, 0.06), (15, -0.08), (19, 0.04), (36, 0.0)],
    }).add(shake(1, 8, 6.0, [0.10, 0.12], keys=("hy", "hr"))).add(shake(27, 35, 6.5, [0.08, 0.10], keys=("hy", "hr")))
    a = b.toe0(FR)
    stamp = a + np.array([0.17, 0.0, 0.0])

    def legs(fr, prm):
        out = q.stance()
        if fr <= 18:
            p, w = arc_step(a, stamp, 10, 15, fr, 0.14)
        else:
            p, w = arc_step(stamp, a, 24, 30, fr, 0.10)
        out[FR] = q.swing(FR, p, w) if w > 0 else q.planted(FR, p)
        return out
    return q.build(N, lay, legs)


def attack_stomp(q):
    """54 f: windup 0-27, contact = dust 28, recovery 31. The weight rocks back onto the hind legs, the front end
    rears up with the forefeet tucked and a roar, hangs at the top, then crashes down: both forefeet slam into the
    ground on frame 28 a little ahead, the chest and head drive down through the impact and the armour shudders;
    the forefeet step back under the shoulders and the boar settles."""
    b = q.b
    N = 54
    lay = Layers(breathing(26, 0.6)).keys({
        "px": [(0, 0.0), (8, -0.12), (18, -0.14), (23, -0.10), (28, 0.12), (32, 0.10), (40, 0.04), (48, 0.0),
               (54, 0.0)],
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
    land = {FL: 0.12, FR: 0.16}
    back = {FL: (38, 44), FR: (41, 47)}
    rear = {}
    for key, f0 in ((FL, 9), (FR, 10)):
        a = b.toe0(key)
        rear[key] = (f0, path([(f0, a), (f0 + 5, a + [0.10, 0.45, 0.0]), (f0 + 10, a + [0.06, 0.76, 0.0]),
                               (23, a + [0.15, 0.62, 0.0]), (26, a + [0.19, 0.24, 0.0]), (28, a + [land[key], 0.0, 0.0])]))
    flex = Layers().keys({"w": [(9, 0.0), (14, 0.9), (22, 0.8), (26, 0.3), (28, 0.0)]})

    def legs(fr, prm):
        out = q.stance()
        for key in (FL, FR):
            f0, pth = rear[key]
            a = b.toe0(key)
            if f0 < fr < 28:
                w = flex(fr)["w"]
                spec = q.swing(key, pth(fr), w)
                out[key] = spec
            elif fr >= 28:
                p, w = arc_step(a + [land[key], 0.0, 0.0], a, back[key][0], back[key][1], fr, 0.09)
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
    head and tusks drop onto the ground, the upper legs stick out and sag, a last breath and a kick, then still."""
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
        FR: dict(release=27, lie=43, pose=(0.25, -0.10, 0.05, -0.30), roll=0.30, settle=(44, 52)),
        HR: dict(release=29, lie=44, pose=(-0.20, 0.10, -0.05, -0.30), roll=0.30, settle=(44, 52)),
        FL: dict(release=32, lie=48, pose=(0.35, -0.10, 0.05, -0.35), roll=-0.85, settle=(46, 56)),
        HL: dict(release=34, lie=50, pose=(-0.35, 0.15, -0.05, -0.30), roll=-0.85, settle=(48, 58)),
    }
    return die(q, N, lay, 44, legs, bounce=lambda fr: 0.03 * bump(44, 47, 52, fr),
               twitch=lambda fr: {HL: (0.20 * bump(63, 67, 74, fr), -0.15 * bump(64, 68, 75, fr))}, hold=8,
               head_settle=(44, 52), tail_settle=(44, 54))


def attack_charge(q):
    """75 f: scrape 9 and 16, launch 27, contact 40, brake = recovery 51; the controller carries the body 3.0 m
    from frame 27 to 48, creeps on to 3.18 m by 56 and backs it to its place by 75 (manifest forward_m). The boar
    lowers its head and paws the ground twice with the near forefoot, snorting, the weight rocking back; it bursts
    into a gallop, every hoof planted on the ground while it carries weight, head low and tusks levelled; on the
    contact it rams and tosses its head up through the target; it brakes with the forefeet braced and the hooves
    skidding, then springs back to its place in two heavy bounds and settles."""
    b = q.b
    N = 75
    F = np.array(b.man["clips"]["attack_charge"]["motion"]["forward_m"], float)
    stride = 1.25
    gal = Gallop(q, F, start=27, skid=48, stride=stride, duty=0.40,
                 offsets={HL: 0.16, HR: 0.26, FL: 0.58, FR: 0.70}, lift=0.20, reach=0.26)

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
               (36, 0.04), (38, 0.05), (40, 0.10), (43, 0.04), (48, -0.06), (53, -0.16), (56, -0.12), (59, 0.06), (64, 0.0), (67, 0.06),
               (71, -0.02), (75, 0.0)],
        "py": [(0, 0.0), (6, -0.06), (22, -0.10), (26, -0.12), (30, -0.04), (48, -0.06), (53, -0.12), (57, -0.14),
               (59, -0.06), (62, 0.14), (65, -0.10), (67, -0.08), (70, 0.12), (73, -0.10), (75, 0.0)],
        "pp": [(0, 0.0), (8, 0.04), (16, 0.04), (24, 0.06), (28, -0.03), (40, -0.04), (42, 0.09), (44, 0.12), (48, 0.06),
               (53, 0.10), (57, 0.09), (59, 0.10), (62, 0.04), (65, -0.04), (68, 0.06), (71, 0.02), (73, -0.04),
               (75, 0.0)],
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
    }).add(run_body).add(shake(4, 12, 6.5, [0.06, 0.08], keys=("hy", "hr"))).add(
        shake(13, 21, 6.5, [0.06, 0.08], keys=("hy", "hr")))
    a = b.toe0(FR)
    scrape = path([(2, a), (6, a + [0.20, 0.13, 0.0]), (9, a + [0.18, 0.0, 0.0]), (12, a + [-0.12, 0.0, 0.0]),
                   (14, a + [0.02, 0.12, 0.0]), (16, a + [0.16, 0.0, 0.0]), (19, a + [-0.12, 0.0, 0.0]),
                   (22, a + [0.0, 0.08, 0.0]), (24, a)])
    # the return: two bounds back (paws held in the model frame while on the ground: they skid with the body)
    skid_at = {k: gal(56, k)["toe"] for k in b.legs}
    mid = {k: b.toe0(k) + np.array([0.04 if k[0] == "Front" else -0.02, 0.0, 0.0]) for k in b.legs}
    bounds = [(58, 65, 59, 64), (67, 73, 68, 72)]       # (push, land, lift-off, touch-down) per bound
    rear = {FR: (40, 44, 48, 0.20), FL: (41, 45, 48, 0.16)}  # forefeet off the ground in the toss (f0, peak, f1, m)
    land_lag = {FL: 1, FR: 1, HL: 0, HR: 0}

    def legs(fr, prm):
        out = {}
        for k in b.legs:
            if fr < 56:
                spec = gal(fr, k)
                if k == FR and 2 < fr < 24:
                    p = scrape(fr)
                    spec = q.swing(FR, p, 0.6 * bump(2, 5, 9, fr) + 0.6 * bump(12, 14, 16, fr)) if p[1] > 0.004 else q.planted(FR, p)
                if k in rear and rear[k][0] < fr < rear[k][2]:
                    # the toss heaves the front end up through the target: both forefeet leave the ground and
                    # come down braced into the brake
                    h = bump(rear[k][0], rear[k][1], rear[k][2], fr)
                    spec = q.swing(k, np.asarray(spec["toe"], float) + np.array([0.0, rear[k][3] * h, 0.0]), 0.8 * h)
                out[k] = spec
                continue
            if fr <= bounds[0][2] + land_lag[k] * 0:
                out[k] = q.planted(k, skid_at[k])
                continue
            done = False
            for i, (push, land, off, down) in enumerate(bounds):
                p0 = skid_at[k] if i == 0 else mid[k]
                p1 = mid[k] if i == 0 else b.toe0(k)
                down = down + land_lag[k]
                if off < fr < down:
                    s = (fr - off) / float(down - off)
                    e = s * s * (3 - 2 * s)
                    p = p0 + (p1 - p0) * e + np.array([0.0, 0.26 * np.sin(np.pi * s), 0.0])
                    out[k] = q.swing(k, p, np.sin(np.pi * s))
                    done = True
                    break
                if i == 0 and down <= fr <= bounds[1][2]:
                    out[k] = q.planted(k, mid[k])
                    done = True
                    break
            if not done:
                out[k] = q.planted(k, b.toe0(k) if fr >= bounds[1][3] else skid_at[k])
        return out
    return q.build(N, lay, legs, ctl=lambda fr: np.array([F[min(fr, N)], 0.0, 0.0]))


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
