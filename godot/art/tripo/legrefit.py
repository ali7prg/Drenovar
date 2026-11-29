"""Leg bones back inside the legs of a sculpted creature (numpy + scipy, edits the installed .gltf/.bin).

Build 1030 QA (paws 19-43 cm under the floor): the owner's Tripo creatures were sculpted mid-stride —
Velkor's left hind leg steps forward to x = -0.25 while its skeleton (fitted symmetric by rerig.py) puts the
paw at x = -1.0; Tenerys' hind paws stand 0.55 m wider than its hind bones. Bone heat then hangs a paw on the
nearest bones of the wrong segment (a whole paw on the thigh or the shin), and whatever a clip does with
the leg swings that paw through the floor.

For each leg chain (UpperLeg, LowerLeg, Foot, Toe) this tool:
* takes the leg's own vertices (dominant bone in the chain, the connected piece that reaches the ground);
* traces the leg's centre line in the sculpt from the paw up to the hip (height slices);
* puts knee, ankle and toe on that line with the chain's own length proportions, the hip where it was;
* turns each bone onto its new direction (the toe keeps its flat orientation), rewrites the nodes' rest
  TRS and the inverse bind matrices;
* re-weights the leg along the new chain (hat weights, 50/50 at the joints, the paw on Foot/Toe), blended
  into the old body weights over the top of the thigh so the hip and shoulder stay as skinned.

Clip channels are not touched here: gaitfix.py rebuilds the leg chains of the standing clips afterwards.

  python3 -I legrefit.py <species_runtime.gltf> [--sides=Hind_L,Hind_R,...] [--plot=out.png] [--write]
"""
import json
import os
import sys

import numpy as np
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import Gltf, Skeleton, mat_to_quat  # noqa: E402

SIDES = ["Front_L", "Front_R", "Hind_L", "Hind_R"]
MAX_EXTENSION = 0.94   # rest pose: hip->ankle at most this fraction of thigh + shin


def unit(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def rot_between(a, b):
    a, b = unit(a), unit(b)
    v = np.cross(a, b)
    c = float(np.clip(a @ b, -1, 1))
    s = np.linalg.norm(v)
    if s < 1e-9:
        return np.eye(3)
    k = v / s
    K = np.array([[0, -k[2], k[1]], [k[2], 0, -k[0]], [-k[1], k[0], 0]])
    ang = np.arctan2(s, c)
    return np.eye(3) + np.sin(ang) * K + (1 - np.cos(ang)) * K @ K


def components(P, idx, radius):
    """Connected pieces of the vertices idx (welded by distance)."""
    tree = cKDTree(P[idx])
    pairs = tree.query_pairs(radius, output_type="ndarray")
    parent = np.arange(len(idx))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    for a, b in pairs:
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[ra] = rb
    roots = np.array([find(i) for i in range(len(idx))])
    out = {}
    for i, r in enumerate(roots):
        out.setdefault(r, []).append(idx[i])
    return [np.array(v) for v in out.values()]


def chain_param(P, pts):
    best_d = np.full(len(P), 1e9)
    best_u = np.zeros(len(P))
    for k in range(len(pts) - 1):
        a, b = pts[k], pts[k + 1]
        ab = b - a
        t = np.clip(((P - a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
        d = np.linalg.norm(P - (a + np.outer(t, ab)), axis=1)
        m = d < best_d
        best_d[m] = d[m]
        best_u[m] = k + t[m]
    return best_d, best_u


class Refit:
    def __init__(self, path):
        self.path = path
        self.gl = Gltf(path)
        self.g = self.gl.g
        self.sk = Skeleton(self.gl)
        self.blob = bytearray(self.gl.blob)
        g = self.g
        skin = g["skins"][0]
        self.ibm_acc = skin["inverseBindMatrices"]
        self.ibm = self.gl.acc(self.ibm_acc).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
        self.prims = []
        for n in g["nodes"]:
            if "mesh" not in n or "skin" not in n:
                continue
            for p in g["meshes"][n["mesh"]]["primitives"]:
                a = p["attributes"]
                self.prims.append({"node": n["name"], "lod": 2 if "LOD2" in n["name"] else 1,
                                   "V": self.gl.acc(a["POSITION"]).astype(np.float64),
                                   "J": self.gl.acc(a["JOINTS_0"]).astype(np.int64),
                                   "W": self.gl.acc(a["WEIGHTS_0"]).astype(np.float64),
                                   "jacc": a["JOINTS_0"], "wacc": a["WEIGHTS_0"]})
        for p in self.prims:
            W = p["W"] / np.maximum(p["W"].sum(1, keepdims=True), 1e-9)
            p["dom"] = p["J"][np.arange(len(W)), W.argmax(1)]
        self.world = self.sk.world.copy()
        self.report = {}

    def leg_points(self, side):
        sk = self.sk
        chain = [sk.index[b + side] for b in ("UpperLeg_", "LowerLeg_", "Foot_", "Toe_")]
        pts = []
        for p in self.prims:
            idx = np.nonzero(np.isin(p["dom"], chain))[0]
            if len(idx) == 0:
                continue
            comps = components(p["V"], idx, 0.045 if p["lod"] == 1 else 0.07)
            # the piece that reaches the ground and carries most vertices
            comps.sort(key=lambda c: (-int(p["V"][c, 1].min() < 0.06), -len(c)))
            pts.append(p["V"][comps[0]])
        return chain, np.concatenate(pts)

    def fit_side(self, side):
        sk = self.sk
        chain, Q = self.leg_points(side)
        up, lo, ft, to = chain
        W0 = self.world
        hip = W0[up][:3, 3].copy()
        L = [np.linalg.norm(W0[lo][:3, 3] - W0[up][:3, 3]), np.linalg.norm(W0[ft][:3, 3] - W0[lo][:3, 3]),
             np.linalg.norm(W0[to][:3, 3] - W0[ft][:3, 3])]
        h_toe = float(W0[to][1, 3])
        # the paw: lowest piece of the leg
        sole = Q[Q[:, 1] < Q[:, 1].min() + 0.05]
        # centre line by height slices, paw to hip
        ys = np.arange(h_toe, hip[1] - 0.12, 0.04)
        line = []
        for y in ys:
            sl = Q[np.abs(Q[:, 1] - y) < 0.05]
            if len(sl) < 6:
                continue
            c = sl.mean(0)
            c[1] = y
            line.append(c)
        line = np.array(line)
        # smooth (3-tap) and join the hip
        if len(line) > 3:
            sm = line.copy()
            sm[1:-1] = (line[:-2] + 2 * line[1:-1] + line[2:]) / 4
            line = sm
        # the toe joint stands over the sole's centre at its old height
        toe = np.array([sole[:, 0].mean(), h_toe, sole[:, 2].mean()])
        poly = np.vstack([toe, line[1:], hip])
        seg = np.linalg.norm(np.diff(poly, axis=0), axis=1)
        arc = np.concatenate([[0], np.cumsum(seg)])
        total = arc[-1]
        frac = np.cumsum([L[2], L[1]]) / sum(L)   # from the toe: ankle, knee

        def at(s):
            return np.array([np.interp(s, arc, poly[:, k]) for k in range(3)])
        ankle = at(frac[0] * total)
        knee = at(frac[1] * total)
        # a leg needs a bend to stand and step: when the traced line is nearly straight, move the knee out
        # of line (stifle forward on a hind leg, elbow back on a front leg) until hip->ankle is at most
        # MAX_EXTENSION of the two bones
        chord = ankle - hip
        cl = np.linalg.norm(chord)
        if np.linalg.norm(knee - hip) + np.linalg.norm(ankle - knee) < cl / MAX_EXTENSION:
            tpar = float(np.clip((knee - hip) @ chord / (cl * cl), 0.3, 0.7))
            fwd = np.array([1.0, 0.0, 0.0]) if "Hind" in side else np.array([-1.0, 0.0, 0.0])
            nrm = unit(fwd - chord * (fwd @ chord) / (cl * cl))
            base = hip + chord * tpar
            lo_h, hi_h = 0.0, cl
            for _ in range(40):
                h = (lo_h + hi_h) / 2
                k_ = base + nrm * h
                if np.linalg.norm(k_ - hip) + np.linalg.norm(ankle - k_) < cl / MAX_EXTENSION:
                    lo_h = h
                else:
                    hi_h = h
            knee = base + nrm * hi_h
        joints = {up: hip, lo: knee, ft: ankle, to: toe}
        self.report[side] = {"old": {sk.names[b]: W0[b][:3, 3].round(3).tolist() for b in chain},
                             "new": {sk.names[b]: joints[b].round(3).tolist() for b in chain},
                             "sole": sole.mean(0).round(3).tolist(), "leg_vertices": int(len(Q)),
                             "chain_m_old": round(sum(L), 3), "chain_m_new": round(float(sum(np.linalg.norm(joints[a] - joints[b]) for a, b in ((up, lo), (lo, ft), (ft, to)))), 3)}
        # new world matrices: each bone turned onto its new direction, the toe keeps its orientation
        Wn = {}
        for b, child in ((up, lo), (lo, ft), (ft, to)):
            R = rot_between(W0[child][:3, 3] - W0[b][:3, 3], joints[child] - joints[b]) @ W0[b][:3, :3]
            M = np.eye(4)
            M[:3, :3] = R
            M[:3, 3] = joints[b]
            Wn[b] = M
        M = np.eye(4)
        M[:3, :3] = W0[to][:3, :3]
        M[:3, 3] = toe
        Wn[to] = M
        return chain, Wn, joints

    def apply(self, sides):
        sk = self.sk
        g = self.g
        new_world = self.world.copy()
        fits = {}
        for side in sides:
            chain, Wn, joints = self.fit_side(side)
            fits[side] = (chain, joints)
            for b, M in Wn.items():
                new_world[b] = M
        # descendants that are not refitted (none inside a chain) keep their local transforms: recompute
        # their world from the new parents for the weights below
        order = sk.order
        locals_ = {}
        for i in order:
            p = sk.parent[i]
            if p < 0:
                continue
            refit = any(i in fits[s][0] for s in fits)
            if refit:
                locals_[i] = np.linalg.inv(new_world[p]) @ new_world[i]
        # node rest TRS of the refitted bones
        for i, Lm in locals_.items():
            node = g["nodes"][sk.joint_nodes[i]]
            node["translation"] = Lm[:3, 3].tolist()
            node["rotation"] = mat_to_quat(Lm[:3, :3]).tolist()
        # inverse bind matrices
        ibm = self.ibm.copy()
        for i in locals_:
            ibm[i] = np.linalg.inv(new_world[i])
        self.new_ibm = ibm
        self.new_world = new_world
        # weights
        for p in self.prims:
            Wfull = np.zeros((len(p["V"]), len(sk.names)))
            for k in range(4):
                np.add.at(Wfull, (np.arange(len(p["V"])), p["J"][:, k]), p["W"][:, k])
            Wfull /= np.maximum(Wfull.sum(1, keepdims=True), 1e-9)
            for side, (chain, joints) in fits.items():
                up, lo, ft, to = chain
                idx = np.nonzero(np.isin(p["dom"], chain))[0]
                if len(idx) == 0:
                    continue
                tip = joints[to] + new_world[to][:3, :3] @ (sk.world[to][:3, :3].T @ np.array([0.0, 0.0, 0.0]))
                # the paw reaches past the toe joint: extend the chain along the sole's forward direction
                fwd = np.array([1.0, 0.0, 0.0]) * (0.18 if "Front" in side else 0.15)
                pts = [joints[up], joints[lo], joints[ft], joints[to], joints[to] + fwd + np.array([0, -joints[to][1] * 0.6, 0])]
                V = p["V"][idx]
                d, u = chain_param(V, pts)
                n = 4
                j = np.clip(np.floor(u).astype(int), 0, n - 1)
                t = np.where(np.floor(u) >= n, 1.0, u - j)
                delta = 0.22
                Wn = np.zeros((len(idx), len(sk.names)))
                bones = [up, lo, ft, to]
                for r in range(len(idx)):
                    jj, tt = j[r], t[r]
                    if tt < delta and jj > 0:
                        w = 0.5 + tt / (2 * delta)
                        Wn[r, bones[jj]] += w
                        Wn[r, bones[jj - 1]] += 1 - w
                    elif tt > 1 - delta and jj < n - 1:
                        w = 0.5 + (1 - tt) / (2 * delta)
                        Wn[r, bones[jj]] += w
                        Wn[r, bones[jj + 1]] += 1 - w
                    else:
                        Wn[r, bones[jj]] = 1.0
                # top of the thigh: keep the body's own weights, fading into the chain
                s = np.clip((u - 0.25) / 0.5, 0, 1)
                s = s * s * (3 - 2 * s)
                Wfull[idx] = Wfull[idx] * (1 - s[:, None]) + Wn * s[:, None]
            # back to four influences
            top = np.argsort(-Wfull, axis=1)[:, :4]
            w4 = np.take_along_axis(Wfull, top, 1)
            w4 /= np.maximum(w4.sum(1, keepdims=True), 1e-9)
            p["J_new"] = top
            p["W_new"] = w4

    def write(self):
        g = self.g
        blob = self.blob
        gl = self.gl

        def put(acc_i, arr):
            a = g["accessors"][acc_i]
            bv = g["bufferViews"][a["bufferView"]]
            off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
            ct = a["componentType"]
            dt = {5126: np.float32, 5123: np.uint16, 5121: np.uint8}[ct]
            if dt != np.float32 and a.get("normalized"):
                arr = np.round(arr * np.iinfo(dt).max)
            data = np.ascontiguousarray(arr.astype(dt))
            stride = bv.get("byteStride", 0)
            if stride and stride != data.shape[1] * data.itemsize:
                raise SystemExit("interleaved accessor not supported")
            blob[off:off + data.nbytes] = data.tobytes()
        for p in self.prims:
            put(p["jacc"], p["J_new"])
            put(p["wacc"], p["W_new"])
        put(self.ibm_acc, self.new_ibm.transpose(0, 2, 1).reshape(-1, 16))
        uri = g["buffers"][0]["uri"]
        open(os.path.join(os.path.dirname(self.path), uri), "wb").write(bytes(blob))
        with open(self.path, "w") as f:
            json.dump(g, f, indent=1)


def plot(rf, out):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    sk = rf.sk
    p = [q for q in rf.prims if q["lod"] == 2][0]
    V = p["V"]
    J = rf.new_world[:, :3, 3]
    cols = {"Hind_L": "r", "Hind_R": "m", "Front_L": "g", "Front_R": "c"}
    fig, axs = plt.subplots(1, 3, figsize=(21, 6))
    dom = p["J_new"][:, 0]
    for c, (a, b) in enumerate([(0, 2), (0, 1), (2, 1)]):
        ax = axs[c]
        ax.scatter(V[:, a], V[:, b], s=0.3, c="#bbb")
        for side, col in cols.items():
            m = np.array([side in sk.names[d] for d in dom])
            ax.scatter(V[m, a], V[m, b], s=0.6, c=col)
        for i, pa in enumerate(sk.parent):
            if pa >= 0 and sk.names[i] != "Pelvis":
                ax.plot([J[pa][a], J[i][a]], [J[pa][b], J[i][b]], "k-", lw=1.5)
        ax.set_aspect("equal")
    plt.tight_layout()
    plt.savefig(out, dpi=60)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    rf = Refit(args[0])
    sides = opts.get("sides", ",".join(SIDES)).split(",")
    rf.apply(sides)
    print(json.dumps(rf.report, indent=1))
    if opts.get("plot"):
        plot(rf, opts["plot"])
    if opts.get("write"):
        rf.write()
        print("WROTE", args[0])


if __name__ == "__main__":
    main()
