"""Filmstrips of the Kornelom runtime glTF (numpy LBS of one LOD, Blender Workbench, textured).

blender-python -I kpreview.py -- <kornelom_runtime.gltf> <out.png> clip[:frames]|clip@t1/t2/..,... [views=side,front] [cell=300] [lod=1]
One row per clip and view; each cell is labelled with the frame and the lowest point of the posed mesh (m).
Views (work frame, creature looks +X): side (from +Z, its right), left (from -Z), front (from +X), back, persp, top.
"""
import bpy, sys, os, math
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, os.path.dirname(HERE))
from gltfio import Gltf, Skeleton
from mathutils import Vector
from PIL import Image, ImageDraw

args = sys.argv[sys.argv.index("--") + 1:]
path, out, clipspec = args[0], args[1], args[2].split(",")
views = (args[3] if len(args) > 3 else "side,front").split(",")
cell = int(args[4]) if len(args) > 4 else 300
lod = int(args[5]) if len(args) > 5 else 1
gl = Gltf(path); g = gl.g; sk = Skeleton(gl)
IBM = gl.acc(g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
part = None
for n in g["nodes"]:
    if "mesh" in n and n["name"].endswith(f"_LOD{lod}"):
        pr = g["meshes"][n["mesh"]]["primitives"][0]; a = pr["attributes"]
        part = (gl.acc(a["POSITION"]).astype(np.float64), gl.acc(pr["indices"]).reshape(-1, 3), gl.acc(a["TEXCOORD_0"]),
                gl.acc(a["JOINTS_0"]).astype(np.int64), gl.acc(a["WEIGHTS_0"]).astype(np.float64),
                g["images"][g["textures"][g["materials"][pr["material"]]["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]["uri"])
anims = {a["name"]: a for a in g["animations"]}


def sample(a, t):
    T = sk.t.copy(); Rr = sk.r.copy()
    for ch in a["channels"]:
        node = ch["target"]["node"]
        if node not in sk.joint_nodes: continue
        i = sk.joint_nodes.index(node); s = a["samplers"][ch["sampler"]]
        times = gl.acc(s["input"]); vals = gl.acc(s["output"]).astype(np.float64)
        k = min(max(int(np.searchsorted(times, t)), 1), len(times) - 1)
        u = np.clip((t - times[k - 1]) / max(times[k] - times[k - 1], 1e-9), 0, 1)
        v = vals[k - 1] * (1 - u) + vals[k] * u
        if ch["target"]["path"] == "translation": T[i] = v
        else: Rr[i] = v / np.linalg.norm(v)
    return T, Rr


def posed(T, Rr):
    M = sk.fk(T, Rr) @ IBM
    P, F, UV, Jn, Wt, _ = part
    Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
    acc = np.zeros((len(P), 3))
    for k in range(4):
        acc += Wt[:, k:k + 1] * np.einsum("nij,nj->ni", M[Jn[:, k]], Ph)[:, :3]
    return acc


bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'; sc.display.shading.light = os.environ.get('PV_LIGHT', 'STUDIO'); sc.display.shading.color_type = 'TEXTURE'
sc.display.shading.show_shadows = True
sc.render.resolution_x = cell; sc.render.resolution_y = cell
world = bpy.data.worlds.new("w"); sc.world = world; world.color = (0.42, 0.45, 0.47)
mat = bpy.data.materials.new("t"); nt = mat.node_tree
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load(os.path.join(os.path.dirname(path), part[5]))
nt.links.new(tex.outputs[0], nt.nodes["Principled BSDF"].inputs[0])
gm = bpy.data.materials.new("g"); gm.diffuse_color = (0.33, 0.31, 0.26, 1)
# ground plane (y = 0)
gme = bpy.data.meshes.new("ground"); s = 9.0
gme.from_pydata([(-s, -s, 0), (s, -s, 0), (s, s, 0), (-s, s, 0)], [], [(0, 1, 2, 3)]); gme.materials.append(gm)
gob = bpy.data.objects.new("ground", gme); sc.collection.objects.link(gob)
cam_d = bpy.data.cameras.new("c"); cam = bpy.data.objects.new("c", cam_d); sc.collection.objects.link(cam); sc.camera = cam
cam_d.type = 'ORTHO'; span = float(os.environ.get("PV_SPAN", "8.0"))
cam_d.ortho_scale = span
DIRS = {"side": (0, 0, 1), "left": (0, 0, -1), "front": (1, 0, 0), "back": (-1, 0, 0), "persp": (0.8, 0.45, 0.75),
        "top": (0.0001, 1, 0.0), "frontleft": (0.75, 0.3, -0.65)}
me_obj = None
rows = []
tmp = os.path.join(os.path.dirname(out) or ".", "_kpv_tmp.png")
for spec in clipspec:
    times = None
    if "@" in spec:
        name, _, ts = spec.partition("@")
        times = [float(x) for x in ts.split("/")]
        nfr = len(times)
    else:
        name, _, nfr = spec.partition(":")
        nfr = int(nfr or 6)
    if name == "REST":
        frames = [(0.0, sk.t, sk.r)]
    else:
        a = anims[name if name in anims else "kornelom__" + name]; L = max(float(gl.acc(s_["input"]).max()) for s_ in a["samplers"])
        tl = times if times is not None else [L * f / max(nfr - 1, 1) for f in range(nfr)]
        frames = [(tt,) + sample(a, tt) for tt in tl]
        if os.environ.get("PV_LAST"):
            frames = frames[-int(os.environ["PV_LAST"]):]
    geo = [(t, posed(T, Rr)) for t, T, Rr in frames]
    for view in views:
        row = []
        for t, PW in geo:
            if me_obj is not None:
                bpy.data.objects.remove(me_obj)
            P, F, UV = PW, part[1], part[2]
            me = bpy.data.meshes.new("m")
            PB = np.stack([P[:, 0], -P[:, 2], P[:, 1]], 1)
            me.vertices.add(len(PB)); me.vertices.foreach_set("co", PB.reshape(-1))
            me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1))
            me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
            uvl = me.uv_layers.new(); uv = UV[F.reshape(-1)].astype(np.float64); uv[:, 1] = 1 - uv[:, 1]; uvl.data.foreach_set("uv", uv.reshape(-1))
            me.update(); me.materials.append(mat)
            me_obj = bpy.data.objects.new("m", me); sc.collection.objects.link(me_obj)
            c = np.array([float(os.environ.get("PV_CX", "-0.3")), 0.0, float(os.environ.get("PV_CY", "2.0"))])
            d = np.array(DIRS[view], float); d /= np.linalg.norm(d)
            db = Vector((d[0], -d[2], d[1]))
            cam.location = Vector(c) + db * 30
            up = 'Y' if view != "top" else 'Y'
            cam.rotation_euler = (-db).to_track_quat('-Z', up).to_euler()
            sc.render.filepath = tmp
            bpy.ops.render.render(write_still=True)
            im = Image.open(tmp).convert("RGB")
            dr = ImageDraw.Draw(im)
            miny = float(P[:, 1].min())
            if view not in ("top", "persp", "frontleft"):
                gy = cell / 2 - (0.0 - c[2]) / span * cell
                dr.line([(0, gy), (cell, gy)], fill=(70, 110, 60), width=1)
            dr.text((4, 4), f"{name} {view} t={t:.2f}", fill=(255, 255, 0))
            dr.text((4, 16), f"min y {miny:+.3f}", fill=(255, 90, 90) if miny < -0.12 else (200, 255, 200))
            row.append(im)
        rows.append(row)
W = max(len(r) for r in rows)
sheet = Image.new("RGB", (W * cell, len(rows) * cell), (30, 30, 30))
for y, r in enumerate(rows):
    for x, im in enumerate(r):
        sheet.paste(im, (x * cell, y * cell))
sheet.save(out)
if os.path.exists(tmp):
    os.remove(tmp)
print("PREVIEW", out)
