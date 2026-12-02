extends SceneTree
## QA 1033 pc7, item 2: the V6 windows open, close and open again; when the game scene goes (the
## language reload, quitting) its panels object, every window object and the construction strip are
## freed (up to pc7 they held each other in a reference cycle: 10 GDScript resources «still in use at
## exit»); a new game scene opens the same windows again. Run against the V6 fixture server:
##   DRENOVAR_SERVER_ROOT=<drenovar-server> node godot/tools/qa-v6-1022-server.mjs   (port 8799)
##   godot --headless --verbose --path . -s qa_panels_reopen_1033.gd -- --server=http://127.0.0.1:8799
## The log of that run must not list «Resource still in use» at exit.

var failures: Array[String] = []
var checks := 0

func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		push_error(detail)
	print(("PASS " if value else "FAIL ") + detail)

func _initialize() -> void:
	call_deferred("run")

func until(condition: Callable, seconds: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true

func open_game() -> Node:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var ready: bool = await until(func(): return is_instance_valid(game.stage) and not game.scene_loading and game.launch_done \
		and game.v6_panels.enabled() and not str(game.player_id).is_empty(), 180.0)
	check(ready, "the settlement opens on the V6 fixture (%s)" % str(game.player_id))
	await until(func(): return game.v6_panels.warming.is_empty(), 30.0)
	return game

## Every V6 window: [name, how it opens].
func windows(game: Node) -> Array:
	var panels = game.v6_panels
	var trainer := ""
	for b: Dictionary in game.state.get("v6", {}).get("buildings", []):
		if panels.trains(str(b.type)):
			trainer = str(b.type)
			break
	var list: Array = [
		["menu", func(): panels.menu_view.open()],
		["account", func(): panels.menu_view.account()],
		["economy", func(): game.show_economy()],
		["construction", func(): game.show_construction()],
		["queues", func(): panels.queue_view.open()],
		["army", func(): game.show_armies()],
		["hospital", func(): game.show_hospital()],
		["research", func(): panels.service_view.research()],
		["world cities", func(): panels.world_view.cities()],
	]
	if not trainer.is_empty():
		list.append(["recruitment " + trainer, func(): panels.recruit.open(trainer)])
	return list

func open_all(game: Node, round_name: String) -> void:
	for entry: Array in windows(game):
		for attempt in ["first", "again"]:
			game.close_modal()
			await process_frame
			await entry[1].call()
			var shown: bool = await until(func(): return game.modal.visible and game.modal_body.get_child_count() > 0, 10.0)
			check(shown, "%s: %s opens (%s time)" % [round_name, entry[0], attempt])
			await process_frame
	game.close_modal()
	await process_frame

func run() -> void:
	root.size = Vector2i(1366, 768)
	var game := await open_game()
	if not failures.is_empty():
		quit(1)
		return
	await open_all(game, "scene 1")
	# What the scene owns, weakly: freed with the scene or not.
	var held: Array[WeakRef] = [weakref(game.v6_panels), weakref(game.v6_panels.build)]
	var names: Array = ["panels", "construction strip"]
	for key in game.v6_panels.views:
		held.append(weakref(game.v6_panels.views[key]))
		names.append(key)
	var count := held.size()
	# The scene goes (the language reload does reload_current_scene: the main node is freed).
	game.queue_free()
	await process_frame
	await process_frame
	for i in 30:
		await process_frame
	var survivors: Array = []
	for i in held.size():
		if held[i].get_ref() != null:
			survivors.append("%s (refs %d)" % [names[i], (held[i].get_ref() as RefCounted).get_reference_count()])
	check(survivors.is_empty(), "the scene's panels, construction strip and %d windows are freed with it (still alive: %s)" % [count - 2, ", ".join(survivors)])
	# A new game scene: the same windows again.
	game = await open_game()
	await open_all(game, "scene 2")
	print("QA_PANELS_REOPEN checks=", checks, " failures=", failures.size())
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
