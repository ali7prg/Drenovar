extends SceneTree
## Use the real map gate without attaching the scene, starting a network
## session or creating any windows. It is shared by new and pending loads.
func _initialize() -> void:
	check_gate.call_deferred()

func check_gate() -> void:
	var game = load("res://main.tscn").instantiate()
	for child in [game.hud, game.action_ring, game.story_flow, game.api, game.old_api]:
		game.add_child(child)
	game.last_interaction_msec = -10000
	game.grave_replay = false
	var allowed := [game.prewarm_may_continue()]
	game.grave_replay = true
	allowed.append(game.prewarm_may_continue())
	game.grave_replay = false
	var forest = load("res://src/forest_rescue/game/forest_game.gd").new()
	game.add_child(forest)
	game.forest_game = forest
	allowed.append(game.prewarm_may_continue())
	forest.actors = load("res://src/forest_rescue/game/actor_director.gd").new()
	forest.add_child(forest.actors)
	allowed.append(game.prewarm_may_continue())
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/forest_rescue/game/grave_replay.json"))
	forest.actors.grave_score.setup(data.adventure.battle)
	for t in [0., 8.8, 22.04, 33.1, 45.]:
		forest.actors.grave_frame = forest.actors.grave_score.at(t)
		allowed.append(game.prewarm_may_continue())
	forest.actors.grave_frame.clear()
	allowed.append(game.prewarm_may_continue())
	game.dragging = true
	allowed.append(game.prewarm_may_continue())
	# Detached scenes do not receive the regular _exit_tree callback.
	game.v6_panels.dispose()
	game.free()
	if allowed != [true, false, true, true, false, false, false, false, false, true, false]:
		printerr("Unexpected map preload decisions ", allowed)
		quit(2)
		return
	print("GRAVE_PREWARM_PASS ", allowed.size(), " ", allowed)
	quit()
