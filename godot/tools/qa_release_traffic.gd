extends SceneTree
## Run in an isolated network namespace with an empty Godot profile.
## Exercise the actual scene reload, without contacting any account or server.
const Profile = preload("res://src/map_profile.gd")
var failures := []
var checks := 0

func verify(condition: bool, name_: String) -> void:
	checks += 1
	if not condition:
		failures.append(name_)
		push_error(name_)

func _initialize() -> void:
	call_deferred("test")

func loaded(previous: int) -> Node:
	var until := Time.get_ticks_msec() + 100000
	while current_scene == null or current_scene.get_instance_id() == previous or current_scene.scene_loading or not is_instance_valid(current_scene.stage):
		await process_frame
		if Time.get_ticks_msec() > until:
			push_error("scene reload timed out")
			quit(1)
			return null
	return current_scene

func test() -> void:
	if OS.get_environment("DRENOVAR_QA_ISOLATED") != "1":
		push_error("Use a fresh profile in a loopback-only namespace.")
		quit(2)
		return
	change_scene_to_file("res://main.tscn")
	var game = await loaded(0)
	if game == null: return
	verify(not Profile.legacy and game.api.requests_total == 0, "initial live profile is 1036")
	var before := Time.get_ticks_usec()
	game.note_game_response("", before, true, 304, HTTPRequest.RESULT_SUCCESS)
	game.note_game_response("", before - 1, false, 0, HTTPRequest.RESULT_TIMEOUT)
	verify(game.diagnostics.network_failures == 0, "late timeout cannot undo recovery")
	game.note_game_response("legacy", Time.get_ticks_usec(), false, 0, HTTPRequest.RESULT_TIMEOUT)
	verify(game.diagnostics.network_failures == 0, "website is not the game")
	game.note_game_response("", Time.get_ticks_usec(), true, 503, HTTPRequest.RESULT_SUCCESS)
	verify(game.diagnostics.network_failures == 0 and game.diagnostics.server_failures == 1, "busy server reachable")
	game.note_game_response("", Time.get_ticks_usec(), false, 0, HTTPRequest.RESULT_TIMEOUT)
	verify(game.diagnostics.network_failures == 1, "real timeout retained")
	game.note_game_response("", Time.get_ticks_usec(), true, 200, HTTPRequest.RESULT_SUCCESS)
	verify(game.diagnostics.network_failures == 0 and game.diagnostics.server_failures == 0, "connection recovered")
	var previous: int = game.get_instance_id()
	var headers := PackedStringArray(["X-Drenovar-Required-Map-Build: 1036"])
	verify(not game.follow_server_map("native/game/state", 426, headers, {"code":"CLIENT_UPDATE_REQUIRED"}), "economy error ignored")
	verify(not game.follow_server_map("auth/info", 200, headers, {"api_version":5}), "wrong API ignored")
	verify(not game.follow_server_map("auth/info", 200, headers, {"api_version":6}), "current map does not loop")
	verify(game.follow_server_map("auth/info", 200, PackedStringArray(), {"api_version":6}), "legacy discovery")
	game = await loaded(previous)
	if game == null: return
	verify(Profile.legacy and game.api.requests_total == 0, "legacy recovery")
	previous = game.get_instance_id()
	verify(game.follow_server_map("native/game/state", 426, PackedStringArray(), {"code":"CLIENT_UPDATE_REQUIRED", "required_map_build":"1036"}), "recognized map response")
	game = await loaded(previous)
	if game == null: return
	verify(not Profile.legacy and game.api.requests_total == 0, "1036 restart without account requests")
	print("RELEASE_TRAFFIC checks=%d failures=%d" % [checks, failures.size()])
	game.queue_free()
	for i in 35:
		await process_frame
	# Like the pack verifier, drain the autoload before the dummy mixer stops.
	var sound := root.get_node_or_null("Sound")
	if sound != null:
		sound.queue_free()
	await create_timer(0.25).timeout
	quit(0 if failures.is_empty() else 1)
