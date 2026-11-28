"""The 10 lf_orc_warden clips on the shared `human_shared` rig, authored with the hv2 pose-parameter system
(hv2_clips.make_pose / gait / keyed + hv2_anim IK) plus orc additions:

* horn hand (r_horn 0..1): the right palm rests on the mouth of the drinking horn at his right hip, as in the
  owner's painting; the target rides on the pelvis (the horn is skinned to Hips) and blends with the free arm;
* palm targets (r_palm / l_palm): hands turned palm-forward, fingers up (the drain);
* pointing hands (index straight, r_point / l_point);
* stepping turns: feet step around the root (planted feet fixed in the world); the turn clips counter-rotate them
  against the node yaw rootYawDeg * smoothstep(t / T) applied by the director, the order_point clips turn the
  whole body ~35 deg toward the target first and step back at the end.

In place, 30 fps; loops have identical first / last frames; one-shots start and end on the idle pose."""
import math

import numpy as np

import hv2_anim as A
import hv2_clips as HC
import spec_lf_orc_warden as SP
from hv2_anim import DEG, X, Y, Z, rot, ypr, smooth, smoother

FPS = A.FPS


def unit(v):
    v = np.asarray(v, float)
    return v / max(np.linalg.norm(v), 1e-12)


def frame_cols(a, b):
    a = unit(a)
    b = unit(b - (b @ a) * a)
    return np.stack([a, b, np.cross(a, b)], 1)


def slerp_m(Ra, Rb, t):
    qa, qb = A.matq(Ra), A.matq(Rb)
    if qa @ qb < 0:
        qb = -qb
    d = float(np.clip(qa @ qb, -1, 1))
    if d > 0.9995:
        q = qa + (qb - qa) * t
    else:
        th = math.acos(d)
        q = (math.sin((1 - t) * th) * qa + math.sin(t * th) * qb) / math.sin(th)
    q /= np.linalg.norm(q)
    w, x, y, z = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def heading(deg_):
    a = math.radians(deg_)
    return np.array([math.sin(a), -math.cos(a), 0.0])


class Hands:
    """Rest hand frames + the horn mouth (from the build)."""

    def __init__(self, sk, info):
        self.sk = sk
        self.top = np.asarray(info["horn_top"], float)
        self.hips0 = sk.head("Hips")
        self.d0, self.n0, self.wr0, self.pc0 = {}, {}, {}, {}
        pl = SP.HAND["palm_len"] * SP.HAND["scale"]
        for S in ("Left", "Right"):
            d, t, n = info["hand_bones"][S]["_frame"]
            self.d0[S], self.n0[S] = unit(d), unit(n)
            self.wr0[S] = sk.head(f"{S}Hand")
            self.pc0[S] = self.wr0[S] + self.d0[S] * (0.55 * pl) + self.n0[S] * 0.028

    def horn_target(self, p):
        R_h = ypr(p["hyaw"] * DEG, p["hp"] * DEG, p["hr"] * DEG)
        top = R_h @ (self.top - self.hips0) + self.hips0 + np.array([p["hx"], p["hy"], p["hz"]])
        yaw = rot(Z, p["hyaw"] * DEG)
        fingers = yaw @ unit((0.28, -1.0, -0.40))
        palm = yaw @ unit((0.10, 0.05, -1.0))
        R = frame_cols(fingers, palm) @ frame_cols(self.d0["Right"], self.n0["Right"]).T
        wrist = top + np.array([0.0, 0.0, 0.014]) - R @ (self.pc0["Right"] - self.wr0["Right"])
        return wrist, R

    def palm_rot(self, S, p):
        sx = 1.0 if S == "Left" else -1.0
        yaw = rot(Z, (p["hyaw"] + p["syaw"]) * DEG)
        fingers = yaw @ unit((sx * 0.30, -0.35, 1.0))
        palm = yaw @ unit((sx * 0.15, -1.0, -0.15))
        return frame_cols(fingers, palm) @ frame_cols(self.d0[S], self.n0[S]).T


def defaults():
    return dict(r_horn=1.0, r_palm=0.0, l_palm=0.0, r_point=0.0, l_point=0.0)


# --------------------------------------------------------------------------- pose

def make_pose(cx, p):
    sk = cx.sk
    hd = cx.hands
    P = HC.make_pose(cx, p)
    wh = float(p.get("r_horn", 0.0))
    pw = {"Right": float(p.get("r_palm", 0.0)), "Left": float(p.get("l_palm", 0.0))}
    partial = (0.0 < wh < 1.0) or any(0.0 < w < 1.0 for w in pw.values())
    Mfree = A.solve(sk, HC.make_pose(cx, p))[1] if partial else None

    def free(S):
        Mh = Mfree[f"{S}Hand"]
        wr = Mh[:3, 3]
        Rf = Mh[:3, :3] @ sk.R[f"{S}Hand"][:3, :3].T
        sh = Mfree[f"{S}UpperArm"][:3, 3]
        el = Mfree[f"{S}LowerArm"][:3, 3]
        pole = el - 0.5 * (sh + wr)
        return wr, Rf, unit(pole) if np.linalg.norm(pole) > 1e-4 else np.array([0, 0.5, -0.5])
    if wh > 0:
        wr_t, R_t = hd.horn_target(p)
        pole_t = unit(np.array([-0.70, 0.55, -0.35]))
        if wh < 1:
            wr_f, R_f, pole_f = free("Right")
            k = float(smooth(wh))
            wr_t = wr_f * (1 - k) + wr_t * k
            R_t = slerp_m(R_f, R_t, k)
            pole_t = unit(pole_f * (1 - k) + pole_t * k)
        P.arm["Right"] = dict(wrist=wr_t, elbow=pole_t, hand_rot=R_t, hand_local=False)
    for S, w in pw.items():
        if w <= 0 or S not in P.arm:
            continue
        R_p = hd.palm_rot(S, p)
        if w < 1:
            cur = None if P.arm[S].get("hand_local", True) else P.arm[S].get("hand_rot")
            base_R = cur if cur is not None else free(S)[1]
            R_p = slerp_m(base_R, R_p, float(smooth(w)))
        P.arm[S]["hand_rot"] = R_p
        P.arm[S]["hand_local"] = False
    for s, S in (("r", "Right"), ("l", "Left")):
        k = float(p.get(f"{s}_point", 0.0))
        if k > 0:
            for b, ang in (("Index1", 10.0 + 30.0 * p[f"{s}_curl"]), ("Index2", 20.0 + 45.0 * p[f"{s}_curl"])):
                n = f"{S}{b}"
                P.r(n, rot(sk.R[n][:3, 0], k * ang * DEG))
    return P


# --------------------------------------------------------------------------- helpers

def base_idle(cx):
    b = HC.base(cx)
    b.update(defaults())
    b.update(hz=-0.018, sp=3.0, np_=2.0, hdp=-5.0, l_fwd=6.0, l_elb=18.0, l_curl=0.42, l_wr=0.0, r_curl=0.85)
    for s, sx in (("l", 1.0), ("r", -1.0)):
        b[f"{s}_fx"] = sx * 0.024
        b[f"{s}_kout"] = 6.0
    return b


def stepped(t, t0, t1, h):
    if t <= t0 or t >= t1:
        return 0.0, (0.0 if t <= t0 else 1.0)
    u = (t - t0) / (t1 - t0)
    return h * math.sin(math.pi * u) ** 1.2, float(smoother(u))


def feet_steps(cx, b, p, t, steps, Yn=0.0, lift=0.075):
    """Feet stepping around the root: steps = [(side, t0, t1, deg0, deg1)]; Yn = node yaw (deg) the director
    applies (feet are placed in that yawed world so planted feet do not move).  Returns ({S: world deg}, planted)."""
    ang, planted = {}, {}
    for S in ("Left", "Right"):
        th, lf, moving = None, 0.0, False
        for (FS, t0, t1, a0, a1) in steps:
            if FS != S:
                continue
            if t >= t1:
                th = a1
            elif t > t0:
                lf, u = stepped(t, t0, t1, lift)
                th = a0 + (a1 - a0) * u
                moving = True
                break
            else:
                th = a0 if th is None else th
                break
        th = 0.0 if th is None else th
        s_ = "l" if S == "Left" else "r"
        sx = 1.0 if S == "Left" else -1.0
        rest = cx.ank[S] + np.array([b[f"{s_}_fx"], b[f"{s_}_fy"], 0.0])
        loc = rot(Z, (th - Yn) * DEG) @ rest
        p[f"{s_}_fx"] = loc[0] - cx.ank[S][0]
        p[f"{s_}_fy"] = loc[1] - cx.ank[S][1]
        p[f"{s_}_fz"] = lf
        p[f"{s_}_fyaw"] = th - Yn
        p[f"{s_}_fp"] = -10.0 * math.sin(math.pi * min(1.0, lf / lift)) if moving else 0.0
        p[f"{s_}_kout"] = b[f"{s_}_kout"] + sx * (th - Yn) * 0.8
        ang[S] = th
        planted[S] = (not moving, None, "flat")
    return ang, planted


def keyed_clip(cx, b, sec, keys, post=None, ease=smoother):
    times = HC.frames_for(sec)
    params = []
    for t in times:
        q = HC.keyed(keys, t, ease)
        if post:
            q = post(t, q)
        params.append(q)
    contacts = [{S: (True, None, "flat") for S in ("Left", "Right")} for _ in times]
    return params, contacts


def ramp(t, t0, t1, a, b):
    return a + (b - a) * float(smooth((t - t0) / (t1 - t0))) if t1 > t0 else b


# --------------------------------------------------------------------------- clips

def build_clips(cx):
    HC.CTX[0] = cx
    b = base_idle(cx)
    return [idle(cx, b), walk(cx, b), turn(cx, b, +1), turn(cx, b, -1),
            order_point(cx, b, "lf_orc_order_point", right=True),
            order_point(cx, b, "lf_orc_order_point_left", right=False),
            talk(cx, b), drain(cx, b), roar(cx, b), look(cx, b)]


def idle(cx, b, sec=3.2):
    def f(t, p):
        br = HC.periodic(t, sec, 2)
        ws = HC.periodic(t, sec, 1)
        p["sp"] = b["sp"] - 2.4 * br
        p["np_"] = b["np_"] + 1.2 * br
        p["l_clav"] = 3.5 * max(br, -0.3)
        p["r_clav"] = 2.5 * max(br, -0.3)
        p["hz"] = b["hz"] + 0.006 * br
        p["hx"] = 0.024 * ws
        p["hr"] = -1.8 * ws
        p["sr"] = 1.5 * ws
        p["hdyaw"] = 8.0 * HC.periodic(t, sec, 1, 1.1)
        p["hdp"] = b["hdp"] + 2.0 * HC.periodic(t, sec, 2, 0.6)
        p["l_fwd"] = b["l_fwd"] + 1.5 * br
        return p
    params, contacts = HC.standing_clip(cx, b, sec, f)
    return ("lf_orc_idle", sec, True, params, contacts, {})


def walk(cx, b, T=SP.WALK_CYCLE, v=SP.WALK_SPEED):
    bw = dict(b)
    bw.update(r_horn=0.0, sp=6.0, hdp=-8.0, np_=3.0, l_fwd=6.0, r_fwd=6.0, l_elb=24.0, r_elb=24.0, l_curl=0.55,
              r_curl=0.55)
    params, contacts = HC.locomotion(cx, "walk", T, v, beta=0.62, lift=0.095, step_w=0.19, lean=5.0, bob=0.040,
                                     sway=0.062, pelvis_yaw=6.5, arm_swing=15.0, elbow=14.0, heel=7.0, toeoff=20.0,
                                     base_p=bw)
    times = HC.frames_for(T)
    out = []
    for t, p in zip(times, params):
        w = 2 * math.pi * t / T
        imp = 0.0
        for tc in (0.0, T / 2, T):
            dt = t - tc
            if 0 <= dt < 0.3:
                imp += math.exp(-dt / 0.08) * (1 - math.exp(-dt / 0.022))
        p["hz"] -= 0.020 * imp                   # heavy foot-fall: the body settles into each step
        p["sp"] += 3.0 * imp
        p["hdp"] += 2.0 * imp
        p["hr"] += -4.5 * math.sin(w)             # hip drop on the swing side
        p["sr"] = p.get("sr", 0.0) + 4.0 * math.sin(w)   # shoulders roll over the stance leg
        p["hdr"] = p.get("hdr", 0.0) - 0.5 * (p["hr"] + p["sr"])
        p["l_clav"] = 2.0 * math.sin(w)
        p["r_clav"] = -2.0 * math.sin(w)
        out.append(p)
    return ("lf_orc_walk", T, True, out, contacts,
            dict(groundSpeed_mps=v, strideLength_m=round(v * T, 4), markers={"step_l": 0.0, "step_r": round(T / 2, 4)}))


def turn(cx, b, sgn, sec=1.0):
    yaw_total = 90.0 * sgn
    lead, trail = ("Left", "Right") if sgn > 0 else ("Right", "Left")
    steps = [(lead, 0.05, 0.34, 0.0, 50.0 * sgn), (trail, 0.36, 0.67, 0.0, yaw_total),
             (lead, 0.68, 0.95, 50.0 * sgn, yaw_total)]
    times = HC.frames_for(sec)
    params, contacts = [], []
    for t in times:
        Yn = yaw_total * float(smooth(t / sec))
        Yb = yaw_total * float(smooth(min(1.0, t / (0.82 * sec))))
        lead_deg = Yb - Yn
        p = dict(b)
        ang, planted = feet_steps(cx, b, p, t, steps, Yn)
        sup = None
        for (FS, t0, t1, a0, a1) in steps:
            if t0 - 0.06 <= t <= t1 + 0.04:
                sup = "Right" if FS == "Left" else "Left"
        if sup:
            s_ = "l" if sup == "Left" else "r"
            p["hx"] = 0.30 * (cx.ank[sup][0] + p[f"{s_}_fx"])
        p["hyaw"] = lead_deg * 0.55
        p["syaw"] = lead_deg * 0.45
        p["hdyaw"] = lead_deg * 0.9 + 12.0 * sgn * math.sin(math.pi * t / sec)
        p["hz"] = b["hz"] - 0.03 * math.sin(math.pi * t / sec)
        p["sp"] = b["sp"] + 3.0 * math.sin(math.pi * t / sec)
        p["l_fwd"] = b["l_fwd"] + 6.0 * math.sin(math.pi * t / sec)
        params.append(p)
        contacts.append(planted)
    params[0] = dict(b)
    params[-1] = dict(b)
    name = "lf_orc_turn_left" if sgn > 0 else "lf_orc_turn_right"
    meta = dict(rootYawDeg=yaw_total,
                yawCurve=f"yaw(t) = rootYawDeg * smoothstep(t/{sec}) about the root origin (apply to the node while "
                         "the clip plays; planted feet stay fixed in that yawed world frame)",
                markers={f"step_{i + 1}": round(t1, 3) for i, (_, t0, t1, _, _) in enumerate(steps)})
    return (name, sec, False, params, contacts, meta)


def order_point(cx, b, name, right=True, sec=2.6, t_ext=1.05, t_hold=2.05):
    """Heavy point: the whole body steps round ~35 deg toward the target, the arm thrusts out, holds, lowers, and
    the feet step back."""
    sk = cx.sk
    sx = -1.0 if right else 1.0
    side, s_ = ("Right", "r") if right else ("Left", "l")
    foot_lead, foot_trail = ("Right", "Left") if right else ("Left", "Right")
    body_turn = 35.0 * sx
    spine_turn = 14.0 * sx
    steps = [(foot_lead, 0.04, 0.28, 0.0, body_turn), (foot_trail, 0.30, 0.52, 0.0, body_turn),
             (foot_trail, 2.08, 2.30, body_turn, 0.0), (foot_lead, 2.32, 2.56, body_turn, 0.0)]
    sh = sk.head(f"{side}UpperArm")
    L = sk.length[f"{side}UpperArm"] + sk.length[f"{side}LowerArm"]
    d = unit(np.array([sx * math.sin(math.radians(SP.POINT_DEG)), -math.cos(math.radians(SP.POINT_DEG)), 0.07]))
    sh_rot = rot(Z, (body_turn + spine_turn) * DEG) @ sh
    point_ik = dict(wrist=sh_rot + d * (L * 0.93), elbow=(sx * 0.15, 0.25, -1.0))
    k0 = dict(b)
    arm = f"{s_}_ik"
    ext = dict(k0, **{arm: point_ik, f"{s_}_curl": 0.95, f"{s_}_point": 1.0}, syaw=spine_turn, nyaw=4.0 * sx,
               hdyaw=6.0 * sx, sp=b["sp"] + 3.0, hdp=b["hdp"] - 4.0, np_=b["np_"] + 2.0)
    hold = dict(ext, hdp=ext["hdp"] + 2.0, sp=ext["sp"] + 1.0)
    keys = [(0.0, k0), (0.45, dict(k0, syaw=spine_turn * 0.5, hdyaw=10.0 * sx)), (t_ext, ext), (t_hold, hold),
            (2.38, dict(k0, syaw=spine_turn * 0.3)), (sec, k0)]
    if right:
        keys[1] = (0.45, dict(keys[1][1], r_horn=0.0))
        keys[2] = (t_ext, dict(ext, r_horn=0.0))
        keys[3] = (t_hold, dict(hold, r_horn=0.0))
        keys[4] = (2.38, dict(keys[4][1], r_horn=0.6))

    def post(t, q):
        ang, _ = feet_steps(cx, b, q, t, steps)
        q["hyaw"] = 0.5 * (ang["Left"] + ang["Right"])
        if right:
            q["r_horn"] = 1.0 - ramp(t, 0.18, 0.48, 0.0, 1.0) + ramp(t, 2.22, 2.52, 0.0, 1.0)
        return q
    params, contacts = keyed_clip(cx, b, sec, keys, post)
    contacts = []
    for t in HC.frames_for(sec):
        q = dict(b)
        _, planted = feet_steps(cx, b, q, t, steps)
        contacts.append(planted)
    params[0] = dict(b)
    params[-1] = dict(b)
    return (name, sec, False, params, contacts, dict(markers={"point": t_ext}))


def talk(cx, b, sec=3.0):
    g0 = dict(b)
    g1 = dict(b, l_fwd=34.0, l_elb=78.0, l_tw=-55.0, l_curl=0.10, l_add=b["l_add"] - 4.0, l_wr=-6.0)
    g2 = dict(b, l_fwd=46.0, l_elb=38.0, l_tw=-20.0, l_curl=0.30, l_add=b["l_add"] - 2.0, sp=b["sp"] + 5.0)
    g3 = dict(b, l_fwd=30.0, l_elb=58.0, l_tw=-75.0, l_curl=0.05, l_add=b["l_add"] - 22.0)
    g4 = dict(b, l_fwd=26.0, l_elb=86.0, l_tw=-30.0, l_curl=0.75, l_add=b["l_add"] - 6.0, sp=b["sp"] + 3.0)
    keys = [(0.0, g0), (0.45, g1), (0.95, g2), (1.45, g3), (2.10, g4), (2.55, dict(b, l_fwd=14.0, l_elb=34.0)),
            (sec, g0)]

    def post(t, p):
        p["hdp"] = p["hdp"] + 4.0 * HC.periodic(t, sec, 4) + 1.5 * HC.periodic(t, sec, 8, 0.7)
        p["np_"] = p["np_"] + 1.5 * HC.periodic(t, sec, 4, 0.4)
        p["hdyaw"] = 9.0 * HC.periodic(t, sec, 1, 0.5)
        p["hdr"] = 3.0 * HC.periodic(t, sec, 2, 1.0)
        p["syaw"] = 6.0 * HC.periodic(t, sec, 1, 1.3)
        p["hx"] = 0.015 * HC.periodic(t, sec, 1)
        p["sp"] = p["sp"] + 1.5 * HC.periodic(t, sec, 2, 0.3)
        return p
    params, contacts = keyed_clip(cx, b, sec, keys, post)
    params[-1] = params[0]
    return ("lf_orc_talk", sec, True, params, contacts, {})


def drain(cx, b, sec=3.2, t_start=0.90, t_peak=1.90, t_end=2.70):
    """Both hands spread toward the cage in front, palms out; braced, straining.  The rune inlays on the bracers
    carry the *_glow material the intro pulses."""
    stance = dict(b, l_fy=-0.20, l_fx=b["l_fx"] + 0.03, r_fy=0.10, r_fx=b["r_fx"] - 0.03, hz=-0.08, l_kout=10.0,
                  r_kout=8.0)
    reach = dict(stance, sp=b["sp"] + 9.0, hdp=b["hdp"] - 10.0, l_clav=6.0, r_clav=6.0, r_curl=-0.15, l_curl=-0.15,
                 r_ik=dict(wrist=np.array([-0.40, -0.60, 1.50]), elbow=(-0.75, 0.30, -0.60)),
                 l_ik=dict(wrist=np.array([0.40, -0.60, 1.50]), elbow=(0.75, 0.30, -0.60)), r_palm=1.0, l_palm=1.0,
                 r_horn=0.0)
    peak = dict(reach, sp=b["sp"] + 13.0, hz=-0.09, l_clav=9.0, r_clav=9.0,
                r_ik=dict(wrist=np.array([-0.44, -0.68, 1.55]), elbow=(-0.75, 0.30, -0.60)),
                l_ik=dict(wrist=np.array([0.44, -0.68, 1.55]), elbow=(0.75, 0.30, -0.60)))
    rel = dict(reach, sp=b["sp"] + 6.0, r_curl=0.3, l_curl=0.3,
               r_ik=dict(wrist=np.array([-0.38, -0.52, 1.38]), elbow=(-0.75, 0.30, -0.60)),
               l_ik=dict(wrist=np.array([0.38, -0.52, 1.38]), elbow=(0.75, 0.30, -0.60)))
    keys = [(0.0, b), (0.30, dict(stance, r_horn=0.4)), (0.66, reach), (t_start, reach), (t_peak, peak), (t_end, rel),
            (sec, b)]

    def post(t, p):
        k = math.sin(math.pi * (t - t_start) / (t_end - t_start)) if t_start < t < t_end else 0.0
        for s_, sx in (("r", -1.0), ("l", 1.0)):
            ik = p.get(f"{s_}_ik")
            if isinstance(ik, dict):
                w = np.asarray(ik["wrist"], float) + k * np.array([0.004 * math.sin(t * 2 * math.pi * 7.0 + sx),
                                                                   0.0, 0.004 * math.sin(t * 2 * math.pi * 9.0)])
                p[f"{s_}_ik"] = dict(wrist=w, elbow=ik["elbow"])
        p["sp"] += 1.0 * k * math.sin(t * 2 * math.pi * 5.0)
        for s_, (t0, t1) in (("l", (0.06, 0.34)), ("r", (0.30, 0.56))):
            lf, _ = stepped(t, t0, t1, 0.06)
            lf2, _ = stepped(t, t_end + 0.05, sec - 0.08, 0.05) if s_ == "l" else stepped(t, t_end - 0.10, t_end + 0.12, 0.05)
            p[f"{s_}_fz"] = lf + lf2
        return p
    params, contacts = keyed_clip(cx, b, sec, keys, post)
    params[0] = dict(b)
    params[-1] = dict(b)
    return ("lf_orc_drain", sec, False, params, contacts,
            dict(markers={"drain_start": t_start, "drain_peak": t_peak, "drain_end": t_end}))


def roar(cx, b, sec=2.0, t_roar=0.75):
    wind = dict(b, hz=-0.07, sp=b["sp"] + 14.0, hdp=b["hdp"] + 14.0, np_=b["np_"] + 6.0, l_fwd=18.0, l_elb=60.0,
                l_curl=0.8, r_fwd=18.0, r_elb=60.0, r_curl=0.8, l_clav=-3.0, r_clav=-3.0, r_horn=0.0)
    big = dict(b, hz=0.0, sp=b["sp"] - 16.0, np_=b["np_"] - 10.0, hdp=b["hdp"] - 26.0, hp=-4.0, r_horn=0.0,
               l_fwd=28.0, l_add=-52.0, l_elb=40.0, l_tw=-30.0, l_curl=0.55, l_clav=14.0,
               r_fwd=28.0, r_add=-52.0, r_elb=40.0, r_tw=-30.0, r_curl=0.55, r_clav=14.0)
    hold = dict(big, hdp=big["hdp"] - 3.0, sp=big["sp"] - 2.0)
    keys = [(0.0, b), (0.34, wind), (t_roar, big), (1.30, hold), (1.70, dict(b, sp=b["sp"] + 3.0, r_horn=0.5)),
            (sec, b)]

    def post(t, p):
        if t_roar - 0.05 < t < 1.35:
            k = math.sin(math.pi * (t - t_roar + 0.05) / 0.65)
            p["hdr"] += 2.0 * k * math.sin(t * 2 * math.pi * 11.0)
            p["sp"] += 0.8 * k * math.sin(t * 2 * math.pi * 8.0)
        return p
    params, contacts = keyed_clip(cx, b, sec, keys, post)
    params[0] = dict(b)
    params[-1] = dict(b)
    return ("lf_orc_roar", sec, False, params, contacts, dict(markers={"roar": t_roar}))


def look(cx, b, sec=2.4):
    lft = dict(b, hdyaw=52.0, nyaw=16.0, syaw=16.0, hyaw=4.0, hdp=b["hdp"] - 2.0, sp=b["sp"] + 3.0, hdr=-4.0)
    rgt = dict(b, hdyaw=-52.0, nyaw=-16.0, syaw=-16.0, hyaw=-4.0, hdp=b["hdp"] - 2.0, sp=b["sp"] + 3.0, hdr=4.0)
    keys = [(0.0, b), (0.45, lft), (0.95, dict(lft, hdyaw=58.0, hdp=b["hdp"] + 2.0)), (1.50, rgt),
            (1.95, dict(rgt, hdyaw=-58.0, hdp=b["hdp"] + 2.0)), (sec, b)]
    params, contacts = keyed_clip(cx, b, sec, keys)
    params[0] = dict(b)
    params[-1] = dict(b)
    return ("lf_orc_look", sec, False, params, contacts, dict(markers={"look_left": 0.95, "look_right": 1.95}))
