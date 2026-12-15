extends SceneTree
## Run via qa_early_reload.sh. Each case starts in an empty Linux network
## namespace and its own user directory, using the actual exported iOS pack.
const Lang = preload("res://src/i18n/loc.gd")
const Vault = preload("res://src/pc/account_vault.gd")
const Flags = preload("res://src/forest_rescue/world/forest_flags.gd")
const PHASES := {
	"data": "data", "bake": "terrain.bake (thread)", "impostors": "impostors",
	"fog": "fog", "landmarks": "landmarks.populate", "late": "landmarks.populate"
}
const LIMIT_MS := 90000

var failures: Array[String] = []
var requests := 0
var closed_pools := 0
var scenario := ""


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> bool:
	if not ok:
		failures.append(label)
	return ok


# Observe the native API and the legacy API, on both sides of a scene reload.
func observe(node: Node) -> void:
	if node is ApiPool:
		node.tree_exiting.connect(collect.bind(node), CONNECT_ONE_SHOT)


func collect(pool: ApiPool) -> void:
	closed_pools += 1
	requests += pool.requests_total


func reached(game, phase: String) -> bool:
	if phase == "intro":
		return not game.launch_done and not is_instance_valid(game.stage)
	if phase == "loading":
		return game.forest_game_loading and Flags.progress.has("game")
	if not is_instance_valid(game.stage):
		return false
	if phase == "attached":
		return game.launch_done and game.stage.forest_attach_state == "attached"
	var world = game.stage.get_node_or_null("ForestWorld")
	if not is_instance_valid(world) or world.setup_stage != PHASES[phase]:
		return false
	if phase == "late":
		var count: int = world.landmarks.items.size()
		return count > 0 and count < world.landmarks.placements.size()
	return true


func wait_phase(game, phase: String) -> bool:
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	while not reached(game, phase):
		if phase == "impostors" and is_instance_valid(game.stage):
			var world = game.stage.get_node_or_null("ForestWorld")
			if is_instance_valid(world) and world.setup_stage == "fog":
				return check(false, "missed impostor load before fog: " + world.impostors.shipped_note)
		if Time.get_ticks_msec() >= deadline:
			return check(false, "never reached " + phase)
		await process_frame
	print("Reached ", phase, " in ", Time.get_ticks_msec(), " ms, language ", Lang.language)
	return check(game.session.is_empty() and game.account_flow != null, "unexpected account state")


func switch_language(game) -> bool:
	var before: WeakRef = weakref(game)
	var wanted := "ru" if Lang.language == "en" else "en"
	game.v6_panels.menu_view.switch_language(wanted)
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	while before.get_ref() != null or current_scene == null:
		if Time.get_ticks_msec() >= deadline:
			return check(false, "old scene survived or new scene missing")
		await process_frame
	if not await wait_phase(current_scene, "attached"):
		return false
	return check(Lang.language == wanted, "language selection did not survive reload")


func check_assets(game) -> bool:
	var world = game.stage.forest_world
	if not check(is_instance_valid(world) and world.ready_for_frame, "forest is not ready"):
		return false
	var landmarks = world.landmarks
	print("Forest assets ", landmarks.items.size(), "/", landmarks.placements.size(),
			", missing ", landmarks.missing.size(), ", atlas ", world.impostors.source)
	var trees = world.impostors
	if check(trees.available and trees.source == "shipped" and trees._atlas != null,
			"shipped atlas unavailable: " + trees.shipped_note):
		# The integrated map draws the three owner's models in both terrain profiles.
		# Earlier iPhone packs shipped a 10 × 10 sheet with 21 legacy variants.
		var owner: bool = world.has_method("owner_material")
		var side := 1280 if owner else 3200
		check(trees._atlas.get_size() == Vector2(side, side) and trees._grid * trees.CELL_PIXELS == side,
				"unexpected impostor atlas size")
		check(trees._cells.size() == (3 if owner else 21), "unexpected impostor mesh count")
		if owner:
			for kind in ["evergreen", "oak", "leafy"]:
				check(trees.has_impostor("tree:owner_%s:v1" % kind), "missing owner tree " + kind)
		var used := {}
		for cell in trees._cells.values():
			var first: int = cell.first_cell
			check(first >= 0 and first % trees.YAWS == 0 and first + trees.YAWS <= trees._grid ** 2
					and not used.has(first), "overlapping or invalid impostor cell")
			used[first] = true
		print("Shipped atlas ", trees._atlas.get_size(), ", meshes ", used.size(), ", views ", used.size() * trees.YAWS)
	return check(not landmarks.items.is_empty() and landmarks.items.size() == landmarks.placements.size()
			and landmarks.missing.is_empty(), "incomplete landmark population")


func settle_targets(fog, bits: PackedByteArray, serial: int) -> bool:
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	while not fog._jobs.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	return check(fog._jobs.is_empty() and not fog.target_pending() and fog._applied_serial == serial
			and not process_frame.is_connected(fog._collect_targets)
			and fog.target_bits == bits and fog.sdf_grid == fog.signed_distance(bits),
			"stale fog target, incorrect distance grid or unfinished collector")


func exercise_workers(game) -> void:
	var world = game.stage.forest_world
	var town = game.stage.townsfolk
	if not check(is_instance_valid(town), "town planner missing"):
		return
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	while (world.fog.target_pending() or town.building) and Time.get_ticks_msec() < deadline:
		await process_frame
	var count: int = town.people.size()
	if not check(not town.building and count > 0 and not world.fog.target_pending(), "initial workers did not settle"):
		return
	# Intro events can legitimately set another target. Exercise the same packed
	# class in its own instance so only the five requests below own its serial.
	var initial: PackedByteArray = world.fog.target_bits.duplicate()
	var anchors: PackedByteArray = world.fog.anchor_bits.duplicate()
	if not check(initial.size() == world.fog.BYTES, "initial fog field missing"):
		return
	var fog = world.fog.get_script().new()
	world.add_child(fog)
	fog.build(Callable(world.terrain, "ground_height"), Vector3.UP)
	fog.set_target(initial, anchors, false)
	var expected := initial.duplicate()
	var serial: int = fog._target_serial
	for index in 5:
		expected[index] ^= 1 << index
		fog.set_target(expected.duplicate(), anchors, true)
	check(fog._jobs.size() == 5, "missing concurrent fog tasks")
	if not await settle_targets(fog, expected, serial + 5):
		return
	for i in 3:
		fog.set_target(expected, anchors, true)
	fog.set_target(initial, anchors, false)
	if not await settle_targets(fog, initial, serial + 9):
		return
	var generation: int = town.build_serial
	for i in 4:
		town.rebuild()
	deadline = Time.get_ticks_msec() + LIMIT_MS
	while town.building and Time.get_ticks_msec() < deadline:
		await process_frame
	check(not town.building and town.build_serial >= generation + 4 and town.people.size() == count,
			"interrupted street planning lost residents or stalled")
	# Deliberately leave both kinds of work outstanding for _exit_tree.
	for i in 3:
		fog.set_target(expected, anchors, true)
	town.rebuild()
	check(fog._jobs.size() == 3 and fog.target_pending() and town.building, "exit missed active workers")
	print("Residents ", count, ", final planner generation ", town.build_serial, ", pending fog jobs ", fog._jobs.size())


# A save can be suspended on process_frame when the scene goes away. Hold the
# final writer lock just long enough to queue a second save without relying on
# disk timing. Keep the vault alive through later frames to expose a double join.
func exercise_save_queue() -> void:
	var vault := Vault.new()
	vault.set_stage("intro")
	vault._mutex.lock()
	vault.save()
	vault.set_stage("choice")
	vault.save()
	var queued: bool = vault._saving and vault._save_again
	vault._mutex.unlock()
	check(queued, "did not queue a second vault save")
	vault.finish()
	var restored := Vault.new()
	restored.load_now()
	check(restored.stage() == "choice" and restored.active().is_empty() and restored.profiles().is_empty(),
			"lost queued vault save on close")
	for i in 10:
		await process_frame
	check(not vault._saving and not vault._save_again and vault._save_thread == null and vault._last_save_ok,
			"unsettled save queue after finish")
	print("Vault queued ", queued, ", restored stage ", restored.stage())


func report() -> void:
	check(requests == 0, "unexpected API requests")
	print(JSON.stringify({"case": scenario, "requests": requests, "pools": closed_pools, "failures": failures,
			"ios": ProjectSettings.get_setting("application/config/ios_revision", ""), "elapsed_ms": Time.get_ticks_msec()}))
	if failures.is_empty():
		print("QA_EARLY_PASS ", scenario)
	quit(0 if failures.is_empty() else 1)


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var home := OS.get_environment("HOME")
	var entry: String = ProjectSettings.get_setting_with_override("application/run/main_scene")
	if args.size() != 1 or OS.get_environment("DRENOVAR_EARLY_QA") != "1" \
			or not home.get_file().begins_with("drenovar-early-") or not OS.get_user_data_dir().begins_with(home + "/") \
			or FileAccess.file_exists(Vault.PATH) or FileAccess.file_exists(Vault.SessionStore.SESSION_PATH) \
			or not OS.has_feature("mobile_accounts") or DisplayServer.get_name() != "headless" or entry != "res://main.tscn":
		push_error("Use qa_early_reload.sh with an exported mobile game and fresh private directory")
		quit(2)
		return
	scenario = args[0]
	if scenario == "vault":
		await exercise_save_queue()
		report()
		return
	var reload_case := scenario.begins_with("reload-")
	var phase := "attached" if scenario == "workers" else scenario.get_slice("-", 1)
	if phase not in PHASES and phase not in ["intro", "loading", "attached"]:
		push_error("Unknown phase " + phase)
		quit(2)
		return
	node_added.connect(observe)
	var game = load(entry).instantiate()
	root.add_child(game)
	current_scene = game
	await process_frame
	if await wait_phase(game, phase):
		if reload_case:
			if await switch_language(game):
				check_assets(current_scene)
		elif phase == "attached" and check_assets(game) and scenario == "workers":
			await exercise_workers(game)
	var final_scene: WeakRef = weakref(current_scene) if current_scene != null else null
	if current_scene != null:
		var closing := current_scene
		current_scene = null
		closing.queue_free()
	for i in 35:
		await process_frame
	var sound := root.get_node_or_null("Sound")
	if sound != null:
		sound.queue_free()
	await create_timer(0.3).timeout
	check(final_scene != null and final_scene.get_ref() == null, "final scene not freed")
	check(closed_pools == (4 if reload_case else 2), "missing API pool observations")
	report()
