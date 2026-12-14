extends SceneTree
## Build 1032: «Language · Язык» switches the whole game and back. The game is the current scene (as in
## the app), English first; the menu's language window confirms Russian, the scene reloads, the
## settlement comes back from the server with Russian captions and server texts; then back to English.
##   godot --headless --path godot/project -s qa_lang_switch_1032.gd -- --server=http://127.0.0.1:8799
## Prints LANG_SWITCH {"checks":…, "failures":[…]}; exit code 1 on a failure.

const Lang = preload("res://src/i18n/loc.gd")
var failures: Array = []
var checks := 0

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures.append(what)
		print("LANG_SWITCH_FAIL ", what)

func frames(count: int) -> void:
	for i in count:
		await process_frame

func wait_until(condition: Callable, seconds := 60.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	return false

func ready_game() -> Node:
	await wait_until(func(): return current_scene != null and is_instance_valid(current_scene) and "v6_panels" in current_scene)
	var game: Node = current_scene
	await wait_until(func(): return not game.scene_loading and is_instance_valid(game.stage) and not game.player_id.is_empty(), 240.0)
	await wait_until(func(): return game.v6_panels.enabled(), 40.0)
	await frames(30)
	return game

func _initialize() -> void:
	Lang.choose("en")
	call_deferred("run")

func menu_text(game: Node) -> String:
	game.show_controls_menu()
	await frames(4)
	var parts: PackedStringArray = []
	for item: Button in game.modal_body.find_children("*", "Button", true, false):
		parts.append(item.text)
	game.close_modal()
	return " | ".join(parts)

func run() -> void:
	root.size = Vector2i(1366, 630)
	var first: Node = load("res://main.tscn").instantiate()
	root.add_child(first)
	current_scene = first
	var game: Node = await ready_game()
	var english := await menu_text(game)
	check(english.contains("Settlement and construction") and english.contains("Language · Язык"), "English menu: " + english.substr(0, 120))
	check(str(game.state.get("city", {}).get("name", "")) == "English Settlement", "server text in English: " + str(game.state.get("city", {}).get("name", "")))
	# The window, the confirmation, the switch (as a player taps it).
	game.v6_panels.menu_view.language_settings()
	await frames(4)
	var russian_button: Button = game.modal_body.find_child("Language_ru", true, false)
	check(russian_button != null and russian_button.text == "Русский", "Russian choice shown in Russian")
	russian_button.pressed.emit()
	await frames(4)
	var confirm: Button = game.modal_footer.find_child("ConfirmLanguage", true, false)
	check(confirm != null and confirm.text == "Переключить", "confirmation asks in Russian")
	var old_id := game.get_instance_id()
	confirm.pressed.emit()
	await wait_until(func(): return not is_instance_id_valid(old_id), 20.0)
	check(not is_instance_id_valid(old_id), "the game scene reloaded")
	check(Lang.language == "ru" and TranslationServer.get_locale() == "ru", "Russian chosen and saved")
	game = await ready_game()
	var russian := await menu_text(game)
	check(russian.contains("Поселение и строительство"), "Russian menu after the reload: " + russian.substr(0, 120))
	check(str(game.state.get("city", {}).get("name", "")) == "Английское поселение", "server text in Russian: " + str(game.state.get("city", {}).get("name", "")))
	var saved := ConfigFile.new()
	check(saved.load(Lang.SETTINGS_PATH) == OK and str(saved.get_value("settings", "language", "")) == "ru", "choice kept on the device")
	# And back to English.
	game.v6_panels.menu_view.switch_language("en")
	old_id = game.get_instance_id()
	await wait_until(func(): return not is_instance_id_valid(old_id), 20.0)
	game = await ready_game()
	var back := await menu_text(game)
	check(back.contains("Settlement and construction"), "English menu after switching back")
	check(Lang.language == "en", "English chosen again")
	print("LANG_SWITCH ", JSON.stringify({"checks": checks, "failures": failures}))
	quit(1 if not failures.is_empty() else 0)
