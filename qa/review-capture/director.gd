extends Node
## Capture director of the gameplay trailer. Loaded into the released game as an autoload (an
## override.cfg next to the executable, written by run.sh); the game itself is untouched and runs
## its normal main scene against the capture realm (server.mjs).
##
## It plays the client the way a player does: a drawn pointer moves over the screen, and every
## press goes through Input.parse_input_event (the path the window's own mouse events take). It
## also steps the frame clock (vclock.c), moves the camera for the cinematic shots, and writes the
## list of takes (frame ranges of the movie the engine records with --write-movie).
##
## Environment: TRAILER_SCENE (file name in scenes/), TRAILER_OUT (folder for takes.json, shots),
## TRAILER_FPS (must equal --fixed-fps), VCLOCK_FILE, TRAILER_DEBUG=1 (frame number on screen).

const Lang = preload("res://src/i18n/loc.gd")

var fps := 30.0
var frame := 0                 # _process calls so far; movie frame index of the frame being drawn = frame - 1
var jump_ns := 0
var capture_epoch := 1796288400000.0
var clock: FileAccess
var game: Node
var out_dir := ""
var here := ""
var takes: Array = []
var open_take := {}
var marks: Array = []
var fast := false
var layer: CanvasLayer
var pointer: Pointer
var debug_label: Label
var mouse := Vector2(-1, -1)   # canvas units
var mask := 0
var finished := false
var cam_job := {}
var headless_pause := 0
var sparse := 0
var sounds: Array = []         # every sound the game played: {frame, stem, file, take}
var sound_last: Variant = null

class Pointer extends Control:
	var held := false
	var ripple := -1.0          # seconds since the last press, < 0 none
	var size_k := 1.0
	func _draw() -> void:
		var k := size_k
		if ripple >= 0.0 and ripple < 0.45:
			var t := ripple / 0.45
			draw_arc(Vector2.ZERO, (6.0 + 22.0 * t) * k, 0, TAU, 48, Color(1.0, 0.89, 0.63, (1.0 - t) * 0.9), 2.2 * k, true)
		if held:
			draw_circle(Vector2.ZERO, 11.0 * k, Color(0.95, 0.71, 0.28, 0.30))
		var p := PackedVector2Array([Vector2.ZERO, Vector2(0, 21), Vector2(5, 16.4), Vector2(8.6, 24.6), Vector2(12.2, 23), Vector2(8.6, 15), Vector2(15.6, 15)])
		for i in p.size():
			p[i] *= k
		var shadow := PackedVector2Array()
		for q in p:
			shadow.append(q + Vector2(1.6, 2.2) * k)
		draw_colored_polygon(shadow, Color(0, 0, 0, 0.35))
		draw_colored_polygon(p, Color.WHITE)
		p.append(p[0])
		draw_polyline(p, Color("#1d211d"), 1.5 * k, true)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -100000
	here = (get_script() as Script).resource_path.get_base_dir()
	out_dir = env("TRAILER_OUT", "user://trailer")
	fps = float(env("TRAILER_FPS", "30"))
	DirAccess.make_dir_recursive_absolute(out_dir.path_join("shots"))
	var path := env("VCLOCK_FILE", "")
	if not path.is_empty():
		clock = FileAccess.open(path, FileAccess.READ_WRITE)
		if clock != null:
			clock.seek(0)
			clock.store_64(1)
			clock.store_64(0)
			clock.flush()
	sparse = int(env("TRAILER_SPARSE", "0"))
	if DisplayServer.get_name() == "headless":
		headless_pause = int(env("TRAILER_HEADLESS_MS", "12"))
	layer = CanvasLayer.new()
	layer.layer = 127
	add_child(layer)
	pointer = Pointer.new()
	pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pointer.visible = false
	pointer.size_k = float(env("TRAILER_POINTER", "1.15"))
	layer.add_child(pointer)
	if env("TRAILER_DEBUG", "") == "1":
		debug_label = Label.new()
		debug_label.position = Vector2(8, 300)
		debug_label.add_theme_font_size_override("font_size", 22)
		debug_label.add_theme_color_override("font_color", Color.YELLOW)
		layer.add_child(debug_label)
	RenderingServer.frame_pre_draw.connect(before_draw)
	say("director ready, scene %s, fps %s, clock %s" % [env("TRAILER_SCENE", "-"), fps, clock != null])
	run.call_deferred()

static func env(key: String, fallback: String) -> String:
	var value := OS.get_environment(key)
	return fallback if value.is_empty() else value

func _process(delta: float) -> void:
	frame += 1
	write_clock()
	# A headless rehearsal steps frames in microseconds; the realm answers in real milliseconds.
	# A short real pause per frame keeps requests inside a film frame or two, as in a rendered run.
	if headless_pause > 0:
		OS.delay_msec(headless_pause)
	var music := AudioServer.get_bus_index("Music")
	if music >= 0 and env("TRAILER_MUSIC", "") != "1":
		AudioServer.set_bus_mute(music, true)
	if pointer.ripple >= 0.0:
		pointer.ripple += delta
		pointer.queue_redraw()
	if debug_label != null:
		debug_label.text = "f %d  (movie %d)%s" % [frame, frame - 1, "  TAKE " + str(open_take.get("name", "")) if not open_take.is_empty() else ""]
	if not cam_job.is_empty():
		step_camera()
	log_sounds()

## The game's own record of what it played (Sound.trace), copied with movie frame numbers: the
## edit lines cuts up with axe blows and roars, and the credits list only what was heard.
func log_sounds() -> void:
	var sound: Node = get_tree().root.get_node_or_null("Sound")
	if sound == null:
		return
	var trace: Array = sound.trace
	if trace.is_empty():
		return
	var start := 0
	if sound_last != null:
		start = trace.size()
		for i in range(trace.size() - 1, -1, -1):
			if is_same(trace[i], sound_last):
				start = i + 1
				break
			if i == 0:
				start = 0
	for i in range(start, trace.size()):
		var row: Dictionary = trace[i]
		sounds.append({"frame": frame - 1, "stem": row.get("stem", ""), "file": str(row.get("file", "")).get_file(), "bus": row.get("bus", ""), "take": open_take.get("name", "")})
	sound_last = trace[-1]

func write_clock() -> void:
	if clock == null:
		return
	clock.seek(8)
	clock.store_64(int(round(frame * 1.0e9 / fps)) + jump_ns)
	clock.flush()
	if env("TRAILER_PORTABLE_CLOCK", "") == "1" and is_instance_valid(game) and game.get("clock_ready"):
		var offset := capture_epoch + frame * 1000.0 / fps + jump_ns / 1.0e6 - Time.get_unix_time_from_system() * 1000.0
		game.server_offset = offset
		game.clock_target = offset

# ------------------------------------------------------------------ log, time

func say(text: String) -> void:
	print("DIR f=%d %s" % [frame, text])

func frames(count := 1) -> void:
	for i in maxi(count, 0):
		await get_tree().process_frame

func secs(value: float) -> void:
	await frames(int(round(value * fps)))

## Waits (in film time) until `condition` holds; false on timeout.
func until(condition: Callable, timeout := 30.0) -> bool:
	var left := int(timeout * fps)
	while left > 0:
		if condition.call():
			return true
		await get_tree().process_frame
		left -= 1
	return bool(condition.call())

## A jump cut in time: the frame clock (the game's and the realm's) skips ahead.
func jump(seconds: float) -> void:
	jump_ns += int(seconds * 1.0e9)
	write_clock()
	say("clock jump +%.1f s" % seconds)

# ------------------------------------------------------------------ takes

## Frames between takes are not used: the 3D pass is switched off there, so waiting is cheap.
func set_fast(on: bool) -> void:
	if env("TRAILER_NOFAST", "") == "1":
		on = false
	fast = on
	if on:
		get_viewport().disable_3d = true
	elif is_instance_valid(game):
		# Back to what the game wants: a full-screen window keeps the settlement's 3D pass off.
		get_viewport().disable_3d = game.modal.visible and game.modal_layout == "full"
	else:
		get_viewport().disable_3d = false

## The game switches the settlement's 3D pass itself when its windows open and close
## (main.cover_city); between takes the director keeps it off whatever the game last set.
func before_draw() -> void:
	if fast:
		get_viewport().disable_3d = true
	elif sparse > 0:
		get_viewport().disable_3d = frame % sparse != 0

func take(take_name: String, preroll := 3) -> void:
	if not open_take.is_empty():
		cut()
	set_fast(false)
	await frames(preroll)
	open_take = {"name": take_name, "from": frame - 1}
	say("TAKE %s from movie frame %d" % [take_name, frame - 1])

func cut(go_fast := true) -> void:
	if open_take.is_empty():
		return
	open_take["to"] = frame - 2      # the last frame fully drawn before this call
	takes.append(open_take)
	say("CUT %s frames %d..%d (%.2f s)" % [open_take.name, open_take.from, open_take.to, (open_take.to - open_take.from + 1) / fps])
	open_take = {}
	save_takes()
	if go_fast:
		set_fast(true)

## A named moment inside a take (an axe blow, a click) for the edit and the sound mix.
func mark(label: String) -> void:
	marks.append({"label": label, "frame": frame - 1, "take": open_take.get("name", "")})
	say("MARK %s at movie frame %d" % [label, frame - 1])
	save_takes()

func save_takes() -> void:
	var file := FileAccess.open(out_dir.path_join("takes.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"fps": fps, "scene": env("TRAILER_SCENE", ""), "frames": frame, "takes": takes, "marks": marks, "sounds": sounds, "finished": finished}, "  "))
		file.close()

func shot(label: String) -> void:
	sparse = int(env("TRAILER_SPARSE", "0"))
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	if image != null:
		image.save_png(out_dir.path_join("shots/%s.png" % label))
		say("shot %s" % label)

# ------------------------------------------------------------------ pointer

func to_window(canvas: Vector2) -> Vector2:
	return get_viewport().get_final_transform() * canvas

func canvas_size() -> Vector2:
	return get_viewport().get_visible_rect().size

func push_motion(canvas: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	var at := to_window(canvas)
	var before := to_window(mouse) if mouse.x >= 0 else at
	event.position = at
	event.global_position = at
	event.relative = at - before
	event.button_mask = mask
	mouse = canvas
	pointer.position = canvas
	Input.parse_input_event(event)

func show_pointer(at: Vector2) -> void:
	pointer.visible = true
	push_motion(at)

func hide_pointer() -> void:
	pointer.visible = false
	# Parked outside the window so nothing stays hovered.
	push_motion(Vector2(-50, -50))
	mouse = Vector2(-1, -1)

## Moves the pointer like a hand on a mouse: an eased, slightly curved path.
func move(to: Vector2, duration := -1.0) -> void:
	if mouse.x < 0:
		show_pointer(to)
		await frames(1)
		return
	pointer.visible = true
	var from := mouse
	var distance := from.distance_to(to)
	if duration < 0.0:
		duration = clampf(0.22 + distance / 1500.0, 0.28, 0.85)
	var steps := maxi(2, int(round(duration * fps)))
	var bend := (to - from).orthogonal().normalized() * minf(distance * 0.07, 26.0)
	var middle := (from + to) * 0.5 + bend
	for i in steps:
		var t := float(i + 1) / steps
		var s := t * t * t * (10.0 + t * (-15.0 + 6.0 * t))
		var a := from.lerp(middle, s)
		var b := middle.lerp(to, s)
		push_motion(a.lerp(b, s))
		await frames(1)

func button_event(button: MouseButton, down: bool) -> void:
	var bit := 1 << (int(button) - 1)
	mask = (mask | bit) if down else (mask & ~bit)
	var event := InputEventMouseButton.new()
	var at := to_window(mouse)
	event.position = at
	event.global_position = at
	event.button_index = button
	event.pressed = down
	event.button_mask = mask
	Input.parse_input_event(event)
	if button == MOUSE_BUTTON_LEFT:
		pointer.held = down
		if down:
			pointer.ripple = 0.0
		pointer.queue_redraw()

## Click at a canvas point: travel, a short rest, press, release.
func click(at: Vector2, duration := -1.0, rest := 0.12) -> void:
	await move(at, duration)
	await secs(rest)
	button_event(MOUSE_BUTTON_LEFT, true)
	await frames(3)
	button_event(MOUSE_BUTTON_LEFT, false)
	await frames(2)

func drag(from: Vector2, to: Vector2, duration := 0.8, button := MOUSE_BUTTON_LEFT) -> void:
	await move(from)
	await frames(2)
	button_event(button, true)
	await frames(2)
	var steps := maxi(2, int(round(duration * fps)))
	for i in steps:
		var t := float(i + 1) / steps
		var s := t * t * (3.0 - 2.0 * t)
		push_motion(from.lerp(to, s))
		await frames(1)
	await frames(2)
	button_event(button, false)
	await frames(2)

func wheel(up: bool, notches := 1, gap := 0.1) -> void:
	for i in notches:
		var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		button_event(b, true)
		button_event(b, false)
		await secs(gap)

func key(keycode: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = down
		Input.parse_input_event(event)
		await frames(2)

# ------------------------------------------------------------------ finding the interface

func center_of(control: Control) -> Vector2:
	return control.get_global_transform_with_canvas() * (control.size * 0.5)

func named(control_name: String) -> Control:
	for node in get_tree().root.find_children(control_name, "Control", true, false):
		if (node as Control).is_visible_in_tree() and not layer.is_ancestor_of(node):
			return node
	return null

func button_with(text: String) -> BaseButton:
	var best: BaseButton = null
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if not b.is_visible_in_tree() or b.disabled:
			continue
		var caption := str(b.get("text")) if b.get("text") != null else ""
		for value in [caption, b.tooltip_text]:
			if value == text:
				return b
			if best == null and not value.is_empty() and value.begins_with(text):
				best = b
	return best

## Waits until a control stands still on screen (windows scale and slide in), then clicks it.
func click_control(control: Control, offset := Vector2.ZERO, duration := -1.0) -> bool:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		say("click_control: nothing to click")
		return false
	var last := Vector2.INF
	var still := 0
	for i in int(3.0 * fps):
		if not is_instance_valid(control):
			return false
		var now_at := center_of(control)
		still = still + 1 if now_at.distance_to(last) < 0.5 else 0
		last = now_at
		if still >= 3:
			break
		await frames(1)
	var fired := [false]
	var on_pressed := func(): fired[0] = true
	if control is BaseButton:
		control.pressed.connect(on_pressed)
	await click(center_of(control) + offset, duration)
	if control is BaseButton and is_instance_valid(control):
		control.pressed.disconnect(on_pressed)
		if not fired[0]:
			var under := get_viewport().gui_get_hovered_control()
			say("click on %s did not press it (disabled %s, under %s)" % [control.name, (control as BaseButton).disabled, under.get_path() if under != null else "nothing"])
			return false
	return true

func click_named(control_name: String, timeout := 10.0) -> bool:
	await until(func(): return named(control_name) != null, timeout)
	return await click_control(named(control_name))

func click_text(text: String, timeout := 10.0) -> bool:
	await until(func(): return button_with(text) != null, timeout)
	var control := button_with(text)
	if control == null:
		say("no button «%s»" % text)
		dump()
		return false
	return await click_control(control)

## What is on screen: for writing scenes.
func dump(limit := 60) -> void:
	say("DUMP map=%s modal=%s title=«%s» canvas=%s" % [game.map_name, game.modal.visible, game.modal_title.text if game.modal_title != null else "", canvas_size()])
	var count := 0
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if not b.is_visible_in_tree() or layer.is_ancestor_of(b):
			continue
		var caption := str(b.get("text")) if b.get("text") != null else ""
		print("  BTN %s%s «%s» tip«%s» %s  %s" % [b.name, " (off)" if b.disabled else "", caption, b.tooltip_text, Rect2i(b.get_global_rect()), b.get_parent().name])
		count += 1
		if count >= limit:
			break
	if game.modal.visible:
		count = 0
		for node in game.modal.find_children("*", "Label", true, false):
			var l := node as Label
			if l.is_visible_in_tree() and not l.text.strip_edges().is_empty():
				print("  LBL %s «%s» %s" % [l.name, l.text.replace("\n", " / ").left(110), Rect2i(l.get_global_rect())])
				count += 1
				if count >= limit:
					break

# ------------------------------------------------------------------ camera

func stage() -> Node:
	return game.stage

func screen_of(position: Vector3) -> Vector2:
	return game.stage.camera.unproject_position(position)

## Smooth camera move: stage.target and stage.zoom are driven every frame for `duration` seconds.
## ease: "inout" (smootherstep), "out" (decelerate), "linear".
func camera_to(target: Vector3, zoom: float, duration: float, ease_kind := "inout", wait := true) -> void:
	var s: Node = game.stage
	cam_job = {"from_target": s.target, "from_zoom": s.zoom, "target": target, "zoom": zoom, "t": 0.0, "duration": maxf(duration, 0.001), "ease": ease_kind}
	if wait:
		await until(func(): return cam_job.is_empty(), duration + 2.0)

func camera_set(target: Vector3, zoom: float) -> void:
	cam_job = {}
	var s: Node = game.stage
	s.target = target
	s.zoom = zoom
	s.commit_direct_manipulation()

## The game glides the camera onto a fight by itself (main.focus_fight) and follows a tapped army.
## Scripted shots hold the camera themselves.
func own_camera(on: bool) -> void:
	var s: Node = game.stage
	var handler := Callable(game, "focus_fight")
	if on and s.fight_started.is_connected(handler):
		s.fight_started.disconnect(handler)
	elif not on and not s.fight_started.is_connected(handler):
		s.fight_started.connect(handler)
	if on:
		game.followed_army = ""

## Cinematic shots: the HUD off (the scene itself stays the game's).
func hud(on: bool) -> void:
	game.hud.visible = on

func step_camera() -> void:
	if not is_instance_valid(game) or not is_instance_valid(game.stage):
		cam_job = {}
		return
	var s: Node = game.stage
	cam_job.t += 1.0 / fps
	var t := clampf(cam_job.t / cam_job.duration, 0.0, 1.0)
	var k := t
	match cam_job.ease:
		"inout": k = t * t * t * (10.0 + t * (-15.0 + 6.0 * t))
		"out": k = 1.0 - pow(1.0 - t, 3.0)
		"in": k = t * t
	s.target = (cam_job.from_target as Vector3).lerp(cam_job.target, k)
	# Zoom reads as a constant-speed dolly when it is interpolated in the log domain.
	s.zoom = exp(lerpf(log(cam_job.from_zoom), log(cam_job.zoom), k))
	s.commit_direct_manipulation()
	if t >= 1.0:
		cam_job = {}

# ------------------------------------------------------------------ realm

func post(path: String, body: Variant = null) -> Dictionary:
	var client := HTTPRequest.new()
	add_child(client)
	client.request(game.endpoint + path, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST,
		"" if body == null else JSON.stringify(body))
	var result: Array = await client.request_completed
	client.queue_free()
	var parsed: Variant = JSON.parse_string(result[3].get_string_from_utf8()) if not result[3].is_empty() else {}
	return parsed if parsed is Dictionary else {}

## Edits the capture settlement (server.mjs /cap/player) and reads the new state into the game.
func realm(ops: Array) -> void:
	await until(func(): return not game.busy, 30.0)
	var answer := await post("/cap/player", {"ops": ops})
	if not answer.get("ok", false):
		say("realm edit failed: %s" % str(answer))
	await refresh()

func refresh() -> void:
	await until(func(): return not game.busy, 30.0)
	var response: Dictionary = await game.request("state")
	if response.has("city"):
		game.accept(response)
	await frames(2)

# ------------------------------------------------------------------ run

func run() -> void:
	set_fast(true)
	var ok := await until(func():
		game = get_tree().root.get_node_or_null("Drenovar")
		return game != null and game.get("launch_done") and is_instance_valid(game.get("stage")) and not game.get("scene_loading"), 600.0)
	say("game ready %s: player %s, map %s, endpoint %s, loopback %s" % [ok, game.player_id if game != null else "-", game.map_name if game != null else "-", game.endpoint if game != null else "-", game.loopback if game != null else "-"])
	if not ok:
		get_tree().quit(2)
		return
	await frames(20)
	var story: Variant = game.get("story_flow")
	if story != null and story.get("intro") != null and is_instance_valid(story.intro) and story.intro.has_method("skip"):
		say("story intro on screen: skipped")
		story.intro.skip()
		await frames(5)
	# The software rasterizer pays ~40 % of a frame for anisotropic filtering, with no visible gain at
	# the settlement camera's angle (compared on stills); everything else is the game's «balanced» preset.
	if env("TRAILER_ANISO", "0") == "0":
		get_viewport().anisotropic_filtering_level = Viewport.ANISOTROPY_DISABLED
	var scene_name := env("TRAILER_SCENE", "")
	var script: Variant = load(here.path_join("scenes/%s.gd" % scene_name)) if not scene_name.is_empty() else null
	if script == null:
		say("no scene «%s»" % scene_name)
		get_tree().quit(2)
		return
	var scene: RefCounted = script.new()
	await scene.run(self)
	if not open_take.is_empty():
		cut(false)
	finished = true
	save_takes()
	say("scene done, %d takes" % takes.size())
	await frames(2)
	get_tree().quit(0)
