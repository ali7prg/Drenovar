extends SceneTree
## Run from godot/project with an isolated user directory and an imported project:
## godot --headless -s ../tools/qa_settlement_camera.gd [-- --fixture=/absolute/path/state_5.json]
## Repeat with DRENOVAR_PC=1 to include the desktop input path. The optional fixture is
## the state exported by qa_settlement_views.gd, without any live account data.
## Add --forest after -- to load the forest layer and check its exploration bits too.
const Lang = preload("res://src/i18n/loc.gd")
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Water = preload("res://src/forest_rescue/world/forest_water.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const TOWN := Vector3(-1, 0, 3.9)
const VALLEY := Vector3(7.45, 0, 2.15)
var game
var stage
var checks := 0
var failures := 0
var max_drift := 0.0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(detail)

func home() -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_HOME
		key.pressed = pressed
		root.push_input(key, true)

func mouse(button: MouseButton, at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)

func touch(finger: int, at: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = finger
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)

func drag(finger: int, start: Vector2, end: Vector2) -> void:
	var event := InputEventScreenDrag.new()
	event.index = finger
	event.position = end
	event.relative = end - start
	root.push_input(event, true)

func pose(at: Vector3, size: float) -> void:
	check(stage.target.is_equal_approx(at) and is_equal_approx(stage.zoom, size),
			"Expected %s / %s, received %s / %s" % [at, size, stage.target, stage.zoom])
	stage.update_camera(0, true)
	var look: Vector3 = (stage.camera.position - at).normalized()
	check(look.is_equal_approx(Vector3(75, 83, 75).normalized()), "View direction changed")

func menu(title: String) -> void:
	game.show_controls_menu()
	await process_frame
	await process_frame
	var tile = game.modal_body.find_child("Tile_aim", true, false)
	check(tile != null and not tile.disabled, "No camera action in the game menu")
	if tile == null:
		game.close_modal()
		return
	check(tile.note == title and tile.accessibility_name.ends_with(title), "Wrong next view " + tile.note)
	check(tile.get_theme_font("font").get_string_size(tile.caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x <= tile.size.x - 14,
			"Two-line menu caption hides the view name")
	if game.pc_profile != null:
		var before: Dictionary = stage.view_state()
		home()
		check(game.modal.visible and stage.view_state() == before, "Home escaped a modal window")
	tile.pressed.emit()
	check(not game.modal.visible, "Menu stayed open after choosing the next view")

func pixel(p: Vector3) -> Vector2:
	return stage.camera.unproject_position(p) * Vector2(root.size) / root.get_visible_rect().size

func check_wall(wide: bool) -> void:
	if game.state.city.buildings.size() != 27:
		return
	var left := INF
	var right := -INF
	for i in stage.walls.SAMPLES:
		var p: Vector2 = stage.walls.wall_point(i)
		var x := pixel(Vector3(p.x, 0, p.y)).x
		left = minf(left, x)
		right = maxf(right, x)
	var width := (right - left) / root.size.x
	var gate := pixel(stage.walls.main_gate) / Vector2(root.size)
	check(stage.walls.visible and absf(width - (0.40 if wide else 0.58)) < 0.03, "Wall width changed")
	check(absf(gate.x - 0.5) < 0.04 and absf(gate.y - (0.66 if wide else 0.74)) < 0.03, "Gate missed the reference")
	print("WALL zoom=", stage.zoom, " fraction=", width, " gate=", gate)

func check_overview() -> void:
	var lip: Vector2 = Water.FALLS_LIP + Water.FALLS_FACING * 1.6
	var falls := pixel(Vector3(lip.x, Terrain.base_height(Water.POND_CENTER.x, Water.POND_CENTER.y) - 0.4, lip.y))
	var bridge := pixel(Atlas.BRIDGE_CENTER)
	check(bridge.distance_to(Vector2(1025, 740)) < 22, "Bridge centre missed the reference")
	check(falls.distance_to(Vector2(1080, 370)) < 22, "Waterfall foot missed the reference")
	var picked := 0
	for marker in stage.place_markers:
		if marker.kind != "building":
			continue
		var at: Vector2 = stage.camera.unproject_position(marker.position)
		check(stage.camera.is_position_in_frustum(marker.position), "Offscreen " + marker.item.type)
		mouse(MOUSE_BUTTON_LEFT, at, true)
		mouse(MOUSE_BUTTON_LEFT, at, false)
		check(game.action_ring.is_open() and game.action_ring.subject_id == marker.id,
				"Wrong selection at %s: expected %s, got %s" % [at, marker.id, game.action_ring.subject_id])
		game.action_ring.close()
		picked += 1
	check(picked == game.state.city.buildings.size(), "Missing building marker")
	check_wall(true)
	print("OVERVIEW size=", root.size, " buildings=", picked, " bridge=", bridge, " falls=", falls,
			" gate=", pixel(stage.walls.main_gate))

func anchor(p: Vector3, at: Vector2, gesture: String) -> void:
	# Window scaling rounds the logical viewport to whole pixels. Isolate any
	# real anchor slip from Godot's screen/ray round-trip at that pixel.
	var ray_at: Vector2 = stage.camera.unproject_position(stage.ground_at(at))
	var projected: Vector2 = stage.camera.unproject_position(p)
	var error := projected.distance_to(at)
	max_drift = maxf(max_drift, error)
	check(error < 0.25, "%s drift %.3f px" % [gesture, error])
	check(projected.distance_to(ray_at) < 0.001, gesture + " lost its ground anchor")

func gestures() -> void:
	var size := root.get_visible_rect().size
	var a := size * Vector2(0.41, 0.48)
	var b := size * Vector2(0.59, 0.48)
	var before: Vector3 = stage.ground_at(a)
	mouse(MOUSE_BUTTON_WHEEL_DOWN, a, true)
	mouse(MOUSE_BUTTON_WHEEL_DOWN, a, false)
	stage.update_camera(0, true)
	check(stage.zoom == 190.0, "Wheel failed to reach the outer limit")
	anchor(before, a, "Wheel")
	var center := (a + b) / 2
	before = stage.ground_at(center)
	touch(0, a, true)
	touch(1, b, true)
	drag(1, b, b + Vector2(60, 0))
	anchor(before, center + Vector2(30, 0), "Pinch")
	check(stage.zoom < 190.0 and stage.zoom > 120.0, "Pinch snapped to old limit")
	drag(1, b + Vector2(60, 0), b - Vector2(20, 0))
	anchor(before, center - Vector2(10, 0), "Pinch out to maximum")
	check(stage.zoom == 190.0, "Pinch failed to reach the outer limit")
	touch(1, b - Vector2(20, 0), false)
	before = stage.ground_at(a)
	drag(0, a, a + Vector2(50, 25))
	anchor(before, a + Vector2(50, 25), "Drag after pinch")
	touch(0, a + Vector2(50, 25), false)
	check(game.fingers.is_empty() and not game.action_ring.is_open(), "Drag selected a building")
	if game.pc_profile != null:
		before = stage.ground_at(a)
		mouse(MOUSE_BUTTON_RIGHT, a, true)
		var move := InputEventMouseMotion.new()
		move.button_mask = MOUSE_BUTTON_MASK_RIGHT
		move.relative = Vector2(-35, 13)
		move.position = a + move.relative
		root.push_input(move, true)
		mouse(MOUSE_BUTTON_RIGHT, move.position, false)
		anchor(before, move.position, "Right drag")

func limits() -> void:
	stage.target = Vector3.ZERO
	stage.change_zoom(100.0)
	check(stage.zoom == 24.0, "City near limit changed")
	stage.change_zoom(0.01)
	check(stage.zoom == 190.0, "City overview is unreachable")
	var extent := 0.0
	for resolution in [Vector2i(1536, 1024), Vector2i(1920, 1080), Vector2i(1366, 630), Vector2i(2560, 720)]:
		root.size = resolution
		await process_frame
		await process_frame
		var size := root.get_visible_rect().size
		for side in [-1.0, 1.0]:
			stage.shift_camera_target(Vector3(side * 1000, 0, side * 1000))
			stage.update_camera(0, true)
			check(stage.target == side * Vector3(147, 0, 118), "Pan limit changed")
			var top := Vector2(size.x / 2, 0)
			var near: Vector3 = stage.camera.project_ray_origin(Vector2(size.x / 2, size.y))
			var depth: float = -stage.camera.to_local(stage.ground_at(top)).z
			check(near.y > 34.5 and depth + 43.0 < stage.camera.far, "Ground or canopy clipped")
			for corner in [Vector2.ZERO, Vector2(size.x, 0), Vector2(0, size.y), size]:
				var point: Vector3 = stage.ground_at(corner)
				extent = maxf(extent, maxf(absf(point.x), absf(point.z)))
		print("LIMIT ", resolution, " logical=", size, " extent=", extent)
	check(extent < 544, "Ground footprint exceeds the edge fog")
	stage.arena_angle = 1.0
	stage.zoom = 32.0
	stage.update_camera(0, true)
	check((stage.camera.position - stage.target).is_equal_approx(Vector3(75, 61, 75).rotated(Vector3.UP, 0.39)),
			"Arena camera changed")
	stage.arena_angle = 0.0

func prepare_city(path: String, with_forest: bool) -> void:
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var state: Dictionary = game.state.duplicate(true)
	state.city.buildings = fixture.city
	state.city.kingdom.clearedPlots = fixture.city.map(func(b): return b.plotId)
	state.adventure = fixture.adventure
	state.encounters = []
	check(state.city.buildings.size() == 27, "Expected a full settlement")
	if not with_forest:
		game.state = state
		stage.present_city(state)
		return
	var adventure = await game.ensure_forest_game()
	check(await adventure.ensure_world(120000), "Forest unavailable")
	if not is_instance_valid(stage.forest_world):
		return
	adventure.process_mode = Node.PROCESS_MODE_DISABLED
	state.city.kingdom.guide.entered = true
	state.city.kingdom.guide.skipped = true
	state.serverTime = fixture.get("serverTime", 1794370000000)
	state.city.progress.felled = fixture.get("felled", [])
	state.city.progress.cleared = fixture.get("cleared", [])
	adventure.entered_session = true
	adventure.actors.on_stage_changed()
	adventure.client.adv = {}
	adventure.client.primed = false
	adventure.client.manual_clock_ms = float(state.serverTime)
	adventure.actors.first_state = true
	game.showing_cached_state = true
	game.accept(state)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	adventure.track_stage()
	adventure.sync_world()
	stage.forest_world.fog.finish_now()
	game.refresh_hud()
	adventure.update_visibility()
	adventure.refresh_hud()
	# PC stages keep the old trees onscreen while filling the new buffers.
	var deadline := Time.get_ticks_msec() + 60000
	while (not stage.town_plan_tasks.is_empty() or stage.has_node("ForestReplaced") or stage.forest_world._holding_view) \
			and Time.get_ticks_msec() < deadline:
		await process_frame
	check(stage.town_plan_tasks.is_empty() and not stage.has_node("ForestReplaced") and not stage.forest_world._holding_view, "Plan or tree swap incomplete")
	check(adventure.client.available(), "Campaign missing")
	var fog = load("res://src/forest_rescue/world/forest_fog.gd")
	print("FOREST unlocked=", adventure.client.unlocked(), " bits=", fog.count_bits(stage.forest_world.displayed_bits))

func run() -> void:
	var with_forest := "--forest" in OS.get_cmdline_user_args()
	var fixture := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fixture="):
			fixture = arg.trim_prefix("--fixture=")
	if (with_forest and fixture.is_empty()) or (not fixture.is_empty() and not FileAccess.file_exists(fixture)):
		push_error("Pass a valid --fixture=/absolute/path/state_5.json")
		quit(2)
		return
	seed(103625)
	if with_forest:
		load("res://src/forest_rescue/world/forest_flags.gd").set_eager(true)
	root.size = Vector2i(1536, 1024)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 180000
	while not is_instance_valid(game.stage) or game.scene_loading or not game.launch_done:
		if Time.get_ticks_msec() > deadline:
			push_error("Offline demo launch timed out")
			quit(2)
			return
		await process_frame
	game.set_process(false)
	game.close_modal()
	stage = game.stage
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.size = Vector2i(1536, 1024)
	await process_frame
	await process_frame
	if not fixture.is_empty():
		await prepare_city(fixture, with_forest)
	if with_forest and not is_instance_valid(stage.forest_world):
		quit(2)
		return
	var bits: PackedByteArray = stage.forest_world.displayed_bits.duplicate() if with_forest else PackedByteArray()
	var saved := JSON.stringify([game.state.city.buildings, game.state.get("adventure")])
	var hall: Dictionary = stage.place_markers.filter(func(m): return m.item.type == "ECO-05")[0]
	print("PROFILE desktop=", game.pc_profile != null, " language=", Lang.language, " hall=", hall.position)
	await menu(Lang.t("Ратуша"))
	pose(hall.position, 64)
	await menu(Lang.t("Поселение"))
	pose(TOWN, 123)
	check_wall(false)
	await menu(Lang.t("Долина"))
	pose(VALLEY, 185)
	check_overview()
	await menu(Lang.t("Ратуша"))
	pose(hall.position, 64)
	game.center_city()
	pose(hall.position, 64)
	var hall_at: Vector2 = stage.camera.unproject_position(hall.position)
	touch(0, hall_at, true)
	touch(0, hall_at, false)
	check(game.action_ring.is_open() and game.action_ring.subject_id == hall.id, "Touch missed the hall")
	game.action_ring.close()
	if game.pc_profile != null:
		var edit := LineEdit.new()
		root.add_child(edit)
		edit.grab_focus()
		home()
		pose(hall.position, 64)
		edit.release_focus()
		edit.queue_free()
		home()
		pose(TOWN, 123)
		home()
		pose(VALLEY, 185)
	else:
		game.center_city(true)
		game.center_city(true)
		pose(VALLEY, 185)
	gestures()
	game.center_city(true)
	pose(hall.position, 64)
	# A moved marker must shift both overviews without changing the saved plot.
	# Town planning may have replaced the marker dictionaries during the menu frames.
	hall = stage.place_markers.filter(func(m): return m.item.type == "ECO-05")[0]
	var original: Vector3 = hall.position
	var shift := Vector3(12, 0, -18)
	hall.position = original + shift
	game.center_city(true)
	pose(hall.position, 64)
	game.center_city(true)
	pose(TOWN + shift, 123)
	game.center_city(true)
	pose(VALLEY + shift, 185)
	hall.position = original
	check(saved == JSON.stringify([game.state.city.buildings, game.state.get("adventure")]), "View changed saved progress")
	if with_forest:
		check(bits == stage.forest_world.displayed_bits, "Camera changed forest visibility")
	await limits()
	game.center_city()
	if game.pc_profile == null:
		game.center_city(true)
		game.center_city(true)
	var saved_view: Dictionary = stage.view_state()
	await game.show_scene("world")
	check(game.stage.camera.far == 1100 and game.stage.camera.projection == Camera3D.PROJECTION_PERSPECTIVE, "World projection changed")
	game.stage.change_zoom(0.001)
	check(game.stage.zoom == 500.0, "World far limit changed")
	game.stage.change_zoom(100.0)
	check(game.stage.zoom == 15.0, "World near limit changed")
	if game.pc_profile != null:
		home()
		while game.scene_loading:
			await process_frame
	else:
		await game.show_scene("city")
	stage = game.stage
	check(game.map_name == "city" and stage.view_state() == saved_view, "Unexpected view on return to the city")
	print("QA_SETTLEMENT_CAMERA checks=", checks, " failures=", failures, " max_anchor_error=", max_drift)
	root.disable_3d = true
	game.queue_free()
	stage = null
	game = null
	for i in 24:
		await process_frame
	root.get_node("Sound").queue_free()
	# --fixed-fps advances the animation clock faster than the sound driver.
	var drain := Time.get_ticks_msec() + 300
	while Time.get_ticks_msec() < drain:
		await process_frame
	quit(1 if failures else 0)
