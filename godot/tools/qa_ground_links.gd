extends SceneTree
## Offline. godot --headless --path godot/project -s ../tools/qa_ground_links.gd
## Add -- --stress for 50 further gate layouts on each map.
const FishingBank = preload("res://src/fishing_bank.gd")
const TownPlan = preload("res://src/town_plan.gd")
const Walls = preload("res://src/city_walls.gd")
const Profile = preload("res://src/map_profile.gd")
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Link = preload("res://src/forest_rescue/world/gate_trail.gd")
const Ground = preload("res://src/river/river_ground.gd")
# Same dry plots and building types as the five settlement views.
const PLOTS := {
	0:"ECO-05", 17:"ALT-06", 2:"SUP-05", 16:"SUP-02", 9:"RES-01", 5:"ECO-03",
	6:"ECO-02", 15:"ECO-01", 8:"ALT-02", 25:"RES-02", 26:"ECO-04", 18:"ALT-05",
	12:"MIL-01", 21:"SUP-04", 14:"MIL-04", 7:"MIL-03", 4:"RES-05",
	33:"RES-03", 10:"RES-04", 19:"SUP-01", 20:"ALT-08", 11:"MIL-02",
	23:"ALT-07", 24:"ALT-10", 29:"SUP-03", 30:"MIL-05", 31:"ALT-09"
}

# Do not load a player's street plan or replace it with the test plan.
class TestPlan extends TownPlan:
	func load_cached(_key: String, _count: int) -> bool:
		return false

	func save_cached(_key: String) -> void:
		pass

class Stage extends Node:
	var data: Dictionary
	var walls := Walls.new()

var stage := Stage.new()
var atlas: Atlas
var table: Dictionary
var plots := []
var pads := []
var checks := 0
var failures := 0
var links := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func run() -> void:
	root.add_child(stage)
	stage.data = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	table = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/town_lots.json")).types
	for p: Dictionary in stage.data.plots:
		plots.append(Vector2(p.x, p.z))
	for i: int in PLOTS:
		pads.append([plots[i], Walls.BUILDING_CLEARANCE])
	check_docks()
	check_dense_square()
	check_low_pads()
	for legacy in [false, true]:
		Profile.legacy = legacy
		atlas = Atlas.load_default()
		var terrain := Terrain.new(atlas)
		if not legacy:
			check_outer_tiles(terrain)
		terrain.bake()
		check(Link.points(stage, atlas, terrain).is_empty(), "Unwalled settlement got a gate trail")
		for level in range(1, 6):
			check_gate(terrain, level, pads)
			if not legacy:
				check_town(level)
			check_gate(terrain, level, pads.slice(0, 5))
		if "--stress" in OS.get_cmdline_user_args():
			var rng := RandomNumberGenerator.new()
			rng.seed = 103625
			for trial in 50:
				var subset := pads.duplicate()
				var count := rng.randi_range(3, pads.size())
				for j in range(subset.size() - 1, 1, -1):
					var k := rng.randi_range(1, j)
					var temp = subset[j]
					subset[j] = subset[k]
					subset[k] = temp
				check_gate(terrain, trial % 5 + 1, subset.slice(0, count))
		stage.walls.visible = false
	print("QA_GROUND_LINKS checks=", checks, " links=", links, " failures=", failures)
	quit(0 if failures == 0 else 1)

# The four neighbours of the square from placement 186 (seed 52).
# Their maximum boxes overlap. Check actual occupied cells independently
# of the planner. All four plots are on the level town grade. A paving
# slab at street height is walkable (Townsfolk.solid_at); the lower pad
# mask only applies to walkers below the building on a sloping site.
func check_docks() -> void:
	var town := TownPlan.new()
	town.mask = Image.create(TownPlan.SIZE, TownPlan.SIZE, false, Image.FORMAT_RGBA8)
	town.mask.fill(Color8(100, 255, 17, 0))
	var original := town.mask.get_data()
	check(FishingBank.paint(town) == town.mask, "empty mask needs no dock")
	town.lots.append({"type":"ALT-07", "level":6, "at":Vector2(24, 0)})
	town.lots.append({"type":"ECO-01", "level":1, "at":Vector2(0, -20)})
	check(FishingBank.paint(town) == town.mask, "late fishing boat & other lots")
	town.lots.append({"type":"ALT-07", "level":1, "at":Vector2.ZERO})
	town.lots.append({"type":"ALT-07", "level":5, "at":Vector2(-24, 0)})
	town.lots.append({"type":"ALT-07", "level":2, "at":Vector2(61, 64)})
	var image := FishingBank.paint(town)
	check(image != town.mask and town.mask.get_data() == original, "walking data unchanged")
	for x: int in [0, -24]:
		var centre := 256 + (x + 3) * 4
		check(image.get_pixel(centre, 256).a == 0.0, "opening at water")
		check(image.get_pixel(centre - 14, 256).a == 1.0, "dry hut")
		check(image.get_pixel(centre + 14, 256).a == 1.0, "outer edge")
		check(image.get_pixel(centre, 278).a == 1.0, "dry lane")
	check(image.get_pixel(364, 256).a == 1.0, "late dock unchanged")
	check(image.get_pixel(268, 176).a == 1.0, "other lot unchanged")
	image.convert(Image.FORMAT_RGB8)
	town.mask.convert(Image.FORMAT_RGB8)
	check(town.mask.get_data() == image.get_data(), "all display road fields preserved")

func check_dense_square() -> void:
	var solids: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/town_solids.json")).types
	var occupied := {}
	var buildings := []
	for placement: Array in [[0, "ECO-05", 1], [2, "ALT-05", 4], [3, "SUP-01", 4], [1, "RES-04", 3]]:
		var i: int = placement[0]
		var p: Vector2 = plots[i]
		var type: String = placement[1]
		buildings.append({"id": str(i), "type": type, "level": placement[2], "x": p.x, "z": p.y, "hall": i == 0})
		const Grade = preload("res://src/town_grade.gd")
		for side: float in [-1.0, 1.0]:
			for end: float in [-1.0, 1.0]:
				check(Grade.weight(p.x + side * 10, p.y + end * 10) == 1.0, type + " plot left the level grade")
		for mask: Dictionary in solids[type].values():
			var origin := Vector2i(p / TownPlan.CELL) + Vector2i(mask.x0, mask.z0)
			var bits := Marshalls.base64_to_raw(mask.bits)
			var width := int(mask.w)
			for k in range(width * int(mask.h)):
				if bits[k >> 3] & (1 << (k & 7)):
					occupied[origin + Vector2i(k % width, floori(float(k) / width))] = type
	var gate := [Vector2(26.75509, 31.75509), Vector2(43.01855, 48.01855)]
	var plan := TestPlan.new()
	plan.plan(buildings, table, [gate], plots, [], Callable())
	var at: Vector2 = gate[0]
	for street: Dictionary in plan.segments:
		if street.gate or not at.is_equal_approx(street.a):
			continue
		check(absf(at.x - street.b.x) < 0.001 or absf(at.y - street.b.y) < 0.001, "Diagonal short cut through a corner")
		var n := maxi(1, ceili(at.distance_to(street.b) * 2.0 / TownPlan.CELL))
		for j in range(n + 1):
			var p := at.lerp(street.b, float(j) / n)
			for dx: float in [-0.20, 0.0, 0.20]:
				for dz: float in [-0.20, 0.0, 0.20]:
					var cell := Vector2i(((p + Vector2(dx, dz)) / TownPlan.CELL).floor())
					if occupied.has(cell):
						check(false, "Square approach under %s at %s" % [occupied[cell], p])
						return
		at = street.b
		if plan.plaza.grow(0.05).has_point(at):
			break
	check(plan.plaza.has_area() and plan.plaza.grow(0.05).has_point(at), "Gate no longer reaches the square")

# Mark separate cells at knee and pavement heights. The same pavement
# that is safe in the level town becomes a wall on the outer grade.
func check_low_pads() -> void:
	const Grade = preload("res://src/town_grade.gd")
	var levels := {"1": {"w":1, "h":1, "x0":0, "z0":0, "bits":"AQ==",
		"base":{"w":1, "h":1, "x0":1, "z0":0, "bits":"AQ=="}}}
	for plot: Vector2 in [Vector2.ZERO, Vector2(55, 30)]:
		var flat := plot == Vector2.ZERO
		check((Grade.weight(plot.x, plot.y) == 1.0) == flat, "Wrong pad test grade")
		var p := Vector2i(plot / TownPlan.CELL)
		var grid := AStarGrid2D.new()
		grid.region = Rect2i(p, Vector2i(3, 2))
		grid.update()
		var runs: Array[Rect2i] = []
		check(TestPlan.new().mark_lot(grid, runs, levels, plot), "Unreadable plot mask")
		check(grid.is_point_solid(p), "Dropped solid above the floor")
		check(grid.is_point_solid(p + Vector2i.RIGHT) != flat, "Incorrect low paving at %s" % plot)
		check(not grid.is_point_solid(p + Vector2i.DOWN), "Excluded a clear passage")

func check_town(level: int) -> void:
	var buildings := []
	for i: int in PLOTS:
		if PLOTS[i] == "SUP-03":
			continue
		var p: Vector2 = plots[i]
		buildings.append({"id": str(i), "type": PLOTS[i], "level": level, "x": p.x, "z": p.y, "hall": i == 0})
	var plan := TestPlan.new()
	plan.plan(buildings, table, stage.walls.gate_roads, plots, [], Callable())
	var mask := plan.mask.get_data()
	var cells := plan.coarse.duplicate()
	var streets := plan.segments.duplicate(true)
	var before := plan.lots.duplicate(true)
	var wear := plan.surface_wear()
	var traffic := plan.surface_use()
	check(mask == plan.mask.get_data() and cells == plan.coarse and streets == plan.segments and before == plan.lots,
		"Paint changed a walker surface")
	check(traffic.get_format() == Image.FORMAT_RG8 and traffic.get_size() == wear.get_size() / 2, "Unexpected traffic atlas")
	check(wear.get_data() == plan.surface_wear().get_data(), "Cached cartways changed the wear map")
	var entrances := 0
	for lot: Dictionary in plan.lots:
		if not TownPlan.own_square(lot):
			var front := Vector2(lot.body.get_center().x, minf(plan.door_of(lot).y - 1.7, lot.body.end.y - 0.65))
			check(traffic.get_pixel(plan.pixel(front.x) >> 1, plan.pixel(front.y) >> 1).r > 0.75, "Blank yard " + lot.type)
		var targets := TownPlan.approaches(lot)
		entrances += targets.size()
		for offset: Vector2 in targets:
			var p: Vector2 = lot.at + offset
			check(plan.covered(p.x, p.y) and wear.get_pixel(plan.pixel(p.x), plan.pixel(p.y)).g > 0.55,
				"Missing approach %s level %d at %s" % [lot.type, level, offset])
		var exit: Vector2 = lot.get("exit", plan.door_of(lot))
		check(wear.get_pixel(plan.pixel(exit.x), plan.pixel(exit.y)).g > 0.55, "Missing yard exit " + lot.type)
	check(entrances == [31, 32, 33, 35, 36][level - 1], "Unexpected entrance count")
	for street: Dictionary in streets:
		if street.w >= TownPlan.STREET:
			var mid: Vector2 = street.a.lerp(street.b, 0.5)
			check(traffic.get_pixel(plan.pixel(mid.x) >> 1, plan.pixel(mid.y) >> 1).g > 0.80, "Missing main street")
		var n := maxi(1, ceili(street.a.distance_to(street.b) / TownPlan.CELL))
		for i in range(n + 1):
			var p: Vector2 = street.a.lerp(street.b, float(i) / n)
			check(wear.get_pixel(plan.pixel(p.x), plan.pixel(p.y)).r > 0.48, "Lost cartway at " + str(p))
	print("TOWN level=", level, " lots=", plan.lots.size(), " entrances=", entrances, " segments=", streets.size())

func check_gate(terrain: Terrain, level: int, occupied: Array) -> void:
	var walls := stage.walls
	walls.custom_main_gate = true
	walls.main_gate_span = 5.9 * [1.9, 2.0, 2.0, 2.1, 2.2][level - 1]
	walls.plan(plots[0], level, level, true, occupied, null, terrain.ground_height)
	var count := atlas.routes.size()
	var line := Link.points(stage, atlas, terrain)
	links += 1
	check(count == atlas.routes.size(), "Paint changed the atlas graph")
	check(line.size() >= 2, "No bridge approach from " + str(walls.main_gate))
	if line.size() < 2:
		return
	var fork: Dictionary = atlas.landmark_by_id.lf_junction_se.center
	check(Vector2(line[0].x, line[0].z).is_equal_approx(walls.gate_roads[0][1]), "Gap at gate")
	check(Vector2(line[-1].x, line[-1].z).is_equal_approx(Vector2(fork.x, fork.z)), "Gap at fork")
	var trees := PackedVector2Array()
	for tree: Dictionary in stage.data.woods:
		var p := Link.YardRule.drawn_spot(tree)
		if Rect2(10, 10, 75, 75).has_point(p) and not Link.YardRule.is_meadow(tree.id) and not walls.blocks(p.x, p.y):
			trees.append(p)
	var nearest := INF
	for i in line.size():
		var v := line[i]
		var p := Vector2(v.x, v.z)
		check(v.y > Atlas.WATER_LEVEL and is_equal_approx(v.y, terrain.ground_height(p.x, p.y)), "Trail off ground")
		if i > 0:
			check(p.distance_to(Vector2(line[i - 1].x, line[i - 1].z)) < 0.501, "Broken strip")
		for tree in trees:
			nearest = minf(nearest, p.distance_to(tree))
	check(nearest > 1.75, "Trail crossed a standing trunk at gate " + str(walls.main_gate))

func check_outer_tiles(terrain: Terrain) -> void:
	var parts := []
	for path in stage.data.cityGround:
		var model = load(path).instantiate()
		root.add_child(model)
		parts.append_array(model.find_children("*", "MeshInstance3D", true, false))
	Ground.carve(parts)
	var originals := parts.map(func(p): return p.mesh.surface_get_arrays(0))
	var task := WorkerThreadPool.add_task(terrain.read_tiles.bind(originals))
	WorkerThreadPool.wait_for_task_completion(task)
	var tested := 0
	var water := 0
	var trees := 0
	var extra := 0
	var max_gap := 0.0
	for part in parts:
		var box: AABB = part.mesh.get_aabb()
		if maxf(maxf(absf(box.position.x), absf(box.position.z)), maxf(absf(box.end.x), absf(box.end.z))) <= 140:
			continue
		tested += 1
		var source: Array = part.mesh.surface_get_arrays(0)
		var result := terrain.rebuild_tile(part.mesh).surface_get_arrays(0)
		var vertices: PackedVector3Array = result[Mesh.ARRAY_VERTEX]
		var ids: PackedInt32Array = result[Mesh.ARRAY_INDEX]
		extra += ids.size() - source[Mesh.ARRAY_INDEX].size()
		for i in source[Mesh.ARRAY_VERTEX].size():
			var v := vertices[i]
			if maxf(absf(v.x), absf(v.z)) <= 140:
				check(v.is_equal_approx(source[Mesh.ARRAY_VERTEX][i]), "Changed play-grid vertex")
		for i in range(0, ids.size(), 3):
			var v := (vertices[ids[i]] + vertices[ids[i + 1]] + vertices[ids[i + 2]]) / 3.0
			var far := maxf(absf(v.x), absf(v.z))
			var bank := Terrain.RiverShape.distance(v.x, v.z)
			if far < 235.0 and bank < 0.0:
				water += 1
				check(v.y < Atlas.WATER_LEVEL, "Exposed outer river bed " + str(v))
			if far >= 137.0 and far <= 224.0 and bank > 14.0:
				trees += 1
				max_gap = maxf(max_gap, absf(Terrain.Horizon.height(v.x, v.z) - v.y))
	check(tested == 28 and water > 0 and trees > 0, "Outer tiles missing")
	check(max_gap < 0.01, "Tree support mismatch " + str(max_gap))
	print("HORIZON tiles=", tested, " extra_triangles=", extra / 3, " river=", water, " trees=", trees, " max_gap=", max_gap)
