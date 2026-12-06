"""Fight clips authored on the installed runtime skeleton of a creature (numpy only).

The creatures-v2 clips were keyed on a source rig whose rest rotations are identity (angles read in the creature
frame: +X nose, +Y up, +Z right) and then retargeted onto the Tripo-fitted skeleton. Neither the source rigs' build
(Blender 5.3, the full sculpt) nor the Tripo FBX of the owner are part of the repository, so the fight clips are
authored here directly on the runtime skeleton with the same conventions:

* a pose is a set of *virtual* local rotations in the creature frame (pitch about +Z lifts the nose, yaw about +Y
  turns it left, roll about +X lowers the right side), accumulated down the hierarchy; a bone's world rotation is
  its virtual world rotation times its world rotation in the base pose (the species' idle, frame 0), so an empty
  pose is exactly that idle frame and a clip that ends on an empty pose blends cleanly into the idle;
* legs are solved by IK on the posed girdle: the paw joint (Toe) at a point, the paw's attitude, the metatarsus'
  attitude; the knee keeps the side it bends to in the base pose; out of reach, the metatarsus tilts about the
  planted paw joint (the heel rises) so a planted paw never moves;
* clips are baked per frame (30 fps, one key per frame, LINEAR), skinned on both LOD meshes for ground contact.

`write()` puts baked clips into the runtime glTF: the animation part of the .bin (always after the mesh, skin and
image data) is rebuilt, everything before it stays byte for byte; clips that are not replaced are copied unchanged.
"""
import copy
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TRIPO = os.path.dirname(HERE)
CV2 = os.path.join(os.path.dirname(TRIPO), "creatures-v2")
for _p in (TRIPO, CV2):
    if _p not in sys.path:
        sys.path.append(_p)

from gltfio import mat_to_quat  # noqa: E402
from gaitcheck import Rig  # noqa: E402
from qmath import q_mul, q_conj, q_rotate, q_axis, q_euler, q_between, q_slerp, q_normalize  # noqa: E402,F401
from anim import keyed  # noqa: E402
from rig import two_bone_ik  # noqa: E402  (creatures-v2 rig: soft two-bone IK)

FPS = 30.0
ROOTS = ("MotionRoot", "Pelvis", "Base")     # translation keyed in every clip, as the shipped clips do
I4 = np.array([0.0, 0.0, 0.0, 1.0])
LEGS = (("Front", "L"), ("Front", "R"), ("Hind", "L"), ("Hind", "R"))
Z = np.array([0.0, 0.0, 1.0])


def qz(a):
    """Pitch about the creature's side axis (+ lifts the nose / the front end of a bone)."""
    return q_axis((0, 0, 1), a)


def qy(a):
    return q_axis((0, 1, 0), a)


def qx(a):
    return q_axis((1, 0, 0), a)


def unit(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def ease(x):
    x = float(np.clip(x, 0.0, 1.0))
    return x * x * (3 - 2 * x)


def ss(a, b, x):
    return ease((x - a) / (b - a))


def bump(a, m, b, x):
    """0 at a, 1 at m, 0 at b (smooth both sides)."""
    if x <= a or x >= b:
        return 0.0
    return ease((x - a) / (m - a)) if x < m else 1.0 - ease((x - m) / (b - m))


class Keys:
    """Hermite key tracks per parameter: {name: [(frame, value[, 'hold']), ...]} -> fr -> {name: value}."""

    def __init__(self, table=None):
        self.tracks = {}
        for k, v in (table or {}).items():
            self.tracks[k] = keyed(v)

    def __call__(self, fr):
        return {k: float(t(fr)[0]) for k, t in self.tracks.items()}


def damped(drive, frames, k=120.0, c=14.0, x0=None, sub=4):
    """Damped spring following drive(fr) (any shape of array): returns [frames+1] responses."""
    dt = 1.0 / FPS / sub
    x = np.array(drive(0), float) if x0 is None else np.array(x0, float)
    v = np.zeros_like(x)
    out = [x.copy()]
    for fr in range(1, frames + 1):
        for s in range(sub):
            t = fr - 1 + (s + 1) / sub
            tgt = np.array(drive(t), float)
            a = k * (tgt - x) - c * v
            v = v + a * dt
            x = x + v * dt
        out.append(x.copy())
    return np.array(out)


class Body:
    """The runtime rig of one species with its base pose (idle frame 0) and IK legs."""

    def __init__(self, gltf, manifest=None, base=("idle", 0.0)):
        self.path = gltf
        self.rig = Rig(gltf)
        self.sk = sk = self.rig.sk
        self.man = json.load(open(manifest)) if manifest else None
        self.names = sk.names
        self.ix = sk.index
        self.par = sk.parent
        self.J = len(sk.names)
        T0, R0 = self.rig.local(self.rig.anims[base[0]], base[1])
        self.T0, self.R0 = T0.copy(), R0.copy()
        W0 = sk.fk(T0, R0)
        self.P0 = W0[:, :3, 3].copy()
        self.B = np.array([mat_to_quat(W0[i][:3, :3]) for i in range(self.J)])
        self.base_q = [mat_to_quat(sk.base[i][:3, :3]) for i in range(self.J)]
        self.base_p = [sk.base[i][:3, 3].copy() for i in range(self.J)]
        self.legs = {}
        for kind, side in LEGS:
            g = ("Shoulder_" if kind == "Front" else "Hip_") + side
            ch = [g, f"UpperLeg_{kind}_{side}", f"LowerLeg_{kind}_{side}", f"Foot_{kind}_{side}", f"Toe_{kind}_{side}"]
            if not all(n in self.ix for n in ch):
                continue
            gi, U, L, F, T = [self.ix[n] for n in ch]
            l1 = np.linalg.norm(self.P0[L] - self.P0[U])
            l2 = np.linalg.norm(self.P0[F] - self.P0[L])
            l3 = np.linalg.norm(self.P0[T] - self.P0[F])
            line = unit(self.P0[F] - self.P0[U])
            k = self.P0[L] - self.P0[U]
            k0 = unit(k - line * (k @ line))
            self.legs[(kind, side)] = {"idx": (gi, U, L, F, T), "len": (l1, l2, l3), "k0": k0,
                                       "toe0": self.P0[T].copy(), "side": -1.0 if side == "L" else 1.0}
        self.kids = [[c for c in range(self.J) if self.par[c] == i] for i in range(self.J)]
        self.frozen, self.frozen_t = set(), set()
        self.ik_err = {}
        self.ik_frames = {}
        self.cur_frame = 0
        self.tilt_plan = None     # {leg: [deg per frame]}: least heel tilt (quad.build eases the heel up and down)
        self.tilt_log = {}        # (leg, frame) -> heel tilt the paw needed (deg)
        self.knee_prev = {}
        self.aim_prev = {}

    def set_budget(self, tracks):
        """tracks: the (bone, "rotation" | "translation") channels the clips may key. Godot gives every clip of a
        model the union of the tracks of all its clips, so a track no shipped clip keyed would be evaluated in
        every clip (the idle and the walk too). A bone without a rotation track keeps its base local rotation and
        hands its virtual rotation down to its children (their world attitude is kept, only the pivot moves); an
        offset on a bone without a translation track is dropped."""
        self.frozen = {n for n in self.names if (n, "rotation") not in tracks}
        self.frozen_t = {n for n in self.names if (n, "translation") not in tracks and n not in ROOTS}

    def _fold(self, rot, off):
        if not self.frozen:
            return rot, off
        rot = dict(rot)
        for i in self.sk.order:
            n = self.names[i]
            if n in self.frozen and n in rot:
                q = rot.pop(n)
                for c in self.kids[i]:
                    cn = self.names[c]
                    rot[cn] = q_mul(q, rot.get(cn, I4))
        return rot, {k: v for k, v in off.items() if k not in self.frozen_t}

    # ------------------------------------------------------------------ pose
    def toe0(self, key):
        return self.legs[key]["toe0"].copy()

    def solve(self, rot=None, off=None, legs=None, world=None):
        """rot {bone: virtual quat}, off {bone: model-axis offset of the joint (m)}, legs {(kind, side): spec},
        world {bone: world quat}. Leg spec: toe (world point of the Toe joint), paw (world rotation applied to
        the paw's base attitude), meta (world rotation applied to the metatarsus' base attitude), pole (world
        direction the knee bends to, default: as in the base pose, carried by the girdle).
        Returns local T (J,3), local R (J,4), world P (J,3), world Q (J,4)."""
        rot, off = self._fold(rot or {}, off or {})
        legs = legs or {}
        world = world or {}
        assert not (set(world) & self.frozen), set(world) & self.frozen
        J = self.J
        P = np.zeros((J, 3))
        Q = np.zeros((J, 4))
        V = np.zeros((J, 4))
        Tl = np.zeros((J, 3))
        Rl = np.zeros((J, 4))
        ik_u = {}
        for key, spec in legs.items():
            if spec is not None and key in self.legs:
                ik_u[self.legs[key]["idx"][1]] = key
        done = set()
        for i in self.sk.order:
            if i in done:
                continue
            p = self.par[i]
            if p < 0:
                Qp, Pp, Vp = self.base_q[i], self.base_p[i], I4
            else:
                Qp, Pp, Vp = Q[p], P[p], V[p]
            n = self.names[i]
            if i in ik_u:
                self._leg(ik_u[i], legs[ik_u[i]], P, Q, V, Tl, Rl)
                done.update(self.legs[ik_u[i]]["idx"][1:])
                continue
            P[i] = Pp + q_rotate(Qp, self.T0[i]) + (np.asarray(off[n], float) if n in off else 0.0)
            if n in world:
                Q[i] = q_normalize(np.asarray(world[n], float))
                V[i] = q_mul(Q[i], q_conj(self.B[i]))
            else:
                V[i] = q_normalize(q_mul(Vp, rot.get(n, I4)))
                Q[i] = q_normalize(q_mul(V[i], self.B[i]))
            Rl[i] = q_normalize(q_mul(q_conj(Qp), Q[i]))
            Tl[i] = q_rotate(q_conj(Qp), P[i] - Pp)
        return Tl, Rl, P, Q

    def _leg(self, key, spec, P, Q, V, Tl, Rl):
        L_ = self.legs[key]
        g, U, L, F, T = L_["idx"]
        l1, l2, l3 = L_["len"]
        A = P[g] + q_rotate(Q[g], self.T0[U])
        toe = np.asarray(spec["toe"], float)
        paw_q = q_normalize(q_mul(spec.get("paw", I4), self.B[T]))
        m = q_rotate(spec.get("meta", I4), unit(self.P0[T] - self.P0[F]))
        # keep the Toe joint exactly where it is asked for: near the end of its reach the metatarsus turns toward
        # the hip (the heel rises). The hip -> ankle distance is eased in softly (unchanged below 88 % of the reach,
        # approaching 97 %), so the heel starts to lift before the leg locks and never jumps between two frames.
        lo_d, hi_d = (l1 + l2) * 0.88, (l1 + l2) * 0.97
        C = toe - m * l3
        d0 = float(np.linalg.norm(C - A))
        u = unit(toe - A)
        full = float(np.degrees(np.arccos(np.clip(np.dot(m, u), -1.0, 1.0))))
        need = 0.0
        if d0 > lo_d:
            dt = lo_d + (hi_d - lo_d) * np.tanh((d0 - lo_d) / (hi_d - lo_d))
            lo_, hi_ = 0.0, 1.0
            for _ in range(30):
                t = 0.5 * (lo_ + hi_)
                mt = unit(m * (1 - t) + u * t)
                if np.linalg.norm(toe - mt * l3 - A) > dt:
                    lo_ = t
                else:
                    hi_ = t
            need = float(np.degrees(np.arccos(np.clip(np.dot(m, unit(m * (1 - hi_) + u * hi_)), -1.0, 1.0))))
        self.tilt_log[(key, self.cur_frame)] = need
        plan = self.tilt_plan.get(key) if self.tilt_plan else None
        ang = max(need, float(plan[self.cur_frame]) if plan is not None and self.cur_frame < len(plan) else 0.0)
        if ang > 1e-3 and full > 1e-3:
            # turn the metatarsus toward the hip by `ang` (a heel raised more than needed only bends the leg more)
            ax = np.cross(m, u)
            if np.linalg.norm(ax) > 1e-9:
                m = unit(q_rotate(q_axis(unit(ax), np.radians(min(ang, full))), m))
            C = toe - m * l3
        pole_dir = spec.get("pole")
        if pole_dir is None:
            pole_dir = q_rotate(V[g], L_["k0"])
        # the knee keeps bending the way it bent a frame ago where the asked side is ill-defined (a pole nearly
        # along the hip -> ankle line flips the knee across between two frames)
        dn = unit(C - A)
        pd = np.asarray(pole_dir, float) - dn * float(np.dot(pole_dir, dn))
        prev = self.knee_prev.get(key)
        if prev is not None:
            pp = prev - dn * float(np.dot(prev, dn))
            if np.linalg.norm(pp) > 1e-6:
                m = float(np.linalg.norm(pd))
                w = 1.0 - min(1.0, max(0.0, (m - 0.35) / 0.4))
                pd = unit(pd) * (1.0 - w) + unit(pp) * w if m > 1e-6 else unit(pp)
        if np.linalg.norm(pd) < 1e-6:
            pd = np.asarray(pole_dir, float)
        Bk, Cr, _ = two_bone_ik(A, l1, l2, C, A + unit(pd) * l1)
        kk = Bk - A - dn * float(np.dot(Bk - A, dn))
        if np.linalg.norm(kk) > 1e-6:
            self.knee_prev[key] = unit(kk)

        prev = self.aim_prev.get(key)

        def aim(Qparent, child_local_rot, child_off, want, k):
            """The least turn from the bone's orientation carried by its parent; where that turn nears a half
            circle (an extreme fold) its axis is ill-defined, so the bone turns from where it was a frame ago."""
            Cq = q_mul(Qparent, child_local_rot)
            d = q_rotate(Cq, child_off)
            q1 = q_normalize(q_mul(q_between(d, want), Cq))
            if prev is None:
                return q1
            c = float(np.dot(unit(d), unit(want)))
            w = min(1.0, max(0.0, (-c - 0.2) / 0.5))       # 0 below ~100 deg, 1 beyond ~135 deg
            if w <= 0.0:
                return q1
            qp = prev[k]
            q2 = q_normalize(q_mul(q_between(q_rotate(qp, child_off), want), qp))
            return q_normalize(q_slerp(q1, q2, w))
        QU = aim(Q[g], self.R0[U], self.T0[L], Bk - A, 0)
        QL = aim(QU, self.R0[L], self.T0[F], Cr - Bk, 1)
        QF = aim(QL, self.R0[F], self.T0[T], toe - Cr, 2)
        self.aim_prev[key] = (QU, QL, QF)
        PT = Cr + q_rotate(QF, self.T0[T])
        e = float(np.linalg.norm(PT - toe))
        if not spec.get("swing"):          # planted paws only: a swinging paw may fall short of its path
            self.ik_err[key] = max(self.ik_err.get(key, 0.0), e)
            if e > 0.005:
                self.ik_frames.setdefault(key, []).append((self.cur_frame, round(e, 3)))
        for i, Pi, Qi, Qpar, Ppar in ((U, A, QU, Q[g], P[g]), (L, Bk, QL, QU, A), (F, Cr, QF, QL, Bk),
                                      (T, PT, paw_q, QF, Cr)):
            P[i] = Pi
            Q[i] = Qi
            V[i] = q_mul(Qi, q_conj(self.B[i]))
            Rl[i] = q_normalize(q_mul(q_conj(Qpar), Qi))
            Tl[i] = q_rotate(q_conj(Qpar), Pi - Ppar)

    # ------------------------------------------------------------------ bake / skin
    def bake(self, frames, pose_fn):
        T, R, P, Q = [], [], [], []
        self.ik_err = {}
        self.ik_frames = {}
        self.knee_prev = {}
        self.aim_prev = {}
        for fr in range(frames + 1):
            self.cur_frame = fr
            t, r, p, q = self.solve(**pose_fn(fr))
            T.append(t)
            R.append(r)
            P.append(p)
            Q.append(q)
        R = np.array(R)
        for k in range(1, len(R)):
            flip = np.einsum("ij,ij->i", R[k], R[k - 1]) < 0
            R[k][flip] *= -1
        return {"T": np.array(T), "R": R, "P": np.array(P), "Q": np.array(Q), "frames": frames, "ik_err": dict(self.ik_err), "ik_frames": dict(self.ik_frames)}

    def world(self, T, R):
        return self.sk.fk(T, R)

    def skin(self, T, R):
        """Skinned vertices of every mesh (list of arrays) for a local pose."""
        return self.rig.skin(self.sk.fk(T, R))

    def low(self, T, R, bones=None, exclude=None):
        """Lowest skinned point (y) over both LODs, optionally only of vertices whose dominant bone is in bones."""
        out = 1e9
        Ps = self.skin(T, R)
        for m, Pm in zip(self.rig.meshes, Ps):
            sel = np.ones(len(Pm), bool)
            if bones is not None:
                sel &= np.isin(m["dom"], [self.ix[b] for b in bones if b in self.ix])
            if exclude is not None:
                sel &= ~np.isin(m["dom"], [self.ix[b] for b in exclude if b in self.ix])
            if sel.any():
                out = min(out, float(Pm[sel, 1].min()))
        return out

    def lift_root(self, T, dy):
        """Raises the whole model by dy (MotionRoot translation, model axes)."""
        r = self.ix["MotionRoot"]
        T = T.copy()
        T[r] = T[r] + q_rotate(q_conj(self.base_q[r]), np.array([0.0, dy, 0.0]))
        return T


# ---------------------------------------------------------------------- glTF writing
def _anim_split(g):
    acc = set()
    for a in g["animations"]:
        for s in a["samplers"]:
            acc.add(s["input"])
            acc.add(s["output"])
    k = min(acc)
    assert acc == set(range(k, len(g["accessors"]))), "animation accessors are not the tail of the accessor list"
    views = {g["accessors"][i]["bufferView"] for i in acc}
    kv = min(views)
    assert views == set(range(kv, len(g["bufferViews"]))), "animation views are not the tail of the view list"
    end = max(v.get("byteOffset", 0) + v["byteLength"] for v in g["bufferViews"][:kv])
    return k, kv, end


def write(body, clips, out_gltf):
    """clips: {short name: baked dict (T, R arrays [N+1, J, ...])}. Writes <out_gltf> and its .bin (the .bin name
    of the source). Returns {short: channel count}."""
    gl = body.rig.gl
    g = copy.deepcopy(gl.g)
    k, kv, end = _anim_split(g)
    g["accessors"] = g["accessors"][:k]
    g["bufferViews"] = g["bufferViews"][:kv]
    blob = bytearray(gl.blob[:end])
    inputs = {}

    def put(arr, typ, minmax=False):
        nonlocal blob
        arr = np.ascontiguousarray(arr, np.float32)
        while len(blob) % 4:
            blob.append(0)
        g["bufferViews"].append({"buffer": 0, "byteOffset": len(blob), "byteLength": arr.nbytes})
        blob += arr.tobytes()
        acc = {"bufferView": len(g["bufferViews"]) - 1, "componentType": 5126, "count": int(arr.shape[0]), "type": typ}
        if minmax:
            a2 = arr.reshape(arr.shape[0], -1)
            acc["min"] = [float(x) for x in a2.min(0)]
            acc["max"] = [float(x) for x in a2.max(0)]
        g["accessors"].append(acc)
        return len(g["accessors"]) - 1

    def put_input(times):
        key = np.asarray(times, np.float32).tobytes()
        if key not in inputs:
            inputs[key] = put(np.asarray(times, np.float32), "SCALAR", True)
        return inputs[key]

    sk = body.sk
    counts = {}
    old_anims = gl.g["animations"]
    for ai, a in enumerate(g["animations"]):
        short = a["name"].split("__", 1)[-1]
        old = old_anims[ai]
        if short not in clips:
            samplers, channels = [], []
            for ch in old["channels"]:
                s = old["samplers"][ch["sampler"]]
                ti = put_input(gl.acc(s["input"]))
                out = gl.acc(s["output"])
                oi = put(out, "VEC4" if out.shape[1] == 4 else "VEC3")
                samplers.append({"input": ti, "output": oi, "interpolation": s.get("interpolation", "LINEAR")})
                channels.append({"sampler": len(samplers) - 1, "target": dict(ch["target"])})
            a["samplers"], a["channels"] = samplers, channels
            continue
        c = clips[short]
        N = c["frames"]
        ti = put_input(np.arange(N + 1, dtype=np.float32) / FPS)
        samplers, channels = [], []
        for j in range(body.J):
            node = sk.joint_nodes[j]
            r = c["R"][:, j, :].astype(np.float64)
            r = r / np.linalg.norm(r, axis=1, keepdims=True)
            dev = np.max(2 * np.degrees(np.arccos(np.clip(np.abs(r @ sk.r[j]), 0, 1))))
            if dev > 0.01:
                assert sk.names[j] not in body.frozen, (short, sk.names[j], "rotation outside the track budget", dev)
                samplers.append({"input": ti, "output": put(r, "VEC4"), "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": node, "path": "rotation"}})
            t = c["T"][:, j, :]
            tdev = np.max(np.abs(t - sk.t[j]))
            if tdev > 1e-5 or sk.names[j] in ROOTS:
                assert sk.names[j] not in body.frozen_t, (short, sk.names[j], "translation outside the track budget", tdev)
                samplers.append({"input": ti, "output": put(t, "VEC3"), "interpolation": "LINEAR"})
                channels.append({"sampler": len(samplers) - 1, "target": {"node": node, "path": "translation"}})
        a["samplers"], a["channels"] = samplers, channels
        counts[short] = len(channels)
    while len(blob) % 4:
        blob.append(0)
    uri = g["buffers"][0]["uri"]
    g["buffers"][0]["byteLength"] = len(blob)
    out_dir = os.path.dirname(os.path.abspath(out_gltf))
    open(os.path.join(out_dir, uri), "wb").write(bytes(blob))
    with open(out_gltf, "w") as f:
        json.dump(g, f, indent=1, ensure_ascii=False)
    return counts
