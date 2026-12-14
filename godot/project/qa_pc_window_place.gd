extends SceneTree
## QA (Windows report 1032-pc3, item 6): a window moved without a resize keeps its new place
## after the game is closed and opened again. Needs a real display (xvfb-run on Linux).
##
##   phase «move»:    the saved place is (45, 50); the window is moved to (142, 81); after 1.5 s
##                    user://pc_display.cfg holds (142, 81); closing keeps it.
##   phase «restore»: a new process with the same profile opens the window at (142, 81).
##   phase «lost»:    the saved place is on a monitor that is gone: the window is centred instead.
##
##   QA_PHASE=move xvfb-run godot --path godot/project -s qa_pc_window_place.gd
##   QA_PHASE=restore xvfb-run godot --path godot/project -s qa_pc_window_place.gd

const PcProfile = preload("res://src/pc/pc_profile.gd")

class Host:
	extends Node
	var stage = null
	var scene_loading := false
	var modal := Control.new()
	var map_name := "city"
	var followed_army := ""
	var pc_camera_input_msec := 0

var host: Host
var profile: PcProfile

func _initialize() -> void:
	call_deferred("run")

func settle(seconds: float) -> void:
	var until := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame

func saved_place() -> Variant:
	var saved := ConfigFile.new()
	if saved.load(PcProfile.SETTINGS_PATH) != OK:
		return null
	return saved.get_value("window", "position", null)

func start_profile() -> void:
	host = Host.new()
	root.add_child(host)
	profile = PcProfile.new(host)
	host.add_child(profile)
	await settle(1.0)

func run() -> void:
	var phase := OS.get_environment("QA_PHASE")
	var ok := true
	if DisplayServer.get_name() == "headless":
		print("WINDOW_QA needs a display")
		quit(3)
		return
	if phase == "move" or phase == "lost":
		var seed := ConfigFile.new()
		seed.set_value("window", "fullscreen", false)
		seed.set_value("window", "size", Vector2i(1024, 600))
		seed.set_value("window", "position", Vector2i(45, 50) if phase == "move" else Vector2i(-5000, 4000))
		seed.save(PcProfile.SETTINGS_PATH)
	await start_profile()
	var window := root.get_window()
	print("WINDOW_START mode=%d position=%s size=%s saved=%s screens=%d" % [window.mode, window.position, window.size, saved_place(), DisplayServer.get_screen_count()])
	match phase:
		"move":
			ok = window.mode == Window.MODE_WINDOWED and window.position == Vector2i(45, 50)
			print("WINDOW_CHECK opened at the saved place: ", ok)
			window.position = Vector2i(142, 81)   # what dragging the title bar does
			await settle(1.5)
			var after: Variant = saved_place()
			var moved: bool = window.size == Vector2i(1024, 600) and after == Vector2i(142, 81)
			print("WINDOW_CHECK moved without a resize, saved after 1.5 s: %s (saved %s, size %s)" % [moved, after, window.size])
			ok = ok and moved
		"restore":
			ok = window.mode == Window.MODE_WINDOWED and window.position == Vector2i(142, 81)
			print("WINDOW_CHECK a new process opens at the moved place: ", ok, " ", window.position)
		"lost":
			var usable := DisplayServer.screen_get_usable_rect(window.current_screen)
			ok = Rect2i(usable).encloses(Rect2i(window.position, window.size))
			print("WINDOW_CHECK a place on a missing monitor is centred on this one: ", ok, " ", window.position, " in ", usable)
	print("WINDOW_QA ", phase, " ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
