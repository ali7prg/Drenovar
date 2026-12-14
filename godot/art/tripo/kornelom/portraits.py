"""Kornelom hunt-panel portraits (480x360 WebP, levels I-III), framed like creatures-v2/tools/media.gd + media.py:
the alert pose (last frame), camera fov 30 deg at yaw 0.62 / pitch 0.16 rad, distance 2.2 x max(length, top),
transparent render composited over the hunt panel gradient (#465647 -> #1a2d25) with a soft ground shadow.
Levels use the creature_v2.gdshader formula (tints in the variant-mask regions, emission) baked into textures.

blender-python -I portraits.py -- <kornelom_runtime.gltf> <registry.json> <out dir> [samples=48]
"""
import bpy, sys, os, json, math
import numpy as np
from mathutils import Vector
from PIL import Image, ImageDraw
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, os.path.dirname(HERE))
from gltfio import Gltf, Skeleton

args = sys.argv[sys.argv.index("--") + 1:]
path, reg_path, out = args[0], args[1], args[2]
samples = int(args[3]) if len(args) > 3 else 48
os.makedirs(out, exist_ok=True)
entry = json.load(open(reg_path))["species"]["kornelom"]
gl = Gltf(path); g = gl.g; sk = Skeleton(gl)
IBM = gl.acc(g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
node = [n for n in g["nodes"] if n.get("name", "").endswith("_LOD1") and "mesh" in n][0]
pr = g["meshes"][node["mesh"]]["primitives"][0]; a = pr["attributes"]
P = gl.acc(a["POSITION"]).astype(np.float64); F = gl.acc(pr["indices"]).reshape(-1, 3); UV = gl.acc(a["TEXCOORD_0"])
Jn = gl.acc(a["JOINTS_0"]).astype(np.int64); Wt = gl.acc(a["WEIGHTS_0"]).astype(np.float64)
mat = g["materials"][pr["material"]]
def img_of(tex_index):
    return os.path.join(os.path.dirname(path), g["images"][g["textures"][tex_index]["source"]]["uri"])
base_path = img_of(mat["pbrMetallicRoughness"]["baseColorTexture"]["index"])
em_path = img_of(mat["emissiveTexture"]["index"])
var_path = os.path.join(os.path.dirname(path), "kornelom_body_lod1_variant.png")

anim = [x for x in g["animations"] if x["name"] == "kornelom__alert"][0]
T = sk.t.copy(); Rr = sk.r.copy()
for ch in anim["channels"]:
    nd = ch["target"]["node"]
    if nd not in sk.joint_nodes: continue
    i = sk.joint_nodes.index(nd); s = anim["samplers"][ch["sampler"]]
    v = gl.acc(s["output"])[-1].astype(np.float64)
    if ch["target"]["path"] == "translation": T[i] = v
    else: Rr[i] = v / np.linalg.norm(v)
M = sk.fk(T, Rr) @ IBM
Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
PP = np.zeros((len(P), 3))
for k in range(4):
    PP += Wt[:, k:k + 1] * np.einsum("nij,nj->ni", M[Jn[:, k]], Ph)[:, :3]


def srgb_to_lin(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def lin_to_srgb(c):
    c = np.clip(c, 0, None)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def level_textures(level, size=1024):
    lv = dict(entry["levels"][str(level)])
    base = srgb_to_lin(np.asarray(Image.open(base_path).convert("RGB").resize((size, size), Image.LANCZOS)).astype(np.float32) / 255)
    m = np.asarray(Image.open(var_path).convert("RGB").resize((size, size), Image.LANCZOS)).astype(np.float32) / 255
    em = srgb_to_lin(np.asarray(Image.open(em_path).convert("RGB").resize((size, size), Image.LANCZOS)).astype(np.float32) / 255)
    l = np.clip((base @ np.array([0.2126, 0.7152, 0.0722])) / 0.18, 0.35, 1.6)[..., None]
    for k, ch in (("tint_r", 0), ("tint_g", 1), ("tint_b", 2)):
        t = lv.get(k, [1, 1, 1, 0])
        base = base + (srgb_to_lin(np.array(t[:3], np.float32)) * l - base) * (m[..., ch:ch + 1] * t[3])
    ec = np.array([int(entry["emission_color"][i:i + 2], 16) for i in (1, 3, 5)], np.float32) / 255
    glow = em * float(lv.get("emission_strength", 1.0))
    glow = glow + srgb_to_lin(ec) * (m[..., 0:1] * lv.get("emit_r", 0) + m[..., 1:2] * lv.get("emit_g", 0) + m[..., 2:3] * lv.get("emit_b", 0))
    fb = os.path.join(out, f"_lv{level}_base.png"); fe = os.path.join(out, f"_lv{level}_em.exr")
    Image.fromarray((lin_to_srgb(base) * 255 + 0.5).clip(0, 255).astype(np.uint8)).save(fb)
    im = bpy.data.images.new(f"em{level}", size, size, float_buffer=True)
    px = np.ones((size, size, 4), np.float32); px[..., :3] = glow
    im.pixels.foreach_set(px[::-1].reshape(-1))
    im.colorspace_settings.name = "Non-Color"
    return fb, im


bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = samples
try:
    sc.cycles.use_denoising = True
except Exception:
    pass
sc.render.resolution_x = 480; sc.render.resolution_y = 360
sc.render.film_transparent = True
try:
    sc.view_settings.view_transform = 'Filmic'
except Exception:
    sc.view_settings.view_transform = 'AgX'
world = bpy.data.worlds.new("w"); sc.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.58, 0.64, 0.74, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.3
me = bpy.data.meshes.new("k")
PB = np.stack([PP[:, 0], -PP[:, 2], PP[:, 1]], 1)
me.vertices.add(len(PB)); me.vertices.foreach_set("co", PB.reshape(-1))
me.loops.add(len(F) * 3); me.loops.foreach_set("vertex_index", F.reshape(-1).astype(np.int64))
me.polygons.add(len(F)); me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3)); me.polygons.foreach_set("loop_total", np.full(len(F), 3))
uvl = me.uv_layers.new(); uv = UV[F.reshape(-1)].astype(np.float64); uv[:, 1] = 1 - uv[:, 1]; uvl.data.foreach_set("uv", uv.reshape(-1))
me.update()
for poly in me.polygons:
    poly.use_smooth = True
ob = bpy.data.objects.new("k", me); sc.collection.objects.link(ob)
# lights as in media.gd: warm key from (4, 7, 5), cool rim from (-5, 3, -4) (Godot frame -> Blender (x, -z, y))
def sun(name, frm, color, energy):
    ld = bpy.data.lights.new(name, 'SUN'); ld.color = color; ld.energy = energy; ld.angle = math.radians(3)
    lo = bpy.data.objects.new(name, ld); sc.collection.objects.link(lo)
    d = Vector((frm[0], -frm[2], frm[1]))
    lo.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
sun("key", (4, 7, 5), (1.0, 0.94, 0.86), 2.4)
sun("rim", (-5, 3, -4), (0.66, 0.77, 0.91), 0.9)
b = entry["authored_bounds_m"]
length = b["x"][1] - b["x"][0]; top = b["top"]
centre = np.array([(b["x"][0] + b["x"][1]) * 0.5, top * 0.5, 0.0])
yaw, pitch = 0.62, 0.16
dist = max(length, top) * 2.2
dirw = np.array([math.cos(yaw) * math.cos(pitch), math.sin(pitch), -math.sin(yaw) * math.cos(pitch)])
cd = bpy.data.cameras.new("c"); cd.sensor_fit = 'VERTICAL'; cd.angle_y = math.radians(30.0)
cam = bpy.data.objects.new("c", cd); sc.collection.objects.link(cam); sc.camera = cam
cw = centre + dirw * dist
cam.location = Vector((cw[0], -cw[2], cw[1]))
cb = Vector((centre[0], -centre[2], centre[1]))
cam.rotation_euler = (cb - cam.location).to_track_quat('-Z', 'Y').to_euler()
made = []
for level in (1, 2, 3):
    fb, em = level_textures(level)
    m = bpy.data.materials.new(f"lv{level}"); nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    tb = nt.nodes.new("ShaderNodeTexImage"); tb.image = bpy.data.images.load(fb)
    te = nt.nodes.new("ShaderNodeTexImage"); te.image = em
    nt.links.new(tb.outputs[0], bsdf.inputs["Base Color"])
    nt.links.new(te.outputs[0], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = 1.0
    bsdf.inputs["Roughness"].default_value = 0.88
    me.materials.clear(); me.materials.append(m)
    tmp = os.path.join(out, f"_portrait_{level}.png")
    sc.render.filepath = tmp
    bpy.ops.render.render(write_still=True)
    im = Image.open(tmp).convert("RGBA")
    w, h = im.size
    bg = Image.new("RGBA", (w, h)); d = ImageDraw.Draw(bg)
    for y in range(h):
        t = y / (h - 1)
        c = tuple(int(a_ + (b_ - a_) * t) for a_, b_ in zip((0x46, 0x56, 0x47), (0x1a, 0x2d, 0x25)))
        d.line([(0, y), (w, y)], fill=c + (255,))
    shp = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ImageDraw.Draw(shp).ellipse([w * 0.18, h * 0.80, w * 0.86, h * 0.95], fill=(0, 0, 0, 90))
    bg = Image.alpha_composite(bg, shp)
    bg = Image.alpha_composite(bg, im)
    dst = os.path.join(out, f"kornelom_portrait_{level}.webp")
    bg.convert("RGB").save(dst, "WEBP", quality=88, method=6)
    made.append(dst)
    for f in (tmp, fb):
        os.remove(f)
print("PORTRAITS", made)
