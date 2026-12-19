extends "qa_settlement_views.gd"
## CPU-side regression, run with disposable XDG_DATA_HOME. No window, saved graphics choice or GPU benchmark.
## DRENOVAR_PC=1 DRENOVAR_PC_GRAPHICS=balanced godot --headless --rendering-method forward_plus --path godot/project -s ../tools/qa_settlement_pc.gd
const Graphics = preload("res://src/pc/pc_graphics.gd")
const DesktopProfile = preload("res://src/pc/pc_profile.gd")
const Canopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const HALL := Vector3(-5, 0, -5)
const OVERVIEW := Vector3(7.45, 0, 2.15)
const STEPS := 16
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)
		push_error(message)

func exercise() -> void:
	result_code = 1
	if game.pc_profile == null or Graphics.level != "balanced":
		push_error("Set DRENOVAR_PC=1 DRENOVAR_PC_GRAPHICS=balanced")
		result_code = 2
		return
	root.size = Vector2i(1920, 1080)
	prepare(5)
	await settle_projection()
	report = {"seed": SEED, "viewport": str(root.size), "impostors": world.impostors.available,
		"fog_bits": Fog.count_bits(world.displayed_bits), "camera_far": stage.camera.far,
		"atlas": world.impostors.source, "renderer": RenderingServer.get_current_rendering_method(),
		"profiles": {}, "routes": {}, "overview": {}}
	var markers := {}
	for mark in stage.place_markers:
		if mark.kind == "building":
			markers[mark.item.type] = true
	check(markers.size() == 27, "Expected all 27 building types")
	check(report.fog_bits == 56 * 56, "Expected fully explored level V")
	check_profiles()
	for size in [24, 64, 123, 185]:
		pan(size) # Warm buffer capacities and the route's visible set.
		report.routes[str(size)] = pan(size)
	for size in [123, 134, 136, 150, 152, 185, 190]:
		point_at(OVERVIEW, size)
		var houses := 0
		for building in stage.buildings.get_children():
			houses += int(building.is_visible_in_tree())
		var row := count_forest({})
		row.houses = houses
		row.walls = stage.walls.visible
		report.overview[str(size)] = row
		check(houses == 27 and row.walls, "Buildings disappeared at zoom %d" % size)
		check(row.trees[2] > 0, "Missing distant trees at zoom %d" % size)
	report.failures = failures
	save_json("pc", report)
	print("PC LOD ", out.path_join("pc.json"), " failures=", failures)
	result_code = 0 if failures.is_empty() else 1

func check_profiles() -> void:
	for invalid in [NAN, INF, -INF, -1.0, 0.0, 24.0]:
		for full_rate in [true, false]:
			check(DesktopProfile.cap_at_refresh_rate(invalid, full_rate) == 0,
				"Invalid refresh rate must not produce a 1 fps cap")
	for pair in [[60.0,61], [100.0,101], [120.0,61], [144.0,73], [165.0,56], [240.0,61]]:
		check(DesktopProfile.cap_at_refresh_rate(pair[0], false) == pair[1], "Unexpected display divisor")
		check(DesktopProfile.cap_at_refresh_rate(pair[0], true) == int(pair[0]) + 1, "Unexpected native refresh cap")
	point_at(Atlas.BRIDGE_CENTER, 64)
	var preview := SubViewport.new()
	preview.disable_3d = true
	game.add_child(preview)
	var graphics = game.pc_profile.graphics
	for name in ["high", "light", "balanced"]:
		var old: Dictionary = world.last_cull
		graphics.set_level(name)
		stage.update_camera(0.0)
		var row := count_forest({})
		row.fresh = not is_same(old, world.last_cull)
		row.forest_bias = world.canopy.lod_bias
		row.reach = Graphics.detail_reach
		row.creature_scale = Graphics.creature_lod_scale
		row.ssao = stage.camera.environment.ssao_enabled
		row.msaa = root.msaa_3d
		row.screen_aa = root.screen_space_aa
		var expected := {"high": Viewport.SCREEN_SPACE_AA_SMAA, "balanced": Viewport.SCREEN_SPACE_AA_FXAA,
			"light": Viewport.SCREEN_SPACE_AA_DISABLED}
		check(row.screen_aa == expected[name], name + " stale post-process anti-aliasing")
		row.anisotropy = root.anisotropic_filtering_level
		row.mesh_lod = root.mesh_lod_threshold
		row.scale = root.scaling_3d_scale
		row.preview_anisotropy = preview.anisotropic_filtering_level
		row.preview_lod = preview.mesh_lod_threshold
		report.profiles[name] = row
		check(row.fresh, name + ": stationary camera retained stale batches")
		check(row.anisotropy == Graphics.anisotropy() and is_equal_approx(row.mesh_lod, Graphics.lod_threshold()),
			name + ": root viewport has stale filtering or LOD")
		check(is_equal_approx(row.scale, Graphics.scale_3d()), name + ": unexpected 3D resolution")
		check(is_equal_approx(row.forest_bias, Graphics.forest_lod_bias), name + ": stale forest LOD")
		check(row.ssao == (name == "high"), name + ": stale SSAO")
		check(row.preview_anisotropy == row.anisotropy and is_equal_approx(row.preview_lod, row.mesh_lod),
			name + ": preview differs from the main viewport")
	preview.free()
	var temporary := Environment.new()
	Graphics.tune_environment(temporary)
	var ref: WeakRef = weakref(temporary)
	temporary = null
	check(ref.get_ref() == null, "Graphics retained a released scene environment")

func point_at(at: Vector3, size: float) -> void:
	stage.target = at
	stage.zoom = size
	stage.update_camera(0, true)

func count_forest(cells: Dictionary) -> Dictionary:
	var trees := [0, 0, 0]
	var casters := 0
	for layer in [world.canopy, world.outer_groves]:
		if not is_instance_valid(layer) or not layer.is_visible_in_tree():
			continue
		for key: Vector2i in layer.nodes:
			var node: MultiMeshInstance3D = layer.nodes[key]
			if not node.visible:
				continue
			casters += int(node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
			if key.x >= 0 and layer.meshes[key.x].kind != Canopy.KIND_TREE:
				continue
			trees[key.y] += node.multimesh.visible_instance_count
			for cell in layer.selection[key]:
				cells[cell] = key.y
	var stats: Dictionary = world.last_cull
	return {"trees": trees, "lod": [stats.lod0, stats.lod1, stats.lod2], "triangles_est": stats.tris_est,
		"batches": stats.batches, "shadow_batches": casters}

func uploads() -> Vector3i:
	var count := Vector3i(0, 0, stage.uploaded_transform_bytes)
	for layer in [world.canopy, world.outer_groves]:
		if is_instance_valid(layer):
			count += Vector3i(layer.uploads, layer.uploaded_bytes, 0)
	return count

func pan(size: float) -> Dictionary:
	var falls := Vector3(Water.POND_CENTER.x, 5, Water.POND_CENTER.y)
	var prev := {}
	var changes := 0
	var begin := Vector3i.ZERO
	var low := 0
	var high := 0
	var start := 0
	var peak := 0
	var stops := []
	for i in STEPS + 1:
		var t := float(i) / STEPS
		var p := HALL.lerp(Atlas.BRIDGE_CENTER, 2 * t) if t < 0.5 else Atlas.BRIDGE_CENTER.lerp(falls, 2 * t - 1)
		point_at(p, size)
		var cells := {}
		var row := count_forest(cells)
		if i == 0:
			begin = uploads()
			low = row.batches
			start = OS.get_static_memory_usage()
		for cell in cells:
			if prev.has(cell) and prev[cell] != cells[cell]:
				changes += 1
		prev = cells
		low = mini(low, row.batches)
		high = maxi(high, row.batches)
		peak = maxi(peak, OS.get_static_memory_usage())
		if i in [0, STEPS / 2, STEPS]:
			stops.append(row)
			var before := uploads()
			point_at(p, size)
			check(uploads() == before, "Stationary camera uploaded buffers at zoom %d step %d" % [size, i])
	var delta := uploads() - begin
	var end := OS.get_static_memory_usage()
	return {"stops": stops, "steps": STEPS, "tree_cell_lod_changes": changes, "batch_range": [low, high],
		"forest_uploads": delta.x, "forest_bytes": delta.y, "other_bytes": delta.z,
		"memory_begin": start, "memory_end": end, "memory_peak": maxi(peak, end)}
