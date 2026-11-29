"""Ground contact of a creature's locomotion clips, measured on the skinned meshes (numpy only).

Poses every key frame of a clip, skins both LOD meshes (linear blend, as Godot does) and reports, per
leg, the lowest point of that leg's surface (the sole, hoof, claws or root tips) and how far the sole
slides along the ground while it carries weight. Model space at scale 1, floor y = 0; the clips are
in place, so a planted foot must travel backwards at the clip's own speed (manifest speed_mps): the
slide is measured against that conveyor, i.e. in the world frame of a creature walking at that speed.

  python3 -I gaitcheck.py <species_runtime.gltf> <clip_manifest.json> [clip ...] [--json out.json] [--frames]

A vertex belongs to a leg when the bone carrying most of its weight is one of that leg's bones; the
whole-model low point is reported with the bone that carries it, so a dip can be pinned to a part.
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import Gltf, Skeleton, quat_to_mat  # noqa: E402

LEG_KEYS = {
    "front_l": ("Front_L", "Shoulder_L"), "front_r": ("Front_R", "Shoulder_R"),
    "hind_l": ("Hind_L", "Hip_L"), "hind_r": ("Hind_R", "Hip_R"),
}


def leg_of(name):
    for leg, keys in LEG_KEYS.items():
        if any(name.endswith(k) or ("_" + k) in name for k in keys):
            return leg
    if name.startswith("Root_") and name[5:].split("_")[0] in ("FL", "FR", "BL", "BR", "L", "R", "B", "F"):
        return "root_" + name[5:].split("_")[0].lower()
    return None


class Rig:
    def __init__(self, path):
        self.gl = gl = Gltf(path)
        self.g = g = gl.g
        self.sk = sk = Skeleton(gl)
        skin = g["skins"][0]
        self.ibm = gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
        self.meshes = []
        for n in g["nodes"]:
            if "mesh" not in n or "skin" not in n:
                continue
            V, J, W = [], [], []
            for p in g["meshes"][n["mesh"]]["primitives"]:
                a = p["attributes"]
                V.append(gl.acc(a["POSITION"]).astype(np.float64))
                J.append(gl.acc(a["JOINTS_0"]).astype(np.int64))
                W.append(gl.acc(a["WEIGHTS_0"]).astype(np.float64))
            V, J, W = np.concatenate(V), np.concatenate(J), np.concatenate(W)
            W = W / np.maximum(W.sum(1, keepdims=True), 1e-9)
            dom = J[np.arange(len(V)), W.argmax(1)]
            lod = 2 if "LOD2" in n["name"] else 1
            self.meshes.append({"name": n["name"], "lod": lod, "V": V, "J": J, "W": W, "dom": dom})
        self.anims = {a["name"].split("__", 1)[-1]: a for a in g.get("animations", [])}
        self.legs = {}
        for i, name in enumerate(sk.names):
            leg = leg_of(name)
            if leg:
                self.legs.setdefault(leg, []).append(i)

    def times(self, a):
        return np.unique(np.concatenate([self.gl.acc(s["input"]) for s in a["samplers"]]))

    def local(self, a, t):
        sk = self.sk
        T = sk.t.copy()
        R = sk.r.copy()
        for ch in a["channels"]:
            node = ch["target"]["node"]
            if node not in sk.joint_nodes:
                continue
            i = sk.joint_nodes.index(node)
            s = a["samplers"][ch["sampler"]]
            times = self.gl.acc(s["input"])
            vals = self.gl.acc(s["output"]).astype(np.float64)
            k = min(max(int(np.searchsorted(times, t - 1e-7)), 1), len(times) - 1)
            u = float(np.clip((t - times[k - 1]) / max(times[k] - times[k - 1], 1e-9), 0, 1))
            if ch["target"]["path"] == "translation":
                T[i] = vals[k - 1] * (1 - u) + vals[k] * u
            elif ch["target"]["path"] == "rotation":
                q0, q1 = vals[k - 1], vals[k]
                if q0 @ q1 < 0:
                    q1 = -q1
                q = q0 * (1 - u) + q1 * u
                R[i] = q / np.linalg.norm(q)
        return T, R

    def skin(self, W):
        M = W @ self.ibm
        out = []
        for m in self.meshes:
            Ph = np.concatenate([m["V"], np.ones((len(m["V"]), 1))], 1)
            acc = np.zeros((len(Ph), 3))
            for k in range(4):
                acc += m["W"][:, k:k + 1] * np.einsum("nij,nj->ni", M[m["J"][:, k]], Ph)[:, :3]
            out.append(acc)
        return out


def leg_vertex_sets(rig):
    """Per mesh and leg: the vertices whose dominant bone is one of that leg's bones."""
    sets = []
    for m in rig.meshes:
        d = {}
        for leg, bones in rig.legs.items():
            d[leg] = np.nonzero(np.isin(m["dom"], bones))[0]
        sets.append(d)
    return sets


def measure(rig, clip, speed=0.0, contact_h=0.03):
    a = rig.anims[clip]
    times = rig.times(a)
    sets = leg_vertex_sets(rig)
    rows = []
    for t in times:
        T, R = rig.local(a, t)
        W = rig.sk.fk(T, R)
        P = rig.skin(W)
        row = {"t": float(t), "lod": {}}
        for mi, m in enumerate(rig.meshes):
            Q = P[mi]
            k = int(np.argmin(Q[:, 1]))
            lod = row["lod"].setdefault(m["lod"], {"min": 1e9, "bone": "", "legs": {}})
            if Q[k, 1] < lod["min"]:
                lod["min"] = float(Q[k, 1])
                lod["bone"] = rig.sk.names[m["dom"][k]]
            for leg, idx in sets[mi].items():
                if len(idx) == 0:
                    continue
                y = Q[idx, 1]
                j = int(np.argmin(y))
                cur = lod["legs"].get(leg)
                if cur is None or y[j] < cur["y"]:
                    lod["legs"][leg] = {"y": float(y[j]), "x": float(Q[idx[j], 0]), "z": float(Q[idx[j], 2]),
                                        "bone": rig.sk.names[m["dom"][idx[j]]], "vid": int(idx[j]), "mesh": mi}
        rows.append(row)
    # slide during stance: frames where the leg's low point is within contact_h of the floor (and of its
    # own lowest), the same sole vertex followed in the world frame (x + speed * t)
    out = {"clip": clip, "frames": len(rows), "lod": {}}
    for lod in sorted({m["lod"] for m in rig.meshes}):
        mins = [r["lod"][lod]["min"] for r in rows]
        k = int(np.argmin(mins))
        res = {"min": min(mins), "max": max(mins), "min_bone": rows[k]["lod"][lod]["bone"], "min_t": rows[k]["t"], "legs": {}}
        for leg in rig.legs:
            ys = [r["lod"][lod]["legs"].get(leg, {}).get("y") for r in rows]
            if any(y is None for y in ys):
                continue
            ys = np.array(ys)
            stance = ys < min(ys.min(), 0.0) + contact_h
            xs = np.array([r["lod"][lod]["legs"][leg]["x"] + speed * r["t"] for r in rows])
            zs = np.array([r["lod"][lod]["legs"][leg]["z"] for r in rows])
            slide = 0.0
            # stance runs (cyclic over the loop: the last key repeats the first) and the drift of the
            # leg's low point over each run in the world frame (x + speed * t, unwrapped over the seam)
            n = len(ys) - 1 if len(ys) > 2 else len(ys)
            L = rows[-1]["t"]
            if stance[:n].all():
                runs = [list(range(n))]
            else:
                s0 = int(np.argmin(stance[:n]))  # a swing frame: start the scan there
                runs, cur = [], []
                for j in range(1, n + 1):
                    i = (s0 + j) % n
                    if stance[i]:
                        cur.append(i)
                    elif cur:
                        runs.append(cur)
                        cur = []
                if cur:
                    runs.append(cur)
            for run in runs:
                if len(run) < 2:
                    continue
                wx = []
                off = 0.0
                for p, q in zip([run[0]] + run, run):
                    if q < p:
                        off += speed * L
                    wx.append(xs[q] + off)
                d = float(np.hypot(np.ptp(wx), np.ptp(zs[run])))
                slide = max(slide, d)
            res["legs"][leg] = {"min": float(ys.min()), "max": float(ys.max()), "stance_frames": int(stance.sum()),
                                "slide": slide, "low_bone": rows[int(np.argmin(ys))]["lod"][lod]["legs"][leg]["bone"],
                                "low_t": rows[int(np.argmin(ys))]["t"]}
        out["lod"][lod] = res
    return out, rows


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    flags = [a for a in sys.argv[1:] if a.startswith("--")]
    path, man_path = args[0], args[1]
    clips = args[2:] or ["walk", "run"]
    man = json.load(open(man_path))
    rig = Rig(path)
    report = {}
    for c in clips:
        if c not in rig.anims:
            continue
        speed = float(man["clips"].get(c, {}).get("speed_mps", 0.0))
        res, rows = measure(rig, c, speed)
        report[c] = res
        for lod, r in res["lod"].items():
            print("%s %s LOD%d min %.3f max %.3f (low part %s at %.2f s)" % (man.get("species", ""), c, lod, r["min"], r["max"], r["min_bone"], r["min_t"]))
            for leg, lr in sorted(r["legs"].items()):
                print("   %-8s low %+.3f high %+.3f  stance %2d fr  slide %.3f  (%s at %.2f)" % (leg, lr["min"], lr["max"], lr["stance_frames"], lr["slide"], lr["low_bone"], lr["low_t"]))
        if "--frames" in flags:
            for r in rows:
                print("  t=%.3f " % r["t"] + " ".join("L%d %.3f %s" % (k, v["min"], v["bone"]) for k, v in r["lod"].items()))
    for f in flags:
        if f.startswith("--json="):
            json.dump(report, open(f.split("=", 1)[1], "w"), indent=1)


if __name__ == "__main__":
    main()
