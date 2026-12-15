extends SceneTree
## Felling-1035 (task #9; the owner, 2026-12-12/13: «рубка деревьев с ратуши 3 уже должна быть недоступна. Все, только
## до ратуши 3 уровня», «от ратуши III … в базе вообще не было деревьев»): tree felling only below Town Hall III.
##
## server (the real game against the synthetic V6 fixture of a drenovar-server checkout with felling-1035):
##   DRENOVAR_SERVER_ROOT=<server> DRENOVAR_QA_ADVENTURE=1 DRENOVAR_QA_HALL=1 node --experimental-sqlite \
##     godot/tools/qa-v6-1022-server.mjs
##   DRENOVAR_LANGUAGE=ru|en godot --headless --path godot/project --fixed-fps 30 -s qa_felling_1035.gd -- \
##     --server=http://127.0.0.1:8799 [--out=/abs/dir under xvfb + opengl3 for the stills]
##  · halls I and II: a tap on a tree opens its card with «Срубить»; the tree is felled (server job, wood), the
##    «Срубить дерево» goal is then claimable; a level-III tree's card says it is too far (no button) and the
##    server refuses it (FELLING_FAR); the grove list: west by work from hall II, north and east «clear on their own
##    at hall III»; the west grove is cleared at hall II;
##  · a felling job started at hall II and still running when the hall reaches III finishes and pays;
##  · halls III, IV and V: a tap on a tree opens no felling card (it is a tap on the ground: the field card);
##    no grove clearing; the quest's Go does not lead to a tree; every felling command (tree, three groves, a
##    building site) is refused by the server with «С ратуши III деревья больше не рубят» in the player's
##    language, nothing is predicted on the device; no tree of the forest layer stands inside the wall;
##  · --fresh (fixture started with DRENOVAR_QA_HALL=3): a settlement at hall III that never felled a tree finds the
##    «Срубить дерево» goal finished and claims its reward.
## census (offline, the test towns of tests/solids_1035 and tests/beasts_1035 at halls III, IV, V, a dense V and the
## server's 26-building town): trees inside the drawn wall per layer: the forest layer (resource trees, the owner
## plan's trees, stumps, understory), the 1021 forest (its trees, understory, ground cover), the world layer's
## landmarks — godot --headless --path godot/project -s qa_felling_1035.gd -- --census [--report=<file>]
## rebuilds (offline, task #14): repeated forest rebuilds — the lazy world layer's staged swap superseded by a felled
## tree, then trees felled fast and hall changes on the phone and the PC paths; counts the errors the engine logs and
## render batches left pointing at freed nodes — godot --headless --path godot/project -s qa_felling_1035.gd -- --rebuilds

const Lang = preload("res://src/i18n/loc.gd")
const YardRule = preload("res://src/trees/yard_rule.gd")
const MapProfile = preload("res://src/map_profile.gd")
const QuestBook = preload("res://src/quest_book.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const ForestFlags = preload("res://src/forest_rescue/world/forest_flags.gd")
const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const CLOSED := "С ратуши III деревья больше не рубят"
const FAR := "Это дерево слишком далеко от поселения"


class ErrorCount extends Logger:
	var errors := 0
	var freed := 0
	var samples: Array = []
	var lock := Mutex.new()
	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, _error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
		lock.lock()
		errors += 1
		var text := "%s %s:%d %s %s" % [function, file.get_file(), line, code, rationale]
		if text.contains("freed"):
			freed += 1
		if samples.size() < 12:
			samples.append(text)
		lock.unlock()
	func _log_message(_message: String, _error: bool) -> void:
		pass


class StubHost extends Node:
	var main: Node
	func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
		return {"error": "Сервер недоступен"}
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass


var game: Node
var fm: Node
var checks := 0
var failures: Array[String] = []
var out := ""
var mode := "server"
var fresh := false
var stills_only := false
var report_path := ""
var report := {"rows": {}}
var shot_index := 0
var logger: ErrorCount


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg == "--census":
			mode = "census"
		elif arg == "--rebuilds":
			mode = "rebuilds"
		elif arg == "--fresh":
			fresh = true
		elif arg == "--stills":
			stills_only = true
		elif arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
	logger = ErrorCount.new()
	OS.add_logger(logger)
	call_deferred("run")


func rendered() -> bool:
	return not out.is_empty() and DisplayServer.get_name() != "headless"


func frames(count: int) -> void:
	for i in count:
		await process_frame


func wait_until(condition: Callable, seconds := 10.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	return condition.call()


func check(ok: bool, what: String) -> bool:
	checks += 1
	if not ok:
		failures.append(what)
		print("QA_FAIL ", what)
	else:
		print("QA_OK ", what)
	return ok


func note(text: String) -> void:
	print("FELLING ", text)


func shot(label: String) -> void:
	if not rendered():
		return
	await frames(6)
	await RenderingServer.frame_post_draw
	shot_index += 1
	DirAccess.make_dir_recursive_absolute(out)
	root.get_texture().get_image().save_png(out.path_join("%02d_%s.png" % [shot_index, label]))
	note("still %s" % out.path_join("%02d_%s.png" % [shot_index, label]))


func run() -> void:
	match mode:
		"census":
			await run_census()
		"rebuilds":
			await run_rebuilds()
		_:
			await run_server()
	note("checks %d, failures %d, language %s" % [checks, failures.size(), Lang.language])
	for f in failures:
		note("  FAIL " + f)
	report.checks = checks
	report.failures = failures
	report.language = Lang.language
	print("FELLING_QA ", JSON.stringify(report))
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		file.store_string(JSON.stringify(report, " "))
	quit(0 if failures.is_empty() else 1)


# ================================================================================================ server

func test_post(path: String) -> Dictionary:
	var client := HTTPRequest.new()
	root.add_child(client)
	client.request(game.endpoint + path, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, "{}")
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
	await frames(3)


## Moves the fixture's clock past every job (forest jobs last 5 s) and reads the state.
func pass_time(ms := 6000) -> void:
	await test_post("/test/clock?time=%d" % (int(float(game.state.get("serverTime", 0.0))) + ms))
	await refresh()


func set_hall(level: int) -> void:
	await test_post("/test/hall?level=%d" % level)
	await refresh()
	await wait_until(func(): return game.hall_level() == level, 20.0)
	await frames(30)
	var stage: Node3D = game.stage
	if stage.forest_world != null:
		await wait_until(func(): return stage.forest_world._built_ok, 60.0)
	await frames(10)
	# the forest's «opened» scene at hall III takes every tap while it plays (forest_game.pick)
	await skip_intros()


func quest(id: String) -> Dictionary:
	for row: Dictionary in game.state.get("v6", {}).get("starter", []):
		if String(row.get("id", "")) == id:
			return row
	return {}


func stock(resource: String) -> int:
	return int(game.state.get("v6", {}).get("stock", {}).get(resource, 0))


func felled() -> Array:
	return game.state.city.get("progress", {}).get("felled", [])


func job() -> Variant:
	return game.state.city.get("progress", {}).get("job")


func skip_intros() -> void:
	if game.story_flow.intro != null and is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	game.modal_required = false
	await wait_until(func(): return game.forest_game != null, 20.0)
	var forest = game.forest_game
	if forest != null:
		var deadline := Time.get_ticks_msec() + 30000
		while Time.get_ticks_msec() < deadline:
			var status := String(forest.client.adv.get("intro", {}).get("status", ""))
			if status in ["acknowledged", "deferred", "finished"] or (status.is_empty() and not forest.intro.presenting()):
				break
			if forest.intro.presenting():
				forest.intro.on_skip()
			else:
				await forest.request_action("skip_intro", {}, "adventure_intro")
			await frames(10)
			while forest.acting or forest.client.in_flight:
				await process_frame
	game.close_modal()
	await frames(10)


func run_server() -> void:
	root.size = Vector2i(1366, 768) if rendered() else Vector2i(1600, 900)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 600000
	while (game.scene_loading or not is_instance_valid(game.stage) or game.player_id.is_empty()) and Time.get_ticks_msec() < deadline:
		await process_frame
	await wait_until(func(): return game.v6_panels.enabled(), 60.0)
	fm = game.field_march
	await frames(20)
	await skip_intros()
	await test_post("/test/fog?explored=all")
	await refresh()
	var stage: Node3D = game.stage
	if stage.forest_world == null and game.forest_game != null:
		await game.forest_game.ensure_world(600000)
	await frames(20)
	var start := int(game.hall_level())
	note("start: hall %d, language %s" % [start, Lang.language])
	if stills_only:
		await stills()
	elif fresh:
		check(start >= 3, "--fresh starts at hall III or above (DRENOVAR_QA_HALL=3), got %d" % start)
		await fresh_hall()
		for h in [maxi(start, 3), 4, 5]:
			if h > start or h == start:
				await closed_hall(h)
	else:
		check(start == 1, "the fixture starts at hall I (DRENOVAR_QA_HALL=1), got %d" % start)
		await hall_one()
		await set_hall(2)
		await hall_two()
		await crossing()
		for h in [3, 4, 5]:
			await closed_hall(h)


## Standing trees the city offers, filtered, nearest to the town hall first.
func candidates(filter: Callable) -> Array:
	var stage: Node3D = game.stage
	var gone := {}
	for id in felled():
		gone[id] = true
	var out_list: Array = []
	for tree: Dictionary in stage.selectable_trees:
		if gone.has(tree.id) or not filter.call(tree):
			continue
		out_list.append(tree)
	var hall_at := Vector2(-5, -5)
	out_list.sort_custom(func(a, b): return Vector2(float(a.p[0]), float(a.p[2])).distance_to(hall_at) < Vector2(float(b.p[0]), float(b.p[2])).distance_to(hall_at))
	return out_list


## Puts the tree in the middle of the screen and taps its trunk the way a finger does. Returns the screen spot.
func tap_tree(tree: Dictionary, zoom := 30.0) -> Vector2:
	var stage: Node3D = game.stage
	game.close_modal()
	fm.close_card()
	var base: Vector3 = stage.array_point(tree.p)
	game.fling_velocity = Vector2.ZERO
	game.followed_army = ""
	stage.target = Vector3(base.x, base.y, base.z)
	stage.zoom = zoom
	stage.update_camera(0.0, true)
	await frames(4)
	var at: Vector2 = stage.camera.unproject_position(base + Vector3.UP * 7.0 * float(tree.get("scale", 1.0)) * 0.45)
	var touch := InputEventScreenTouch.new()
	touch.position = at
	touch.pressed = true
	root.push_input(touch, true)
	var release := InputEventScreenTouch.new()
	release.position = at
	release.pressed = false
	root.push_input(release, true)
	await frames(4)
	return at


func modal_button(text: String) -> Button:
	for node in game.modal_body.find_children("*", "Button", true, false):
		if (node as Button).text == text and (node as Button).is_visible_in_tree():
			return node
	return null


func modal_has_text(text: String) -> bool:
	for node in game.modal_body.find_children("*", "Label", true, false):
		if (node as Label).text == text:
			return true
	return false


## Felling card of this tree on screen: the modal titled with the tree's name.
func tree_card(tree: Dictionary) -> bool:
	return game.modal.visible and String(game.modal_title.text) in [String(tree.name), Lang.t(String(tree.name))]


func hall_one() -> void:
	check(not quest("tree").is_empty() and not bool(quest("tree").get("ready", true)), "hall I: «Срубить дерево» is open (%s)" % str(quest("tree")))
	check(YardRule.felling_open(game.state.city, game.data), "hall I: felling is open on the device")
	var near := candidates(func(t): return int(t.get("level", 1)) == 1)
	check(not near.is_empty(), "hall I: level-I trees offered (%d)" % near.size())
	var done := false
	for tree: Dictionary in near.slice(0, 6):
		await tap_tree(tree)
		if not tree_card(tree):
			continue
		var fell := modal_button(Lang.t("Срубить"))
		check(fell != null and not fell.disabled, "hall I: the card of %s has «%s»" % [tree.id, Lang.t("Срубить")])
		if fell == null:
			break
		var wood := stock("wood")
		fell.pressed.emit()
		await wait_until(func(): return not game.busy, 10.0)
		await refresh()
		check(job() is Dictionary and String(job().get("target", "")) == String(tree.id), "hall I: the server runs the felling job on %s" % tree.id)
		await pass_time()
		check(String(tree.id) in felled(), "hall I: %s is felled" % tree.id)
		check(stock("wood") >= wood + int(tree.get("wood", 50)), "hall I: the wood came in (%d → %d)" % [wood, stock("wood")])
		check(bool(quest("tree").get("claimable", false)), "hall I: «Срубить дерево» is claimable after the felling")
		var coins := stock("coins")
		wood = stock("wood")
		await game.command({"kind": "starter71", "objectiveId": "tree"})
		await refresh()
		check(bool(quest("tree").get("claimed", false)) and stock("wood") >= wood + 500 and stock("coins") >= coins + 200,
			"hall I: the goal's reward (+500 wood, +200 coins: %d → %d, %d → %d)" % [wood, stock("wood"), coins, stock("coins")])
		report.rows["hall1_felled"] = tree.id
		done = true
		break
	check(done, "hall I: a level-I tree was tapped, felled and paid")
	# a level-III tree in a kingdom city: its card says it is too far, no button; the server refuses it
	var far := candidates(func(t): return int(t.get("level", 1)) >= 3)
	var far_card := false
	for tree: Dictionary in far.slice(0, 6):
		await tap_tree(tree)
		if tree_card(tree):
			far_card = true
			check(modal_has_text(Lang.t(FAR + ".")) and modal_button(Lang.t("Срубить")) == null, "hall I: a level-III tree's card: «%s», no «%s»" % [Lang.t(FAR + "."), Lang.t("Срубить")])
			break
	check(far_card, "hall I: a level-III tree's card opened")
	if not far.is_empty():
		var answer: Dictionary = await game.request("command", {"kind": "resource", "action": "tree", "id": far[0].id}, "felling-far-" + str(randi()))
		check(String(answer.get("error", "")) == Lang.t(FAR), "hall I: the server refuses a level-III tree: «%s»" % answer.get("error", ""))
	game.close_modal()
	# the groves: west by work from hall II; north and east clear on their own at hall III
	game.show_clearings()
	await frames(2)
	var lines := []
	for node in game.modal_body.find_children("*", "", true, false):
		if node is Button or node is Label:
			lines.append(String(node.text))
	report.rows["hall1_groves"] = lines
	check(lines.any(func(t): return t.contains(Lang.t("Северная роща")) and t.contains(Lang.t(" · расчистится сама с ратуши III"))), "hall I: the north grove «%s»" % Lang.t(" · расчистится сама с ратуши III"))
	check(lines.any(func(t): return t.contains(Lang.t("Восточная роща")) and t.contains(Lang.t(" · расчистится сама с ратуши III"))), "hall I: the east grove clears on its own at hall III")
	game.close_modal()
	for g in ["north", "east"]:
		var answer: Dictionary = await game.request("command", {"kind": "resource", "action": "area", "id": g}, "felling-grove-%s-%d" % [g, randi()])
		check(String(answer.get("error", "")) == Lang.t("Эта роща расчистится сама с ратуши III"), "hall I: the server: %s grove «%s»" % [g, answer.get("error", "")])


func hall_two() -> void:
	check(YardRule.felling_open(game.state.city, game.data), "hall II: felling is open on the device")
	# the still: a tree tapped at hall II (its felling card)
	var near := candidates(func(t): return int(t.get("level", 1)) <= 2)
	for tree: Dictionary in near.slice(0, 8):
		await tap_tree(tree, 34.0)
		if tree_card(tree):
			check(modal_button(Lang.t("Срубить")) != null, "hall II: %s's card has «%s»" % [tree.id, Lang.t("Срубить")])
			await shot("hall2_tree_tap")
			report.rows["hall2_card"] = tree.id
			break
	game.close_modal()
	# the west grove by work at hall II
	var west: Dictionary = {}
	for grove: Dictionary in game.data.clearings:
		if grove.id == "west":
			west = grove
	game.show_clearings()
	await frames(2)
	var open := modal_button(Lang.t("%s · уровень %d") % [west.name, 2])
	if open == null:
		check(String(west.id) in game.state.city.progress.get("cleared", []) or OwnerTrees.clearing_empty(west, game.state.city, game.data), "hall II: the west grove is listed (or already clear)")
		return
	open.pressed.emit()
	await frames(2)
	var start := modal_button(Lang.t("Начать расчистку"))
	check(start != null and not start.disabled, "hall II: «%s» for the west grove" % Lang.t("Начать расчистку"))
	if start == null:
		return
	start.pressed.emit()
	await wait_until(func(): return not game.busy, 10.0)
	await refresh()
	check(job() is Dictionary and String(job().get("kind", "")) == "area", "hall II: the west grove's clearing runs")
	await pass_time()
	check("west" in game.state.city.progress.get("cleared", []), "hall II: the west grove is cleared")


## A felling job started at hall II and still running when the hall reaches III finishes and pays.
func crossing() -> void:
	var near := candidates(func(t): return int(t.get("level", 1)) <= 2)
	var tree: Dictionary = {}
	for t: Dictionary in near.slice(0, 8):
		await tap_tree(t)
		if tree_card(t) and modal_button(Lang.t("Срубить")) != null:
			tree = t
			break
	check(not tree.is_empty(), "crossing: a tree to fell at hall II")
	if tree.is_empty():
		return
	# Time spent drawing the city must not settle this five-second job ahead
	# of the upgrade. Step the fixture to the two actual event boundaries.
	var freeze := await test_post("/test/clock?hold=1")
	check(freeze.get("held") == true, "crossing: controlled fixture clock")
	var wood := stock("wood")
	modal_button(Lang.t("Срубить")).pressed.emit()
	await wait_until(func(): return not game.busy, 10.0)
	await refresh()
	check(job() is Dictionary and String(job().target) == String(tree.id), "crossing: the job runs on %s" % tree.id)
	var due := int(job().endsAt) if job() is Dictionary else 0
	check(due - int(freeze.now) == 5000, "crossing: exact five-second job")
	await test_post("/test/clock?time=%d" % (due - 1))
	await test_post("/test/hall?level=3")
	await refresh()
	check(game.hall_level() == 3 and job() is Dictionary, "crossing: hall III with the job still running")
	await test_post("/test/clock?time=%d" % due)
	await refresh()
	await test_post("/test/clock?hold=0")
	check(job() == null and String(tree.id) in felled(), "crossing: the job finished at hall III, %s felled" % tree.id)
	check(stock("wood") >= wood + int(tree.get("wood", 50)), "crossing: and paid (%d → %d)" % [wood, stock("wood")])
	await set_hall(3)


func closed_hall(level: int) -> void:
	if game.hall_level() != level:
		await set_hall(level)
	var city: Dictionary = game.state.city
	check(not YardRule.felling_open(city, game.data), "hall %d: felling is closed on the device" % level)
	var stage: Node3D = game.stage
	var walls = stage.walls
	# taps on trees: no felling card; a tap on a tree is a tap on the ground (the field card, with its reason)
	# one tree per 45° round the town (the nearest outside the wall in each), away from the adventure's home (its squad
	# and horse take a tap there) and from the beasts' markers
	var avoid: Array = []
	if stage.forest_world != null:
		var home: Vector3 = stage.forest_world.poi_position("lf_home_reception")
		if home != Vector3.INF:
			avoid.append(Vector2(home.x, home.z))
	for marker: Dictionary in stage.creature_markers + stage.army_markers:
		avoid.append(Vector2(marker.position.x, marker.position.z))
	var sectors := {}
	for tree: Dictionary in candidates(func(t): return not walls.inside(float(t.p[0]), float(t.p[2]), -2.0)):
		var q := Vector2(float(tree.p[0]), float(tree.p[2]))
		if avoid.any(func(a): return (a as Vector2).distance_to(q) < 18.0):
			continue
		var sector := int(floor((atan2(q.y - walls.center.y, q.x - walls.center.x) + PI) / (PI / 4.0))) % 8
		if not sectors.has(sector):
			sectors[sector] = tree
	var standing: Array = sectors.values()
	var tapped := 0
	var cards := 0
	var field := 0
	var reasons := {}
	for tree: Dictionary in standing.slice(0, 8):
		var at := await tap_tree(tree)
		tapped += 1
		if game.modal.visible and (modal_button(Lang.t("Срубить")) != null or tree_card(tree)):
			cards += 1
		if not fm.card.is_empty():
			field += 1
			var why := String(fm.card.get("reason", ""))
			reasons[why] = int(reasons.get(why, 0)) + 1
		elif not fm.enabled():
			# Old servers do not offer field orders. There is no bound
			# field-march camera to raycast in the diagnostic below.
			reasons["field unavailable"] = int(reasons.get("field unavailable", 0)) + 1
		else:
			var ground: Vector3 = fm.ground_at(at)
			var why := "no card: modal %s «%s», field march on %s, field tap %s at (%.1f, %.1f)" % [game.modal.visible, game.modal_title.text,
				fm.enabled(), fm.rules.field_tap(Vector2(ground.x, ground.z)), ground.x, ground.z]
			reasons[why] = int(reasons.get(why, 0)) + 1
		if level == 3 and tapped == 1:
			await shot("hall3_tree_tap")
	check(tapped > 0 and cards == 0, "hall %d: %d trees tapped, %d felling cards" % [level, tapped, cards])
	if MapProfile.legacy:
		check(not fm.enabled() and field == 0 and int(reasons.get("field unavailable", 0)) == tapped,
			"hall %d: no unsupported parking on the original map" % level)
	note("hall %d: %d tree taps: %d field cards %s" % [level, tapped, field, str(reasons)])
	report.rows["hall%d_taps" % level] = {"tapped": tapped, "felling_cards": cards, "field_cards": field, "reasons": reasons}
	game.close_modal()
	fm.close_card()
	# no grove clearing; the quest's Go leads to no tree
	game.show_clearings()
	await frames(2)
	check(not game.modal.visible, "hall %d: no grove clearing window" % level)
	QuestBook.go(game, {"id": "tree", "go": "tree", "kind": "felled"})
	await frames(1)
	check(String(game.message.text) == Lang.t(CLOSED + "."), "hall %d: the quest's Go: «%s»" % [level, game.message.text])
	game.story_flow.go_to({"go": "tree", "kind": "felled"})
	await frames(1)
	check(String(game.message.text) == Lang.t(CLOSED + "."), "hall %d: the journal's Go: «%s»" % [level, game.message.text])
	# the server refuses every felling command, in the player's language; the device keeps nothing predicted
	var any_tree := ""
	var far_tree := ""
	for tree: Dictionary in game.data.woods:
		if any_tree.is_empty() and int(tree.level) == 1:
			any_tree = tree.id
		if far_tree.is_empty() and int(tree.level) == 3 and not String(tree.id) in felled():
			far_tree = tree.id
	var site: String = String(felled()[0]) if not felled().is_empty() else any_tree
	var bodies := [{"action": "tree", "id": any_tree}, {"action": "tree", "id": far_tree}, {"action": "area", "id": "west"},
		{"action": "area", "id": "north"}, {"action": "area", "id": "east"}, {"action": "site", "id": site}]
	var refused := 0
	for body: Dictionary in bodies:
		var order := {"kind": "resource", "action": body.action, "id": body.id}
		var ok: bool = await game.command(order)
		await frames(2)
		var shown := String(game.message.text)
		if not ok and shown.contains(Lang.t(CLOSED)) and game.pending_works.is_empty():
			refused += 1
		else:
			note("hall %d: %s %s → ok %s, «%s», predicted %d" % [level, body.action, body.id, ok, shown, game.pending_works.size()])
	check(refused == bodies.size(), "hall %d: the server refused %d of %d felling commands with «%s»" % [level, refused, bodies.size(), Lang.t(CLOSED)])
	check(job() == null, "hall %d: no felling job" % level)
	# no tree of the forest layer inside the wall
	var inside := 0
	var world = stage.forest_world
	if world != null and walls.visible:
		for cell in world.canopy.cell_buffers:
			var buffers: Dictionary = world.canopy.cell_buffers[cell]
			for mesh_index in buffers:
				if int(world.canopy.meshes[mesh_index].kind) != 0:
					continue
				var buffer: PackedFloat32Array = buffers[mesh_index]
				for n in buffer.size() / 16:
					if walls.inside(buffer[n * 16 + 3], buffer[n * 16 + 11], 0.0):
						inside += 1
	check(world != null and inside == 0, "hall %d: trees of the forest layer inside the wall: %d" % [level, inside])
	report.rows["hall%d_inside" % level] = inside


## A settlement at hall III or above that never felled a tree: the goal is finished, its reward is claimed.
func fresh_hall() -> void:
	var row := quest("tree")
	check(felled().is_empty(), "fresh: no tree felled (%d)" % felled().size())
	check(bool(row.get("ready", false)) and bool(row.get("claimable", false)), "fresh: «Срубить дерево» is finished from hall III (%s)" % str(row))
	var wood := stock("wood")
	var coins := stock("coins")
	await game.command({"kind": "starter71", "objectiveId": "tree"})
	await refresh()
	check(bool(quest("tree").get("claimed", false)) and stock("wood") >= wood + 500 and stock("coins") >= coins + 200,
		"fresh: claimed (+500 wood, +200 coins: %d → %d, %d → %d)" % [wood, stock("wood"), coins, stock("coins")])


# ================================================================================================ census

func run_census() -> void:
	root.size = Vector2i(1366, 630)
	await process_frame
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var towns: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/solids_1035/city_routes.json"))
	towns.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://tests/beasts_1035/extra_towns.json")))
	report.census = {}
	for town: Dictionary in towns:
		var hall := 0
		for b: Dictionary in town.state.city.buildings:
			if b.type == "ECO-05":
				hall = int(b.level)
		if hall < 3:
			continue
		var row := {"hall": hall, "buildings": town.state.city.buildings.size()}
		# the forest layer (the world layer's city forest: resource trees, the owner plan, stumps, understory)
		ForestFlags.set_override(1)
		ForestFlags.set_eager(1)
		var stage: Node3D = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, (town.state as Dictionary).duplicate(true), "city", {})
		var world = stage.forest_world
		if world != null:
			await wait_until(func(): return world._built_ok, 120.0)
		var walls = stage.walls
		var resource := {}
		for tree: Dictionary in stage.selectable_trees:
			resource["%.2f:%.2f" % [float(tree.p[0]), float(tree.p[2])]] = true
		var kinds := {"resource": 0, "plan": 0, "understory": 0, "stump": 0, "rock": 0}
		var within_1m := 0
		if world != null:
			for cell in world.canopy.cell_buffers:
				var buffers: Dictionary = world.canopy.cell_buffers[cell]
				for mesh_index in buffers:
					var kind := int(world.canopy.meshes[mesh_index].kind)
					var buffer: PackedFloat32Array = buffers[mesh_index]
					for n in buffer.size() / 16:
						var x := buffer[n * 16 + 3]
						var z := buffer[n * 16 + 11]
						if kind == 0 and walls.inside(x, z, -1.0):
							within_1m += 1
						if not walls.inside(x, z, 0.0):
							continue
						match kind:
							0:
								kinds["resource" if resource.has("%.2f:%.2f" % [x, z]) else "plan"] += 1
							1:
								kinds.understory += 1
							2:
								kinds.stump += 1
							_:
								kinds.rock += 1
		row.forest_layer = kinds
		row.forest_layer_trees_within_1m = within_1m
		var standing_inside := 0
		for tree: Dictionary in stage.selectable_trees:
			if not String(tree.id) in town.state.city.progress.get("felled", []) and walls.inside(float(tree.p[0]), float(tree.p[2]), 0.0):
				standing_inside += 1
		row.offered_inside = standing_inside
		# the city's ground detail: understory (ferns, bushes, mossy rocks, branches, reeds: layer detail) and the meadow
		# (grass tufts, flowers, pebbles) — no tree model among them
		row.understory_inside = _batches_inside(stage, walls, func(batch): return (batch.node as Node).get_parent() == stage.city_ground_detail and batch.layer.get("detail", false))
		row.meadow_inside = _batches_inside(stage, walls, func(batch): return (batch.node as Node).get_parent() == stage.city_ground_detail and not batch.layer.get("detail", false))
		# the world layer's landmarks and props of the adventure (its trees, dead trees and logs) inside the wall
		var landmarks := 0
		if world != null and world.get("landmarks") != null:
			for node in (world.landmarks as Node).find_children("*", "Node3D", true, false):
				var p: Vector3 = (node as Node3D).global_position
				if walls.inside(p.x, p.z, 0.0) and String(node.name).to_lower().contains("tree"):
					landmarks += 1
		row.landmark_trees_inside = landmarks
		stage.queue_free()
		await frames(3)
		# the 1021 forest (the rollback path without the world layer)
		ForestFlags.set_override(0)
		ForestFlags.set_eager(0)
		var old: Node3D = load("res://src/landscape.gd").new()
		root.add_child(old)
		await old.setup(data, (town.state as Dictionary).duplicate(true), "city", {})
		await frames(3)
		row.forest_1021_trees = _batches_inside(old, old.walls, func(batch): return batch.layer.has("tree_lod"))
		row.forest_1021_understory = _batches_inside(old, old.walls, func(batch): return (batch.node as Node).get_parent() == old.city_ground_detail and batch.layer.get("detail", false))
		row.forest_1021_meadow = _batches_inside(old, old.walls, func(batch): return (batch.node as Node).get_parent() == old.city_ground_detail and not batch.layer.get("detail", false))
		var offered_1021 := 0
		for tree: Dictionary in old.selectable_trees:
			if not String(tree.id) in town.state.city.progress.get("felled", []) and old.walls.inside(float(tree.p[0]), float(tree.p[2]), 0.0):
				offered_1021 += 1
		row.forest_1021_offered_inside = offered_1021
		old.queue_free()
		await frames(3)
		ForestFlags.set_override(-1)
		ForestFlags.set_eager(-1)
		var trees_inside := int(kinds.resource) + int(kinds.plan) + int(row.forest_1021_trees) + standing_inside + offered_1021 + landmarks
		check(trees_inside == 0, "%s (hall %d): trees inside the wall %d (%s)" % [town.name, hall, trees_inside, JSON.stringify(row)])
		check(within_1m == 0, "%s: forest-layer trees within 1 m of the wall %d" % [town.name, within_1m])
		note("CENSUS %s %s" % [town.name, JSON.stringify(row)])
		report.census[town.name] = row


## Instances of the stage's render batches (picked by `pick`) standing inside the wall.
func _batches_inside(stage: Node3D, walls, pick: Callable) -> int:
	var count := 0
	for batch: Dictionary in stage.render_batches:
		if not is_instance_valid(batch.node) or not pick.call(batch):
			continue
		for buffer: PackedFloat32Array in batch.clusters:
			for slot in range(0, buffer.size(), 12):
				if walls.inside(buffer[slot + 3], buffer[slot + 11], 0.0):
					count += 1
	return count


# ================================================================================================ rebuilds (task #14)

func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))


func offline_state(hall: int, felled_ids: Array) -> Dictionary:
	var st: Dictionary = fixture("site01_escort_walking")
	var city: Dictionary = st.city
	var buildings: Array = [{"id": "building-v1-0", "type": "ECO-05", "plotId": "v1-0", "level": hall}]
	for entry in [["v1-1", "RES-01"], ["v1-2", "RES-04"], ["v1-3", "MIL-01"]]:
		buildings.append({"id": "building-" + entry[0], "type": entry[1], "plotId": entry[0], "level": 1})
	city.buildings = buildings
	city.kingdom.clearedPlots = ["v1-0", "v1-1", "v1-2", "v1-3"]
	city.progress.felled = felled_ids.duplicate()
	return st


func bad_batches() -> int:
	var bad := 0
	for batch: Dictionary in game.stage.render_batches:
		if not is_instance_valid(batch.node):
			bad += 1
	return bad


func exercise_batches() -> void:
	var stage: Node3D = game.stage
	for i in 20:
		stage.zoom = 30.0 + float(i % 5) * 9.0
		stage.target = Vector3(-6.0 + float(i % 4) * 7.0, stage.target.y, -4.0)
		stage.update_camera(0.0, true)
		stage.update_visible_batches()
		stage.batch_counts()
		await process_frame


func run_rebuilds() -> void:
	root.size = Vector2i(1366, 630)
	var started := Time.get_ticks_msec()
	ForestFlags.set_eager(0)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.get("scene_loading") or not is_instance_valid(game.get("stage")):
		await process_frame
	root.disable_3d = true
	var forest = await game.ensure_forest_game()
	var stub := StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	var pool: Array = []
	var yard := YardRule.context(offline_state(2, [])["city"], game.data)
	for tree: Dictionary in game.data.woods:
		if not tree.village and int(tree.level) <= 2 and not YardRule.removed(tree, yard):
			pool.append(tree.id)
	var cut: Array = []
	game.showing_cached_state = true
	game.accept(offline_state(2, cut))
	await frames(20)
	var stage: Node3D = game.stage
	note("rebuilds: city ready %d ms, world layer %s, %d render batches" % [Time.get_ticks_msec() - started, str(stage.forest_world != null), stage.render_batches.size()])
	var before_errors := logger.errors
	# 1. the lazy world layer's staged swap of the 1021 forest, superseded by a tree felled meanwhile
	if stage.forest_world == null:
		forest.ensure_world(900000)
		await wait_until(func(): return stage.forest_world != null, 900.0)
		cut.append(pool[0])
		game.accept(offline_state(2, cut))
		await wait_until(func(): return String(stage.forest_attach_state) == "attached", 300.0)
	await frames(10)
	await exercise_batches()
	var attach_bad := bad_batches()
	var attach_errors := logger.errors - before_errors
	note("rebuilds 1 (world layer attach superseded by a felled tree): freed nodes left in render_batches %d, errors %d %s" % [attach_bad, attach_errors, str(logger.samples)])
	report.rows["attach"] = {"bad_batches": attach_bad, "errors": attach_errors, "freed_errors": logger.freed}
	# 2. trees felled fast and hall changes, the phone path (one build per state) and the PC path (staged swaps)
	var phases := {}
	for pc in [false, true]:
		Engine.set_meta("drenovar_pc", pc)
		var e0 := logger.errors
		var hall := 2
		for i in 10:
			cut.append(pool[(i + 1) % pool.size()])
			if i % 3 == 2:
				hall = 3 if hall == 2 else 2
			game.accept(offline_state(hall, cut))
			await frames(2)
		await frames(90)
		await exercise_batches()
		phases["pc" if pc else "phone"] = {"bad_batches": bad_batches(), "errors": logger.errors - e0}
		note("rebuilds 2 (%s: 10 trees felled 2 frames apart, 3 hall changes): freed nodes in render_batches %d, errors %d" % ["PC" if pc else "phone", bad_batches(), logger.errors - e0])
	Engine.set_meta("drenovar_pc", false)
	report.rows["fast"] = phases
	report.rows["errors_total"] = logger.errors - before_errors
	report.rows["error_samples"] = logger.samples
	check(attach_bad == 0 and phases.phone.bad_batches == 0 and phases.pc.bad_batches == 0, "rebuilds: no render batch points at a freed node (%d, %d, %d)" % [attach_bad, phases.phone.bad_batches, phases.pc.bad_batches])
	check(logger.errors - before_errors == 0, "rebuilds: no engine error during the rebuilds (%d: %s)" % [logger.errors - before_errors, str(logger.samples)])


## The stills (rendered, --stills, fixture started at hall II): a tree tapped at hall II (its felling card), then the
## hall raised to III and the standing tree nearest to it tapped the same way (no felling card: the field card).
func stills() -> void:
	if game.hall_level() != 2:
		await set_hall(2)
	var stage: Node3D = game.stage
	var home := Vector2(-8, -52)
	var chosen: Dictionary = {}
	for tree: Dictionary in candidates(func(t): return int(t.get("level", 1)) <= 2):
		var q := Vector2(float(tree.p[0]), float(tree.p[2]))
		if q.distance_to(home) < 20.0 or q.y < 0.0:
			continue
		await tap_tree(tree, 34.0)
		if tree_card(tree) and modal_button(Lang.t("Срубить")) != null:
			chosen = tree
			break
	check(not chosen.is_empty(), "stills: a felling card at hall II")
	if chosen.is_empty():
		return
	await shot("hall2_tree_tap")
	report.rows["still_hall2"] = {"tree": chosen.id, "at": chosen.p}
	game.close_modal()
	await set_hall(3)
	var walls = stage.walls
	var q2 := Vector2(float(chosen.p[0]), float(chosen.p[2]))
	var standing := candidates(func(t): return not walls.inside(float(t.p[0]), float(t.p[2]), -2.0))
	standing.sort_custom(func(a, b): return Vector2(float(a.p[0]), float(a.p[2])).distance_to(q2) < Vector2(float(b.p[0]), float(b.p[2])).distance_to(q2))
	if standing.is_empty():
		check(false, "stills: a standing tree at hall III")
		return
	var tree: Dictionary = standing[0]
	await tap_tree(tree, 34.0)
	check(not tree_card(tree) and modal_button(Lang.t("Срубить")) == null, "stills: no felling card at hall III (%s)" % tree.id)
	await shot("hall3_tree_tap")
	report.rows["still_hall3"] = {"tree": tree.id, "at": tree.p, "field_card": fm.card.get("reason", "none") if not fm.card.is_empty() else "none"}
