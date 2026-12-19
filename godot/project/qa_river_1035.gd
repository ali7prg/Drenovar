extends SceneTree
## Build 1035 «река широкая и реалистичная, как у Viking Rise» (river-1035-v1).
## The river's far bank moves out along the reach beside the town (the town bank is kept exactly, the
## gorge at the waterfall and the bridge reach keep their width); src/river/ draws the new water, carves
## the ground tiles, dresses the banks and keeps trees out of the water.
## Offline (main.tscn, fixture states through a stub transport, no server), like qa_trees_1035.
##
##  checks (headless):
##   godot --headless --path godot/project --fixed-fps 30 -s qa_river_1035.gd [-- --report=<file.json>]
##   A. the client river (src/river/river_shape.gd) equals the server's landform at the sample points of
##      tests/river_1035/server_river.json (centre, width, wet edges, ground height, plantable);
##   B. no tree (forest layout, owner plan, server resource trees drawn), understory, plot, building,
##      lot, POI or trail point stands in the water or on the bank strip; the client draws exactly the
##      server's plantable resource trees;
##   C. the bridge deck spans the wet channel; atlas trail samples are dry except on the deck;
##   D. city march routes (the server's own, server_river.json) cross water only on a raft leg;
##      Tenerys II stands across the river and is reached by raft at halls I, III, V;
##   E. the wall never stands in water; the ground tiles follow the server ground;
##   F. one draw call per water body, the water mesh and shader budget.
##  stills (1920×1080, the game camera; the same cameras on the code before this build):
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot/project --rendering-driver opengl3 \
##     --fixed-fps 30 -s qa_river_1035.gd -- --out=<dir> [--spawns=<server_river.json>] [--shots=a,b]
##  raft crossing (frames of a march to Tenerys II across the river): ... -- --raft --out=<dir>
##  perf (rendered; software rasterizer numbers are relative only): ... -- --perf --report=<file.json>

const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const SERVER_RIVER := "res://tests/river_1035/server_river.json"
const FPS := 30.0
const PERF_FRAMES := 16
const FILL_TYPES := ["RES-01", "RES-04", "MIL-01", "ECO-04", "ECO-01", "MIL-02", "MIL-03", "RES-02", "RES-03",
	"RES-05", "ECO-03", "SUP-01", "SUP-02", "SUP-04", "SUP-05", "MIL-04", "MIL-05"]
## Plots the server never lets a building stand on (no "dry" tag since v92: in or at the river).
const WET_PLOTS := ["v1-16", "v1-32", "v1-35"]

## Stills: [hall, layout, target, zoom]. The same cameras before and after.
const VIEWS := {
	"hall1_edge": [1, "fixture", Vector3(28, 0, -22), 62.0],
	"hall3_edge": [3, "fixture", Vector3(28, 0, -22), 62.0],
	"hall5_edge": [5, "all", Vector3(28, 0, -22), 62.0],
	"hall5_default": [5, "all", Vector3(5, 0, -4), 70.0],
	"hall5_reach": [5, "all", Vector3(38, 0, -30), 50.0],
	"hall5_wide": [5, "all", Vector3(30, 0, -22), 84.0],
	"hall5_top": [5, "all", Vector3(26, 0, -52), 46.0],
	"close_town_bank": [5, "all", Vector3(29, 0, -31), 22.0],
	"close_far_bank": [5, "all", Vector3(60, 0, -38), 22.0],
	"close_cliff": [5, "all", Vector3(80, 0, -18), 24.0],
	"close_piers": [5, "all", Vector3(36, 0, -16), 26.0],
	"bridge": [5, "all", Vector3(88, 0, 16), 40.0],
	"bridge_close": [5, "all", Vector3(90, 0, 20), 24.0],
	"forest_crossing": [3, "fixture", Vector3(86, 0, 10), 56.0],
	# rework 1: the raft landing stages at halls I, III, V; the water at three zooms
	"landing_hall1": [1, "fixture", Vector3(22, 0, -50), 34.0],
	"landing_hall3": [3, "fixture", Vector3(22, 0, -50), 34.0],
	"landing_hall5": [5, "all", Vector3(22, 0, -50), 34.0],
	"landing_town_close": [5, "all", Vector3(14, 0, -53), 20.0],
	"landing_town_close_h1": [1, "fixture", Vector3(14, 0, -53), 20.0],
	"landing_town_close_h3": [3, "fixture", Vector3(14, 0, -53), 20.0],
	"landing_far_close": [5, "all", Vector3(34, 0, -52), 20.0],
	"water_z22": [5, "all", Vector3(52, 0, -32), 22.0],
	"water_z42": [5, "all", Vector3(50, 0, -28), 42.0],
	"water_z70": [5, "all", Vector3(46, 0, -24), 70.0],
}

class StubHost extends Node:
	var main: Node
	var busy := false
	var replies: Array = []
	func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
		return replies.pop_front() if not replies.is_empty() else {"error":"Сервер недоступен"}
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass

var game: Node
var forest: Node
var world: Node
var clock := 0.0
var checks := 0
var failures: Array[String] = []
var out := ""
var pick: PackedStringArray = []
var report_path := ""
var spawns_path := ""
var server: Dictionary = {}
var report := {}
var lines: Array[String] = []
var current_key := ""


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--shots="):
			pick = arg.trim_prefix("--shots=").split(",")
		elif arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
		elif arg.begins_with("--spawns="):
			spawns_path = arg.trim_prefix("--spawns=")
	call_deferred("run")


func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		printerr("QA_RIVER FAIL: ", detail)


func note(text: String) -> void:
	print(text)
	lines.append(text)


func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))


func frames(count: int) -> void:
	for i in count:
		clock += 1000.0 / FPS
		if forest != null:
			forest.client.manual_clock_ms = clock
		await process_frame


func river_shape() -> Variant:
	return load("res://src/river/river_shape.gd") if ResourceLoader.exists("res://src/river/river_shape.gd") else null


# ------------------------------------------------------------------ states
func city_for(hall: int, layout: String) -> Dictionary:
	var city: Dictionary = fixture("site01_escort_walking").city.duplicate(true)
	var buildings: Array = [{"id": "building-v1-0", "type": "ECO-05", "plotId": "v1-0", "level": hall}]
	var cleared: Array = ["v1-0"]
	if layout == "fixture":
		for entry in [["v1-1", "RES-01"], ["v1-2", "RES-04"], ["v1-3", "MIL-01"]]:
			buildings.append({"id": "building-" + entry[0], "type": entry[1], "plotId": entry[0], "level": 1})
			cleared.append(entry[0])
	else:
		var n := 0
		for plot in game.data.plots:
			if plot.id == "v1-0" or plot.id in WET_PLOTS:
				continue
			var type: String = "SUP-03" if plot.id == "v1-15" else FILL_TYPES[n % FILL_TYPES.size()]
			n += 1
			buildings.append({"id": "building-" + plot.id, "type": type, "plotId": plot.id,
				"level": hall if type == "SUP-03" else clampi(1 + n % 3, 1, hall)})
			cleared.append(plot.id)
	city.buildings = buildings
	city.kingdom.clearedPlots = cleared
	city.progress.felled = []
	var spot := Vector2(0, 45)
	city.military.garrison = {"id": "garrison-terrace", "x": spot.x, "z": spot.y, "halfWidth": 14, "halfDepth": 11,
		"elevation": float(game.stage.raw_city_height(spot.x, spot.y)) + 0.65}
	return city


## The forest explored, the squad at home, every site done; the city creatures at the server's lairs
## for this city (server_river.json, else the fixture's own).
func state_for(city: Dictionary, key: String) -> Dictionary:
	var st: Dictionary = fixture("site01_escort_walking")
	st.city = city
	var adv: Dictionary = st.adventure
	adv.escort = null
	adv.squad.erase("move")
	adv.horse.erase("move")
	adv.squad.busy = null
	adv.squad.node = "lf_home_reception"
	adv.squad.position = {"x": -8.0, "y": 6.783, "z": -52.0}
	adv.horse.node = "lf_home_reception"
	var bits := PackedByteArray()
	bits.resize(392)
	bits.fill(255)
	adv.fog.visibleBase64 = Marshalls.raw_to_base64(bits)
	adv.fog.revision = 9000 + randi() % 999
	var pois: Array = []
	for poi in fixture("boss_unlocked").adventure.pois:
		if String(poi.get("kind", "")) == "site":
			poi.discovered = true
			poi.available = true
			poi.cagePose = "open"
			if poi.get("guardian") is Dictionary:
				poi.guardian.state = "defeated"
			for person in poi.get("captives", []):
				person.state = "home"
		pois.append(poi)
	adv.pois = pois
	var spawns: Array = server.get("cities", {}).get(key, {}).get("spawns", [])
	if not spawns.is_empty():
		for e in st.encounters:
			var level := int(e.get("level", 1))
			if e.get("map", "city") == "city" and level >= 1 and level <= spawns.size():
				var p: Dictionary = spawns[level - 1]
				e.home = {"x": p.x, "z": p.z}
				e.position = {"x": p.x, "z": p.z}
				e.patrol = [{"x": p.x, "z": p.z}, {"x": p.x, "z": p.z}]
	st.armies = []
	return st


func apply(st: Dictionary) -> void:
	game.close_modal()
	if forest != null:
		forest.actors.on_stage_changed()
		forest.actors.first_state = true
		forest.client.adv = {}
		forest.client.primed = false
		clock = float(st.adventure.serverTime)
		forest.client.manual_clock_ms = clock
	game.showing_cached_state = true
	game.accept(st)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	await frames(4)
	if world != null and world.fog != null and world.fog.has_method("finish_now"):
		world.fog.finish_now()
	await frames(2)


func hall(level: int, layout: String) -> void:
	var key := "%d-%s" % [level, layout]
	if key == current_key:
		return
	current_key = key
	await apply(state_for(city_for(level, layout), key))


func look(target: Vector3, zoom: float) -> void:
	game.stage.target = target
	game.stage.zoom = zoom
	game.stage.update_camera(0, true)


func settle(count: int) -> void:
	root.disable_3d = true
	await frames(count)
	root.disable_3d = false
	await frames(2)
	root.disable_3d = true


func shoot(name: String) -> void:
	root.disable_3d = false
	await process_frame
	for key in ["connection_badge", "link_hint"]:
		var badge: Variant = game.get(key)
		if badge is CanvasItem and is_instance_valid(badge):
			(badge as CanvasItem).visible = false
	await RenderingServer.frame_post_draw
	var path := out.path_join(name + ".png")
	root.get_texture().get_image().save_png(path)
	root.disable_3d = true
	note("SHOT " + path)


func hide_hud() -> Array:
	var layers: Array = []
	for layer: CanvasLayer in game.find_children("*", "CanvasLayer", true, false):
		if layer.visible:
			layers.append(layer)
			layer.visible = false
	return layers


func shots() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var hidden := hide_hud()
	for name in VIEWS:
		if not pick.is_empty() and not pick.has(name):
			continue
		var v: Array = VIEWS[name]
		await hall(v[0], v[1])
		look(v[2], v[3])
		await settle(16)
		await shoot(name)
	for layer: CanvasLayer in hidden:
		layer.visible = true


# ------------------------------------------------------------------ raft crossing
## A march of the hall V city to Tenerys II across the river (the server's own route with its raft leg):
## frames before boarding, on the water, landing.
func raft_shots() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var hidden := hide_hud()
	# --raft-hall=3: the same march at hall III (fixture layout); default hall V
	var level := 5
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--raft-hall="):
			level = int(arg.get_slice("=", 1))
	var key := "5-all" if level >= 5 else "%d-fixture" % level
	var prefix := "raft_" if level >= 5 else "raft_h%d_" % level
	await hall(level, "all" if level >= 5 else "fixture")
	var route: Dictionary = {}
	for r in server.get("cities", {}).get(key, {}).get("routes", []):
		if r.get("ferry", false):
			route = r
	if route.is_empty():
		note("RAFT no raft route in " + spawns_path)
		return
	var path: Array = route.path
	var leg := -1
	for i in range(1, path.size()):
		if absf(float(path[i].z) - float(path[i - 1].z)) < 0.01 and absf(float(path[i].x) - float(path[i - 1].x)) > 2.0:
			leg = i
	var total := 0.0
	var at_leg := [0.0, 0.0]
	for i in range(1, path.size()):
		var d := Vector2(float(path[i].x) - float(path[i - 1].x), float(path[i].z) - float(path[i - 1].z)).length()
		if i == leg:
			at_leg = [total, total + d]
		total += d
	# The march's own time: the server's speed for this column (m/s); the client draws it from startsAt /
	# arrivesAt. A software-rendered frame takes seconds of wall time and the game's clock follows the wall
	# clock, so each frame sets the march's times around the game's current server time (a long march
	# moves < 0.5 m while a frame renders) at the place on the route that frame shows.
	var speed := 2.4
	var travel := total / speed * 1000.0
	var slow := 80.0      # the march stretched ×80 while a still renders
	var base: Dictionary = game.state.duplicate(true)
	var a: Vector2 = Vector2(float(path[leg - 1].x), float(path[leg - 1].z))
	var b: Vector2 = Vector2(float(path[leg].x), float(path[leg].z))
	var mid := (a + b) * 0.5
	note("RAFT route %.1f m, raft leg %.1f m at z %.1f (x %.1f -> %.1f), march %.0f s, on the raft %.1f s" % [total, at_leg[1] - at_leg[0], a.y, a.x, b.x,
		travel / 1000.0, (at_leg[1] - at_leg[0]) / speed])
	# The client walks its own route (out through a gate: march_points), longer than the server path: the
	# frames are placed by the client's route (its distances and the raft leg it marks), the march time
	# spread over that length as the client does.
	var march := func(fraction: float) -> Dictionary:
		var now: float = game.server_time()
		var start: float = now - fraction * travel * slow
		var st: Dictionary = base.duplicate(true)
		st.serverTime = now
		st.armies = [{"id": "qa-raft-march", "owner": base.playerId, "status": "outbound", "target": "qa", "path": path,
			"units": {"ENG-02": 60, "ENG-06": 30}, "startsAt": start, "arrivesAt": start + travel * slow}]
		return st
	game.accept(march.call(0.0))
	await frames(3)
	var cache: Dictionary = game.stage.army_routes.get("qa-raft-march", {})
	var dist: PackedFloat32Array = cache.get("distances", PackedFloat32Array())
	var ferry: PackedByteArray = cache.get("ferry", PackedByteArray())
	var points: PackedVector3Array = cache.get("points", PackedVector3Array())
	var leg_c := ferry.find(1)
	if leg_c < 1 or dist.is_empty():
		note("RAFT the client marks no raft leg")
		return
	var c_total := dist[-1]
	var c0 := dist[leg_c - 1]
	var c1 := dist[leg_c]
	note("RAFT client route %.1f m, raft leg %.1f m (x %.1f -> %.1f at z %.1f)" % [c_total, c1 - c0, points[leg_c - 1].x, points[leg_c].x, points[leg_c].z])
	var marks := [c0 - 7.0, c0 + 0.2 * (c1 - c0), c0 + 0.5 * (c1 - c0), c0 + 0.85 * (c1 - c0), c1 + 7.0]
	for k in marks.size():
		game.accept(march.call(float(marks[k]) / c_total))
		var at: Vector3 = game.stage.along_route(cache, float(marks[k]) / c_total)
		look(Vector3(at.x, 0, at.z), 30.0)
		await settle(10)
		await shoot(prefix + str(k))
	var mid3 := (points[leg_c - 1] + points[leg_c]) * 0.5
	look(Vector3(mid3.x, 0, mid3.z), 56.0)
	game.accept(march.call((c0 + 0.5 * (c1 - c0)) / c_total))
	await settle(8)
	await shoot(prefix + "overview")
	# the whole client route from the gate to the town landing, drawn as the game's route preview
	game.accept(march.call(0.0))
	game.stage.show_route(path)
	var town_end := points[leg_c - 1]
	look(Vector3(town_end.x - 6.0, 0, town_end.z + 8.0), 44.0)
	await settle(8)
	await shoot(prefix + "route")
	game.stage.clear_route()
	for layer: CanvasLayer in hidden:
		layer.visible = true


func point_at(path: Array, travelled: float) -> Vector2:
	var left := travelled
	for i in range(1, path.size()):
		var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
		var b := Vector2(float(path[i].x), float(path[i].z))
		var d := a.distance_to(b)
		if left <= d:
			return a.lerp(b, left / maxf(d, 0.001))
		left -= d
	return Vector2(float(path[-1].x), float(path[-1].z))


# ------------------------------------------------------------------ perf
func measure(name: String, target: Vector3, zoom: float) -> Dictionary:
	look(target, zoom)
	root.disable_3d = false
	await frames(6)
	var times := PackedFloat32Array()
	var draws := PackedInt32Array()
	var prims := PackedInt32Array()
	var last := Time.get_ticks_usec()
	for i in PERF_FRAMES:
		var a := TAU * i / float(PERF_FRAMES)
		game.stage.target = target + Vector3(sin(a) * 6.0, 0.0, cos(a) * 4.0)
		game.stage.update_camera(0.0, true)
		await frames(1)
		var now := Time.get_ticks_usec()
		times.append((now - last) / 1000.0)
		last = now
		draws.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		prims.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	times.sort()
	draws.sort()
	prims.sort()
	var row := {"scenario": name, "zoom": zoom, "frameMsMedian": snappedf(times[times.size() / 2], 0.1),
		"frameMsP90": snappedf(times[int(times.size() * 0.9)], 0.1), "drawCallsMedian": draws[draws.size() / 2],
		"primitivesMedian": prims[prims.size() / 2],
		"videoMemMiB": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)}
	root.disable_3d = true
	note("PERF " + JSON.stringify(row))
	return row


## Where the primitives go: the same view with one river part hidden at a time.
func perf_parts() -> void:
	var rows: Array = []
	await hall(5, "all")
	var stage = game.stage
	var parts := {"water": stage.get_node_or_null("River1035"), "banks": stage.get_node_or_null("RiverBanks"),
		"canopy": world.canopy if world != null else null}
	var tiles := Node3D.new()   # (ground tiles: hidden one by one below)
	var bridges: Array = world.find_children("TimberBridge", "MeshInstance3D", true, false) if world != null else []
	if not bridges.is_empty():
		parts["bridge"] = bridges[0]
	tiles.free()
	for view in [["hall5_default_z70", Vector3(5, 0, -4), 70.0], ["bridge_z40", Vector3(88, 0, 16), 40.0], ["hall5_edge_z62", Vector3(28, 0, -22), 62.0]]:
		rows.append(await measure(view[0] + "_all", view[1], view[2]))
		var carved: Array = []
		for part in stage.city_ground_meshes:
			if (part as MeshInstance3D).mesh is ArrayMesh and not (part as MeshInstance3D).mesh.has_meta("drenovar_pad_source") and (part as MeshInstance3D).mesh.resource_path.is_empty():
				carved.append(part)
		note("PERF carved/rebuilt tiles in view set: %d" % carved.size())
		for key in parts:
			var node: Node3D = parts[key]
			if node == null:
				continue
			node.visible = false
			rows.append(await measure(view[0] + "_no_" + key, view[1], view[2]))
			node.visible = true
	report.perf_parts = rows


func perf_run() -> void:
	var rows: Array = []
	await hall(5, "all")
	rows.append(await measure("hall5_default_z70", Vector3(5, 0, -4), 70.0))
	rows.append(await measure("hall5_reach_z50", Vector3(38, 0, -30), 50.0))
	rows.append(await measure("hall5_close_z22", Vector3(50, 0, -34), 22.0))
	rows.append(await measure("bridge_z40", Vector3(88, 0, 16), 40.0))
	await hall(1, "fixture")
	rows.append(await measure("hall1_edge_z62", Vector3(28, 0, -22), 62.0))
	report.perf = rows


# ------------------------------------------------------------------ run
func run() -> void:
	root.size = Vector2i(1920, 1080)
	if not spawns_path.is_empty():
		server = JSON.parse_string(FileAccess.get_file_as_string(spawns_path))
	elif FileAccess.file_exists(SERVER_RIVER):
		server = JSON.parse_string(FileAccess.get_file_as_string(SERVER_RIVER))
	var started := Time.get_ticks_msec()
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.get("scene_loading") or not is_instance_valid(game.get("stage")):
		await process_frame
	report.city_ready_ms = Time.get_ticks_msec() - started
	root.disable_3d = true
	forest = await game.ensure_forest_game()
	var attached: bool = await forest.ensure_world(900000)
	check(attached, "world layer attached")
	world = game.stage.forest_world
	report.world_ready_ms = Time.get_ticks_msec() - started
	if world != null:
		report.world_setup_ms = world.setup_ms.duplicate()
	var river_ms: Variant = game.stage.get_meta("river_1035_ms") if game.stage.has_meta("river_1035_ms") else null
	report.river_setup = river_ms
	note("QA_RIVER city ready %d ms, world layer %d ms %s; river setup %s" % [report.city_ready_ms, report.world_ready_ms,
		str(report.get("world_setup_ms", {})), str(river_ms)])
	var stub := StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	await process_frame
	await hall(5, "all")
	for i in 600:
		var warming := false
		for id in forest.actors.rigs:
			warming = warming or String(id).begins_with("__warm")
		if not warming and i > 10:
			break
		await frames(1)
	if OS.get_cmdline_user_args().has("--perf-ab"):
		var rows: Array = []
		await hall(5, "all")
		rows.append(await measure("hall5_default_z70", Vector3(5, 0, -4), 70.0))
		rows.append(await measure("bridge_z40", Vector3(88, 0, 16), 40.0))
		await hall(1, "fixture")
		rows.append(await measure("hall1_edge_z62", Vector3(28, 0, -22), 62.0))
		report.perf = rows
	elif OS.get_cmdline_user_args().has("--perf-parts"):
		await perf_parts()
	elif OS.get_cmdline_user_args().has("--perf"):
		await perf_run()
	elif OS.get_cmdline_user_args().has("--raft"):
		await raft_shots()
	elif not out.is_empty():
		await shots()
	else:
		var Checks = load("res://tests/river_1035/river_checks.gd")
		await Checks.new().run(self)
	await finish()


func finish() -> void:
	report.checks = checks
	report.failures = failures
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		file.store_string(JSON.stringify(report, "  "))
	note("QA_RIVER checks %d, failures %d" % [checks, failures.size()])
	for f in failures.slice(0, 40):
		note("  FAIL " + f)
	await preload("res://qa_scene_shutdown.gd").release(self, game)
	quit(1 if not failures.is_empty() else 0)
