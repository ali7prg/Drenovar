extends SceneTree

## Exercise the settlement's two-column upgrade panel. The V6 stage has a
## different camera and is covered by qa_hall_preview.gd.
var checks := 0
var failures := 0
var out := ""
var game

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", message)

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
			DirAccess.make_dir_recursive_absolute(out)
	run.call_deferred()

# A vertex reaches its horizontal extremum when its radius lies on the
# camera's right axis and vertical extrema when it lies on the depth axis.
# Test the entire turn analytically, including angles between frames.
func turn_bounds(scene: PackedScene, scale: float, camera: Camera3D) -> Vector3:
	var model := scene.instantiate() as Node3D
	var mesh := model.get_node("Architecture") as MeshInstance3D
	var basis := camera.transform.basis
	var up := basis.y.y
	var depth := Vector2(basis.y.x, basis.y.z).length()
	var radius := 0.0
	var high := -INF
	var low := INF
	var xf := model.transform * mesh.transform
	for i in mesh.mesh.get_surface_count():
		var vertices: PackedVector3Array = mesh.mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
		for v in vertices:
			var p := (xf * v) * scale
			var r := Vector2(p.x, p.z).length()
			radius = maxf(radius, r)
			high = maxf(high, p.y * up + r * depth)
			low = minf(low, p.y * up - r * depth)
	model.free()
	return Vector3(radius, low, high)

func verify_turn(view: SubViewport, camera: Camera3D) -> void:
	var limits := {}
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	for type: String in data.levelModels:
		for level in range(1, 6):
			var item: Dictionary = data.levelModels[type][str(level)]
			limits["%s-%d" % [type, level]] = turn_bounds(load(item.path), float(item.get("scale", 1.0)), camera)
	check(limits.size() == 135, "coverage")
	var height := camera.position.dot(camera.transform.basis.y)
	for width in [118, 146, 170, 240, 372]:
		var card := view.get_parent() as SubViewportContainer
		card.size = Vector2(width, 170)
		check(view.size == Vector2i(width, 170), "container resize " + str(width))
		var half := camera.size * 0.5
		var right := half * float(width) / 170.0
		var min_margin := INF
		for key: String in limits:
			var ext: Vector3 = limits[key]
			var side := (right - ext.x) / (2 * right)
			var top := (half + height - ext.z) / (2 * half)
			var base := (half - height + ext.y) / (2 * half)
			var margin := minf(side, minf(top, base))
			min_margin = minf(min_margin, margin)
			check(margin >= 0.02, "%s clipped at %d px (margin %.4f)" % [key, width, margin])
		print("TURN width=%d height=170 min_margin=%.4f hall_V=%.4f" % [
				width, min_margin, (half + height - limits["ECO-05-5"].z) / (2 * half)])

func open_pair(hall: Dictionary) -> void:
	game.inspect_building(hall)
	var start := Time.get_ticks_msec()
	var frames := 0
	while Time.get_ticks_msec() - start < 120000:
		await process_frame
		frames += 1
		var ready := true
		for level in [4, 5]:
			var card = game.modal_body.find_child("UpgradePreview%d" % level, true, false)
			if card == null or card.get_child_count() != 1 or card.get_parent().get_node("PreviewFallback").visible:
				ready = false
		if ready:
			print("PAIR ready in ", frames, " frames")
			return
	check(false, "two models timed out after %d frames" % frames)

func run() -> void:
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while not game.launch_done or game.scene_loading or not is_instance_valid(game.stage):
		await process_frame
	game.smoke = true
	# Let the launch screen finish its transition before opening a panel.
	for tick in 12:
		await process_frame
	var hall: Dictionary = game.state.city.buildings.filter(func(b): return b.type == "ECO-05").front().duplicate()
	hall.level = 4
	# Two pending requests for each scene. The first pair loses its parent
	# before the first texture is drawn. Opening a new pair must still work.
	game.inspect_building(hall)
	game.close_modal()
	await open_pair(hall)
	if failures == 0:
		var cameras: Array[Camera3D] = []
		var views: Array[SubViewport] = []
		for level in [4, 5]:
			var card: SubViewportContainer = game.modal_body.find_child("UpgradePreview%d" % level, true, false)
			var view := card.get_child(0) as SubViewport
			var path: String = game.data.levelModels["ECO-05"][str(level)].path
			var part := view.find_child("Architecture", true, false) as MeshInstance3D
			check(part != null and part.get_parent().scene_file_path == path, "model " + path)
			check(part != null and part.get_surface_override_material(0) is ShaderMaterial, "city finish " + path)
			check(ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "unclaimed scene " + path)
			views.append(view)
			cameras.append(view.get_camera_3d())
			print("CARD ", level, " size=", view.size, " camera=", cameras.back().size)
		check(is_equal_approx(cameras[0].size, cameras[1].size), "shared plot scale")
		if not out.is_empty():
			for _tick in 3:
				await process_frame
			await RenderingServer.frame_post_draw
			check(root.get_texture().get_image().save_png(out.path_join("panel.png")) == OK, "panel PNG")
			for i in 2:
				check(views[i].get_texture().get_image().save_png(out.path_join("hall_%d.png" % (i+4))) == OK, "hall PNG")
		verify_turn(views[1], cameras[1])
	game.close_modal()
	var paths: Array[String] = []
	for level in [4, 5]:
		paths.append(game.data.levelModels["ECO-05"][str(level)].path)
	game.inspect_building(hall)
	game.free()
	for path in paths:
		check(ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "scene exit " + path)
	await preload("../project/qa_scene_shutdown.gd").release_audio(self)
	print("QA_UPGRADE_PREVIEW checks=%d failures=%d" % [checks, failures])
	quit(int(failures > 0))
