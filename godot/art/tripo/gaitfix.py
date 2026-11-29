"""Weight transfer between the paws: planted feet for the Tripo creatures' clips (numpy only, edits the .bin).

Build 1030 QA: Велькор, Тенерис and Камнеклык walked with paws 14-43 cm under the floor while another paw hung
in the air. `rerig.py` retargets the old clips as deltas from the old rig's first idle frame (`retarget: delta`,
`delta_ref_clip`), and that frame stands staggered (Velkor's right hind paw 0.8 m ahead of the left): every
leg of every clip carries its own offset, the hind legs a scaled one (`delta_scale`). Nothing holds a paw on
the ground.

This pass rebuilds the four leg chains (UpperLeg, LowerLeg, Foot, Toe) of each standing clip:

* the paw path is the old rig's (`.orig/<species>_runtime.gltf`, its foot_check-clean clips) moved onto the new
  legs: walking clips about the symmetric bind stance, standing clips about the old idle stance, so frame 0 of
  idle stays the model as modelled;
* stance phases come from the old paw (low and still in the world frame of the controller: speed_mps for the
  loops, the manifest's forward/side/yaw curves for charge, pounce, dodge and turns); while a paw carries
  weight it is held at one world point and its toe stays flat, the metatarsus keeps the old roll (heel up
  before lift-off);
* the swing keeps the old arc (lift, reach, timing), re-anchored between the new footfalls;
* hip/shoulder to ankle by two-bone IK in the leg's own bending plane, the metatarsus tilted further about
  the toe only when the ankle is out of reach;
* then the skinned paw itself (both LODs) is measured: a planted paw is lowered or raised until its sole
  touches y = 0, a swinging paw is kept above it.

The body (pelvis, spine, neck, tail, girdles) keeps its clip. Clip lengths, events and server timing are
untouched; speed_mps stays the clip's own (the planted paws travel exactly at it).

  python3 -I gaitfix.py <new.gltf> <old.gltf> <clip_manifest.json> [--clips walk,run,...] [--write] [--report out.json]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import quat_to_mat, mat_to_quat  # noqa: E402
from gaitcheck import Rig  # noqa: E402

SIDES = ["Front_L", "Front_R", "Hind_L", "Hind_R"]
LOOPED_REF = "rest"       # cycles step about the symmetric bind stance
STAND_REF = "idle0"       # clips that start and end standing keep the modelled stance
SKIP = {"death", "rest"}  # lying clips: rerig.py ground_clips / unsplay
MAX_DIP = 0.06            # the body may sink this much (m, scale 1) where a planted paw is out of reach


def unit(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def axis_angle(axis, ang):
    axis = unit(np.asarray(axis, float))
    x, y, z = axis
    c, s = np.cos(ang), np.sin(ang)
    C = 1 - c
    return np.array([[c + x * x * C, x * y * C - z * s, x * z * C + y * s],
                     [y * x * C + z * s, c + y * y * C, y * z * C - x * s],
                     [z * x * C - y * s, z * y * C + x * s, c + z * z * C]])


def rot_between(a, b):
    a, b = unit(a), unit(b)
    v = np.cross(a, b)
    c = float(np.clip(a @ b, -1, 1))
    if np.linalg.norm(v) < 1e-9:
        if c > 0:
            return np.eye(3)
        perp = unit(np.cross(a, [1, 0, 0] if abs(a[0]) < 0.9 else [0, 1, 0]))
        return axis_angle(perp, np.pi)
    return axis_angle(v, np.arctan2(np.linalg.norm(v), c))


def yaw_mat(a):
    c, s = np.cos(a), np.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def smooth(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


class Controller:
    """World placement of the model frame along a clip (what landscape/actor code does with the manifest)."""

    def __init__(self, row, loop):
        self.speed = float(row.get("speed_mps", 0.0))
        m = row.get("motion", {})
        self.fps = float(row.get("fps", 30.0))
        self.fwd = np.array(m.get("forward_m", []), float)
        self.side = np.array(m.get("side_m", []), float)
        self.yaw_c = np.array(m.get("yaw", []), float)
        self.loop = loop
        self.length = float(row.get("length_s", 1.0))

    def _curve(self, c, t):
        if len(c) == 0:
            return 0.0
        f = np.clip(t * self.fps, 0, len(c) - 1)
        i = int(np.floor(f))
        j = min(i + 1, len(c) - 1)
        return float(c[i] + (c[j] - c[i]) * (f - i))

    def yaw(self, t):
        return self._curve(self.yaw_c, t)

    def origin(self, t):
        # forward along the model's +X turned by the yaw, side along the model's left (-Z)
        f = self.speed * t + self._curve(self.fwd, t)
        s = self._curve(self.side, t)
        return np.array([f, 0.0, -s])

    def to_world(self, t, p):
        return self.origin(t) + yaw_mat(self.yaw(t)) @ p

    def to_model(self, t, P):
        return yaw_mat(-self.yaw(t)) @ (P - self.origin(t))


class Fixer:
    hoof = False   # --hoof: the hoof (metatarsus and toe) is held flat while planted, no heel lift
    def __init__(self, new_path, old_path, man_path):
        self.new = Rig(new_path)
        self.old = Rig(old_path)
        self.man = json.load(open(man_path))
        sk = self.new.sk
        self.chains = {}
        for side in SIDES:
            names = ["UpperLeg_" + side, "LowerLeg_" + side, "Foot_" + side, "Toe_" + side]
            if all(n in sk.index for n in names) and all(n in self.old.sk.index for n in names):
                self.chains[side] = [sk.index[n] for n in names]
        # vertices of each paw (and its lower leg) on every mesh, for the contact measurement
        self.leg_verts = []
        for m in self.new.meshes:
            d = {}
            for side, ch in self.chains.items():
                bones = list(ch)
                # digits/claws hanging off the paw (Dragor-like rigs) count with it
                for i, n in enumerate(sk.names):
                    if side in n and i not in bones and ("Digit" in n or "Claw" in n):
                        bones.append(i)
                d[side] = np.nonzero(np.isin(m["dom"], bones[1:]))[0]
                d[side + ":heel"] = np.nonzero(np.isin(m["dom"], bones[1:3]))[0]   # shin and metatarsus
            self.leg_verts.append(d)
        a0 = self.old.anims["idle"]
        T, R = self.old.local(a0, 0.0)
        self.old_idle0 = self.old.sk.fk(T, R)
        self.old_rest = self.old.sk.world
        self.new_rest = sk.world

    def old_paw_low(self, clip, Wo, side):
        """Lowest skinned point of the old rig's paw (Foot/Toe and the lower leg) per frame of the clip."""
        key = (clip, side)
        cache = getattr(self, "_old_low", {})
        if key in cache:
            return cache[key]
        old = self.old
        bones = [old.sk.index[b + side] for b in ("LowerLeg_", "Foot_", "Toe_")]
        m = old.meshes[0]
        idx = np.nonzero(np.isin(m["dom"], bones))[0]
        V = m["V"][idx]
        Ph = np.concatenate([V, np.ones((len(V), 1))], 1)
        out = []
        for W in Wo:
            M = W @ old.ibm
            acc = np.zeros((len(V), 3))
            for k in range(4):
                acc += m["W"][idx, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][idx, k]], Ph)[:, :3]
            out.append(acc[:, 1].min())
        cache[key] = np.array(out)
        self._old_low = cache
        return cache[key]

    # ------------------------------------------------------------------ old paw paths
    def old_frames(self, clip, times):
        a = self.old.anims[clip]
        return [self.old.sk.fk(*self.old.local(a, t)) for t in times]

    def offsets(self, ref, clip=None):
        """Model-space shift old -> new paw (toe joint) per leg, and the reference world rotations.

        Cycles (LOOPED_REF) step about the hips; a standing clip is moved so that its own first frame
        stands where the sculpt stands (every standing clip starts from the stance idle shows)."""
        out = {}
        if ref == LOOPED_REF:
            Wref = self.old_rest
        else:
            a0 = self.old.anims[clip]
            Wref = self.old.sk.fk(*self.old.local(a0, 0.0))
        for side, ch in self.chains.items():
            up, to = ch[0], ch[3]
            if ref == LOOPED_REF:
                # walking track: where the old paw stepped relative to its own hip, under the new hip; the
                # track width of the new paws as sculpted (mean of left and right below)
                d = self.new_rest[up][:3, 3] - Wref[up][:3, 3]
                d[1] = self.new_rest[to][1, 3] - Wref[to][1, 3]
                d[2] = self.new_rest[to][2, 3] - Wref[to][2, 3]
            else:
                d = self.new_rest[to][:3, 3] - Wref[to][:3, 3]
            out[side] = d
        if ref == LOOPED_REF:
            # left/right mirror images (the bind stances are symmetric; keep the result symmetric)
            for pair in (("Front_L", "Front_R"), ("Hind_L", "Hind_R")):
                if all(p in out for p in pair):
                    l, r = out[pair[0]], out[pair[1]]
                    m = (l + r * np.array([1, 1, -1])) / 2
                    out[pair[0]] = m
                    out[pair[1]] = m * np.array([1, 1, -1])
        return out, Wref

    # ------------------------------------------------------------------ the pass for one clip
    def fix_clip(self, clip, verbose=True):
        new, old, sk = self.new, self.old, self.new.sk
        a = new.anims[clip]
        row = self.man["clips"][clip]
        loop = bool(row.get("loop", False))
        times = new.times(a)
        n = len(times)
        L = float(times[-1])
        ctl = Controller(row, loop)
        ref = LOOPED_REF if loop and ctl.speed > 0 else STAND_REF
        off, Wref = self.offsets(ref, clip)
        # body pose of the new clip; leg chains to be replaced
        TR = [new.local(a, t) for t in times]
        Wo = self.old_frames(clip, times)
        out_R = [r.copy() for _, r in TR]
        report = {"clip": clip, "ref": ref, "legs": {}}
        # tile loops so a stance across the seam is one interval
        reps = 3 if loop else 1
        for side, ch in self.chains.items():
            up, lo, ft, to = ch
            # old paw path in the controller's world frame, moved onto the new leg; loops are tiled over
            # three cycles on one continuous clock (tt from -L to 2L) so a stance across the seam is whole
            if loop:
                K = 3 * (n - 1) + 1
                jj = [k % (n - 1) for k in range(K)]
                tt = np.array([times[j] + (k // (n - 1) - 1) * L for k, j in enumerate(jj)])
                mid0 = n - 1
            else:
                K = n
                jj = list(range(n))
                tt = times.copy()
                mid0 = 0
            P = np.array([ctl.to_world(tt[k] if loop else times[jj[k]], Wo[jj[k]][to][:3, 3] + off[side]) for k in range(K)])
            # stance: where the OLD paw itself (its skinned sole) stands on the ground
            olow = self.old_paw_low(clip, Wo, side)
            y = np.array([olow[jj[k]] for k in range(K)])
            dtt = np.gradient(tt)
            vx = np.linalg.norm(np.gradient(P[:, [0, 2]], axis=0), axis=1) / np.maximum(dtt, 1e-6)
            stance = (y < float(olow.min()) + 0.07) & (vx < max(0.45, 0.4 * ctl.speed))
            # swing clearance of this paw: the old arc's own lift (paw sole), at least 5 cm, at most 12
            self._lift = getattr(self, "_lift", {})
            self._lift[(clip, side)] = float(np.clip(np.percentile(olow, 95) - olow.min(), 0.05, 0.12)) * 0.7
            # close gaps of up to two frames, drop stances of one or two frames
            for gap in (1, 2):
                for i in range(1, len(stance) - gap):
                    if not stance[i] and stance[i - 1] and stance[i:i + gap].sum() == 0 and stance[i + gap]:
                        stance[i:i + gap] = True
            i = 0
            while i < len(stance):
                if stance[i]:
                    j = i
                    while j + 1 < len(stance) and stance[j + 1]:
                        j += 1
                    if j - i < 2 and 0 < i and j < len(stance) - 1:
                        stance[i:j + 1] = False
                    i = j + 1
                else:
                    i += 1
            # intervals
            ivs = []
            i = 0
            while i < len(stance):
                if stance[i]:
                    j = i
                    while j + 1 < len(stance) and stance[j + 1]:
                        j += 1
                    ivs.append((i, j))
                    i = j + 1
                else:
                    i += 1
            target = P.copy()
            anchors = []
            turning_clip = (not loop) and len(ctl.yaw_c) > 0
            for (i, j) in ivs:
                anchor = P[i:j + 1].mean(0)
                if turning_clip and i == 0:
                    # a turn step starts from the stance it is played from
                    anchor = P[0].copy()
                elif turning_clip and j == len(P) - 1:
                    # ...and ends in that same stance turned by the step: the next step (the patrol plays four
                    # in a row) starts where this one leaves the paw, so a paw planted across the seam stays put
                    anchor = ctl.to_world(times[-1], P[0])
                anchor[1] = self.new_rest[to][1, 3]  # the toe joint's height when the paw stands flat
                target[i:j + 1] = anchor
                anchors.append((i, j, anchor))
            # swing between footfalls: the old arc, its ends moved onto the anchors
            for (i0, j0, a0), (i1, j1, a1) in zip(anchors, anchors[1:]):
                if i1 - j0 < 2:
                    continue
                e0 = a0 - P[j0]
                e1 = a1 - P[i1]
                for k in range(j0 + 1, i1):
                    s = smooth((k - j0) / (i1 - j0))
                    target[k] = P[k] + e0 * (1 - s) + e1 * s
            # before the first / after the last footfall (non-loop clips): carry the nearest correction
            if anchors:
                i0, j0, a0 = anchors[0]
                target[:i0] = P[:i0] + (a0 - P[i0])
                i1, j1, a1 = anchors[-1]
                target[j1 + 1:] = P[j1 + 1:] + (a1 - P[j1])
            planted = np.zeros(len(P), bool)
            for (i, j, _) in anchors:
                planted[i:j + 1] = True
            # back to the clip's own frames, model space
            sel = list(range(mid0, mid0 + n))
            tgt = np.array([ctl.to_model(tt[k] if loop else times[q], target[k]) for q, k in enumerate(sel)])
            pl = planted[sel]
            # orientation of the paw: old world rotation delta onto the new rest; frozen (in the world) while planted
            Gw = []
            Fw = []
            for q in range(n):
                Do = Wo[q][to][:3, :3] @ Wref[to][:3, :3].T
                Df = Wo[q][ft][:3, :3] @ Wref[ft][:3, :3].T
                Gw.append(Do @ self.new_rest[to][:3, :3])
                Fw.append(Df @ self.new_rest[ft][:3, :3])
            Gw, Fw = np.array(Gw), np.array(Fw)
            # planted toe: flat as modelled, turned with the controller yaw at its footfall
            for (i, j, _) in anchors:
                ks = [q for q, k in enumerate(sel) if i <= k <= j]
                if not ks:
                    continue
                q_mid = ks[len(ks) // 2]
                F_mid = Fw[q_mid].copy()
                for q in ks:
                    # world-fixed flat toe: the rest toe turned by the yaw of the footfall, seen from this frame
                    t_mid = times[q_mid]
                    Gw[q] = yaw_mat(ctl.yaw(t_mid) - ctl.yaw(times[q])) @ self.new_rest[to][:3, :3]
                    if self.hoof:
                        # a hoof does not roll on the ground: the metatarsus keeps its mid-stance attitude too
                        Fw[q] = yaw_mat(ctl.yaw(t_mid) - ctl.yaw(times[q])) @ F_mid
            # lift-off and touch-down: the paw's attitude eases between its planted (frozen) one and the
            # swing's over BLEND frames, so the hoof or paw does not snap on the first frame in the air
            BLEND = 3
            for q in range(n):
                if pl[q]:
                    continue
                for dirn in (-1, 1):
                    for d in range(1, BLEND + 1):
                        k = q + dirn * d
                        if 0 <= k < n and pl[k]:
                            w = 1.0 - d / (BLEND + 1.0)
                            for arr in (Gw, Fw):
                                qa, qb = mat_to_quat(arr[q]), mat_to_quat(arr[k])
                                if qa @ qb < 0:
                                    qb = -qb
                                qm = qa * (1 - w) + qb * w
                                arr[q] = quat_to_mat(qm / np.linalg.norm(qm))
                            break
                    else:
                        continue
                    break
            report["legs"][side] = {"stances": len(anchors), "planted_frames": int(pl.sum())}
            self._targets = getattr(self, "_targets", {})
            self._targets[(clip, side)] = (tgt, pl, Gw, Fw)
        # ---------------------------------------------------------- solve, measure, correct
        dy = {side: np.zeros(n) for side in self.chains}
        # heel lift (rad) of each planted frame: the metatarsus turned up about the toe while the heel
        # (shin, metatarsus) comes down to the toes' level — a digitigrade paw carries on its toes
        tilt = {side: np.zeros(n) for side in self.chains}
        best = (1e9, None, None)
        pelvis = sk.index.get("Pelvis")
        drop = np.zeros(n)
        TR0 = [(t.copy(), r.copy()) for t, r in TR]
        for it in range(10):
            if pelvis is not None:
                for q in range(n):
                    T = TR0[q][0].copy()
                    Wp = sk.fk(TR0[q][0], TR0[q][1])
                    par = sk.parent[pelvis]
                    Rp = Wp[par][:3, :3] if par >= 0 else sk.base[pelvis][:3, :3]
                    T[pelvis] = T[pelvis] + Rp.T @ np.array([0.0, -drop[q], 0.0])
                    TR[q] = (T, TR0[q][1])
            need = np.zeros(n)
            for q in range(n):
                T = TR[q][0]
                R = TR[q][1].copy()
                for side, ch in self.chains.items():
                    tgt, pl, Gw, Fw = self._targets[(clip, side)]
                    goal = tgt[q] + np.array([0, dy[side][q], 0])
                    R = self.solve_leg(T, R, ch, goal, Fw[q], Gw[q], tilt[side][q])
                    if pl[q]:
                        Wq = sk.fk(T, R)
                        miss = Wq[ch[3]][:3, 3] - goal
                        if np.linalg.norm(miss) > 0.01:
                            need[q] = max(need[q], float(miss[1]))
                            if drop[q] >= MAX_DIP - 1e-3 and it >= 3:
                                # still out of reach with the body as low as it goes: the paw leaves the
                                # ground this frame (the end of its step comes a frame early)
                                pl[q] = False
                out_R[q] = R
            # measure the skinned paws
            worst = {}
            for side in self.chains:
                tgt, pl, Gw, Fw = self._targets[(clip, side)]
                low = self.paw_low(TR, out_R, side)
                heel = self.paw_low(TR, out_R, side + ":heel")
                for q in range(n):
                    if pl[q] and not self.hoof and heel[q] < low[q] + 0.012 and it < 8:
                        tilt[side][q] = min(tilt[side][q] + 0.07, 0.9)
                lift = self._lift[(clip, side)]
                new_dy = dy[side].copy()
                for q in range(n):
                    if pl[q]:
                        new_dy[q] = dy[side][q] + (0.002 - low[q]) * (0.9 if it < 6 else 0.6)
                for q in range(n):
                    if pl[q]:
                        continue
                    # swing: carried between the neighbouring footfalls' offsets, and at least the arc's clearance
                    rng = range(n - 1) if loop else range(n)
                    m = n - 1 if loop else n
                    prev = next(((q - d) % m for d in range(1, m) if (q - d >= 0 or loop) and pl[(q - d) % m]), None)
                    nxt = next(((q + d) % m for d in range(1, m) if (q + d < m or loop) and pl[(q + d) % m]), None)
                    if prev is not None and nxt is not None:
                        d0 = (q - prev) % m
                        d1 = (nxt - q) % m
                        sfrac = d0 / max(d0 + d1, 1)
                        base = new_dy[prev] * (1 - sfrac) + new_dy[nxt] * sfrac
                    else:
                        base = new_dy[prev] if prev is not None else (new_dy[nxt] if nxt is not None else dy[side][q])
                        sfrac = 0.5
                    predicted = low[q] + (base - dy[side][q])
                    req = 0.004 + lift * np.sin(np.pi * np.clip(sfrac, 0, 1))
                    new_dy[q] = base + max(0.0, req - predicted)
                if loop:
                    new_dy[-1] = new_dy[0]
                dy[side] = new_dy
                pen = max(0.0, -float(low.min()))
                hover = float(np.max(np.abs(low[pl]))) if pl.any() else 0.0
                worst[side] = (float(low.min()), pen, hover)
            # out of reach while planted: lower the body there (a short dip of the pelvis, eased in and out)
            if need.max() > 0.002 and it < 5:
                k = np.convolve(np.pad(need, 3, mode="wrap" if loop else "edge"), np.ones(7) / 7, mode="valid")
                k = np.maximum(k, need * 0.8)
                drop = np.minimum(drop + k, MAX_DIP)
            score = sum(v[1] + v[2] for v in worst.values())
            if score < best[0]:
                best = (score, [r.copy() for r in out_R], {k: v for k, v in worst.items()}, [t.copy() for t, _ in TR], drop.copy())
            worst = {k: v[0] for k, v in worst.items()}
            if verbose:
                print("  %s iter %d lowest paw %s" % (clip, it, " ".join("%s %+.3f" % (s[:1] + s[-1], v) for s, v in worst.items())))
        out_R = best[1]
        TRb = [(t, None) for t in best[3]]
        # last pass: a paw in the air that still dips under the floor (a frame next to lift-off or
        # touch-down) is lifted by just what it misses and its leg solved again for that frame
        for _ in range(3):
            fixed = 0
            for side, ch in self.chains.items():
                tgt, pl, Gw, Fw = self._targets[(clip, side)]
                low = self.paw_low(TRb, out_R, side)
                for q in range(n):
                    if pl[q] or low[q] >= 0.0:
                        continue
                    T = best[3][q]
                    W = sk.fk(T, out_R[q])
                    goal = W[ch[3]][:3, 3] + np.array([0.0, 0.004 - low[q], 0.0])
                    Gq = W[ch[3]][:3, :3]
                    Fq = W[ch[2]][:3, :3]
                    out_R[q] = self.solve_leg(T, out_R[q], ch, goal, Fq, Gq)
                    fixed += 1
            if not fixed:
                break
        tail_lift = self.lift_tail(best[3], out_R, loop)
        if tail_lift:
            report["tail_lift_max_deg"] = round(float(np.degrees(max(tail_lift))), 1)
        self.result_T = getattr(self, "result_T", {})
        self.result_T[clip] = best[3]
        report["pelvis_drop_max_m"] = round(float(best[4].max()), 3) if pelvis is not None else 0.0
        report["contact"] = {k: {"lowest_m": round(v[0], 4), "penetration_m": round(v[1], 4), "planted_off_floor_m": round(v[2], 4)} for k, v in best[2].items()}
        if loop:
            out_R[-1] = out_R[0].copy()
        self.result = getattr(self, "result", {})
        self.result[clip] = out_R
        return report

    def solve_leg(self, T, R, ch, toe_goal, Fw, Gw, tilt=0.0):
        sk = self.new.sk
        up, lo, ft, to = ch
        R = R.copy()
        # start the chain from the old rotations moved onto the new rest (keeps the knee's bending plane)
        W = sk.fk(T, R)
        hip = W[up][:3, 3]
        t_toe = sk.t[to]
        ankle = toe_goal - Fw @ t_toe
        if tilt > 0.0:
            # heel up: the metatarsus turned about the toe joint, in the vertical plane through it
            arm = ankle - toe_goal
            side_axis = np.cross(np.array([0.0, 1.0, 0.0]), arm)
            if np.linalg.norm(side_axis) > 1e-6:
                side_axis /= np.linalg.norm(side_axis)
                Rt = axis_angle(side_axis, -tilt)
                if (Rt @ arm)[1] < arm[1]:
                    Rt = axis_angle(side_axis, tilt)
                ankle = toe_goal + Rt @ arm
                Fw = Rt @ Fw
        a = np.linalg.norm(sk.t[lo])
        b = np.linalg.norm(sk.t[ft])
        reach = (a + b) * 0.995
        d = ankle - hip
        if np.linalg.norm(d) > reach:
            # tilt the metatarsus about the toe towards the hip until the ankle is in reach
            arm = ankle - toe_goal
            lo_ang, hi_ang = 0.0, np.pi * 0.6
            axis = unit(np.cross(arm, hip - toe_goal))
            for _ in range(30):
                mid = (lo_ang + hi_ang) / 2
                an = toe_goal + axis_angle(axis, mid) @ arm
                if np.linalg.norm(an - hip) > reach:
                    lo_ang = mid
                else:
                    hi_ang = mid
            Rt = axis_angle(axis, hi_ang)
            ankle = toe_goal + Rt @ arm
            Fw = Rt @ Fw
        # knee: bend so |ankle - hip| is met, in the plane of the current leg
        A, B, C = W[up][:3, 3], W[lo][:3, 3], W[ft][:3, 3]
        dist = np.clip(np.linalg.norm(ankle - A), abs(a - b) + 1e-4, a + b - 1e-4)
        nrm = np.cross(B - A, C - B)
        if np.linalg.norm(nrm) < 1e-6:
            nrm = np.cross(B - A, [0, 0, 1])
        nrm = unit(nrm)
        cur = np.arccos(np.clip(np.dot(unit(A - B), unit(C - B)), -1, 1))
        want = np.arccos(np.clip((a * a + b * b - dist * dist) / (2 * a * b), -1, 1))
        dR = axis_angle(nrm, -(want - cur))
        R[lo] = mat_to_quat(W[sk.parent[lo]][:3, :3].T @ dR @ W[lo][:3, :3])
        W = sk.fk(T, R)
        dR2 = rot_between(W[ft][:3, 3] - A, ankle - A)
        R[up] = mat_to_quat(W[sk.parent[up]][:3, :3].T @ dR2 @ W[up][:3, :3])
        W = sk.fk(T, R)
        # metatarsus: aim the foot so the toe joint lands on the goal, rolling as the old foot did
        cur_dir = Fw @ t_toe
        Fw2 = rot_between(cur_dir, toe_goal - W[ft][:3, 3]) @ Fw
        R[ft] = mat_to_quat(W[sk.parent[ft]][:3, :3].T @ Fw2)
        W = sk.fk(T, R)
        R[to] = mat_to_quat(W[ft][:3, :3].T @ Gw)
        return R

    def lift_tail(self, TR, out_R, loop, clear=0.03):
        """TR: the T (translation) array of each frame. The tail must not sweep through the floor: per frame, the tail root is raised (about its
        own side axis) by the angle that lifts the tail's lowest vertex to `clear`, smoothed in time."""
        sk = self.new.sk
        tail = [i for i, n_ in enumerate(sk.names) if n_.startswith("Tail_")]
        if not tail:
            return []
        root = min(tail, key=lambda i: sk.names[i])
        n = len(TR)
        need = np.zeros(n)
        for it in range(3):
            for q in range(n):
                W = sk.fk(TR[q], out_R[q])
                M = W @ self.new.ibm
                low = 1e9
                lowp = None
                for m in self.new.meshes:
                    idx = np.nonzero(np.isin(m["dom"], tail))[0]
                    if len(idx) == 0:
                        continue
                    V = m["V"][idx]
                    Ph = np.concatenate([V, np.ones((len(V), 1))], 1)
                    acc = np.zeros((len(V), 3))
                    for k in range(4):
                        acc += m["W"][idx, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][idx, k]], Ph)[:, :3]
                    j = int(np.argmin(acc[:, 1]))
                    if acc[j, 1] < low:
                        low, lowp = float(acc[j, 1]), acc[j]
                if lowp is None or low >= clear:
                    need[q] = 0.0
                    continue
                base = W[root][:3, 3]
                r = max(0.15, float(np.linalg.norm((lowp - base)[[0, 2]])))
                need[q] = float(np.arcsin(np.clip((clear - low) / r, 0, 0.9)))
            if need.max() < 1e-3:
                break
            k = np.convolve(np.pad(need, 2, mode="wrap" if loop else "edge"), np.ones(5) / 5, mode="valid")
            k = np.maximum(k, need)
            for q in range(n):
                if k[q] <= 0:
                    continue
                W = sk.fk(TR[q], out_R[q])
                # raise: rotate about the body's side axis so the tail tip goes up (the tail points to -X)
                side_axis = W[sk.parent[root]][:3, :3] @ np.array([0.0, 0.0, 1.0])
                Rw = axis_angle(side_axis, -k[q]) @ W[root][:3, :3]
                if (Rw @ np.array([0.0, -1.0, 0.0]))[1] > (W[root][:3, :3] @ np.array([0.0, -1.0, 0.0]))[1] + 1e-6 is False:
                    pass
                Rq = out_R[q].copy()
                Rq[root] = mat_to_quat(W[sk.parent[root]][:3, :3].T @ Rw)
                # keep the direction that actually lifts
                W2 = sk.fk(TR[q], Rq)
                tip = max(tail, key=lambda i: sk.names[i])
                if W2[tip][1, 3] < W[tip][1, 3]:
                    Rw = axis_angle(side_axis, k[q]) @ W[root][:3, :3]
                    Rq[root] = mat_to_quat(W[sk.parent[root]][:3, :3].T @ Rw)
                out_R[q] = Rq
            self._tail_bones = getattr(self, "_tail_bones", set()) | {root}
        return list(need)

    def paw_low(self, TR, out_R, side):
        new = self.new
        n = len(TR)
        low = np.zeros(n)
        for q in range(n):
            W = new.sk.fk(TR[q][0], out_R[q])
            M = W @ new.ibm
            best = 1e9
            for mi, m in enumerate(new.meshes):
                idx = self.leg_verts[mi][side]
                if len(idx) == 0:
                    continue
                V = m["V"][idx]
                Ph = np.concatenate([V, np.ones((len(V), 1))], 1)
                acc = np.zeros((len(V), 3))
                for k in range(4):
                    acc += m["W"][idx, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][idx, k]], Ph)[:, :3]
                best = min(best, float(acc[:, 1].min()))
            low[q] = best
        return low

    # ------------------------------------------------------------------ write back
    def write(self, path):
        gl = self.new.gl
        g = gl.g
        blob = bytearray(gl.blob)
        sk = self.new.sk
        node_of = {i: nd for i, nd in enumerate(sk.joint_nodes)}
        for clip, out_R in self.result.items():
            a = self.new.anims[clip]
            times = self.new.times(a)
            bones = sorted({b for ch in self.chains.values() for b in ch} | getattr(self, "_tail_bones", set()))
            any_in = None
            for ch_ in a["channels"]:
                s = a["samplers"][ch_["sampler"]]
                if len(gl.acc(s["input"])) == len(times):
                    any_in = s["input"]
                    break
            tracks = []
            for b in bones:
                q = np.array([out_R[k][b] for k in range(len(times))], np.float64)
                for k in range(1, len(q)):
                    if q[k] @ q[k - 1] < 0:
                        q[k] = -q[k]
                tracks.append((b, "rotation", (q / np.linalg.norm(q, axis=1, keepdims=True)).astype(np.float32)))
            pel = sk.index.get("Pelvis")
            if pel is not None and clip in getattr(self, "result_T", {}):
                tr = np.array([self.result_T[clip][k][pel] for k in range(len(times))], np.float32)
                tracks.append((pel, "translation", tr))
            for b, path_, q in tracks:
                chan = next((c for c in a["channels"] if c["target"]["node"] == node_of[b] and c["target"]["path"] == path_), None)
                if chan is not None:
                    s = a["samplers"][chan["sampler"]]
                    acc = g["accessors"][s["output"]]
                    if acc["count"] == len(q) and len(gl.acc(s["input"])) == len(times):
                        bv = g["bufferViews"][acc["bufferView"]]
                        off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
                        blob[off:off + q.nbytes] = q.tobytes()
                        continue
                # new accessor at the end of the buffer
                while len(blob) % 4:
                    blob.append(0)
                g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": q.nbytes})
                blob += q.tobytes()
                g["accessors"].append({"bufferView": len(g["bufferViews"]) - 1, "componentType": 5126, "count": len(q), "type": "VEC4" if q.shape[1] == 4 else "VEC3"})
                out_acc = len(g["accessors"]) - 1
                if chan is not None:
                    s = a["samplers"][chan["sampler"]]
                    s["output"] = out_acc
                    s["input"] = any_in
                else:
                    a["samplers"].append({"input": any_in, "output": out_acc, "interpolation": "LINEAR"})
                    a["channels"].append({"sampler": len(a["samplers"]) - 1, "target": {"node": node_of[b], "path": path_}})
        g["buffers"][0]["byteLength"] = len(blob)
        uri = g["buffers"][0]["uri"]
        open(os.path.join(os.path.dirname(path), uri), "wb").write(bytes(blob))
        with open(path, "w") as f:
            json.dump(g, f, indent=1)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    fx = Fixer(args[0], args[1], args[2])
    fx.hoof = bool(opts.get("hoof"))
    clips = opts.get("clips")
    clips = clips.split(",") if clips else [c for c in fx.new.anims if c not in SKIP and c in fx.old.anims]
    reports = {}
    for c in clips:
        reports[c] = fx.fix_clip(c)
        print(c, reports[c])
    if opts.get("write"):
        fx.write(args[0])
        print("WROTE", args[0])
    if opts.get("report"):
        json.dump(reports, open(opts["report"], "w"), indent=1)


if __name__ == "__main__":
    main()
