extends SceneTree
# Isolated headless QA, all credentials and player IDs are ephemeral synthetic inputs.
const OldStore = preload("res://src/session_store.gd")
const MapProfile = preload("res://src/map_profile.gd")
const Vault = preload("res://src/pc/account_vault.gd")
var game
var flow
var phase := ""
var origin := ""
var params := {}

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> bool:
	print("PAIR_QA " + ("OK " if ok else "FAIL ") + label)
	if not ok:
		quit(1)
	return ok

func until(predicate: Callable, label: String, limit := 40.0) -> bool:
	var stop := Time.get_ticks_msec() + int(limit * 1000)
	while not predicate.call() and Time.get_ticks_msec() < stop:
		await process_frame
	return check(predicate.call(), label)

func element(id: String) -> Node:
	return game.modal.find_child(id, true, false)

func active(player: String) -> bool:
	return (game.player_id == player and game.state.get("playerId") == player and game.state.has("city")
		and game.state.has("world") and not game.restoring_session and not game.restore_running
		and not game.showing_cached_state and not flow.first_launch and flow.vault.active() == game.session
		and flow.vault.stage() == "done")

func verify_town() -> bool:
	if not OS.get_cmdline_user_args().has("--established"): return true
	var buildings: Array = game.state.v6.buildings
	return check(game.player_id == params.a and buildings.size() == 16
		and buildings.all(func(b): return int(b.level) == 5), "town_level_five_intact")

func saved_pair() -> bool:
	return flow.vault.profiles().size() == 2 and not flow.vault.profile(params.key).is_empty() and str(flow.vault.data.get("pending_guest", "")).is_empty()

func switch_to(target: String, label: String) -> bool:
	if not check(saved_pair(), "both_saved_" + label): return false
	flow.show_switch()
	await process_frame
	var open = element("OpenProfile")
	if not check(open is Button and open.is_visible_in_tree() and not open.disabled, "switch_action_" + label): return false
	open.pressed.emit()
	await process_frame
	var offer = element("OfferSkip")
	if offer is Button:
		offer.pressed.emit()
	if not await until(func(): return active(target) and not game.modal.visible, "opened_" + label): return false
	if not check((game.session == params.key) == (target == params.b), "matching_device_" + label): return false
	return check(saved_pair(), "profiles_unchanged_" + label)

func enter_pair() -> bool:
	flow.show_email("login")
	await process_frame
	var action = element("EnterPair")
	if not check(element("EmailField") is LineEdit and element("RestoreChatGPT") == null and action is Button and action.is_visible_in_tree() and not action.disabled, "login_email_and_pair_without_chatgpt"): return false
	action.pressed.emit()
	await process_frame
	return check(element("PairInput") is LineEdit and element("PairAccept") is Button, "code_ui")

func submit(code: String) -> bool:
	var field = element("PairInput")
	var accept = element("PairAccept")
	if not check(field is LineEdit and accept is Button and field.is_visible_in_tree() and accept.is_visible_in_tree(), "visible_code_controls"): return false
	field.text = code
	field.text_changed.emit(code)
	await process_frame
	if not check(field.text == code and not accept.disabled, "entered_code"): return false
	accept.pressed.emit()
	return true

func verify_transfer() -> bool:
	if phase == "transfer":
		if not check(game.session == params.key and flow.vault.profiles().size() == 1 and flow.vault.migrated_from_1032, "legacy_session_migrated"): return false
	else:
		if not check(game.session == params.key and saved_pair(), "saved_profile_now_revoked"): return false
	if not await enter_pair(): return false
	if phase == "transfer":
		if not await submit("1A3Z"): return false
		await process_frame
		if not check(element("EmailStatus").visible and not flow.signing and not flow.vault.data.has("pending_pair"), "invalid_format_no_request"): return false
		if not await submit(params.expired): return false
		if not await until(func(): return not game.busy and not flow.signing and active(params.b), "expired_preserves_city"): return false
		if not check(game.session == params.key and flow.vault.profiles().size() == 1, "invalid_preserves_only_original_profile"): return false
		if element("PairInput") == null and not await enter_pair(): return false
	var code: String = params.valid.to_lower()
	var grouped := code.left(4)+" "+code.substr(4,4)+"-"+code.substr(8,4)+" "+code.right(4)
	if not await submit(grouped): return false
	if phase == "transfer":
		if not await until(func(): return not flow.signing and not game.busy and active(params.b) and element("EmailStatus") != null and element("EmailStatus").visible, "lost_reply_original_city_kept", 20.0): return false
		var waiting = Vault.new()
		waiting.load_now()
		if not check(waiting.profiles().size() == 1 and waiting.active() == params.key and OldStore.is_device(str(waiting.data.get("pending_pair",""))) and waiting.data.get("pair_digest") == params.valid.sha256_text(), "sealed_retry_key"): return false
		if not await submit(params.valid): return false
		if not await until(func(): return game.session != params.key and not flow.signing and game.modal.visible and not game.busy and game.api.threads.is_empty(), "state_failure_dialog", 18.0): return false
		await flow.refresh_profile_info(game.session)
		if not check(flow.vault.profile(game.session).get("playerId") == params.a and game.player_id.is_empty(), "failed_state_does_not_copy_previous_id"): return false
		if not check(element("SwitchAccount") is Button, "recover_profile_list"): return false
		element("SwitchAccount").pressed.emit()
		await process_frame
		if not check(game.modal_required and element("SwitchBack") is Button and element("OpenProfile") is Button, "recover_saved_profiles_only"): return false
		var no_email := element("SignInAnother") == null and element("EnterPair") == null and element("AccountSave") == null
		element("SwitchBack").pressed.emit()
		await process_frame
		if not check(game.modal_required and element("AccountSave") == null and element("NamesCard") == null and element("SwitchAccount") is Button, "back_never_shows_wrong_city"): return false
		if not check(no_email, "no_link_before_state"): return false
		var buttons = game.modal_footer.find_children("*", "Button", true, false).filter(func(b): return b.name != "SwitchAccount")
		if not check(buttons.size() == 1 and buttons[0].is_visible_in_tree() and element("SwitchAccount") is Button, "reconnect_available"): return false
		buttons[0].pressed.emit()
	if not await until(func(): return active(params.a) and not game.modal.visible, "paired_city_active", 35.0): return false
	if not verify_town(): return false
	if not check(saved_pair() and OldStore.is_device(game.session) and params.key != game.session and flow.vault.profile(game.session).get("playerId") == params.a, "new_device_not_original"): return false
	if not await switch_to(params.b, "old_city"): return false
	if not await switch_to(params.a, "paired_city"): return false
	return verify_town()

func wait_for_world() -> bool:
	game.remember_state(true)
	if not await until(func(): return game.forest_game != null and is_instance_valid(game.forest_game.hud) and game.forest_game.hud.is_inside_tree() and not game.forest_game_loading, "forest_ready"): return false
	if not check(await game.forest_game.ensure_world(60000), "world_ready"): return false
	var forest = game.stage.forest_world
	var shared_fog: GDScript = forest.fog.get_script()
	return await until(func(): return shared_fog._noise_task == -2 and not forest.fog.target_pending() and forest.fog._jobs.is_empty() and not forest.fog.revealing, "forest_idle")

func city_idle() -> bool:
	var city = game.stage
	return is_instance_valid(city) and city.map_name == "city" and city.town_plan_tasks.is_empty() \
		and is_instance_valid(city.townsfolk) and not city.townsfolk.building \
		and city.townsfolk.planned_town == city.town_rebuilds

func finish() -> void:
	if not await wait_for_world(): return
	# Make the final shutdown distinct from interrupting an in-progress route plan.
	# This is intentionally after all the switches, including the 503 recovery.
	if not await until(city_idle, "town_plan_and_walks_ready"): return
	game.notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	await create_timer(0.8).timeout
	if not await until(func(): return not flow.vault._saving and not game.busy and not game.polling_state and game.api.threads.is_empty() and game.old_api.threads.is_empty(), "no_pending_save"): return
	var saved = Vault.new()
	saved.load_now()
	if phase.begins_with("fresh"):
		if not check(saved.active() == game.session and saved.profiles().size() == 1 and saved.stage() == "done", "only_one_profile"): return
	elif not check(saved.active() == game.session and saved.profiles().size() == 2 and not saved.profile(params.key).is_empty() and saved.stage() == "done", "disk_record_has_both_profiles"): return
	game.release_inactive_scene()
	if not game.prewarm_name.is_empty():
		game.prewarm_stage.background_gate = Callable()
		await game.prewarm_finished
	game.drain_retired_scenes(true)
	if not await until(city_idle, "town_plan_settled_after_pause"): return
	var walks_ref = weakref(game.stage.townsfolk)
	var fog_ref = weakref(game.stage.forest_world.fog)
	var world_ref = weakref(game.stage.forest_world)
	var game_ref = weakref(game)
	game.queue_free()
	flow = null
	game = null
	for i in 35: await process_frame
	var sound := root.get_node_or_null("Sound")
	if sound != null: sound.queue_free()
	await create_timer(0.3).timeout
	if not check(walks_ref.get_ref() == null, "townsfolk_released"): return
	if not check(fog_ref.get_ref() == null and world_ref.get_ref() == null, "world_and_fog_released"): return
	if check(game_ref.get_ref() == null and not is_instance_valid(sound), "complete"): quit.call_deferred(0)

func run() -> void:
	var args = OS.get_cmdline_user_args()
	for arg in args:
		if arg.begins_with("--server="): origin = arg.trim_prefix("--server=")
		if arg.begins_with("--phase="): phase = arg.trim_prefix("--phase=")
	var home := OS.get_environment("HOME")
	var isolated := home.get_file().begins_with("drenovar-pair-") and OS.get_user_data_dir().begins_with(home + "/")
	var local := origin.begins_with("http://127.0.0.1:") and origin.trim_prefix("http://127.0.0.1:").is_valid_int()
	if not check(phase in ["transfer", "restart", "recover", "fresh", "fresh_restart", "fresh_stale"] and local and isolated and args.has("--hosted") and args.has("--old-server="+origin), "private_loopback"): return
	params = JSON.parse_string(OS.read_string_from_stdin().strip_edges())
	if not check(OldStore.is_device(params.key) and params.a != params.b and params.valid.length() == 16, "synthetic_inputs"): return
	if phase == "transfer":
		if not check(not FileAccess.file_exists(Vault.PATH) and not FileAccess.file_exists(OldStore.SESSION_PATH), "isolated_new_install"): return
		if not check(OldStore.save_session(params.key) == OK and OldStore.read_session() == params.key, "old_client_store"): return
		var proof := Crypto.new().generate_random_bytes(32).hex_encode()
		if not check(OldStore.save_pending_login(proof, origin, origin, Time.get_unix_time_from_system()+240.0) == OK and not OldStore.read_pending_login(origin, origin).is_empty(), "pending_old_login"): return
	elif phase == "fresh":
		if not check(not FileAccess.file_exists(Vault.PATH) and not FileAccess.file_exists(OldStore.SESSION_PATH), "no_previous_key"): return
	else:
		if not check(FileAccess.file_exists(Vault.PATH), "same_private_app_data"): return
	if phase == "fresh_stale":
		# Simulate a cached selection from before a profile change on another
		# device. The local Worker still owns the original synthetic town.
		var saved = Vault.new()
		saved.load_now()
		var device: String = saved.active()
		# The old-server loopback fixture always runs the 1035 map. This
		# pre-launch probe runs before Main.choose_map() selects its cache.
		if not check(MapProfile.configure("1036") and OldStore.read_state(device, origin).is_empty(), "no_cross_map_snapshot"): return
		if not check(MapProfile.configure("1035"), "legacy_cache_selected"): return
		var cached: Dictionary = OldStore.read_state(device, origin)
		if not check(not cached.is_empty() and cached.state.playerId == params.a, "cached_active_before_change"): return
		cached.state.playerId = params.b
		if not check(OldStore.save_state(device, cached.state, cached.offset, origin) == OK, "stale_copy_seeded"): return
	root.size = Vector2i(1366,630)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	if not await until(func(): return game.launch_done and not game.scene_loading, "launch", 110.0): return
	flow = game.account_flow
	if not check(game.pc_profile == null and flow != null and game.hosted_override and not game.loopback and game.endpoint == origin and game.OLD_SERVER == origin, "mobile_account_flow"): return
	if not check(MapProfile.legacy, "legacy_map_active"): return
	if not check(game.login_proof.is_empty(), "obsolete_browser_login_ignored"): return
	if phase.begins_with("fresh"):
		if phase == "fresh":
			var played = game.find_child("AlreadyPlayed", true, false)
			if not check(game.api.requests_total == 0 and played is Button and played.is_visible_in_tree() and not played.disabled, "fresh_start_no_api"): return
			played.pressed.emit()
			await process_frame
			var action = element("EnterPair")
			if not check(element("EmailField") is LineEdit and element("RestoreChatGPT") == null and action is Button and action.is_visible_in_tree(), "fresh_login_options"): return
			action.pressed.emit()
			await process_frame
			if not await submit(params.valid): return
		if not await until(func(): return active(params.a) and not game.modal.visible, "fresh_pair_active", 55.0): return
		if not verify_town(): return
		await finish()
		return
	var expected: String = params.a if phase == "restart" else params.b
	if not await until(func(): return active(expected) and is_instance_valid(game.v6_panels.menu_view), "restored_from_real_local_server", 50.0): return
	if phase != "restart":
		if not await verify_transfer(): return
	else:
		if not check(saved_pair() and not flow.vault.migrated_from_1032 and game.session != params.key, "paired_session_after_restart"): return
		if not verify_town(): return
		if not await switch_to(params.b, "original_after_restart"): return
	await finish()
