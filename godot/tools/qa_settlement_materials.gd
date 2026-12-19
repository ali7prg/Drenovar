extends SceneTree
## Run against the imported project or an exported pack, after building VI–XI.
## godot --headless --path godot/project -s /absolute/path/qa_settlement_materials.gd -- --require-late

const Weather = preload("res://src/weathered_surfaces.gd")
const Reveal = preload("res://src/build_reveal.gd")
const LATE := "res://assets/city/architecture-v6/manifest.json"
var failures := []
var checks := 0
# Hold the original .tres files for the mixed town, just like the live city.
# This also avoids reloading their old premium textures for every single mesh.
var sources := {}
var textures := {}
var loam_maps := {}
var coverage := {"gneiss": 0, "sand": 0, "path": 0}
var finishes := {}
var visits := 0
var emitters := 0
var mapped_faces := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		failures.append(why)
		if failures.size() <= 12:
			push_error(why)

func examine_maps(material: BaseMaterial3D, label: String) -> void:
	check(material.normal_enabled and material.normal_texture != null and material.uv1_scale.x > 0.0
		and material.ao_enabled, label + " face map inputs")
	check(material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
		label + " filtering")
	check(material.ao_texture == material.roughness_texture and
		material.ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED and
		material.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_GREEN, label + " ORM")
	for map: Texture2D in [material.albedo_texture, material.normal_texture, material.ao_texture]:
		check(map != null, label + " missing map")
		if map == null:
			continue
		var is_loam := map.resource_path.begins_with(Weather.ROOT + "loam-")
		if not is_loam and not map.resource_path.begins_with(Weather.ROOT + "settlement/"):
			continue
		var seen := loam_maps if is_loam else textures
		if seen.has(map.resource_path):
			continue
		check(map.get_size() == Vector2(512, 512), label + " map dimensions")
		if DisplayServer.get_name() != "headless":
			var image := map.get_image()
			check(image != null and image.get_mipmap_count() == 9, label + " complete mip chain")
		seen[map.resource_path] = true

func examine_reveal(active: ShaderMaterial, label: String) -> void:
	var shader := Reveal.reveal_material(active, Reveal.LEAVE, 10.0)
	var expected := Weather.GROUND_CONSTRUCTION if active.shader == Weather.GROUND else Weather.CONSTRUCTION
	check(shader != active and shader.shader == expected, label + " build shader")
	if active.shader == Weather.GROUND:
		for param in ["boundary", "half_width", "weather", "shoulder"]:
			check(active.get_shader_parameter(param) != null and
				active.get_shader_parameter(param) == shader.get_shader_parameter(param), label + " verge " + param)
	check(shader.get_shader_parameter("build_mode") == Reveal.LEAVE, label + " build phase")
	Reveal.set_time([shader], 0.33)
	check(absf(shader.get_shader_parameter("build_t") - 0.33) < 0.001, label + " build time")
	for param in ["grain", "bump", "orm", "ambient_map", "surface_offset", "tint", "courses", "repeats", "relief", "metal", "reflection"]:
		check(shader.get_shader_parameter(param) == active.get_shader_parameter(param), label + " construction " + param)

func verify_coordinates(mesh: ArrayMesh, index: int, label: String) -> void:
	# The authored mesh has construction data but no UV1. Simulate the
	# orthonormal basis used by the material in place of a second UV set.
	var arrays := mesh.surface_get_arrays(index)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var clocks: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	check(verts.size() == norms.size() and clocks.size() == verts.size() and verts.size() % 3 == 0, label + " array sizes")
	for j in range(0, verts.size(), 3):
		var n := norms[j].normalized()
		var u := (Vector3.UP if absf(n.y) < 0.998 else Vector3.FORWARD).cross(n).normalized()
		var v := u.cross(n)
		if not u.is_normalized() or not v.is_normalized() or not n.is_finite() or not clocks[j].is_finite():
			check(false, label + " invalid texture basis")
			return
		for k in [j + 1, j + 2]:
			var edge := verts[k] - verts[j]
			var projected := Vector2(edge.dot(u), edge.dot(v))
			if not projected.is_finite() or absf(projected.length() - edge.length()) > 0.0005:
				check(false, label + " texture stretch " + str(k))
				return
		mapped_faces += 1
	check(true, label + " mapping")

func verify_scene(path: String, early: bool) -> void:
	var packed := load(path) as PackedScene
	check(packed != null, path + " load")
	if packed == null:
		return
	var instance := packed.instantiate()
	if instance == null:
		check(false, path + " instantiate")
		return
	# A scene with a missing external .res can still load and instantiate.
	var part := instance.get_node_or_null("Architecture") as MeshInstance3D
	var ready := part != null and part.mesh != null and part.mesh.get_surface_count() > 0
	check(ready, path + " architecture surfaces")
	if not ready:
		instance.free()
		return
	for i in part.mesh.get_surface_count():
		var source := part.get_active_material(i) as BaseMaterial3D
		check(source != null, path + " original surface")
		if source == null:
			continue
		sources[source.resource_path] = source
		var key := source.resource_path.get_file().get_slice(".", 0)
		var label := path.get_file() + "/" + key
		var tint := source.albedo_color
		var texture := source.albedo_texture
		Weather.prepare_surface(part, i)
		var surface := part.get_active_material(i)
		var active: BaseMaterial3D = surface.get_meta(&"finish") if surface is ShaderMaterial else surface
		if early:
			visits += 1
			verify_coordinates(part.mesh, i, label)
			if active.ao_enabled:
				var type := path.get_file().left(6)
				var verge := (key == "path" and type in ["ALT-05", "RES-02", "RES-03", "RES-04", "SUP-03"]) \
					or (key in ["earth", "water"] and type == "ALT-07") or (key == "leaves" and type == "MIL-02")
				var expected := Weather.GROUND if verge else Weather.SURFACE
				check(surface is ShaderMaterial and surface.shader == expected, label + " missing finish")
				if surface is ShaderMaterial:
					check(surface.get_shader_parameter("ambient_map") == Weather.AMBIENT, label + " visibility binding")
					check(surface.get_shader_parameter("grain") == active.albedo_texture, label + " albedo")
					check(surface.get_shader_parameter("bump") == active.normal_texture, label + " normal")
					check(surface.get_shader_parameter("orm") == active.ao_texture, label + " response")
					examine_reveal(surface, label)
			check(active != source and source == part.mesh.surface_get_material(i), label + " instance override")
			check(source.albedo_color == tint and source.albedo_texture == texture, label + " source mutation")
			if key == "water" and path.get_file().begins_with("ALT-07-"):
				key = "fish_pond"
				check(active.normal_texture == load("res://assets/river/ripple_normal.res"), label + " water normal")
			if key == "shingle" and path.get_file().begins_with("ECO-05-1."):
				key = "silvered"
			if key == "stone_rough" and path.get_file().left(6) in ["RES-02", "RES-03"]:
				key = "gneiss"
			if path.get_file().left(8) in ["ECO-05-4", "ECO-05-5", "SUP-03-5"]:
				key = Weather.CIVIC_FINISHES.get(key, key)
			if Weather.VILLAGE.has(key):
				check(active.albedo_color.is_equal_approx(Weather.VILLAGE[key][2]), label + " tint leaked between levels")
			if coverage.has(key):
				coverage[key] += 1
			if key == "stone_rough" or coverage.has(key):
				var family := "loam"
				if key == "gneiss":
					family = "settlement/gneiss"
				elif key == "stone_rough":
					family = "settlement/limestone"
				var base := Weather.ROOT + family
				check(active.albedo_texture == load(base + "-albedo.png")
					and active.normal_texture == load(base + "-normal.png")
					and active.ao_texture == load(base + "-orm.png"), label + " " + family)
			if finishes.has(key):
				check(finishes[key] == active, label + " cache miss")
			else:
				finishes[key] = active
				if Weather.VILLAGE.has(key):
					examine_maps(active, label)
			Weather.prepare_surface(part, i)
			check(part.get_active_material(i) == surface, label + " second pass")
		elif not early:
			check(active == source and part.get_surface_override_material(i) == null, label + " late override")
			if key in ["sand", "path"]:
				check(active.albedo_texture == texture, label + " late work yard")
			check(active.albedo_texture == null or
				not active.albedo_texture.resource_path.begins_with(Weather.ROOT + "settlement/"), label + " late palette")
		if early and source.emission_enabled and texture == null:
			emitters += 1
			check(active.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
				and active.emission_enabled, label + " untextured emission")
	instance.free()

## VI starts by taking down a copy of the actual level V building.
## This copy lives under architecture-v6, but its surfaces must stay
## identical to the standing level V, even in a town with VI models.
func verify_departure(standing_path: String, leaving_path: String) -> void:
	var standing: Node3D = load(standing_path).instantiate()
	var leaving: Node3D = load(leaving_path).instantiate()
	var a := standing.get_node_or_null("Architecture") as MeshInstance3D
	var b := leaving.get_node_or_null("Architecture") as MeshInstance3D
	var matching := a != null and b != null and a.mesh != null and b.mesh != null \
		and a.mesh.get_surface_count() == b.mesh.get_surface_count()
	check(matching,leaving_path + " surface count")
	if matching:
		for index in a.mesh.get_surface_count():
			Weather.prepare_surface(a,index)
			Weather.prepare_surface(b,index)
			var original := a.mesh.surface_get_arrays(index)
			var outgoing := b.mesh.surface_get_arrays(index)
			check(original[Mesh.ARRAY_VERTEX] == outgoing[Mesh.ARRAY_VERTEX]
				and original[Mesh.ARRAY_NORMAL] == outgoing[Mesh.ARRAY_NORMAL],
				leaving_path + " mismatched V faces " + a.mesh.surface_get_name(index))
			check(a.get_active_material(index) == b.get_active_material(index),
				leaving_path + " mismatched V finish " + a.mesh.surface_get_name(index))
	standing.free()
	leaving.free()

func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var late: Dictionary = {}
	if FileAccess.file_exists(LATE):
		late = JSON.parse_string(FileAccess.get_file_as_string(LATE)).levels
	if "--require-late" in OS.get_cmdline_user_args():
		check(late.size() == 27, "VI–XI manifest")
	# In a mixed town, a shared surface may already have been loaded by a later tier.
	if late.has("ECO-05"):
		verify_scene(late["ECO-05"]["6"].path, false)
	var early_count := 0
	for type: String in data.levelModels:
		for tier in range(1, 6):
			verify_scene(data.levelModels[type][str(tier)].path, true)
			early_count += 1
		if DisplayServer.get_name() != "headless":
			await process_frame
	var late_count := 0
	for type: String in late:
		verify_departure(data.levelModels[type]["5"].path, late[type]["6"].upgrade_from_path)
		for tier in range(6, 12):
			verify_scene(late[type][str(tier)].path, false)
			late_count += 1
		if DisplayServer.get_name() != "headless":
			await process_frame
	check(early_count == 135 and visits > 0, "all settlement levels")
	check(emitters > 0, "lamp coverage")
	for key: String in Weather.CIVIC_FINISHES:
		var civic: String = Weather.CIVIC_FINISHES[key]
		check(finishes.has(civic) and finishes.has(key) and finishes[key] != finishes[civic],
			civic + " shared with unrelated buildings")
	check(coverage.gneiss == 10, "quarry and mine outcrops at each level")
	check(coverage.sand > 0 and coverage.path > 0, "work yard coverage")
	check(textures.size() == 15 and loam_maps.size() == 3, "settlement and shared loam maps")
	print(JSON.stringify({"checks":checks, "mapped_triangles":mapped_faces, "levels_I_V":early_count, "levels_VI_XI":late_count,
		"overrides":visits, "shared_finishes":finishes.size(), "maps":textures.size(),
		"loam_maps":loam_maps.size(), "coverage":coverage,
		"emissive_surfaces":emitters, "failures":failures.slice(0, 12)}))
	quit(0 if failures.is_empty() else 1)
