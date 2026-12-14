"""Smoothness of a creature's legs: acceleration of the paw vertices in the world frame (numpy only).

The 1031 measure of «лапы дёргаются»: every vertex of a leg's paw and lower leg (both LODs), carried at
the clip's speed_mps, per frame; second differences at the clip's frame rate. Per leg (and root of Kornelom): the largest
acceleration and its 95th percentile over frames (m/s^2).

  python3 -I jerkcheck.py <species_runtime.gltf> <clip_manifest.json> clip [clip ...]
"""
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gaitcheck import Rig, leg_vertex_sets  # noqa: E402


def main():
    gltf, manifest = sys.argv[1], sys.argv[2]
    rig = Rig(gltf)
    man = json.load(open(manifest))
    sets = leg_vertex_sets(rig)
    for clip in sys.argv[3:]:
        row = man["clips"][clip]
        speed = float(row.get("speed_mps", 0.0))
        a = rig.anims[clip]
        times = rig.times(a)
        dt = float(times[1] - times[0])
        frames = []
        for t in times:
            T, R = rig.local(a, t)
            frames.append(rig.skin(rig.sk.fk(T, R)))
        n = len(times) - 1   # loops: the last frame repeats the first
        for leg in sorted(rig.legs):
            if not leg.startswith(("front", "hind", "root")):
                continue
            per_frame = []
            for q in range(n):
                acc = 0.0
                for mi in range(len(rig.meshes)):
                    idx = sets[mi][leg]
                    if len(idx) == 0:
                        continue
                    p0 = frames[(q - 1) % n][mi][idx]
                    p1 = frames[q][mi][idx]
                    p2 = frames[(q + 1) % n][mi][idx]
                    # the conveyor is linear in time: it cancels in the second difference
                    a2 = np.linalg.norm(p2 - 2 * p1 + p0, axis=1) / (dt * dt)
                    acc = max(acc, float(a2.max()))
                per_frame.append(acc)
            per_frame = np.array(per_frame)
            print("%s %-6s %-8s max %6.0f p95 %6.0f m/s^2" % (os.path.basename(gltf).split("_")[0], clip, leg, per_frame.max(), np.percentile(per_frame, 95)))


if __name__ == "__main__":
    main()
