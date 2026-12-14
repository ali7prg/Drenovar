extends SceneTree
## Build 1035, solids (task #12, the owner 2026-12-13: «войско сквозь стены, сквозь камни, сквозь горы не проходили…»):
## no soldier's body overlaps anything solid on any frame of a march, measured on the real scene with the soldiers'
## real body sizes, offline (the clock stepped, no server):
##  · city: every town of tests/solids_1035/city_routes.json (Town Hall I-V, a dense level-V town), the server's
##    hunt route to each target (v92's as it was, and drenovar-server v6 city-route.mjs round the solids), the
##    column walked with its lane (march_lanes.gd) every STEP_MS; a soldier inside the wall line is not drawn
##    (field_fade.gd) and not counted;
##  · the solids: the field's full table (field_solids.gd: trunks where the forest layer draws them, its own
##    trees, rocks, fallen trunks and landmarks, building lots, the wall's footing, towers, gate houses and the main
##    gate scene's posts), the river from the ground;
##  · a body: on foot a 1.02 x 0.65 m footprint (two discs across), mounted 1.25 x 2.55 m (three along).
##  · world (--world): marches of tests/solids_1035/world_routes.json (towns to creatures and to towns, and the
##    marches whose v92 route crosses mountains: godot/tools/world-routes-1035.mjs), v92's route and drenovar-server
##    v6 world-route.mjs's, on the world map with its table (data/world_march/world_solids.json); also the soldiers
##    and the drawn lane on a mountain's side or the sea (the table's cliffs), the route's ends' 6 m left out.
## Args: -- [--old] [--world] [--legacy-forest] [--only=<town>] [--report=<path>]
##   cd godot/project && godot --headless --path . -s qa_solids_1035.gd

const FieldSolids = preload("res://src/field_march/field_solids.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const MarchLanes = preload("res://src/march_lanes.gd")
const ForestFlags = preload("res://src/forest_rescue/world/forest_flags.gd")
const STEP_MS := 100.0
const SPEED := 6.0
## A soldier's footprint as discs [along, across, radius] (metres at soldier scale 1).
const FOOT_DISCS := [[0.0, -0.19, 0.33], [0.0, 0.19, 0.33]]
const RIDER_DISCS := [[-0.67, 0.0, 0.61], [0.0, 0.0, 0.61], [0.67, 0.0, 0.61]]
const TOLERANCE := 0.02

var checks := 0
var failures: Array = []
var notes := {}
var old_routes := false
var only := ""
var report := ""
var legacy_forest := false
var world := false
var cliff_cells := {}


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--old":
			old_routes = true
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=")
		elif arg.begins_with("--report="):
			report = arg.trim_prefix("--report=")
		elif arg == "--legacy-forest":
			legacy_forest = true
		elif arg == "--world":
			world = true
	call_deferred("run")


func check(ok: bool, what: String) -> bool:
	checks += 1
	print(("QA_OK " if ok else "QA_FAIL ") + what)
	if not ok:
		failures.append(what)
	return ok


static func body_discs(place: Vector3, heading: float, mounted: bool, scale: float) -> Array:
	var ahead := Vector2(sin(heading), cos(heading))
	var side := Vector2(cos(heading), -sin(heading))
	var out: Array = []
	for d: Array in (RIDER_DISCS if mounted else FOOT_DISCS):
		out.append([Vector2(place.x, place.z) + (ahead * float(d[0]) + side * float(d[1])) * scale, float(d[2]) * scale])
	return out


## How deep the body stands in a solid (0 when clear).
static func intrusion(solids, discs: Array) -> float:
	var worst := 0.0
	for d: Array in discs:
		var r: float = d[1]
		worst = maxf(worst, r - solids.clearance(d[0], r + 0.05))
	return worst


func run() -> void:
	root.size = Vector2i(1366, 630)
	if world:
		await run_world()
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var towns: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/solids_1035/city_routes.json"))
	# The forest as a town with the adventure draws it (the world layer: the trees where the server's solids have
	# them); --legacy-forest: the 1021 forest of a deployment without the adventure.
	ForestFlags.set_override(0 if legacy_forest else 1)
	ForestFlags.set_eager(0 if legacy_forest else 1)
	var all_hits := 0
	var all_frames := 0
	var worst_cases: Array = []
	for town: Dictionary in towns:
		if not only.is_empty() and town.name != only:
			continue
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, town.state, "city", {})
		var solids := FieldSolids.new()
		solids.meadow = OwnerTrees.yard_context(town.state.city, data)
		MarchLanes.slice_override = 200000
		await solids.prepare(stage)
		var town_hits := 0
		var town_frames := 0
		var lane_off := 0.0
		var n := 0
		for route: Dictionary in town.routes:
			if not route.has("path"):
				continue
			var path: Array = route.old if old_routes else route.path
			var id := "qa-%s-%d" % [town.name, n]
			n += 1
			var result: Dictionary = await walk(stage, solids, id, path, town.units)
			town_hits += int(result.hits)
			town_frames += int(result.frames)
			lane_off = maxf(lane_off, float(result.lane_off))
			if int(result.hits) > 0:
				worst_cases.append({"town": town.name, "target": route.target, "hits": result.hits, "worst_m": snappedf(float(result.worst), 0.01),
					"at": result.worst_at, "who": result.worst_who, "what": result.get("worst_what", ""), "log": result.get("log", [])})
			notes["%s/%s" % [town.name, route.target]] = {"frames": result.frames, "body_hits": result.hits, "worst_m": snappedf(float(result.worst), 0.01),
				"server_m": snappedf(float(result.server_m), 0.1), "lane_m": snappedf(float(result.lane_m), 0.1), "lane_off_m": snappedf(float(result.lane_off), 0.01)}
		print("TOWN %s: %d routes, %d soldier-frames in a solid of %d frames; lane strays %.2f m from the server's route at most" % [town.name, n, town_hits, town_frames, lane_off])
		all_hits += town_hits
		all_frames += town_frames
		stage.free()
		await process_frame
	worst_cases.sort_custom(func(a, b): return float(a.worst_m) > float(b.worst_m))
	notes.worst = worst_cases.slice(0, 12)
	check(all_frames > 0 and all_hits == 0, "city: no soldier's body in a solid on %d frames of every march (%d soldier-frames)%s" % [all_frames, all_hits, " [v92 routes]" if old_routes else ""])
	var summary := {"checks": checks, "failures": failures.size(), "old_routes": old_routes, "legacy_forest": legacy_forest, "body_hits": all_hits, "frames": all_frames, "notes": notes}
	print("SOLIDS_QA ", JSON.stringify(summary))
	if not report.is_empty():
		var f := FileAccess.open(report, FileAccess.WRITE)
		f.store_string(JSON.stringify(summary))
	quit(0 if failures.is_empty() else 1)


## One march of `units` along `path` (its lane planned as in the game), every STEP_MS: the soldiers' bodies against
## the solids. {frames, hits (soldier-frames), worst (m), lane_off (the lane's largest distance from the route)}.
func walk(stage, solids, id: String, path: Array, units: Dictionary) -> Dictionary:
	var length := 0.0
	for i in range(1, path.size()):
		length += Vector2(float(path[i].x) - float(path[i - 1].x), float(path[i].z) - float(path[i - 1].z)).length()
	var start := 1.0e9
	var travel := length / SPEED * 1000.0
	var army := {"id": id, "status": "outbound", "target": "none", "path": path, "units": units, "startsAt": start, "arrivesAt": start + travel}
	var state := {"world": {"armies": [army], "encounters": []}, "armies": [army], "encounters": []}
	stage.present_armies(state, start - 1000.0)
	var cache: Dictionary = stage.army_routes[id]
	var waited := Time.get_ticks_msec()
	while not cache.get("lane_job", {}).get("done", false) and Time.get_ticks_msec() - waited < 30000:
		await process_frame
	var result := {"frames": 0, "hits": 0, "worst": 0.0, "worst_at": [], "worst_who": "", "server_m": length, "lane_m": 0.0, "lane_off": 0.0}
	var t := start - 900.0
	var by_name := {}
	for slot: Dictionary in cache.slots:
		by_name["%s_%d" % [slot.id, int(slot.index)]] = slot
	var walls = stage.walls
	while t <= start + travel + 600.0:
		if world:
			# the world map draws troops only zoomed in and in view: the camera follows the march
			stage.target = stage.along_route(cache, clampf((t - start) / travel, 0.0, 1.0))
			stage.zoom = 40.0
			stage.update_camera(0.0, true)
		stage.present_armies(state, t)
		t += STEP_MS
		var actor := stage.actors.get_node_or_null(NodePath(id)) as Node3D
		if actor == null:
			continue
		result.frames += 1
		for unit: Node in actor.get_children():
			if not (unit is Node3D) or unit.name == &"Ferry":
				continue
			var body := unit as Node3D
			var q := body.global_position
			if walls.visible and walls.radii.size() == walls.SAMPLES and walls.inside(q.x, q.z, 0.0):
				continue  # inside the wall line nothing of a march is drawn (field_fade.gd)
			var slot: Dictionary = by_name.get(String(body.name), {})
			var heading := atan2(body.global_transform.basis.z.x, body.global_transform.basis.z.z)
			if world and on_cliff(Vector2(q.x, q.z)) and Vector2(q.x, q.z).distance_to(Vector2(float(path[0].x), float(path[0].z))) > 6.0 \
					and Vector2(q.x, q.z).distance_to(Vector2(float(path[-1].x), float(path[-1].z))) > 6.0:
				result.cliff_frames = int(result.get("cliff_frames", 0)) + 1
			var depth := intrusion(solids, body_discs(q, heading, bool(slot.get("mounted", false)), float(stage.unit_scale)))
			if depth > TOLERANCE:
				result.hits += 1
				if result.get("log", []).size() < 6:
					if not result.has("log"):
						result.log = []
					result.log.append([snappedf((t - start) / travel, 0.01), String(body.name), snappedf(q.x, 0.01), snappedf(q.z, 0.01), snappedf(depth, 0.02)])
				if depth > float(result.worst):
					result.worst = depth
					result.worst_at = [snappedf(q.x, 0.01), snappedf(q.z, 0.01), snappedf((t - start) / travel, 0.01)]
					result.worst_who = String(body.name)
					result.worst_what = nearest_solid(solids, Vector2(q.x, q.z))
	var points: PackedVector3Array = cache.points
	var lane_m := 0.0
	for i in range(1, points.size()):
		lane_m += Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length()
	result.lane_m = lane_m
	var off := 0.0
	for p: Vector3 in points:
		if walls.visible and walls.radii.size() == walls.SAMPLES and walls.inside(p.x, p.z, 0.0):
			continue  # the way through the town is not drawn
		var best := INF
		for i in range(1, path.size()):
			var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
			var b := Vector2(float(path[i].x), float(path[i].z))
			best = minf(best, Geometry2D.get_closest_point_to_segment(Vector2(p.x, p.z), a, b).distance_to(Vector2(p.x, p.z)))
		off = maxf(off, best)
	if not OS.get_environment("QA_SOLIDS_DEBUG").is_empty() and off > float(OS.get_environment("QA_SOLIDS_DEBUG")):
		var shown: Array = []
		for p: Vector3 in points:
			shown.append([snappedf(p.x, 0.1), snappedf(p.z, 0.1)])
		print("LANE_DEBUG ", id, " ", JSON.stringify(shown))
		print("PATH_DEBUG ", id, " ", JSON.stringify(path.map(func(q): return [snappedf(float(q.x), 0.1), snappedf(float(q.z), 0.1)])))
		print("FERRY_DEBUG ", cache.get("ferry", PackedByteArray()))
		var body := 0.45 * float(stage.unit_k)
		var seen := {}
		for i in range(1, path.size()):
			var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
			var b := Vector2(float(path[i].x), float(path[i].z))
			var m := maxi(1, ceili(a.distance_to(b) / 0.25))
			for k in m + 1:
				var q := a.lerp(b, float(k) / m)
				if stage.lanes.clearance(q, body) < body * 0.999:
					var what := nearest_solid(stage.lanes, q)
					if not seen.has(what):
						seen[what] = true
						print("UNSAFE_DEBUG ", q, " ", what)
	result.lane_off = off
	if world:
		result.lane_cliff = cliff_samples(points, path)
		var given := PackedVector3Array()
		for q in path:
			given.append(Vector3(float(q.x), 0.0, float(q.z)))
		result.route_cliff = cliff_samples(given, path)
	stage.present_armies({"world": {"armies": [], "encounters": []}, "armies": [], "encounters": []}, t)
	return result


## The solid nearest q (for the report): "disc (x, z) r" or "box (x, z) half".
static func nearest_solid(solids, q: Vector2) -> String:
	var best := INF
	var what := ""
	for cz in range(floori((q.y - 4.0) / solids.HASH), floori((q.y + 4.0) / solids.HASH) + 1):
		for cx in range(floori((q.x - 4.0) / solids.HASH), floori((q.x + 4.0) / solids.HASH) + 1):
			var list: Variant = solids.cells.get(Vector2i(cx, cz))
			if list == null:
				continue
			for code: int in list:
				var d: float
				var label: String
				if code >= 0:
					d = q.distance_to(solids.disc_c[code]) - solids.disc_r[code]
					label = "disc %s r%.2f" % [solids.disc_c[code], solids.disc_r[code]]
				else:
					var k := -code - 1
					var rel: Vector2 = q - solids.box_c[k]
					var axis: Vector2 = solids.box_axis[k]
					var local: Vector2 = Vector2(absf(rel.dot(axis)), absf(rel.dot(Vector2(-axis.y, axis.x)))) - solids.box_h[k]
					d = Vector2(maxf(local.x, 0.0), maxf(local.y, 0.0)).length() + minf(maxf(local.x, local.y), 0.0)
					label = "box %s half %s" % [solids.box_c[k], solids.box_h[k]]
				if d < best:
					best = d
					what = "%s (%.2f m)" % [label, d]
	return what

## The world sweep (--world): each march of tests/solids_1035/world_routes.json walked on the world map.
func run_world() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/solids_1035/world_routes.json"))
	var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world_march/world_solids.json"))
	for key in ["cliffs", "sea"]:
		for run: Array in table.get(key, []):
			for x in range(int(run[0]), int(run[1]) + 1):
				cliff_cells[Vector2i(x, int(run[2]))] = true
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, data.demo, "world", {})
	var solids := FieldSolids.new()
	solids.with_cliffs = false  # a body against the things; a mountain's side is counted apart (cliff_frames)
	MarchLanes.slice_override = 200000
	await solids.prepare(stage)
	var hits := 0
	var frames := 0
	var cliff_frames := 0
	var lane_cliff := 0
	var route_cliff := 0
	var worst_cases: Array = []
	var n := 0
	var climbs := 0
	for pair: Dictionary in fixture.pairs:
		if not only.is_empty() and str(pair.kind) != only:
			continue
		var path: Array = pair.old if old_routes else pair.path
		var result: Dictionary = await walk(stage, solids, "qa-world-%d" % n, path, fixture.units)
		n += 1
		hits += int(result.hits)
		frames += int(result.frames)
		if not bool(pair.get("climb", false)) or old_routes:
			cliff_frames += int(result.get("cliff_frames", 0))
			lane_cliff += int(result.get("lane_cliff", 0))
			route_cliff += int(result.get("route_cliff", 0))
		else:
			climbs += 1
		var name := "world/%s/slot-%d/%s" % [pair.kind, int(pair.from), pair.to_id]
		if int(result.hits) > 0:
			worst_cases.append({"march": name, "hits": result.hits, "worst_m": snappedf(float(result.worst), 0.01), "at": result.worst_at, "who": result.worst_who, "what": result.get("worst_what", "")})
		notes[name] = {"frames": result.frames, "body_hits": result.hits, "worst_m": snappedf(float(result.worst), 0.01), "server_m": snappedf(float(result.server_m), 0.1),
			"lane_m": snappedf(float(result.lane_m), 0.1), "lane_off_m": snappedf(float(result.lane_off), 0.01), "cliff_frames": result.get("cliff_frames", 0),
			"lane_cliff": result.get("lane_cliff", 0), "route_cliff": result.get("route_cliff", 0)}
	worst_cases.sort_custom(func(a, b): return float(a.worst_m) > float(b.worst_m))
	notes.worst = worst_cases.slice(0, 12)
	print("WORLD %d marches: %d soldier-frames in a solid of %d frames; %d soldier-frames on a mountain's side; lane samples there %d, server route %d (%d marches from a town with no way down but over a mountain's side not counted)" % [n, hits, frames, cliff_frames, lane_cliff, route_cliff, climbs])
	check(frames > 0 and hits == 0, "world: no soldier's body in a solid on %d frames (%d soldier-frames)%s" % [frames, hits, " [v92 routes]" if old_routes else ""])
	check(cliff_frames == 0 and lane_cliff == 0 and route_cliff == 0, "world: no march over a mountain's side or the sea (soldier-frames %d, lane %d, route %d)" % [cliff_frames, lane_cliff, route_cliff])
	var summary := {"checks": checks, "failures": failures.size(), "old_routes": old_routes, "world": true, "body_hits": hits, "frames": frames, "cliff_frames": cliff_frames,
		"lane_cliff": lane_cliff, "route_cliff": route_cliff, "climb_marches": climbs, "notes": notes}
	print("SOLIDS_QA ", JSON.stringify(summary))
	if not report.is_empty():
		var f := FileAccess.open(report, FileAccess.WRITE)
		f.store_string(JSON.stringify(summary))
	stage.free()
	quit(0 if failures.is_empty() else 1)


func on_cliff(q: Vector2) -> bool:
	return cliff_cells.has(Vector2i(roundi(q.x), roundi(q.y)))


## Samples (every 0.5 m) of a line on a mountain's side or the sea, the route's ends' 6 m left out.
func cliff_samples(points: PackedVector3Array, path: Array) -> int:
	var a0 := Vector2(float(path[0].x), float(path[0].z))
	var b0 := Vector2(float(path[-1].x), float(path[-1].z))
	var bad := 0
	for i in range(1, points.size()):
		var a := Vector2(points[i - 1].x, points[i - 1].z)
		var b := Vector2(points[i].x, points[i].z)
		var m := maxi(1, ceili(a.distance_to(b) / 0.5))
		for k in m:
			var q := a.lerp(b, float(k) / m)
			if q.distance_to(a0) > 6.0 and q.distance_to(b0) > 6.0 and on_cliff(q):
				bad += 1
	return bad
