extends SceneTree

## Real-time scene lifecycle and sync soak against the isolated qa-v6-1022-server.mjs.
## DRENOVAR_QA_HALL=5, adventure and conditional on. Use a new XDG_DATA_HOME.
## --headless --max-fps 30 -s qa_soak_1036.gd -- --server=http://127.0.0.1:8806
## The script checks retained memory after a cold restart of both maps each minute.

func _initialize() -> void:
	call_deferred("run")

func drain(game: Node) -> void:
	game.release_inactive_scene()
	while not game.retired_nodes.is_empty():
		game.drain_retired_scenes()
		await process_frame
	for i in 15:
		await process_frame

func run() -> void:
	if OS.get_cmdline_user_args() != PackedStringArray(["--server=http://127.0.0.1:8806"]):
		push_error("Use the isolated loopback fixture on port 8806")
		quit(2)
		return
	root.size = Vector2i(1920, 1080)
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	while game.scene_loading or not game.launch_done or game.player_id.is_empty():
		if Time.get_ticks_msec() > 90000:
			push_error("No local player")
			quit(1)
			return
		await process_frame
	if is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	game.modal_required = false
	if game.modal.visible:
		game.close_modal()
	var player: String = game.player_id
	var started := Time.get_ticks_msec()
	var count := 0
	var checks := 0
	var failed := 0
	var baseline_nodes := 0
	var baseline_memory := 0.0
	while Time.get_ticks_msec() - started < 1800000:
		await game.show_scene("world")
		for i in 8:
			game.rotate_world()
			game.zoom_scene(2.0 if i < 4 else -2.0)
			await create_timer(0.5).timeout
		if count % 4 == 0:
			await drain(game)
		await game.show_scene("city")
		for i in 4:
			game.zoom_scene(1.5 if i < 2 else -1.5)
			await create_timer(0.4).timeout
		var elapsed := Time.get_ticks_msec() - started
		checks += 1
		if game.map_name != "city" or game.player_id != player or not game.v6_panels.enabled():
			failed += 1
		if count % 4 == 0:
			await drain(game)
			# Keep the raw reading, but compare equivalent scene lifetimes.
			# The asynchronous forest swaps old vegetation and then attaches
			# landmarks and actors. Sampling midway used to count either set.
			print("RAW ",count+1," nodes=",int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))," state=",game.stage.forest_attach_state)
			var limit := Time.get_ticks_msec() + 90000
			while game.stage.forest_attach_state != "attached" or not game.retiring_forest.is_empty() or not game.retired_nodes.is_empty():
				if Time.get_ticks_msec() > limit or game.stage.forest_attach_state in ["off", "failed"]:
					push_error("Required forest did not finish loading")
					quit(1)
					return
				game.drain_retired_scenes()
				await process_frame
			for frame in 30:
				await process_frame
			checks += 1
			if game.stage.forest_attach_state != "attached" or not game.retiring_forest.is_empty() or not game.retired_nodes.is_empty() or Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)>0:
				failed += 1
			var nodes := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
			var mb := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
			if count == 8:
				baseline_memory = mb
				baseline_nodes = nodes
			if count > 8:
				checks += 1
				if nodes > baseline_nodes + 8 or mb > baseline_memory + 24.0:
					failed += 1
			print("SAMPLE ", JSON.stringify({"ms": elapsed, "cycles":count+1, "nodes":nodes, "MiB":mb,
				"objects": Performance.get_monitor(Performance.OBJECT_COUNT),
				"resources": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
				"requests": game.api.requests_total, "active": game.polls_in_flight,
				"orphans":Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), "failures": failed}))
		count += 1
		await create_timer(8.0).timeout
	print("QA_SOAK ms=", Time.get_ticks_msec()-started, " cycles=",count," checks=",checks," failures=",failed)
	game.queue_free()
	for i in 20:
		await process_frame
	quit(0 if failed == 0 else 1)
