extends SceneTree
## A return to the city can start warming the world just before the user
## closes the game. Keep the normal loader but spend the slice on tile one.
## Also test cancellation before setup and before a city has joined its tree.
var first_slice: GDScript
var failures := 0
var checks := 0
var cancelled := 0

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", what)

func _initialize() -> void:
	call_deferred("run")

func start(stage, data: Dictionary, map: String) -> void:
	var completed: bool = await stage.setup(data, data.demo, map, {})
	if not completed:
		cancelled += 1

func exercise(data: Dictionary, map: String, tick: int) -> void:
	var stage = first_slice.new()
	var label := "%s frame %s" % [map, tick]
	var ids := {}
	for key in ["works", "works2", "town", "actors", "battle_fx", "creatures", "buildings",
			"training", "camera", "scenery", "city_ground_detail", "parade", "workers",
			"effects", "march_lines", "combat_audio"]:
		ids[key] = stage.get(key).get_instance_id()
	var before := cancelled
	var environment: WeakRef
	if tick >= 0:
		stage.background_gate = func() -> bool: return false
		stage.set_active(false)
		root.add_child(stage)
		start(stage, data, map)
		for _i in tick:
			await process_frame
		check(stage.camera.get_parent() == null, label + " camera attached too early")
		check(stage.get_child_count() == 2, label + " must stop after the first tile")
		check(stage.camera.environment != null, label + " lighting not set up")
		environment = weakref(stage.camera.environment)
	stage.free()
	for _i in 3:
		await process_frame
	for key: String in ids:
		check(not is_instance_id_valid(ids[key]), label + " retained " + key)
		# Report each instance exactly once, even on an unfixed build.
		if is_instance_id_valid(ids[key]):
			instance_from_id(ids[key]).free()
	if tick >= 0:
		check(cancelled == before + 1, label + " loader did not cancel exactly once")
		check(environment.get_ref() == null, label + " environment still owned")

func exercise_parade(data: Dictionary) -> void:
	var stage: Node3D = first_slice.new()
	stage.data = data
	root.add_child(stage)
	stage.add_child(stage.parade)
	stage.add_child(stage.camera)
	stage.camera.position = Vector3(0, 0, 12)
	stage.camera.current = true
	await process_frame
	# First ask for two different visible models at once. Panning away or
	# sending troops out on a march can remove both before the load finishes.
	stage.parade_slots.append({"id":"ENG-01", "position":Vector3(-1, 0, 0)})
	stage.parade_slots.append({"id":"ENG-02", "position":Vector3(1, 0, 0)})
	stage.present_parade()
	check(stage.model_requests.size() <= 1, "concurrent parade requests")
	stage.parade_slots.clear()
	var deadline := Time.get_ticks_msec() + 25000
	while not stage.parade_loading.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
		stage.present_parade()
	check(stage.model_requests.is_empty(), "abandoned rank not collected")
	for actor in stage.parade.get_children():
		actor.free()
	# A cached rank should no longer wait. A cold one follows once its
	# resource is ready, keeping the same slot and name across camera moves.
	for i in 6:
		stage.parade_slots.append({"id":"ENG-02" if i == 1 else "ENG-01", "position":Vector3(i - 2.5, 0, 0)})
	stage.present_parade()
	check(stage.parade.get_child_count() <= 4, "parade frame budget")
	while stage.parade.get_child_count() < 6 and Time.get_ticks_msec() < deadline:
		await process_frame
		stage.present_parade()
	for i in 6:
		var actor := stage.parade.get_node_or_null("rank%d" % i) as Node3D
		check(actor != null and actor.position == stage.parade_slots[i].position, "parade slot " + str(i))
		if actor:
			check(actor.scene_file_path == data.unitModels[stage.parade_slots[i].id].field, "parade model " + str(i))
	check(stage.model_requests.is_empty(), "completed parade requests")
	stage.camera.position.x = 200.0
	stage.present_parade()
	for actor in stage.parade.get_children():
		check(not actor.visible, "rank hidden off screen")
	stage.camera.position.x = 0.0
	stage.present_parade()
	check(stage.parade.get_child_count() == 6, "duplicate ranks on return")
	for actor in stage.parade.get_children():
		check(actor.visible, "rank returns on screen")
	stage.parade_slots.append({"id":"ENG-03","position":Vector3(0,1,0)})
	stage.present_parade()
	stage.free()
	await process_frame
	check(ResourceLoader.load_threaded_get_status(data.unitModels["ENG-03"].field)
		== ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "closed pending parade request")

func run() -> void:
	# Landscape references Sound, so load once autoloads have entered.
	var base: String = get_script().resource_path.get_base_dir()
	first_slice = load(base.path_join("fixtures/first_slice.gd"))
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	await exercise_parade(data)
	await exercise(data, "world", -1)
	for map in ["world", "city"]:
		for tick in [0, 3, 8]:
			await exercise(data, map, tick)
	print("SETTLEMENT_PRELOAD checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)
