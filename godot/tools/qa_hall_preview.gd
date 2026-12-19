extends SceneTree
## Turn the real pair of live upgrade tiles and inspect the scenes on both
## sides of the IV/V transition. Optional --out=DIR for unmodified PNGs.
var failures := 0
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", message)

func _initialize() -> void:
	call_deferred("run")

# Project the occupied vertices, not the empty upper corners of an
# axis-aligned box. Track the minimum headroom throughout the turn.
func measure(stage, part: MeshInstance3D) -> float:
	var xf: Transform3D = stage.camera.global_transform.affine_inverse() * part.global_transform
	var highest := -INF
	var mesh := part.mesh as ArrayMesh
	var across := Vector3(xf.basis.x.y, xf.basis.y.y, xf.basis.z.y)
	for i in mesh.get_surface_count():
		var points: PackedVector3Array = mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
		for v in points:
			highest = maxf(highest, across.dot(v))
	return 0.5 - (xf.origin.y + highest) / stage.camera.size

func run() -> void:
	var dest := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			dest = arg.trim_prefix("--out=")
	var graphics := DisplayServer.get_name() != "headless"
	if not dest.is_empty():
		DirAccess.make_dir_recursive_absolute(dest)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	# As in main.gd, concept ids come from the later model table.
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/architecture-v6/manifest.json"))
	for type: String in manifest.levels:
		if not data.levelModels.has(type):
			data.levelModels[type] = {}
		data.levelModels[type].merge(manifest.levels[type], false)
	# main.gd normally warms these textures before any of the upgrade
	# tiles draw. Load the sun here before the tile worker starts.
	var kit = preload("res://src/ui_kit.gd")
	check(kit.tex("kit_solar") != null, "Missing upgrade background")
	var stage = load("res://src/building_stage.gd").new()
	root.size = Vector2i(1536, 864)
	stage.size = Vector2(root.size)
	stage.setup(data, "B01", 4)
	if stage.runtime_id != "ECO-05" or stage.paths.has(""):
		push_error("No town hall pair " + str(stage.paths))
		stage.free()
		quit(2)
		return
	root.add_child(stage)
	stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stage.build_world()
	var started := Time.get_ticks_msec()
	while stage.models_placed < 2 or not stage.tiles_waiting.is_empty() or stage.intro_msec < 0 or stage.intro_running():
		if Time.get_ticks_msec() - started > 120000:
			push_error("Upgrade tiles did not finish")
			quit(2)
			return
		await process_frame
	check(stage.runtime_id == "ECO-05", "Wrong type on the hall tile")
	var models: Array[MeshInstance3D] = []
	for i in 2:
		var path: String = data.levelModels["ECO-05"][str(i + 4)].path
		check(stage.paths[i] == path, "Wrong map model in upgrade window")
		var model = null
		for child in stage.mounts[i].get_children():
			if child.scene_file_path == path:
				model = child
		check(is_instance_valid(model) and model.has_node("Architecture"), "Missing model on the tile")
		if is_instance_valid(model):
			var mesh := model.get_node("Architecture") as MeshInstance3D
			models.append(mesh)
			check(mesh.is_visible_in_tree() and mesh.mesh.get_surface_count() > 4, "Hall mesh hidden or empty")
			check(mesh.mesh.resource_path == path.get_basename() + ".res", "Mesh path mismatch")
	stage.drag_begin()
	for angle in [0, 39, 129, 219, 309]:
		var turn := deg_to_rad(float(angle))
		stage.drag_by((turn - float(stage.spin)) / 0.0085)
		for tick in 3:
			await process_frame
		for i in 2:
			check(absf(angle_difference(float(stage.mounts[i].rotation.y), turn)) < 0.002, "Uneven rotation")
		for part in models:
			var headroom := measure(stage, part)
			print("HALL_HEADROOM ", angle, " ", part.mesh.resource_path.get_file(), " ", snappedf(headroom, 0.00001))
			check(headroom >= 0.019, "Roof clipped at %d degrees" % angle)
		if graphics and not dest.is_empty():
			await RenderingServer.frame_post_draw
			var frame := root.get_texture().get_image()
			check(frame.save_png(dest.path_join("hall_%03d.png" % angle)) == OK, "Preview capture failed")
			print("HALL_VIEW ",angle," ",frame.get_size())
	stage.drag_end()
	await preload("../project/qa_scene_shutdown.gd").release(self, stage)
	print("HALL_PREVIEW checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
