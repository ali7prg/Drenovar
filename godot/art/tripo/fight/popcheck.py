"""Pops in a clip (numpy only): per bone, the largest frame-to-frame turn (deg/frame) and the largest change of
that turn between frames (deg/frame^2, a snap); per joint the largest acceleration of its world position (m/s^2).

  python3 -I popcheck.py <runtime.gltf> clip [clip ...]
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from gaitcheck import Rig  # noqa: E402


def qang(a, b):
    return np.degrees(2 * np.arccos(np.clip(np.abs(np.einsum("ij,ij->i", a, b)), 0, 1)))


def main():
    rig = Rig(sys.argv[1])
    sk = rig.sk
    for clip in sys.argv[2:]:
        a = rig.anims[clip]
        times = rig.times(a)
        R, P = [], []
        for t in times:
            T, Rl = rig.local(a, t)
            R.append(Rl)
            P.append(sk.fk(T, Rl)[:, :3, 3])
        R, P = np.array(R), np.array(P)
        n = len(times)
        vel = np.array([qang(R[k], R[k - 1]) for k in range(1, n)])            # (n-1, J)
        snap = np.abs(np.diff(vel, axis=0)) if n > 2 else np.zeros((1, sk.t.shape[0]))
        acc = np.linalg.norm(P[2:] - 2 * P[1:-1] + P[:-2], axis=2) * 900.0 if n > 2 else np.zeros((1, 1))
        jv, js, ja = vel.max(0).argmax(), snap.max(0).argmax(), acc.max(0).argmax()
        print("%-22s turn %5.1f deg/f (%s f%d)  snap %5.1f deg/f2 (%s f%d)  joint acc %5.0f m/s2 (%s f%d)" % (
            clip, vel.max(), sk.names[jv], int(vel[:, jv].argmax()) + 1, snap.max(), sk.names[js],
            int(snap[:, js].argmax()) + 1, acc.max(), sk.names[ja], int(acc[:, ja].argmax()) + 1))


if __name__ == "__main__":
    main()
