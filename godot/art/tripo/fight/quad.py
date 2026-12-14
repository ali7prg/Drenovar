"""Quadruped clip authoring on the runtime rig (Тенерис, Камнеклык, Велькор): pose parameters, legs, overlap.

Parameters (radians / metres, creature frame; all layers add up):
  px py pz         pelvis joint offset            pp pyw pr       pelvis pitch / yaw / roll
  s1* s2* c*       Spine_01, Spine_02, Chest      (p, y, r suffixes: pitch, yaw, roll)
  n1* n2* h*       Neck_01, Neck_02, Head         jaw  jaw opening (+ opens)
  earp eary        ears (- pins them back)        mane  mane / hump pitch
  gF gH            shoulder / hip girdle pitch    gFL gFR gHL gHR  per side (added)
  gFr gHr          girdle roll (+ lowers the right side's shoulder blade)
  tailp taily      tail target (+p: down, +y: toward +Z) for the overlap springs
  belly            belly sag (m)
A leg spec is {toe: point of the Toe joint, paw: world rotation on the paw's base attitude, meta: world
rotation on the metatarsus' base attitude}; `planted()` holds a paw on its base spot (or a given point).
"""
import numpy as np

from core import Body, Keys, damped, qz, qy, qx, ease, ss, bump, unit, FPS, I4, q_mul, q_euler, q_rotate, q_conj  # noqa: F401
from gltfio import quat_to_mat
from death import HEAD_BONES

PARAMS = ["px", "py", "pz", "pp", "pyw", "pr", "s1p", "s1y", "s1r", "s2p", "s2y", "s2r", "cp", "cy", "cr",
          "n1p", "n1y", "n1r", "n2p", "n2y", "n2r", "hp", "hy", "hr", "jaw", "earp", "eary", "mane", "gF", "gH",
          "gFL", "gFR", "gHL", "gHR", "gFr", "gHr", "tailp", "taily", "belly", "tongue"]


class Layers:
    """Sum of parameter layers (callables fr -> {param: value}) and key tables."""

    def __init__(self, *layers):
        self.layers = list(layers)

    def keys(self, table):
        self.layers.append(Keys(table))
        return self

    def add(self, fn):
        self.layers.append(fn)
        return self

    def __call__(self, fr):
        out = {k: 0.0 for k in PARAMS}
        for fn in self.layers:
            for k, v in fn(fr).items():
                out[k] = out.get(k, 0.0) + float(v)
        return out


def breathing(period=30.0, amp=1.0, start=0.0):
    def fn(fr):
        b = np.sin(2 * np.pi * (fr - start) / period)
        return {"cp": 0.010 * amp * b, "belly": 0.008 * amp * (0.5 + 0.5 * b), "n1p": -0.006 * amp * b,
                "py": 0.004 * amp * b}
    return fn


def shake(f0, f1, freq, amp, keys=("hy", "hr"), phase=(0.0, 1.2), decay=1.0):
    """A damped oscillation on some parameters between f0 and f1 (amp per key)."""
    amps = amp if isinstance(amp, (list, tuple)) else [amp] * len(keys)

    def fn(fr):
        if fr <= f0 or fr >= f1:
            return {}
        s = (fr - f0) / (f1 - f0)
        env = np.sin(np.pi * min(1.0, s * 3.0)) if s < 1 / 3 else (1 - s) ** decay * 1.5
        env = min(env, 1.0)
        w = 2 * np.pi * freq * (fr - f0) / FPS
        return {k: a * env * np.sin(w + ph) for k, a, ph in zip(keys, amps, phase)}
    return fn


class Quad:
    def __init__(self, body, chains=None):
        self.b = body
        ix = body.ix
        self.spine = [n for n in ("Spine_01", "Spine_02", "Chest") if n in ix]
        self.neck = [n for n in ("Neck_01", "Neck_02") if n in ix]
        self.tail = sorted([n for n in body.names if n.startswith("Tail_")])
        self.ears = [(n, -1.0 if n.endswith("L") else 1.0) for n in ("Ear_L", "Ear_R") if n in ix]
        self.mane = [n for n in ("Mane_01", "Mane_02", "Hump") if n in ix]
        # chain dynamics specs: name -> (bones, stiffness, damping, lag, (gx, gy, gz) acceleration gains)
        self.chains = chains if chains is not None else {
            "tail": (self.tail, 90.0, 9.0, 0.75, (0.0, 0.022, -0.030)),
        }

    # ------------------------------------------------------------------ parameters -> pose
    def compose(self, prm, dyn=None, extra=None):
        rot, off = {}, {}
        rot["Pelvis"] = q_euler(prm["pp"], prm["pyw"], prm["pr"])
        off["Pelvis"] = np.array([prm["px"], prm["py"], prm["pz"]])
        for bone, a in zip(self.spine, ("s1", "s2", "c")):
            rot[bone] = q_euler(prm[a + "p"], prm[a + "y"], prm[a + "r"])
        for bone, a in zip(self.neck + ["Head"], ("n1", "n2", "h")):
            rot[bone] = q_euler(prm[a + "p"], prm[a + "y"], prm[a + "r"])
        if "Jaw" in self.b.ix:
            rot["Jaw"] = q_euler(-prm["jaw"], 0, 0)
        if "Tongue" in self.b.ix:
            rot["Tongue"] = q_euler(-prm["tongue"], 0, 0)
        for n, s in self.ears:
            rot[n] = q_euler(prm["earp"], -s * prm["eary"], 0)
        for side, s in (("L", -1.0), ("R", 1.0)):
            for kind, g in (("F", "Shoulder_"), ("H", "Hip_")):
                bn = g + side
                if bn in self.b.ix:
                    rot[bn] = q_euler(prm["g" + kind] + prm["g" + kind + side], 0, prm["g" + kind + "r"])
        for m in self.mane:
            rot[m] = q_euler(prm["mane"], 0, 0)
        if "Belly" in self.b.ix:
            off["Belly"] = np.array([0.0, -prm["belly"], 0.0])
        dyn = dyn or {}
        for name, spec in self.chains.items():
            bones = spec[0]
            ang = dyn.get(name)
            for i, bn in enumerate(bones):
                if ang is not None:
                    p, y = ang[i]
                else:
                    p, y = (prm["tailp"], prm["taily"]) if name == "tail" else (0.0, 0.0)
                    p, y = p / max(1, len(bones)), y / max(1, len(bones))
                rot[bn] = q_mul(rot.get(bn, I4), q_euler(p, y, 0))
        if extra:
            for bn, q in extra.items():
                rot[bn] = q_mul(rot.get(bn, I4), q)
        return rot, off

    # ------------------------------------------------------------------ legs
    def planted(self, key, at=None, paw=None, meta=None):
        spec = {"toe": self.b.toe0(key) if at is None else np.asarray(at, float)}
        if paw is not None:
            spec["paw"] = paw
        if meta is not None:
            spec["meta"] = meta
        return spec

    def stance(self, shift=None):
        """All four paws planted (optionally moved by a model-frame offset per leg, e.g. the controller)."""
        out = {}
        for k in self.b.legs:
            out[k] = self.planted(k, None if shift is None else self.b.toe0(k) + shift(k))
        return out

    # ------------------------------------------------------------------ baking with overlap
    def swing(self, key, at, w, kind=None):
        """A lifted paw at `at` with flex weight w (0..1): flagged for the swing clearance pass."""
        spec = dict(self.planted(key, at), **front_flex(w, kind or key[0]))
        spec["swing"] = True
        return spec

    def build(self, N, prm_fn, legs_fn=None, extra_fn=None, ctl=None, chain_targets=None, world_fn=None,
              off_fn=None, post=None, clear=True, tail_clear=0.035, paw_clear=0.016, head_clear=0.03,
              body_clear=0.006, heel_clear=0.004, tilt_slope=9.0, swing_max_deg=27.0):
        """prm_fn(fr) -> params; legs_fn(fr, prm) -> leg specs; extra_fn(fr) -> {bone: quat}; ctl(fr) -> model
        offset of the controller (world motion, for the overlap springs); chain_targets(name, fr, prm) ->
        [(p, y)] per bone (default: tailp/taily spread over the tail). Pass 1 bakes the body with the chains at their
        targets; their joints' accelerations (plus the controller's) and the parents' turning drive damped
        springs; pass 2 bakes the result. Then the clearance pass: a swinging paw (spec "swing") is raised where
        any of its leg's surface comes within paw_clear of the floor, the tail is lifted at its root where it comes
        within tail_clear, the head by the neck where it comes within head_clear, and the whole body (pelvis offset)
        where the trunk's surface (chest, belly, girdles: no leg below the girdle, tail or head) comes within
        body_clear, and a planted paw raised a little on its spot where its pads (paw and metatarsus surface) come
        within heel_clear (all corrections spread and smoothed over neighbouring frames), and the clip re-baked. The heel
        tilt a paw needs near the end of the leg's reach (core: the metatarsus turns about the planted Toe joint) is
        eased: it rises at most tilt_slope degrees a frame ahead of the need and comes down as slowly (more tilt only
        bends the leg more), so a stretched paw rolls onto its toe instead of flipping in one frame."""
        b = self.b
        lift = {k: np.zeros(N + 1) for k in b.legs}
        tail_fix = np.zeros(N + 1)
        head_fix = np.zeros(N + 1)
        body_fix = np.zeros(N + 1)
        head_ids = [b.ix[n] for n in HEAD_BONES if n in b.ix]
        not_trunk = set(head_ids) | {b.ix[n] for n in self.tail}
        for L_ in b.legs.values():
            not_trunk |= set(L_["idx"][1:])
        trunk_sel = [~np.isin(m["dom"], sorted(not_trunk)) for m in b.rig.meshes]

        def targets(name, fr, prm):
            bones = self.chains[name][0]
            if chain_targets is not None:
                t = chain_targets(name, fr, prm)
                if t is not None:
                    return np.array(t, float)
            if name == "tail":
                n = len(bones)
                return np.array([[prm["tailp"] / n, prm["taily"] / n]] * n)
            return np.zeros((len(bones), 2))

        swinging = {k: np.zeros(N + 1, bool) for k in b.legs}

        def pose(fr, dyn):
            prm = prm_fn(fr)
            if "tail" in dyn and tail_fix[fr] != 0.0:
                d = np.array(dyn["tail"], float).copy()
                d[0, 0] -= 0.6 * tail_fix[fr]
                if len(d) > 1:
                    d[1, 0] -= 0.4 * tail_fix[fr]
                dyn = dict(dyn, tail=d)
            rot, off = self.compose(prm, dyn, extra_fn(fr) if extra_fn else None)
            if head_fix[fr] != 0.0 and self.neck:
                rot[self.neck[0]] = q_mul(rot.get(self.neck[0], I4), q_euler(head_fix[fr], 0, 0))
            if off_fn:
                for k_, v in off_fn(fr).items():
                    off[k_] = off.get(k_, 0.0) + np.asarray(v, float)
            if body_fix[fr] != 0.0:
                off["Pelvis"] = off.get("Pelvis", 0.0) + np.array([0.0, body_fix[fr], 0.0])
            legs = dict(legs_fn(fr, prm) if legs_fn else self.stance())
            for k_, spec in legs.items():
                if spec is not None and not spec.get("swing") and plant_lift[k_][fr] > 0:
                    spec = dict(spec)
                    spec["toe"] = np.asarray(spec["toe"], float) + np.array([0.0, plant_lift[k_][fr], 0.0])
                    legs[k_] = spec
                if spec is not None and spec.get("swing"):
                    swinging[k_][fr] = True
                    if lift[k_][fr] > 0:
                        spec = dict(spec)
                        spec["toe"] = np.asarray(spec["toe"], float) + np.array([0.0, lift[k_][fr], 0.0])
                        legs[k_] = spec
            return {"rot": rot, "off": off, "legs": legs, "world": world_fn(fr) if world_fn else None}
        tg = {name: [targets(name, fr, prm_fn(fr)) for fr in range(N + 1)] for name in self.chains}
        b.tilt_plan = None
        b.tilt_log = {}

        heel_req = {k: np.zeros(N + 1) for k in b.legs}
        plant_lift = {k: np.zeros(N + 1) for k in b.legs}

        def tilt_envelope():
            env = {}
            for k in b.legs:
                req = np.array([b.tilt_log.get((k, f), 0.0) for f in range(N + 1)])
                req = np.maximum(req, heel_req[k])
                fr_ = np.arange(N + 1)
                env[k] = np.max(req[None, :] - tilt_slope * np.abs(fr_[:, None] - fr_[None, :]), axis=1)
                env[k] = np.maximum(env[k], 0.0)
            return env
        p1 = b.bake(N, lambda fr: pose(fr, {name: tg[name][fr] for name in self.chains}))
        b.tilt_plan = tilt_envelope()
        dyn = {}
        for name, (bones, k, c, lag, gains) in self.chains.items():
            if not bones:
                continue
            dyn[name] = self._dynamics(p1, bones, tg[name], k, c, lag, gains, ctl, N)
        tail_dom = self.tail
        for it in range(6):
            more_plant = False
            out = b.bake(N, lambda fr: pose(fr, {name: dyn[name][fr] for name in dyn}))
            if heel_clear is not None:
                # a planted paw whose pads (paw / metatarsus surface) sink into the floor as the leg takes the
                # weight is raised a little on its spot (spread over neighbouring frames)
                need_plant = {k: np.zeros(N + 1) for k in b.legs}
                for fr in range(N + 1):
                    Ps = b.skin(out["T"][fr], out["R"][fr])
                    for k, L_ in b.legs.items():
                        if swinging[k][fr]:
                            continue
                        for m, Pm in zip(b.rig.meshes, Ps):
                            sel = np.isin(m["dom"], list(L_["idx"][3:]))
                            if sel.any():
                                need_plant[k][fr] = max(need_plant[k][fr], heel_clear - float(Pm[sel, 1].min()))
                for k in b.legs:
                    d = np.clip(need_plant[k], 0, None)
                    if d.max() > 0.002:
                        plant_lift[k] += _spread(d * 1.1, 1) * ~swinging[k]
                        more_plant = True
            env = tilt_envelope()
            more = any(float(np.max(env[k] - b.tilt_plan[k])) > 1.5 for k in b.legs)
            for k in b.legs:
                b.tilt_plan[k] = np.maximum(b.tilt_plan[k], env[k])
            if not clear:
                if more:
                    continue
                break
            need_leg = {k: np.zeros(N + 1) for k in b.legs}
            need_tail = np.zeros(N + 1)
            need_head = np.zeros(N + 1)
            need_body = np.zeros(N + 1)
            for fr in range(N + 1):
                Ps = b.skin(out["T"][fr], out["R"][fr])
                for m, Pm, tsel in zip(b.rig.meshes, Ps, trunk_sel):
                    if body_clear is not None and tsel.any():
                        need_body[fr] = max(need_body[fr], body_clear - float(Pm[tsel, 1].min()))
                    for k, L_ in b.legs.items():
                        if not swinging[k][fr]:
                            continue
                        sel = np.isin(m["dom"], list(L_["idx"][2:]))
                        y = float(Pm[sel, 1].min())
                        need_leg[k][fr] = max(need_leg[k][fr], paw_clear - y)
                    if head_ids and self.neck:
                        sel = np.isin(m["dom"], head_ids)
                        j = int(np.argmin(np.where(sel, Pm[:, 1], 1e9)))
                        y = float(Pm[j, 1])
                        if y < head_clear:
                            r = max(0.3, float(np.linalg.norm((Pm[j] - out["P"][fr][b.ix[self.neck[0]]])[[0, 2]])))
                            need_head[fr] = max(need_head[fr], (head_clear - y) / r)
                    if tail_dom and "tail" in dyn:
                        sel = np.isin(m["dom"], [b.ix[n] for n in tail_dom])
                        if sel.any():
                            j = int(np.argmin(np.where(sel, Pm[:, 1], 1e9)))
                            y = float(Pm[j, 1])
                            if y < tail_clear:
                                r = max(0.3, float(np.linalg.norm((Pm[j] - out["P"][fr][b.ix[tail_dom[0]]])[[0, 2]])))
                                need_tail[fr] = max(need_tail[fr], (tail_clear - y) / r)
            done = True
            for k in b.legs:
                d = np.clip(need_leg[k], 0, None)
                if d.max() > 0.001:
                    done = False
                    lift[k] += _spread(d * 1.15, 1) * swinging[k]
            if need_head.max() > 0.002:
                done = False
                head_fix += _spread(need_head * 1.15, 2)
            if need_tail.max() > 0.002:
                done = False
                tail_fix += _spread(need_tail * 1.15, 3)
            if need_body.max() > 0.002:
                done = False
                body_fix += _spread(np.clip(need_body, 0, None) * 1.1, 2)

            if done and not more and not more_plant:
                break
        out = b.bake(N, lambda fr: pose(fr, {name: dyn[name][fr] for name in dyn})) if (more or more_plant) else out
        b.tilt_plan = None
        if swing_max_deg:
            out["R"] = ease_swings(b, out["T"], out["R"], swinging, swing_max_deg, paw_clear)
        out["pass1"] = p1
        out["swing"] = {k: v.copy() for k, v in swinging.items()}
        if post:
            out = post(out)
        return out

    def _dynamics(self, p1, bones, tg, k, c, lag, gains, ctl, N):
        b = self.b
        idx = [b.ix[n] for n in bones]
        par = b.par[idx[0]]
        # world position of the chain root joint (with the controller), its parent's world pitch / yaw
        X = np.array([p1["P"][f][idx[0]] + (ctl(f) if ctl else 0.0) for f in range(N + 1)])
        A = np.zeros_like(X)
        if N >= 2:
            A[1:-1] = (X[2:] - 2 * X[1:-1] + X[:-2]) * FPS * FPS
            A[0], A[-1] = A[1], A[-2]

        def ang(q):
            M = quat_to_mat(q)
            f = M @ np.array([1.0, 0, 0])
            return np.array([np.arctan2(f[1], np.hypot(f[0], f[2])), np.arctan2(-f[2], f[0])])
        PA = np.array([ang(p1["Q"][f][par]) for f in range(N + 1)])
        PA[:, 1] = np.unwrap(PA[:, 1])
        alpha = np.zeros_like(PA)
        if N >= 2:
            alpha[1:-1] = (PA[2:] - 2 * PA[1:-1] + PA[:-2]) * FPS * FPS
        gx, gy, gz = gains
        tg = np.array(tg)
        n = len(bones)
        dt = 1.0 / FPS / 4
        th = tg[0].copy()
        vel = np.zeros_like(th)
        acc_prev = np.zeros_like(th)
        out = [th.copy()]
        for f in range(1, N + 1):
            for s in range(4):
                u = (s + 1) / 4.0
                tgt = tg[f - 1] * (1 - u) + tg[f] * u
                a_lin = A[f - 1] * (1 - u) + A[f] * u
                al = alpha[f - 1] * (1 - u) + alpha[f] * u
                acc = np.zeros_like(th)
                for i in range(n):
                    force = np.array([gx * a_lin[0] + gy * a_lin[1], gz * a_lin[2]])
                    par_acc = al if i == 0 else acc_prev[i - 1] * lag
                    acc[i] = k * (tgt[i] - th[i]) - c * vel[i] - par_acc + force * (1.0 + 0.5 * i)
                vel = vel + acc * dt
                th = th + vel * dt
                acc_prev = acc
            out.append(th.copy())
        return np.array(out)


# ---------------------------------------------------------------------- leg paths
def arc_step(a, b, f0, f1, fr, lift, flex=1.0):
    """Point and flex weight of a paw stepping from a to b between frames f0 and f1 (zero speed at both ends)."""
    a = np.asarray(a, float)
    b = np.asarray(b, float)
    if fr <= f0:
        return a, 0.0
    if fr >= f1:
        return b, 0.0
    s = (fr - f0) / float(f1 - f0)
    e = s * s * s * (s * (6 * s - 15) + 10)       # minimum jerk
    h = np.sin(np.pi * s) ** 2
    # a quick step curls the paw less (a full curl in a 4-frame step snaps the wrist)
    return a + (b - a) * e + np.array([0.0, lift * h, 0.0]), flex * min(1.0, (f1 - f0) / 8.0) * np.sin(np.pi * s) ** 1.5


def body_step(a, b, f0, f1, fr, x, x0, x1, lift, flex=1.0):
    """A paw stepping from a to b between frames f0 and f1 that keeps pace with the body: its progress follows the
    body's own travel x (x0 at f0, x1 at f1) instead of the clock, so the paw stays under its shoulder and does not
    reach out ahead of a body that has not moved yet (an over-reached leg tilts its wrist abruptly)."""
    a = np.asarray(a, float)
    b = np.asarray(b, float)
    if fr <= f0:
        return a, 0.0
    if fr >= f1:
        return b, 0.0
    st = (fr - f0) / float(f1 - f0)
    sx = float(np.clip((x - x0) / (x1 - x0), 0.0, 1.0)) if abs(x1 - x0) > 1e-6 else st
    s = 0.5 * st + 0.5 * sx
    e = s * s * s * (s * (6 * s - 15) + 10)
    # the paw rises as it moves (lift and curl follow the same progress as the travel: no drag along the ground)
    h = np.sin(np.pi * s) ** 2
    return a + (b - a) * e + np.array([0.0, lift * h, 0.0]), flex * min(1.0, (f1 - f0) / 8.0) * np.sin(np.pi * s) ** 1.5


def front_flex(w, kind="Front"):
    """Paw / metatarsus rotations of a lifted leg (w in 0..1): the paw hangs, the wrist or hock folds."""
    if kind == "Front":
        return {"paw": qz(-1.1 * w), "meta": qz(-0.9 * w)}
    return {"paw": qz(-0.9 * w), "meta": qz(0.55 * w)}


def path(keys):
    """Piecewise Hermite path of a 3-vector: keys [(frame, (x, y, z)[, 'hold']), ...]."""
    tr = [Keys({"v": [(k[0], k[1][i]) + tuple(k[2:]) for k in keys]}) for i in range(3)]
    return lambda fr: np.array([t(fr)["v"] for t in tr])


def ease_swings(b, T, R, swinging, max_deg, clear=0.016, air=0.05, passes=60):
    """A lifted leg whose joints turn faster than max_deg in a frame (the paw tucked or thrown at lift-off, slammed
    down at touch-down) is eased over its neighbouring frames in the air: only frames where the paw is well off the
    ground (Toe joint above `air`) are changed (weighted quaternion average), and a change that would bring the leg's
    surface within `clear` of the floor is dropped; the frames it stands on keep their exact IK pose as anchors."""
    R = R.copy()
    for k in range(1, len(R)):
        flip = np.einsum("ij,ij->i", R[k], R[k - 1]) < 0
        R[k][flip] *= -1
    kern = np.array([1.0, 2.0, 3.0, 2.0, 1.0])
    n = len(R)
    R0 = R.copy()
    W = [b.sk.fk(T[f], R[f]) for f in range(n)]
    for key, L_ in b.legs.items():
        idx = L_["idx"]
        free = np.array([bool(swinging[key][f]) and W[f][idx[4]][1, 3] > air for f in range(n)])
        if not free.any():
            continue
        for _ in range(passes):
            changed = False
            for j in idx[1:]:
                q = R[:, j]
                ang = np.degrees(2 * np.arccos(np.clip(np.abs(np.einsum("ij,ij->i", q[1:], q[:-1])), 0, 1)))
                bad = [f for f in np.nonzero(ang > max_deg)[0] if free[f] or free[f + 1]]
                if not bad:
                    continue
                changed = True
                src = q.copy()
                for f in bad:
                    for k in (f - 1, f, f + 1, f + 2):
                        if 0 <= k < n and free[k]:
                            acc = np.zeros(4)
                            for o, wk in zip(range(-2, 3), kern):
                                acc += wk * src[min(max(k + o, 0), n - 1)]
                            q[k] = acc / np.linalg.norm(acc)
                R[:, j] = q
            if not changed:
                break
        # an eased frame that brings the paw near the floor keeps its IK pose
        for f in np.nonzero(free)[0]:
            if np.allclose(R[f, idx[1:]], R0[f, idx[1:]]):
                continue
            Ps = b.skin(T[f], R[f])
            low = min(float(Pm[np.isin(m["dom"], list(idx[2:])), 1].min()) for m, Pm in zip(b.rig.meshes, Ps)
                      if np.isin(m["dom"], list(idx[2:])).any())
            if low < clear:
                R[f, idx[1:]] = R0[f, idx[1:]]
    return R


def _between(p, a, b):
    """A swinging paw (model frame) kept between where it lifted off and where it lands along the body's axis: at
    speed the world path would carry it beyond both (behind the leg's reach right after lift-off, the leg flipping
    to reach it)."""
    p = np.asarray(p, float).copy()
    p[0] = min(max(p[0], min(a[0], b[0])), max(a[0], b[0]))
    return p


def _spread(d, r):
    """Max over +-r frames, then a smoothing pass: a correction that starts and ends gently."""
    n = len(d)
    m = np.array([d[max(0, i - r): i + r + 1].max() for i in range(n)])
    k = np.array([1, 2, 3, 2, 1], float)
    k /= k.sum()
    pad = np.concatenate([[m[0]] * 2, m, [m[-1]] * 2])
    return np.maximum(np.convolve(pad, k, mode="valid"), d)


# ---------------------------------------------------------------------- running on the controller's curve
class Gallop:
    """Footfalls of a run along the controller's forward curve F (metres per frame index): the gait phase advances
    with the distance covered (one cycle per `stride` metres), so the stances are short at speed and long while the
    body gathers or slows; every stance holds its paw on one world spot, chosen under the paw's base spot at
    mid-stance, and a swing carries it in an arc to the next. Before frame `start` the paws stand on their base
    spots; from frame `skid` on they are held in the model frame (the braking slide, the controller still creeping
    forward). offsets: {leg: phase offset}; duty: stance share of a cycle."""

    def __init__(self, q, F, start, skid, stride, duty, offsets, lift=0.22, min_stance=2, min_swing=3, reach=0.42,
                 hold="model", creep_end=None):
        self.q, self.F = q, np.asarray(F, float)
        self.start, self.skid = start, skid
        self.hold = hold
        # hold "world": from `skid` on the braking paws stay on their world spots while the controller creeps on
        # to its farthest point (creep_end); they land far enough ahead to still reach there
        self.creep_end = int(np.argmax(self.F)) if creep_end is None else creep_end
        b = q.b
        self.plans = {}
        n = len(self.F)
        for key, off in offsets.items():
            stance = []
            for fr in range(n):
                if fr < start:
                    stance.append(True)
                elif fr >= skid:
                    stance.append(True)
                else:
                    ph = (self.F[fr] / stride + off) % 1.0
                    stance.append(ph < duty)
            # runs of stance / swing, the short ones merged so a paw never touches down for a single frame
            runs = []
            cur, a = stance[0], 0
            for fr in range(1, n):
                if stance[fr] != cur:
                    runs.append([cur, a, fr - 1])
                    cur, a = stance[fr], fr
            runs.append([cur, a, n - 1])
            merged = []
            for r in runs:
                need = min_stance if r[0] else min_swing
                if merged and (r[2] - r[1] + 1) < need:
                    merged[-1][2] = r[2]
                else:
                    merged.append(r)
            out = []
            for r in merged:
                if out and out[-1][0] == r[0]:
                    out[-1][2] = r[2]
                else:
                    out.append(r)
            spots = []
            for st, a, z in out:
                if not st:
                    continue
                if a == 0:
                    wx = 0.0
                elif a >= skid:
                    wx = self.F[min(skid, n - 1)]
                elif z >= skid:
                    # the braking stance: lands ahead, and by the skid (or, held in the world, by the end of the
                    # creep) it is not further behind than the leg reaches
                    far = self.F[min(self.creep_end, n - 1)] if hold == "world" else self.F[skid]
                    rk = reach.get(key[0], 0.42) if isinstance(reach, dict) else reach
                    wx = min(max(self.F[a] + 0.2, far - 0.85 * rk if hold == "world" else far - rk),
                             self.F[a] + 0.45)
                else:
                    wx = self.F[(a + z) // 2]
                W = b.toe0(key) + np.array([wx, 0.0, 0.0])
                rk = reach.get(key[0], 0.42) if isinstance(reach, dict) else reach
                if a > 0 and z < skid:
                    # a stance ends before the paw falls further behind its base spot than the leg reaches
                    while z > a + 1 and (W[0] - self.F[z]) < b.toe0(key)[0] - rk:
                        z -= 1
                elif a == 0:
                    while z > 1 and self.F[z] > rk:
                        z -= 1
                spots.append((a, z, W))
            self.plans[key] = spots
        self.lift = lift

    def __call__(self, fr, key, kind=None):
        """Model-frame paw spec of `key` at frame fr (or None outside the plan)."""
        q = self.q
        spots = self.plans[key]
        F = self.F
        Fx = np.array([F[min(fr, len(F) - 1)], 0.0, 0.0])
        for i, (a, z, W) in enumerate(spots):
            if a <= fr <= z:
                if fr >= self.skid and self.hold != "world":
                    Ws = W - np.array([F[self.skid], 0.0, 0.0])
                    return q.planted(key, Ws)
                return q.planted(key, W - Fx)
            if i + 1 < len(spots) and z < fr < spots[i + 1][0]:
                a2, z2, W2 = spots[i + 1]
                s = (fr - z) / float(a2 - z)
                e = s * s * s * (s * (6 * s - 15) + 10)
                Wt = W + (W2 - W) * e + np.array([0.0, self.lift * np.sin(np.pi * s) ** 1.5 * min(1.0, np.linalg.norm(W2 - W) / 0.6), 0.0])
                return q.swing(key, _between(Wt - Fx, W - np.array([F[z], 0, 0]), W2 - np.array([F[min(a2, len(F) - 1)], 0, 0])),
                               np.sin(np.pi * s) * min(1.0, (a2 - z) / 9.0), kind)
        return None

    def phase(self, fr, stride):
        return self.F[min(fr, len(self.F) - 1)] / stride

    def flex(self, fr, key):
        """Flex weight of the paw's swing at frame fr (0 while it stands)."""
        spots = self.plans[key]
        for i, (a, z, W) in enumerate(spots):
            if a <= fr <= z:
                return 0.0
            if i + 1 < len(spots) and z < fr < spots[i + 1][0]:
                a2 = spots[i + 1][0]
                s = (fr - z) / float(a2 - z)
                return float(np.sin(np.pi * s) * min(1.0, (a2 - z) / 9.0))
        return 0.0

    def spot(self, key, fr):
        """World spot (model point at controller 0) of the stance `key` stands in at frame fr, or None."""
        for a, z, W in self.plans[key]:
            if a <= fr <= z:
                return W.copy()
        return None


class Retreat:
    """Bounds back along a falling stretch of the controller's curve F (from frame r0 to its end): the body is carried
    back faster than any paw can be held, so it travels in bounds. Every stance paw stays on one world spot (it
    lands reach_back behind its base spot, the body passes back over it, and it lifts before it is reach_fwd ahead);
    then all four are off the ground for `flight` frames and land again behind. The pairs keep a small lag (hind
    paws land first, the forepaws push off last). The last landing puts each paw back on its base spot. Also gives
    the body's hop (py) and pitch (pp) for each bound."""

    def __init__(self, q, F, r0, start, reach_back=0.24, reach_fwd=0.26, flight=4, lift=0.20, lag=None,
                 min_stance=2, hop=0.08, land=0.08):
        b = q.b
        self.q, self.F, self.r0 = q, np.asarray(F, float), r0
        F = self.F
        n = len(F)
        self.n = n
        lag = lag or {}
        self.lag = lag
        self.lift, self.hop, self.land_drop = lift, hop, land
        self.plans = {k: [] for k in b.legs}
        rb = {k: (reach_back.get(k, 0.24) if isinstance(reach_back, dict) else reach_back) for k in b.legs}
        rf = {k: (reach_fwd.get(k, 0.26) if isinstance(reach_fwd, dict) else reach_fwd) for k in b.legs}
        cur = {k: [r0, np.asarray(start[k], float)] for k in b.legs}
        done = {k: False for k in b.legs}
        self.flights = []
        t = r0
        while True:
            z = None
            if not all(done.values()):
                for fr in range(t + min_stance - 1, n):
                    over = False
                    for k in b.legs:
                        if done[k]:
                            continue
                        fk = min(fr + 1 + lag.get(k, 0), n - 1)
                        if cur[k][1][0] - F[fk] > b.toe0(k)[0] + rf[k]:
                            over = True
                    if over:
                        z = fr
                        break
            if z is None or z >= n - 2:
                for k in b.legs:
                    self.plans[k].append((cur[k][0], n - 1, cur[k][1]))
                break
            a = z + flight
            # the last bound lands as soon as the paws can stand on their base spots (it is a short hop: the
            # controller has slowed down), so the boar is on its feet before the clip ends
            for a2 in range(z + 2, min(a, n - 1) + 1):
                if all(F[min(a2 + lag.get(k, 0), n - 1)] <= rb[k] for k in b.legs):
                    a = a2
                    break
            self.flights.append((z, a))
            for k in b.legs:
                zk = min(z + lag.get(k, 0), n - 1)
                self.plans[k].append((cur[k][0], zk, cur[k][1]))
                ak = min(a + lag.get(k, 0), n - 1)
                if F[ak] <= rb[k]:
                    W = b.toe0(k)
                    done[k] = True
                else:
                    W = b.toe0(k) + np.array([F[ak] - rb[k], 0.0, 0.0])
                cur[k] = [ak, W]
            t = a
        # a paw whose last stance is not on its base spot steps onto it before the clip ends
        for k in b.legs:
            a, z, W = self.plans[k][-1]
            if np.linalg.norm(W - b.toe0(k)) > 0.01:
                e1 = n - 3
                e0 = max(a + 1, e1 - max(3, int(round(4 * min(1.0, abs(W[0] - b.toe0(k)[0]) / 0.3)))))
                self.plans[k][-1] = (a, e0, W)
                self.plans[k].append((e1, n - 1, b.toe0(k)))

    def __call__(self, fr, key, kind=None):
        q, F = self.q, self.F
        spots = self.plans[key]
        Fx = np.array([F[min(fr, self.n - 1)], 0.0, 0.0])
        for i, (a, z, W) in enumerate(spots):
            if a <= fr <= z:
                return q.planted(key, W - Fx)
            if i + 1 < len(spots) and z < fr < spots[i + 1][0]:
                a2, z2, W2 = spots[i + 1]
                s = (fr - z) / float(a2 - z)
                e = s * s * s * (s * (6 * s - 15) + 10)
                Wt = W + (W2 - W) * e + np.array([0.0, self.lift * np.sin(np.pi * s) ** 1.5 * min(1.0, np.linalg.norm(W2 - W) / 0.6), 0.0])
                return q.swing(key, _between(Wt - Fx, W - np.array([F[z], 0, 0]), W2 - np.array([F[min(a2, self.n - 1)], 0, 0])),
                               np.sin(np.pi * s) * min(1.0, (a2 - z) / 10.0), kind)
        return None

    def body(self, fr):
        """py / pp of the bounds: a hop over each flight, a heavy drop on each landing, nose up in the air."""
        py = pp = 0.0
        for z, a in self.flights:
            if z < fr < a:
                s = (fr - z) / float(a - z)
                py += self.hop * np.sin(np.pi * s)
                pp += 0.05 * np.sin(np.pi * s)
            py -= self.land_drop * bump(a - 0.5, a + 1, a + 4, fr)
            pp -= 0.03 * bump(a, a + 1.5, a + 4, fr)
        return {"py": py, "pp": pp}
