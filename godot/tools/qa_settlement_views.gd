extends SceneTree
## Offline regression route. Uses the game's main scene, camera, renderer and exploration projection.
## godot --path godot/project -s ../tools/qa_settlement_views.gd -- --out=/absolute/path
## Use a disposable XDG_DATA_HOME. No live account or network service is needed.
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Flags = preload("res://src/forest_rescue/world/forest_flags.gd")
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Water = preload("res://src/forest_rescue/world/forest_water.gd")
const Yard = preload("res://src/trees/yard_rule.gd")
# Synthetic projections only. All five use the same real dry plot IDs.
# Keep a public square at the hall door and the field west of the streets.
const Plots := {
	0:"ECO-05", 17:"ALT-06", 2:"SUP-05", 16:"SUP-02", 9:"RES-01", 5:"ECO-03",
	6:"ECO-02", 15:"ECO-01", 8:"ALT-02", 25:"RES-02", 26:"ECO-04", 18:"ALT-05",
	12:"MIL-01", 21:"SUP-04", 14:"MIL-04", 7:"MIL-03", 4:"RES-05",
	33:"RES-03", 10:"RES-04", 19:"SUP-01", 20:"ALT-08", 11:"MIL-02",
	23:"ALT-07", 24:"ALT-10", 29:"SUP-03", 30:"MIL-05", 31:"ALT-09"
}
const SEED := 103625
const BRIGHT := Vector2i(1536,1024)
var game
var stage
var world
var out := "user://settlement"
var options := {}
var report := {}
var native_size := Vector2i(1600,900)
var serial := 0
var result_code := 0
var hud_layers: Array[CanvasLayer] = []
var recording := false
var reveal_samples: Array = []

func show_ui(enabled: bool) -> void:
	if enabled:
		for layer in hud_layers:
			if is_instance_valid(layer):
				layer.show()
		hud_layers.clear()
		return
	for layer: CanvasLayer in game.find_children("*", "CanvasLayer", true, false):
		if layer.visible:
			hud_layers.append(layer)
			layer.hide()

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		var pair := arg.trim_prefix("--").split("=",true,1)
		options[pair[0]] = pair[1] if pair.size() == 2 else "1"
	out = options.get("out",out)
	call_deferred("run")

func fixture(level: int) -> Dictionary:
	return city_fixture(level,options.has("hall-only"))

func city_fixture(level: int, hall_only: bool) -> Dictionary:
	var state: Dictionary = game.data.demo.duplicate(true)
	state.serverTime = 1794370000000
	var city: Dictionary = state.city
	# Preserve the client's four initial buildings, including their
	# actual plot IDs, in the normal no-defence settlement.
	if level >= 0:
		city.buildings = []
		city.kingdom.clearedPlots = []
	city.kingdom.guide.entered = true
	city.kingdom.guide.skipped = true
	# A complete yard has already harvested the nearby resource trees.
	# Carry that history through all five states. Never assign the meadow
	# IDs, locked timber or later clearings as completed felling orders.
	if level > 0:
		for tree in game.data.woods:
			var at := Vector2(tree.p[0],tree.p[2])
			if not Yard.felling_far(tree,city) and not Yard.is_meadow(tree.id) and at.distance_to(Vector2(-5,0)) < 52:
				city.progress.felled.append(tree.id)
		for clearing in game.data.clearings:
			if not Yard.grove_by_hall(clearing,city):
				city.progress.cleared.append(clearing.id)
	for i: int in Plots:
		if level < 0:
			break
		var plot := "v1-%d" % i
		var tier := level if level > 0 else (4 if i == 0 else 1 + (i * 7) % 5)
		if hall_only and level > 0 and Plots[i] != "ECO-05":
			tier = 1
		city.buildings.append({"id":"building-" + plot,"plotId":plot,"level":tier,"type":Plots[i]})
		city.kingdom.clearedPlots.append(plot)
	# Control states isolate the camera and discovery mask. --hunts
	# uses the original three server hunt records unmodified.
	if not options.has("hunts") and level > 0:
		state.encounters = []
	var bits := Fog.default_town_bits()
	# Changing only ECO-05 keeps the explored mask fixed. Allow the
	# prologue at III without adopting the later boss progress.
	var open_valley := level >= 4 and not hall_only
	if open_valley:
		bits.fill(255)
	elif level == 0:
		for z in range(-55,-85,-3):
			Fog.stamp_disc(bits, Vector2(-12,z), 10.0)
	var unlocked := level >= 3 or level == 0
	serial += 1
	# Keep the ordinary campaign task, reward strip and route conditions of
	# the recorded projection. Do not replay old events, battles or movement.
	var sample := "boss_unlocked" if open_valley else ("prologue" if unlocked else "locked_hall2")
	var record: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		"res://data/forest_rescue/game/fixtures/" + sample + ".json"))
	state.adventure = record.adventure.duplicate(true)
	state.adventure.access.hallLevel = int(city.buildings[0].level)
	state.adventure.serverTime = state.serverTime
	state.adventure.recentEvents = []
	state.adventure.battle = null
	state.adventure.fog = {"explorationLocked":not unlocked,"columns":56,"rows":56,"cellSize":4,
		"origin":{"x":-112,"z":-112},"visibleBase64":Marshalls.raw_to_base64(bits),"revision":serial}
	return state

func frames(count: int) -> void:
	for i in count:
		await process_frame

func pose(at: Vector3, size: float) -> void:
	stage.target = at
	stage.zoom = size
	stage.update_camera(0,true)
	stage.refresh_camera_visibility(true)

func overview(level: int) -> void:
	if level >= 4 and not options.has("hall-only"):
		pose(Vector3(7.45,0,2.15),float(options.get("wide",185)))
	else:
		pose(Vector3(-1.0,0,3.9),float(options.get("near",123)))

func project(p: Vector3) -> Array:
	var v: Vector2 = stage.camera.unproject_position(p)
	var factor := Vector2(root.size) / root.get_visible_rect().size
	return [snappedf(v.x * factor.x,0.1),snappedf(v.y * factor.y,0.1)]

# Survey the two wet edges of the actual triangulated terrain in screen
# coordinates. This runs only after the PNG has been written and changes
# neither the camera nor the pixels. The canopy can hide either edge.
func river_outline() -> Array:
	const Shape = preload("res://src/river/river_shape.gd")
	var out_lines := []
	for side: float in [-1., 1.]:
		var points := []
		for row in range(-150, 91, 2):
			var z := float(row)
			var x := Shape.center(z)
			if world.terrain.ground_height(x, z) > Shape.WATER_LEVEL:
				continue
			var inner := 0.
			var outer := clampf(absf(Shape.wet_edge(z, side) - x) + 3., 4., 55.)
			while outer < 59. and world.terrain.ground_height(x + side * outer, z) < Shape.WATER_LEVEL:
				outer += 2.
			if outer >= 59.:
				continue
			for i in 11:
				var mid := (inner + outer) * .5
				if world.terrain.ground_height(x + side * mid, z) < Shape.WATER_LEVEL:
					inner = mid
				else:
					outer = mid
			var point := project(Vector3(x + side * outer, Shape.WATER_LEVEL, z))
			points.append([point[0], point[1], row])
		out_lines.append(points)
	return out_lines

func metrics() -> Dictionary:
	var outline := []
	for i in stage.walls.SAMPLES:
		var p: Vector2 = stage.walls.wall_point(i)
		outline.append(project(Vector3(p.x,stage.sample_city(p.x,p.y),p.y)))
	var points := {}
	for marker in stage.place_markers:
		if marker.kind == "building":
			points[marker.item.type] = project(marker.position - Vector3.UP * (7.0 if marker.get("wall",false) else 5.0))
	var lip: Vector2 = Water.FALLS_LIP + Water.FALLS_FACING * 1.6
	return {"renderer":RenderingServer.get_current_rendering_method(),"device":RenderingServer.get_video_adapter_name(),
		"profile":OS.get_environment("DRENOVAR_PC_GRAPHICS"),"msaa":root.msaa_3d,
		"verges":world.build_parts.get("verge_patches",0),"outcrops":world.build_parts.get("verge_rocks",0),"seed":SEED,"viewport":str(root.size),"time":1794370000000,
		"ready":world._built_ok and not world._holding_view and stage.town_plan_tasks.is_empty(),
		"felled_ids":world._built_felled.size(),"lots":stage.town_plan.lots.size(),"scale":root.scaling_3d_scale,"camera":str(stage.camera.transform),"target":str(stage.target),
		"ambient_beasts":stage.creature_markers.size(),"beast_nodes":stage.creatures.get_child_count(),"routes":stage.patrol_routes.size(),
		"drawn_rigs":game.forest_game.actors.rigs.keys().filter(func(i): return game.forest_game.actors.rigs[i].is_visible_in_tree()),
		"gate_model":stage.gate_node.scene_file_path if is_instance_valid(stage.gate_node) else "",
		"zoom":stage.zoom,"fog":Fog.count_bits(world.displayed_bits),"walls":stage.walls.visible,
		"wall":outline,"gate":project(stage.walls.main_gate),"buildings":points,
		"bridge":project(Atlas.BRIDGE_CENTER),"bridge_in":project(Atlas.BRIDGE_CENTER-Vector3.RIGHT*13.7),
		"waterfall":project(Vector3(lip.x,Terrain.base_height(Water.POND_CENTER.x,Water.POND_CENTER.y)-0.4,lip.y)),
		"draws":RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"triangles":RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)}

func save_json(path: String, value: Variant) -> void:
	var file := FileAccess.open(out.path_join(path + ".json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(value,"  "))

func capture(key: String) -> void:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image == null or image.get_size() != root.size or image.save_png(out.path_join(key + ".png")) != OK:
		push_error("capture failed " + key)
		result_code = 3
		quit(3)
		return
	report[key] = metrics()
	if key.trim_prefix("level_").is_valid_int():
		report[key]["banks"] = river_outline()
	save_json("metrics",report)
	print("SHOT ", key," ",root.size," gate=",report[key].gate," bridge=",report[key].bridge," falls=",report[key].waterfall," draws=",report[key].draws," triangles=",report[key].triangles)

func prepare(level: int, finish := true) -> void:
	seed(SEED)
	var state := fixture(level)
	var adventure = game.forest_game
	adventure.entered_session = true
	adventure.actors.on_stage_changed()
	adventure.client.adv = {}
	adventure.client.primed = false
	adventure.client.manual_clock_ms = 1794370000000.0
	adventure.actors.first_state = true
	game.showing_cached_state = true
	game.accept(state)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	game.message.text = ""
	adventure.track_stage()
	adventure.sync_world()
	if finish:
		world.fog.finish_now()
	game.refresh_hud()
	adventure.update_visibility()
	adventure.refresh_hud()
	game.last_ok_msec = Time.get_ticks_msec()
	game.diagnostics.network_failures = 0
	game.diagnostics.server_failures = 0
	game.update_connection_notice()
	save_json("state_%d" % level,{"city":state.city.buildings,"adventure":state.adventure,
		"plots":game.data.plots,"felled":state.city.progress.felled,"cleared":state.city.progress.cleared,
		"serverTime":state.serverTime,"seed":SEED,"hunt_count":state.encounters.size()})

# Match the standard no-cap fallback on *both* versions when an
# offscreen virtual display has no valid refresh rate. No simulated
# time step is used for the benchmark. Leave real refresh caps intact.
func pace_virtual_monitor() -> void:
	if Engine.max_fps == 1:
		print("Invalid virtual refresh rate, clearing 1 fps cap before sampling")
		Engine.max_fps = 0

func run() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	seed(SEED)
	Flags.set_eager(true)
	if options.has("benchmark") and not is_finite(DisplayServer.screen_get_refresh_rate(root.current_screen)):
		process_frame.connect(pace_virtual_monitor)
	RenderingServer.render_loop_enabled = false
	root.size = BRIGHT
	root.disable_3d = true
	# On a non-mobile Vulkan host the method override alone leaves desktop
	# shadow defaults in place. Exercise the stock .mobile values explicitly.
	if options.has("mobile-defaults") and RenderingServer.get_current_rendering_method() == "mobile" and not OS.has_feature("mobile"):
		var prefix := "rendering/lights_and_shadows/"
		var size := int(ProjectSettings.get_setting(prefix + "directional_shadow/size.mobile", 2048))
		RenderingServer.directional_shadow_atlas_set_size(size, true)
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
		RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
		print("Mobile profile on desktop host, shadow atlas ", size, ", hard filter")
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	if game.pc_profile != null:
		game.pc_profile.fullscreen = false
		root.mode = Window.MODE_WINDOWED
	else:
		native_size = Vector2i(1366,630)
	var start := Time.get_ticks_msec()
	while game.scene_loading or not is_instance_valid(game.stage) or not game.launch_done:
		root.disable_3d = true
		await process_frame
		if Time.get_ticks_msec()-start > 1200000:
			push_error("launch timeout")
			quit(2)
			return
	stage = game.stage
	var forest = await game.ensure_forest_game()
	await forest.ensure_world(900000)
	world = stage.forest_world
	if not is_instance_valid(world):
		push_error("missing forest")
		quit(2)
		return
	print("LAUNCHED ",Time.get_ticks_msec()-start)
	game.set_process(false)
	game.forest_game.process_mode = Node.PROCESS_MODE_DISABLED
	game.close_modal()
	root.disable_3d = true
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.size = BRIGHT
	await frames(2)
	show_ui(false)
	RenderingServer.render_loop_enabled = true
	await exercise()
	await finish()

## The desktop client swaps the town plan and forest buffers asynchronously.
## Keep the old view off the monitor until both have accepted this projection.
func settle_projection() -> void:
	var start := Time.get_ticks_msec()
	var stable := 0
	var ticks := 0
	while stable < 4:
		await process_frame
		ticks += 1
		if stage.town_plan_tasks.is_empty() and not world._holding_view and world._built_ok \
				and world._built_felled.size() == game.state.city.progress.felled.size() \
				and stage.get_node_or_null("ForestReplaced") == null and world.fog._jobs.is_empty():
			stable += 1
		else:
			stable = 0
		if Time.get_ticks_msec() - start > 180000:
			push_error("town or forest swap did not finish")
			result_code = 5
			quit(5)
			return
	stage.refresh_camera_visibility(true)
	print("READY ticks=",ticks," felled=",world._built_felled.size()," city_lots=",stage.town_plan.lots.size()," dirty=",world._holding_view," trees=",stage.selectable_trees.size())

func settle_models() -> void:
	# As in qa_forest_integration_shots, wait for pending, visible models.
	# Frames are taken only after character and site meshes have arrived.
	if world.landmarks != null:
		world.landmarks.finish_arena_load()
	var actors = game.forest_game.actors
	var pending := 0
	var stable := 0
	for n in 960:
		actors.tick(1.0 / 30.0)
		pending = 0
		for id in actors.rigs.keys():
			var rig = actors.rigs[id]
			if is_instance_valid(rig) and rig.load_state == "loading":
				pending += 1
				rig.poll_load(true)
		await process_frame
		stable = stable + 1 if pending == 0 and not actors._warming else 0
		if stable >= 4:
			break
	if pending != 0 or actors._warming:
		push_error("actor loading incomplete")
		result_code = 6
	print("ACTORS ", actors.rigs.size(), " pending=",pending)

## Optional field inspection. These are the actual map anchors, never poses
## for replacement scenery. The game still handles LOD, occlusion and picking.
func field_views(key: String) -> void:
	var views := {
		"bridge":[Atlas.BRIDGE_CENTER, 32.0],
		"falls":[Vector3(Water.POND_CENTER.x, 4, Water.POND_CENTER.y), 34.0],
		"pond":[Vector3(68.45, 5, 102.65), 36.0]
	}
	for item in [["lf_boss_arena", "arena", 49.0], ["lf_mark_quarry_mine", "quarry", 51.0],
			["lf_mark_standing_stones", "circle", 41.0], ["lf_mark_ruined_arch", "arch", 30.0]]:
		var c: Dictionary = world.atlas.landmark_by_id[item[0]].center
		views[item[1]] = [Vector3(c.x,c.y,c.z),item[2]]
	for site in world.atlas.sites:
		views[site.id] = [site.center,34.0]
	var request := str(options.get("landmarks","all")).split(",")
	for label in views:
		if "all" not in request and label not in request:
			continue
		var param: Array = views[label]
		pose(param[0],param[1])
		RenderingServer.render_loop_enabled = false
		await settle_models()
		RenderingServer.render_loop_enabled = true
		await frames(int(options.get("detail-settle",2)))
		await capture("%s_%s" % [key,label])

# Optional inspection from the same in-game camera. Save both ground
# coordinates and the screen projection before moving to each roof.
func wall_views(key: String) -> void:
	var wall = stage.walls
	var parts := {}
	var details := {}
	var eaves := []
	var path := []
	var gates := []
	var request := str(options.walls).split(",")
	if wall.visible:
		wall.collect(parts)
		for i in wall.SAMPLES:
			var p: Vector2 = wall.wall_point(i)
			var foot := Vector3(p.x, stage.sample_city(p.x, p.y), p.y)
			path.append([foot.x, foot.y, foot.z] + project(foot))
		for i in wall.gates.size():
			gates.append([wall.gates[i], wall.gate_half(i)])
		for group: String in ["tower_roofs", "gate_roof"]:
			var roof_number := 0
			for roof: Transform3D in parts.get(group, {}).get("transforms", []):
				var label := group + str(roof_number)
				var p := roof.origin
				var corners := []
				for u: float in [-0.5, 0.5]:
					for v: float in [-0.5, 0.5]:
						corners.append(project(roof * Vector3(u, 0, v)))
				eaves.append({"type":group, "label":label, "pos":[p.x,p.y,p.z],
					"center":project(p), "rim":corners, "top":project(roof * Vector3.UP)})
				if "all" in request or label in request:
					details[label] = [p - Vector3.UP * 4.5, 26.0 if group == "tower_roofs" else 30.0]
				roof_number += 1
	save_json("wall_" + key, {"path":path, "gates":gates, "roofs":eaves, "visible":wall.visible,
		"level":wall.wall_level, "main":wall.main_gate_span, "camera":str(stage.camera.transform)})
	for label: String in details:
		pose(details[label][0], details[label][1])
		await frames(int(options.get("detail-settle", 2)))
		await capture("%s_%s" % [key, label])

func exercise() -> void:
	if options.has("wall-film"):
		await wall_film()
		return
	if options.has("water-probe") or options.has("water-film"):
		await water_route()
		return
	if options.has("profile"):
		await trace_profile()
		return
	if options.has("benchmark"):
		await benchmark()
		return
	if options.has("film"):
		await film()
		return
	for s in str(options.get("levels","1,2,3,4,5,0,-1")).split(","):
		var level := int(s)
		var key := "level_%d" % level
		RenderingServer.render_loop_enabled = false
		prepare(level)
		root.disable_3d = true
		overview(level)
		for tick in 24:
			game.forest_game.actors.tick(1.0/30)
			stage.present_workers(1794370000.0)
			stage.present_creatures(game.state,1794370000000,1.0/30)
			await process_frame
		await settle_projection()
		await settle_models()
		RenderingServer.render_loop_enabled = true
		root.disable_3d = false
		print("RENDER ",key)
		for tick in int(options.get("settle",2)):
			game.forest_game.actors.tick(1.0/30)
			stage.present_workers(1794370000.0 + float(tick) / 30)
			await process_frame
		await capture(key)
		if options.has("walls"):
			await wall_views(key)
			overview(level)
		if options.has("detail") and level > 0:
			for mark in stage.place_markers.duplicate():
				if mark.kind != "building":
					continue
				if options.has("types") and mark.item.type not in String(options.types).split(","):
					continue
				var entry: Dictionary = stage.level_model_for(mark.item.type, mark.item.level)
				var model: MeshInstance3D = null
				for node in stage.buildings.get_children():
					if node.scene_file_path == entry.path:
						model = node.get_node_or_null("Architecture")
						break
				if not is_instance_valid(model) or not model.is_visible_in_tree():
					push_error("building not instantiated " + str(entry.path))
					result_code = 7
					continue
				# Frame the real mesh including the belfry, gate roof and side
				# sheds. Preserve the direction and legal 24 m zoom limit.
				var box := model.get_aabb()
				var center: Vector3 = model.to_global(box.get_center())
				var projected_height := 0.0
				for j in 8:
					var offset := model.to_global(box.get_endpoint(j)) - center
					projected_height = maxf(projected_height, absf(offset.dot(stage.camera.global_basis.y)))
				var size := clampf(projected_height * 2.36,24.0,stage.CITY_MAX_ZOOM)
				pose(center,size)
				await frames(int(options.get("detail-settle",2)))
				var file := "%s_%s" % [key,mark.item.type]
				await capture(file)
				report[file]["model"] = entry.path
				report[file]["type"] = mark.item.type
				report[file]["level"] = mark.item.level
				report[file]["anchor"] = str(model.global_position)
				report[file]["bounds"] = str(box)
				save_json("metrics",report)
			overview(level)
		if level >= 4 and options.has("landmarks"):
			await field_views(key)
			overview(level)
		if not options.has("no-hud"):
			root.size = native_size
			show_ui(true)
			game.last_ok_msec = Time.get_ticks_msec()
			game.update_connection_notice()
			game.refresh_hud()
			game.forest_game.update_visibility()
			# The adventure layer has its normal process paused during the
			# stills. Run its UI update after container sorting, as in live play.
			await process_frame
			game.forest_game.apply_guide(game.forest_game.guide())
			game.forest_game.refresh_hud()
			await process_frame
			game.forest_game.hud.tick(1.0 / 30.0)
			await process_frame
			await capture(key + "_hud")
			show_ui(false)
			root.disable_3d = true
			root.size = BRIGHT
			await frames(1)
		root.disable_3d = true

func finish() -> void:
	# The last readback is complete. Let pending workers drain without
	# scheduling additional 3-D frames during shutdown.
	root.disable_3d = true
	await settle_projection()
	hud_layers.clear()
	game.queue_free()
	stage = null
	world = null
	game = null
	await frames(8)
	var sound := root.get_node_or_null("Sound")
	if sound != null:
		if sound.has_method("finish_loading"):
			sound.finish_loading()
		sound.queue_free()
		await frames(4)
		# Let the actual audio worker return its playback streams. A
		# simulated timer alone expires too early with --fixed-fps.
		var drain := Time.get_ticks_msec() + 260
		while Time.get_ticks_msec() < drain:
			await process_frame
	quit(result_code)

func enable_live() -> void:
	# Accept the same local projection on each client. The main game loop,
	# UI, animations, effects, culling and simulated actors all tick normally.
	# No player is connected and an offline tour should not send new polls.
	game.poll = -100000.0
	game.prewarm_paused_until = Time.get_ticks_msec() + 86400000
	game.last_ok_msec = Time.get_ticks_msec()
	game.set_process(true)
	game.forest_game.process_mode = Node.PROCESS_MODE_INHERIT
	show_ui(true)
	game.refresh_hud()
	root.disable_3d = false

func route(t: float) -> void:
	var hall := Vector3(-5, 0, -5)
	var bridge := Atlas.BRIDGE_CENTER
	var falls := Vector3(Water.POND_CENTER.x,5,Water.POND_CENTER.y)
	var path := hall.lerp(bridge,2*t) if t < 0.5 else bridge.lerp(falls,2*t-1)
	pose(path,64.0)
	game.last_ok_msec = Time.get_ticks_msec()

## The Godot editor script and visual profilers run separately from the
## real-time speed samples. Keep the input route reproducible even with
## a software driver, and mark the measured frames in the debugger output.
func trace_profile() -> void:
	RenderingServer.render_loop_enabled = false
	root.size = Vector2i(1920,1080)
	prepare(5)
	root.disable_3d = true
	await frames(8)
	await settle_projection()
	await settle_models()
	RenderingServer.render_loop_enabled = true
	enable_live()
	# Attach samplers only to the completed view, after startup and async imports.
	print("PROFILER_START")
	for i in 5:
		route(float(i) / 4)
		await process_frame
	var trace := []
	for i in 18:
		var segment := "route"
		if i < 13:
			route(float(i)/12.0)
		else:
			segment = "valley"
			overview(5)
		game.last_ok_msec = Time.get_ticks_msec()
		await RenderingServer.frame_post_draw
		var index := Engine.get_process_frames()
		print("PROFILER_SAMPLE ",index," ",segment," ",stage.target)
		trace.append({"frame":index,"drawn":Engine.get_frames_drawn(),"view":segment,"target":str(stage.target),"zoom":stage.zoom,
			"draws":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			"primitives":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)})
		await process_frame
	save_json("trace",trace)
	print("PROFILER_FINISH")
	root.disable_3d = true
	await frames(4)

func benchmark() -> void:
	RenderingServer.render_loop_enabled = false
	root.size = Vector2i(1920,1080)
	prepare(5)
	root.disable_3d = true
	await frames(8)
	await settle_projection()
	await settle_models()
	RenderingServer.render_loop_enabled = true
	enable_live()
	print("PROFILE ", root.size, " scale=",root.scaling_3d_scale, " msaa=",root.msaa_3d, " device=",RenderingServer.get_video_adapter_name()," cap=",Engine.max_fps)
	var handle := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(handle, true)
	for i in 12:
		route(float(i)/11)
		await process_frame
	for run in 3:
		print("BENCH_CAP ",Engine.max_fps," size=",root.size," scale=",root.scaling_3d_scale)
		route(0.0)
		await RenderingServer.frame_post_draw
		var file := FileAccess.open(out.path_join("run%d.csv" % run), FileAccess.WRITE)
		file.store_line("elapsed_ms,frame_ms,process_ms,draw_calls,primitives,static_bytes,render_bytes,render_cpu_ms,render_device_ms,objects")
		var start := Time.get_ticks_usec()
		var prev := start
		print("BENCH_START ", run," ",Time.get_unix_time_from_system())
		while prev-start < 60000000:
			route(float(prev-start)/60000000.0)
			await process_frame
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_usec()
			file.store_line("%.3f,%.3f,%.3f,%d,%d,%d,%d,%.3f,%.3f,%d" % [(now-start)*0.001,(now-prev)*0.001,
				Performance.get_monitor(Performance.TIME_PROCESS)*1000,
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
				Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
				OS.get_static_memory_usage(),Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
				RenderingServer.viewport_get_measured_render_time_cpu(handle),
				RenderingServer.viewport_get_measured_render_time_gpu(handle),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)])
			file.flush()
			prev = now
		file.close()
		print("BENCH_END ",run," ",Time.get_unix_time_from_system())
	save_json("profile",metrics())

var movie_frame := 0
var film_fps := 20
var event_log: Array = []

func note(label: String) -> void:
	var item := {"frame":movie_frame,"event":label,"zoom":stage.camera_zoom,
		"at":str(stage.camera_target),"explored":Fog.count_bits(world.displayed_bits),
		"ring":game.action_ring.subject_id if game.action_ring.is_open() else "",
		"fog_reveal":world.fog.reveal_t,"opening":world.fog.revealing,
		"valley_open":world.fog.valley_open(),"walls":stage.walls.visible,
		"town_pending":stage.town_plan_tasks.size(),"swapping":world._holding_view,
		"clock":game.forest_game.client.manual_clock_ms,"gate":project(stage.walls.main_gate)}
	event_log.append(item)
	save_json("events",event_log)
	print("MOVIE ",movie_frame," ",label," ",stage.camera_target," ",stage.camera_zoom)

func write_frame() -> void:
	game.last_ok_msec = Time.get_ticks_msec()
	if recording:
		reveal_samples.append([movie_frame,world.fog.reveal_t,world.fog.revealing,world.fog.valley_open(),
			stage.town_plan_tasks.size(),world._holding_view,Fog.count_bits(world.displayed_bits)])
	if not options.has("dry-run"):
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		var path := out.path_join("frame_%05d.png" % movie_frame)
		if image.get_size() != root.size or image.save_png(path) != OK:
			push_error("video frame failed " + path)
			quit(4)
			return
	movie_frame += 1
	await process_frame

func hold_for(seconds: float) -> void:
	for i in maxi(1,roundi(film_fps * seconds)):
		await write_frame()

func travel(to: Vector3, size: float, seconds: float) -> void:
	# Exercise the same drag and pinch as a player. This includes the
	# camera limits, the ground projection and the usual culling cadence.
	var from: Vector3 = stage.camera_target
	var old_zoom: float = stage.camera_zoom
	var centre := root.get_visible_rect().size * 0.5
	var count := maxi(1,roundi(film_fps * seconds))
	stage.begin_direct_manipulation()
	for i in count:
		var t := smoothstep(0.0,1.0,float(i+1)/count)
		var next := from.lerp(to,t)
		var target_zoom := exp(lerpf(log(old_zoom),log(size),t))
		var position: Vector2 = stage.camera.unproject_position(next)
		stage.pinch_between(position, centre, stage.zoom / target_zoom)
		stage.refresh_camera_visibility()
		await write_frame()

func film() -> void:
	film_fps = clampi(int(options.get("fps",20)),1,60)
	root.size = Vector2i(int(options.get("width",1152)),int(options.get("height",768)))
	var near_at := Vector3(-1,0,3.9)
	var far_at := Vector3(7.45,0,2.15)
	var near_zoom := float(options.get("near",123.0))
	var far_zoom := float(options.get("wide",185.0))
	prepare(1)
	root.disable_3d = true
	overview(1)
	await frames(20)
	await settle_projection()
	enable_live()
	await frames(8)
	note("I")
	await hold_for(0.85)
	await travel(Vector3(-8.5,0,-8.5),34,1.65)
	for marker in stage.place_markers:
		if marker.kind == "building" and marker.item.type == "ECO-05":
			game.pick_marker(stage.camera.unproject_position(marker.position))
			break
	note("pick_hall")
	if not game.action_ring.is_open() or game.action_ring.subject_id != "building-v1-0":
		push_error("hall was not selected")
		result_code = 8
	await hold_for(1.25)
	game.action_ring.close()
	await travel(near_at,near_zoom,1.45)
	note("I_aligned")
	await hold_for(0.55)
	prepare(2,false)
	note("II")
	await hold_for(1.5)
	await travel(stage.walls.main_gate * Vector3(1,0,1) - Vector3(4,0,4),48,1.3)
	note("gate")
	await hold_for(0.6)
	await travel(near_at,near_zoom,1.35)
	await hold_for(0.3)
	prepare(3,false)
	note("III")
	await hold_for(1.5)
	await travel(Vector3(16,0,4),38.0,1.3)
	note("smithy")
	await hold_for(1.0)
	await travel(near_at,near_zoom,1.4)
	show_ui(false)
	await hold_for(0.5)
	recording = true
	prepare(4,false)
	note("IV_reveal")
	await travel(far_at,far_zoom,2.3)
	note("IV_aligned")
	await hold_for(1.3)
	prepare(5,false)
	note("V_aligned")
	await hold_for(1.65)
	await travel(Vector3(34,0,37),54.0,1.7)
	note("V_gate")
	recording = false
	save_json("fog_transition",reveal_samples)
	await hold_for(0.75)
	show_ui(true)
	await travel(Atlas.BRIDGE_CENTER * Vector3(1,0,1),54,2.2)
	note("bridge")
	await hold_for(0.8)
	await travel(Vector3(Water.POND_CENTER.x,0,Water.POND_CENTER.y),72,3.6)
	note("falls")
	await hold_for(1.15)
	show_ui(false)
	await travel(far_at,far_zoom,2.2)
	note("V")
	await hold_for(1.45)
	note("end")

## Counts loaded geometry rather than drawing an alternate scene. The same
## surfaces can take part in several render passes. Use the viewport counter
## in metrics.json and a frame debugger for hardware draw counts.
func record_water_geometry() -> void:
	var data := {"method": RenderingServer.get_current_rendering_method(), "objects": {}, "textures": {}}
	var channel := stage.get_node("River1035") as MeshInstance3D
	var nodes: Array = [channel]
	for child in world.water.get_children():
		var key := str(child.name)
		if key.begins_with("Waterfall") or key in ["PoolDroplets", "TailDroplets", "Water_pond"]:
			nodes.append(child)
	for node: Node in nodes:
		var instances := 1
		var mesh: Mesh
		if node is MultiMeshInstance3D:
			instances = node.multimesh.instance_count
			mesh = node.multimesh.mesh
		elif node is MeshInstance3D:
			mesh = node.mesh
		if mesh == null:
			push_error("Missing water mesh " + str(node.name))
			result_code = 1
			continue
		var triangles := 0
		var surfaces := mesh.get_surface_count()
		for surface in surfaces:
			var arrays := mesh.surface_get_arrays(surface)
			var count := (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() if arrays[Mesh.ARRAY_INDEX] != null else 0
			if count == 0:
				count = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			triangles += int(count / 3.0)
		data.objects[node.name] = {"surfaces": surfaces, "instances": instances,
			"triangles": triangles * instances, "casts_shadow": node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF}
	var material := channel.material_override as ShaderMaterial
	for key in ["current_tex", "ripple_tex", "wake_tex", "noise_tex", "bed_tex"]:
		var texture := material.get_shader_parameter(key) as Texture2D
		if texture == null:
			push_error("Unbound water texture " + str(key))
			result_code = 1
			continue
		var pixels := texture.get_image()
		data.textures[key] = {"resolution": str(texture.get_size()), "mip_levels": pixels.get_mipmap_count() + 1,
			"image_bytes": pixels.get_data_size(), "format": pixels.get_format()}
	save_json("water_geometry", data)

## Project a point on a tower onto the city's drag plane along the view
## ray. The rest of the shot uses the same gestures as the main film.
func wall_focus(point: Vector3) -> Vector3:
	var axis: Vector3 = stage.camera.global_basis.z
	return point - axis * (point.y / axis.y)


func wall_film() -> void:
	film_fps = clampi(int(options.get("fps", 30)), 1, 60)
	root.size = Vector2i(int(options.get("width", 1440)), int(options.get("height", 960)))
	RenderingServer.render_loop_enabled = false
	prepare(5)
	root.disable_3d = true
	overview(5)
	await frames(12)
	await settle_projection()
	await settle_models()
	var parts := {}
	stage.walls.collect(parts)
	var watch: Array[Vector3] = []
	var side: Array[Vector3] = []
	for roof: Transform3D in parts.get("tower_roofs", {}).get("transforms", []):
		watch.append(wall_focus(roof.origin - Vector3.UP * 4.5))
	for roof: Transform3D in parts.get("gate_roof", {}).get("transforms", []):
		side.append(wall_focus(roof.origin - Vector3.UP * 5.5))
	if watch.size() != 10 or side.size() != 2:
		push_error("unexpected watch layout in the complete level V town")
		result_code = 7
		RenderingServer.render_loop_enabled = true
		return
	var town := Vector3(7.45, 0, 2.15)
	var front := wall_focus(stage.walls.main_gate + Vector3.UP * 6.0)
	pose(side[1], 34.0)
	enable_live()
	show_ui(false)
	RenderingServer.render_loop_enabled = true
	await frames(4)
	note("side_gate")
	await hold_for(1.2)
	await travel(Vector3(-11.0, 0, 5.0), 152.0, 3.2)
	note("west")
	await hold_for(0.5)
	await travel(watch[0].lerp(watch[1], 0.5), 46.0, 2.8)
	note("pair")
	await hold_for(0.9)
	await travel(watch[0], 26.0, 2.1)
	note("shingles")
	await hold_for(1.1)
	await travel(front, 49.0, 2.7)
	note("main_gate")
	await hold_for(0.8)
	await travel(watch[9].lerp(watch[8], 0.5), 48.0, 2.9)
	note("river_wall")
	await hold_for(0.8)
	await travel(town, 185.0, 3.2)
	note("valley")
	await hold_for(1.2)
	note("end")


## --water-probe records stationary views of the flow, including each end of
## the same bridge. --water-film follows the river in one continuous take.
## Supply the same --fixed-fps before -s and --fps after --.
func water_route() -> void:
	film_fps = clampi(int(options.get("fps",24)),1,60)
	root.size = Vector2i(int(options.get("width",1152)),int(options.get("height",768)))
	RenderingServer.render_loop_enabled = false
	prepare(5)
	root.disable_3d = true
	var basin := Vector3(Water.POND_CENTER.x - 6.4, 0, Water.POND_CENTER.y - 4.45)
	var bridge := Atlas.BRIDGE_CENTER * Vector3(1,0,1)
	var reach := Vector3(61,0,-16)
	var wide := Vector3(7.45,0,2.15)
	var stops := {
		"falls":[basin,27.0], "confluence":[basin,38.0], "river":[reach,34.0],
		"riffle":[Vector3(50.3,0,-28),30.0], "bridge":[bridge,33.0], "valley":[wide,185.0]}
	pose(basin,27.0)
	await frames(16)
	await settle_projection()
	await settle_models()
	enable_live()
	show_ui(false)
	RenderingServer.render_loop_enabled = true
	await frames(2)
	if options.has("water-probe"):
		record_water_geometry()
		var samples := int(options.get("count",8))
		for place in str(options.get("segments","falls,river,bridge,valley")).split(","):
			pose(stops[place][0],stops[place][1])
			await frames(2)
			note(place)
			report[place] = metrics()
			save_json("metrics",report)
			for n in samples:
				await write_frame()
	else:
		note("falls")
		await hold_for(3.25)
		await travel(Vector3(18.5,0,-66.2),43,1.75)
		note("confluence")
		await hold_for(1.25)
		await travel(reach,46,3.0)
		note("reach")
		await hold_for(1.25)
		await travel(bridge,32,2.7)
		note("bridge")
		await hold_for(2.75)
		await travel(wide,185,3.25)
		note("valley")
		await hold_for(1.5)
	note("end")
