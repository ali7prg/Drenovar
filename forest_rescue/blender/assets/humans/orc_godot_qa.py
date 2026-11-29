#!/usr/bin/env python3
"""In-engine QA for lf_orc_warden (Godot 4.6.3, private temp projects only - never godot/project).

    python3 forest_rescue/blender/assets/humans/orc_godot_qa.py [all|city|shots|clip|tree]

city : exact city camera / sun / painted shader of the v2 human viewer (v2/godot_humans_viewer, copied to a
       temp dir; *_glow surfaces keep their emissive StandardMaterial3D as ActorRig does): the orc in several
       clip poses next to lf_squad_captain, at ortho 24 and 40 scaled to the game's 1170 px screen height.
shots: forest_rescue/tools/godot_view.sh shots (6 yaws, LOD0) ; clip: godot_view.sh clip, all clips.
tree : node paths of Skeleton3D / AnimationPlayer / meshes / animations as Godot imports the GLB.
Outputs in forest_rescue/qa/compare/lf_orc_warden/godot/ and forest_rescue/qa/video/lf_orc_warden/."""
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
HUM = os.path.join(REPO, "godot", "project", "assets", "forest_rescue", "humans")
VIEWER = os.path.join(HERE, "v2", "godot_humans_viewer")
OUT = os.path.join(REPO, "forest_rescue", "qa", "compare", "lf_orc_warden", "godot")
VID = os.path.join(REPO, "forest_rescue", "qa", "video", "lf_orc_warden")
TOOLS = os.path.join(REPO, "forest_rescue", "tools")
ID = "lf_orc_warden"
SCREEN_H, VIEW_H = 1170, 720          # game screen height vs. the viewer's xvfb window height


def run_city(spec, prefix):
    work = tempfile.mkdtemp(prefix="frorc.")
    shutil.copytree(VIEWER, work, dirs_exist_ok=True)
    gd = os.path.join(work, "humans.gd")
    src = open(gd).read()
    key = "\t\t\t\t\tif sm == null:\n\t\t\t\t\t\tcontinue\n"
    assert key in src, "viewer layout changed"
    src = src.replace(key, key + "\t\t\t\t\tif String(sm.resource_name).ends_with(\"_glow\"):\n\t\t\t\t\t\tcontinue\n", 1)
    open(gd, "w").write(src)
    os.makedirs(os.path.join(work, "models"), exist_ok=True)
    for inst in spec["instances"]:
        dst = os.path.join(work, "models", inst["glb"])
        if not os.path.exists(dst):
            shutil.copy(os.path.join(HUM, inst["glb"]), dst)
    spec["out_prefix"] = prefix
    json.dump(spec, open(os.path.join(work, "spec.json"), "w"))
    subprocess.run(["timeout", "900", "godot", "--headless", "--path", work, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    r = subprocess.run(["timeout", "900", "xvfb-run", "-a", "-s", "-screen 0 1280x720x24", "godot", "--path", work,
                        "--rendering-driver", "vulkan", "--", "--spec=res://spec.json", f"--out={OUT}"],
                       capture_output=True, text=True)
    for line in (r.stdout + r.stderr).splitlines():
        if "VIEWER" in line or "ERROR" in line:
            print(line)
    shutil.rmtree(work, ignore_errors=True)


def city():
    os.makedirs(OUT, exist_ok=True)
    yaw = math.pi / 4                                   # face the camera (camera offset (75, 83, 75))
    perp = np.array([1.0, -1.0]) / math.sqrt(2)
    row = [("lf_squad_captain.glb", "lf_soldier_idle", 0.0, 0.4),
           (f"{ID}.glb", "lf_orc_idle", 0.0, 0.4),
           (f"{ID}.glb", "lf_orc_walk", 0.3, 0.4),
           (f"{ID}.glb", "lf_orc_drain", 1.9, 0.4),
           (f"{ID}.glb", "lf_orc_order_point", 1.5, 0.4),
           (f"{ID}.glb", "lf_orc_roar", 0.9, 0.4)]
    inst = []
    d = 1.9
    for i, (glb, anim, t, k) in enumerate(row):
        x, z = perp * (i - (len(row) - 1) / 2) * d
        inst.append(dict(glb=glb, x=float(x), z=float(z), yaw=yaw, painted=True, k=k, anim=anim, t=t, lod=0))
    zooms = [24.0 * VIEW_H / SCREEN_H, 40.0 * VIEW_H / SCREEN_H]
    spec = dict(instances=inst, target=[0.0, 1.0, 0.0], ground=[0.40, 0.42, 0.24],
                zooms=",".join(f"{z:.3f}" for z in zooms), close=dict(size=7.2, target=[0.0, 1.0, 0.0]))
    run_city(spec, "city")
    panels = []
    for z, game in zip(zooms, (24, 40)):
        p = os.path.join(OUT, f"city_zoom{z:.3f}.png")
        if not os.path.exists(p):
            continue
        g = Image.open(p).convert("RGB")
        w, h = g.size
        cw = int(w * (11.0 / (z * w / h)))
        ch = int(cw * 0.42)
        crop = g.crop((w // 2 - cw // 2, h // 2 - ch // 2 - int(0.02 * h), w // 2 + cw // 2, h // 2 + ch // 2 - int(0.02 * h)))
        scale = 4 if game == 24 else 6
        crop = crop.resize((crop.size[0] * scale, crop.size[1] * scale), Image.NEAREST)
        lab = (f"game camera ortho {game} on a 1170 px screen (pixels x{scale}): captain idle | orc idle, walk, "
               "drain peak, order_point, roar")
        panels.append(label(crop, lab))
        os.replace(p, os.path.join(OUT, f"city_ortho{game}.png"))
    p = os.path.join(OUT, "city_close.png")
    if os.path.exists(p):
        g = Image.open(p).convert("RGB")
        panels.append(label(g, "same camera direction, ortho 7.2 (detail)"))
    if panels:
        W = max(pp.size[0] for pp in panels)
        S = Image.new("RGB", (W, sum(pp.size[1] for pp in panels)), (30, 30, 30))
        y = 0
        for pp in panels:
            S.paste(pp, (0, y))
            y += pp.size[1]
        S.save(os.path.join(OUT, "..", "game_camera_vs_captain.png"))
        print("wrote game_camera_vs_captain.png")


def label(im, text):
    d = ImageDraw.Draw(im)
    d.rectangle([4, 4, 12 + 6 * len(text), 20], fill=(20, 20, 20))
    d.text((8, 6), text, fill=(255, 240, 200))
    return im


def godot_view(mode, out, anim="all", secs=6.0, extra=()):
    """forest_rescue/tools/godot_view.sh (private temp copy of tools/godot_viewer)."""
    subprocess.run([os.path.join(TOOLS, "godot_view.sh"), os.path.join(HUM, f"{ID}.glb"), mode, out, anim,
                    f"{secs:.1f}"] + list(extra), check=False)


def shots():
    out = os.path.join(OUT, "viewer_shots")
    godot_view("shots", out, "lf_orc_idle", extra=("--lod=0",))
    files = sorted(f for f in os.listdir(out) if f.endswith(".png")) if os.path.isdir(out) else []
    if files:
        ims = [Image.open(os.path.join(out, f)).convert("RGB") for f in files]
        ims = [im.resize((im.size[0] // 2, im.size[1] // 2)) for im in ims]
        W, H = ims[0].size
        S = Image.new("RGB", (W * 3, H * 2))
        for i, im in enumerate(ims[:6]):
            S.paste(label(im, files[i][:-4]), ((i % 3) * W, (i // 3) * H))
        S.save(os.path.join(OUT, "..", "godot_viewer_shots.png"))
        print("wrote godot_viewer_shots.png")


def clip():
    os.makedirs(VID, exist_ok=True)
    mp4 = os.path.join(VID, "godot_all_clips.mp4")
    meta = json.load(open(os.path.join(HUM, f"{ID}.meta.json")))
    secs = sum(max(2.0 * c["seconds"], 1.5) for c in meta["clips"].values()) + 1.0   # the viewer plays each clip twice
    godot_view("clip", mp4, "all", secs, extra=("--lod=0",))
    if os.path.exists(mp4):
        subprocess.run(["python3", os.path.join(TOOLS, "contact_sheet.py"), mp4, "--cols", "6", "--rows", "4"], check=False)
        cs = mp4.replace(".mp4", "_contact.png")
        if os.path.exists(cs):
            shutil.copy(cs, os.path.join(OUT, "..", "godot_all_clips_contact.png"))


TREE_GD = """extends SceneTree
func _init() -> void:
	var ps: PackedScene = load("res://models/%s.glb")
	var root := ps.instantiate()
	get_root().add_child(root)
	_walk(root, root)
	for ap: AnimationPlayer in root.find_children("*", "AnimationPlayer", true, false):
		for a in ap.get_animation_list():
			print("TREE_ANIM ", a, " ", ap.get_animation(a).length)
	for sk: Skeleton3D in root.find_children("*", "Skeleton3D", true, false):
		print("TREE_BONES ", sk.get_bone_count())
		var names := []
		for i in sk.get_bone_count():
			names.append(sk.get_bone_name(i) + "<" + (sk.get_bone_name(sk.get_bone_parent(i)) if sk.get_bone_parent(i) >= 0 else "-"))
		print("TREE_BONELIST ", ",".join(names))
	quit()
func _walk(n: Node, root: Node) -> void:
	var extra := ""
	if n is MeshInstance3D and n.mesh:
		var mats := []
		for s in n.mesh.get_surface_count():
			var m: Material = n.get_active_material(s)
			mats.append(String(m.resource_name) if m else "-")
		extra = " surfaces=" + str(mats)
	print("TREE ", root.get_path_to(n), " [", n.get_class(), "]", extra)
	for c in n.get_children():
		_walk(c, root)
"""


def tree():
    work = tempfile.mkdtemp(prefix="frorctree.")
    os.makedirs(os.path.join(work, "models"))
    shutil.copy(os.path.join(HUM, f"{ID}.glb"), os.path.join(work, "models"))
    open(os.path.join(work, "project.godot"), "w").write('config_version=5\n[application]\nconfig/name="orc_tree"\n')
    open(os.path.join(work, "tree.gd"), "w").write(TREE_GD % ID)
    subprocess.run(["timeout", "600", "godot", "--headless", "--path", work, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    r = subprocess.run(["timeout", "600", "godot", "--headless", "--path", work, "--script", "res://tree.gd"],
                       capture_output=True, text=True)
    lines = [l for l in (r.stdout + r.stderr).splitlines() if l.startswith("TREE")]
    os.makedirs(OUT, exist_ok=True)
    open(os.path.join(OUT, "godot_tree.txt"), "w").write("\n".join(lines) + "\n")
    print("\n".join(l for l in lines if not l.startswith("TREE_BONELIST")))
    shutil.rmtree(work, ignore_errors=True)


# --------------------------------------------------------------------------- proof renders (2532 x 1170)

PROOF_GD = r"""extends Node3D
## Proof renders for lf_orc_warden at the game resolution: exact city camera / sun / ambient of the v2 human viewer
## (landscape.gd: ortho, position = target + (75, 83, 75)), painted shader on every surface except *_glow.
var args := {}
var cam: Camera3D
var roots: Array = []
var players: Array = []
var spec := {}

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
	spec = JSON.parse_string(FileAccess.get_file_as_string("res://spec.json"))
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(String(spec.get("bg", "#8b9874")))
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#d8e5ee")
	env.ambient_light_energy = 0.58
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
	sun.light_color = Color("#ffe4b8")
	sun.light_energy = 1.85
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 150
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	add_child(sun)
	if spec.has("mask_tex"):
		env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	cam = Camera3D.new()
	cam.near = 0.05
	cam.far = 700.0
	cam.environment = env
	add_child(cam)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(400, 400)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(String(spec.get("ground", "#666b3d")))
	gm.roughness = 1.0
	ground.material_override = gm
	add_child(ground)
	var to_light: Vector3 = sun.global_transform.basis.z.normalized()
	var mask_mode := spec.has("mask_tex")
	var mask_tex: Texture2D = null
	if mask_mode:
		mask_tex = ImageTexture.create_from_image(Image.load_from_file(String(spec.mask_tex)))
	var key_mode := String(spec.get("shader", "painted")) == "key"
	var shader: Shader = load("res://lf_key.gdshader" if key_mode else "res://lf_painted.gdshader")
	for inst in spec.instances:
		var ps: PackedScene = load("res://models/" + String(inst.glb))
		var root: Node3D = ps.instantiate()
		root.position = Vector3(float(inst.x), 0.0, float(inst.z))
		root.rotation.y = float(inst.get("yaw", 0.0))
		add_child(root)
		roots.append(root)
		for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
			var lower := String(mi.name).to_lower()
			for l in 3:
				if lower.ends_with("_lod%d" % l) or lower.contains("_lod%d_" % l):
					mi.visible = (l == 0)
			if mi.mesh == null:
				continue
			for si in mi.mesh.get_surface_count():
				var sm := mi.get_active_material(si) as BaseMaterial3D
				if sm == null or String(sm.resource_name).ends_with("_glow"):
					continue
				if mask_mode:
					var mm := StandardMaterial3D.new()
					mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
					mm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
					mm.cull_mode = BaseMaterial3D.CULL_DISABLED
					if String(sm.resource_name).ends_with("_hair_cards"):
						mm.albedo_texture = sm.albedo_texture
						mm.albedo_color = Color(0, 0, 0)
						mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
						mm.alpha_scissor_threshold = 0.5
					else:
						mm.albedo_texture = mask_tex
					mi.set_surface_override_material(si, mm)
					continue
				var mat := ShaderMaterial.new()
				mat.shader = shader
				mat.set_shader_parameter("albedo_tex", sm.albedo_texture)
				mat.set_shader_parameter("albedo_color", sm.albedo_color)
				mat.set_shader_parameter("alpha_test", sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
				if not key_mode:
					mat.set_shader_parameter("painted_light_mix", float(inst.get("k", 0.4)))
					mat.set_shader_parameter("light_dir_world", to_light)
					mat.set_shader_parameter("wind_strength", 0.0)
					mat.set_shader_parameter("use_ao", false)
				mi.set_surface_override_material(si, mat)
		var ap: AnimationPlayer = null
		var aps := root.find_children("*", "AnimationPlayer", true, false)
		if not aps.is_empty():
			ap = aps[0]
			var want := String(inst.get("anim", ""))
			if ap.has_animation(want):
				ap.play(want)
				ap.seek(float(inst.get("t", 0.0)), true)
				ap.pause()
		players.append(ap)
	_run.call_deferred()

func _shot(s: Dictionary) -> void:
	if s.has("xform"):
		var x: Array = s.xform
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = float(s.fov)
		cam.global_transform = Transform3D(Basis(Vector3(x[0], x[1], x[2]), Vector3(x[3], x[4], x[5]),
			Vector3(x[6], x[7], x[8])), Vector3(x[9], x[10], x[11]))
		var only0 := int(s.get("only", -1))
		for k in roots.size():
			roots[k].visible = only0 < 0 or k == only0
		return
	var t: Array = s.target
	var target := Vector3(float(t[0]), float(t[1]), float(t[2]))
	if s.has("ortho"):
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = float(s.ortho)
		cam.position = target + Vector3(75, 83, 75)
	else:
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = float(s.get("fov", 30.0))
		var p: Array = s.pos
		cam.position = Vector3(float(p[0]), float(p[1]), float(p[2]))
	cam.look_at(target, Vector3.UP)
	var only := int(s.get("only", -1))
	for k in roots.size():
		roots[k].visible = only < 0 or k == only

func _run() -> void:
	var out: String = args.get("out", "/tmp")
	DirAccess.make_dir_recursive_absolute(out)
	for s in spec.get("shots", []):
		_shot(s)
		for _f in 10:
			await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png(out.path_join(String(s.name) + ".png"))
	if spec.has("movie"):
		var m: Dictionary = spec.movie
		var k := int(m.inst)
		var ap: AnimationPlayer = players[k]
		ap.play(String(m.anim))
		ap.pause()
		var d: Array = m.dir
		var dir := Vector3(float(d[0]), 0.0, float(d[1])).normalized()
		var start: Vector3 = roots[k].position
		for f in int(m.frames):
			var tt := float(f) / 30.0
			ap.seek(fmod(tt, ap.current_animation_length), true)
			roots[k].position = start + dir * float(m.speed) * tt
			var tg: Vector3 = roots[k].position + Vector3(0, 1.0, 0)
			_shot({"ortho": m.ortho, "target": [tg.x, tg.y, tg.z]})
			for _f in 2:
				await get_tree().process_frame
			get_viewport().get_texture().get_image().save_png(out.path_join("movie_%04d.png" % f))
	print("PROOF_DONE ", out)
	get_tree().quit()
"""

PROOF_PROJECT = """config_version=5
[application]
config/name="orc proof"
run/main_scene="res://proof.tscn"
config/features=PackedStringArray("4.6", "Mobile")
[display]
window/size/viewport_width=%(w)d
window/size/viewport_height=%(h)d
[rendering]
renderer/rendering_method="mobile"
renderer/rendering_method.mobile="mobile"
textures/vram_compression/import_etc2_astc=true
anti_aliasing/quality/msaa_3d=1
"""

PROOF_TSCN = """[gd_scene load_steps=2 format=3]
[ext_resource type="Script" path="res://proof.gd" id="1"]
[node name="Proof" type="Node3D"]
script = ExtResource("1")
"""


KEY_SHADER = """// Proof only: the painting's lighting - a warm key from his front-right, low; cool ambient; a cool rim.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool alpha_test = false;
uniform float alpha_cutoff = 0.5;
uniform vec3 key_dir = vec3(-0.70, 0.12, 0.55);
uniform vec3 key_col = vec3(1.70, 1.05, 0.55);
uniform vec3 amb_col = vec3(0.13, 0.15, 0.19);
uniform vec3 rim_dir = vec3(0.55, 0.55, -0.62);
uniform vec3 rim_col = vec3(0.30, 0.38, 0.50);
varying vec3 v_wn;
void vertex() { v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz); }
void fragment() {
	vec4 c = texture(albedo_tex, UV) * albedo_color;
	if (alpha_test) { ALPHA = c.a; ALPHA_SCISSOR_THRESHOLD = alpha_cutoff; }
	vec3 n = normalize(v_wn);
	if (!FRONT_FACING) { n = -n; }
	float k = max(dot(n, normalize(key_dir)), 0.0);
	float r = pow(max(dot(n, normalize(rim_dir)), 0.0), 2.0);
	ALBEDO = c.rgb * (amb_col + key_col * k + rim_col * r);
}
"""


def run_proof(spec, out_dir, size=(2532, 1170)):
    work = tempfile.mkdtemp(prefix="frorcproof.")
    os.makedirs(os.path.join(work, "models"))
    shutil.copy(os.path.join(VIEWER, "lf_painted.gdshader"), work)
    open(os.path.join(work, "lf_key.gdshader"), "w").write(KEY_SHADER)
    open(os.path.join(work, "project.godot"), "w").write(PROOF_PROJECT % dict(w=size[0], h=size[1]))
    open(os.path.join(work, "proof.tscn"), "w").write(PROOF_TSCN)
    open(os.path.join(work, "proof.gd"), "w").write(PROOF_GD)
    for inst in spec["instances"]:
        dst = os.path.join(work, "models", inst["glb"])
        if not os.path.exists(dst):
            shutil.copy(os.path.join(HUM, inst["glb"]), dst)
    json.dump(spec, open(os.path.join(work, "spec.json"), "w"))
    subprocess.run(["timeout", "900", "godot", "--headless", "--path", work, "--import"], stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    r = subprocess.run(["timeout", "1500", "xvfb-run", "-a", "-s", f"-screen 0 {max(size[0], 2560)}x{max(size[1], 1500)}x24",
                        "godot", "--path", work,
                        "--rendering-driver", "vulkan", "--", f"--out={out_dir}"], capture_output=True, text=True)
    for line in (r.stdout + r.stderr).splitlines():
        if "PROOF" in line or "ERROR" in line:
            print(line[:200])
    shutil.rmtree(work, ignore_errors=True)


REF = os.path.join(REPO, "forest_rescue", "qa", "references", "story", "lf_orc_warden_reference.png")


def crop_fg(img, bg, pad=30, thr=40):
    a = np.asarray(img.convert("RGB")).astype(int)
    diff = np.abs(a - np.asarray(bg)).sum(-1) > thr
    ys, xs = np.nonzero(diff)
    return img.crop((max(xs.min() - pad, 0), max(ys.min() - pad, 0), min(xs.max() + pad, img.size[0]),
                     min(ys.max() + pad, img.size[1])))


def proof():
    out = os.path.join(OUT, "proof")
    os.makedirs(out, exist_ok=True)
    yaw = math.pi / 4
    inst = [dict(glb=f"{ID}.glb", x=0.0, z=0.0, yaw=yaw, anim="lf_orc_idle", t=0.0, k=0.4),
            dict(glb="lf_squad_captain.glb", x=1.55, z=-1.55, yaw=yaw, anim="lf_soldier_idle", t=0.0, k=0.4),
            dict(glb=f"{ID}.glb", x=-60.0, z=0.0, yaw=math.pi / 2, anim="lf_orc_walk", t=0.0, k=0.4)]
    shots = [dict(name="game_ortho7.5", ortho=7.5, target=[0.0, 1.0, 0.0]),
             dict(name="game_ortho14", ortho=14.0, target=[0.0, 1.0, 0.0]),
             # the painting's viewpoint: low, in front of him and to his right, looking up at the face
             dict(name="closeup_34", fov=27.0, pos=[-1.55, 1.05, 3.35], target=[-0.05, 1.62, 0.0], only=0)]
    # Godot axes: Blender (x, y, z) -> (x, z, -y); the orc faces +Z.  Instance 0 faces the camera at yaw 45 deg for
    # the game shots; the close-up turns him to face +Z (set below by a second instance list).
    spec = dict(instances=inst, shots=shots[:2],
                movie=dict(inst=2, anim="lf_orc_walk", dir=[1.0, 0.0], speed=json.load(open(os.path.join(
                    HUM, f"{ID}.meta.json")))["clips"]["lf_orc_walk"]["groundSpeed_mps"], frames=72, ortho=14.0))
    run_proof(spec, out)
    mask = os.path.join(OUT, "class_mask.png")
    if os.path.exists(mask):
        run_proof(dict(instances=inst[:2], mask_tex=mask, shots=[dict(sh, name=sh["name"] + "_mask")
                                                                 for sh in shots[:2]]), out)
    # face sheet: front, 3/4 from his right (the painting's side), profile right - head height ~1.97 m
    faces = [dict(name="face_front", fov=24.0, pos=[0.0, 1.97, 1.15], target=[0.0, 1.96, 0.0], only=0),
             dict(name="face_34", fov=24.0, pos=[-0.80, 1.93, 0.85], target=[-0.01, 1.96, 0.0], only=0),
             dict(name="face_profile", fov=24.0, pos=[-1.15, 1.96, 0.02], target=[0.0, 1.96, 0.02], only=0)]
    spec2 = dict(instances=[dict(glb=f"{ID}.glb", x=0.0, z=0.0, yaw=0.0, anim="lf_orc_idle", t=0.0, k=0.4)],
                 shots=[dict(shots[2], only=0)] + faces)
    run_proof(spec2, out)
    mask = os.path.join(OUT, "class_mask.png")
    if os.path.exists(mask):             # same face shots with the class mask (head skin / eyes / tusks) for measuring
        run_proof(dict(instances=spec2["instances"], mask_tex=mask, shots=[dict(f, name=f["name"] + "_mask")
                                                                            for f in faces]), out)
    face_numbers(out)
    paint_camera(out)
    compose_proofs(out)


def face_numbers(out):
    """Mean colour of the face (head skin only: eyes, tusks, hair, beard, ears excluded via the class mask) in the
    Godot face renders under the game sun; also the 95th-percentile luminance."""
    res = {}
    for v in ("front", "34", "profile", "game7.5", "game14"):
        nm = {"game7.5": "game_ortho7.5", "game14": "game_ortho14"}.get(v, f"face_{v}")
        f, fm = os.path.join(out, f"{nm}.png"), os.path.join(out, f"{nm}_mask.png")
        if not (os.path.exists(f) and os.path.exists(fm)):
            continue
        im = np.asarray(Image.open(f).convert("RGB")).astype(float) / 255
        mk = np.asarray(Image.open(fm).convert("RGB")).astype(int)
        sel = (mk[..., 0] > 200) & (mk[..., 1] < 60) & (mk[..., 2] < 60)
        if not sel.any():
            continue
        px = im[sel]
        mean = px.mean(0)
        lum = px @ np.array([0.299, 0.587, 0.114])
        hx = lambda c: "#%02x%02x%02x" % tuple(int(round(float(x) * 255)) for x in c)
        dark = px[lum <= np.percentile(lum, 8)].mean(0)
        res[v] = dict(mean_hex=hx(mean), mean=[round(float(c), 3) for c in mean], lum_mean=round(float(lum.mean()), 3),
                      lum_p95=round(float(np.percentile(lum, 95)), 3), pixels=int(sel.sum()),
                      above_8a6a45_pct=round(float((lum > 0.437).mean() * 100), 1), darkest8pct_hex=hx(dark))
        eye = (mk[..., 1] > 200) & (mk[..., 0] < 60)
        if eye.sum() > 20:
            e = im[eye]
            el = e @ np.array([0.299, 0.587, 0.114])
            res[v]["eye_dark_pct"] = round(float((el < 0.18).mean() * 100), 1)
            res[v]["eye_brightest10_hex"] = hx(e[el >= np.percentile(el, 90)].mean(0))
        tk = (mk[..., 2] > 200) & (mk[..., 0] < 60)
        if tk.sum() > 20:
            t = im[tk]
            tl = t @ np.array([0.299, 0.587, 0.114])
            res[v]["tusk_mean_hex"] = hx(t.mean(0))
            res[v]["tusk_lit_hex"] = hx(t[tl >= np.percentile(tl, 70)].mean(0))
            res[v]["tusk_base_hex"] = hx(t[tl <= np.percentile(tl, 25)].mean(0))
        print("FACE", v, res[v])
    json.dump(res, open(os.path.join(out, "face_numbers.json"), "w"), indent=1)
    return res


def paint_camera(out):
    """Fit a pinhole camera to the painting from posed landmarks (orc_rig writes godot/paint_landmarks.json) and
    render that exact framing at the painting's size: once lit like the painting (warm key from his front-right,
    low), once with the game sun and the painted shader."""
    lp = os.path.join(OUT, "paint_landmarks.json")
    if not os.path.exists(lp):
        print("no paint_landmarks.json (run the rig stage first)")
        return None
    fit = os.path.join(out, "paint_camera.json")
    subprocess.run(["/opt/tools/blender-venv/bin/python", os.path.join(HERE, "orc_paintref.py"), "fit", lp, fit],
                   check=True)
    cj = json.load(open(fit))
    R, C, f, err = np.array(cj["R"]), np.array(cj["C"]), cj["f"], np.array(cj["err"])
    print("painting camera: landmark error px", np.round(err, 1), "mean", round(float(err.mean()), 1), "f", round(f))
    b2g = lambda v: [float(v[0]), float(v[2]), float(-v[1])]
    xg, yg, zg = b2g(R[0]), b2g(-R[1]), b2g(-R[2])
    xform = xg + yg + zg + b2g(C)
    fov = math.degrees(2 * math.atan(701.0 / f))
    inst = [dict(glb=f"{ID}.glb", x=0.0, z=0.0, yaw=0.0, anim="lf_orc_idle", t=0.0, k=0.4)]
    for shader, name, bg, ground in (("key", "paint_key", "#10161b", "#15180f"), ("painted", "paint_sun", "#8b9874",
                                                                                  "#666b3d")):
        run_proof(dict(instances=inst, shots=[dict(name=name, xform=xform, fov=fov, only=0)], shader=shader, bg=bg,
                       ground=ground), out, size=(1122, 1402))
    return err


def compose_proofs(out):
    ref = Image.open(REF).convert("RGB")
    bg = (139, 152, 116)
    panels = []
    H = 900
    rr = ref.resize((int(ref.size[0] * H / ref.size[1]), H), Image.LANCZOS)
    panels.append(label(rr.copy(), "owner's painting (reference)"))
    for nm, z in (("game_ortho7.5", 7.5), ("game_ortho14", 14)):
        p = os.path.join(out, nm + ".png")
        if not os.path.exists(p):
            continue
        g = Image.open(p).convert("RGB")
        w, h = g.size
        ppm = h / float(z)                                    # screen pixels per metre
        c = g.crop((int(w / 2 - 1.6 * ppm), int(h / 2 - 1.75 * ppm), int(w / 2 + 3.3 * ppm), int(h / 2 + 1.45 * ppm)))
        ch = c.size[1]
        c = c.resize((int(c.size[0] * H / c.size[1]), H), Image.NEAREST)
        panels.append(label(c, f"Godot game camera ortho {z}, 2532x1170 (crop, pixels x{H / ch:.1f}), orc + captain"))
    W = sum(p.size[0] for p in panels)
    S = Image.new("RGB", (W, H), (30, 30, 30))
    x = 0
    for p in panels:
        S.paste(p, (x, 0))
        x += p.size[0]
    S.save(os.path.join(OUT, "..", "proof_game_camera_vs_reference.png"))
    # full frames, downscaled, so the screen share is visible
    for nm in ("game_ortho7.5", "game_ortho14"):
        p = os.path.join(out, nm + ".png")
        if os.path.exists(p):
            g = Image.open(p).convert("RGB")
            label(g.resize((g.size[0] // 2, g.size[1] // 2), Image.LANCZOS), f"{nm}: full 2532x1170 frame (half size)").save(
                os.path.join(out, nm + "_full_half.png"))
    p = os.path.join(out, "closeup_34.png")
    if os.path.exists(p):
        g = Image.open(p).convert("RGB")
        w, h = g.size
        g = g.crop((w // 2 - 520, 0, w // 2 + 520, h))
        g = g.resize((int(g.size[0] * H / g.size[1]), H), Image.LANCZOS)
        S = Image.new("RGB", (rr.size[0] + g.size[0], H), (30, 30, 30))
        S.paste(label(rr.copy(), "owner's painting"), (0, 0))
        S.paste(label(g, "Godot, painted shader, game sun, idle frame 0, camera low at his front-right"), (rr.size[0], 0))
        S.save(os.path.join(OUT, "..", "proof_closeup_34_vs_reference.png"))
    pk, ps = os.path.join(out, "paint_key.png"), os.path.join(out, "paint_sun.png")
    if os.path.exists(pk) and os.path.exists(ps):
        r0 = ref.resize((1122, 1402))
        gk, gs = Image.open(pk).convert("RGB"), Image.open(ps).convert("RGB")
        ov = Image.blend(r0, gk, 0.5)
        tiles = [(r0, "owner's painting"), (gk, "Godot, painting camera, warm key from his front-right (low)"),
                 (gs, "Godot, same camera, game sun + painted shader"), (ov, "50% overlay: painting / key render")]
        Hh = 900
        tl = [label(t.resize((int(1122 * Hh / 1402), Hh), Image.LANCZOS), lab) for t, lab in tiles]
        S = Image.new("RGB", (sum(t.size[0] for t in tl), Hh), (30, 30, 30))
        x = 0
        for t_ in tl:
            S.paste(t_, (x, 0))
            x += t_.size[0]
        S.save(os.path.join(OUT, "..", "proof_painting_camera_vs_reference.png"))
    fs = [os.path.join(out, f"face_{v}.png") for v in ("front", "34", "profile")]
    if all(os.path.exists(f) for f in fs):
        W0, H0 = ref.size                                       # the painting's head, same height as the shots
        rf = ref.crop((int(W0 * 0.38), 0, int(W0 * 0.72), int(H0 * 0.30)))
        rf = rf.resize((int(rf.size[0] * H / rf.size[1]), H), Image.LANCZOS)
        tiles = [label(rf, "owner's painting (head)")]
        for f, lab in zip(fs, ("Godot front", "Godot 3/4 from his right (painting side)", "Godot profile right")):
            g = Image.open(f).convert("RGB")
            w, h = g.size
            g = g.crop((w // 2 - h // 2, 0, w // 2 + h // 2, h)).resize((H, H), Image.LANCZOS)
            tiles.append(label(g, lab + ", painted shader, game sun, idle frame 0"))
        S = Image.new("RGB", (sum(t.size[0] for t in tiles), H), (30, 30, 30))
        x = 0
        for t_ in tiles:
            S.paste(t_, (x, 0))
            x += t_.size[0]
        S.save(os.path.join(OUT, "..", "proof_face_vs_reference.png"))
    frames = sorted(f for f in os.listdir(out) if f.startswith("movie_"))
    if frames:
        mp4 = os.path.join(VID, "godot_walk_ortho14.mp4")
        os.makedirs(VID, exist_ok=True)
        subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", "30", "-i", os.path.join(out, "movie_%04d.png"),
                        "-vf", "crop=900:700:816:235", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", mp4],
                       check=False)
        tiles = []
        for f in frames[:36:4]:
            g = Image.open(os.path.join(out, f)).convert("RGB")
            w, h = g.size
            c = g.crop((w // 2 - 140, h // 2 - 200, w // 2 + 140, h // 2 + 120)).resize((420, 480), Image.NEAREST)
            tiles.append(label(c, f"t={int(f[6:10]) / 30:.2f}s"))
        S = Image.new("RGB", (420 * len(tiles), 480), (30, 30, 30))
        for i, t_ in enumerate(tiles):
            S.paste(t_, (i * 420, 0))
        S.save(os.path.join(OUT, "..", "proof_walk_ortho14.png"))
        for f in frames:
            os.remove(os.path.join(out, f))


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "all"
    if mode in ("tree", "all"):
        tree()
    if mode in ("city", "all"):
        city()
    if mode in ("shots", "all"):
        shots()
    if mode in ("clip", "all"):
        clip()
    if mode in ("proof", "all"):
        proof()
    if mode == "facenum":
        face_numbers(os.path.join(OUT, "proof"))
    if mode == "paint":            # only the painting-camera renders + the composites
        paint_camera(os.path.join(OUT, "proof"))
        compose_proofs(os.path.join(OUT, "proof"))
