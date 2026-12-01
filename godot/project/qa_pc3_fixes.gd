extends SceneTree
## QA of the Windows/Linux 1032-pc3 reports (desktop-v0.6.0-b1032-pc3): the world map opens with
## Town Hall III on every way in, Home brings the player back to the settlement, the squad window
## greys out the buttons that would change nothing, and the battle diagnostics overlay no longer sits
## over a window's buttons.
##
##   DRENOVAR_SERVER_ROOT=<drenovar-server> DRENOVAR_QA_PORT=8981 node godot/tools/qa-v6-1022-server.mjs
##   DRENOVAR_PC=1 godot --headless --path godot/project -s qa_pc3_fixes.gd -- --server=http://127.0.0.1:8981

const Lang = preload("res://src/i18n/loc.gd")

class InputDriver:
	extends "res://src/pc/pc_autoplay.gd"
	func _ready() -> void:
		pass
	func _process(_delta: float) -> void:
		pass

var ui: Node
var input: InputDriver
var failures: Array[String] = []
var passed := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, text: String) -> void:
	if ok:
		passed += 1
		print("PASS ", text)
	else:
		failures.append(text)
		print("FAIL ", text)

func wait_frames(count: int) -> void:
	for i in count:
		await process_frame

func post(path: String, body: Variant = null) -> void:
	var http := HTTPRequest.new()
	root.add_child(http)
	if body == null:
		http.request(ui.endpoint + path, [], HTTPClient.METHOD_POST)
	else:
		http.request(ui.endpoint + path, ["Content-Type: application/json"], HTTPClient.METHOD_POST, JSON.stringify(body))
	await http.request_completed
	http.queue_free()

func refresh_state() -> void:
	var state: Dictionary = await ui.request("state")
	if state.has("city"):
		ui.accept(state)

func run() -> void:
	ui = load("res://main.tscn").instantiate()
	root.add_child(ui)
	input = InputDriver.new(ui, "probe")
	ui.add_child(input)
	input.report = {"steps": [], "checks": [], "failures": []}
	input.started_usec = Time.get_ticks_usec()
	var deadline := Time.get_ticks_msec() + 90000
	while (not ui.launch_done or ui.player_id.is_empty() or ui.scene_loading) and Time.get_ticks_msec() < deadline:
		await process_frame
	if ui.player_id.is_empty():
		print("FAIL no settlement")
		quit(2)
		return
	await world_gate()
	await home_key()
	await party_edges()
	await diagnostics_overlay()
	print("QA_PC3 %d passed, %d failed" % [passed, failures.size()])
	for text in failures:
		print("  failed: ", text)
	quit(0 if failures.is_empty() else 1)

## Report item 1: the Map medallion, the menu tile and a direct show_scene below Town Hall III.
func world_gate() -> void:
	for hall in [1, 2, 3]:
		await post("/test/hall?level=%d" % hall)
		await refresh_state()
		if ui.map_name != "city":
			await ui.show_scene("city")
		ui.close_modal()
		ui.message.text = ""
		await wait_frames(10)
		var medallion: Button = ui.nav_buttons.world
		check(medallion.is_visible_in_tree() and not medallion.disabled, "hall %d: the Map medallion is shown and can be pressed" % hall)
		check(medallion.locked == (hall < 3), "hall %d: the Map medallion %s" % [hall, "shows the padlock" if hall < 3 else "has no padlock"])
		await input.click(medallion.get_global_transform_with_canvas() * (medallion.size * 0.5))
		var until := Time.get_ticks_msec() + 30000
		while Time.get_ticks_msec() < until and (ui.scene_loading or (hall >= 3 and ui.map_name != "world")):
			await process_frame
		await wait_frames(3)
		if hall < 3:
			check(ui.map_name == "city", "hall %d: a click on Map keeps the town (map=%s)" % [hall, ui.map_name])
			check(ui.message.text.contains("III"), "hall %d: the notice names Town Hall III («%s»)" % [hall, ui.message.text])
			# The menu tile says when the map opens, and its press is refused the same way.
			ui.show_controls_menu()
			await wait_frames(3)
			var tile: Button = ui.modal_body.find_child("Tile_map", true, false)
			check(tile != null and str(tile.get("note")).contains("III"), "hall %d: the menu's world map tile carries the Town Hall III note" % hall)
			if tile != null:
				tile.pressed.emit()
				await wait_frames(5)
			check(ui.map_name == "city", "hall %d: the menu tile keeps the town" % hall)
			await ui.open_world_map()
			check(ui.map_name == "city", "hall %d: open_world_map() keeps the town" % hall)
			ui.focus_army({"id": "qa", "worldKind": "velkor", "position": {"x": 0, "z": 0}})
			await wait_frames(3)
			check(ui.map_name == "city", "hall %d: following a world march keeps the town" % hall)
		else:
			check(ui.map_name == "world", "hall 3: a click on Map opens the world (map=%s)" % ui.map_name)

## Report item 4 / Linux item 6: Home on the world map returns to the settlement and centres it.
func home_key() -> void:
	if ui.map_name != "world":
		await ui.show_scene("world")
	ui.close_modal()
	ui.stage.pan(Vector2(300, 120))
	await wait_frames(5)
	await input.tap_key(KEY_HOME)
	var until := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < until and (ui.scene_loading or ui.map_name != "city"):
		await process_frame
	await wait_frames(3)
	check(ui.map_name == "city", "Home on the world map opens the settlement (map=%s)" % ui.map_name)
	var hall_at := Vector3.INF
	for marker in ui.stage.place_markers:
		if ui.building_definition(marker.item.type).get("base") == "ECO-05":
			hall_at = marker.position
	check(hall_at != Vector3.INF and Vector2(ui.stage.target.x - hall_at.x, ui.stage.target.z - hall_at.z).length() < 0.5,
		"Home centres the Town Hall (target %s, hall %s)" % [ui.stage.target, hall_at])
	# With a text field focused the key types, it does not move the camera.
	ui.stage.pan(Vector2(-200, 80))
	await wait_frames(2)
	var moved: Vector3 = ui.stage.target
	var field := LineEdit.new()
	ui.add_child(field)
	field.grab_focus()
	await input.tap_key(KEY_HOME)
	await wait_frames(3)
	check(ui.stage.target.is_equal_approx(moved), "Home in a text field leaves the camera where it is")
	field.queue_free()
	await wait_frames(2)

## Report item 5: Clear, All available and «+» are on only where they change the party.
func party_edges() -> void:
	await post("/test/army", {"units": {"ENG-01": 1000, "ENG-02": 1000, "ENG-03": 1000}})
	await refresh_state()
	if ui.map_name != "world":
		await ui.show_scene("world")
	ui.close_modal()
	var encounters: Array = ui.state.get("world", {}).get("encounters", [])
	if encounters.is_empty():
		check(false, "the world has a creature to hunt")
		return
	ui.compose_march("world", str(encounters[0].id), "QA")
	await wait_frames(4)
	var spins: Array = ui.modal_body.find_children("*", "SpinBox", true, false)
	var clear: Button = null
	var fill: Button = null
	for b in ui.modal.find_children("*", "Button", true, false):
		if b.text == Lang.t("Очистить"):
			clear = b
		elif b.text == Lang.t("Все доступные"):
			fill = b
	if clear == null or fill == null or spins.size() < 2:
		check(false, "the squad window has its rows and buttons (%d rows)" % spins.size())
		return
	var limit: int = ui.march_limit()
	var counts := func() -> Array: return spins.map(func(x): return int(x.value))
	var plus_of := func(spin: SpinBox) -> Button:
		return spin.get_parent().find_children("*", "Button", false, false).filter(func(b): return b.text == "+")[0]
	var minus_of := func(spin: SpinBox) -> Button:
		return spin.get_parent().find_children("*", "Button", false, false).filter(func(b): return b.text == "−")[0]
	clear.pressed.emit()
	await wait_frames(2)
	check(counts.call().all(func(v): return v == 0), "Clear empties the party %s" % [counts.call()])
	check(clear.disabled, "Clear is off at an empty party")
	check(not fill.disabled, "All available is on at an empty party")
	check(spins.all(func(s): return (minus_of.call(s) as Button).disabled), "every «−» is off at an empty party")
	fill.pressed.emit()
	await wait_frames(2)
	var full: Array = counts.call()
	var total := 0
	for v in full:
		total += v
	check(total == limit, "All available fills the party to the limit %s / %d" % [full, limit])
	check(fill.disabled, "All available is off at a full party")
	check(not clear.disabled, "Clear is on at a full party")
	check(spins.all(func(s): return (plus_of.call(s) as Button).disabled), "every «+» is off at a full party")
	# One fighter fewer: the actions that can add come back.
	var first: SpinBox = spins.filter(func(s): return s.value > 0)[0]
	(minus_of.call(first) as Button).pressed.emit()
	await wait_frames(2)
	var other: SpinBox = spins.filter(func(s): return s != first and s.value < s.max_value)[0]
	check(not (plus_of.call(other) as Button).disabled, "«+» of another type is on again with a free place")
	check(not fill.disabled, "All available is on again with a free place")
	# All available tops the party up and keeps what was chosen.
	clear.pressed.emit()
	await wait_frames(1)
	other.value = 5
	await wait_frames(1)
	fill.pressed.emit()
	await wait_frames(2)
	check(int(other.value) >= 5, "All available keeps the chosen fighters (%d)" % int(other.value))
	ui.close_modal()
	await wait_frames(2)

## Report item 8: the battle diagnostics overlay steps aside while a window is open.
func diagnostics_overlay() -> void:
	ui.set_combat_diagnostics(true, false)
	await wait_frames(3)
	var overlay: CanvasLayer = ui.combat_diagnostics
	check(overlay != null and overlay.panel.visible, "the diagnostics overlay shows over the map")
	ui.show_build_menu()
	await wait_frames(3)
	check(ui.modal.visible and not overlay.panel.visible, "with a window open the overlay is hidden")
	ui.close_modal()
	await wait_frames(3)
	check(overlay.panel.visible, "with the window closed the overlay is back")
	ui.set_combat_diagnostics(false, false)
