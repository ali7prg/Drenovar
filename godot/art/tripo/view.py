"""Orthographic views of a prepared mesh (work frame) with a metric grid and optional
landmarks / bone segments, for placing joints by eye.

blender-python -I view.py -- <mesh.npz> <albedo.png> <out_prefix> [landmarks.json] [views=front,side]
landmarks.json: {"points": {name: [x,y,z]}, "bones": [[a,b],...]}  (work-frame units)
"""
import bpy, sys, os, json, math
import numpy as np
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
npz, albedo, prefix = args[0], args[1], args[2]
lm = json.load(open(args[3])) if len(args) > 3 and args[3] != "-" else {"points": {}, "bones": []}
views = (args[4] if len(args) > 4 else "front,side").split(",")
scale = float(args[5]) if len(args) > 5 else 1.0
clip = args[6] if len(args) > 6 else ""   # e.g. "x<0.16,z>-0.2": keep faces whose vertices all satisfy
res = 1100

d = np.load(npz)
V, F, UV = d["V"] * scale, d["F"], d["UV"]
if clip:
    keep = np.ones(len(V), bool)
    for c in clip.split(","):
        ax = "xyz".index(c[0]); op = c[1]; val = float(c[2:])
        keep &= (V[:, ax] < val) if op == "<" else (V[:, ax] > val)
    fm = keep[F].all(1)
    F, UV = F[fm], UV[fm]
bpy.ops.wm.read_factory_settings(use_empty=True)
me = bpy.data.meshes.new("m")
VB = np.stack([V[:, 0], -V[:, 2], V[:, 1]], 1)
me.vertices.add(len(VB)); me.vertices.foreach_set("co", VB.reshape(-1))
me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1))
me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
uvl = me.uv_layers.new(); uvl.data.foreach_set("uv", UV.reshape(-1))
me.update()
ob = bpy.data.objects.new("m", me); bpy.context.scene.collection.objects.link(ob)
mat = bpy.data.materials.new("t")
nt = mat.node_tree
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load(albedo)
nt.links.new(tex.outputs[0], nt.nodes["Principled BSDF"].inputs[0])
me.materials.append(mat)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'
sc.display.shading.light = 'FLAT'
sc.display.shading.color_type = 'TEXTURE'
sc.render.resolution_x = res; sc.render.resolution_y = res
mn, mx = V.min(0), V.max(0)
c = (mn + mx) / 2
span = float((mx - mn).max()) * 1.08
cam_d = bpy.data.cameras.new("c"); cam_d.type = 'ORTHO'; cam_d.ortho_scale = span
cam = bpy.data.objects.new("c", cam_d); sc.collection.objects.link(cam); sc.camera = cam
# view: (camera direction in W, image-right axis in W, image-up axis in W)
VIEWS = {"front": ((0, 0, 1), (1, 0, 0), (0, 1, 0)), "side": ((1, 0, 0), (0, 0, -1), (0, 1, 0)),
         "back": ((0, 0, -1), (-1, 0, 0), (0, 1, 0)), "rside": ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
         "top": ((0, 1, 0), (1, 0, 0), (0, 0, -1))}
from PIL import Image, ImageDraw
def w2b(p): return Vector((p[0], -p[2], p[1]))
for name in views:
    dirw, rw, uw = [np.array(x, float) for x in VIEWS[name]]
    pos = c + dirw * span * 3
    cam.location = w2b(pos)
    cam.rotation_euler = (w2b(c) - w2b(pos)).to_track_quat('-Z', 'Y' if name != "top" else 'Y').to_euler()
    if name == "top":
        from mathutils import Matrix
        m = Matrix((w2b(rw), w2b(-uw), w2b(dirw))).transposed()  # camera X=right, Y=up, Z=back
        m = Matrix(((rw[0], -uw[0]*0, 0), (0, 0, 0), (0, 0, 0)))
        cam.rotation_euler = (0, 0, 0)  # looking down -Z_b, up = +Y_b = -Z_W
    out = f"{prefix}_{name}.png"
    sc.render.filepath = out
    bpy.ops.render.render(write_still=True)
    im = Image.open(out).convert("RGB"); dr = ImageDraw.Draw(im)
    ppu = res / span
    cx, cy = float(np.dot(c, rw)), float(np.dot(c, uw))
    def px(p):
        p = np.array(p, float)
        return (res / 2 + (np.dot(p, rw) - cx) * ppu, res / 2 - (np.dot(p, uw) - cy) * ppu)
    step = 0.02 if span < 1.5 * scale else 0.1
    lo_r, hi_r = cx - span / 2, cx + span / 2
    lo_u, hi_u = cy - span / 2, cy + span / 2
    k0 = math.floor(lo_r / step)
    for k in range(k0, int(hi_r / step) + 2):
        x = res / 2 + (k * step - cx) * ppu
        major = k % 5 == 0
        dr.line([(x, 0), (x, res)], fill=(90, 160, 255) if major else (40, 60, 90), width=1)
        if major: dr.text((x + 2, 2), f"{k*step:+.2f}", fill=(120, 180, 255))
    k0 = math.floor(lo_u / step)
    for k in range(k0, int(hi_u / step) + 2):
        y = res / 2 - (k * step - cy) * ppu
        major = k % 5 == 0
        dr.line([(0, y), (res, y)], fill=(90, 160, 255) if major else (40, 60, 90), width=1)
        if major: dr.text((2, y + 2), f"{k*step:+.2f}", fill=(120, 180, 255))
    pts = lm.get("points", {})
    for a, b in lm.get("bones", []):
        if a in pts and b in pts:
            dr.line([px(pts[a]), px(pts[b])], fill=(255, 230, 0), width=3)
    for k, p in pts.items():
        x, y = px(p)
        col = (255, 60, 60) if k.endswith(".L") or k.endswith("L") else ((60, 255, 60) if k.endswith(".R") else (255, 0, 255))
        dr.ellipse([x - 5, y - 5, x + 5, y + 5], fill=col)
        dr.text((x + 7, y - 6), k, fill=(255, 255, 255))
    dr.text((res - 200, res - 20), f"{name}: right={tuple(rw.astype(int))} up={tuple(uw.astype(int))}", fill=(255, 255, 0))
    im.save(out)
print("VIEW done")
