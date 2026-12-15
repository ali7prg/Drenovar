extends SceneTree
## Run from the client checkout against desktop or mobile game data:
## gd --headless --main-pack /path/to/DRENOVAR.pck -s /absolute/path/to/qa_map_profile.gd
## Relative fixtures stay outside the game. No scene, player state or network.
const Profile = preload("res://src/map_profile.gd")
const River = preload("res://src/river/river.gd")
const Shape = preload("res://src/river/river_shape.gd")
const Water = preload("res://src/river/river_water.gd")
const Banks = preload("res://src/river/river_banks.gd")
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Trees = preload("res://src/trees/owner_trees.gd")
const Yard = preload("res://src/trees/yard_rule.gd")

# Server-side reference digests. See qa_map_profile.mjs to reproduce from both checkouts.
const REFERENCES := {
	"1035": {
		"plantable": "c4d4fcebd1687aba9e0b9ea9d6f2f8d242413bfa7315e7ebf32da21b5fa54868",
		"atlas": "0e8d22a1dd63278e45bd16e6520a4174b40ae81dbc127916bf538c4acad03f24",
		"raw": "9c8fee24d52e7bbf81a864b5d245deb12972ab8612a0fc048dbe8cf64ddc23ea",
		"drawn": "9c8fee24d52e7bbf81a864b5d245deb12972ab8612a0fc048dbe8cf64ddc23ea",
		"landing": 30,
	},
	"1036": {
		"plantable": "c62e7cda60e425aa3fc1c905c3f71f199d8768bdf1a6139ec347e12262fb4e15",
		"atlas": "54618039bbf0ce7525b95a07f9bc03b5038be07d6350c23b3970f7df7560d321",
		"raw": "5577ce92c41661c52b069ddd293ec307d2c1a76104fc738f837153df1b167b58",
		"drawn": "3b23bee8bd3eded27579d985a2eb212b708cce9faf55c6d66bcd929a3f23cbda",
		"landing": 36,
	},
}

var failures := PackedStringArray()
var landscape: GDScript

func check(ok: bool, label: String) -> void:
	if not ok:
		failures.append(label)


func digest(rows: PackedStringArray) -> String:
	rows.sort()
	return "\n".join(rows).sha256_text()


func fixed(n: float) -> String:
	return str(floori(n * 10000.0 + 0.5))


func position_row(id: String, point: Vector2) -> String:
	return id + " " + fixed(point.x) + " " + fixed(point.y)


func verify_terrain(build: String, ref: Dictionary, grid: Array) -> void:
	var heights := 0
	var water := 0
	var plantable := PackedStringArray()
	for i in grid.size():
		var row: Array = grid[i]
		var x := float(row[0])
		var z := float(row[1])
		var y := float(row[2])
		for test: float in [Shape.surface(x, z), landscape.raw_height_for_lots(x, z, []), Terrain.base_height(x, z)]:
			if not is_finite(test) or absf(test - y) > 0.00001:
				heights += 1
			if (test < Shape.WATER_LEVEL) != (y < -1.35):
				water += 1
		plantable.append(str(i) if Shape.plantable(x, z) else "-")
	check(grid.size() == 2079 and heights == 0, build + " heights " + str(heights))
	check(water == 0, build + " water " + str(water))
	check(digest(plantable) == ref.plantable, build + " dry walkable ground")
	var atlas := Atlas.new()
	check(atlas.load_from(Atlas.ATLAS_PATH), build + " atlas loaded")
	var rows := PackedStringArray()
	for t: Dictionary in atlas.raw.river.samples:
		rows.append(" ".join([fixed(t.z), fixed(t.center), fixed(t.width), fixed(t.wetWest), fixed(t.wetEast)]))
	check(rows.size() == 113 and digest(rows) == ref.atlas, build + " atlas banks")
	check(Banks.landings() == [Vector2(10, -54), Vector2(ref.landing, -54)], build + " ferry endpoints")
	var stages := Banks.landing_stages()
	check(stages.size() == 2 and stages[0].head < stages[1].head, build + " crossing remains open")
	# Exercise the actual cached water surface in both orders, including a reconnect.
	var stage := Node3D.new()
	var node := Water.build(stage)
	var verts: PackedVector3Array = node.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var zs := Water.rows()
	var count := Water.OFFSETS.size() * 2 + 1
	var bad_rows := 0
	for i in zs.size():
		var start := verts[i * count]
		var end := verts[(i + 1) * count - 1]
		if start.x >= Shape.wet_edge(zs[i], -1.0) or end.x <= Shape.wet_edge(zs[i], 1.0):
			bad_rows += 1
	check(bad_rows == 0, build + " water mesh bank coverage")
	stage.free()
	print("PROFILE ", build, " points=", grid.size(), " height_errors=", heights, " water_errors=", water,
		" atlas=", rows.size(), " mesh_rows=", zs.size(), " mesh_errors=", bad_rows)


func verify_woods(build: String, ref: Dictionary, data: Dictionary, buildings: Array) -> void:
	var original := PackedStringArray()
	var drawn := PackedStringArray()
	for tree: Dictionary in data.woods:
		original.append(position_row(tree.id, Vector2(tree.p[0], tree.p[2])))
		drawn.append(position_row(tree.id, Yard.drawn_spot(tree)))
	check(digest(original) == ref.raw, build + " original tree targets")
	check(digest(drawn) == ref.drawn, build + " drawn tree targets")
	var city := {"buildings": buildings.duplicate(true), "kingdom": {}}
	var by_level: Array = []
	for level in range(1, 6):
		city.buildings[0].level = level
		var ctx := Trees.yard_context(city, data)
		var candidates := 0
		var in_yard := 0
		for tree: Dictionary in data.woods:
			if Trees.tree_gone(tree, ctx):
				continue
			var p := Yard.drawn_spot(tree)
			if Yard.outside(ctx.plan, p) <= 0.0:
				in_yard += 1
			if int(tree.level) <= level and not Trees.felling_far(tree, city):
				candidates += 1
		check(Trees.felling_open(city, data) == (level < 3), build + " felling eligibility " + str(level))
		check(candidates > 0 if level < 3 else in_yard == 0, build + " yard " + str(level))
		by_level.append(in_yard)
	print("PROFILE ", build, " tree_targets=", drawn.size(), " yard_I_to_V=", by_level)


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	landscape = load("res://src/landscape.gd")
	var base: String = get_script().resource_path.get_base_dir()
	var old_ref: Variant = JSON.parse_string(FileAccess.get_file_as_string(base.path_join("map-1035-compat.json")))
	var ref: Variant = JSON.parse_string(FileAccess.get_file_as_string(base.path_join("../project/tests/river_1035/server_river.json")))
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	if not (old_ref is Dictionary and ref is Dictionary and data is Dictionary):
		push_error("Missing profile or game fixture")
		quit(1)
		return
	check(not Profile.legacy, "standalone default")
	check(Profile.configure("1034") and Profile.legacy, "1034 geometry")
	check(not Profile.configure("invalid") and Profile.legacy, "unknown build is rejected")
	var active_demo: Dictionary = data.demo
	var original_demo: Dictionary = data.demo.duplicate(true)
	var original_props: Array = data.cityUnderstory.duplicate(true)
	for build: String in ["1036", "1035", "1036"]:
		check(Profile.configure(build) and Profile.legacy == (build == "1035"), build + " configure")
		River.prepare_data(data)
		River.prepare_data(data)
		check(is_same(active_demo, data.demo), build + " live demo reference")
		if Profile.legacy:
			check(data.demo == original_demo and data.cityUnderstory == original_props, "restore demo and props")
		verify_terrain(build, REFERENCES[build], old_ref.ground if Profile.legacy else ref.ground)
		verify_woods(build, REFERENCES[build], data, ref.cities["1-fixture"].buildings)
	for failure in failures:
		push_error(failure)
	print("MAP_PROFILE failures=", failures.size())
	quit(0 if failures.is_empty() else 1)
