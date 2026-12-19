extends SceneTree
## Exercise cloud loading independently of navigation. Drop the host during
## each wait, keep the tree running, then load a new copy and verify the result.

const Grade = preload("res://src/town_grade.gd")
const CityEdge = preload("res://src/fog/edge_clouds.gd")
const WorldEdge = preload("res://src/fog/world_edge.gd")
const ForestFog = preload("res://src/forest_rescue/world/forest_fog.gd")

class Host:
	extends Node3D
	static var landscape: GDScript
	var forest_world: Node3D
	var forest_last_state := {}
	var forest_attach_state := "off"
	var shadow_direction := Vector3.ZERO
	var world_heights: PackedFloat32Array
	# Observe the copied height away from the new plateau as well as at its centre.
	var data := {"lots": [{"x": 0, "z": 0, "rx": 4, "rz": 4, "y": 6.0},
		{"x": -96, "z": 0, "rx": 4, "rz": 4, "y": 6.0}]}

	static func raw_height_for_lots(x: float, z: float, lots: Array) -> float:
		return landscape.raw_height_for_lots(x, z, lots)


var failures := 0
var finished := 0


func check(ok: bool, label: String) -> void:
	print("QA_OK " if ok else "QA_FAIL ", label)
	if not ok:
		failures += 1


func start_city() -> Host:
	var host := Host.new()
	root.add_child(host)
	CityEdge.track(host)
	var bank := host.get_node("EdgeClouds") as CityEdge
	bank._grace = 0.0
	bank._process(0.0)
	return host


func start_world(host: Host) -> void:
	root.add_child(host)
	host.world_heights.resize(241 * 193)
	await WorldEdge.build(host)
	finished += 1


func _initialize() -> void:
	await process_frame
	# Landscape's city scripts refer to autoloads, which are live only after startup.
	Host.landscape = load("res://src/landscape.gd")
	var deadline := Time.get_ticks_msec() + 60000
	# Retire before the shared noise is ready, then again during the private bake.
	var city := start_city()
	# Run each shutdown case separately with --verbose. No resources may be
	# reported in use after SceneTree.finalize(), even without another frame.
	if "--quit-noise" in OS.get_cmdline_user_args():
		check(ForestFog._noise_task >= 0, "quit during shared cloud noise")
		quit(failures)
		return
	city.free()
	while not ForestFog.noise_ready() and Time.get_ticks_msec() < deadline:
		await process_frame
	city = start_city()
	var grid = city.get_node("EdgeClouds")._grid
	check(grid != null and grid.task >= 0, "city bake started")
	if "--quit-grid" in OS.get_cmdline_user_args():
		quit(failures)
		return
	city.data.lots[0].y = 100.0
	city.data.lots[1].y = 100.0
	city.free()
	while grid != null and grid.task >= 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	check(grid != null and grid.task < 0 and grid.ground(-96.0, 0.0) == 6.0, "retired city bake joined with its own lot snapshot")
	check(grid != null and is_equal_approx(grid.ground(0.0, 0.0), Grade.LEVEL), "city cloud field follows the level base")
	city = start_city()
	var bank := city.get_node("EdgeClouds") as CityEdge
	while bank.building and Time.get_ticks_msec() < deadline:
		await process_frame
	check(is_instance_valid(bank.fog) and bank.get_child_count() == 1, "reloaded city has one cloud bank")
	city.free()
	for i in 4:
		var world := Host.new()
		start_world(world)
		world.free()
	var reloaded := Host.new()
	await start_world(reloaded)
	while finished < 5 and Time.get_ticks_msec() < deadline:
		await process_frame
	check(finished == 5 and reloaded.has_node("WorldEdgeClouds"), "all five world bakes returned, new bank installed")
	reloaded.free()
	quit(failures)
