extends SceneTree
## QA only: what geometry the settlement frame sends to the GPU — every visible MeshInstance3D and
## MultiMeshInstance3D in the camera frustum, its triangles (× visible instances), whether it casts
## the sun's shadow and whether its bounds are on screen at all — grouped by mesh, largest first.
##   DRENOVAR_PC=1 godot --headless --path . -s qa_frame_geometry_pc8.gd -- --server=http://127.0.0.1:8801 [--zoom=70]

var game: Node
var zoom := 70.0
var world := false

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--zoom="):
			zoom = float(arg.trim_prefix("--zoom="))
		if arg == "--world":
			world = true
	call_deferred("run")

func until(condition: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true

static func triangles(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var index: Variant = arrays[Mesh.ARRAY_INDEX]
		if index is PackedInt32Array and not (index as PackedInt32Array).is_empty():
			total += (index as PackedInt32Array).size() / 3
		else:
			total += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return total

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	await until(func(): return game.launch_done and is_instance_valid(game.stage) and not game.scene_loading, 900.0)
	await until(func(): return str(game.stage.get("forest_attach_state")) == "attached", 900.0)
	for i in 30:
		await process_frame
	if world:
		await game.show_scene("world")
		await until(func(): return game.map_name == "world" and not game.scene_loading, 900.0)
		for i in 60:
			await process_frame
	var stage: Node3D = game.stage
	if not world:
		stage.target = Vector3(5, 0, -4)
	stage.zoom = zoom
	stage.update_camera(0, true)
	stage.update_visible_batches()
	for i in 10:
		await process_frame
	var camera: Camera3D = stage.camera
	var planes := camera.get_frustum()
	var groups := {}
	var cache := {}
	var total := {"tris": 0, "shadow_tris": 0, "nodes": 0}
	for node in root.find_children("*", "GeometryInstance3D", true, false):
		var g := node as GeometryInstance3D
		if not g.is_visible_in_tree():
			continue
		var mesh: Mesh = null
		var count := 1
		if g is MeshInstance3D:
			mesh = (g as MeshInstance3D).mesh
		elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
			var mm := (g as MultiMeshInstance3D).multimesh
			mesh = mm.mesh
			count = mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count
		if mesh == null or count == 0:
			continue
		var box: AABB = g.global_transform * g.get_aabb()
		var inside := true
		for plane in planes:
			var nearest := box.position + Vector3(box.size.x if plane.normal.x < 0 else 0.0, box.size.y if plane.normal.y < 0 else 0.0, box.size.z if plane.normal.z < 0 else 0.0)
			if plane.normal.dot(nearest) > plane.d + 0.001:
				inside = false
				break
		if not inside and g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			continue
		if not cache.has(mesh):
			cache[mesh] = triangles(mesh)
		var tris: int = cache[mesh] * count
		var key := "%s %s" % [g.get_class(), str(mesh.resource_path) if not mesh.resource_path.is_empty() else str(g.get_parent().name) + "/" + str(g.name).left(30)]
		var row: Dictionary = groups.get(key, {"tris": 0, "nodes": 0, "instances": 0, "shadow": 0, "offscreen_tris": 0})
		row.tris += tris
		row.nodes += 1
		row.instances += count
		if g.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			row.shadow += tris
		if not inside:
			row.offscreen_tris += tris
		groups[key] = row
		total.tris += tris if inside else 0
		total.shadow_tris += tris if g.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF else 0
		total.nodes += 1
	if DisplayServer.get_name() != "headless":
		# What the renderer actually drew (LODs applied), with and without each group of nodes.
		RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
		for i in 4:
			await RenderingServer.frame_post_draw
		var base := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		print("RENDERED all: %d primitives, %d draws" % [base, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
		var parts: Array = ["parade", "townsfolk", "walls", "town", "buildings"] if not world else stage.get_children().filter(func(c): return c is Node3D and c.visible).map(func(c): return str(c.name))
		for part in parts:
			var node: Variant = stage.get(part) if not world else stage.get_node_or_null(NodePath(part))
			if node is Node3D:
				(node as Node3D).visible = false
				for i in 3:
					await RenderingServer.frame_post_draw
				var without := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
				print("RENDERED without %s: %d primitives (%d by it), %d draws" % [part, without, base - without, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
				(node as Node3D).visible = true
				for i in 2:
					await RenderingServer.frame_post_draw
	if DisplayServer.get_name() != "headless":
		for bias in [0.5, 0.2, 0.05, 0.01]:
			for g in stage.parade.find_children("*", "GeometryInstance3D", true, false):
				(g as GeometryInstance3D).lod_bias = bias
			for i in 3:
				await RenderingServer.frame_post_draw
			print("RENDERED parade lod_bias %.2f: %d primitives" % [bias, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
		for g in stage.parade.find_children("*", "GeometryInstance3D", true, false):
			(g as GeometryInstance3D).lod_bias = 1.0
		var soldier: Variant = stage.parade.find_children("*", "MeshInstance3D", true, false).front()
		if soldier != null:
			var box: AABB = (soldier as MeshInstance3D).global_transform * (soldier as MeshInstance3D).get_aabb()
			var top: Vector2 = stage.camera.unproject_position(box.position + Vector3(box.size.x * 0.5, box.size.y, box.size.z * 0.5))
			var foot: Vector2 = stage.camera.unproject_position(box.position + Vector3(box.size.x * 0.5, 0, box.size.z * 0.5))
			print("SOLDIER height %.2f m, on screen %.1f px, scale %s" % [box.size.y, top.distance_to(foot), str((soldier as MeshInstance3D).global_transform.basis.get_scale())])
	var keys := groups.keys()
	keys.sort_custom(func(a, b): return groups[a].tris > groups[b].tris)
	print("FRAME_GEOMETRY zoom=%d visible_tris=%d shadow_tris=%d nodes=%d" % [zoom, total.tris, total.shadow_tris, total.nodes])
	for key in keys.slice(0, 40):
		var r: Dictionary = groups[key]
		print("  %8d tris  %5d inst  %4d nodes  shadow %8d  offscreen %8d  %s" % [r.tris, r.instances, r.nodes, r.shadow, r.offscreen_tris, key])
	quit(0)
