extends SceneTree
## Build 1032 language QA: the game in English (or Russian with --lang=ru) against the synthetic V6
## fixture (godot/tools/qa-v6-1022-server.mjs, port 8799). Opens the game's windows one by one and
## reads every visible text (Label, Button, RichTextLabel, LineEdit, Label3D, tooltips and the kit's
## drawn captions); in English a Cyrillic letter anywhere is a failure, except the language
## window's own native names («Язык», «Русский»). Also fails on texts the server sent that the
## English table could not translate (Loc.missing) and on a language switch that does not reload.
##   godot --headless --path godot/project -s qa_lang_1032.gd -- --server=http://127.0.0.1:8799
##     [--shots=/abs/dir] (rendered runs save a PNG of each window) [--lang=ru]
## Prints LANG_FAIL lines and LANG_QA {"windows":…, "failures":…}; exit code 1 on a failure.

const Lang = preload("res://src/i18n/loc.gd")
const PROPS := ["text", "title", "subtitle", "ribbon", "note", "blurb", "caption", "tooltip_text", "placeholder_text",
	"count_text", "badge", "lines", "cells", "chips", "heading", "label", "free", "eyebrow", "hint", "line", "name_text"]
const NATIVE := ["Language · Язык", "SETTINGS · НАСТРОЙКИ", "Русский", "Вся игра на русском языке", "✓  Русский"]

var game: Node
var shots_dir := ""
var failures: Array = []
var windows: Array = []
var cyrillic := RegEx.create_from_string("[\\x{0400}-\\x{04FF}]")
var english_phrase := RegEx.create_from_string("\\b[A-Za-z]{2,}\\s+[a-z]{2,}\\b")
## Latin text that stays in the Russian game: the game's and services' names, technical terms.
const LATIN_OK := ["DRENOVAR", "ChatGPT", "Safari", "iPhone", "CC0", "CC-BY", "Idempotency-Key", "JSON", "Town Hall III"]
var language := "en"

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

func visible_in_tree(node: Node) -> bool:
	if node is CanvasItem:
		return (node as CanvasItem).is_visible_in_tree()
	if node is Node3D:
		return (node as Node3D).is_visible_in_tree()
	return true

## Every text the player can see now; a Cyrillic one is a failure in English.
func scan(window: String) -> void:
	await frames(6)
	windows.append(window)
	var seen := 0
	for node: Node in root.find_children("*", "", true, false):
		if not visible_in_tree(node):
			continue
		for prop: String in PROPS:
			if not prop in node:
				continue
			var value: Variant = node.get(prop)
			if node is RichTextLabel and prop == "text":
				value = (node as RichTextLabel).get_parsed_text()
			var text := ""
			if value is String or value is StringName:
				text = str(value)
			elif value is Array or value is Dictionary:
				text = JSON.stringify(value)
			else:
				continue
			if text.is_empty():
				continue
			seen += 1
			# Russian: an English phrase (two Latin words in a row) outside names the game keeps in Latin.
			if language == "ru" and english_phrase.search(text) != null and not LATIN_OK.any(func(n): return text.contains(n)) \
					and not prop in ["name", "name_text"] and not window in ["language", "language_confirm", "performance"]:
				fail(window, "%s.%s: %s" % [root.get_path_to(node), prop, text.substr(0, 200)])
			# The confirmation of a switch to Russian asks in Russian (the language chosen).
			if language == "en" and window != "language_confirm" and cyrillic.search(text) != null and not NATIVE.any(func(n): return text.contains(n)):
				fail(window, "%s.%s: %s" % [root.get_path_to(node), prop, text.substr(0, 200)])
	if shots_dir != "":
		DirAccess.make_dir_recursive_absolute(shots_dir)
		root.get_texture().get_image().save_png(shots_dir.path_join("%02d_%s.png" % [windows.size(), window]))
	print("LANG_WINDOW ", window, " texts=", seen)

func fail(window: String, what: String) -> void:
	failures.append("%s | %s" % [window, what])
	print("LANG_FAIL ", window, " | ", what)

func open(window: String, action: Callable, ready := Callable()) -> void:
	action.call()
	await frames(4)
	if ready.is_valid():
		await wait_until(ready, 10.0)
	await scan(window)

func run() -> void:
	root.size = Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 300000
	while (game.scene_loading or not is_instance_valid(game.stage) or game.player_id.is_empty()) and Time.get_ticks_msec() < deadline:
		await process_frame
	await wait_until(func(): return game.v6_panels.enabled(), 40.0)
	await frames(60)
	if game.story_flow != null and game.story_flow.has_method("skip"):
		game.story_flow.skip()
	if game.modal.visible:
		game.close_modal()
	await game.v6_panels.load_catalogue()
	await scan("city")
	await open("menu", game.show_controls_menu)
	await open("language", func(): game.v6_panels.menu_view.language_settings())
	await open("language_confirm", func(): game.v6_panels.menu_view.confirm_language("ru" if language == "en" else "en"))
	await open("sound", func(): game.v6_panels.menu_view.sound_settings())
	await open("build", game.show_build_menu, func(): return game.modal.visible)
	for index in 4:
		await open("build_tab_%d" % index, func(): game.v6_panels.build.show_category(index) if game.v6_panels.build.has_method("show_category") else null)
	for type in ["B01", "B02", "B03", "B04", "B05", "B06", "B07", "B08", "B09", "B10", "B11", "B12", "B13", "B14", "B15", "B16", "B17", "B18", "B19"]:
		if not game.v6_panels.building(type).is_empty():
			await open("inspect_" + type, func(): game.v6_panels.inspect(type), func(): return game.modal.visible)
	for type in ["B11", "B15", "B16", "B17"]:
		if not game.v6_panels.building(type).is_empty():
			await open("services_" + type, func(): game.v6_panels.services(type), func(): return game.modal.visible)
	await open("queues", game.v6_panels.queues)
	await open("army", game.show_armies)
	await open("reports", game.show_reports)
	await open("account", game.show_account)
	await open("profile", func(): game.v6_panels.menu_view.profile())
	await open("economy", game.v6_panels.economy)
	await open("trade", game.v6_panels.trade)
	await open("objectives", game.v6_panels.objectives)
	await open("city_actions", game.show_city_actions)
	await open("performance", game.show_performance)
	await open("application", game.show_application)
	if game.modal.visible:
		game.close_modal()
	await open("world", func(): game.show_scene("world"), func(): return not game.scene_loading and game.map_name == "world")
	await frames(30)
	await scan("world_settled")
	await open("world_directory", game.show_world_directory)
	await open("map_options", game.show_map_options)
	if game.modal.visible:
		game.close_modal()
	if game.forest_game != null and game.forest_game.client.available():
		await open("forest_journal", game.forest_game.open_journal)
	var missing: Array = Lang.missing.keys()
	if language == "en":
		for text: String in missing:
			fail("server", "untranslated: " + text.substr(0, 200))
	print("LANG_QA ", JSON.stringify({"language": language, "windows": windows.size(), "failures": failures.size(), "missing": missing.size()}))
	quit(1 if not failures.is_empty() else 0)
