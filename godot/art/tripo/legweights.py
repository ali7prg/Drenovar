"""Lower-leg weight repair for the re-rigged soldiers (numpy only, edits the model's .bin in place).

Build 1028, QA №10: on ENG-01 the weight transfer left the lower half of the right shin on the thigh's
twist bone (upperleg02.R, up to 0.77 of a vertex) and some boot-shaft vertices on the toe. Whenever the
thigh turned against the shin (the Idle weight shift, every step of Walk) those vertices stayed with the
thigh: a hook over the heel, edges stretched by 4 cm (Idle) and 9 cm (Walk).

Rule (both legs, in the bind pose): a vertex of the lower leg — one that already belongs to the shin or
foot — keeps the thigh only in the knee's blend (fading out over the upper shin; below it the weight goes
to lowerleg01 / lowerleg02 by its height on the shin), and above the ankle carries no toe weight (it goes
to lowerleg02). Applied to ENG-01 (both LODs); the other soldiers have no thigh weight on the lower shin.

    python3 legweights.py <model.gltf> [...]          # report only
    python3 legweights.py --write <model.gltf> [...]  # repair in place, then run reimport.sh
"""
import sys
import numpy as np
from gltfio import Gltf

KNEE_BLEND = 0.15     # share of the shin below the knee joint where thigh weights are a proper blend...
KNEE_END = 0.45       # ...fading out to here
ANKLE_ZONE = 0.85     # share of the shin from which toe weights may begin
RADIUS = 0.2          # m around the shin axis that counts as the lower leg
OWN_MIN = 0.2         # shin + foot weight a vertex needs to count as the leg's
SHIN_RADIUS = 0.14    # m around the axis of the lower shin: the leg itself, boot shaft included


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def repair(path, write):
    gl = Gltf(path)
    g = gl.g
    blob = bytearray(gl.blob)
    names = [n.get("name", "") for n in g["nodes"]]
    total_moved = 0
    for node in g["nodes"]:
        if "mesh" not in node or "skin" not in node:
            continue
        skin = g["skins"][node["skin"]]
        joints = [names[j] for j in skin["joints"]]
        ibm = gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
        bind = {name: np.linalg.inv(ibm[k])[:3, 3] for k, name in enumerate(joints)}
        for prim in g["meshes"][node["mesh"]]["primitives"]:
            a = prim["attributes"]
            if "JOINTS_0" not in a:
                continue
            V = gl.acc(a["POSITION"]).astype(float)
            J = gl.acc(a["JOINTS_0"]).astype(int)
            W = gl.acc(a["WEIGHTS_0"]).astype(float)
            dense = np.zeros((len(V), len(joints)))
            np.add.at(dense, (np.repeat(np.arange(len(V)), 4), J.reshape(-1)), W.reshape(-1))
            before = dense.copy()
            for side in ("L", "R"):
                need = ["upperleg01." + side, "upperleg02." + side, "lowerleg01." + side, "lowerleg02." + side, "foot." + side, "toe1-1." + side]
                if any(n not in bind for n in need):
                    continue
                idx = {n: joints.index(n) for n in need}
                knee, ankle = bind["lowerleg01." + side], bind["foot." + side]
                axis = ankle - knee
                length = np.linalg.norm(axis)
                axis = axis / length
                rel = V - knee
                t = rel @ axis / length
                radial = np.linalg.norm(rel - np.outer(rel @ axis, axis), axis=1)
                own = dense[:, [idx["lowerleg01." + side], idx["lowerleg02." + side], idx["foot." + side]]].sum(1)
                # (on the lower shin itself, close to its axis, a thigh-weighted vertex is the leg's whatever
                # little of its weight the shin holds: those were the worst of the hook)
                leg = (t > KNEE_BLEND) & (t < 1.6) & (radial < RADIUS) & ((own >= OWN_MIN) | ((t > KNEE_END) & (radial < SHIN_RADIUS)))
                thigh = dense[:, idx["upperleg01." + side]] + dense[:, idx["upperleg02." + side]]
                rows = leg & (thigh > 1e-4)
                # (the knee's own blend fades out over the upper shin; below it nothing of the thigh stays)
                gone = smoothstep(KNEE_BLEND, KNEE_END, t[rows])
                low = smoothstep(0.35, 0.65, t[rows])
                moved = thigh[rows] * gone
                dense[rows, idx["lowerleg01." + side]] += moved * (1.0 - low)
                dense[rows, idx["lowerleg02." + side]] += moved * low
                dense[rows, idx["upperleg01." + side]] *= 1.0 - gone
                dense[rows, idx["upperleg02." + side]] *= 1.0 - gone
                thigh[rows] = moved
                toe_rows = leg & (t < ANKLE_ZONE) & (dense[:, idx["toe1-1." + side]] > 1e-4)
                dense[toe_rows, idx["lowerleg02." + side]] += dense[toe_rows, idx["toe1-1." + side]]
                dense[toe_rows, idx["toe1-1." + side]] = 0.0
                print("%s %s leg %s: %d vertices off the thigh (%.1f weight), %d off the toe (%.1f)" % (
                    path.split("/")[-1], g["meshes"][node["mesh"]].get("name", ""), side, int(rows.sum()), float(thigh[rows].sum()),
                    int(toe_rows.sum()), float(before[toe_rows, idx["toe1-1." + side]].sum())))
            changed = np.where(np.abs(dense - before).sum(1) > 1e-6)[0]
            total_moved += len(changed)
            if not write or len(changed) == 0:
                continue
            for accessor, dtype in ((a["JOINTS_0"], None), (a["WEIGHTS_0"], None)):
                acc = g["accessors"][accessor]
                view = g["bufferViews"][acc["bufferView"]]
                assert not view.get("byteStride") and not acc.get("normalized") and acc["type"] == "VEC4", "unexpected attribute layout"
            ja, wa = g["accessors"][a["JOINTS_0"]], g["accessors"][a["WEIGHTS_0"]]
            assert ja["componentType"] == 5123 and wa["componentType"] == 5126, "unexpected attribute types"
            j_off = g["bufferViews"][ja["bufferView"]].get("byteOffset", 0) + ja.get("byteOffset", 0)
            w_off = g["bufferViews"][wa["bufferView"]].get("byteOffset", 0) + wa.get("byteOffset", 0)
            for v in changed:
                order = np.argsort(-dense[v])[:4]
                w = dense[v, order]
                w = w / w.sum()
                order = np.where(w > 0, order, 0)
                blob[j_off + v * 8: j_off + v * 8 + 8] = order.astype("<u2").tobytes()
                blob[w_off + v * 16: w_off + v * 16 + 16] = w.astype("<f4").tobytes()
    if write and total_moved:
        import os
        uri = g["buffers"][0]["uri"]
        open(os.path.join(os.path.dirname(path), uri), "wb").write(bytes(blob))
    return total_moved


if __name__ == "__main__":
    args = sys.argv[1:]
    write = "--write" in args
    for model in [x for x in args if x != "--write"]:
        moved = repair(model, write)
        print("%s: %d vertices %s" % (model, moved, "repaired" if write else "would change"))
