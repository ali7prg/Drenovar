extends SceneTree
## Regression tests for delayed work crossing a change of player. Run on Linux:
## XDG_DATA_HOME=$(mktemp -d) godot --headless --path godot/project -s ../tools/qa_profile_isolation.gd
## No network and no populated game data directory.

const Flow = preload("res://src/pc/account_flow.gd")
const Vault = preload("res://src/pc/account_vault.gd")
const ForestClient = preload("res://src/forest_rescue/game/adventure_client.gd")

class TextStub:
	func text(key: String) -> String:
		return key

var failed: Array[String] = []
var checks := 0
var deliveries: Array[Dictionary] = []

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failed.append(label)

func deliver(client: RefCounted) -> void:
	deliveries.append(await client._deliver())

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var private_dir := OS.get_environment("XDG_DATA_HOME")
	if not private_dir.begins_with("/tmp/") or not OS.get_user_data_dir().begins_with(private_dir + "/") or FileAccess.file_exists(Vault.PATH) or FileAccess.file_exists(Vault.SessionStore.SESSION_PATH):
		push_error("Use a fresh XDG_DATA_HOME under /tmp")
		quit(2)
		return
	var helper: String = get_script().resource_path.get_base_dir().path_join("qa_profile_host.gd")
	var game = load(helper).new()
	root.add_child(game)
	var flow := Flow.new(game)
	game.account_flow = flow
	game.add_child(flow)
	var a := Vault.new_session()
	var b := Vault.new_session()
	for key in [a,b]:
		flow.vault.remember(key, {"playerId": "A" if key == a else "B"})
	game.session = a
	game.player_id = "A"
	flow.vault.set_active(a)
	flow.email_state = {"email": "test@example.invalid", "purpose": "link", "session": a}
	flow.verify_code("012345")
	check(flow.signing, "email verification started")
	game.profile_generation += 1
	game.session = b
	game.player_id = "B"
	flow.vault.set_active(b)
	game.result = {"linked": true, "profile": {"playerId":"A","nickname":"Wrong profile"}}
	game.answer.emit()
	check(not flow.signing and flow.vault.profile(b).playerId == "B", "late verification ignored")
	check(flow.vault.profile(b).nickname == "", "wrong nickname not copied")
	flow.refresh_profile_info(b)
	flow.vault.forget_profile(b)
	game.result = {"playerId":"B"}
	game.answer.emit()
	check(flow.vault.profile(b).is_empty(), "late profile read cannot undo sign out")
	game.state = {"city": {}, "world": {}, "playerId": "A"}
	game.remember_state(true)
	check(not FileAccess.file_exists(Vault.SessionStore.STATE_PATH), "stale town not cached")
	game.player_id = ""
	flow.vault.set_active(a)
	var blocked: bool = await game.command({"kind":"v6quote","type":"unconfirmed"})
	check(not blocked and game.attempts == 0, "no command before profile state")
	game.player_id = "B"
	game.command_in_progress = true
	game.command({"kind":"v6quote","type":"first"})
	check(game.queued_commands == 1, "order queued")
	game.profile_generation += 1
	game.command_in_progress = false
	game.command_settled.emit()
	check(game.queued_commands == 0 and game.attempts == 0, "queued order cancelled")
	game.command({"kind":"v6quote","type":"second"})
	check(game.command_in_progress and game.attempts == 1, "first attempt failed")
	var forest := ForestClient.new(game, TextStub.new())
	forest.pending = {"attempts":0,"key":"test-only","body":{"action":"test"}}
	deliver(forest)
	check(forest.in_flight and game.attempts == 2, "forest retry pending")
	forest.reset_profile()
	game.profile_generation += 1
	var next_key: String = game.profile_signature("test-order")
	game.player_id = "A"
	check(game.profile_signature("test-order") != next_key, "different retry namespaces")
	await create_timer(2.0).timeout
	check(game.attempts == 2 and not game.command_in_progress and game.commands_in_flight.is_empty(), "no retry after switch")
	check(deliveries.size() == 1 and deliveries[0].get("cancelled",false) and forest.pending.is_empty(), "forest retry stopped")
	game.queue_free()
	for i in 4: await process_frame
	print(JSON.stringify({"checks":checks,"failed":failed}))
	quit(0 if failed.is_empty() else 1)
