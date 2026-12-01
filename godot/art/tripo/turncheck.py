"""Standing supports of a creature's turn clips, in the world frame of the turn (numpy only).

The patrol's turn-about plays turn_left / turn_right in place while the actor turns by the clip's own
yaw curve (the manifest's motion.yaw, CreatureVisuals.turn_yaw) and moves by motion.forward_m / side_m.
A support (a toe, a root end of Kornelom) stands while its contact bone is within 1 cm of the lowest
height it reaches in the clip; over each such run its travel in the world is measured, as
qa_anim_1028_field --only=turn does in the game (limit 3 cm x scale + 0.5 cm).

  python3 -I turncheck.py <species_runtime.gltf> <clip_manifest.json> [clip ...] [--bones=A,B]
"""
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gaitcheck import Rig  # noqa: E402
from gaitfix import Controller  # noqa: E402

TOES = ["Toe_Front_L", "Toe_Front_R", "Toe_Hind_L", "Toe_Hind_R"]
ROOTS = ["Root_FL_02", "Root_L_02", "Root_BL_02", "Root_B_02", "Root_BR_02", "Root_R_02", "Root_FR_02"]


def support_runs(rig, man, clip, bones):
    row = man["clips"][clip]
    ctl = Controller(row, bool(row.get("loop", False)))
    a = rig.anims[clip]
    times = rig.times(a)
    P = {b: [] for b in bones}
    for t in times:
        T, R = rig.local(a, t)
        W = rig.sk.fk(T, R)
        for b in bones:
            P[b].append(ctl.to_world(float(t), W[rig.sk.index[b]][:3, 3]))
    out = {}
    for b in bones:
        p = np.array(P[b])
        low = p[:, 1].min()
        worst, run0, frames = 0.0, -1, 0
        for i in range(len(p)):
            if p[i, 1] < low + 0.01:
                frames += 1
                if run0 < 0:
                    run0 = i
                worst = max(worst, float(np.linalg.norm(p[i, [0, 2]] - p[run0, [0, 2]])))
            else:
                run0 = -1
        out[b] = (worst, frames, times)
    return out


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    rig = Rig(args[0])
    man = json.load(open(args[1]))
    clips = args[2:] or ["turn_left", "turn_right"]
    bones = opts["bones"].split(",") if "bones" in opts else [b for b in (ROOTS + TOES) if b in rig.sk.index]
    for clip in clips:
        for b, (worst, frames, _) in support_runs(rig, man, clip, bones).items():
            print("%s %-10s %-12s travels %.3f m standing (%d frames)" % (os.path.basename(args[0]).split("_")[0], clip, b, worst, frames))


if __name__ == "__main__":
    main()
