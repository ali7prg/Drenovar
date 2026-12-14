"""Orthographic views of the oriented Kornelom mesh with a metric grid (and optional joint markers).

blender-python -I kview.py -- <mesh.npz> <albedo> <out.png> [joints.json] [size=700] [span=6.0]
Views: side from +Z (front to the right), front from +X, top from +Y (front to the right), back from -X.
"""
import bpy, sys, os, json, math
import numpy as np
from mathutils import Vector
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import kcommon
Image.MAX_IMAGE_PIXELS = None

args = sys.argv[sys.argv.index("--") + 1:]
npz, tex, out = args[0], args[1], args[2]
joints = json.load(open(args[3])) if len(args) > 3 and args[3] != "-" else {}
size = int(args[4]) if len(args) > 4 else 700
span = float(args[5]) if len(args) > 5 else 6.0
V, F, UV, s = kcommon.load_world(npz)
if os.environ.get("KV_POSED"):
    V = np.load(os.environ["KV_POSED"])["V"]

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'; sc.display.shading.light = 'STUDIO'; sc.display.shading.color_type = 'TEXTURE'
sc.render.resolution_x = sc.render.resolution_y = size
world = bpy.data.worlds.new("w"); sc.world = world; world.color = (0.32, 0.34, 0.36)
me = bpy.data.meshes.new("m"); PB = np.stack([V[:, 0], -V[:, 2], V[:, 1]], 1)
me.vertices.add(len(PB)); me.vertices.foreach_set("co", PB.reshape(-1))
me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1))
me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
uvl = me.uv_layers.new(); uvl.data.foreach_set("uv", UV.reshape(-1)); me.update()
if os.environ.get("KV_LABELS"):
    # colour by skin weights (blended palette colours) and mark the joints
    import rigdef
    Wl = np.load(os.environ["KV_LABELS"])["W"]
    import colorsys
    pal = np.array([colorsys.hsv_to_rgb((i * 0.618034) % 1.0, 0.85 if i % 2 else 0.55, 1.0 if i % 3 else 0.7) for i in range(Wl.shape[1])])
    LEGEND = [(nm, pal[i]) for i, nm in enumerate(rigdef.NAMES)]
    col = np.ones((len(V), 4)); col[:, :3] = Wl @ pal
    ca = me.color_attributes.new("c", 'FLOAT_COLOR', 'POINT'); ca.data.foreach_set("color", col.reshape(-1)); me.update()
    sc.display.shading.color_type = 'VERTEX'
    joints = {n: rigdef.HEAD[i].tolist() for i, n in enumerate(rigdef.NAMES) if not n.startswith("Root_") or n.endswith("_01")}
mat = bpy.data.materials.new("t"); nt = mat.node_tree
t = nt.nodes.new("ShaderNodeTexImage"); t.image = bpy.data.images.load(tex)
nt.links.new(t.outputs[0], nt.nodes["Principled BSDF"].inputs[0]); me.materials.append(mat)
ob = bpy.data.objects.new("m", me); sc.collection.objects.link(ob)
cd = bpy.data.cameras.new("c"); cd.type = 'ORTHO'; cd.ortho_scale = span
cam = bpy.data.objects.new("c", cd); sc.collection.objects.link(cam); sc.camera = cam
cy = 2.2
# view: (camera direction in work frame, image-right axis (work), image-up axis (work))
VIEWS = {"side+Z": ((0, 0, 1), (1, 0, 0), (0, 1, 0)), "front+X": ((1, 0, 0), (0, 0, -1), (0, 1, 0)),
         "top": ((0, 1, 0), (1, 0, 0), (0, 0, -1)), "back-X": ((-1, 0, 0), (0, 0, 1), (0, 1, 0))}
if os.environ.get("KV_SET") == "b":
    VIEWS = {"side-Z": ((0, 0, -1), (-1, 0, 0), (0, 1, 0)), "q45": ((0.7071, 0, -0.7071), (-0.7071, 0, -0.7071), (0, 1, 0)),
             "q135": ((-0.7071, 0, -0.7071), (-0.7071, 0, 0.7071), (0, 1, 0)), "q-45": ((0.7071, 0, 0.7071), (0.7071, 0, -0.7071), (0, 1, 0))}
ims = []
for name, (dw, rw, uw) in VIEWS.items():
    c = np.array([0, cy, 0]) if name != "top" else np.array([0, 0, 0])
    cb = Vector((c[0], -c[2], c[1]))
    db = Vector((dw[0], -dw[2], dw[1]))
    ub = Vector((uw[0], -uw[2], uw[1]))
    cam.location = cb + db * 20
    cam.rotation_euler = (-db).to_track_quat('-Z', 'Y').to_euler() if name != "top" else (0, 0, 0)
    if name == "top":
        cam.rotation_euler = (0, 0, 0)  # looking down -Z_b, image up = +Y_b = work -Z
    sc.render.filepath = out + "_tmp.png"; bpy.ops.render.render(write_still=True)
    im = Image.open(out + "_tmp.png").convert("RGB"); dr = ImageDraw.Draw(im)
    rw = np.array(rw, float); uw = np.array(uw, float)
    def px(p):
        p = np.asarray(p, float) - c
        return (size / 2 + (p @ rw) / span * size, size / 2 - (p @ uw) / span * size)
    for k in range(-12, 13):
        v = k * 0.5
        col = (90, 90, 90) if k % 2 else (150, 150, 150)
        a = px(c + rw * v - uw * 20); b = px(c + rw * v + uw * 20)
        if name == "top": a = px(rw * v - uw * 20); b = px(rw * v + uw * 20)
        dr.line([a, b], fill=col, width=1)
        if name != "top":
            y0 = px(np.array([0, v, 0]))[1]
            dr.line([(0, y0), (size, y0)], fill=col, width=1)
            if k % 2 == 0: dr.text((2, y0 - 10), "y%g" % v, fill=(255, 255, 0))
        else:
            y0 = px(-uw * v)[1]
            dr.line([(0, y0), (size, y0)], fill=col, width=1)
        if k % 2 == 0: dr.text((a[0] + 2, size - 12), "%g" % v, fill=(255, 255, 0))
    for jn, p in joints.items():
        q = px(p)
        dr.ellipse([q[0] - 4, q[1] - 4, q[0] + 4, q[1] + 4], outline=(255, 40, 40), width=2)
        dr.text((q[0] + 5, q[1] - 5), jn, fill=(255, 120, 120))
    dr.text((5, 5), name, fill=(255, 0, 0))
    ims.append(im)
sheet = Image.new("RGB", (size * 2 + (170 if os.environ.get("KV_LABELS") else 0), size * 2), (40, 40, 40))
for i, im in enumerate(ims):
    sheet.paste(im, ((i % 2) * size, (i // 2) * size))
if os.environ.get("KV_LABELS"):
    dl = ImageDraw.Draw(sheet)
    for k, (nm, c3) in enumerate(LEGEND):
        col = tuple(int(255 * v) for v in c3)
        dl.rectangle([size * 2 + 6, 10 + k * 18, size * 2 + 22, 24 + k * 18], fill=col)
        dl.text((size * 2 + 28, 12 + k * 18), nm, fill=(230, 230, 230))
sheet.save(out); os.remove(out + "_tmp.png")
print("KVIEW", out, "scale", s, "bbox", V.min(0).round(2), V.max(0).round(2))
