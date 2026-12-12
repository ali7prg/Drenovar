extends SceneTree
## Build 1026: stills of the reworked «Лес потерянных» windows — «Маршрут», «Отряд», «Дороги
## домой» (top and the places), the hint over the bottom row — at the phone's 1366×630 layout.
## States are recorded realm fixtures through a stub transport (no network), as in
## qa_stage4b_forest.gd.
##   xvfb-run -a -s "-screen 0 1366x630x24" godot --path godot/project --rendering-driver vulkan \
##     --rendering-method mobile -s qa_forest_windows_shots.gd -- --shots=/abs/dir [--prefix=p_] [--only=a,b]

const FIXTURES := "res://data/forest_rescue/game/fixtures/"

class StubHost extends Node:
	var main: Node
	var busy := false
	var replies: Array = []
	func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
		return replies.pop_front() if not replies.is_empty() else {"error":"Сервер недоступен"}
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass

var game: Node
var forest: Node
var stub: StubHost
var out := ""
var prefix := ""
var only: PackedStringArray = []
var failures: PackedStringArray = []

func _initialize() -> void:
	call_deferred("run")

func wanted(name: String) -> bool:
	return only.is_empty() or only.has(name)

func check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures.append(what)

func fixture(name: String) -> Dictionary:
	# 1032: a fixture stands for a server answer, translated as api_pool.gd translates one.
	return JSON.parse_string(preload("res://src/i18n/loc.gd").localize_json(FileAccess.get_file_as_string(FIXTURES + name + ".json")))

func frames(count: int) -> void:
	for i in count:
		await process_frame

func shoot(name: String) -> void:
	game.diagnostics.network_failures = 0
	game.diagnostics.server_failures = 0
	game.last_ok_msec = Time.get_ticks_msec()
	game.update_connection_notice()
	if DisplayServer.get_name() == "headless" or out.is_empty():
		return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out.path_join(prefix + name + ".png"))
	print("SHOT ", name)

func fresh(state_name: String) -> void:
	game.close_modal()
	forest.actors.on_stage_changed()
	forest.actors.first_state = true
	forest.client.adv = {}
	forest.client.primed = false
	var state := fixture(state_name)
	# The squad window offers the city's healthy warriors (the owner's screenshot: five units).
	state.healthy = {"ENG-01": 207, "ENG-02": 1264, "ENG-03": 752, "ENG-04": 599, "ENG-06": 379}
	forest.client.manual_clock_ms = float(state.get("adventure", {}).get("serverTime", -1.0))
	game.showing_cached_state = true
	game.accept(state)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	await frames(2)

func labels_text(node: Node) -> String:
	var parts: PackedStringArray = []
	for label: Label in node.find_children("*", "Label", true, false):
		if label.is_visible_in_tree():
			parts.append(label.text)
	for button: Button in node.find_children("*", "Button", true, false):
		if button.is_visible_in_tree():
			parts.append(button.text)
	return "\n".join(parts)

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			out = argument.trim_prefix("--shots=")
		elif argument.begins_with("--prefix="):
			prefix = argument.trim_prefix("--prefix=")
		elif argument.begins_with("--only="):
			only = argument.trim_prefix("--only=").split(",", false)
	if not out.is_empty():
		DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage):
		await process_frame
	forest = await game.ensure_forest_game()
	var deadline := Time.get_ticks_msec() + 60000
	while is_instance_valid(game.v6_panels) and not game.v6_panels.warming.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	stub = StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	await frames(10)
	forest.set_process(false)
	game.stage.target = Vector3.ZERO
	game.stage.zoom = 68.0
	game.stage.update_camera(0, true)
	await fresh("site04_plates_held")
	var panels = forest.panels
	if wanted("route"):
		panels.open_route()
		await frames(10)
		var text: String = labels_text(game.modal_body)
		check(text.contains("Берёзовая просека") and text.contains("Шёпот елей"), "route lists the places")
		check(game.modal_body.find_child("Route_lf_site_04", true, false) != null, "route rows are buttons")
		await shoot("route")
		game.close_modal()
	if wanted("route_next"):
		# A squad at rest after a place: the next goal on the gold card with its one button.
		await fresh("site01_rescued")
		panels.open_route()
		await frames(10)
		check(game.modal_body.find_child("RouteContinue", true, false) != null or forest.guide().get("action", "") != "move", "next goal card when the guide walks on")
		await shoot("route_next")
		game.close_modal()
		await fresh("site04_plates_held")
	if wanted("squad"):
		panels.open_squad()
		await frames(10)
		var spins: Array = game.modal_body.find_children("Squad_*", "SpinBox", true, false)
		check(spins.size() == 5, "squad offers the five forest units (%d)" % spins.size())
		check(game.modal_body.find_child("SquadSubmit", true, false) != null, "squad submit")
		await shoot("squad")
		game.modal_scroll.scroll_vertical = 100000
		await frames(6)
		await shoot("squad_end")
		game.close_modal()
	if wanted("journal"):
		await fresh("site04_plates_held")
		panels.open_journal()
		await frames(10)
		var text: String = labels_text(game.modal_body)
		for site_id in forest.content.site_order:
			check(text.contains(forest.content.site(site_id).name) or not bool(forest.client.site_state(site_id).get("visible", false)), "journal names " + site_id)
		await shoot("journal")
		game.modal_scroll.scroll_vertical = 330
		await frames(6)
		await shoot("journal_places")
		game.modal_scroll.scroll_vertical = 900
		await frames(6)
		await shoot("journal_more")
		game.close_modal()
	if wanted("completed"):
		await fresh("completed")
		panels.open_journal()
		await frames(10)
		var text: String = labels_text(game.modal_body)
		check(text.contains(forest.content.testimony("lf_site_12").text), "latest place's words are open")
		game.modal_scroll.scroll_vertical = 100000
		await frames(6)
		await shoot("journal_completed_end")
		game.close_modal()
	if wanted("bar"):
		await fresh("site04_plates_held")
		var hud = forest.hud
		hud.visible = true
		hud.bar.visible = true
		forest.guide_signature = ""
		forest.apply_guide(forest.guide())
		hud.set_hint("Сильный Тенерис атакует из тени. Расчистите обзор движением камеры и держите отряд у отмеченного кармана, не преследуя его")
		hud.layout()
		await frames(8)
		await shoot("bar")
	print("FOREST_WINDOWS ", "OK" if failures.is_empty() else "FAILED " + ", ".join(failures))
	quit(0 if failures.is_empty() else 1)
