extends SceneTree
## Townsfolk-1035 (task #15): the townsfolk plan their walks over several frames (townsfolk.gd rebuild, sliced by
## next_slice). On the phone path the landscape lays the streets out again in the SAME TownPlan object
## (landscape.gd plan_town → town_plan.plan(): lots cleared and refilled), so a plan still being built held lot
## indices of the old layout: «Invalid access of index N» in build_timeline (townsfolk.gd, plan.lots[visit.lot]).
## Offline (main.tscn, the test towns of tests/solids_1035/city_routes.json through a stub transport):
##  · race (default): fast town changes while the people are planned — hall changes (I↔V, a dense V), trees felled,
##    the beasts' lairs moved — at 1 to 7 frames apart, 3 rounds; counts the engine errors of townsfolk.gd and
##    checks that the townsfolk finish a plan for the last town;
##  · --signature=<file>: the plan of a quiet hall-V town (people, roles, looks, cycles, walked lines) written to a
##    file, to compare the code before and after (the same walks);
##  · --out=<dir> (rendered): a still of the town square at hall V with the people walking.
##   godot --headless --path godot/project --fixed-fps 30 -s qa_townsfolk_race_1035.gd [-- --signature=<file>]

const Lang = preload("res://src/i18n/loc.gd")


class ErrorCount extends Logger:
	var errors := 0
	var townsfolk := 0
	var samples: Array = []
	var lock := Mutex.new()
	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, _error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
		lock.lock()
		errors += 1
		if file.contains("townsfolk"):
			townsfolk += 1
		if samples.size() < 10:
			samples.append("%s %s:%d %s %s" % [function, file.get_file(), line, code, rationale])
		lock.unlock()
	func _log_message(_message: String, _error: bool) -> void:
		pass


var game: Node
var logger: ErrorCount
var checks := 0
var failures: Array[String] = []
var signature_path := ""
var out := ""
var report := {}


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--signature="):
			signature_path = arg.trim_prefix("--signature=")
		elif arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	logger = ErrorCount.new()
	OS.add_logger(logger)
	call_deferred("run")


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures.append(what)
	print("QA_OK " if ok else "QA_FAIL ", what)


func frames(count: int) -> void:
	for i in count:
		await process_frame


func towns() -> Dictionary:
	var out_towns := {}
	for town: Dictionary in JSON.parse_string(FileAccess.get_file_as_string("res://tests/solids_1035/city_routes.json")):
		out_towns[town.name] = town.state
	return out_towns


func show(state: Dictionary) -> void:
	game.showing_cached_state = true
	game.accept(state.duplicate(true))


func townsfolk() -> Node:
	return game.stage.townsfolk if is_instance_valid(game.stage) else null


## Waits until the townsfolk have a finished plan for the town on screen.
func settled(seconds := 120.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await process_frame
		var tf := townsfolk()
		if tf != null and not tf.building and not tf.layout_changed() and not tf.people.is_empty():
			return true
	return false


func run() -> void:
	root.size = Vector2i(1366, 768) if not out.is_empty() else Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.get("scene_loading") or not is_instance_valid(game.get("stage")):
		await process_frame
	var all := towns()
	show(all.hall5)
	await frames(10)
	while not game.stage.attach_townsfolk():
		await process_frame
	# (a rendered frame is slow here: the plan's 50-odd frames take minutes)
	check(await settled(900.0 if not out.is_empty() else 120.0), "the townsfolk plan the hall-V town")
	var tf := townsfolk()
	report.hall5 = {"people": tf.people.size(), "build_ms": tf.last_build_usec / 1000.0, "frames": tf.last_build_frames,
		"plans_started": tf.rebuilds, "town_rebuilds": game.stage.town_rebuilds}
	print("HALL5 %s" % JSON.stringify(report.hall5))
	if not signature_path.is_empty():
		write_signature(tf)
	if not out.is_empty():
		await still()
	else:
		await race(all)
	print("TOWNSFOLK_RACE ", JSON.stringify({"checks": checks, "failures": failures, "report": report}))
	quit(0 if failures.is_empty() else 1)


func write_signature(tf: Node) -> void:
	var dump: Dictionary = tf.debug_dump()
	var people: Array = []
	for p: Dictionary in dump.people:
		var lines: Array = []
		for line: Array in p.lines:
			lines.append(line.map(func(v: Array): return [snappedf(float(v[0]), 0.001), snappedf(float(v[1]), 0.001)]))
		people.append({"key": p.key, "role": p.role, "visual": p.visual, "cycle": snappedf(float(p.cycle), 0.001), "lines": lines})
	var sig := {"people": people, "edges": dump.edges.size(), "spots": dump.spots.size(), "doors": dump.doors.size(), "places": dump.places.size()}
	var file := FileAccess.open(signature_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(sig, " ", true))
	file.close()
	report.signature = {"people": people.size(), "hash": JSON.stringify(sig, "", true).md5_text()}
	print("SIGNATURE people %d edges %d hash %s" % [people.size(), dump.edges.size(), report.signature.hash])


## Fast town changes while the people are being planned: the hall (I↔V, a dense V), trees felled, the lairs moved.
func race(all: Dictionary) -> void:
	var order := ["hall1", "hall5", "hall3", "hall5_dense", "hall2", "hall4", "hall5"]
	var e0 := logger.errors
	var t0 := logger.townsfolk
	var changes := 0
	var interrupted := 0
	var rng := RandomNumberGenerator.new()
	rng.seed = 1035
	var woods: Array = game.data.woods
	for round_i in 3:
		for gap in [1, 2, 3, 5, 7]:
			for name: String in order:
				var state: Dictionary = (all[name] as Dictionary).duplicate(true)
				# a few trees felled
				var felled: Array = state.city.progress.get("felled", [])
				for k in 3:
					felled.append(String(woods[rng.randi_range(0, woods.size() - 1)].id))
				state.city.progress.felled = felled
				# the lairs moved a little (their glades and fog follow them)
				for e: Dictionary in state.get("encounters", []):
					if e.get("map", "") == "city" and e.get("position") is Dictionary:
						var p: Dictionary = e.position
						e.position = {"x": float(p.x) + rng.randf_range(-3.0, 3.0), "z": float(p.z) + rng.randf_range(-3.0, 3.0)}
						e.home = e.position
				var tf := townsfolk()
				if tf != null and tf.building:
					interrupted += 1
				show(state)
				changes += 1
				await frames(gap)
	var race_errors := logger.townsfolk - t0
	print("RANDOM %d changes, %d while planning, townsfolk errors %d" % [changes, interrupted, race_errors])
	# targeted: the town shrinks while the people's walks are being laid (graph and places done, timelines running)
	var t1 := logger.townsfolk
	var targeted := 0
	var hit := 0
	for pair in [["hall5_dense", "hall1"], ["hall5", "hall2"], ["hall4", "hall1"], ["hall5_dense", "hall3"], ["hall5", "hall1"]]:
		for k in 3:
			show(all[pair[0]])
			var tf := townsfolk()
			var deadline := Time.get_ticks_msec() + 60000
			while Time.get_ticks_msec() < deadline and not (tf.building and tf.build_profile.has("plan") and not tf.build_profile.has("timelines")):
				await process_frame
			if not (tf.building and tf.build_profile.has("plan")):
				continue
			for i in k:
				await process_frame
			var before := logger.townsfolk
			show(all[pair[1]])
			targeted += 1
			await frames(4)
			if logger.townsfolk > before:
				hit += 1
	report.targeted = {"changes": targeted, "with_errors": hit, "townsfolk_errors": logger.townsfolk - t1}
	print("TARGETED %s" % JSON.stringify(report.targeted))
	check(targeted >= 10, "the town shrank %d times while the walks were being laid" % targeted)
	check(await settled(), "the townsfolk finish a plan for the last town after the changes")
	var tf2 := townsfolk()
	report.race = {"changes": changes, "changed_while_planning": interrupted, "random_townsfolk_errors": race_errors, "errors": logger.errors - e0,
		"townsfolk_errors": logger.townsfolk - t0, "samples": logger.samples, "rebuilds": tf2.rebuilds if tf2 != null else -1,
		"people": tf2.people.size() if tf2 != null else 0}
	print("RACE %s" % JSON.stringify(report.race))
	check(interrupted > 0, "the town changed while the people were being planned (%d of %d changes)" % [interrupted, changes])
	check(logger.townsfolk - t0 == 0, "no townsfolk.gd error: %d random changes (%d errors), %d town shrinks while the walks were laid (%d errors); all engine errors %d" % [changes, race_errors, targeted, logger.townsfolk - t1, logger.errors - e0])


func still() -> void:
	var stage: Node3D = game.stage
	var tf := townsfolk()
	var square: Rect2 = tf.plan.plaza if tf.plan != null and tf.plan.plaza.has_area() else Rect2(-9, -9, 8, 8)
	var c := square.get_center()
	stage.target = Vector3(c.x, stage.sample_city(c.x, c.y), c.y + 2.0)
	stage.zoom = 22.0
	stage.update_camera(0.0, true)
	await frames(90)
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(out)
	var path := out.path_join("hall5_square.png")
	root.get_texture().get_image().save_png(path)
	print("STILL ", path)
