extends "qa_settlement_views.gd"
## Close during a PC forest swap, including the last unconditional frame
## breaks between anchor, fog and canopy uploads. No server is required.
var returned := 0
var checks := 0
var failures := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func refresh_trees() -> void:
	await stage.build_forest(stage.forest_last_city, stage.forest_last_exclusions, true, true, true, true)
	returned += 1

func exercise() -> void:
	root.disable_3d = true
	RenderingServer.render_loop_enabled = false
	prepare(5)
	await settle_projection()
	await settle_models()
	if options.has("retire"):
		game.single_scene = false
		await game.show_scene("world")
		await game.show_scene("city")
		check(game.stage == stage and game.scene_cache.has("world"), "warm scene pair")
		await settle_projection()
	var previous: String = world.setup_stage
	# A newer request can arrive before the first one resumes.
	refresh_trees()
	refresh_trees()
	check(world._holding_view and returned == 0, "missed the live swap")
	await settle_projection()
	check(returned == 2 and world._built_ok, "superseded swap still pending")
	check(world.setup_stage == previous, "stale build phase after a superseded swap")
	refresh_trees()
	refresh_trees()
	check(world._holding_view and returned == 2, "missed the second swap")
	if options.has("late"):
		for frame in 1000:
			if world.build_parts.has("extras_ms"):
				break
			await process_frame
		check(world.build_parts.has("extras_ms") and world._holding_view, "missed fog upload")
	print("FOREST_REBUILD frames=",world.build_parts.frames," pending=",4-returned," late=",options.has("late"))

func finish() -> void:
	# Deliberately skip settle_projection here. There may be no more
	# frames for the city after the player closes it or purges its cache.
	if options.has("retire"):
		await game.show_scene("world")
		check(game.stage != stage and world._holding_view, "missed exit to cached world")
		game.release_inactive_scene()
		check(returned == 4, "a forest swap survived the first retirement step")
		game.drain_retired_scenes(true)
		check(not is_instance_valid(stage) and not is_instance_valid(world), "city retained after purge")
	hud_layers.clear()
	await preload("../project/qa_scene_shutdown.gd").release(self, game)
	check(returned == 4, "a suspended forest swap never resumed on exit")
	print("QA_FOREST_REBUILD checks=%d failures=%d returned=%d" % [checks,failures,returned])
	quit(0 if failures == 0 else 1)
