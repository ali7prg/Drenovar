extends Node
## DRENOVAR on a computer (Windows, macOS, Linux; the PC builds of 1032): the window, the keyboard
## and mouse camera, and the PC graphics profile (src/pc/pc_graphics.gd).
##
## main.gd adds this node only in the desktop builds (custom feature "drenovar_pc" of the Windows,
## macOS and Linux export presets) or when DRENOVAR_PC=1 is set for a QA run of the editor binary.
## The iPhone build never loads it, and the Linux QA suites keep their 1366 x 630 phone canvas.
##
## Window: full screen (borderless) on the first launch; F11, Alt+Enter (Cmd+Ctrl+F on a Mac) or the
## «Full screen» switch change it, and the choice, the window size and its place are remembered in
## user://pc_display.cfg. The canvas keeps its phone width (1366 units) and grows in height
## (stretch aspect «expand»), so a 16:9 or 16:10 screen shows the whole HUD without black bars.
##
## Camera: W A S D or the arrows move it, Q / E turn the world map, + / − or Page Up / Page Down and
## the wheel zoom, the right or middle button drags it, Home centres the settlement, Esc closes a
## window. Keys act only while no text field has the focus and no window is open.

const Lang = preload("res://src/i18n/loc.gd")
const PcGraphics = preload("res://src/pc/pc_graphics.gd")

const SETTINGS_PATH := "user://pc_display.cfg"
const FEATURE := "drenovar_pc"
## The smallest window the HUD is laid out for (the canvas is 1366 units wide).
const MIN_WINDOW := Vector2i(1024, 600)
const DEFAULT_WINDOW := Vector2i(1600, 900)
## Keyboard camera: canvas units per second (the canvas is 1366 wide), Shift doubles it.
const PAN_SPEED := 760.0
const ZOOM_RATE := 1.7        # zoom factor e^(rate x seconds) while + / − is held
const TURN_RATE := 1.5        # radians per second on the world map (Q / E)

var ui: Node                  # main.gd
var graphics: PcGraphics
var fullscreen := true
var windowed_size := DEFAULT_WINDOW
var windowed_position := Vector2i(-1, -1)
var drag_button := MOUSE_BUTTON_NONE
var drag_last := Vector2.ZERO
var applying_mode := false

static func wanted() -> bool:
	return OS.has_feature(FEATURE) or (OS.has_feature("pc") and OS.get_environment("DRENOVAR_PC") == "1")

func _init(host: Node) -> void:
	ui = host
	name = "PcProfile"
	process_mode = Node.PROCESS_MODE_ALWAYS

func _ready() -> void:
	# The forest's landmark models load one at a time (forest_landmarks.gd max_parallel_loads); an
	# Engine meta, so the forest scripts still load lazily after the launch.
	Engine.set_meta("drenovar_pc", true)
	load_settings()
	var window := get_window()
	window.min_size = MIN_WINDOW
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	if DisplayServer.get_name() != "headless" and OS.get_environment("DRENOVAR_PC_WINDOW") != "keep":
		apply_window_mode()
	window.size_changed.connect(remember_window)
	graphics = PcGraphics.new(ui)
	add_child(graphics)
	# Buttons: the pointing hand over them and the press-in under the mouse (the phone shows it under
	# the finger, touch_scroll.gd); every button the game creates later gets the same.
	get_tree().node_added.connect(mouse_ready)
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		mouse_ready(node)

# ------------------------------------------------------------------ window

func load_settings() -> void:
	var saved := ConfigFile.new()
	if saved.load(SETTINGS_PATH) != OK:
		return
	fullscreen = bool(saved.get_value("window", "fullscreen", true))
	var size: Variant = saved.get_value("window", "size", DEFAULT_WINDOW)
	if size is Vector2i:
		windowed_size = Vector2i(maxi(size.x, MIN_WINDOW.x), maxi(size.y, MIN_WINDOW.y))
	var at: Variant = saved.get_value("window", "position", Vector2i(-1, -1))
	if at is Vector2i:
		windowed_position = at

func save_settings() -> void:
	var saved := ConfigFile.new()
	saved.load(SETTINGS_PATH)
	saved.set_value("window", "fullscreen", fullscreen)
	saved.set_value("window", "size", windowed_size)
	saved.set_value("window", "position", windowed_position)
	saved.save(SETTINGS_PATH)

func apply_window_mode() -> void:
	applying_mode = true
	var window := get_window()
	if fullscreen:
		window.mode = Window.MODE_FULLSCREEN
	else:
		window.mode = Window.MODE_WINDOWED
		# The saved place may be on a second monitor (its coordinates can be negative): the screen
		# that holds the window's top-left corner keeps it; a screen no longer connected, or a place
		# off every screen, centres the window on the current one.
		var at := windowed_position
		var usable := DisplayServer.screen_get_usable_rect(window.current_screen)
		var found := false
		if at != Vector2i(-1, -1):
			for screen in DisplayServer.get_screen_count():
				var rect := DisplayServer.screen_get_usable_rect(screen)
				if rect.grow(-40).has_point(at + Vector2i(40, 40)):
					usable = rect
					found = true
					break
		var size := Vector2i(mini(windowed_size.x, usable.size.x), mini(windowed_size.y, usable.size.y))
		window.size = size
		if not found:
			at = usable.position + (usable.size - size) / 2
		window.position = at
	applying_mode = false
	placed_at = get_window().position
	if ui.has_method("refresh_safe_area"):
		ui.refresh_safe_area.call_deferred()

func set_fullscreen(on: bool) -> void:
	if get_window().mode == Window.MODE_WINDOWED:
		remember_window()
	fullscreen = on
	apply_window_mode()
	save_settings()

func toggle_fullscreen() -> void:
	set_fullscreen(get_window().mode != Window.MODE_FULLSCREEN and get_window().mode != Window.MODE_EXCLUSIVE_FULLSCREEN)

func remember_window() -> void:
	if applying_mode:
		return
	var window := get_window()
	if window.mode == Window.MODE_WINDOWED:
		windowed_size = window.size
		windowed_position = window.position
		placed_at = window.position
		save_settings.call_deferred()

## A window moved without a resize (dragging its title bar) used to be forgotten: only the size
## signal saved it (QA 1032-pc3: moved to (142, 81), reopened at (45, 50)). The move notification
## saves it after the drag settles; a once-a-second look catches a system that sends none; closing
## the game saves the last place at once.
const MOVE_SETTLE := 0.4
var placed_at := Vector2i(-1, -1)
var move_settle := -1.0
var move_poll := 0.0

## 1033: frames a second while the game is not in front: another window has the focus (Task Manager,
## a browser) or the window is minimised. Nothing on screen changes for the player, the GPU rests.
## 0 = no limit (in front; DRENOVAR_PC_BACKGROUND_FPS=0 turns the limit off for measurements).
const BACKGROUND_FPS := 20
const MINIMISED_FPS := 5
var in_front := true

func background_fps() -> int:
	if in_front or OS.get_environment("DRENOVAR_PC_BACKGROUND_FPS") == "0" or DisplayServer.get_name() == "headless":
		return 0
	if is_inside_tree() and get_window().mode == Window.MODE_MINIMIZED:
		return MINIMISED_FPS
	return BACKGROUND_FPS

## The frame limit in front (+1, so V-Sync stays the pacer where it works); 0 when the rate is unknown
## (V-Sync alone then, as in 1032).
## 1034: about 60 frames a second, on an even beat of the screen: a 60-100 Hz screen gets every
## refresh, 120 Hz every second (60), 144 Hz every second (72), 165 Hz every third (55), 240 Hz every
## fourth (60). Up to 1033 the cap was the refresh rate itself: on the 144-165 Hz screens of new
## laptops the game drew up to 165 frames a second of a settlement that barely moves, the graphics
## at full load, hot and throttling, and the frames came unevenly (players called it stutter).
## DRENOVAR_PC_FPS=refresh keeps the 1033 cap for measurements.
func refresh_cap() -> int:
	if DisplayServer.get_name() == "headless" or not is_inside_tree():
		return 0
	var rate := DisplayServer.screen_get_refresh_rate(get_window().current_screen)
	return cap_at_refresh_rate(rate, OS.get_environment("DRENOVAR_PC_FPS") == "refresh")

static func cap_at_refresh_rate(rate: float, full_rate: bool) -> int:
	# A virtual screen can report NaN. Converting ceil(NaN) + 1 to
	# Engine.max_fps otherwise truncates the result to a 1 fps cap.
	if not is_finite(rate) or rate < 30.0:
		return 0
	if full_rate:
		return int(ceil(rate)) + 1
	return int(ceil(rate / beat_divisor(rate))) + 1

## How many refreshes of the screen one frame of the game stays on (see refresh_cap).
static func beat_divisor(rate: float) -> int:
	return maxi(1, floori(rate / 60.0 + 0.25))

func front_changed(value: bool) -> void:
	if value == in_front:
		return
	in_front = value
	if ui.has_method("apply_frame_pacing"):
		ui.apply_frame_pacing()

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		front_changed(false)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		front_changed(true)
	if what == NOTIFICATION_WM_POSITION_CHANGED:
		move_settle = MOVE_SETTLE
	elif what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if is_inside_tree() and get_window().mode == Window.MODE_WINDOWED and not applying_mode:
			windowed_size = get_window().size
			windowed_position = get_window().position
			save_settings()

func watch_window_place(delta: float) -> void:
	var window := get_window()
	if window.mode != Window.MODE_WINDOWED or applying_mode:
		move_settle = -1.0
		return
	move_poll += delta
	if move_poll >= 1.0:
		move_poll = 0.0
		if window.position != placed_at:
			move_settle = maxf(move_settle, 0.0)
	if move_settle >= 0.0:
		move_settle -= delta
		if move_settle < 0.0 and window.position != placed_at:
			remember_window()

# ------------------------------------------------------------------ buttons under the mouse

## The press-in of a button (UiKit.press_in: 96.5 %), released with the mouse button; a control
## that animates its own scale at that moment keeps its animation.
const PRESS_SCALE := Vector2(0.965, 0.965)

func mouse_ready(node: Node) -> void:
	if node is PanelContainer and node.name == "HintPill":
		# The forest's advice pill lies over the map (bottom left). On the phone a tap on it reaches
		# the place behind; with a mouse a click on a panel must not send the squad there.
		(node as Control).mouse_filter = Control.MOUSE_FILTER_STOP
		return
	if node is LineEdit and not node.has_meta("pc_mouse"):
		# Enter in a text field presses the window's next button (the code → «Connect», the names →
		# «Save names»), as a form on a computer does.
		node.set_meta("pc_mouse", true)
		(node as LineEdit).text_submitted.connect(submit_from.bind(node))
		return
	if not node is BaseButton or node.has_meta("pc_mouse"):
		return
	var button := node as BaseButton
	button.set_meta("pc_mouse", true)
	if button.mouse_default_cursor_shape == Control.CURSOR_ARROW:
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.button_down.connect(press_in.bind(button))
	button.button_up.connect(press_out.bind(button))

func submit_from(_text: String, field: LineEdit) -> void:
	if not is_instance_valid(field) or not ui.modal.visible or not ui.modal.is_ancestor_of(field):
		return
	var after := false
	for node in ui.modal.find_children("*", "Control", true, false):
		if node == field:
			after = true
		elif after and node is BaseButton and (node as BaseButton).is_visible_in_tree() and not (node as BaseButton).disabled:
			(node as BaseButton).pressed.emit()
			return

func press_in(button: BaseButton) -> void:
	if is_instance_valid(button) and button.scale == Vector2.ONE and not button.disabled:
		button.pivot_offset = button.size * 0.5
		button.scale = PRESS_SCALE
		button.set_meta("pc_pressed_in", true)

func press_out(button: BaseButton) -> void:
	if is_instance_valid(button) and button.has_meta("pc_pressed_in"):
		button.remove_meta("pc_pressed_in")
		if button.scale == PRESS_SCALE:
			button.scale = Vector2.ONE

# ------------------------------------------------------------------ keyboard and mouse

func typing() -> bool:
	var focused := get_viewport().gui_get_focus_owner()
	return focused is LineEdit or focused is TextEdit

func steering() -> bool:
	return is_instance_valid(ui.stage) and not ui.scene_loading and not ui.modal.visible and not typing()

func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key: int = event.keycode
	var mac_fullscreen: bool = key == KEY_F and event.ctrl_pressed and event.meta_pressed
	if key == KEY_F11 or (key == KEY_ENTER and event.alt_pressed) or (key == KEY_KP_ENTER and event.alt_pressed) or mac_fullscreen:
		toggle_fullscreen()
		get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if not steering():
			return
		match event.keycode:
			KEY_HOME:
				# Returning from the world always centres the Town Hall.
				# Repeating Home in town cycles through the wider views.
				get_viewport().set_input_as_handled()
				home_to_settlement()
		return
	# Right or middle button: drag the map (the left button drags it too, in main.gd).
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
		if event.pressed and steering() and not ui.pointer_over_ui(event.position):
			drag_button = event.button_index
			drag_last = event.position
			ui.followed_army = ""
			ui.stage.begin_direct_manipulation()
			get_viewport().set_input_as_handled()
		elif not event.pressed and event.button_index == drag_button:
			drag_button = MOUSE_BUTTON_NONE
	elif event is InputEventMouseMotion and drag_button != MOUSE_BUTTON_NONE:
		var mask: int = MOUSE_BUTTON_MASK_RIGHT if drag_button == MOUSE_BUTTON_RIGHT else MOUSE_BUTTON_MASK_MIDDLE
		if (event.button_mask & mask) == 0 or not steering():
			drag_button = MOUSE_BUTTON_NONE
			return
		ui.pc_camera_input_msec = Time.get_ticks_msec()
		ui.stage.drag_between(drag_last, event.position)
		drag_last = event.position
		get_viewport().set_input_as_handled()

func home_to_settlement() -> void:
	var from_city: bool = ui.map_name == "city"
	if not from_city:
		await ui.show_scene("city")
		if ui.map_name != "city":
			return
	ui.center_city(from_city)

func held(keys: Array) -> bool:
	for key: int in keys:
		if Input.is_physical_key_pressed(key):
			return true
	return false

func _process(delta: float) -> void:
	if DisplayServer.get_name() != "headless":
		watch_window_place(delta)
	if not steering() or not get_window().has_focus():
		return
	var stage: Node = ui.stage
	var move := Vector2.ZERO
	if held([KEY_A, KEY_LEFT]):
		move.x -= 1.0
	if held([KEY_D, KEY_RIGHT]):
		move.x += 1.0
	if held([KEY_W, KEY_UP]):
		move.y -= 1.0
	if held([KEY_S, KEY_DOWN]):
		move.y += 1.0
	if move != Vector2.ZERO:
		ui.pc_camera_input_msec = Time.get_ticks_msec()
		ui.followed_army = ""
		var speed := PAN_SPEED * (2.0 if Input.is_key_pressed(KEY_SHIFT) else 1.0)
		# stage.pan() moves the ground the way a finger drags it: the view goes the other way.
		stage.pan(-move.normalized() * speed * minf(delta, 0.05))
	var zoom := 0.0
	if held([KEY_EQUAL, KEY_KP_ADD, KEY_PAGEUP]):
		zoom += 1.0
	if held([KEY_MINUS, KEY_KP_SUBTRACT, KEY_PAGEDOWN]):
		zoom -= 1.0
	if zoom != 0.0:
		ui.pc_camera_input_msec = Time.get_ticks_msec()
		stage.change_zoom(exp(zoom * ZOOM_RATE * minf(delta, 0.05)))
	if ui.map_name == "world":
		var turn := 0.0
		if held([KEY_Q]):
			turn -= 1.0
		if held([KEY_E]):
			turn += 1.0
		if turn != 0.0:
			ui.pc_camera_input_msec = Time.get_ticks_msec()
			ui.followed_army = ""
			stage.world_yaw = wrapf(stage.world_yaw + turn * TURN_RATE * minf(delta, 0.05), -PI, PI)

## Help lines for the «Display and controls» window.
static func control_lines() -> Array:
	return [
		[Lang.t("Камера"), Lang.t("W A S D или стрелки; правая или средняя кнопка мыши — перетащить карту")],
		[Lang.t("Масштаб"), Lang.t("Колесо мыши, + / − или Page Up / Page Down")],
		[Lang.t("Поворот карты мира"), Lang.t("Q / E")],
		[Lang.t("Выбор"), Lang.t("Левая кнопка мыши: здание, отряд, цель; перетаскивание — сдвиг карты")],
		[Lang.t("К поселению"), "%s · %s → %s → %s" % [Lang.t("Home"), Lang.t("Ратуша"), Lang.t("Поселение"), Lang.t("Долина")]],
		[Lang.t("Закрыть окно"), Lang.t("Esc")],
		[Lang.t("Полный экран"), Lang.t("F11 или Alt+Enter (на Mac: Cmd+Ctrl+F)")],
	]
