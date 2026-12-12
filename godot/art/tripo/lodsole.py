"""The far LOD stands on the same sole as the near one (numpy + scipy, edits the installed .bin in place).

Build 1030 QA: Древний Корнелом's roots touch the floor within -1.4..-1.2 cm on LOD1 and float
+1.4..+2.0 cm on LOD2 — decimation dropped the lowest vertices of each root tip, so the creature rises
a little at every LOD switch. Each LOD2 vertex near the ground is lowered by the gap between the two
LODs' local bottoms at its place (LOD2's lowest vertex there vs LOD1's, within RADIUS in plan), fully at
the bottom and fading out FADE above it, in the bind pose; the shape above the sole is untouched.

  python3 -I lodsole.py <species_runtime.gltf> [--write]
"""
import json
import os
import sys

import numpy as np
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import Gltf  # noqa: E402

RADIUS = 0.08
FADE = 0.08
LOW = 0.15


def main():
    path = sys.argv[1]
    gl = Gltf(path)
    g = gl.g
    blob = bytearray(gl.blob)
    lods = {}
    for n in g["nodes"]:
        if "mesh" not in n:
            continue
        lod = 2 if "LOD2" in n["name"] else 1
        for p in g["meshes"][n["mesh"]]["primitives"]:
            lods.setdefault(lod, []).append(p["attributes"]["POSITION"])
    ref = np.concatenate([gl.acc(a).astype(np.float64) for a in lods[1]])
    ref_low = ref[ref[:, 1] < LOW]
    tree = cKDTree(ref_low[:, [0, 2]])
    report = []
    for acc_i in lods.get(2, []):
        V = gl.acc(acc_i).astype(np.float64).copy()
        sel = np.nonzero(V[:, 1] < LOW)[0]
        own = cKDTree(V[sel][:, [0, 2]])
        moved = 0
        shift = np.zeros(len(V))
        for k, vi in enumerate(sel):
            p = V[vi]
            near_ref = tree.query_ball_point(p[[0, 2]], RADIUS)
            if not near_ref:
                continue
            near_own = own.query_ball_point(p[[0, 2]], RADIUS)
            b_ref = ref_low[near_ref, 1].min()
            b_own = V[sel[near_own], 1].min()
            gap = b_own - b_ref
            if gap <= 0.001:
                continue
            w = np.clip(1.0 - (p[1] - b_own) / FADE, 0.0, 1.0)
            w = w * w * (3 - 2 * w)
            if w > 0:
                shift[vi] = gap * w
                moved += 1
        V[:, 1] -= shift
        a = g["accessors"][acc_i]
        bv = g["bufferViews"][a["bufferView"]]
        off = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = bv.get("byteStride", 0)
        data = V.astype(np.float32)
        if stride and stride != 12:
            raise SystemExit("interleaved POSITION not supported")
        blob[off:off + data.nbytes] = data.tobytes()
        a["min"] = data.min(0).tolist()
        a["max"] = data.max(0).tolist()
        report.append({"accessor": acc_i, "moved_vertices": moved, "max_shift_m": round(float(shift.max()), 4),
                       "lod2_bottom_m": round(float(V[:, 1].min()), 4), "lod1_bottom_m": round(float(ref[:, 1].min()), 4)})
    print(json.dumps(report))
    if "--write" in sys.argv:
        open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))
        with open(path, "w") as f:
            json.dump(g, f, indent=1)
        print("WROTE", path)


if __name__ == "__main__":
    main()
