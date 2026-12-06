"""How much a creature clip really moves (numpy only): the before/after table of the fight-clip work (build 1035).

Per clip: the peak local rotation of each body bone against the clip's first frame, the pitch range of the spine
(pelvis -> chest line), chest and head in the model frame, how far the pelvis and the head travel, the jaw opening,
and on the skinned meshes (both LODs) the lowest point of the model, how far a planted paw slides (in the world
frame of the clip's own controller motion: forward_m / side_m / yaw from the manifest) and, for a death, the frame
the trunk reaches the ground and how high the corpse lies on the last frame.

  python3 -I measure.py <species_runtime.gltf> <clip_manifest.json> [clip ...] [--json=out.json]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from gaitcheck import Rig, measure as gait_measure  # noqa: E402
from gaitfix import Controller  # noqa: E402

GROUPS = [("pelvis", ["Pelvis", "Base"]), ("spine", ["Spine_01", "Spine_02", "Trunk"]), ("chest", ["Chest"]),
          ("neck", ["Neck_01", "Neck_02"]), ("head", ["Head"]), ("jaw", ["Jaw"]), ("tail", ["Tail_"]),
          ("frontleg", ["UpperLeg_Front", "LowerLeg_Front", "Shoulder_"]), ("hindleg", ["UpperLeg_Hind", "LowerLeg_Hind", "Hip_"]),
          ("arms", ["Arm_"]), ("crown", ["Crown_"]), ("roots", ["Root_"])]


def qang(a, b):
    return float(np.degrees(2 * np.arccos(min(1.0, abs(float(np.dot(a, b)))))))


def pitch(v):
    return float(np.degrees(np.arctan2(v[1], np.hypot(v[0], v[2]))))


def clip_frames(rig, clip):
    a = rig.anims[clip]
    times = rig.times(a)
    out = []
    for t in times:
        T, R = rig.local(a, t)
        out.append((float(t), T, R, rig.sk.fk(T, R)))
    return out


def measure_clip(rig, man, clip):
    sk = rig.sk
    row = man["clips"].get(clip, {})
    fr = clip_frames(rig, clip)
    R0 = fr[0][2]
    res = {"clip": clip, "frames": len(fr) - 1}
    for g, keys in GROUPS:
        idx = [i for i, n in enumerate(sk.names) if any(n.startswith(k) for k in keys)]
        if not idx:
            continue
        res["rot_" + g] = round(max(qang(R[i], R0[i]) for _, _, R, _ in fr for i in idx), 1)
    ix = sk.index

    def pos(W, n):
        return W[ix[n]][:3, 3]
    lines = {}
    if "Chest" in ix:
        lines = {"spine": ("Pelvis", "Chest"), "chestline": ("Chest", "Neck_01"),
                 "headline": ("Head", "Nose" if "Nose" in ix else "Jaw")}
    elif "Trunk" in ix:
        lines = {"spine": ("Base", "Trunk"), "chestline": ("Trunk", "Head"), "headline": ("Head", "Arm_R_01")}
    for k, (a, b) in lines.items():
        p = [pitch(pos(W, b) - pos(W, a)) for _, _, _, W in fr]
        res["pitch_" + k] = round(max(p) - min(p), 1)
    root = "Pelvis" if "Pelvis" in ix else "Base"
    P = np.array([pos(W, root) for _, _, _, W in fr])
    res["pelvis_dx"] = round(float(np.ptp(P[:, 0])), 3)
    res["pelvis_dy"] = round(float(np.ptp(P[:, 1])), 3)
    H = np.array([pos(W, "Head") for _, _, _, W in fr])
    res["head_dx"] = round(float(np.ptp(H[:, 0])), 3)
    res["head_dy"] = round(float(np.ptp(H[:, 1])), 3)
    if "Jaw" in ix and "Head" in ix:
        j = [qang(R[ix["Jaw"]], R0[ix["Jaw"]]) for _, _, R, _ in fr]
        res["jaw_open"] = round(max(j), 1)
    # skinned: lowest point per frame, trunk contact
    trunk_bones = [i for i, n in enumerate(sk.names) if n in ("Pelvis", "Spine_01", "Spine_02", "Chest", "Belly", "Neck_01", "Trunk", "Head", "Base")]
    lows, trunk_low, tops = [], [], []
    for t, T, R, W in fr:
        Ps = rig.skin(W)
        y_all = min(float(p[:, 1].min()) for p in Ps)
        lows.append(y_all)
        m0 = rig.meshes[0]
        sel = np.isin(m0["dom"], trunk_bones)
        trunk_low.append(float(Ps[0][sel, 1].min()) if sel.any() else y_all)
        tops.append(float(Ps[0][:, 1].max()))
    res["min_y"] = round(min(lows), 3)
    res["end_min_y"] = round(lows[-1], 3)
    if clip.startswith("death"):
        tl = np.array(trunk_low)
        hit = [k for k in range(len(tl)) if tl[k] < 0.04]
        res["trunk_ground_frame"] = hit[0] if hit else None
        res["end_top"] = round(tops[-1], 3)
        ev = {e["event"]: e["frame"] for e in row.get("events", [])}
        res["ev_ground_contact"] = ev.get("ground_contact")
    else:
        ctl = Controller(row, bool(row.get("loop", False))) if row else None
        try:
            g, _ = gait_measure(rig, clip, float(row.get("speed_mps", 0.0)), ctl=ctl, loop=bool(row.get("loop", False)))
            slide = 0.0
            low = 1e9
            for lod, r in g["lod"].items():
                for leg, lr in r["legs"].items():
                    slide = max(slide, lr["slide"])
                    low = min(low, lr["min"])
            res["foot_slide"] = round(slide, 3)
            res["foot_low"] = round(low, 3)
        except Exception as e:  # noqa: BLE001
            res["foot_slide"] = str(e)
    return res


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    rig = Rig(args[0])
    man = json.load(open(args[1]))
    clips = args[2:] or [c for c in rig.anims if c.startswith(("attack", "hit", "death", "howl", "roar", "alert"))]
    rows = []
    for c in clips:
        r = measure_clip(rig, man, c)
        rows.append(r)
        print(json.dumps(r, ensure_ascii=False))
    if "json" in opts:
        json.dump(rows, open(opts["json"], "w"), indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
