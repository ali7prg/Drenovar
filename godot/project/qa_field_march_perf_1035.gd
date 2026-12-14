extends SceneTree
## Build 1035 field march, frame cost: the city at hall III with three field armies standing outside the wall and a
## fourth walking out of the gate past them, the camera on them; median and p95 frame time over N frames.
## Works with the base client too (it sends the orders over the game's transport, not through the field layer),
## so the same scene is measured A/B. Against the synthetic V6 fixture of a server with field-march-v1:
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot/project --rendering-driver opengl3 \
##     -s qa_field_march_perf_1035.gd -- --server=http://127.0.0.1:8799 --report=/abs/perf.json [--frames=300]
## Four marches need four march slots: the hall is set to X on the fixture only while the orders go out (the
## client never sees it: polls are held), then back to III before the client reads the state. (Round 2: at hall V
## the open field — 9.5 m beyond the wall, clear of the gates — is a few metres of forest in the map's corners.)

const FieldRules = preload("res://src/field_march/field_rules.gd")

var game: Node
var report_path := ""
var count := 60
## Round 4: 30 men a block (the forest beyond the meadow leaves few clearings for a 60-man block of 4.83 m).
const UNITS := {"ENG-01": 20, "ENG-02": 10}
## The block's radius (field-block.mjs blockRadius); two blocks of it and a metre apart, with some room.
const RADIUS := 4.07
const SPACING := 10.0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
		elif arg.begins_with("--frames="):
			count = int(arg.trim_prefix("--frames="))
	call_deferred("run")


func frames(n: int) -> void:
	for i in n:
		await process_frame


func test_post(path: String, body: Variant = null) -> Dictionary:
	var client := HTTPRequest.new()
	root.add_child(client)
	client.request(game.endpoint + path, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, "" if body == null else JSON.stringify(body))
	var result: Array = await client.request_completed
	client.queue_free()
	var parsed: Variant = JSON.parse_string(result[3].get_string_from_utf8()) if not result[3].is_empty() else {}
	return parsed if parsed is Dictionary else {}


func refresh() -> void:
	while game.busy:
		await process_frame
	var response: Dictionary = await game.request("state")
	if response.has("city"):
		game.accept(response)
	await frames(2)


func order(point: Vector2, units: Dictionary) -> Dictionary:
	var result := {"kind": "fieldMarch", "point": {"x": snappedf(point.x, 0.01), "z": snappedf(point.y, 0.01)}, "map": "city", "units": units}
	var wall: Dictionary = game.march_wall()
	if not wall.is_empty():
		result.wall = wall
	return result


func run() -> void:
	root.size = Vector2i(1280, 720)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage) or game.player_id.is_empty():
		await process_frame
	var t0 := Time.get_ticks_msec()
	while not game.v6_panels.enabled() and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	await frames(20)
	if game.story_flow.intro != null and is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	game.modal_required = false
	if game.modal.visible:
		game.close_modal()
	t0 = Time.get_ticks_msec()
	while game.forest_game == null and Time.get_ticks_msec() - t0 < 20000:
		await process_frame
	var forest = game.forest_game
	if forest != null:
		t0 = Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 30000:
			var status := String(forest.client.adv.get("intro", {}).get("status", ""))
			if status in ["acknowledged", "deferred", "finished"]:
				break
			if forest.intro.presenting():
				forest.intro.on_skip()
			else:
				await forest.request_action("skip_intro", {}, "adventure_intro")
			await frames(10)
	game.close_modal()
	await test_post("/test/hall?level=3")
	await refresh()
	await frames(30)
	# Round 4: the whole known land (the forest explored, R4.2) and the server's preview of this army decide
	# (its block radius, trees, lairs, the gap to the wall, a way there for a block that never folds); the
	# blocks keep two radii and a metre apart (field.mjs FIELD_TAKEN). Three spots close together and a fourth
	# near them (the walker, it passes them): the tightest group of four among the spots the server takes.
	await test_post("/test/fog?explored=all")
	await test_post("/test/army", {"units": {"ENG-01": 120, "ENG-02": 120, "ENG-06": 60}})
	await refresh()
	var rules := FieldRules.new()
	rules.set_plan(game.march_wall(), int(game.hall_level()), game.stage.walls.center, game.building_points())
	var drawn := PackedVector2Array()
	for tree: Dictionary in game.data.get("woods", []):
		if FieldRules.RiverShape.plantable(float(tree.p[0]), float(tree.p[2])):
			drawn.append(FieldRules.drawn_at(tree))
	rules.set_trees(drawn)
	var adventure: Variant = game.state.get("adventure")
	var fog: Variant = adventure.get("fog") if adventure is Dictionary else null
	rules.set_fog(str(fog.get("visibleBase64", "")) if fog is Dictionary and fog.get("visibleBase64") != null else "")
	rules.set_lairs(game.state.get("encounters", []))
	var candidates: Array = []
	for z in range(-100, 101, 3):
		for x in range(-100, 101, 3):
			var q := Vector2(x + 0.37, z + 0.29)
			if rules.check(q, "", RADIUS).is_empty():
				candidates.append(q)
	# nearest the town first: the camera then also has the wall in view
	candidates.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.length() < b.length())
	var valid: Array = []
	var refusals := {}
	var asked := 0
	for q: Vector2 in candidates:
		if valid.size() >= 40 or asked >= 400:
			break
		if not valid.all(func(s: Vector2) -> bool: return s.distance_to(q) >= SPACING):
			continue
		asked += 1
		var preview: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview", order(q, UNITS))
		if str(preview.get("error", "")).is_empty() and not preview.is_empty():
			valid.append(q)
		else:
			var why := str(preview.get("error", "no answer"))
			refusals[why] = int(refusals.get(why, 0)) + 1
	var spots: Array = []
	var spread := INF
	for seed: Vector2 in valid:
		var near: Array = valid.filter(func(q: Vector2) -> bool: return q != seed)
		near.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_to(seed) < b.distance_to(seed))
		if near.size() < 3 or near[2].distance_to(seed) >= spread:
			continue
		spread = near[2].distance_to(seed)
		spots = [seed, near[0], near[1], near[2]]
	print("PERF spots: %d candidates, %d previews, %d taken, group of four within %.1f m; refusals %s" % [candidates.size(), asked, valid.size(), spread, refusals])
	if spots.size() < 4:
		print("PERF_FAIL not enough spots (%d)" % valid.size())
		quit(1)
		return
	candidates = valid
	# the walker's goals: spots the server takes, clear of the three standing blocks, about 45 m from it (a walk
	# that lasts the measured frames and stays near the others); fieldMove itself decides (a way there)
	var goals: Array = candidates.filter(func(q: Vector2) -> bool: return spots.all(func(s: Vector2) -> bool: return s.distance_to(q) >= SPACING))
	goals.sort_custom(func(a: Vector2, b: Vector2) -> bool: return absf(a.distance_to(spots[3]) - 45.0) < absf(b.distance_to(spots[3]) - 45.0))
	game.poll = -100000.0
	await test_post("/test/hall?level=10")
	await test_post("/test/army", {"units": {"ENG-01": 120, "ENG-02": 120, "ENG-06": 60}})
	for i in 4:
		var answer: Dictionary = await game.send_request("command", order(spots[i], UNITS), false, 10.0, "perf-1035-%d-%d" % [i, Time.get_ticks_msec()])
		if not answer.has("city"):
			print("PERF_FAIL march %d: %s" % [i, answer.get("error", answer)])
	# Ten minutes later they all stand at their spots.
	var state: Dictionary = await game.send_request("state", null, false, 10.0)
	await test_post("/test/clock?time=%d" % int(float(state.get("serverTime", 0)) + 600000.0))
	await test_post("/test/hall?level=3")
	game.poll = 0.0
	await refresh()
	var armies: Array = game.state.get("armies", []).filter(func(a): return a.get("field", false) and a.status != "returned")
	var standing := armies.filter(func(a): return a.status == "stationed").size()
	print("PERF scene: %d field armies, %d standing, hall %d" % [armies.size(), standing, int(game.hall_level())])
	var centre: Vector2 = (spots[0] + spots[1] + spots[2]) / 3.0
	game.stage.target = Vector3(centre.x, game.stage.target.y, centre.y)
	game.stage.zoom = 50.0
	game.stage.update_camera(0.0, true)
	await frames(30)
	# The fourth walks to the far spot past the others while the frames are measured.
	var walker_id := ""
	for a: Dictionary in armies:
		var p: Dictionary = a.get("fieldPoint", {})
		if Vector2(float(p.get("x", 0)), float(p.get("z", 0))).distance_to(spots[3]) < 0.1:
			walker_id = str(a.id)
	var far := Vector2.INF
	var tried := []
	for goal: Vector2 in goals.slice(0, 12):
		var move := {"kind": "fieldMove", "armyId": walker_id, "point": {"x": snappedf(goal.x, 0.01), "z": snappedf(goal.y, 0.01)}}
		var wall: Dictionary = game.march_wall()
		if not wall.is_empty():
			move.wall = wall
		var moved: Dictionary = await game.send_request("command", move, false, 10.0, "perf-1035-move-%d" % Time.get_ticks_msec())
		if moved.has("city"):
			game.accept(moved)
			far = goal
			break
		tried.append(str(moved.get("error", moved)))
	if far == Vector2.INF:
		print("PERF_FAIL move: %s" % [tried])
	else:
		print("PERF walker: %.1f m from %s to %s" % [far.distance_to(spots[3]), spots[3], far])
	var walking: int = game.state.get("armies", []).filter(func(a): return str(a.id) == walker_id and a.status == "outbound").size()
	if walking != 1:
		print("PERF_FAIL the walker does not walk (goal %s, walker %s)" % [far, walker_id])
	var times: Array = []
	# task #15 round 14: the army frame alone too (main.gd probe «armies»: every army's frame, present_armies and
	# after_armies with the field blocks' relax)
	game.probing = true
	var army_ms: Array = []
	var last := Time.get_ticks_usec()
	for i in count:
		await process_frame
		var now := Time.get_ticks_usec()
		times.append((now - last) / 1000.0)
		army_ms.append(float(game.probe_last_frame.get("armies", 0.0)))
		last = now
	times.sort()
	army_ms.sort()
	var median: float = times[times.size() / 2]
	var p95: float = times[int(times.size() * 0.95)]
	var mean := 0.0
	for t in times:
		mean += t
	mean /= times.size()
	var fm: Variant = game.get("field_march")
	var result := {"frames": count, "median_ms": snappedf(median, 0.01), "p95_ms": snappedf(p95, 0.01), "mean_ms": snappedf(mean, 0.01),
		"field_armies": armies.size(), "standing": standing - walking, "walking": walking, "field_layer": fm != null,
		"field_frame_usec": int(fm.stats.frame_usec) if fm != null else 0, "field_armies_usec": int(fm.stats.armies_usec) if fm != null else 0,
		"army_median_ms": snappedf(army_ms[army_ms.size() / 2], 0.001), "army_p95_ms": snappedf(army_ms[int(army_ms.size() * 0.95)], 0.001),
		"army_worst_ms": snappedf(army_ms[-1], 0.001)}
	print("PERF ", JSON.stringify(result))
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		file.store_string(JSON.stringify(result))
	quit(0)
