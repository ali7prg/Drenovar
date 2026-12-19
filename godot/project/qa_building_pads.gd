extends SceneTree
## Build 1026: buildings stand on levelled pads. A grown settlement with buildings on the hill
## plots; for every building the ground under its footprint is measured against the height it
## stands on (the drawn tile triangles and sample_city), and stills are taken of the slopes.
##   godot --headless --path godot/project -s qa_building_pads.gd            (numbers only)
##   xvfb-run -a -s "-screen 0 2000x924x24" godot --path godot/project --rendering-driver vulkan \
##     -s qa_building_pads.gd -- --out=/abs/dir --tag=after [--raw]
## --raw switches the pads off (the 1025 ground) for a before/after pair.

const TownPlan = preload("res://src/town_plan.gd")
## Town hall V and buildings on the steepest plots inside the wall (v1-8, v1-9, v1-17, v1-1, v1-6 …).
# Match qa_city_walls and the 1035 server. v1-16 intersects the river
# and never has the dry tag. Stress the actual waterside lot v1-24.
const BASE := [
	["ECO-05", "v1-0", 5], ["ECO-01", "v1-1", 4], ["ECO-02", "v1-6", 4], ["MIL-02", "v1-3", 4],
	["ECO-04", "v1-2", 4], ["SUP-05", "v1-5", 4], ["MIL-01", "v1-8", 4], ["MIL-03", "v1-4", 4],
	["RES-01", "v1-11", 4], ["SUP-04", "v1-12", 4], ["RES-04", "v1-14", 4], ["RES-03", "v1-9", 4],
	["RES-02", "v1-30", 4], ["ALT-08", "v1-33", 4], ["ECO-03", "v1-7", 4], ["MIL-04", "v1-17", 4],
	["RES-05", "v1-10", 4], ["ALT-01", "v1-18", 4], ["SUP-01", "v1-24", 4], ["ALT-03", "v1-29", 4],
]
const SHOTS := [
	["slope_west", Vector3(-24, 0, -8), 34.0],
	["slope_north", Vector3(-8, 0, -26), 34.0],
	["town", Vector3(-8, 0, -6), 70.0],
]

var failures: PackedStringArray = []

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures.append(what)

## An earlier-model settlement (no kingdom: the legacy plot grid, 9.8 m apart).
const LEGACY := [
	["ECO-05", "plot-13", 5], ["ECO-01", "plot-7", 4], ["ECO-02", "plot-8", 4], ["MIL-02", "plot-3", 4],
	["ECO-04", "plot-9", 4], ["SUP-05", "plot-19", 4], ["MIL-01", "plot-18", 4], ["MIL-03", "plot-16", 4],
	["RES-01", "plot-22", 4], ["SUP-04", "plot-1", 4], ["RES-04", "plot-11", 4], ["RES-03", "plot-0", 4],
	["ECO-03", "plot-10", 4], ["MIL-04", "plot-29", 4],
]

func legacy_state(data: Dictionary) -> Dictionary:
	var state: Dictionary = data.demo.duplicate(true)
	var city: Dictionary = state.city
	city.erase("kingdom")
	city.buildings = []
	for entry in LEGACY:
		city.buildings.append({"id": "building-" + entry[1], "type": entry[0], "plotId": entry[1], "level": entry[2]})
	return state

func base_state(data: Dictionary) -> Dictionary:
	var state: Dictionary = data.demo.duplicate(true)
	var city: Dictionary = state.city
	city.buildings = []
	var cleared: Array = []
	for entry in BASE:
		city.buildings.append({"id": "building-" + entry[1], "type": entry[0], "plotId": entry[1], "level": entry[2]})
		cleared.append(entry[1])
	city.kingdom.clearedPlots = cleared
	return state

## Height of the drawn ground at (x, z): the tile triangle under the point (2 m buckets).
var buckets := {}
func index_tiles(stage) -> void:
	buckets.clear()
	for part: MeshInstance3D in stage.city_ground_meshes:
		var faces: PackedVector3Array = part.mesh.get_faces()
		var xf: Transform3D = part.global_transform
		for i in range(0, faces.size(), 3):
			var a: Vector3 = xf * faces[i]
			var b: Vector3 = xf * faces[i + 1]
			var c: Vector3 = xf * faces[i + 2]
			if maxf(maxf(absf(a.x), absf(a.z)), maxf(absf(c.x), absf(c.z))) > 70.0:
				continue
			var lo := Vector2i(floori(minf(a.x, minf(b.x, c.x)) / 2.0), floori(minf(a.z, minf(b.z, c.z)) / 2.0))
			var hi := Vector2i(floori(maxf(a.x, maxf(b.x, c.x)) / 2.0), floori(maxf(a.z, maxf(b.z, c.z)) / 2.0))
			for cx in range(lo.x, hi.x + 1):
				for cz in range(lo.y, hi.y + 1):
					var key := Vector2i(cx, cz)
					if not buckets.has(key):
						buckets[key] = []
					buckets[key].append([a, b, c])

func tile_height(_stage, x: float, z: float) -> float:
	for tri: Array in buckets.get(Vector2i(floori(x / 2.0), floori(z / 2.0)), []):
		var hit: Variant = Geometry3D.ray_intersects_triangle(Vector3(x, 200, z), Vector3.DOWN, tri[0], tri[1], tri[2])
		if hit != null:
			return (hit as Vector3).y
	return NAN

## Deepest the ground rises over a building's base, and the largest gap under it, over its body
## (the footprint of its level) on a 0.5 m grid.
func measure(stage, lot: Dictionary, base_y: float, tiles: bool) -> Vector2:
	var body: Rect2 = lot.body
	var buried := 0.0
	var gap := 0.0
	var x := body.position.x
	while x <= body.end.x + 0.001:
		var z := body.position.y
		while z <= body.end.y + 0.001:
			var h: float = tile_height(stage, x, z) if tiles else stage.sample_city(x, z)
			if not is_nan(h):
				buried = maxf(buried, h - base_y)
				gap = maxf(gap, base_y - h)
			z += 0.5
		x += 0.5
	return Vector2(buried, gap)

func run() -> void:
	var out := ""
	var tag := "after"
	var raw := false
	var legacy := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--tag="):
			tag = arg.trim_prefix("--tag=")
		elif arg == "--raw":
			raw = true
		elif arg == "--legacy":
			legacy = true
	root.size = Vector2i(2000, 924)
	var game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage):
		await process_frame
	var stage = game.stage
	# The drawn tiles are the raw hills before any pad (the core of the forest terrain).
	var worst := 0.0
	for part: MeshInstance3D in stage.city_ground_meshes:
		var source: Mesh = part.mesh.get_meta(stage.PAD_SOURCE_META) if part.mesh.has_meta(stage.PAD_SOURCE_META) else part.mesh
		var verts: PackedVector3Array = source.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for v in verts:
			var w: Vector3 = part.global_transform * v
			if maxf(absf(w.x), absf(w.z)) < 55.0:
				worst = maxf(worst, absf(w.y - stage.raw_city_height(w.x, w.z)))
	print("TILE_VS_FORMULA max |dy| in the core = ", snappedf(worst, 0.0001))
	game.state = legacy_state(game.data) if legacy else base_state(game.data)
	stage.present(game.state)
	if raw:
		stage.building_pads = []
		stage.pads_signature = "raw"
		stage.static_heights.clear()
		stage.apply_pads_to_ground(true)
	for i in 4:
		await process_frame
	index_tiles(stage)
	var max_buried := 0.0
	var max_gap := 0.0
	var max_sample := 0.0
	var max_shift := 0.0
	for lot: Dictionary in stage.town_plan.lots:
		var at: Vector2 = lot.at
		# the level the building stands on (its pad; the raw hill under its centre without pads)
		var y: float = stage.sample_city(at.x, at.y)
		var by_tiles := measure(stage, lot, y, true)
		var by_sample := measure(stage, lot, y, false)
		max_buried = maxf(max_buried, by_tiles.x)
		max_gap = maxf(max_gap, by_tiles.y)
		max_sample = maxf(max_sample, maxf(by_sample.x, by_sample.y))
		max_shift = maxf(max_shift, absf(y - float(stage.raw_city_height(at.x, at.y))))
		print("LOT %-14s %-7s at (%6.1f,%6.1f) y=%5.2f  buried tiles %.2f sample %.2f | gap tiles %.2f sample %.2f" % [lot.id, lot.type, at.x, at.y, y, by_tiles.x, by_sample.x, by_tiles.y, by_sample.y])
	print("MAX buried=%.2f gap=%.2f (drawn tiles), %.3f (sample_city); level vs hill at a centre %.2f" % [max_buried, max_gap, max_sample, max_shift])
	if not raw:
		# sample_city (yards, townsfolk, troops) is exactly level under every footprint; the drawn
		# tiles (a 1.46 m grid) may keep a short slope at the corner where two close buildings
		# stand on different levels (≤ 0.3 m; 1025: up to 3.7 m inside the ground, 5.7 m gaps).
		check(max_sample < 0.02, "sample_city is level under every building (max %.3f m)" % max_sample)
		check(max_buried < 0.3, "no building body is inside the drawn ground (max %.2f m)" % max_buried)
		check(max_gap < 0.3, "no building body stands over a gap (max %.2f m)" % max_gap)
	if not out.is_empty() and DisplayServer.get_name() != "headless":
		DirAccess.make_dir_recursive_absolute(out)
		for shot in SHOTS:
			stage.target = shot[1]
			stage.zoom = shot[2]
			stage.update_camera(0, true)
			stage.update_visible_batches()
			for i in 24:
				await process_frame
			await RenderingServer.frame_post_draw
			var path := "%s/%s_%s.png" % [out, tag, shot[0]]
			root.get_texture().get_image().save_png(path)
			print("CAPTURE ", path)
	await preload("res://qa_scene_shutdown.gd").release(self, game)
	print("BUILDING_PADS ", "OK" if failures.is_empty() else "FAILED " + ", ".join(failures))
	quit(0 if failures.is_empty() else 1)
