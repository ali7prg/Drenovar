"""Skin weights for a posed Tripo mesh against a fitted skeleton (Blender bone-heat on a voxel proxy),
decimation with UV-seam protection, and weight transfer / smoothing (numpy + scipy)."""
import bpy, bmesh
import numpy as np
from scipy.spatial import cKDTree


def new_mesh(name, V, F, UV=None):
    me = bpy.data.meshes.new(name)
    me.vertices.add(len(V)); me.vertices.foreach_set("co", np.asarray(V, np.float64).reshape(-1))
    me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", np.asarray(F).reshape(-1))
    me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
    if UV is not None:
        uvl = me.uv_layers.new(name="UV"); uvl.data.foreach_set("uv", np.asarray(UV, np.float64).reshape(-1))
    me.update(); me.validate()
    ob = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(ob)
    return ob


def read_mesh(ob):
    me = ob.data
    me.calc_loop_triangles()
    n = len(me.vertices)
    V = np.empty(n * 3); me.vertices.foreach_get("co", V); V = V.reshape(-1, 3)
    t = me.loop_triangles
    F = np.empty(len(t) * 3, np.int64); t.foreach_get("vertices", F); F = F.reshape(-1, 3)
    L = np.empty(len(t) * 3, np.int64); t.foreach_get("loops", L); L = L.reshape(-1, 3)
    UV = None
    if me.uv_layers:
        uv = np.empty(len(me.loops) * 2); me.uv_layers[0].data.foreach_get("uv", uv); UV = uv.reshape(-1, 2)[L]
    return V, F, UV


def decimate(V, F, UV, target_tris, name="dec"):
    """Quadric collapse with UV islands marked as seams (seam vertices only slide along seams)."""
    ob = new_mesh(name, V, F, UV)
    if target_tris >= len(F):
        return read_mesh(ob)
    bpy.context.view_layer.objects.active = ob
    for o in bpy.context.view_layer.objects: o.select_set(o == ob)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.select_all(action='SELECT')
    bpy.ops.uv.seams_from_islands(mark_seams=True)
    bpy.ops.object.mode_set(mode='OBJECT')
    mod = ob.modifiers.new("d", 'DECIMATE')
    mod.decimate_type = 'COLLAPSE'
    mod.ratio = target_tris / len(F)
    mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier="d")
    return read_mesh(ob)


def armature(name, J, tails, parents, deform):
    arm = bpy.data.armatures.new(name)
    ob = bpy.data.objects.new(name, arm); bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    for o in bpy.context.view_layer.objects: o.select_set(o == ob)
    bpy.ops.object.mode_set(mode='EDIT')
    ebs = []
    for i in range(len(J)):
        eb = arm.edit_bones.new(f"b{i:03d}")
        eb.head = J[i]; eb.tail = tails[i]
        eb.use_deform = bool(deform[i])
        ebs.append(eb)
    for i, p in enumerate(parents):
        if p >= 0: ebs[i].parent = ebs[p]
    bpy.ops.object.mode_set(mode='OBJECT')
    return ob


def heat_weights(V, F, J, tails, parents, deform, voxel=0.008, smooth_iters=0):
    """Bone-heat weights computed on a watertight voxel proxy of (V, F); returns proxy V and W (n, bones)."""
    src = new_mesh("proxy", V, F)
    mod = src.modifiers.new("r", 'REMESH'); mod.mode = 'VOXEL'; mod.voxel_size = voxel; mod.use_smooth_shade = True
    bpy.context.view_layer.objects.active = src
    bpy.ops.object.modifier_apply(modifier="r")
    # bone heat fails on the whole mesh when a loose island cannot be solved: keep the big islands only
    bm = bmesh.new(); bm.from_mesh(src.data)
    bm.verts.ensure_lookup_table()
    seen = set(); islands = []
    for v in bm.verts:
        if v.index in seen: continue
        stack = [v]; isl = []; seen.add(v.index)
        while stack:
            a = stack.pop(); isl.append(a)
            for e in a.link_edges:
                b = e.other_vert(a)
                if b.index not in seen:
                    seen.add(b.index); stack.append(b)
        islands.append(isl)
    biggest = max(len(i) for i in islands)
    kill = [v for isl in islands if len(isl) < max(200, biggest * 0.002) for v in isl]
    bmesh.ops.delete(bm, geom=kill, context='VERTS')
    bm.to_mesh(src.data); bm.free(); src.data.update()
    print("HEAT islands", len(islands), "removed verts", len(kill))
    arm = armature("fitrig", J, tails, parents, deform)
    for o in bpy.context.view_layer.objects: o.select_set(o in (src, arm))
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.parent_set(type='ARMATURE_AUTO')
    PV, _, _ = read_mesh(src)
    nb = len(J)
    W = np.zeros((len(PV), nb), np.float32)
    gi = {g.index: int(g.name[1:]) for g in src.vertex_groups}
    for v in src.data.vertices:
        for g in v.groups:
            if g.group in gi: W[v.index, gi[g.group]] = g.weight
    empty = W.sum(1) < 1e-6
    print("HEAT proxy verts", len(PV), "unweighted", int(empty.sum()))
    if empty.mean() > 0.5:
        # bone heat failed: inverse distance to the deforming bone segments (fallback only)
        D = np.stack([_seg(PV, np.asarray(J[b]), np.asarray(tails[b])) if deform[b] else np.full(len(PV), 9.0) for b in range(len(J))], 1)
        idx = np.argsort(D, 1)[:, :3]
        w = 1.0 / np.maximum(np.take_along_axis(D, idx, 1), 0.01) ** 4
        W = np.zeros_like(W); np.put_along_axis(W, idx, (w / w.sum(1, keepdims=True)).astype(np.float32), 1)
        print("HEAT fallback: inverse distance")
    return PV, W

def _seg(P, a, b):
    ab = b - a; t = np.clip(((P - a) @ ab) / max(ab @ ab, 1e-12), 0, 1)
    return np.linalg.norm(P - (a + np.outer(t, ab)), axis=1)


def transfer(PV, PW, V, k=6):
    tree = cKDTree(PV)
    d, idx = tree.query(V, k=k)
    w = 1.0 / np.maximum(d, 1e-5) ** 2
    W = (PW[idx] * w[..., None]).sum(1) / w.sum(1)[:, None]
    # vertices whose neighbours are all unweighted: nearest weighted proxy vertex
    bad = W.sum(1) < 1e-4
    if bad.any():
        ok = PW.sum(1) > 1e-4
        t2 = cKDTree(PV[ok]); _, j = t2.query(V[bad])
        W[bad] = PW[ok][j]
    return W


def smooth(W, F, n, iters=2, lam=0.5, frozen=None):
    E = np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]])
    E = np.concatenate([E, E[:, ::-1]])
    deg = np.bincount(E[:, 0], minlength=n).astype(np.float32)
    for _ in range(iters):
        acc = np.zeros_like(W)
        np.add.at(acc, E[:, 0], W[E[:, 1]])
        avg = acc / np.maximum(deg, 1)[:, None]
        Wn = (1 - lam) * W + lam * avg
        if frozen is not None:
            Wn[frozen] = W[frozen]
        W = Wn
    return W


def limit4(W):
    idx = np.argsort(-W, axis=1)[:, :4]
    w = np.take_along_axis(W, idx, 1)
    w = np.where(w < 0.01, 0, w)
    s = w.sum(1, keepdims=True)
    w = np.where(s > 0, w / np.maximum(s, 1e-9), np.array([1, 0, 0, 0], np.float32))
    return idx.astype(np.uint16), w.astype(np.float32)
