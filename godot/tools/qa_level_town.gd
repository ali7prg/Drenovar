extends SceneTree
## Isolated city geometry. Launch with --headless --path godot/project or
## --headless --main-pack <exported.pck> -s <absolute path to this file>.
## Both map profiles, no account, network, server or editor-only fixture.
const Profile = preload("res://src/map_profile.gd")
const Grade = preload("res://src/town_grade.gd")
const Shape = preload("res://src/river/river_shape.gd")
const TownGround = preload("res://src/town_ground.gd")
const TYPES := ["RES-01", "RES-04", "MIL-01", "ECO-04", "ECO-01", "MIL-02", "MIL-03", "RES-02", "RES-03",
	"RES-05", "ECO-03", "SUP-01", "SUP-02", "SUP-04", "SUP-05", "MIL-04", "MIL-05"]
const BANK := ["building-v1-24", "building-v1-31"]
const JOBS := ["v1-25", "v1-33"]
const MM := 0.001
var checks := 0
var failed := 0
var label := ""


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(label + ": " + text)


# The dry town extends 14 m around the plot grid. The rounded corners
# and near river lip beyond that area are slopes into the existing world.
func core(x: float, z: float) -> bool:
	var closest := Vector2(clampf(x, -48.0, 36.0), clampf(z, -39.0, 43.0))
	return Vector2(x, z).distance_to(closest) <= 14.0 and Shape.town_bank(z) - x >= 8.0


# As in qa_fog_1035, 33 occupied plots, including a custom main gate. Send
# the original garrison elevation to catch accidentally using server Y as-is.
func settlement(data: Dictionary) -> Dictionary:
	var state: Dictionary = data.demo.duplicate(true)
	var city: Dictionary = state.city
	city.buildings = []
	city.kingdom.clearedPlots = []
	var n := 0
	for plot in data.plots:
		if plot.id in ["v1-16", "v1-32", "v1-35"]:
			continue
		var type := "ECO-05"
		if plot.id != "v1-0":
			type = "SUP-03" if plot.id == "v1-15" else TYPES[n % TYPES.size()]
			n += 1
		city.buildings.append({"id": "building-" + plot.id, "type": type, "plotId": plot.id, "level": 5})
		city.kingdom.clearedPlots.append(plot.id)
	city.military.garrison = {"id": "garrison-terrace", "x": 0, "z": 45, "halfWidth": 14, "halfDepth": 11,
		"elevation": Shape.surface(0, 45) + 0.65}
	return state


func plots(stage) -> void:
	var counts := []
	var worst := 0.0
	for table in [stage.data.plots, stage.data.legacyPlots, stage.data.treePlots.values()]:
		var total := 0
		for plot in table:
			if core(plot.x, plot.z):
				total += 1
				worst = maxf(worst, absf(stage.sample_city(plot.x, plot.z) - Grade.LEVEL))
		counts.append(total)
	check(counts[0] == 34 and counts[1] == 36 and counts[2] > 0 and worst < MM,
		"plot centres %s, worst %.6f" % [counts, worst])
	print(label, " dry plots, legacy, tree sites ", counts, " error ", worst)


# Cut all partly submerged triangles against the actual water plane. Preserve
# the entire waterline even if a dry-side face gains vertices and new indices.
func waterline(vertices: PackedVector3Array, indices: PackedInt32Array) -> Array:
	var result := []
	for i in range(0, indices.size(), 3):
		var a := vertices[indices[i]]
		var b := vertices[indices[i + 1]]
		var c := vertices[indices[i + 2]]
		if minf(a.y, minf(b.y, c.y)) > Shape.WATER_LEVEL or maxf(a.y, maxf(b.y, c.y)) <= Shape.WATER_LEVEL:
			continue
		var edge := []
		for end in [b, c, a]:
			if (a.y > Shape.WATER_LEVEL) != (end.y > Shape.WATER_LEVEL):
				var p := a.lerp(end, (Shape.WATER_LEVEL - a.y) / (end.y - a.y))
				edge.append(Vector2(p.x, p.z))
			a = end
		if edge.size() == 2:
			result.append(edge)
	return result


func deviation(survey: Array, other: Array) -> float:
	var error := 0.0
	for edge in survey:
		for p: Vector2 in [edge[0], edge[1], edge[0].lerp(edge[1], 0.5)]:
			var closest := INF
			for segment in other:
				var q := Geometry2D.get_closest_point_to_segment(p, segment[0], segment[1])
				closest = minf(closest, q.distance_to(p))
			error = maxf(error, closest)
	return error


# Compare actual vertices to each individual imported source tile. They are
# quantized GLBs. Comparing to an analytic hill formula alone misses mesh seams.
func terrain(stage, forest: bool) -> void:
	var flat := 0
	var wet := 0
	var wet_faces := 0
	var new_verts := 0
	var coast_error := 0.0
	var horizontal_shift := 0.0
	var far := 0
	var lowest := INF
	var highest := -INF
	var channel_error := 0.0
	var far_error := 0.0
	var seams := 0
	var edge_error := 0.0
	var shared := {}
	for tile: MeshInstance3D in stage.city_ground_meshes:
		var arrays := tile.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var original := PackedVector3Array()
		var original_indices := PackedInt32Array()
		if not forest:
			var scene = load(tile.owner.scene_file_path).instantiate()
			var raw: MeshInstance3D = scene.get_node(tile.owner.get_path_to(tile))
			var source := raw.mesh.surface_get_arrays(0)
			original = tile.global_transform * (source[Mesh.ARRAY_VERTEX] as PackedVector3Array)
			original_indices = source[Mesh.ARRAY_INDEX]
			scene.free()
			check(original.size() <= verts.size(), "removed terrain vertices")
			new_verts += verts.size() - original.size()
		for i in verts.size():
			var p := tile.global_transform * verts[i]
			var bound := maxf(absf(p.x), absf(p.z))
			if core(p.x, p.z):
				flat += 1
				lowest = minf(lowest, p.y)
				highest = maxf(highest, p.y)
			if bound <= 85:
				var key := Vector2i(roundi(p.x * 10000), roundi(p.z * 10000))
				if shared.has(key):
					seams += 1
					edge_error = maxf(edge_error, absf(shared[key] - p.y))
				shared[key] = p.y
			if forest:
				continue
			if i >= original.size():
				check(bound < 85 and p.y > Shape.WATER_LEVEL, "new vertex outside dry town " + str(p))
				continue
			var point := original[i]
			horizontal_shift = maxf(horizontal_shift, maxf(absf(point.x - p.x), absf(point.z - p.z)))
			var natural := point.y
			# The only pre-existing remap is the widening on the far side.
			if Shape.reach(p.z) > 0 and p.x > Shape.center_92(p.z):
				var delta := Shape.surface(p.x, p.z) - Shape.surface_92(p.x, p.z)
				if absf(delta) > 0.0005:
					natural += delta
			original[i].y = natural
			if bound < 85 and Shape.distance(p.x, p.z) > 3.7:
				continue
			var error := absf(p.y - natural)
			var sample_error := absf(stage.sample_city(p.x, p.z) - Shape.surface(p.x, p.z))
			if bound >= 85:
				far += 1
				far_error = maxf(far_error, maxf(error, sample_error))
			else:
				wet += 1
				channel_error = maxf(channel_error, maxf(error, sample_error))
		if forest:
			continue
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var old_line := waterline(original, original_indices)
		var new_line := waterline(tile.global_transform * verts, indices)
		wet_faces += old_line.size()
		coast_error = maxf(coast_error, maxf(deviation(old_line, new_line), deviation(new_line, old_line)))
	check(flat > 5000 and maxf(absf(lowest - Grade.LEVEL), absf(highest - Grade.LEVEL)) < MM,
		"terrain y %.6f … %.6f" % [lowest, highest])
	check(seams > 0 and edge_error < MM, "terrain seams %.6f" % edge_error)
	if not forest:
		check(horizontal_shift < MM, "terrain moved horizontally %.6f" % horizontal_shift)
		check(coast_error < MM, "waterline deviation %.6f" % coast_error)
		check(wet > 0 and wet_faces > 0 and channel_error < MM, "wet channel changed %.6f" % channel_error)
		check(far > 0 and far_error < MM, "remote vertices changed %.6f" % far_error)
	print(label, " tiles ", flat, " span ", highest - lowest, " seams ", seams, " seam_error ", edge_error,
		" outside ", far, " error ", far_error, " channel ", wet, " error ", channel_error,
		" waterline faces ", wet_faces, " error ", coast_error, " extra dry vertices ", new_verts)


# Clip in XZ, retaining actual triangle Y. A planar face reaches its height
# extrema at one of the clipped vertices, including tiny corners a grid misses.
func clip(poly: Array, axis: int, edge: float, sense: float) -> Array:
	var out := []
	var a: Vector3 = poly.back()
	var prev: float = (a[axis] - edge) * sense
	for b: Vector3 in poly:
		var cur: float = (b[axis] - edge) * sense
		if (prev < 0.0) != (cur < 0.0):
			out.append(a.lerp(b, prev / (prev - cur)))
		if cur >= 0.0:
			out.append(b)
		a = b
		prev = cur
	return out


func foundations(stage) -> void:
	var touched := {}
	var worst := 0.0
	var faces := 0
	var worst_point := Vector3.ZERO
	var worst_lot := ""
	for tile: MeshInstance3D in stage.city_ground_meshes:
		var box: AABB = tile.global_transform * tile.mesh.get_aabb()
		var area := Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
		var lots: Array = stage.town_plan.lots.filter(func(lot): return area.intersects(lot.body))
		if lots.is_empty():
			continue
		var points := tile.global_transform * tile.mesh.get_faces()
		for i in range(0, points.size(), 3):
			var a: Vector3 = points[i]
			var b: Vector3 = points[i + 1]
			var c: Vector3 = points[i + 2]
			var bounds := Rect2(Vector2(a.x, a.z), Vector2.ZERO).expand(Vector2(b.x, b.z)).expand(Vector2(c.x, c.z))
			for lot in lots:
				var body: Rect2 = lot.body
				if not body.intersects(bounds):
					continue
				var poly := [a, b, c]
				for axis in [0, 2]:
					var dim := int(axis / 2)
					poly = clip(poly, axis, body.position[dim], 1.0)
					if poly.is_empty():
						break
					poly = clip(poly, axis, body.end[dim], -1.0)
					if poly.is_empty():
						break
				if poly.is_empty():
					continue
				var surface := 0.0
				for k in range(2, poly.size()):
					var side: Vector3 = poly[k - 1] - poly[0]
					surface += absf(side.cross(poly[k] - poly[0]).y) * 0.5
				touched[lot.id] = float(touched.get(lot.id, 0.0)) + surface
				faces += 1
				for p: Vector3 in poly:
					if absf(p.y - Grade.LEVEL) > worst:
						worst = absf(p.y - Grade.LEVEL)
						worst_point = p
						worst_lot = lot.id
	check(touched.size() == stage.town_plan.lots.size(), "missing ground triangles")
	for lot in stage.town_plan.lots:
		check(absf(float(touched.get(lot.id, 0.0)) - lot.body.get_area()) < MM, "ground coverage " + str(lot.id))
	check(worst < MM, "%s foundation height error %.6f at %s" % [worst_lot, worst, worst_point])
	print(label, " foundation triangles ", faces, " worst ", worst)


func buildings(stage, state: Dictionary) -> void:
	foundations(stage)
	var worst := 0.0
	var anchors := 0
	for lot in stage.town_plan.lots:
		var body: Rect2 = lot.body
		for p in [lot.at, body.position, body.end, Vector2(body.position.x, body.end.y), Vector2(body.end.x, body.position.y)]:
			check(Shape.town_bank(p.y) > p.x, "building reaches river at %s" % str(p))
			worst = maxf(worst, absf(stage.sample_city(p.x, p.y) - Grade.LEVEL))
		for node in stage.buildings.get_children():
			var p: Vector3 = node.position
			if Vector2(p.x, p.z).distance_to(lot.at) < MM:
				anchors += 1
				worst = maxf(worst, absf(p.y - Grade.LEVEL))
	check(anchors == stage.town_plan.lots.size() and anchors == state.city.buildings.size() - 1,
		"missing building models %d" % anchors)
	check(worst < MM, "building height error %.6f" % worst)
	check(absf(stage.parade_center.y - Grade.LEVEL - 0.65) < MM and stage.parade.get_child_count() > 0,
		"garrison deck must follow local terrain")
	for slot in stage.parade_slots:
		check(absf(slot.position.y - stage.parade_center.y) < MM, "parade soldier not on deck")
	print(label, " model anchors ", anchors, " ground_error ", worst, " garrison ", stage.parade_center)


# These two corner plots used to overhang the river or be buried in the
# uphill bank. Check the same contact points as a worker sees before and after
# rebuilding the walls, both construction sites and the forest layer.
func walkers(stage) -> void:
	var visits := 0
	var worst := 0.0
	for lot in stage.town_plan.lots:
		if lot.id not in BANK:
			continue
		visits += 1
		var body: Rect2 = lot.body
		for at in [lot.at, Vector2(body.end.x, body.position.y), Vector2(lot.door_x, body.end.y)]:
			var y: float = stage.townsfolk.terrain_y(at.x, at.y)
			worst = maxf(worst, absf(y - Grade.LEVEL))
	check(visits == BANK.size() and worst < MM, "workers see a coastal gap %.6f" % worst)
	print(label, " coastal worker contacts ", visits * 3, " error ", worst)


func streets(stage) -> void:
	var worst := 0.0
	var count := 0
	var road_verts: PackedVector3Array = stage.town.ground.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for p in road_verts:
		if core(p.x, p.z):
			worst = maxf(worst, absf(p.y - TownGround.LIFT - Grade.LEVEL))
			count += 1
	check(count > 0 and worst < MM, "drawn town ground %.6f" % worst)
	var samples := 0
	for road in stage.town_plan.segments:
		for i in 25:
			var at: Vector2 = road.a.lerp(road.b, i / 24.0)
			if not core(at.x, at.y):
				continue
			samples += 1
			worst = maxf(worst, absf(stage.sample_city(at.x, at.y) - Grade.LEVEL))
	check(samples > 0 and worst < MM, "street y error %.6f" % worst)
	var walls = stage.walls
	check(walls.visible and walls.custom_main_gate and not walls.gates.is_empty(), "missing gate")
	check(absf(walls.main_gate.y - Grade.LEVEL) < MM, "main gate height")
	for gate in walls.gates:
		var pos: Vector2 = walls.wall_point(gate)
		var y: float = stage.sample_city(pos.x, pos.y)
		if core(pos.x, pos.y):
			check(absf(y - Grade.LEVEL) < MM, "gate at " + str(pos))
		else:
			# One gate in the narrow-river profile sits on the protected bank.
			check(y > Shape.WATER_LEVEL and absf(y - stage.raw_city_height(pos.x, pos.y)) < MM, "shore gate " + str(pos))
	print(label, " roads ", samples, " street vertices ", count, " gates ", walls.gates.size(), " error ", worst)


func run() -> void:
	var stage_script = load("res://src/landscape.gd")
	for build in ["1035", "1036"]:
		label = build + " complete"
		check(Profile.configure(build), "map profile configuration")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
		var full := settlement(data)
		var saved: Dictionary = full.city.duplicate(true)
		var stage = stage_script.new()
		root.add_child(stage)
		await stage.setup(data, full, "city", {})
		var limit := Time.get_ticks_msec() + 30000
		while not stage.attach_townsfolk() and Time.get_ticks_msec() < limit:
			await process_frame
		if not is_instance_valid(stage.townsfolk):
			check(false, "townsfolk script failed to load")
			quit(1)
			return
		plots(stage)
		buildings(stage, full)
		walkers(stage)
		streets(stage)
		terrain(stage, false)
		var works := full.duplicate(true)
		works.city.buildings = works.city.buildings.filter(func(b): return b.plotId not in JOBS)
		for i in JOBS.size():
			works.city.kingdom["order" if i == 0 else "order2"] = {"kind": "build", "plotId": JOBS[i], "type": "SUP-04",
				"endsAt": full.serverTime + 100000, "startedAt": full.serverTime - 50000}
		for b in works.city.buildings:
			if b.type == "SUP-03":
				b.level = 1
		label = build + " under construction"
		stage.present(works)
		while not stage.town_plan_tasks.is_empty():
			await process_frame
		check(stage.walls.wall_level == 1, "expanded palisade")
		for id in JOBS:
			var p: Vector3 = stage.work_sites[id]
			check(absf(p.y - Grade.LEVEL) < MM, "site " + id)
			for dx in [-stage.SITE_PAD_HALF, stage.SITE_PAD_HALF]:
				for dz in [-stage.SITE_PAD_HALF, stage.SITE_PAD_HALF]:
					check(absf(stage.sample_city(p.x + dx, p.z + dz) - Grade.LEVEL) < MM, "site corner " + id)
		buildings(stage, works)
		walkers(stage)
		streets(stage)
		label = build + " forest"
		stage.present(full)
		while not stage.town_plan_tasks.is_empty():
			await process_frame
		await stage.attach_forest_world()
		check(stage.forest_attach_state == "attached", "forest swap")
		terrain(stage, true)
		buildings(stage, full)
		walkers(stage)
		streets(stage)
		check(full.city == saved, "terrain must never modify the city payload")
		stage.queue_free()
		await process_frame
		await process_frame
	print("QA_LEVEL_TOWN %d/%d failed=%d" % [checks - failed, checks, failed])
	quit(0 if failed == 0 else 1)
