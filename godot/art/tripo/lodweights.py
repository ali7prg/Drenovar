"""A far LOD moves like the near one: skin weights carried over where they disagree (numpy + scipy).

Build 1030 QA: the forest boss Ancient Maw (lf_boss_ancient_maw.glb) walks within ±0.5 cm of the floor on
LOD0, while on LOD2 169 vertices of the left foot (dominant bone foot_L) sink 25.9 cm under it — the
far mesh's weights there are not the near mesh's. Every far-LOD vertex is posed next to the near-LOD vertex
closest to it in the bind pose over the given clips; where they part by more than TOL, the far vertex takes
the near vertex's joints and weights. Positions and everything else stay; the GLB is rewritten in place
(the JOINTS_0/WEIGHTS_0 accessors keep their layout).

  python3 -I lodweights.py <model.glb|.gltf> <clip,clip> [--ref=LOD0] [--lod=LOD2] [--write]
"""
import json
import os
import struct
import sys

import numpy as np
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gaitcheck import Rig  # noqa: E402

TOL = 0.03


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    path, clips = args[0], args[1].split(",")
    rig = Rig(path)
    ref_key, far_key = opts.get("ref", "LOD0"), opts.get("lod", "LOD2")
    ri = next(i for i, m in enumerate(rig.meshes) if m["name"].endswith(ref_key))
    fi = next(i for i, m in enumerate(rig.meshes) if m["name"].endswith(far_key))
    ref, far = rig.meshes[ri], rig.meshes[fi]
    tree = cKDTree(ref["V"])
    d0, nn = tree.query(far["V"])
    bad = np.zeros(len(far["V"]), bool)
    worst = 0.0
    for c in clips:
        a = rig.anims[c]
        for t in rig.times(a)[::2]:
            P = rig.skin(rig.sk.fk(*rig.local(a, t)))
            gap = np.linalg.norm(P[fi] - P[ri][nn], axis=1) - d0
            worst = max(worst, float(gap.max()))
            bad |= gap > TOL
    idx = np.nonzero(bad)[0]
    names, counts = np.unique([rig.sk.names[d] for d in far["dom"][idx]], return_counts=True)
    print(json.dumps({"far_vertices": int(len(far["V"])), "reweighted": int(len(idx)), "worst_gap_m": round(worst, 3),
                      "by_bone": dict(zip([str(n) for n in names], [int(x) for x in counts]))}))
    if "--write" not in sys.argv or len(idx) == 0:
        return
    gl = rig.gl
    g = gl.g
    blob = bytearray(gl.blob)
    node = next(n for n in g["nodes"] if n.get("name") == far["name"])
    prim_off = 0
    for p in g["meshes"][node["mesh"]]["primitives"]:
        a = p["attributes"]
        cnt = g["accessors"][a["POSITION"]]["count"]
        sel = idx[(idx >= prim_off) & (idx < prim_off + cnt)]
        for key, src in (("JOINTS_0", ref["J"]), ("WEIGHTS_0", ref["W"])):
            acc = g["accessors"][a[key]]
            bv = g["bufferViews"][acc["bufferView"]]
            off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
            dt = {5126: np.float32, 5123: np.uint16, 5121: np.uint8}[acc["componentType"]]
            item = np.dtype(dt).itemsize * 4
            stride = bv.get("byteStride", 0) or item
            for v in sel:
                vals = src[nn[v]]
                if dt != np.float32 and acc.get("normalized"):
                    vals = np.round(vals * np.iinfo(dt).max)
                blob[off + (v - prim_off) * stride: off + (v - prim_off) * stride + item] = np.asarray(vals, dt).tobytes()
        prim_off += cnt
    if path.lower().endswith(".glb"):
        js = json.dumps(g, separators=(",", ":")).encode()
        js += b" " * ((4 - len(js) % 4) % 4)
        bn = bytes(blob) + b"\0" * ((4 - len(blob) % 4) % 4)
        out = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(bn))
        out += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(bn), 0x004E4942) + bn
        open(path, "wb").write(out)
    else:
        open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))
    print("WROTE", path)


if __name__ == "__main__":
    main()
