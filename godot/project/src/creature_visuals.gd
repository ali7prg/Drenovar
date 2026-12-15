extends RefCounted
const PcGraphics = preload("res://src/pc/pc_graphics.gd")   # PC: LOD1 kept further (1.0 on the phone)
const Lang = preload("res://src/i18n/loc.gd")

## creatures-v2 visual binding (see godot/art/creatures-v2/README.md).
##
## One runtime GLB per species (LOD1 + LOD2 meshes and level II/III overlays on one
## skeleton, exactly 12/12/14/14 authored clips "<species>__<name>") replaces the
## 0.5.9 prototypes for the SAME species ids and encounters. Level I/II/III are
## material parameters of one shared shader (creature_v2.gdshader) and the overlays
## a level shows; geometry, skeleton and clips are shared by all levels.
##
## Nothing here talks to the server, changes hp, damage, rewards or battle timing:
## it only chooses what is drawn for a creature the server already published.
## Rollback: project setting drenovar/creatures_v2/enabled=false (or --no-creatures-v2)
## draws the previous models from assets/game.json creatureModels again.

const SETTING := "drenovar/creatures_v2/enabled"
const REGISTRY := "res://assets/creatures-v2/registry.json"
const SHADER := preload("res://src/creature_v2.gdshader")
const META := &"creature_v2"
# Old semantic states (exact case) and the combat v0.1.0 logical clips -> authored clip short names.
const V010 := {"idle": "Idle", "combat_idle": "Idle", "walk": "Walk", "run": "Run", "alert": "Alert",
	"attack_a": "Attack", "hit_front": "Hit", "hit_left": "Hit", "hit_right": "Hit", "death": "Death", "roar": "Roar"}
# Server event kinds of a creature's special attack (gameplay37/server/catalog.mjs abilities).
const SPECIAL_EVENTS := ["antler_charge", "pounce", "tusk_sweep", "shockwave"]
## LOD1 <-> LOD2 hysteresis around the switch distance (fraction of it).
const LOD_HYSTERESIS := 0.12
## Species taken out of the game (owner, 2026-11-29: Горный Драгор is gone): a guardian or battle a
## server published before the change is drawn as the species that took its place; the world map and
## the city skip a retired species (it has no creatureModels row), so it is never drawn as itself.
const RETIRED := {"dragor": "kornelom"}

static func shown_species(species: String) -> String:
	return str(RETIRED.get(species, species))

static var _enabled := -1
static var _registry := {}
static var _manifests := {}
static var _materials := {}
static var _looped := {}
static var _masks := {}

static func enabled() -> bool:
	if _enabled < 0:
		var on := bool(ProjectSettings.get_setting(SETTING, true))
		var args := OS.get_cmdline_user_args()
		if "--no-creatures-v2" in args:
			on = false
		if "--creatures-v2" in args:
			on = true
		_enabled = 1 if on else 0
	return _enabled == 1

static func set_enabled(on: bool) -> void:
	_enabled = 1 if on else 0

static func registry() -> Dictionary:
	if _registry.is_empty() and FileAccess.file_exists(REGISTRY):
		var parsed: Variant = JSON.parse_string(Lang.localize_json(FileAccess.get_file_as_string(REGISTRY)))
		if parsed is Dictionary:
			_registry = parsed
	return _registry

static func entry(species: String) -> Dictionary:
	return registry().get("species", {}).get(species, {})

## True when this species is drawn with its creatures-v2 asset.
static func active(species: String) -> bool:
	if not enabled():
		return false
	var e := entry(species)
	return not e.is_empty() and ResourceLoader.exists(str(e.get("model", "")))

static func model_path(species: String, level: int, legacy: String) -> String:
	return str(entry(species).model) if active(species) else legacy

static func display_scale(species: String) -> float:
	return float(entry(species).get("display_scale", 1.0)) if active(species) else 1.0

## Half length (head at +X) and half width at actor scale 1, as the battle places expect.
static func body(species: String, legacy: Vector2) -> Vector2:
	if not active(species):
		return legacy
	var b: Array = entry(species).get("body", [legacy.x, legacy.y])
	return Vector2(float(b[0]), float(b[1]))

static func manifest(species: String) -> Dictionary:
	if not _manifests.has(species):
		var path := str(entry(species).get("manifest", ""))
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		_manifests[species] = parsed if parsed is Dictionary else {}
	return _manifests[species]

static func clip_row(species: String, short: String) -> Dictionary:
	return manifest(species).get("clips", {}).get(short, {})

## Authored clip short name for an old semantic state ("Idle"... "Roar"), a combat
## v0.1.0 logical clip ("attack_a", "hit_left"...), a server event kind, or a short name.
static func short_name(species: String, state: String) -> String:
	var m := manifest(species)
	var sem: Dictionary = m.get("semantic_states", {})
	if sem.has(state):
		return str(sem[state])
	if V010.has(state):
		return str(sem.get(V010[state], "idle"))
	var events: Dictionary = m.get("server_events", {})
	if state == "attack_b" or state == "special":
		for kind in SPECIAL_EVENTS:
			if events.has(kind):
				return str(events[kind])
		return str(sem.get("Attack", "idle"))
	if events.has(state):
		return str(events[state])
	if m.get("clips", {}).has(state):
		return state
	return ""

static func clip_name(species: String, state: String) -> StringName:
	var short := short_name(species, state)
	return StringName("%s__%s" % [species, short]) if not short.is_empty() else &""

static func is_special(kind: String) -> bool:
	return kind in SPECIAL_EVENTS

## Build 1035: the name of each species' special attack, floated in gold over the creature when it strikes
## (English: data/i18n/en.json, godot/runtime-audit-1032/GLOSSARY-EN.md).
const SKILL_NAMES := {"tenerys": "Кровавый прыжок", "kamneklyk": "Размах клыков", "velkor": "Рогатый таран",
	"kornelom": "Гнев корней"}

static func skill_name(species: String) -> String:
	return Lang.t(str(SKILL_NAMES.get(shown_species(species), "")))

## Build 1035: a species' plain strikes, shown in turn for its server creature_attack events so its blows do
## not all look the same (the first is the clip the manifest gives the event); the special keeps its own clip.
const STRIKE_VARIANTS := {"tenerys": ["attack_bite", "attack_claw"], "kamneklyk": ["attack_tusk", "attack_stomp"]}

## The authored clip (short name) the `index`-th plain strike shows: the species' STRIKE_VARIANTS in turn
## (landscape.battle_timeline counts the fight's plain strikes in server order, from a start chosen by the fight
## id, so every device, poll, replay and reconnect shows the same clip). "attack_a" (the manifest's Attack) for
## a species without variants.
static func strike_clip(species: String, index: int) -> String:
	var variants: Array = STRIKE_VARIANTS.get(species, [])
	if variants.is_empty():
		return "attack_a"
	return str(variants[posmod(index, variants.size())])

## Build 1035: when (ms from the clip's start) the clip's manifest event `event` happens (contact, takeoff, land,
## roots_tear, shockwave, dust, ground_contact...), `fallback` when the clip has no such event. The fight effects
## read their timing here, so a new clip moves them with it.
static func event_ms(species: String, state: String, event: String, fallback := -1.0) -> float:
	var row := clip_row(species, short_name(species, state))
	for e in row.get("events", []):
		if str(e.get("event", "")) == event:
			return float(e.get("time", float(e.get("frame", 0)) / float(row.get("fps", 30.0)))) * 1000.0
	return fallback

## The clip's active window (ms from its start, Vector2(begin, end)): the blow itself, from the manifest.
static func active_ms(species: String, state: String) -> Vector2:
	var row := clip_row(species, short_name(species, state))
	var active: Array = row.get("windows", {}).get("active", [])
	var fps := float(row.get("fps", 30.0))
	if active.size() < 2:
		var contact := float(row.get("contact_s", 0.5)) * 1000.0
		return Vector2(contact - 120.0, contact + 120.0)
	return Vector2(float(active[0]), float(active[1])) / fps * 1000.0

## Round 3 (the final fight clips throw heads, paws, tusks, antlers and the oak's fist far forward at the contact):
## the bones each strike lands with; the frontmost of them at the clip's contact frame is where the blow lands.
const STRIKE_BONES := {
	"tenerys": {"attack_bite": ["Nose", "Jaw"], "attack_claw": ["Toe_Front_L", "Toe_Front_R"],
		"attack_pounce": ["Nose", "Jaw", "Toe_Front_L", "Toe_Front_R"]},
	"kamneklyk": {"attack_tusk": ["Tusk_L", "Tusk_R"], "attack_stomp": ["Toe_Front_L", "Toe_Front_R"],
		"attack_charge": ["Tusk_L", "Tusk_R", "Nose"]},
	"velkor": {"attack_antler_sweep": ["Antler_L", "Antler_R", "Nose"], "attack_charge": ["Antler_L", "Antler_R", "Nose"]},
	"kornelom": {"attack_slam": ["Arm_L_03", "Arm_R_03"], "attack_roots": ["Arm_L_03", "Arm_R_03"]},
}
static var _contacts := {}

## Round 3: where the striking part (the frontmost of STRIKE_BONES) is at the clip's contact frame, in the actor's
## own unscaled space (+X ahead, origin on the ground): the authored clip itself, sampled once per species and clip
## (no pose is read from the playing model, so every frame, replay and device agrees). Vector3.INF when unknown.
static func contact_offset(actor: Node3D, state: String) -> Vector3:
	var species := species_of(actor)
	var short := short_name(species, state)
	if _contacts.has(species) and _contacts[species].has(short):
		return _contacts[species][short]
	var result := Vector3.INF
	if not actor.is_inside_tree():
		return result  # asked again once it is placed
	var players := actor.find_children("*", "AnimationPlayer", true, false)
	var skeletons := actor.find_children("*", "Skeleton3D", true, false)
	var row := clip_row(species, short)
	var bones: Array = STRIKE_BONES.get(species, {}).get(short, [])
	if not players.is_empty() and not skeletons.is_empty() and not row.is_empty() and not bones.is_empty():
		var anim := (players[0] as AnimationPlayer).get_animation(StringName("%s__%s" % [species, short]))
		var skeleton := skeletons[0] as Skeleton3D
		if anim != null:
			var t := float(row.get("contact_s", 0.0))
			var tracks := {}
			for i in anim.get_track_count():
				var bone := skeleton.find_bone(String(anim.track_get_path(i).get_concatenated_subnames()))
				if bone >= 0:
					if not tracks.has(bone):
						tracks[bone] = {}
					tracks[bone][anim.track_get_type(i)] = i
			var poses := {}
			var to_actor := actor.global_transform.affine_inverse() * skeleton.global_transform
			for name in bones:
				var bone := skeleton.find_bone(String(name))
				if bone < 0:
					continue
				var at := to_actor * _bone_pose(skeleton, anim, tracks, poses, bone, t).origin
				if result == Vector3.INF or at.x > result.x:
					result = at
	if not _contacts.has(species):
		_contacts[species] = {}
	_contacts[species][short] = result
	return result

## A bone's pose in skeleton space at time `t` of `anim` (its tracks, or its rest where it has none).
static func _bone_pose(skeleton: Skeleton3D, anim: Animation, tracks: Dictionary, poses: Dictionary, bone: int, t: float) -> Transform3D:
	if poses.has(bone):
		return poses[bone]
	var rest := skeleton.get_bone_rest(bone)
	var pos := rest.origin
	var rot := rest.basis.get_rotation_quaternion()
	var scl := rest.basis.get_scale()
	var own: Dictionary = tracks.get(bone, {})
	if own.has(Animation.TYPE_POSITION_3D):
		pos = anim.position_track_interpolate(own[Animation.TYPE_POSITION_3D], t)
	if own.has(Animation.TYPE_ROTATION_3D):
		rot = anim.rotation_track_interpolate(own[Animation.TYPE_ROTATION_3D], t)
	if own.has(Animation.TYPE_SCALE_3D):
		scl = anim.scale_track_interpolate(own[Animation.TYPE_SCALE_3D], t)
	var local := Transform3D(Basis(rot) * Basis.from_scale(scl), pos)
	var parent := skeleton.get_bone_parent(bone)
	var pose := _bone_pose(skeleton, anim, tracks, poses, parent, t) * local if parent >= 0 else local
	poses[bone] = pose
	return pose

## True when the clip carries its body itself (a manifest forward curve: pounce, charge).
static func moves(species: String, state: String) -> bool:
	var curve: Array = clip_row(species, short_name(species, state)).get("motion", {}).get("forward_m", [])
	for value in curve:
		if absf(float(value)) > 0.05:
			return true
	return false

## Contact (ms from clip start) and follow-through (ms after contact) of the clip that
## shows `state` (attack_a, attack_b or a server event kind).
static func attack_window(species: String, state: String) -> Vector2:
	var row := clip_row(species, short_name(species, state))
	var length := float(row.get("length_s", 1.0)) * 1000.0
	var contact := float(row.get("contact_s", 0.5)) * 1000.0
	return Vector2(contact, length - contact)

## Controller displacement (model metres, scale 1) of a clip at time t (s); Vector2(forward, side).
static func motion_at(species: String, state: String, t: float) -> Vector2:
	var row := clip_row(species, short_name(species, state))
	var motion: Dictionary = row.get("motion", {})
	var fps := float(row.get("fps", 30.0))
	var out := Vector2.ZERO
	for key in ["forward_m", "side_m"]:
		var curve: Array = motion.get(key, [])
		if curve.is_empty():
			continue
		var f := clampf(t * fps, 0.0, float(curve.size() - 1))
		var i := int(floor(f))
		var v := lerpf(float(curve[i]), float(curve[mini(i + 1, curve.size() - 1)]), f - float(i))
		if key == "forward_m":
			out.x = v
		else:
			out.y = v
	return out

## Length (s) of the species' authored 45° turn clip, 0 when it has none (or no yaw curve for it).
static func turn_step_s(species: String) -> float:
	var row := clip_row(species, "turn_left")
	return float(row.get("length_s", 0.0)) if not (row.get("motion", {}).get("yaw", []) as Array).is_empty() else 0.0

## Controller yaw (rad, left positive) of a turn clip at time t (s): the manifest's per-frame curve.
static func turn_yaw(species: String, state: String, t: float) -> float:
	var row := clip_row(species, short_name(species, state))
	var curve: Array = row.get("motion", {}).get("yaw", [])
	if curve.is_empty():
		return 0.0
	var f := clampf(t * float(row.get("fps", 30.0)), 0.0, float(curve.size() - 1))
	var i := int(floor(f))
	return lerpf(float(curve[i]), float(curve[mini(i + 1, curve.size() - 1)]), f - float(i))

## Native ground speed (m/s at scale 1) of a locomotion clip, for tempo matching.
static func clip_speed(species: String, state: String) -> float:
	return float(clip_row(species, short_name(species, state)).get("speed_mps", 0.0))

static func _mask(path: String) -> Texture2D:
	if not _masks.has(path):
		_masks[path] = load(path) if ResourceLoader.exists(path) else null
	return _masks[path]

static func _material(species: String, level: int, source: Material, group: String, lod: int) -> Material:
	if not (source is BaseMaterial3D):
		return source
	var src := source as BaseMaterial3D
	var orm: Texture2D = src.roughness_texture if src.roughness_texture != null else src.ao_texture
	if src is ORMMaterial3D:
		orm = (src as ORMMaterial3D).orm_texture
	# Reinstantiating a GLB changes the source material ID, even with identical shader inputs.
	var key := [species, level, group, lod, src.albedo_texture, src.normal_texture, orm,
		src.emission_texture if src.emission_enabled else null, src.normal_scale if src.normal_enabled else 1.0]
	if _materials.has(key):
		return _materials[key]
	var e := entry(species)
	var lv: Dictionary = e.get("levels", {}).get(str(level), {}).duplicate()
	# "groups": per material group overrides of the level (e.g. one material group glowing less than another)
	var over = lv.get("groups", {}).get(group, {}) if lv.get("groups") is Dictionary else {}
	if over is Dictionary:
		lv.merge(over, true)
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo_tex", src.albedo_texture)
	m.set_shader_parameter("normal_tex", src.normal_texture)
	m.set_shader_parameter("orm_tex", orm)
	m.set_shader_parameter("emission_tex", src.emission_texture if src.emission_enabled else null)
	m.set_shader_parameter("variant_tex", _mask(str(e.get("variant_masks", {}).get(group, {}).get(str(lod), ""))))
	m.set_shader_parameter("normal_strength", src.normal_scale if src.normal_enabled else 1.0)
	for k in ["tint_r", "tint_g", "tint_b"]:
		var t: Array = lv.get(k, [1, 1, 1, 0])
		m.set_shader_parameter(k, Vector4(float(t[0]), float(t[1]), float(t[2]), float(t[3])))
	m.set_shader_parameter("emission_color", Color(str(e.get("emission_color", "#ffffff"))))
	m.set_shader_parameter("emission_strength", float(lv.get("emission_strength", 1.0)))
	m.set_shader_parameter("emit_masks", Vector3(float(lv.get("emit_r", 0.0)), float(lv.get("emit_g", 0.0)), float(lv.get("emit_b", 0.0))))
	_materials[key] = m
	return m

## Prepares a freshly instantiated creatures-v2 actor: level materials and overlays,
## LOD distances (scaled with the actor), clip loop modes from the manifest.
static func install(actor: Node3D, species: String, level: int, actor_scale: float) -> void:
	if actor == null or not active(species):
		return
	var e := entry(species)
	level = clampi(level, 1, 3)
	var lod_m := float(e.get("lod_switch_m", 50.0)) * actor_scale * PcGraphics.creature_lod_scale
	var meshes: Array = []
	var parts: Array = []
	for part: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
		var n := String(part.name)
		var tier := 3 if n.contains("VARIANT_L3") else (2 if n.contains("VARIANT_L2") else 1)
		var group := ""
		for g in e.get("groups", {}):
			if n.to_lower().contains("_" + str(e.groups[g]).to_lower() + "_"):
				group = g
		var lod := 2 if n.contains("_LOD2") else (0 if n.contains("_LOD0") else 1)
		if n.contains("_FurCards_"):
			# alpha-masked strands keep their imported material (alpha scissor, explicit back faces, coat colour
			# per vertex, emissive glow strands)
			parts.append([part, lod, tier])
			continue
		if part.mesh != null:
			for s in part.mesh.get_surface_count():
				var mat := part.mesh.surface_get_material(s)
				if mat != null:
					part.set_surface_override_material(s, _material(species, level, mat, group, lod))
		# LOD1 near, LOD2 far: switched by update_lod() (not by visibility-range margins: Godot starts a
		# new instance hidden on both sides of the margin band, so a creature first seen 0.88-1.12 x the
		# switch distance away stayed invisible until it left the band).
		part.visibility_range_begin = 0.0
		part.visibility_range_end = 0.0
		parts.append([part, lod, tier])
		meshes.append(part)
	for player: AnimationPlayer in actor.find_children("*", "AnimationPlayer", true, false):
		if _looped.has(species):
			break
		for clip in manifest(species).get("clips", {}).values():
			var anim := player.get_animation(StringName(str(clip.name)))
			if anim != null:
				anim.loop_mode = Animation.LOOP_LINEAR if bool(clip.loop) else Animation.LOOP_NONE
		_looped[species] = true
	actor.set_meta(META, {"species": species, "level": level, "meshes": meshes, "parts": parts, "lod_m": lod_m})
	_show_lod(actor, 1)  # near until the first update_lod(): always one LOD drawn
	set_life(actor, 1.0)

## LOD by view distance with hysteresis from the shown LOD: LOD2 beyond (1 + h) x the switch distance,
## LOD1 again under (1 - h) x; between them the shown one stays. Exactly one LOD is drawn at any time.
## An orthographic camera (the city) counts as the perspective distance giving the same on-screen size.
static func update_lod(actor: Node3D, camera: Camera3D) -> int:
	if not owns(actor) or camera == null:
		return 0
	var info: Dictionary = actor.get_meta(META)
	var shown := int(info.get("lod", 1))
	var d := view_distance(camera, actor.global_position)
	var switch_m := float(info.get("lod_m", 50.0))
	if shown == 1 and d > switch_m * (1.0 + LOD_HYSTERESIS):
		_show_lod(actor, 2)
	elif shown == 2 and d < switch_m * (1.0 - LOD_HYSTERESIS):
		_show_lod(actor, 1)
	return int(info.get("lod", 1))

static func view_distance(camera: Camera3D, at: Vector3) -> float:
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return camera.size / (2.0 * tan(deg_to_rad(camera.fov) * 0.5))
	return camera.global_position.distance_to(at)

static func _show_lod(actor: Node3D, lod: int) -> void:
	var info: Dictionary = actor.get_meta(META)
	info.lod = lod
	for row in info.get("parts", []):
		var part: MeshInstance3D = row[0]
		if is_instance_valid(part):
			part.visible = int(row[1]) == lod and int(info.level) >= int(row[2])

static func owns(actor: Node3D) -> bool:
	return actor != null and actor.has_meta(META)

static func species_of(actor: Node3D) -> String:
	return str(actor.get_meta(META, {}).get("species", "")) if owns(actor) else ""

## Build 1035: the colour a creature flushes with in its special attack, a = how strongly: the beasts blood-red,
## the forest's guardians (Velkor, Kornelom) in their own glow colour, a little softer (their runes and veins
## blaze as well).
## (Kamneklyk's pale plates take colour far more than Tenerys' dark fur: a softer flush keeps them stone.)
const RAGE := {"tenerys": Color(1.0, 0.141, 0.094, 1.0), "kamneklyk": Color(0.95, 0.14, 0.07, 0.62)}

static func rage_colour(species: String) -> Color:
	var shown := shown_species(species)
	if RAGE.has(shown):
		return RAGE[shown]
	return Color(Color(str(entry(shown).get("emission_color", "#ff3020"))), 0.55)

## Build 1035: the rage flush of the special attack (instance uniform, materials stay shared): rgb its colour,
## a its strength 0..1; set only when it changes.
static func set_rage(actor: Node3D, value: Color) -> void:
	if not owns(actor):
		return
	var info: Dictionary = actor.get_meta(META)
	var shown: Color = info.get("rage", Color(0, 0, 0, 0))
	if value.a <= 0.001 and shown.a <= 0.001:
		return
	if shown.is_equal_approx(value):
		return
	info.rage = value
	for part in info.get("meshes", []):
		if is_instance_valid(part):
			(part as GeometryInstance3D).set_instance_shader_parameter(&"rage", value if value.a > 0.001 else Color(0, 0, 0, 0))

## Emission of runes/veins/seams: 1 alive, 0 dead (instance uniform, materials stay shared).
static func set_life(actor: Node3D, value: float) -> void:
	if not owns(actor):
		return
	var info: Dictionary = actor.get_meta(META)
	if is_equal_approx(float(info.get("life", -1.0)), value):
		return
	info.life = value
	for part in info.get("meshes", []):
		if is_instance_valid(part):
			(part as GeometryInstance3D).set_instance_shader_parameter(&"life", value)
	# glowing fur strands (imported material, shared): fade with a per-actor copy only while not fully alive
	for entry in info.get("parts", []):
		var fur := entry[0] as MeshInstance3D
		if not is_instance_valid(fur) or not String(fur.name).contains("_FurCards_") or fur.mesh == null:
			continue
		var fm := fur.mesh.surface_get_material(0) as BaseMaterial3D
		if fm == null or not fm.emission_enabled:
			continue
		if value >= 0.999:
			fur.material_override = null
			continue
		var faded := fur.material_override as BaseMaterial3D
		if faded == null:
			faded = fm.duplicate() as BaseMaterial3D
			fur.material_override = faded
		faded.emission_energy_multiplier = fm.emission_energy_multiplier * clampf(value, 0.0, 1.0)
