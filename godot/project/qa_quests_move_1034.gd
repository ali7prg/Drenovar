extends SceneTree
## Build 1034 QA: the quest medallion and window on the settlement screen, the welcome speed-ups, a
## claim from the screen, moving a building with the mouse (no plot list), the graphics choice
## («Авто» by default) and the exit question of the PC corner buttons. Runs the real game against
## the synthetic V6 fixture (godot/tools/qa-v6-1022-server.mjs) of a drenovar-server checkout with
## quests-1034:
##   DRENOVAR_SERVER_ROOT=<drenovar-server> node --experimental-sqlite godot/tools/qa-v6-1022-server.mjs
##   DRENOVAR_PC=1 DRENOVAR_PC_WINDOW=keep godot --path godot/project -s qa_quests_move_1034.gd -- \
##     --server=http://127.0.0.1:8799 [--lang=ru] [--shots=/abs/dir]
## Prints QA_FAIL lines and QA_1034 {"checks":…, "failures":…}; exit code 1 on a failure.

const Lang = preload("res://src/i18n/loc.gd")
const QuestBook = preload("res://src/quest_book.gd")

var game: Node
var shots_dir := ""
var language := "en"
var checks := 0
var failures: Array = []
var shot_index := 0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			shots_dir = arg.trim_prefix("--shots=")
		elif arg.begins_with("--lang="):
			language = arg.trim_prefix("--lang=")
	Lang.choose(language)
	call_deferred("run")

func frames(count: int) -> void:
	for i in count:
		await process_frame

func wait_until(condition: Callable, seconds := 8.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	return false

func check(ok: bool, what: String) -> bool:
	checks += 1
	if not ok:
		failures.append(what)
		print("QA_FAIL ", what)
	else:
		print("QA_OK ", what)
	return ok

func shot(label: String) -> void:
	if shots_dir.is_empty() or DisplayServer.get_name() == "headless":
		return
	await frames(8)
	await RenderingServer.frame_post_draw
	shot_index += 1
	DirAccess.make_dir_recursive_absolute(shots_dir)
	root.get_texture().get_image().save_png(shots_dir.path_join("%02d_%s_%s.png" % [shot_index, language, label]))

func named(node_name: String) -> Node:
	return root.find_child(node_name, true, false)

func press(button: BaseButton) -> void:
	button.emit_signal("pressed")
	await frames(2)

func board() -> Node:
	return game.story_flow.board

func steps() -> Array:
	return QuestBook.steps_of(game.state)

func step(id: String) -> Dictionary:
	for s: Dictionary in steps():
		if s.id == id:
			return s
	return {}

func run() -> void:
	root.size = Vector2i(1600, 900)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 600000
	while (game.scene_loading or not is_instance_valid(game.stage) or game.player_id.is_empty()) and Time.get_ticks_msec() < deadline:
		await process_frame
	await wait_until(func(): return game.v6_panels.enabled(), 60.0)
	await frames(30)
	if game.story_flow.intro != null and is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	await frames(5)
	game.modal_required = false
	if game.modal.visible:
		game.close_modal()
	await game.v6_panels.load_catalogue()
	game.story_flow.refresh_flag()
	await frames(10)

	# ------------------------------------------------------------ welcome speed-ups and the quest list
	var items: Dictionary = game.state.get("items", {})
	check(int(items.get("construction-4", 0)) >= 10 and int(items.get("training-1", 0)) >= 55,
		"welcome speed-ups are in the settlement (construction-4 %s, training-1 %s)" % [items.get("construction-4"), items.get("training-1")])
	var list := steps()
	check(list.size() >= 40, "the server sends the full quest path (%d quests)" % list.size())
	check(list.all(func(s): return s.has("claimable") and s.has("hall")), "every quest carries claimable and hall (quests-1034)")
	check(list.all(func(s): return not QuestBook.hint(s).is_empty()), "every quest has a hint")
	var b: Node = board()
	check(b != null and b.visible, "the quest medallion is on the settlement screen")
	check(named("QuestMedallion") != null and named("QuestWindow") != null, "medallion and window exist")
	if b.folded:
		b.toggle_fold()
	await frames(4)
	check(b.window.visible, "the quest window is open")
	check(b.rows_box.get_child_count() == 3, "three quests are shown (%d)" % b.rows_box.get_child_count())
	var first: Node = b.rows_box.get_child(0) if b.rows_box.get_child_count() > 0 else null
	# Finished quests come first; otherwise the first open one in order.
	var expected: Array = QuestBook.shown(steps(), 1)
	check(first != null and not expected.is_empty() and first.name == "Quest_" + str(expected[0].id), "the first row is the next quest (%s)" % (first.name if first != null else "-"))
	await shot("city_quests")

	# ------------------------------------------------------------ claim from the screen
	await game.command({"kind": "v6collect"})
	await frames(6)
	game.story_flow.refresh_flag()
	await frames(4)
	check(step("wood").get("claimable", false), "after the visit «wood» is claimable")
	check(b.ready_count >= 1, "the medallion counts a waiting reward (%d)" % b.ready_count)
	var claim: Node = named("Quest_wood")
	claim = claim.find_child("Claim", true, false) if claim != null else null
	check(claim != null, "the wood quest shows «Claim» on the screen")
	await shot("city_claim_ready")
	b.toggle_fold()
	await frames(4)
	await shot("city_medallion_badge")
	b.toggle_fold()
	await frames(4)
	claim = named("Quest_wood").find_child("Claim", true, false) if named("Quest_wood") != null else null
	var wood_before := int(game.state.v6.stock.wood)
	if claim != null:
		await press(claim)
		await wait_until(func(): return step("wood").get("claimed", false), 15.0)
	check(step("wood").get("claimed", false), "the claim on the screen credits the quest")
	check(int(game.state.v6.stock.wood) >= wood_before + 600, "600 wood arrived (%d → %d)" % [wood_before, int(game.state.v6.stock.wood)])
	await frames(30)
	await shot("city_after_claim")

	# ------------------------------------------------------------ the full list
	game.v6_panels.objectives()
	await wait_until(func(): return game.modal.visible, 10.0)
	await frames(10)
	check(named("Objective_hall5") != null, "the full list reaches Town Hall V")
	await shot("all_quests")
	game.close_modal()
	await frames(4)

	# ------------------------------------------------------------ moving a building with the mouse
	var farm: Dictionary = game.v6_panels.building("B09")
	var row: Dictionary = game.v6_panels.row_for("B09", int(farm.get("level", 1)))
	check(not farm.is_empty(), "the farm is there to move")
	var from_plot := str(farm.get("plot", ""))
	game.v6_panels.move_building(farm, str(row.get("environment", "")))
	await frames(10)
	var build = game.v6_panels.build
	check(build.placing.get("mode", "") == "move", "«Move» starts the placement in the city (no plot list)")
	check(not game.modal.visible, "no «Move the building» window opens")
	var plots: Array = build.placing.get("plots", [])
	check(not plots.is_empty(), "free plots glow (%d)" % plots.size())
	if not plots.is_empty():
		var target: Dictionary = plots[0]
		var screen: Vector2 = game.stage.camera.unproject_position(target.position)
		# Off every plot first: the ghost floats under the cursor.
		build.hover_city(screen + Vector2(240, 160))
		await frames(4)
		await shot("move_follow")
		build.hover_city(screen)
		await frames(4)
		check(str(build.placing.get("hover", "")) == str(target.id), "the ghost snaps to the plot under the mouse")
		check(is_instance_valid(game.stage.placement_ghost) and game.stage.placement_ghost.visible, "the ghost is drawn")
		await shot("move_snap")
		build.tap_city(screen)
		if game.pc_profile == null:
			# A touch screen: the tap puts the ghost on the plot and the floating confirm offers «Move here».
			await frames(4)
			var place = build.place
			check(str(build.placing.get("plot", "")) == str(target.id) and place.bubble.visible, "a tap on a plot opens «Move here» (touch)")
			check(not place.go.disabled and place.go.text == Lang.t("Переместить сюда"), "«Move here» is ready")
			await shot("move_touch_offer")
			place.go.emit_signal("pressed")
		await wait_until(func(): return str(game.v6_panels.building("B09").get("plot", "")) == str(target.id), 15.0)
		check(str(game.v6_panels.building("B09").get("plot", "")) == str(target.id),
			"a click on the glowing plot moves the farm (%s → %s)" % [from_plot, game.v6_panels.building("B09").get("plot", "")])
		check(not build.placing_active(), "the placement ends after the move")
		await frames(40)
		await shot("moved")
	# Esc leaves a started move.
	farm = game.v6_panels.building("B09")
	game.v6_panels.move_building(farm, str(row.get("environment", "")))
	await frames(4)
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	root.push_input(esc)
	await frames(4)
	check(not build.placing_active(), "Esc cancels the move")

	# ------------------------------------------------------------ graphics choice and exit (PC)
	if game.pc_profile != null:
		var graphics: Node = game.pc_profile.graphics
		check(graphics.choice == "auto", "a new install draws with «Auto» (%s)" % graphics.choice)
		check(graphics.level in ["balanced", "light"], "«Auto» never starts at «High» (%s)" % graphics.level)
		check(graphics.window_slow(PackedFloat32Array([16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7, 16.7])) == false, "60 fps is not slow")
		var stutter := PackedFloat32Array()
		for i in 60:
			stutter.append(16.7 if i % 6 else 70.0)
		check(graphics.window_slow(stutter), "one stall in six frames is slow")
		check(game.pc_profile.beat_divisor(165.0) == 3 and game.pc_profile.beat_divisor(144.0) == 2 and game.pc_profile.beat_divisor(60.0) == 1, "frame cap beats: 165→55, 144→72, 60→60")
		game.show_performance()
		await wait_until(func(): return named("GraphicsChoice_auto") != null, 10.0)
		check(named("GraphicsChoice_auto") != null and (named("GraphicsChoice_auto") as Button).button_pressed, "the settings show «Auto» chosen")
		await shot("graphics_choice")
		game.close_modal()
		await frames(4)
		check(named("ExitGameButton") != null and named("MinimiseButton") != null, "the corner shows minimise and exit")
		game.window_controls.ask_exit()
		await frames(6)
		check(named("ConfirmExitGame") != null and game.modal.visible, "«×» asks before leaving")
		await shot("exit_question")
		game.close_modal()

	await preload("res://qa_scene_shutdown.gd").release(self, game)
	print("QA_1034 ", JSON.stringify({"checks": checks, "failures": failures, "language": language}))
	quit(1 if not failures.is_empty() else 0)
