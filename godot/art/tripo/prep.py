"""Load a Tripo FBX (static mesh + one packed albedo) into the DRENOVAR work frame.

Work frame W = glTF frame: +Y up; humans face +Z (their left at +X), creatures face +X.
Both kinds of Tripo exports face +X (Blender) / +Y (Blender) respectively, so one -90 deg
turn about Blender Z brings either into the convention (humans: +X_b -> -Y_b = +Z_W;
creatures: +Y_b -> +X_b = +X_W). The mesh is put on the floor (min y = 0) and centred
in x/z on its bounding box; units stay Tripo's (largest extent = 1).

blender-python -I prep.py -- <in.fbx> <out_dir>   -> out_dir/mesh.npz, out_dir/albedo.jpg
"""
import bpy, sys, os, math
import numpy as np
from mathutils import Matrix

args = sys.argv[sys.argv.index("--") + 1:]
src, out = args[0], args[1]
turn = float(args[2]) if len(args) > 2 else -90.0  # degrees about Blender Z (Mounted_Knight: 0)
os.makedirs(out, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=src)
ob = [o for o in bpy.data.objects if o.type == 'MESH'][0]
me = ob.data
me.transform(ob.matrix_world)
me.transform(Matrix.Rotation(math.radians(turn), 4, 'Z'))
me.calc_loop_triangles()
n = len(me.vertices)
co = np.empty(n * 3, np.float64); me.vertices.foreach_get("co", co); co = co.reshape(-1, 3)
# Blender (x, y, z) -> W (x, z, -y)
V = np.stack([co[:, 0], co[:, 2], -co[:, 1]], 1)
V[:, 1] -= V[:, 1].min()
c = (V.min(0) + V.max(0)) / 2
V[:, 0] -= c[0]; V[:, 2] -= c[2]
tris = me.loop_triangles
F = np.empty(len(tris) * 3, np.int64); tris.foreach_get("vertices", F); F = F.reshape(-1, 3)
L = np.empty(len(tris) * 3, np.int64); tris.foreach_get("loops", L); L = L.reshape(-1, 3)
uv = np.empty(len(me.loops) * 2, np.float64); me.uv_layers.active.data.foreach_get("uv", uv); uv = uv.reshape(-1, 2)
UV = uv[L]  # (tris, 3, 2), Blender convention (v up)
img = [i for i in bpy.data.images if i.size[0] > 0][0]
img.filepath_raw = os.path.join(out, "albedo.png")
img.file_format = 'PNG'
img.save()
np.savez_compressed(os.path.join(out, "mesh.npz"), V=V, F=F, UV=UV)
print("PREP", os.path.basename(src), "verts", n, "tris", len(F), "bbox", V.min(0).round(3), V.max(0).round(3))
