"""Kornelom turns on his roots step by step (numpy only, edits the installed .gltf/.bin).

QA 1032-pc3 (qa_anim_1028_field --only=turn): in the patrol's turn-about Древний Корнелом's standing roots
travelled 12-22 cm over the ground (limit 2.6 cm at his world-map scale). His 45° turn clips plant the
left roots through the second half of the turn and the right roots through the first, each while the body
yaws 22.5°, and the back root (Root_B) never lifts: it is dragged through the whole 45°. A root is one
bone from the trunk's base to the joint that touches the ground, so a planted joint can be held in place
only while the body turns about 10° (beyond that the root's length no longer reaches).

This pass gives every root of the chosen clips a stepping pattern on the clip's own yaw curve (the
manifest's motion.yaw, which the game applies to the body frame for frame): the turn is cut into six
segments of its yaw (2.5/22.5/25/25/22.5/2.5 %), the roots alternate in two groups round the trunk
(FL BL BR FR / L B R), and in each segment one group stands while the other steps over to its next place. A
standing root's first bone aims its ground joint at one world point: in the first and last segment the
authored first / last frame (the patrol's steps chain), in the others the point straight out from the root's
base, away from the turn's centre, at the authored contact height (a one-bone root can hold only such a
point while the trunk turns: its distance from the root's base then changes at second order only).
A stepping root's joint travels on a smooth arc (STEP_LIFT high) between its two places. The second bone of
each root, the trunk and everything else keep their animation; the first and last frames stand as authored,
so the steps of the patrol's four-step turn-about still chain.

  python3 -I rootstep.py <kornelom_runtime.gltf> <clip_manifest.json> [--clips=turn_left,turn_right] [--write]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gltfio import mat_to_quat  # noqa: E402
from gaitcheck import Rig  # noqa: E402
from gaitfix import Controller, rot_between, smooth  # noqa: E402

ORDER = ["FL", "L", "BL", "B", "BR", "R", "FR"]        # round the trunk
GROUPS = ({"FL", "BL", "BR", "FR"}, {"L", "B", "R"})   # stand in turn
# shares of the turn's yaw: a root stands through one segment and steps through the next. The first and last
# hold the authored first and last frames, whose roots splay off the radial line, so they last only while the
# trunk turns about 1 deg (the clip's yaw is slow there); the others plant each root radially (see below).
SEGMENTS = [0.0, 0.025, 0.25, 0.5, 0.75, 0.975, 1.0]
STEP_LIFT = 0.10   # a stepping root's joint rises this much at mid-step (m, scale 1)


def yaw_of(ctl, t):
    return float(ctl.yaw(t))


def fix_clip(rig, man, clip):
    sk = rig.sk
    row = man["clips"][clip]
    ctl = Controller(row, bool(row.get("loop", False)))
    a = rig.anims[clip]
    times = rig.times(a)
    n = len(times)
    TR = [rig.local(a, t) for t in times]
    W0 = [sk.fk(T, R) for T, R in TR]
    out_R = [R.copy() for _, R in TR]
    yaws = np.array([yaw_of(ctl, float(t)) for t in times])
    total = yaws[-1] - yaws[0]
    # segment boundaries in frames (by the share of the yaw turned)
    frac = (yaws - yaws[0]) / (total if abs(total) > 1e-6 else 1.0)
    segs = len(SEGMENTS) - 1
    bounds = [0] + [int(np.searchsorted(frac, f)) for f in SEGMENTS[1:-1]] + [n - 1]
    mids = [int(np.argmin(np.abs(frac - 0.5 * (SEGMENTS[k] + SEGMENTS[k + 1])))) for k in range(segs)]
    report = {"clip": clip, "segments": bounds, "roots": {}}
    for x in ORDER:
        r1, r2 = sk.index.get("Root_%s_01" % x), sk.index.get("Root_%s_02" % x)
        if r1 is None or r2 is None:
            continue
        group = 0 if x in GROUPS[0] else 1
        # the root's places in the world: one per segment it stands in. The first and last segments hold
        # the authored first and last frames (the patrol's turn steps chain); the others the authored place
        # at the segment's middle yaw. Group 0 stands in the even segments, group 1 in the odd ones.
        stands = [k for k in range(segs) if k % 2 == group]
        start = ctl.to_world(float(times[0]), W0[0][r2][:3, 3])
        end = ctl.to_world(float(times[-1]), W0[-1][r2][:3, 3])
        place = {}
        for k in stands:
            if k == 0:
                place[k] = start
            elif k == segs - 1:
                place[k] = end
            else:
                # out from the root's base, along the line from the turn's centre through it: the only place
                # a one-bone root can hold while the trunk turns (anywhere else the distance to it changes
                # with the yaw at first order: Root_BL, 25 deg off that line, would slide 1.8 m per radian)
                q = mids[k]
                o = ctl.to_world(float(times[q]), W0[q][r1][:3, 3])
                c = ctl.to_world(float(times[q]), np.zeros(3))
                radial = o - c
                radial[1] = 0.0
                radial /= max(np.linalg.norm(radial), 1e-9)
                contact = ctl.to_world(float(times[q]), W0[q][r2][:3, 3])
                length = float(np.linalg.norm(W0[q][r2][:3, 3] - W0[q][r1][:3, 3]))
                drop = float(o[1] - contact[1])
                reach = np.sqrt(max(1e-6, length * length - drop * drop))
                place[k] = np.array([o[0] + radial[0] * reach, contact[1], o[2] + radial[2] * reach])
        # the joint's world target per frame
        target = []
        for q in range(n):
            k = min(segs - 1, max(0, int(np.searchsorted(bounds, q, side="right")) - 1))
            if k in place:
                target.append(place[k])
                continue
            # stepping: from the previous place (or the first frame) to the next (or the last frame)
            prev_k = max([s_ for s_ in stands if s_ < k], default=None)
            next_k = min([s_ for s_ in stands if s_ > k], default=None)
            p0, q0 = (place[prev_k], bounds[prev_k + 1]) if prev_k is not None else (start, 0)
            p1, q1 = (place[next_k], bounds[next_k]) if next_k is not None else (end, n - 1)
            u = float(smooth((q - q0) / max(1, q1 - q0)))
            p = p0 * (1 - u) + p1 * u
            p = p + np.array([0.0, STEP_LIFT * np.sin(np.pi * u), 0.0])
            target.append(p)
        # aim the root's first bone at its target (the trunk's frame of that frame)
        travel = 0.0
        for q in range(n):
            if q == 0 or q == n - 1:
                continue   # the authored stance: the turn steps chain
            W = sk.fk(TR[q][0], out_R[q])
            origin = W[r1][:3, 3]
            joint = W[r2][:3, 3]
            want = ctl.to_model(float(times[q]), target[q])
            D = rot_between(joint - origin, want - origin)
            R1w = D @ W[r1][:3, :3]
            parent = sk.parent[r1]
            out_R[q][r1] = mat_to_quat(W[parent][:3, :3].T @ R1w)
        report["roots"][x] = {"group": group}
    return out_R, report


def write(rig, results, path):
    """The roots' first bones of the fixed clips into the .bin (same accessor layout as the input)."""
    gl, g, sk = rig.gl, rig.g, rig.sk
    blob = bytearray(gl.blob)
    for clip, out_R in results.items():
        a = rig.anims[clip]
        times = rig.times(a)
        for x in ORDER:
            b = sk.index.get("Root_%s_01" % x)
            if b is None:
                continue
            node = sk.joint_nodes[b]
            chan = next((c for c in a["channels"] if c["target"]["node"] == node and c["target"]["path"] == "rotation"), None)
            if chan is None:
                raise SystemExit("no rotation track for Root_%s_01 in %s" % (x, clip))
            s = a["samplers"][chan["sampler"]]
            acc = g["accessors"][s["output"]]
            if acc["count"] != len(times) or len(gl.acc(s["input"])) != len(times):
                raise SystemExit("Root_%s_01 in %s is not keyed on every frame" % (x, clip))
            qs = np.array([out_R[k][b] for k in range(len(times))], np.float64)
            for k in range(1, len(qs)):
                if qs[k] @ qs[k - 1] < 0:
                    qs[k] = -qs[k]
            qs = (qs / np.linalg.norm(qs, axis=1, keepdims=True)).astype(np.float32)
            bv = g["bufferViews"][acc["bufferView"]]
            off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
            blob[off:off + qs.nbytes] = qs.tobytes()
    uri = g["buffers"][0]["uri"]
    open(os.path.join(os.path.dirname(path), uri), "wb").write(bytes(blob))


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    rig = Rig(args[0])
    man = json.load(open(args[1]))
    results = {}
    for clip in opts.get("clips", "turn_left,turn_right").split(","):
        out_R, report = fix_clip(rig, man, clip)
        results[clip] = out_R
        print(clip, report)
    if opts.get("write"):
        write(rig, results, args[0])
        print("WROTE", args[0])


if __name__ == "__main__":
    main()
