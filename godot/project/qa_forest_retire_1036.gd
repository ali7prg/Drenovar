extends SceneTree

## Use a fresh XDG_DATA_HOME and a local qa-v6-1022-server.mjs with
## DRENOVAR_QA_PORT=8808 DRENOVAR_QA_HALL=5 DRENOVAR_QA_ADVENTURE=1 DRENOVAR_QA_CONDITIONAL=1.
## godot --headless --path godot/project -s qa_forest_retire_1036.gd -- --server=http://127.0.0.1:8808

var game: Node
var checks := 0
var failures := 0
var exits := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, detail: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		push_error("QA_FOREST_RETIRE: " + detail)
	return ok

func on_city_exiting(city: Node) -> void:
	exits += 1
	check(city.forest_attach_state == "attached", "the city exited before the forest finished attaching")

func switch_during_build(single: bool, urgent: bool) -> void:
	var city: Node = game.stage
	# Exercise early setup with a cold and a cached city, then retire a
	# larger subtree while the fog is being built.
	var forest := city.get_node_or_null("ForestWorld")
	var deadline := Time.get_ticks_msec() + 90000
	while (forest == null or (urgent and forest.setup_stage != "fog")) and Time.get_ticks_msec() < deadline:
		if city.forest_attach_state in ["attached", "off", "failed"]:
			break
		await process_frame
		forest = city.get_node_or_null("ForestWorld")
	if not check(forest != null and city.forest_attach_state == "attaching" \
			and (not urgent or forest.setup_stage == "fog"), "missed the forest build"):
		return
	print("QA_FOREST_RETIRE single=", single, " urgent=", urgent, " stage=", forest.setup_stage)
	city.tree_exiting.connect(on_city_exiting.bind(city), CONNECT_ONE_SHOT)
	var exits_before := exits
	check(game.scene_cache.has("world") != single, "unexpected world cache state before switching")
	game.show_scene("world")
	while game.scene_loading and Time.get_ticks_msec() < deadline:
		await process_frame
	if not check(not game.scene_loading, "world switch timed out"):
		return
	if not single:
		# Returning to the cached world is immediate. Neither kind of drain
		# may detach the city while the forest is still adding children.
		game.release_inactive_scene()
		game.drain_retired_scenes(urgent)
		check(is_instance_valid(city) and city.forest_attach_state == "attaching" \
			and game.retiring_forest.has(city), "the pending city was not retained")
		check(not game.scene_cache.has("city"), "the retiring city was still reusable")
		var urgent_drained := true
		while not game.retiring_forest.is_empty() or not game.retired_nodes.is_empty():
			if Time.get_ticks_msec() >= deadline:
				break
			await process_frame
			if urgent:
				game.drain_retired_scenes(true)
				if not game.retired_nodes.is_empty():
					urgent_drained = false
		if urgent:
			check(urgent_drained, "urgent drain left queued nodes")
	check(game.retiring_forest.is_empty() and game.retired_nodes.is_empty(), "retirement queues did not drain")
	check(exits == exits_before + 1 and not is_instance_valid(city) and not is_instance_valid(forest),
		"old city or forest survived the switch")
	check(game.map_name == "world" and game.scene_cache.get("world") == game.stage \
		and not game.scene_cache.has("city"), "wrong active scene or stale city cache")

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--server=http://127.0.0.1:8808"]):
		push_error("Use the isolated loopback fixture on port 8808")
		quit(2)
		return
	root.size = Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	game.single_scene = true
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 90000
	while game.scene_loading or not game.launch_done or game.player_id.is_empty():
		if Time.get_ticks_msec() >= deadline:
			push_error("No local player")
			quit(1)
			return
		await process_frame
	if is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	game.modal_required = false
	if game.modal.visible:
		game.close_modal()
	check(game.loopback and game.v6_panels.enabled() and game.adventure_offered(game.state), "local V6 adventure")
	await switch_during_build(true, false)
	game.single_scene = false
	for urgent in [false, true]:
		if failures > 0:
			break
		await game.show_scene("city")
		await switch_during_build(false, urgent)
	game.queue_free()
	for i in 20:
		await process_frame
	print("QA_FOREST_RETIRE exits=", exits, " checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
