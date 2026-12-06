"""Quadruped death clips on the runtime rig: stagger, legs buckle, the body rolls onto its side and lands on the
skinned ground contact, head and tail come to rest on the floor, the legs lie along the ground.

Per frame: the body pose from the keyed parameters (fall, roll, droop); the trunk's lowest skinned point decides
the lift of the whole model (before `contact` the trunk may not go below the floor, from `contact` on it rests
exactly on it, so the ground_contact event frame of the manifest is the frame the body really lands); every leg
goes from its planted spot to a lying target (on the floor, along the body's down side, the paw turned with the
body) on its own schedule; neck and tail are turned up in the world just enough to keep head and tail on the
floor, never in it. The last frames are held still (the corpse).
"""
import os

import numpy as np

from core import I4, q_mul, q_conj, q_rotate, q_normalize, q_slerp, qz, ease, unit
from gltfio import quat_to_mat  # noqa: F401
from qmath import q_axis

HEAD_BONES = ("Neck_02", "Head", "Mane_01", "Jaw", "Nose", "Tongue", "Ear_L", "Ear_R", "Cheek_L", "Cheek_R", "Throat", "Antler_L",
              "Antler_R", "Tusk_L", "Tusk_R", "Mane_02")


class Groups:
    """Vertex masks per mesh by dominant bone: trunk, head, tail, each leg."""

    def __init__(self, body, leg_keys):
        b = body
        legset = {}
        for k in leg_keys:
            legset[k] = list(b.legs[k]["idx"][2:])     # shin, metatarsus, paw (the upper leg rests with the trunk)
        head = [b.ix[n] for n in HEAD_BONES if n in b.ix]
        tail = [i for i, n in enumerate(b.names) if n.startswith("Tail_")]
        allleg = [i for v in legset.values() for i in v]
        self.masks = []
        for m in b.rig.meshes:
            d = m["dom"]
            g = {"head": np.isin(d, head), "tail": np.isin(d, tail)}
            for k, v in legset.items():
                g[k] = np.isin(d, v)
            g["trunk"] = ~(np.isin(d, head + tail + allleg))
            upper = [b.legs[k]["idx"][1] for k in leg_keys]
            g["body"] = g["trunk"] & ~np.isin(d, upper)
            g["upper"] = np.isin(d, upper)
            for k in leg_keys:
                g[("full",) + k] = np.isin(d, list(b.legs[k]["idx"][1:]))
            self.masks.append(g)

    def low(self, Ps, group):
        out = 1e9
        for Pm, g in zip(Ps, self.masks):
            sel = g[group]
            if sel.any():
                out = min(out, float(Pm[sel, 1].min()))
        return out

    def lowest_point(self, Ps, group):
        best, pt = 1e9, None
        for Pm, g in zip(Ps, self.masks):
            sel = np.nonzero(g[group])[0]
            if len(sel):
                j = sel[int(np.argmin(Pm[sel, 1]))]
                if Pm[j, 1] < best:
                    best, pt = float(Pm[j, 1]), Pm[j].copy()
        return best, pt


def world_lift_rot(pivot, point, need, hint=None):
    """World rotation about `pivot` (horizontal axis) that raises `point` by `need` metres (lowers if < 0). A point
    nearly straight above or below the pivot is turned about the horizontal `hint` axis instead."""
    r = point - pivot
    rh = np.array([r[0], 0.0, r[2]])
    d = np.linalg.norm(rh)
    if hint is not None and d < 0.35:
        qa = axis_lift_rot(pivot, point, need, hint)
        if d <= 0.15:
            return qa
        qw = world_lift_rot(pivot, point, need)
        return q_slerp(qa, qw, (d - 0.15) / 0.2)
    if d < 0.05 or abs(need) < 1e-6:
        return I4
    axis = unit(np.cross(rh, [0.0, 1.0, 0.0]))     # a positive turn about it lifts the far end
    ang = float(np.arcsin(np.clip(need / d, -0.9, 0.9)))
    return q_axis(axis, ang)


def axis_lift_rot(pivot, point, need, axis):
    """World rotation about the line through `pivot` along the horizontal `axis` that raises `point` by `need`
    (lowers if < 0): a leg turned about the body's long axis, stable even when its paw is right under the joint."""
    a = unit(np.array([axis[0], 0.0, axis[2]]))
    r = point - pivot
    r = r - a * float(np.dot(r, a))
    d = np.linalg.norm(r)
    if d < 0.05 or abs(need) < 1e-6:
        return I4
    # the turn about +a by +theta moves r along a x r; its vertical part decides the sign
    up = np.cross(a, r)[1]
    if abs(up) < 1e-6:
        return I4
    ang = float(np.arcsin(np.clip(need / d, -0.9, 0.9))) * (1.0 if up > 0 else -1.0)
    return q_axis(a, ang)


def pre_world(V_parent, Rw, q_local):
    """Virtual local rotation whose world result is Rw applied after the parent's virtual rotation."""
    return q_normalize(q_mul(q_mul(q_conj(V_parent), q_mul(Rw, V_parent)), q_local))


def death(q, N, lay, contact, legs, neck_root="Neck_01", tail_root="Tail_01", hold=10, head_clear=0.004,
          tail_clear=0.006, bounce=None, twitch=None, extra_fn=None, head_settle=None, tail_settle=None,
          leg_clear=0.006, **_):
    """legs: {key: dict(release, lie, pose=(U, L, F, T) pitch, roll=0.0, settle=(f0, f1) or None)} - the paw stays
    planted (IK) until `release`; from there the leg goes limp: its joints blend (eased) from the pose they had at
    the release to the lying pose (virtual pitch of each joint in the creature frame, + swings the lower end
    forward; roll turns the upper leg about the body axis) by `lie`, carried by the falling body. A leg that would
    go under the floor is turned up about its girdle joint (world turn, spread and smoothed over neighbouring
    frames), a leg with a `settle` window is brought down onto the floor from it (the upper legs fall over).
    bounce(fr) -> extra lift (m) of the whole model (the landing's small rebound); twitch(fr) -> {key: (dU, dL)}."""
    b = q.b
    G = Groups(b, list(b.legs))
    ix = b.ix
    settle = {"head": head_settle, "tail": tail_settle}
    hold_q = {}
    need_log = {k: np.zeros(N + 1) for k in legs}
    corr = {k: np.zeros(N + 1) for k in legs}
    trunk_low_log = []
    prev_lift = [0.0]
    lie_log = {k: [I4] * (N + 1) for k in legs}
    lie_smooth = {}

    def leg_turn(key, need, T, R, Qw, rot, off, specs, lift):
        """World turn of the upper leg about its joint that raises (need > 0) or lowers the leg's lowest point."""
        g, U, Lw, F_, Tt = b.legs[key]["idx"]
        Ps = b.skin(T, R)
        y, pt = G.lowest_point(Ps, ("full",) + key)
        if pt is None or abs(need) < 1e-4:
            return False
        Pw = b.sk.fk(T, R)
        Vpar = q_mul(Qw[g], q_conj(b.B[g]))
        Rw = world_lift_rot(Pw[U][:3, 3], pt, need, q_rotate(Vpar, [1.0, 0.0, 0.0]))
        un = b.names[U]
        rot[un] = pre_world(Vpar, Rw, rot.get(un, I4))
        return True

    def one_frame(fr, final):
        prm = lay(fr)
        rot, off = q.compose(prm, None, extra_fn(fr) if extra_fn else None)
        specs = {}
        T0_, R0_, P0_, Q0_ = b.solve(rot, off)        # the body alone: girdles and body axes for the IK legs
        # every released leg as if its paw were still on its spot (the leg folds as the body sinks): the pose the
        # limp leg blends from, so the blend never pushes a leg straight down into the floor
        planted = {k: {"toe": b.toe0(k)} for k, L in legs.items() if fr > L["release"] and L.get("mode") != "ik"}
        hold_fr = {}
        if planted:
            _, _, _, Qh = b.solve(rot, off, planted)
            Vh = [q_mul(Qh[i], q_conj(b.B[i])) for i in range(b.J)]
            for k in planted:
                for bi in b.legs[k]["idx"][1:]:
                    hold_fr[(k, bi)] = q_normalize(q_mul(q_conj(Vh[b.par[bi]]), Vh[bi]))
        for key, L in legs.items():
            g, U, Lw, F_, Tt = b.legs[key]["idx"]
            if fr <= L["release"]:
                specs[key] = {"toe": b.toe0(key)}
                continue
            w = ease((fr - L["release"]) / float(max(1, L["lie"] - L["release"])))
            if L.get("mode") == "ik":
                # a down-side leg slides out along the floor: its paw goes from the planted spot to a spot on the
                # floor out from the girdle along the body's down side; the knee keeps the side it bends to in
                # the body's frame; never closer to the girdle than `reach` of the leg (a folded leg flips)
                Vb = q_mul(Q0_[g], q_conj(b.B[g]))
                down = q_rotate(Vb, [0.0, -1.0, 0.0])
                fwd = q_rotate(Vb, [1.0, 0.0, 0.0])
                dh = unit(np.array([down[0], 0.0, down[2]])) if np.hypot(down[0], down[2]) > 0.1 else unit(np.array([0.0, 0.0, 1.0 if key[1] == "R" else -1.0]))
                fh = unit(np.array([fwd[0], 0.0, fwd[2]]))
                A = P0_[U]
                lie = A + dh * L["out"] + fh * L.get("fwd", 0.0)
                lie[1] = L.get("y", 0.07) - prev_lift[0]
                tgt = b.toe0(key) * (1 - w) + lie * w
                reach = sum(b.legs[key]["len"])
                dvec = tgt - A
                dist = float(np.linalg.norm(dvec))
                if dist < L.get("reach", 0.55) * reach:
                    hd = np.array([dvec[0], 0.0, dvec[2]])
                    hd = unit(hd) if np.linalg.norm(hd) > 1e-6 else dh
                    tgt = tgt + hd * (L.get("reach", 0.55) * reach - dist)
                specs[key] = {"toe": tgt, "pole": q_rotate(Vb, b.legs[key]["k0"]),
                              "paw": q_slerp(I4, q_mul(Vb, qz(-0.4)), w), "meta": q_slerp(I4, Vb, w), "swing": True}
                continue
            # limp leg: the joints bend to the lying pose (flex), the whole leg turns about its girdle joint so that
            # it lies on the floor (out of it where the body rolls onto it; down onto it in the settle window)
            pose = L.get("pose", (0.0, 0.0, 0.0, 0.0))
            tw = twitch(fr).get(key, (0.0, 0.0)) if twitch else (0.0, 0.0)
            flex = {}
            for j, (bi, a) in enumerate(zip((U, Lw, F_, Tt), pose)):
                flex[bi] = q_axis([0.0, 0.0, 1.0], a + (tw[0] if j == 0 else (tw[1] if j == 1 else 0.0)))
                if j == 0 and L.get("roll"):
                    flex[bi] = q_mul(q_axis([1.0, 0.0, 0.0], L["roll"]), flex[bi])
            rot_l = dict(rot)
            for bi, qf in flex.items():
                rot_l[b.names[bi]] = qf
            lieU = flex[U]
            for it in range(3 if not final else 0):
                rot_l[b.names[U]] = lieU
                Tl_, Rl_, Pl_, Ql_ = b.solve(rot_l, off)
                Tl_ = b.lift_root(Tl_, prev_lift[0])
                Ps_ = b.skin(Tl_, Rl_)
                y, pt = G.lowest_point(Ps_, ("full",) + key)
                need = L.get("clear", 0.01) - y
                win = L.get("settle")
                if need < 0:
                    wv = 0.0 if win is None else ease((fr - win[0]) / float(max(1, win[1] - win[0])))
                    need *= wv
                if abs(need) < 0.003 or pt is None:
                    break
                Pw_ = b.sk.fk(Tl_, Rl_)
                Vpar = q_mul(Ql_[g], q_conj(b.B[g]))
                Rw = world_lift_rot(Pw_[U][:3, 3], pt, need, q_rotate(Vpar, [1.0, 0.0, 0.0]))
                lieU = pre_world(Vpar, Rw, lieU)
            if final:
                lieU = lie_smooth[key][fr]
            else:
                lie_log[key][fr] = lieU
            if w >= 1.0 or L.get("blend") == "joints":
                for bi in (U, Lw, F_, Tt):
                    tgt_q = lieU if bi == U else flex[bi]
                    rot[b.names[bi]] = q_slerp(hold_fr[(key, bi)], tgt_q, w)
                continue
            # on its way the paw follows a path from its planted spot to where it lies, solved by IK with the knee
            # turning from its planted side to its lying side: joint-space blends between two poses on the floor
            # swing the leg through the floor
            rot_l[b.names[U]] = lieU
            _, _, Pl2, Ql2 = b.solve(rot_l, off)
            Vg = q_mul(Ql2[g], q_conj(b.B[g]))
            _, _, Ph, Qh = b.solve(rot, off, {key: {"toe": b.toe0(key)}})
            lie_toe = Pl2[Tt]
            planted_toe = b.toe0(key) - np.array([0.0, prev_lift[0], 0.0])
            tgt = planted_toe * (1 - w) + lie_toe * w
            line_l = unit(Pl2[F_] - Pl2[U])
            kl = Pl2[Lw] - Pl2[U]
            kl = unit(kl - line_l * float(np.dot(kl, line_l)))
            line_h = unit(Ph[F_] - Ph[U])
            kh = Ph[Lw] - Ph[U]
            kh = unit(kh - line_h * float(np.dot(kh, line_h)))
            pole = unit(kh * (1 - w) + kl * w + 1e-9)
            paw_l = q_mul(Ql2[Tt], q_conj(b.B[Tt]))
            paw_h = q_mul(Qh[Tt], q_conj(b.B[Tt]))
            meta_l = q_mul(Ql2[F_], q_conj(b.B[F_]))
            meta_h = q_mul(Qh[F_], q_conj(b.B[F_]))
            specs[key] = {"toe": tgt, "pole": pole, "paw": q_slerp(paw_h, paw_l, w), "meta": q_slerp(meta_h, meta_l, w),
                          "swing": True}
        # lift: before `contact` the trunk (with shoulders and thighs) may not go below the floor, from it on it
        # rests exactly on it
        T, R, P, Qw = b.solve(rot, off, specs)
        if not final:
            for key, L in legs.items():
                if fr == L["release"]:
                    V = [q_mul(Qw[i], q_conj(b.B[i])) for i in range(b.J)]
                    for bi in b.legs[key]["idx"][1:]:
                        hold_q[(key, bi)] = q_normalize(q_mul(q_conj(V[b.par[bi]]), V[bi]))
        Ps = b.skin(T, R)
        low = G.low(Ps, "trunk")
        lift = max(0.0, -low) if fr < contact else -low
        trunk_low_log.append((G.low(Ps, "body"), G.low(Ps, "upper")))
        if bounce is not None:
            lift += bounce(fr)
        prev_lift[0] = lift
        T = b.lift_root(T, lift)
        # limp legs: under the floor -> turned up about the girdle; settle window -> brought down onto it
        for key, L in legs.items():
            if fr <= L["release"]:
                continue
            if final and corr[key][fr] != 0.0:
                if key in specs:      # on its IK path: the paw's path is raised
                    if corr[key][fr] > 0:
                        specs[key]["toe"] = specs[key]["toe"] + np.array([0.0, corr[key][fr], 0.0])
                else:
                    leg_turn(key, corr[key][fr], T, R, Qw, rot, off, specs, lift)
                T, R, P, Qw = b.solve(rot, off, specs)
                T = b.lift_root(T, lift)
            Ps = b.skin(T, R)
            y = G.low(Ps, ("full",) + key)
            need = leg_clear - y
            win = L.get("settle")
            if need < 0:
                wv = 0.0 if win is None else ease((fr - win[0]) / float(max(1, win[1] - win[0])))
                need *= wv
            if not final:
                need_log[key][fr] = need
            elif 0.003 < need < 0.08:
                if key in specs:
                    if need > 0:
                        specs[key]["toe"] = specs[key]["toe"] + np.array([0.0, need, 0.0])
                else:
                    leg_turn(key, need, T, R, Qw, rot, off, specs, lift)
                T, R, P, Qw = b.solve(rot, off, specs)
                T = b.lift_root(T, lift)
        # head and tail: never under the floor; from their settle window on (weight 0..1) brought down onto it
        for root, group, clear in ((neck_root, "head", head_clear), (tail_root, "tail", tail_clear)):
            if root not in ix or not final:
                continue
            for it in range(3):
                Ps = b.skin(T, R)
                y, pt = G.lowest_point(Ps, group)
                if pt is None:
                    break
                need = clear - y
                win = settle[group]
                if need < 0:
                    wv = 0.0 if win is None else ease((fr - win[0]) / float(win[1] - win[0]))
                    need *= wv
                if abs(need) < 0.002:
                    break
                Pw = b.sk.fk(T, R)
                Rw = world_lift_rot(Pw[ix[root]][:3, 3], pt, need)
                par = b.par[ix[root]]
                Vpar = q_mul(Qw[par], q_conj(b.B[par]))
                rot[root] = pre_world(Vpar, Rw, rot.get(root, I4))
                T, R, P, Qw = b.solve(rot, off, specs)
                T = b.lift_root(T, lift)
        return T, R, lift

    b.knee_prev, b.aim_prev = {}, {}
    prev_lift[0] = 0.0
    for fr in range(N + 1):
        one_frame(fr, False)
    kern = np.array([1.0, 2.0, 3.0, 2.0, 1.0])
    for key in legs:
        qs = np.array(lie_log[key], float)
        for k in range(1, len(qs)):
            if np.dot(qs[k], qs[k - 1]) < 0:
                qs[k] = -qs[k]
        sm = []
        for k in range(len(qs)):
            acc = np.zeros(4)
            for o, wk in zip(range(-2, 3), kern):
                acc += wk * qs[min(max(k + o, 0), len(qs) - 1)]
            sm.append(acc / np.linalg.norm(acc))
        lie_smooth[key] = sm
    for key in legs:
        d = need_log[key]
        up = _smooth_spread(np.clip(d, 0, None) * 1.1, 2)
        dn_ = np.clip(-d, 0, None)
        k_ = np.array([1, 2, 3, 2, 1], float) / 9.0
        down = -np.minimum(np.convolve(np.concatenate([[dn_[0]] * 2, dn_, [dn_[-1]] * 2]), k_, mode="valid"), dn_)
        corr[key] = np.where(up > 0.0005, up, down)
        if os.environ.get("DEATH_DEBUG"):
            print("DEATH", key, "need", np.round(d, 3).tolist(), "corr", np.round(corr[key], 3).tolist())
    trunk_low_log.clear()
    b.knee_prev, b.aim_prev = {}, {}
    prev_lift[0] = 0.0
    T_out, R_out, lifts = [], [], []
    for fr in range(N + 1):
        T, R, lift = one_frame(fr, True)
        T_out.append(T)
        R_out.append(R)
        lifts.append(lift)
    T_out = np.array(T_out)
    R_out = np.array(R_out)
    leg_bones = [i for k in legs for i in b.legs[k]["idx"][1:]]
    # despike the fall (up to the landing): later the legs lie on the floor and their corrections must stay exact
    R_out = despike(R_out, leg_bones, min(N - hold, contact + 12))
    R_out = despike(R_out, [ix[n] for n in (neck_root, tail_root) if n in ix], N - hold)
    # what the leg corrections pushed under the floor (a shoulder or thigh under the falling body): the whole model
    # is raised by it, spread and smoothed over neighbouring frames
    under = np.zeros(N + 1)
    for fr in range(N + 1):
        Ps = b.skin(T_out[fr], R_out[fr])
        low = G.low(Ps, "trunk")
        if fr < contact:
            low = min(low, min(G.low(Ps, ("full",) + k) for k in legs))
        under[fr] = max(0.0, 0.002 - low)
    extra = _smooth_spread(under, 2)
    for fr in range(N + 1):
        if extra[fr] > 0:
            T_out[fr] = b.lift_root(T_out[fr], extra[fr])
            lifts[fr] += extra[fr]
    for k in range(N - hold + 1, N + 1):
        T_out[k] = T_out[N - hold]
        R_out[k] = R_out[N - hold]
    for k in range(1, len(R_out)):
        flip = np.einsum("ij,ij->i", R_out[k], R_out[k - 1]) < 0
        R_out[k][flip] *= -1
    return {"T": T_out, "R": R_out, "frames": N, "ik_err": {}, "lift": lifts, "trunk_low": trunk_low_log}


def _smooth_spread(d, r):
    n = len(d)
    m = np.array([d[max(0, i - r): i + r + 1].max() for i in range(n)])
    k = np.array([1, 2, 3, 2, 1], float)
    k /= k.sum()
    pad = np.concatenate([[m[0]] * 2, m, [m[-1]] * 2])
    return np.maximum(np.convolve(pad, k, mode="valid"), d)


def despike(R, bones, last, max_deg=22.0, passes=12):
    """A bone that turns faster than max_deg in one frame (a limp leg caught by the floor, a settle) is smoothed
    over its neighbouring frames (weighted quaternion average), up to `last`; repeated until none is left."""
    R = R.copy()
    for k in range(1, len(R)):
        flip = np.einsum("ij,ij->i", R[k], R[k - 1]) < 0
        R[k][flip] *= -1
    kern = np.array([1.0, 2.0, 3.0, 2.0, 1.0])
    for _ in range(passes):
        changed = False
        for j in bones:
            q = R[:, j]
            ang = np.degrees(2 * np.arccos(np.clip(np.abs(np.einsum("ij,ij->i", q[1:], q[:-1])), 0, 1)))
            bad = np.nonzero(ang > max_deg)[0]
            if not len(bad):
                continue
            changed = True
            src = q.copy()
            for f in bad:
                for k in range(max(1, f - 1), min(last, f + 2) + 1):
                    acc = np.zeros(4)
                    for o, wk in zip(range(-2, 3), kern):
                        acc += wk * src[min(max(k + o, 0), len(src) - 1)]
                    q[k] = acc / np.linalg.norm(acc)
            R[:, j] = q
        if not changed:
            break
    return R
