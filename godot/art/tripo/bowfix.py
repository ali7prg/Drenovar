"""The longbow without the sculpt's straight string (numpy only, edits the Longbow mesh of ENG-03 in place).

Build 1029, owner: with the string drawn on the recruitment stage «есть как будто ещё одна посередине линии
идёт». The Tripo bow keeps a remnant of the string it was sculpted with: a few sliver triangles that run
from one tip to the other (an edge of 1.35 m on a bow of 1.48 m; nothing else in the bow is longer than a
few centimetres). With the rigged string (the Bowstring mesh) straight they lay inside it; drawn, they stay
a second, straight string. The slivers' faces go; vertices, UVs and weights are untouched.

    python3 bowfix.py <ENG-03-lod1.gltf> [<ENG-03-lod2.gltf>] [--write]
"""
import json
import os
import sys

import numpy as np

from gltfio import Gltf

SLIVER = 0.3        # metres: a face with an edge this long is no part of a limb


def fix(path, write):
    gl = Gltf(path)
    g = gl.g
    node = [n for n in g["nodes"] if n.get("name") == "Longbow"][0]
    prim = g["meshes"][node["mesh"]]["primitives"][0]
    P = np.array(gl.acc(prim["attributes"]["POSITION"]), float)
    acc = g["accessors"][prim["indices"]]
    F = np.array(gl.acc(prim["indices"])).reshape(-1, 3)
    edge = np.max([np.linalg.norm(P[F[:, a]] - P[F[:, b]], axis=1) for a, b in ((0, 1), (1, 2), (2, 0))], axis=0)
    keep = edge < SLIVER
    print("%s: %d of %d bow faces are tip-to-tip slivers (longest edge %.2f m), removed" % (
        os.path.basename(path), int((~keep).sum()), len(F), edge.max()))
    if not write or keep.all():
        return
    view = g["bufferViews"][acc["bufferView"]]
    assert not view.get("byteStride")
    dtype = {5125: "<u4", 5123: "<u2", 5121: "u1"}[acc["componentType"]]
    data = np.ascontiguousarray(F[keep].ravel().astype(dtype))
    start = view.get("byteOffset", 0) + acc.get("byteOffset", 0)
    blob = bytearray(gl.blob)
    blob[start: start + data.nbytes] = data.tobytes()
    acc["count"] = int(data.size)
    open(path, "w").write(json.dumps(g, separators=(",", ":"), ensure_ascii=False))
    open(os.path.join(os.path.dirname(path), g["buffers"][0]["uri"]), "wb").write(bytes(blob))


if __name__ == "__main__":
    for model in [a for a in sys.argv[1:] if a.endswith(".gltf")]:
        fix(model, "--write" in sys.argv)
