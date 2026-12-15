extends SceneTree
## Load through the actual actor pipeline, including the UV2 manifest and glow overrides.
## Run from godot/project with -s <absolute path to this file>. Set OUT to save close-ups
## in a graphical run. Use -- --reference only for rendering a pre-change comparison.
const ROWS := {
	"cages": ["cage_wood", "cage_iron", "cage_root"],
	"keys": ["artifact_amber_crystal", "artifact_bone_key", "artifact_bronze_seal", "artifact_stone_rune"],
	"locks": ["mechanism_trail_cache", "mechanism_rune_lock", "mechanism_winch_sequence", "mechanism_paired_latch"],
}
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error(label)
		failures += 1

func run() -> void:
	var rig_script = load("res://src/forest_rescue/game/actor_rig.gd")
	var reference := OS.get_cmdline_user_args().has("--reference")
	var out := OS.get_environment("OUT")
	var capture := not out.is_empty() and DisplayServer.get_name() != "headless"
	if capture:
		DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(1440, 560)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color("#29343a")
	camera.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	camera.environment.ambient_light_color = Color("#ccdff2")
	camera.environment.ambient_light_energy = 0.54
	camera.environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	root.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -32, 0)
	sun.light_color = Color("#ffe4b8")
	sun.light_energy = 2.04
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 28.0
	root.add_child(sun)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40, 40)
	floor_mesh.mesh = plane
	var soil := StandardMaterial3D.new()
	soil.albedo_color = Color("#806953")
	soil.albedo_texture = load("res://assets/city/premium/surfaces07/soil-albedo.webp")
	soil.uv1_scale = Vector3.ONE * 8
	floor_mesh.material_override = soil
	root.add_child(floor_mesh)
	for row: String in ROWS:
		var group := Node3D.new()
		root.add_child(group)
		var names: Array = ROWS[row]
		for index in names.size():
			var id: String = names[index]
			var path := "res://assets/forest_rescue/props/lf_%s.glb" % id
			var rig = rig_script.new()
			group.add_child(rig)
			rig.setup("test_" + id, path)
			rig.poll_load(true)
			if not rig.is_ready():
				check(false, id + " failed to load")
				continue
			rig.set_lod(0, true)
			rig.set_glow(1.6)
			var bounds := AABB()
			var surfaces := 0
			var found_uv2 := false
			var relief := false
			for mesh: MeshInstance3D in rig.model.find_children("*", "MeshInstance3D", true, false):
				if not mesh.visible or mesh.mesh == null:
					continue
				var box := mesh.global_transform * mesh.get_aabb()
				bounds = bounds.merge(box) if bounds.has_surface() else box
				for i in mesh.mesh.get_surface_count():
					var mat := mesh.get_active_material(i)
					if mat == null or mat.resource_name.ends_with("_glow"):
						continue
					surfaces += 1
					if reference:
						continue
					if not (mat is ShaderMaterial and mat.shader.resource_path.ends_with("/forest_surface.gdshader")):
						check(false, id + " has an unlit surface")
						continue
					relief = relief or mat.get_shader_parameter("relief") != null
					found_uv2 = found_uv2 or mat.get_shader_parameter("albedo_uv2") == true
					check(mat.get_shader_parameter("surface_data") != null, id + " roughness")
			check(bounds.has_surface() and surfaces > 0, id + " visible")
			if not reference:
				check(relief, id + " relief")
				check(found_uv2 == (not rig_script.glb_uv2_materials(path).is_empty()), id + " UV channel")
			var scale_factor := 2.15 / maxf(0.01, bounds.size[bounds.size.max_axis_index()])
			rig.scale *= scale_factor
			rig.rotation.y = 0.24 if row != "keys" else 0.12
			rig.position = Vector3((index - (names.size() - 1) * 0.5) * 2.65, 0.01, 0.0) \
				- rig.basis * Vector3(bounds.get_center().x, bounds.position.y, bounds.get_center().z)
		if capture:
			camera.size = 2.78 * names.size() * root.get_visible_rect().size.y / root.get_visible_rect().size.x
			camera.position = Vector3(0, 4.0, 10)
			camera.look_at(Vector3(0, 0.99, 0), Vector3.UP)
			for i in 3:
				await process_frame
			await RenderingServer.frame_post_draw
			check(root.get_texture().get_image().save_png(out.path_join(row + ".png")) == OK, row + " capture")
		group.hide()
		await process_frame
	print("SURFACES checks=", checks, " failures=", failures)
	quit(int(failures != 0))
