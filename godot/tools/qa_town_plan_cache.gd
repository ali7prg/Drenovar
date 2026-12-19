extends SceneTree
## Always use a fresh profile. Exercises real file replacement and the PC
## street planner when a move is undone before its worker reports back.
## XDG_DATA_HOME="$(mktemp -d)" godot --headless --path godot/project -s ../tools/qa_town_plan_cache.gd
const Plan = preload("res://src/town_plan.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(reason)

static func save_repeatedly(plan: Plan, key: String) -> void:
	for i in 24:
		plan.save_cached(key)

func repeated_writes(buildings: Array, dimensions: Dictionary, corners: Array) -> void:
	var plan := Plan.new()
	var key := Plan.key_for(buildings, dimensions, [], corners, [])
	plan.plan(buildings, dimensions, [], corners, [], Callable())
	var reader := Plan.new()
	check(reader.load_cached(key, buildings.size()), "initial plan missing")
	var expected := reader.segments.duplicate(true)
	var writer := WorkerThreadPool.add_task(save_repeatedly.bind(plan, key))
	# Re-read from another instance even when the worker finishes quickly.
	for i in 24:
		check(not reader.needs_layout(buildings, dimensions, [], corners, []), "concurrent cache miss")
		check(reader.load_cached(key, buildings.size()), "cache changed during publication")
		check(reader.segments == expected, "partial street layout")
	WorkerThreadPool.wait_for_task_completion(writer)
	check(reader.load_cached(key, buildings.size()), "final plan missing")
	check(not reader.load_cached("older", buildings.size()), "accepted an unrelated layout")
	check(not reader.load_cached(key, buildings.size() + 1), "accepted a different lot count")
	for invalid in ["", "{", "null", "{\"version\":\"obsolete\"}"]:
		var f := FileAccess.open(Plan.CACHE_PATH, FileAccess.WRITE)
		f.store_string(invalid)
		f.close()
		check(reader.needs_layout(buildings, dimensions, [], corners, []), "damaged cache reported ready")
		check(not reader.load_cached(key, buildings.size()), "damaged layout accepted")
	plan.save_cached(key)
	check(reader.load_cached(key, buildings.size()), "failed to recover from an interrupted write")

func drain(stage: Node) -> void:
	var deadline := Time.get_ticks_msec() + 30000
	while not stage.town_plan_tasks.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(stage.town_plan_tasks.is_empty(), "street jobs did not finish")
	check(stage.town_plan_task_key.is_empty(), "completed plan still blocks walkers")

func run() -> void:
	if FileAccess.file_exists(Plan.CACHE_PATH):
		printerr("Use a fresh isolated QA profile with no existing town plan")
		quit(2)
		return
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var dimensions: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/town_lots.json")).types
	var buildings := []
	var plots: Array = data.plots
	var corners := plots.map(func(p): return Vector2(p.x, p.z))
	for type in data.levelModels:
		if type == "SUP-03":
			continue
		var plot: Dictionary = plots[buildings.size()]
		buildings.append({"type":type, "id":plot.id, "x":plot.x, "z":plot.z, "level":5, "hall":type == "ECO-05"})
	check(buildings.size() == 26, "gate must stay separate from lots")
	repeated_writes(buildings, dimensions, corners)
	Engine.set_meta("drenovar_pc", false)
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, data.demo, "city", {})
	stage.forest_last_state = {}
	stage.walls.visible = false
	var initial := buildings.slice(0, 6, 1, true)
	stage.plan_town(initial, plots, null)
	var first_key: String = stage.geometries.town_signature
	var first_roads: Array = stage.city_streets.duplicate(true)
	var moved := initial.duplicate(true)
	moved[1].x = plots[10].x
	moved[1].z = plots[10].z
	Engine.set_meta("drenovar_pc", true)
	stage.plan_town(moved, plots, null)
	check(stage.town_plan_tasks.size() == 1, "expected PC worker")
	stage.plan_town(moved, plots, null)
	check(stage.town_plan_tasks.size() == 1, "duplicate move started a second worker")
	stage.plan_town(initial, plots, null)
	await drain(stage)
	check(stage.geometries.town_signature == first_key, "undo installed stale plot positions")
	check(stage.city_streets == first_roads, "undo installed stale roads")
	# This result may already be on disk. A cached hit must win against
	# an unrelated worker as well.
	var other := initial.duplicate(true)
	other[2].x = plots[12].x
	other[2].z = plots[12].z
	stage.plan_town(other, plots, null)
	stage.plan_town(moved, plots, null)
	await drain(stage)
	check(stage.town_plan.lots[1].at == corners[10] and stage.town_plan.lots[2].at == corners[2], "wrong last requested layout")
	# An in-flight plan must not start using another wall after a resize.
	stage.walls.visible = true
	stage.walls.radii.resize(stage.walls.SAMPLES)
	stage.walls.radii.fill(28.0)
	var snapshot: Callable = stage.threaded_ground_check()
	stage.walls.radii.fill(1.0)
	check(snapshot.call(8.0, 0.0) and not stage.threaded_ground_check().call(8.0, 0.0), "worker did not own its wall")
	stage.walls.visible = false
	stage.plan_town(buildings, plots, null)
	check(not stage.town_plan_tasks.is_empty(), "no work in flight on exit")
	stage.free()
	await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Plan.CACHE_PATH))
	print("QA_TOWN_PLAN_CACHE checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
