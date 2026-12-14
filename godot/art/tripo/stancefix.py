"""Planted paws that stay put and legs that leave the floor cleanly (numpy only, edits the .bin).

QA 1032-pc3 (qa_gait_1030 --only=mesh): Тенерис' hind paws slid 4.9 cm in the walk and 18-23 cm in the
run, Камнеклык's right hind paw 4.5 cm in the walk (limit 3 cm). Measured on the skinned mesh with
gaitcheck.py, the contact point of a stance is the lowest vertex at mid-stance, followed while any part of
the leg is within 1.2 cm of the floor. Three things moved it, all in the clips that gaitfix.py made:

* the metatarsus pivoted about the planted toe joint (6.5 cm above the floor) through the whole stance:
  the ankle settled after touch-down and sank again at its end, so the pad under the joint travelled;
* at the end of the stance the leg ran out of reach and the solver laid the metatarsus flat: the hock came
  down to 0.6-6 mm over the floor in the frames just before and after the paw left it;
* a swinging leg was kept only 4-6 mm over the floor next to lift-off and touch-down, so those frames
  counted as contact while the paw already moved.

This pass works on the shipped clips and changes only the chosen legs of the chosen clips:

* stance (the toe joint at one world point): the metatarsus keeps the attitude it has at mid-stance, so the
  ankle stands still and the knee and hip absorb the body's travel; where the ankle is out of reach the
  metatarsus tilts about the toe joint by just the angle reach needs (the solver of gaitfix.py), eased in
  over the stance's ends so nothing snaps;
* swing (the rest): the whole leg (shin, metatarsus, paw, both LODs) keeps at least CLEAR over the floor;
  the lift is added to the paw's own path and smoothed over the swing.

  python3 -I stancefix.py <new.gltf> <old.gltf> <clip_manifest.json> --clips=walk,run --legs=Hind_L,Hind_R
      [--clear=0.016] [--write]
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from gaitfix import Fixer, Controller, qslerp, smooth, rot_between  # noqa: E402
from gltfio import quat_to_mat, mat_to_quat  # noqa: E402

CLEAR = 0.016        # a swinging leg's lowest point over the floor (m, scale 1); the QA counts < 1.2 cm as contact
PLANT_TOL = 0.0015   # the toe joint moves less than this per frame in the world: planted
EASE = 3             # frames over which the locked attitude is eased in at either end of a stance
LOCK = False         # --lock: hold the mid-stance attitude of the metatarsus through the stance
SPREAD = 3           # a lift reaches over this many swing frames each side (a bell)
RELEASE = 0.0        # --release=m: the stance's end frames whose ankle stands this much under its top leave the floor


def raise_leg(sk, W, R, ch, dy):
    """The clip's own leg (world transforms W, local rotations R) with its ankle, metatarsus and paw raised by
    dy: the knee stays in the leg's current bending plane on its own side, the thigh and the shin turn by the
    least rotation, the metatarsus and the paw keep their attitude. dy = 0 returns R unchanged."""
    up, lo, ft, to = ch
    R = R.copy()
    hip, knee, ankle = W[up][:3, 3], W[lo][:3, 3], W[ft][:3, 3]
    a = np.linalg.norm(knee - hip)
    b = np.linalg.norm(ankle - knee)
    target = ankle + np.array([0.0, dy, 0.0])
    dvec = target - hip
    dist = float(np.clip(np.linalg.norm(dvec), abs(a - b) + 1e-5, a + b - 1e-5))
    u = dvec / max(np.linalg.norm(dvec), 1e-9)
    side = (knee - hip) - u * float((knee - hip) @ u)
    v = side / max(np.linalg.norm(side), 1e-9)
    cos_a = float(np.clip((a * a + dist * dist - b * b) / (2 * a * dist), -1, 1))
    knee2 = hip + a * (cos_a * u + np.sqrt(max(0.0, 1 - cos_a * cos_a)) * v)
    ankle2 = hip + u * dist
    D_up = rot_between(knee - hip, knee2 - hip)
    Rup_w = D_up @ W[up][:3, :3]
    D_lo = rot_between(D_up @ (ankle - knee), ankle2 - knee2)
    Rlo_w = D_lo @ D_up @ W[lo][:3, :3]
    girdle = sk.parent[up]
    Wg = W[girdle][:3, :3]
    R[up] = mat_to_quat(Wg.T @ Rup_w)
    R[lo] = mat_to_quat(Rup_w.T @ Rlo_w)
    R[ft] = mat_to_quat(Rlo_w.T @ W[ft][:3, :3])
    return R


def planted_runs(P, loop):
    """Runs of frames whose toe joint stands at one world point (P: (n, 3) world positions)."""
    n = len(P) - 1 if loop else len(P)
    still = np.zeros(n, bool)
    for q in range(n):
        a = P[q - 1] if q > 0 else (P[n - 1] if loop else P[q])
        b = P[q + 1] if q + 1 < len(P) else P[q]
        still[q] = np.linalg.norm(P[q] - a) < PLANT_TOL or np.linalg.norm(b - P[q]) < PLANT_TOL
    if still.all():
        return [list(range(n))], still
    runs, cur = [], []
    start = int(np.argmin(still)) if loop else 0
    for j in range(n):
        q = (start + j) % n if loop else j
        if still[q]:
            cur.append(q)
        elif cur:
            runs.append(cur)
            cur = []
    if cur:
        runs.append(cur)
    return [r for r in runs if len(r) >= 3], still


def fix(fx, clip, sides, clear, verbose=True):
    new, sk = fx.new, fx.new.sk
    a = new.anims[clip]
    row = fx.man["clips"][clip]
    loop = bool(row.get("loop", False))
    times = new.times(a)
    n = len(times)
    ctl = Controller(row, loop)
    TR = [new.local(a, t) for t in times]
    out_R = [r.copy() for _, r in TR]
    report = {}
    for side in sides:
        ch = fx.chains[side]
        up, lo, ft, to = ch
        W = [sk.fk(TR[q][0], out_R[q]) for q in range(n)]
        Pw = np.array([ctl.to_world(float(times[q]), W[q][to][:3, 3]) for q in range(n)])
        runs, still = planted_runs(Pw, loop)
        if RELEASE > 0.0:
            # a stance ends where the leg runs out of reach: frames at either end of it whose ankle stands
            # lower than the stance's highest by more than RELEASE (the metatarsus laid down towards the
            # floor to reach the toe) leave the ground instead (the hock no longer drops onto the floor)
            ankle = np.array([W[q][ft][:3, 3][1] for q in range(n)])
            trimmed = []
            for run in runs:
                top = max(ankle[q] for q in run)
                keep = max(3, len(run) // 2)
                r = list(run)
                while len(r) > keep and ankle[r[0]] < top - RELEASE:
                    r.pop(0)
                while len(r) > keep and ankle[r[-1]] < top - RELEASE:
                    r.pop()
                trimmed.append(r)
            report.setdefault("released", {})[side] = sum(len(a_) - len(b_) for a_, b_ in zip(runs, trimmed))
            runs = trimmed
        # stance: the mid-stance attitude of the metatarsus and the paw, eased in at the ends
        for run in (runs if LOCK else []):
            mid = run[len(run) // 2]
            Fm = W[mid][ft][:3, :3]
            Gm = W[mid][to][:3, :3]
            m = len(run)
            for k, q in enumerate(run):
                w = min(1.0, (min(k, m - 1 - k) + 1) / float(EASE + 1))
                w = float(smooth(w))
                Fq = W[q][ft][:3, :3]
                Gq = W[q][to][:3, :3]
                F = quat_to_mat(qslerp(mat_to_quat(Fq), mat_to_quat(Fm), w))
                G = quat_to_mat(qslerp(mat_to_quat(Gq), mat_to_quat(Gm), w))
                goal = W[q][to][:3, 3]
                out_R[q] = fx.solve_leg(TR[q][0], out_R[q], ch, goal, F, G)
        if loop:
            out_R[-1] = out_R[0].copy()
        # swing: the whole leg at least `clear` over the floor
        swing = np.ones(n, bool)
        for run in runs:
            swing[run] = False
        if loop:
            swing[-1] = swing[0]
        # one lift curve over the swing frames, solved against the clip's own pose each round: the curve is
        # what each frame still misses, widened over its neighbours by a bell of SPREAD frames (never below
        # what a frame needs) so the paw rises and settles smoothly; frames on the ground keep their pose
        base_R = [r.copy() for r in out_R]
        W0 = [sk.fk(TR[q][0], base_R[q]) for q in range(n)]
        m = n - 1 if loop else n
        lift = np.zeros(n)
        bell = np.exp(-0.5 * (np.arange(-SPREAD, SPREAD + 1) / (SPREAD / 2.0)) ** 2)
        for it in range(8):
            TRq = [(TR[q][0], None) for q in range(n)]
            low = fx.paw_low(TRq, out_R, side)
            miss = np.where(swing, np.maximum(0.0, clear - low), 0.0)
            if miss.max() < 0.0003:
                break
            want = lift + miss * 1.1
            curve = want.copy()
            for q in range(m):
                if not swing[q]:
                    continue
                for d, wgt in zip(range(-SPREAD, SPREAD + 1), bell):
                    j = (q + d) % m if loop else q + d
                    if 0 <= j < m and swing[j] and not any(not swing[(q + e * np.sign(d)) % m if loop else min(max(q + e * np.sign(d), 0), m - 1)] for e in range(1, abs(d) + 1)):
                        curve[j] = max(curve[j], want[q] * wgt)
            if loop:
                curve[-1] = curve[0]
            lift = curve
            for q in range(n):
                if lift[q] <= 0.0:
                    out_R[q] = base_R[q].copy()
                    continue
                out_R[q] = raise_leg(sk, W0[q], base_R[q], ch, lift[q])
            if loop:
                out_R[-1] = out_R[0].copy()
        TRq = [(TR[q][0], None) for q in range(n)]
        low = fx.paw_low(TRq, out_R, side)
        report[side] = {"stances": [len(r) for r in runs], "swing_low_m": round(float(low[swing].min()), 4) if swing.any() else None,
                        "stance_low_m": round(float(low[~swing].min()), 4) if (~swing).any() else None}
        if verbose:
            print("  %s %s stances %s, swing lowest %+.4f, stance lowest %+.4f" % (clip, side, report[side]["stances"],
                  report[side]["swing_low_m"] or 0.0, report[side]["stance_low_m"] or 0.0))
    fx.result = getattr(fx, "result", {})
    fx.result[clip] = out_R
    return report


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in sys.argv[1:] if a.startswith("--"))
    fx = Fixer(args[0], args[1], args[2])
    clips = opts.get("clips", "walk,run").split(",")
    sides = opts.get("legs", "Hind_L,Hind_R").split(",")
    clear = float(opts.get("clear", CLEAR))
    global LOCK
    LOCK = bool(opts.get("lock"))
    global RELEASE
    RELEASE = float(opts.get("release", 0.0))
    reports = {c: fix(fx, c, sides, clear) for c in clips}
    if opts.get("write"):
        fx.write(args[0])
        print("WROTE", args[0])
    if opts.get("report"):
        json.dump(reports, open(opts["report"], "w"), indent=1)


if __name__ == "__main__":
    main()
