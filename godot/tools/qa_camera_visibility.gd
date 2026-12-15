extends SceneTree
## CPU time spent updating visibility along a deterministic camera sweep.
## Run with godot --headless -s <absolute path> from godot/project.
## Compare like-for-like Godot builds on an idle machine. This does not measure GPU time.

var stage

func _initialize() -> void:
	call_deferred("run")

func sweep(label: String, pos: Vector3, zoom: float, yaw := 0.0) -> void:
	var records: Array[float] = []
	var count := 0
	var masks := 0
	for i in 90:
		stage.zoom = zoom
		stage.target = pos + Vector3(cos(i * 0.13) * 24, 0, sin(i * 0.17) * 23)
		stage.world_yaw = 0.0 if stage.map_name == "city" else yaw + 0.03 * i
		stage.update_camera(0, true)
		var ms: float = stage.last_cull_ms
		if stage.forest_world:
			ms += float(stage.forest_world.last_cull.get("cull_ms", 0.0))
		if i >= 10:
			records.append(ms)
		for batch in stage.render_batches:
			if batch.node.visible:
				count += batch.visible
				for near in batch.get("near_trees", []):
					count += near.visible
				masks += hash(batch.mask)
	records.sort()
	print("BENCH ", label, " p50 ", records[40], " P95 ", records[75],
			" instances ", count, " mask ", masks, " batch ", stage.render_batches.size())

func run() -> void:
	load("res://src/forest_rescue/world/forest_flags.gd").set_eager(1)
	var landscape = load("res://src/landscape.gd")
	root.size = Vector2i(1366, 720)
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var state = data.demo
	for building in state.city.buildings:
		building.level = 5
	stage = landscape.new()
	root.add_child(stage)
	landscape.launching = true
	stage.visible = false
	await stage.setup(data, state, "city", {})
	var world = stage.forest_world
	if not world:
		push_error("Forest must be attached for the camera benchmark.")
		quit(1)
		return
	var bits := PackedByteArray()
	bits.resize(392)
	bits.fill(255)
	world.apply_adventure({
		"campaignId":"forest_rescue_v1", "schemaVersion":1,
		"access":{"unlocked":true, "hallLevel":5}, "intro":{"status":"acknowledged"},
		"fog":{"explorationLocked":false, "columns":56, "rows":56, "cellSize":4,
			"origin":{"x":-112, "z":-112}, "visibleBase64":Marshalls.raw_to_base64(bits), "revision":3},
		"pois":[], "squad":{"node":"lf_site_12", "move":null}
	})
	world.fog.finish_now()
	world.fog.set_dim(0.0)
	stage.visible = true
	sweep("town", Vector3(4, 0, -4), 46.0)
	sweep("camp", world.poi_position("lf_site_01"), 25.0)
	stage.visible = false
	stage.free()
	await process_frame
	stage = landscape.new()
	root.add_child(stage)
	await stage.setup(data, state, "world", {})
	stage.visible = true
	sweep("world", Vector3(-40, 0, -30), 54.0, 0.6)
	sweep("map", Vector3.ZERO, 138.0)
	stage.free()
	await process_frame
	quit()
