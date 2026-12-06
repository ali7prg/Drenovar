"""Filmstrips of creature clips at chosen frames (Blender workbench, numpy skinning of the LOD1 mesh).

One fixed camera per view for the whole sheet (the clip's controller motion, forward_m / side_m from the manifest,
carries the body through the frame as in the game), a ground plane with shadows, a red line at y = 0 in the
level views, and every cell labelled with its frame and the manifest events on it.

  python3 -I strip.py --   (python with the bpy module) <out.png> <cell> <views> <row> [<row> ...]
     views: comma list of side | front | game | top | back3q     (game: the city camera, 38 deg over the ground)
     row:   <runtime.gltf>|<clip_manifest.json>|<clip>|<f,f,f...>|<label>
STRIP_INPLACE=1 leaves the controller motion out (poses compared in place). STRIP_COLS=n wraps every row after n cells. Rows of one sheet share each view's camera (taken over every frame of every row), so a before row and an after
row of the same clip are compared at one scale.
"""
import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Vector
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
from gltfio import Gltf, Skeleton  # noqa: E402
from gaitfix import Controller  # noqa: E402

args = sys.argv[sys.argv.index("--") + 1:]
out, cell, views = args[0], int(args[1]), args[2].split(",")
rows_spec = args[3:]
VIEW = {"side": (0.0, 0.0), "front": (90.0, 4.0), "game": (40.0, 38.0), "top": (0.0, 80.0), "back3q": (-130.0, 30.0),
        "low3q": (35.0, 12.0)}
_models = {}


def model(path):
    if path in _models:
        return _models[path]
    gl = Gltf(path)
    g = gl.g
    sk = Skeleton(gl)
    ibm = gl.acc(g["skins"][0]["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1).astype(np.float64)
    parts = []
    img = None
    for n in g["nodes"]:
        if "mesh" not in n or "LOD1" not in n.get("name", "") or "VARIANT" in n.get("name", ""):
            continue
        for p in g["meshes"][n["mesh"]]["primitives"]:
            mat = g["materials"][p.get("material", 0)]
            tex = mat.get("pbrMetallicRoughness", {}).get("baseColorTexture")
            if tex is None:
                continue
            im = g["images"][g["textures"][tex["index"]]["source"]]
            img = os.path.join(os.path.dirname(path), im["uri"])
            a = p["attributes"]
            parts.append((gl.acc(a["POSITION"]).astype(np.float64), gl.acc(p["indices"]).reshape(-1, 3),
                          gl.acc(a["TEXCOORD_0"]), gl.acc(a["JOINTS_0"]).astype(np.int64),
                          gl.acc(a["WEIGHTS_0"]).astype(np.float64)))
    anims = {a["name"].split("__", 1)[-1]: a for a in g["animations"]}
    _models[path] = (gl, sk, ibm, parts, img, anims)
    return _models[path]


def sample(gl, sk, a, t):
    T = sk.t.copy()
    R = sk.r.copy()
    for ch in a["channels"]:
        node = ch["target"]["node"]
        if node not in sk.joint_nodes:
            continue
        i = sk.joint_nodes.index(node)
        s = a["samplers"][ch["sampler"]]
        times = gl.acc(s["input"])
        vals = gl.acc(s["output"]).astype(np.float64)
        k = min(max(int(np.searchsorted(times, t - 1e-7)), 1), len(times) - 1)
        u = float(np.clip((t - times[k - 1]) / max(times[k] - times[k - 1], 1e-9), 0, 1))
        q0, q1 = vals[k - 1], vals[k]
        if ch["target"]["path"] == "rotation" and q0 @ q1 < 0:
            q1 = -q1
        v = q0 * (1 - u) + q1 * u
        if ch["target"]["path"] == "translation":
            T[i] = v
        elif ch["target"]["path"] == "rotation":
            R[i] = v / np.linalg.norm(v)
    return T, R


def yaw_mat(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def posed(path, man, clip, fr):
    gl, sk, ibm, parts, img, anims = model(path)
    row = man["clips"][clip]
    t = fr / float(row.get("fps", 30))
    T, R = sample(gl, sk, anims[clip], t)
    M = sk.fk(T, R) @ ibm
    ctl = Controller(row, False)
    O = ctl.origin(t)
    Y = yaw_mat(ctl.yaw(t))
    if os.environ.get("STRIP_INPLACE"):
        O, Y = np.zeros(3), np.eye(3)
    geo = []
    for P, F, UV, J, W in parts:
        Ph = np.concatenate([P, np.ones((len(P), 1))], 1)
        acc = np.zeros((len(P), 3))
        for k in range(4):
            acc += W[:, k:k + 1] * np.einsum("nij,nj->ni", M[J[:, k]], Ph)[:, :3]
        acc = acc @ Y.T + O
        geo.append((acc, F, UV))
    return geo, img


rows = []
for spec in rows_spec:
    path, manp, clip, frames, label = spec.split("|")
    man = json.load(open(manp))
    frs = [int(x) for x in frames.split(",")]
    ev = {}
    for e in man["clips"][clip].get("events", []):
        if e["event"] != "footstep":
            ev.setdefault(int(e["frame"]), []).append(e["event"])
    rows.append({"path": path, "man": man, "clip": clip, "frames": frs, "label": label, "ev": ev,
                 "geo": [posed(path, man, clip, f) for f in frs]})

# bounds over everything (glTF frame)
allp = np.concatenate([g[0] for r in rows for geo, _ in r["geo"] for g in geo])
lo, hi = allp.min(0), allp.max(0)
lo[1] = min(lo[1], 0.0)
centre = (lo + hi) / 2
radius = float(np.linalg.norm(hi - lo)) / 2

bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
sc.render.engine = "BLENDER_WORKBENCH"
sc.display.shading.light = "STUDIO"
sc.display.shading.color_type = "TEXTURE"
sc.display.shading.show_shadows = True
sc.display.shading.shadow_intensity = 0.55
sc.display.light_direction = (0.35, -0.45, 0.82)
sc.render.resolution_x = cell
sc.render.resolution_y = cell
sc.view_settings.exposure = 1.2
world = bpy.data.worlds.new("w")
sc.world = world
world.color = (0.36, 0.38, 0.42)
cam_d = bpy.data.cameras.new("c")
cam = bpy.data.objects.new("c", cam_d)
sc.collection.objects.link(cam)
sc.camera = cam
cam_d.type = "ORTHO"
mats = {}


def material(img):
    if img not in mats:
        m = bpy.data.materials.new("t")
        nt = m.node_tree
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(img)
        nt.links.new(tex.outputs[0], nt.nodes["Principled BSDF"].inputs[0])
        mats[img] = m
    return mats[img]


gm = bpy.data.materials.new("ground")
gm.diffuse_color = (0.42, 0.45, 0.36, 1.0)
gme = bpy.data.meshes.new("ground")
gs = radius * 3 + 4
gme.from_pydata([(centre[0] - gs, -centre[2] - gs, 0), (centre[0] + gs, -centre[2] - gs, 0),
                 (centre[0] + gs, -centre[2] + gs, 0), (centre[0] - gs, -centre[2] + gs, 0)], [], [(0, 1, 2, 3)])
gme.materials.append(gm)
gob = bpy.data.objects.new("ground", gme)
sc.collection.objects.link(gob)
try:
    font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", max(11, cell // 22))
except OSError:
    font = ImageFont.load_default()

sheet_rows = []
for view in views:
    az, el = VIEW[view]
    # glTF: +X nose, +Y up; the lateral view looks at the creature's left flank (from -Z)
    a, e = math.radians(az), math.radians(el)
    d = np.array([math.sin(a) * math.cos(e), math.sin(e), -math.cos(a) * math.cos(e)])
    # ortho scale: the projected extent of the bounds box
    corners = np.array([[x, y, z] for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])])
    fwd = -d
    right = np.cross(fwd, [0, 1, 0])
    right /= max(np.linalg.norm(right), 1e-9)
    up = np.cross(right, fwd)
    pr = (corners - centre) @ right
    pu = (corners - centre) @ up
    span = max(np.ptp(pr), np.ptp(pu)) * 1.08 + 0.2
    cpos = centre + right * (pr.max() + pr.min()) / 2 + up * (pu.max() + pu.min()) / 2
    for r in rows:
        line = []
        for (geo, img), fr in zip(r["geo"], r["frames"]):
            for o in list(bpy.data.objects):
                if o.type == "MESH" and o.name.startswith("m"):
                    bpy.data.objects.remove(o)
            for P, F, UV in geo:
                me = bpy.data.meshes.new("m")
                PB = np.stack([P[:, 0], -P[:, 2], P[:, 1]], 1)
                me.vertices.add(len(PB))
                me.vertices.foreach_set("co", PB.reshape(-1))
                me.loops.add(len(F) * 3)
                me.loops.foreach_set("vertex_index", F.reshape(-1))
                me.polygons.add(len(F))
                me.polygons.foreach_set("loop_start", np.arange(0, len(F) * 3, 3))
                me.polygons.foreach_set("loop_total", np.full(len(F), 3))
                uvl = me.uv_layers.new()
                uv = UV[F.reshape(-1)].astype(np.float64)
                uv[:, 1] = 1 - uv[:, 1]
                uvl.data.foreach_set("uv", uv.reshape(-1))
                me.update()
                me.materials.append(material(img))
                ob = bpy.data.objects.new("m", me)
                sc.collection.objects.link(ob)
            cb = np.array([cpos[0], -cpos[2], cpos[1]])
            db = np.array([d[0], -d[2], d[1]])
            cam.location = Vector(cb + db * 30)
            cam_d.ortho_scale = span
            cam_d.clip_end = 100
            cam.rotation_euler = (Vector(cb) - cam.location).to_track_quat("-Z", "Y").to_euler()
            f = os.path.join(os.path.dirname(out) or ".", "_strip_tmp.png")
            sc.render.filepath = f
            bpy.ops.render.render(write_still=True)
            im = Image.open(f).convert("RGB")
            dr = ImageDraw.Draw(im)
            if el < 6:
                # y = 0 in the picture: the floor line (red)
                yy = cell / 2 - ((0 - cpos[1]) * up[1]) / span * cell
                dr.line([(0, yy), (cell, yy)], fill=(220, 40, 40), width=1)
            txt = "%s f%d %s" % (r["label"], fr, " ".join(r["ev"].get(fr, [])))
            dr.text((5, 4), txt, fill=(255, 240, 80), font=font)
            if fr == r["frames"][0]:
                dr.text((5, cell - font.size - 6), "%s  %s" % (r["clip"], view), fill=(230, 230, 230), font=font)
            line.append(im)
        sheet_rows.append(line)
cols = int(os.environ.get("STRIP_COLS", "0"))
if cols > 0:
    wrapped = []
    for r in sheet_rows:
        for k in range(0, len(r), cols):
            wrapped.append(r[k:k + cols])
    sheet_rows = wrapped
W = max(len(r) for r in sheet_rows)
sheet = Image.new("RGB", (W * cell, len(sheet_rows) * cell), (25, 25, 25))
for y, r in enumerate(sheet_rows):
    for x, im in enumerate(r):
        sheet.paste(im, (x * cell, y * cell))
sheet.save(out, quality=88)
print("STRIP", out)
