"""Pose a game glTF with one of its clips (numpy LBS) and render filmstrips (Blender workbench).

blender-python -I preview.py -- <file.gltf> <out.png> clip[:frames],clip... [view=front|side|persp] [cell=360]
"""
import bpy, sys, os, json, math
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from gltfio import Gltf, Skeleton, quat_to_mat
from mathutils import Vector
from PIL import Image, ImageDraw

args = sys.argv[sys.argv.index("--") + 1:]
path, out, clips = args[0], args[1], args[2].split(",")
view = args[3] if len(args) > 3 else "persp"
cell = int(args[4]) if len(args) > 4 else 360
gl = Gltf(path); g = gl.g; sk = Skeleton(gl)
skin = g["skins"][0]
IBM = gl.acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
parts = []
for n in g["nodes"]:
    if "mesh" not in n: continue
    if os.environ.get("PV_NODE") and os.environ["PV_NODE"] not in n.get("name", ""): continue
    mat_ = g["materials"][g["meshes"][n["mesh"]]["primitives"][0].get("material", 0)]
    if "baseColorTexture" not in mat_.get("pbrMetallicRoughness", {}): continue
    im_ = g["images"][g["textures"][mat_["pbrMetallicRoughness"]["baseColorTexture"]["index"]]["source"]]
    if "uri" in im_:
        img = os.path.join(os.path.dirname(path), im_["uri"])
    else:
        bv = g["bufferViews"][im_["bufferView"]]
        img = os.path.join(os.path.dirname(out) or ".", "_pv_img" + (".jpg" if "jpeg" in im_["mimeType"] else ".png"))
        open(img, "wb").write(gl.blob[bv.get("byteOffset", 0): bv.get("byteOffset", 0) + bv["byteLength"]])
    for p in g["meshes"][n["mesh"]]["primitives"]:
        a = p["attributes"]
        parts.append((gl.acc(a["POSITION"]).astype(np.float64), gl.acc(p["indices"]).reshape(-1, 3), gl.acc(a["TEXCOORD_0"]) if not os.environ.get("PV_WEIGHTS") else None,
                      gl.acc(a["JOINTS_0"]).astype(np.int64), gl.acc(a["WEIGHTS_0"]).astype(np.float64)))
anims = {a["name"]: a for a in g.get("animations", [])}
WCOL = []
if os.environ.get("PV_WEIGHTS"):
    rng = np.random.default_rng(3); pal = rng.uniform(0.15, 1.0, (len(sk.names) + 8, 3))
    for P, F, UV, Jn, Wt in parts:
        dom = Jn[np.arange(len(P)), Wt.argmax(1)]
        c = np.ones((len(P), 4)); c[:, :3] = pal[dom]; WCOL.append(c)
    sc_dummy = None

def sample(a, t):
    T = sk.t.copy(); R = sk.r.copy()
    for ch in a["channels"]:
        node = ch["target"]["node"]
        if node not in sk.joint_nodes: continue
        i = sk.joint_nodes.index(node)
        s = a["samplers"][ch["sampler"]]
        times = gl.acc(s["input"]); vals = gl.acc(s["output"]).astype(np.float64)
        k = np.searchsorted(times, t) ; k = min(max(k, 1), len(times) - 1)
        u = np.clip((t - times[k - 1]) / max(times[k] - times[k - 1], 1e-9), 0, 1)
        v = vals[k - 1] * (1 - u) + vals[k] * u
        if ch["target"]["path"] == "translation": T[i] = v
        elif ch["target"]["path"] == "rotation": R[i] = v / np.linalg.norm(v)
    return T, R

def length(a):
    return max(float(gl.acc(s["input"]).max()) for s in a["samplers"])

def posed(T, R):
    Wd = sk.fk(T, R)
    M = Wd @ IBM
    out = []
    for P, F, UV, Jn, Wt in parts:
        Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
        acc = np.zeros((len(P), 3))
        for k in range(4):
            acc += Wt[:, k:k + 1] * np.einsum("nij,nj->ni", M[Jn[:, k]], Ph)[:, :3]
        out.append((acc, F, UV))
    return out

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = 'BLENDER_WORKBENCH'; sc.display.shading.light = 'STUDIO'; sc.display.shading.color_type = 'VERTEX' if os.environ.get("PV_WEIGHTS") else 'TEXTURE'
sc.render.resolution_x = cell; sc.render.resolution_y = cell
sc.view_settings.exposure = 1.3
sc.display.shading.show_cavity = False
world = bpy.data.worlds.new("w"); sc.world = world; world.color = (0.35, 0.37, 0.4)
mat = bpy.data.materials.new("t"); nt = mat.node_tree
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load(img)
nt.links.new(tex.outputs[0], nt.nodes["Principled BSDF"].inputs[0])
cam_d = bpy.data.cameras.new("c"); cam = bpy.data.objects.new("c", cam_d); sc.collection.objects.link(cam); sc.camera = cam
cam_d.type = 'ORTHO'
# ground grid line
def w2b(p): return (p[0], -p[2], p[1])
rows = []
for spec in clips:
    name, _, nfr = spec.partition(":")
    nfr = int(nfr or 6)
    if name == "REST":
        frames = [(sk.t, sk.r)]
    elif name == "BIND":
        frames = None
    else:
        a = anims[name]; L = length(a)
        fr_ = [float(x) for x in os.environ["PV_FRACS"].split(";")] if os.environ.get("PV_FRACS") else [f / max(nfr - 1, 1) for f in range(nfr)]
        frames = [sample(a, L * f) for f in fr_]
    row = []
    for fi, fr in enumerate(frames if frames is not None else [None]):
        for o in list(bpy.data.objects):
            if o.type == 'MESH': bpy.data.objects.remove(o)
        geo = [(p[0], p[1], p[2]) for p in parts] if fr is None else posed(*fr)
        allp = []
        for P, F, UV in geo:
            me = bpy.data.meshes.new("m")
            PB = np.stack([P[:, 0], -P[:, 2], P[:, 1]], 1)
            me.vertices.add(len(PB)); me.vertices.foreach_set("co", PB.reshape(-1))
            me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1))
            me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
            if UV is not None:
                uvl = me.uv_layers.new(); uv = UV[F.reshape(-1)].astype(np.float64); uv[:, 1] = 1 - uv[:, 1]; uvl.data.foreach_set("uv", uv.reshape(-1))
                me.update(); me.materials.append(mat)
            else:
                ca = me.color_attributes.new("c", 'FLOAT_COLOR', 'POINT'); ca.data.foreach_set("color", WCOL[len(allp)].reshape(-1)); me.update()
            ob = bpy.data.objects.new("m", me); sc.collection.objects.link(ob)
            allp.append(PB)
        PB = np.concatenate(allp)
        c = np.array([0, 0, 0.9]); span = float(os.environ.get("PV_SPAN", "2.1"))
        if fi == 0:
            rowc = PB.mean(0)
        c = np.array([rowc[0], rowc[1], float(os.environ.get("PV_CZ", "0.95"))])
        d = {"front": (0, -1, 0), "side": (1, 0, 0), "persp": (0.75, -0.9, 0.35), "back": (0, 1, 0)}[view]
        d = np.array(d, float); d /= np.linalg.norm(d)
        cam.location = Vector(c + d * 8); cam_d.ortho_scale = span
        cam.rotation_euler = (Vector(c) - cam.location).to_track_quat('-Z', 'Y').to_euler()
        f = os.path.join(os.path.dirname(out) or ".", "_pv_tmp.png")
        sc.render.filepath = f
        bpy.ops.render.render(write_still=True)
        im = Image.open(f).convert("RGB")
        ImageDraw.Draw(im).text((4, 4), f"{name} {fi}", fill=(255, 255, 0))
        row.append(im)
    rows.append(row)
W = max(len(r) for r in rows)
sheet = Image.new("RGB", (W * cell, len(rows) * cell), (30, 30, 30))
for y, r in enumerate(rows):
    for x, im in enumerate(r): sheet.paste(im, (x * cell, y * cell))
sheet.save(out)
print("PREVIEW", out)
