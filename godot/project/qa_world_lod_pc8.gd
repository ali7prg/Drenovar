extends SceneTree
## QA only (pc8 → pc9): the world map's neighbour settlements (house/hall batches) at a coarser mesh LOD.
## The game is paused (frozen poses), the camera on the parade at three zooms; for each LOD bias the
## frame is drawn and compared with the full-detail frame pixel by pixel round the parade.
##   DRENOVAR_PC=1 xvfb-run godot --path . --rendering-driver vulkan --rendering-method forward_plus \
##     --resolution 1920x1080 -s qa_parade_lod_pc8.gd -- --server=http://127.0.0.1:8801 --out=<dir>

var game: Node
var out := "user://world-lod"
var rows: Array = []
var ZOOMS: Array = [40.0, 70.0, 100.0, 160.0, 260.0]
var BIASES: Array = [0.5, 0.25, 0.1]
var auto := false   # --auto: the game's own choice (landscape.present_parade) against the full models

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		if arg.begins_with("--zooms="):
			ZOOMS = Array(arg.trim_prefix("--zooms=").split(",")).map(func(z): return float(z))
		if arg == "--auto":
			auto = true
		if arg.begins_with("--biases="):
			BIASES = Array(arg.trim_prefix("--biases=").split(",")).map(func(z): return float(z))
	DirAccess.make_dir_recursive_absolute(out)
	call_deferred("run")

func until(condition: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true

func drawn(frames := 3) -> Image:
	for i in frames:
		await RenderingServer.frame_post_draw
	return root.get_texture().get_image()

func town_batches() -> Array:
	var group: Node = game.stage.find_child("Settlements", false, false)
	return group.find_children("*", "GeometryInstance3D", true, false) if group != null else []

func bias(value: float) -> void:
	for g in town_batches():
		(g as GeometryInstance3D).lod_bias = value

## Pixels round the parade (its soldiers' screen box + 20 px) that differ by more than 8/255 in a channel.
func difference(a: Image, b: Image, box: Rect2i) -> Dictionary:
	var count := 0
	var worst := 0.0
	var pixels := 0
	for y in range(box.position.y, box.end.y):
		for x in range(box.position.x, box.end.x):
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			var d := maxf(absf(p.r - q.r), maxf(absf(p.g - q.g), absf(p.b - q.b)))
			pixels += 1
			worst = maxf(worst, d)
			if d > 8.0 / 255.0:
				count += 1
	return {"pixels": pixels, "differ": count, "max": snappedf(worst * 255.0, 1.0)}

func parade_box() -> Rect2i:
	var size := root.get_texture().get_size()
	return Rect2i(Vector2i.ZERO, Vector2i(size))

func apply_back(value: float) -> void:
	bias(value)

func parade_box_unused() -> Rect2i:
	var camera: Camera3D = game.stage.camera
	var box := Rect2()
	var first := true
	for g in game.stage.parade.find_children("*", "MeshInstance3D", true, false):
		var aabb: AABB = (g as MeshInstance3D).global_transform * (g as MeshInstance3D).get_aabb()
		for i in 8:
			var p := camera.unproject_position(aabb.get_endpoint(i))
			box = Rect2(p, Vector2.ZERO) if first else box.expand(p)
			first = false
	var size := root.get_texture().get_size()
	var r := Rect2i(box.grow(20)).intersection(Rect2i(Vector2i.ZERO, Vector2i(size)))
	return r

func soldier_px() -> float:
	var camera: Camera3D = game.stage.camera
	var soldier: Variant = game.stage.parade.find_children("*", "MeshInstance3D", true, false).front()
	if soldier == null:
		return 0.0
	var aabb: AABB = (soldier as MeshInstance3D).global_transform * (soldier as MeshInstance3D).get_aabb()
	var top: Vector2 = camera.unproject_position(aabb.position + Vector3(aabb.size.x * 0.5, aabb.size.y, aabb.size.z * 0.5))
	var foot: Vector2 = camera.unproject_position(aabb.position + Vector3(aabb.size.x * 0.5, 0, aabb.size.z * 0.5))
	return top.distance_to(foot)

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	await until(func(): return game.launch_done and is_instance_valid(game.stage) and not game.scene_loading, 1200.0)
	await until(func(): return str(game.stage.get("forest_attach_state")) == "attached", 1200.0)
	await game.show_scene("world")
	await until(func(): return game.map_name == "world" and not game.scene_loading, 900.0)
	for i in 60:
		await process_frame
	game.close_modal()
	game.hud.visible = false
	var centre: Vector3 = game.stage.target
	for zoom in ZOOMS:
		paused = false
		game.stage.target = centre
		game.stage.zoom = zoom
		game.stage.update_camera(0, true)
		game.stage.update_visible_batches()
		for i in 30:
			await process_frame
		paused = true
		Engine.time_scale = 0.0   # shader TIME stops too: water, wind and grass hold still
		if auto:
			var chosen: float = game.stage.parade_lod_bias
			var own := await drawn()
			var prims_own := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
			bias(1.0)
			var full_auto := await drawn()
			var prims_full_auto := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
			var d := difference(own, full_auto, parade_box())
			var px := soldier_px() * root.get_final_transform().get_scale().y
			rows.append({"zoom": zoom, "window_px": snappedf(px, 0.1), "chosen_bias": chosen, "primitives_own": prims_own, "primitives_full": prims_full_auto, "diff": d})
			print("WORLD_AUTO window %s zoom %d soldier %.1f window px: bias %.2f, prims %d (full models %d), differ %d of %d px (max %d/255)" % [
				str(DisplayServer.window_get_size()), zoom, px, chosen, prims_own, prims_full_auto, d.differ, d.pixels, d.max])
			apply_back(chosen)
			Engine.time_scale = 1.0
			continue
		bias(1.0)
		var full := await drawn()
		var full_again := await drawn()
		var prims_full := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		var box := parade_box()
		var noise := difference(full, full_again, box)
		full.save_png(out.path_join("zoom%d-bias1.png" % zoom))
		for b in BIASES:
			bias(b)
			var coarse := await drawn()
			var prims := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
			var diff := difference(full, coarse, box)
			coarse.save_png(out.path_join("zoom%d-bias%s.png" % [zoom, str(b)]))
			var row := {"zoom": zoom, "soldier_px": snappedf(soldier_px(), 0.1), "bias": b, "primitives_full": prims_full, "primitives": prims,
				"box": var_to_str(box), "noise": noise, "diff": diff}
			rows.append(row)
			row["window_px"] = snappedf(row.soldier_px * root.get_final_transform().get_scale().y, 0.1)
			print("WORLD_LOD window %s zoom %d soldier %.1f px (%.1f window px) bias %.2f: prims %d -> %d; region %d px, noise %d px, differ %d px (max %d/255)" % [
				str(DisplayServer.window_get_size()), zoom, row.soldier_px, row.window_px, b, prims_full, prims, diff.pixels, noise.differ, diff.differ, diff.max])
		bias(1.0)
		Engine.time_scale = 1.0
	paused = false
	var file := FileAccess.open(out.path_join("parade-lod.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(rows, " "))
	quit(0)
