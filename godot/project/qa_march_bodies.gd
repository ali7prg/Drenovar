extends SceneTree
# Build 1030 QA («отряд проходит сквозь препятствия»): every soldier and horse of a marching army,
# not only the lane's centre line, stays out of the solid zones the march planner knows (tree trunks,
# rocks, houses, the wall and the gate's wings) — at the muster, on the way, at the end, and when the
# map is opened on a column that is already marching.
#   - city: the owner-like town (16 level-V buildings, the wall), the server's 14 routes
#     (tests/march_lanes/owner_city_routes.json), an army of 6 ENG-01, 6 ENG-02, 4 ENG-03, 4 ENG-04, 4 ENG-06;
#   - world: the four starts of qa_march_lanes to Velkor I;
#   - world, map opened on the march: start 16 m west of each rock near the centre of the map, target 16 m
#     east (the server's world route), the column first shown at its 4th second (the 1030 boulder case).
# A sample is a soldier node's ground position after Landscape.present_armies(), every frame of a 20 s
# march; its depth is how far its centre is inside a zone (box: to the nearest side; trunk: to the disc).
# Fails on any depth > 1 mm and names the first: route, soldier, zone, time, place. The planned lane
# must also be in place by the end of a march opened in sight.
# (Measurement after the 1030 QA probes units.gd / resume.gd; 1030 failed every route of the three sets.)
#   cd godot/project && godot --headless --fixed-fps 30 --path . -s qa_march_bodies.gd [-- --only=city,world,resume]
var checks := 0
var failures: Array = []
var only := ""

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	checks += 1
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		failures.append(what)

func zone_labels(stage) -> Array:
	var labels := []
	if stage.map_name == "world":
		var tab: Dictionary = stage.lanes.footprint_table()
		for it in stage.data.environment:
			if stage.data.environmentModels.get(it.id, {}).get("tree", false) or stage.lanes.WALKABLE.has(it.id) or not tab.has(it.id):
				continue
			labels.append("env/" + str(it.id))
		for site in stage.data.sites:
			for part in site.parts:
				if tab.has("site:" + str(part.key)):
					labels.append("site/" + str(part.key))
	else:
		for lot in stage.town_plan.lots:
			labels.append("building/" + str(lot.get("id", lot.get("type", "lot"))))
		while labels.size() < stage.lanes.box_c.size():
			labels.append("wall_or_gate")
	return labels

# Plays one 20 s march and returns the deepest sample per zone kind, the first one, and coverage.
func march(stage, id: String, path: Array, units: Dictionary, first_frame: int, settle_before: bool) -> Dictionary:
	var army := {"id": id, "status": "outbound", "target": "none", "path": path, "units": units, "startsAt": 1.0e9, "arrivesAt": 1.0e9 + 20000.0}
	var packet := {"world": {"armies": [army], "encounters": []}, "armies": [army], "encounters": []}
	if settle_before:
		# the column musters on screen and its lane is planned before it sets off
		stage.present_armies(packet, 1.0e9 - 1000.0)
		var waited := 0
		while not stage.army_routes[id].get("lane_job", {}).get("done", false) and waited < 1800:
			await process_frame
			waited += 1
	else:
		# the map is opened when the column is already on its way: the plan runs while it is in sight
		var mid: Vector3 = stage.point(path[int(path.size() / 2)])
		stage.target = stage.ground_point(mid)
		stage.zoom = 65.0 if stage.map_name == "world" else 38.0
		stage.update_camera(0, true)
		stage.present_armies(packet, 1.0e9 + first_frame * 1000.0 / 30.0)
		for i in 60:
			stage.present_armies(packet, 1.0e9 + first_frame * 1000.0 / 30.0)
			await process_frame
	var labels := zone_labels(stage)
	var cache: Dictionary = stage.army_routes[id]
	var deepest := {}
	var first := {}
	var sampled := {}
	var dt := 1.0 / 30.0
	for n in range(first_frame if not settle_before else -35, 601):
		var f := clampf(float(n) / 600.0, 0.0, 1.0)
		stage.target = stage.ground_point(stage.along_route(cache, f))
		stage.zoom = 38.0 if stage.map_name == "city" else 65.0
		stage.update_camera(0, true)
		stage.present_armies(packet, 1.0e9 + float(n) * 1000.0 * dt)
		if n < 0:
			await process_frame
			continue
		var army_node: Node3D = stage.actors.get_node_or_null(NodePath(id))
		if not army_node or not army_node.visible or stage.ferry_weight(cache, f) > 0.0:
			continue
		for u in army_node.get_children():
			if not u is Node3D or not String(u.name).begins_with("ENG-") or not u.visible:
				continue
			if stage.ferry_weight(cache, maxf(0.0, f - 15.0 * stage.unit_k / float(cache.distances[-1]))) > 0.0:
				continue
			var v: Vector3 = u.global_position
			if not stage.dry_ground(v):
				continue
			var q := Vector2(v.x, v.z)
			var soldier := String(u.name)
			sampled[soldier] = true
			for code: int in stage.lanes.cells.get(Vector2i(floori(q.x / stage.lanes.HASH), floori(q.y / stage.lanes.HASH)), []):
				var label: String
				var depth: float
				if code >= 0:
					label = "tree"
					depth = float(stage.lanes.disc_r[code]) - q.distance_to(stage.lanes.disc_c[code])
				else:
					var k: int = -code - 1
					label = labels[k] if k < labels.size() else "zone"
					var rel: Vector2 = q - stage.lanes.box_c[k]
					var ax: Vector2 = stage.lanes.box_axis[k]
					var gap: Vector2 = stage.lanes.box_h[k] - Vector2(absf(rel.dot(ax)), absf(rel.dot(Vector2(-ax.y, ax.x))))
					depth = minf(gap.x, gap.y)
				if depth <= 0.001:
					continue
				var row := {"soldier": soldier, "zone": label, "t": snappedf(n * dt, 0.001), "x": snappedf(q.x, 0.001), "z": snappedf(q.y, 0.001), "depth": snappedf(depth, 0.001)}
				if first.is_empty():
					first = row
				if not deepest.has(label) or float(deepest[label].depth) < depth:
					deepest[label] = row
		if n % 12 == 0:
			await process_frame
	return {"deepest": deepest, "first": first, "sampled": sampled.size(), "applied": cache.has("lane"),
		"status": str(cache.get("lane_job", {}).get("status", ""))}

func verify(name: String, result: Dictionary, expect_lane: bool) -> void:
	var first: Dictionary = result.first
	check(int(result.sampled) == 24, "%s: all 24 soldiers measured (%d)" % [name, result.sampled])
	check(first.is_empty(), "%s: no soldier or horse inside a solid zone%s" % [name, "" if first.is_empty() else
		" — first: %s in %s at %.2f s (%.2f, %.2f), %.3f m deep; deepest by zone %s" % [first.soldier, first.zone, first.t, first.x, first.z, first.depth,
		JSON.stringify(result.deepest.keys().map(func(k): return "%s %.3f" % [k, float(result.deepest[k].depth)]))]])
	if expect_lane:
		check(bool(result.applied), "%s: the planned lane is in place by the end of the march (%s)" % [name, result.status])

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--only="):
			only = argument.trim_prefix("--only=")
	root.size = Vector2i(1366, 630)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var units := {"ENG-01": 6, "ENG-02": 6, "ENG-03": 4, "ENG-04": 4, "ENG-06": 4}
	var n := 0
	if only.is_empty() or "city" in only:
		var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/march_lanes/owner_city_routes.json"))
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, fixture.state, "city", {})
		for route in fixture.routes:
			if not route.has("path"):
				continue
			var result: Dictionary = await march(stage, "qa-city-%d" % n, route.path, units, 0, true)
			verify("city %s" % str(route.target).left(12), result, false)
			# and back home along the same way
			var back: Array = route.path.duplicate()
			back.reverse()
			result = await march(stage, "qa-city-back-%d" % n, back, units, 0, true)
			verify("city %s, back" % str(route.target).left(12), result, false)
			n += 1
		stage.free()
	if only.is_empty() or "world" in only or "resume" in only:
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, data.demo, "world", {})
		if only.is_empty() or "world" in only:
			for start in [Vector3(0.0, 0.0, -26.0), Vector3(-34.0, 0.0, -40.0), Vector3(30.0, 0.0, -80.0), Vector3(-40.97, 0.0, -29.41)]:
				var path: Array = world_path(stage, start, Vector3(-0.35, 0.0, -60.13))
				var result: Dictionary = await march(stage, "qa-world-%d" % n, path, units, 0, true)
				verify("world from (%.0f, %.0f)" % [start.x, start.z], result, false)
				n += 1
		if only.is_empty() or "resume" in only:
			var count := 0
			for obj in data.environment:
				if obj.id not in ["rock_massif", "rock_ridge", "rock_spire", "large_boulder", "cluster_boulders"]:
					continue
				var p := Vector3(float(obj.x), 0, float(obj.z))
				if absf(p.x) > 124 or absf(p.z) > 93:
					continue
				var a := p - Vector3(16, 0, 0)
				var b := p + Vector3(16, 0, 0)
				if not stage.dry_ground(a) or not stage.dry_ground(b):
					continue
				var result: Dictionary = await march(stage, "qa-resume-%d" % n, world_path(stage, a, b), units, 120, false)
				verify("world, opened marching past %s (%.1f, %.1f)" % [obj.id, p.x, p.z], result, true)
				n += 1
				count += 1
				if count >= 17:
					break
		stage.free()
	print("QA_MARCH_BODIES checks=%d failures=%d" % [checks, failures.size()])
	for f in failures:
		print("  FAIL ", f)
	quit(0 if failures.is_empty() else 1)

# The server's world route (world62.mjs worldPath): A* on 5 m cells, water four times dearer, the
# height difference adds to the cost (as qa_march_lanes.gd).
static func world_path(stage, from: Vector3, to: Vector3) -> Array:
	var step := 5.0
	var x0 := -145.0
	var z0 := -115.0
	var width := 59
	var depth := 47
	var cell := func(p: Vector3) -> int: return clampi(roundi((p.z - z0) / step), 0, depth - 1) * width + clampi(roundi((p.x - x0) / step), 0, width - 1)
	var coord := func(i: int) -> Vector3: return Vector3(x0 + (i % width) * step, 0.0, z0 + floori(float(i) / width) * step)
	var height := func(p: Vector3) -> float: return stage.terrain_y(p)
	var begin: int = cell.call(from)
	var end: int = cell.call(to)
	var open := {begin: true}
	var cost := {begin: 0.0}
	var previous := {}
	while not open.is_empty():
		var best := -1
		var score := INF
		for i in open:
			var f: float = cost[i] + Vector2(coord.call(i).x - to.x, coord.call(i).z - to.z).length()
			if f < score:
				score = f
				best = i
		if best == end:
			break
		open.erase(best)
		var p: Vector3 = coord.call(best)
		var x := best % width
		var z := floori(float(best) / width)
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]:
			if x + d.x < 0 or x + d.x >= width or z + d.y < 0 or z + d.y >= depth:
				continue
			var j: int = (z + d.y) * width + x + d.x
			var q: Vector3 = coord.call(j)
			var y: float = height.call(q)
			var next: float = cost[best] + step * Vector2(d).length() * (4.0 if y < 2.0 else 1.0) + absf(height.call(p) - y) * 0.4
			if next >= float(cost.get(j, INF)):
				continue
			cost[j] = next
			previous[j] = best
			open[j] = true
	var path := [{"x": to.x, "z": to.z}]
	var i := end
	while i != begin and previous.has(i):
		var c: Vector3 = coord.call(i)
		path.append({"x": c.x, "z": c.z})
		i = previous[i]
	path.append({"x": from.x, "z": from.z})
	path.reverse()
	return path
