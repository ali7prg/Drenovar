"""Fit an existing game skeleton onto a posed Tripo mesh.

Given the old rig (rest pose, metres, work frame = glTF frame) and a few landmark joints placed
on the new mesh (its own pose), derive:
  * J[b]      fitted head position of every joint (metres),
  * R[b]      alignment rotation (fitted world rotation = R[b] @ rest world rotation),
  * t_new[b]  new rest local translations (old rest local rotations are kept),
so that the old animation rotation tracks drive the new mesh, and inverse bind matrices
inv([R[b] @ Wrest[b] | J[b]]) bind the mesh in its own (Tripo) pose.
"""
import numpy as np


def unit(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def rot_between(a, b):
    a, b = unit(a), unit(b)
    v = np.cross(a, b); c = float(np.dot(a, b))
    if c < -0.999999:
        axis = unit(np.cross(a, [1, 0, 0] if abs(a[0]) < 0.9 else [0, 1, 0]))
        return axis_angle(axis, np.pi)
    vx = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
    return np.eye(3) + vx + vx @ vx * (1.0 / (1.0 + c))


def axis_angle(axis, ang):
    axis = unit(np.asarray(axis, float))
    K = np.array([[0, -axis[2], axis[1]], [axis[2], 0, -axis[0]], [-axis[1], axis[0], 0]])
    return np.eye(3) + np.sin(ang) * K + (1 - np.cos(ang)) * K @ K


def frame(u, v):
    e1 = unit(np.asarray(u, float)); e2 = unit(np.asarray(v, float) - np.dot(v, e1) * e1); e3 = np.cross(e1, e2)
    return np.stack([e1, e2, e3], 1)


def twist_to(R, axis, v_from, v_to):
    """Rotate R about `axis` (world, already aligned) so that R-mapped v_from best matches v_to."""
    axis = unit(axis)
    a = R @ v_from
    a = a - np.dot(a, axis) * axis; b = np.asarray(v_to, float) - np.dot(v_to, axis) * axis
    if np.linalg.norm(a) < 1e-6 or np.linalg.norm(b) < 1e-6:
        return R
    a, b = unit(a), unit(b)
    ang = np.arctan2(np.dot(np.cross(a, b), axis), np.dot(a, b))
    return axis_angle(axis, ang) @ R


class Fit:
    def __init__(self, sk, landmarks, bone_of, tails=None, frames=None, twists=None, primary=None, length_scale=None, no_align=(), ref_world=None):
        """sk: gltfio.Skeleton (old rest). landmarks: {lm_name: xyz metres}. bone_of: {lm_name: bone}.
        tails: {bone: lm_name} direction targets for leaf / overridden bones.
        frames: {bone: {"old": (u, v), "new": (u, v)}} full rotation from two vectors (u exact).
        twists: {bone: {"old": v, "new": v}} twist about the bone direction after alignment.
        primary: {bone: child_bone} explicit direction child."""
        self.sk = sk
        n = len(sk.names)
        # reference pose the Tripo bind corresponds to: the rest pose, or a standing clip frame
        refw = sk.world if ref_world is None else ref_world
        self.rest_rot = refw[:, :3, :3]
        self.rest_pos = refw[:, :3, 3]
        self.ref_world = refw
        self.lm_bone = {}
        for lm, b in bone_of.items():
            if lm in landmarks:
                self.lm_bone[sk.index[b]] = np.asarray(landmarks[lm], float)
        self.tails = {sk.index[b]: np.asarray(landmarks[t], float) for b, t in (tails or {}).items() if t in landmarks}
        self.frames = {sk.index[b]: v for b, v in (frames or {}).items()}
        self.twists = {sk.index[b]: v for b, v in (twists or {}).items()}
        self.primary = {sk.index[b]: sk.index[c] for b, c in (primary or {}).items()}
        self.no_align = {sk.index[b] for b in no_align if b in sk.index}
        # global length scale: mean ratio over landmarked parent/child pairs
        if length_scale is None:
            ratios = []
            for i, p in self.lm_bone.items():
                for j, q in self.lm_bone.items():
                    if self.sk.parent[j] == i or (self.sk.parent[j] >= 0 and self.sk.parent[self.sk.parent[j]] == i):
                        d0 = np.linalg.norm(self.rest_pos[j] - self.rest_pos[i])
                        if d0 > 0.05:
                            ratios.append(np.linalg.norm(q - p) / d0)
            length_scale = float(np.median(ratios)) if ratios else 1.0
        self.k = length_scale
        self.solve()

    def descendants_landmarked(self, i):
        """Nearest landmarked descendant on the main chain (BFS)."""
        sk = self.sk
        frontier = [(i, 0)]
        best = None
        while frontier:
            b, d = frontier.pop(0)
            for c in sk.children[b]:
                if c in self.lm_bone:
                    if best is None or d + 1 < best[1]:
                        best = (c, d + 1)
                else:
                    frontier.append((c, d + 1))
            if best and frontier and frontier[0][1] >= best[1]:
                break
        return best[0] if best else None

    def solve(self):
        sk = self.sk
        n = len(sk.names)
        J = [None] * n
        R = [None] * n
        for i in sk.order:
            p = sk.parent[i]
            Rin = R[p] if p >= 0 else np.eye(3)
            # ---- position
            if i in self.lm_bone:
                J[i] = self.lm_bone[i]
            else:
                same = [j for j in self.lm_bone if np.linalg.norm(self.rest_pos[j] - self.rest_pos[i]) < 1e-3]
                if same:
                    J[i] = self.lm_bone[same[0]]
                else:
                    d = self.descendants_landmarked(i)
                    if p >= 0 and d is not None:
                        a0, b0, j0 = self.rest_pos[p], self.rest_pos[d], self.rest_pos[i]
                        a1, b1 = J[p], self.lm_bone[d]
                        ab0 = b0 - a0
                        s = float(np.dot(j0 - a0, ab0) / max(np.dot(ab0, ab0), 1e-12))
                        off = (j0 - a0) - s * ab0
                        Ra = rot_between(ab0, b1 - a1) if np.linalg.norm(b1 - a1) > 1e-9 else Rin
                        scale = np.linalg.norm(b1 - a1) / max(np.linalg.norm(ab0), 1e-9)
                        J[i] = a1 + s * (b1 - a1) + Ra @ off * scale
                    elif p < 0 and d is not None:
                        J[i] = self.lm_bone[d] + (self.rest_pos[i] - self.rest_pos[d]) * self.k
                    else:
                        J[i] = J[p] + Rin @ (self.rest_pos[i] - self.rest_pos[p]) * self.k
            # ---- rotation
            Ri = Rin
            if i in self.no_align:
                pass
            elif i in self.frames:
                f = self.frames[i]
                Ri = np.asarray(f["R"], float) if "R" in f else frame(*f["new"]) @ frame(*f["old"]).T
            else:
                target = None; d_rest = None
                if i in self.tails:
                    target = self.tails[i]
                    d_rest = self._rest_tail(i)
                else:
                    c = self.primary.get(i)
                    if c is None:
                        kids = [c for c in sk.children[i] if np.linalg.norm(self.rest_pos[c] - self.rest_pos[i]) > 1e-3]
                        if kids:
                            c = max(kids, key=lambda c: np.linalg.norm(self.rest_pos[c] - self.rest_pos[i]))
                    if c is not None:
                        d_rest = self.rest_pos[c] - self.rest_pos[i]
                        target = self._fitted_pos(c, J, i, Rin)
                if target is not None and d_rest is not None and np.linalg.norm(target - J[i]) > 1e-6:
                    Ri = rot_between(Rin @ d_rest, target - J[i]) @ Rin
                    if i in self.twists:
                        tw = self.twists[i]
                        Ri = twist_to(Ri, target - J[i], np.asarray(tw["old"], float), np.asarray(tw["new"], float))
            R[i] = Ri
        self.J = np.array(J); self.R = np.array(R)
        # fitted world rotations and new rest local translations
        self.Wfit = np.einsum("nij,njk->nik", self.R, self.rest_rot)
        t_new = np.zeros((n, 3))
        for i in range(n):
            p = sk.parent[i]
            if p >= 0:
                # the bone offset in the parent's frame of the reference pose == in any pose (rigid)
                t_new[i] = self.Wfit[p].T @ (self.J[i] - self.J[p])
            else:
                B = sk.base[i]
                t_new[i] = np.linalg.inv(B[:3, :3]) @ (self.J[i] - B[:3, 3])
        self.t_new = t_new

    def _rest_tail(self, i):
        # direction of the old bone toward its main child (or along its own +Y for leaves)
        kids = [c for c in self.sk.children[i] if np.linalg.norm(self.rest_pos[c] - self.rest_pos[i]) > 1e-3]
        if kids:
            c = max(kids, key=lambda c: np.linalg.norm(self.rest_pos[c] - self.rest_pos[i]))
            return self.rest_pos[c] - self.rest_pos[i]
        return self.rest_rot[i] @ np.array([0, 1, 0])

    def _fitted_pos(self, c, J, i, Rin):
        if c in self.lm_bone:
            return self.lm_bone[c]
        # a descendant not yet solved: predict it the same way solve() will (interpolated / rigid)
        d = self.descendants_landmarked(c)
        if d is not None:
            a0, b0, j0 = self.rest_pos[i], self.rest_pos[d], self.rest_pos[c]
            a1, b1 = J[i], self.lm_bone[d]
            ab0 = b0 - a0
            s = float(np.dot(j0 - a0, ab0) / max(np.dot(ab0, ab0), 1e-12))
            off = (j0 - a0) - s * ab0
            scale = np.linalg.norm(b1 - a1) / max(np.linalg.norm(ab0), 1e-9)
            return a1 + s * (b1 - a1) + rot_between(ab0, b1 - a1) @ off * scale
        return None

    def bind_matrices(self):
        n = len(self.sk.names)
        B = np.tile(np.eye(4), (n, 1, 1))
        B[:, :3, :3] = self.Wfit; B[:, :3, 3] = self.J
        return B

    def new_rest_world(self):
        return self.sk.fk(self.t_new, self.sk.r)
