"""Colour the bind mesh of a game glTF by dominant bone group (front/side views).
blender-python -I weightview.py -- file.gltf out.png"""
import bpy, sys, os
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from gltfio import Gltf, Skeleton
from mathutils import Vector
from PIL import Image
args = sys.argv[sys.argv.index("--") + 1:]
gl = Gltf(args[0]); sk = Skeleton(gl); g = gl.g
def group(n):
    side = 1 if n.endswith(".L") else (2 if n.endswith(".R") else 0)
    if any(k in n for k in ("upperarm", "lowerarm", "wrist", "finger")): return ["", "armL_upper", "armR_upper"][side] if ("upper" in n) else ["", "armL_lower", "armR_lower"][side]
    if any(k in n for k in ("clavicle", "shoulder")): return "shoulder"
    if any(k in n for k in ("upperleg", "pelvis")): return ["hip", "legL_up", "legR_up"][side]
    if any(k in n for k in ("lowerleg", "foot", "toe")): return ["", "legL_low", "legR_low"][side]
    if "neck" in n or "head" in n: return "head"
    if n in ("spine01", "spine02"): return "chest"
    return "belly"
COL = {"armL_upper": (1, 0.2, 0.2), "armL_lower": (1, 0.7, 0.2), "armR_upper": (0.2, 0.3, 1), "armR_lower": (0.2, 0.9, 1),
       "shoulder": (0.8, 0.2, 0.9), "hip": (0.5, 0.5, 0.1), "legL_up": (0.9, 0.9, 0.2), "legR_up": (0.2, 0.8, 0.2),
       "legL_low": (0.6, 0.4, 0.1), "legR_low": (0.1, 0.5, 0.3), "head": (1, 1, 1), "chest": (0.6, 0.6, 0.6), "belly": (0.35, 0.35, 0.35), "": (0, 0, 0)}
gname = [group(n) for n in sk.names]
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
for n in g["nodes"]:
    if "mesh" not in n: continue
    for p in g["meshes"][n["mesh"]]["primitives"]:
        a = p["attributes"]
        P = gl.acc(a["POSITION"]).astype(np.float64); F = gl.acc(p["indices"]).reshape(-1, 3)
        Jn = gl.acc(a["JOINTS_0"]); W = gl.acc(a["WEIGHTS_0"])
        cols = np.zeros((len(P), 4))
        for k in range(4):
            for i in range(len(P)):
                pass
        dom = Jn[np.arange(len(P)), W.argmax(1)]
        cols[:, :3] = np.array([COL[gname[j]] for j in dom]); cols[:, 3] = 1
        me = bpy.data.meshes.new("m")
        PB = np.stack([P[:, 0], -P[:, 2], P[:, 1]], 1)
        me.vertices.add(len(PB)); me.vertices.foreach_set("co", PB.reshape(-1))
        me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1).astype(np.int64))
        me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
        ca = me.color_attributes.new("c", 'FLOAT_COLOR', 'POINT'); ca.data.foreach_set("color", cols.reshape(-1))
        me.update()
        ob = bpy.data.objects.new("m", me); sc.collection.objects.link(ob)
sc.render.engine = 'BLENDER_WORKBENCH'; sc.display.shading.color_type = 'VERTEX'; sc.display.shading.light = 'STUDIO'
sc.render.resolution_x = 600; sc.render.resolution_y = 700
cd = bpy.data.cameras.new("c"); cam = bpy.data.objects.new("c", cd); sc.collection.objects.link(cam); sc.camera = cam
cd.type = 'ORTHO'; cd.ortho_scale = 2.1
ims = []
for d in [(0, -1, 0), (1, 0, 0), (0, 1, 0)]:
    c = Vector((0, 0, 0.95)); cam.location = c + Vector(d) * 6
    cam.rotation_euler = (c - cam.location).to_track_quat('-Z', 'Y').to_euler()
    sc.render.filepath = args[1] + "_tmp.png"; bpy.ops.render.render(write_still=True)
    ims.append(Image.open(args[1] + "_tmp.png").convert("RGB"))
out = Image.new("RGB", (1800, 700)); [out.paste(im, (i * 600, 0)) for i, im in enumerate(ims)]; out.save(args[1])
