extends Node
## DRENOVAR trailer — camera operator and player for the published PC build (never shipped).
##
## Runs inside the release executable (DRENOVAR.exe of desktop-v0.6.0-b1032-pc4) with Movie Maker. The
## release template ignores `-s`, so it is started the standard Godot way for exported games: an
## override.cfg beside the executable names trailer_boot.tscn (this script) as the main scene; the
## executable and DRENOVAR.pck stay byte-identical to the release.
##   DRENOVAR.exe --rendering-driver vulkan --fixed-fps 60 --write-movie Z:/…/session/take.png \
##     -- --server=http://127.0.0.1:8802 --session=Z:/…/session --shots=a,b,c
## It boots the game's own main scene against the trailer test realm (trailer-server.mjs), plays the
## shots listed in --shots, and writes REC_ON / REC_OFF marks (PNG indices) to <session>/marks.txt;
## frame_keeper.py deletes everything outside the marked ranges while it runs. Input goes through
## Input.parse_input_event, the path the window's own mouse and keyboard events take (as the build's
## autopilot src/pc/pc_autoplay.gd does). The clock is frame-locked (see trailer_main.gd).

var FPS := 60.0           # --fps (must match --fixed-fps)
var FRAME_MS := 1000.0 / 60.0

var args := {}
var game: Node
var session := ""
var marks_path := ""
var vms := -1.0               # virtual realm time (ms); < 0 = wall clock
var clock_rate := 1.0         # virtual ms per frame = FRAME_MS * clock_rate
var clock_http: HTTPRequest
var clock_sent := 0.0
var clock_busy := false
var recording := ""
var rec_frames := 0
var mouse := Vector2(-1, -1)
var mask := 0
var frame_no := 0
var shot_log: Array = []

var root: Window

func _ready() -> void:
	root = get_tree().root
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and "=" in a:
			args[a.trim_prefix("--").get_slice("=", 0)] = a.substr(a.find("=") + 1)
		elif a.begins_with("--"):
			args[a.trim_prefix("--")] = "1"
	session = String(args.get("session", ""))
	FPS = float(args.get("fps", "60"))
	FRAME_MS = 1000.0 / FPS
	marks_path = session.path_join("marks.txt")
	get_tree().process_frame.connect(_on_frame)
	call_deferred("run")

func log_line(text: String) -> void:
	var line := "DIRECTOR %.1fs f%d %s" % [Time.get_ticks_msec() / 1000.0, frame_no, text]
	print(line)
	shot_log.append(line)

# ------------------------------------------------------------------ clock

var beat_ms := 0

func _on_frame() -> void:
	frame_no += 1
	if Time.get_ticks_msec() - beat_ms > 60000:
		beat_ms = Time.get_ticks_msec()
		print("DIRECTOR heartbeat f%d vms %d rec %s render %s" % [frame_no, int(vms), recording, str(RenderingServer.render_loop_enabled)])
		var views: Array = []
		for v in root.find_children("*", "SubViewport", true, false):
			var sv := v as SubViewport
			if sv.render_target_update_mode != SubViewport.UPDATE_DISABLED:
				views.append("%s %s mode%d 3d%s" % [str(sv.get_path()).right(60), str(sv.size), sv.render_target_update_mode, str(not sv.disable_3d)])
		print("DIRECTOR subviewports: ", "; ".join(views))
	if vms >= 0.0:
		vms += FRAME_MS * clock_rate
		apply_clock()
	if not recording.is_empty():
		rec_frames += 1

func apply_clock() -> void:
	if not is_instance_valid(game):
		return
	game.virtual_ms = vms
	var forest: Variant = game.get("forest_game")
	if forest is Node and is_instance_valid(forest) and forest.get("client") != null:
		forest.client.manual_clock_ms = vms
	if not args.has("offline") and not clock_busy and absf(vms - clock_sent) >= FRAME_MS * 0.5:
		post_clock(vms)

func post_clock(ms: float) -> void:
	clock_busy = true
	clock_sent = ms
	var err := clock_http.request("%s/trailer/clock?time=%d" % [game.endpoint, int(ms)])
	if err != OK:
		clock_busy = false
		log_line("clock post error %d" % err)

func _on_clock_done(r: int, c: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
	clock_busy = false
	if r != HTTPRequest.RESULT_SUCCESS or c != 200:
		log_line("clock post failed: result %d code %d" % [r, c])

## One HTTP call to the test realm with a wall-clock timeout; returns [result, code, body text].
func http(path: String, method := HTTPClient.METHOD_GET, body := "") -> Array:
	var h := HTTPRequest.new()
	h.timeout = 20.0
	root.add_child(h)
	var err := h.request(game.endpoint + path, PackedStringArray(["Content-Type: application/json"]), method, body)
	if err != OK:
		h.queue_free()
		return [-1, 0, ""]
	var result: Array = await h.request_completed
	h.queue_free()
	return [result[0], result[1], result[3].get_string_from_utf8()]

## Puts both clocks on the realm's current time and from then on moves them per frame.
func start_virtual_clock() -> void:
	var result: Array = await http("/trailer/clock")
	log_line("clock probe: result %d code %d body %s" % [result[0], result[1], String(result[2]).left(120)])
	var parsed: Variant = JSON.parse_string(String(result[2]))
	vms = float(parsed.now) if parsed is Dictionary else game.server_time()
	await sync_clock_now()
	log_line("virtual clock on at %d" % int(vms))

## Jumps the virtual time forward (both sides) and refreshes the state from the realm.
func jump_to(ms: float) -> void:
	if ms <= vms:
		return
	var rate := clock_rate
	clock_rate = 0.0          # realm time stands still while the jump is being made
	vms = ms
	await sync_clock_now()
	log_line("jump: clocks at %d" % int(vms))
	await refresh_state()
	log_line("jump: state refreshed")
	clock_rate = rate

func sync_clock_now() -> void:
	for i in 60:
		if not clock_busy:
			break
		await get_tree().process_frame
	var result: Array = await http("/trailer/clock?time=%d" % int(vms))
	if result[0] != HTTPRequest.RESULT_SUCCESS:
		log_line("clock sync failed: result %d code %d" % [result[0], result[1]])
	clock_sent = vms
	game.virtual_ms = vms

## A full state from the realm, accepted the way the game accepts its own polls (main.accept).
func refresh_state() -> void:
	var rate := clock_rate
	clock_rate = 0.0
	var result: Array = await http("/api/state")
	var parsed: Variant = JSON.parse_string(String(result[2])) if result[0] == HTTPRequest.RESULT_SUCCESS else null
	if parsed is Dictionary and parsed.has("city"):
		game.accept(parsed)
	else:
		log_line("state refresh failed: result %d code %d" % [result[0], result[1]])
	await frames(2)
	clock_rate = rate

func realm_post(path: String, body: Variant = null) -> Dictionary:
	var result: Array = await http(path, HTTPClient.METHOD_POST, "" if body == null else JSON.stringify(body))
	var parsed: Variant = JSON.parse_string(String(result[2])) if not String(result[2]).is_empty() else {}
	return parsed if parsed is Dictionary else {}

# ------------------------------------------------------------------ time helpers (game time = frames)

func frames(n := 1) -> void:
	for i in n:
		await get_tree().process_frame

func seconds(s: float) -> void:
	await frames(int(round(s * FPS)))

## Waits (in rendered frames) until the condition holds; `limit` in frames. Not for recording time.
func until(condition: Callable, limit := 3600) -> bool:
	for i in limit:
		if condition.call():
			return true
		await get_tree().process_frame
	return condition.call()

# ------------------------------------------------------------------ recording marks

func newest_png() -> int:
	var newest := -1
	var dir := DirAccess.open(session)
	if dir == null:
		return -1
	for f in dir.get_files():
		if f.begins_with("take") and f.ends_with(".png"):
			newest = maxi(newest, int(f.trim_prefix("take").trim_suffix(".png")))
	return newest

func mark(text: String) -> void:
	var f := FileAccess.open(marks_path, FileAccess.READ_WRITE) if FileAccess.file_exists(marks_path) else FileAccess.open(marks_path, FileAccess.WRITE)
	f.seek_end()
	f.store_line(text)
	f.close()

func rec_on(take: String, warm := 4) -> void:
	capture_profile()
	render(true)
	await frames(warm)   # first frames at the capture size: pipelines, streaming
	recording = take
	rec_frames = 0
	# This frame's image is written after it is drawn: index = newest on disk + 1.
	var first := newest_png() + 1
	mark("REC_ON %s %d vms=%d" % [take, first, int(vms)])
	log_line("REC_ON %s png %d" % [take, first])

func rec_off() -> void:
	var after := newest_png() + 1
	mark("REC_OFF %s %d frames=%d" % [recording, after, rec_frames])
	log_line("REC_OFF %s png %d (%d frames)" % [recording, after, rec_frames])
	recording = ""
	render(false)

# ------------------------------------------------------------------ input (the window's own event path)

func to_window(canvas: Vector2) -> Vector2:
	return root.get_final_transform() * canvas

func push_motion(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	e.relative = at - mouse if mouse.x >= 0 else Vector2.ZERO
	e.button_mask = mask
	mouse = at
	Input.parse_input_event(e)

func move_to(canvas: Vector2, steps := 8) -> void:
	var target := to_window(canvas)
	var from := mouse if mouse.x >= 0 else target
	for i in steps:
		var k := float(i + 1) / steps
		push_motion(from.lerp(target, k * k * (3.0 - 2.0 * k)))
		await frames(1)

func button_event(button: MouseButton, down: bool) -> void:
	var bit := 1 << (int(button) - 1)
	mask = (mask | bit) if down else (mask & ~bit)
	var e := InputEventMouseButton.new()
	e.position = mouse
	e.global_position = mouse
	e.button_index = button
	e.pressed = down
	e.button_mask = mask
	Input.parse_input_event(e)

func click(canvas: Vector2, steps := 8) -> void:
	await move_to(canvas, steps)
	await frames(3)
	button_event(MOUSE_BUTTON_LEFT, true)
	await frames(5)
	button_event(MOUSE_BUTTON_LEFT, false)
	await frames(2)

func key(keycode: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.physical_keycode = keycode
	e.pressed = true
	Input.parse_input_event(e)
	await frames(2)
	var u := InputEventKey.new()
	u.keycode = keycode
	u.physical_keycode = keycode
	u.pressed = false
	Input.parse_input_event(u)
	await frames(1)

func named(control_name: String) -> Control:
	for node in root.find_children(control_name, "Control", true, false):
		if (node as Control).is_visible_in_tree():
			return node
	return null

func button_with(text: String) -> BaseButton:
	for node in root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if b.is_visible_in_tree() and b.get("text") != null and String(b.get("text")).strip_edges() == text:
			return b
	return null

func control_center(c: Control) -> Vector2:
	return c.get_global_transform_with_canvas() * (c.size * 0.5)

## Clicks a control once it stands still on screen (windows slide/fade in).
func click_control(c: Control, steps := 10) -> bool:
	if c == null:
		return false
	var last := Vector2.INF
	var still := 0
	for i in 90:
		if not is_instance_valid(c):
			return false
		var at := control_center(c)
		still = still + 1 if at.distance_to(last) < 0.5 else 0
		last = at
		if still >= 3:
			break
		await frames(1)
	await click(control_center(c), steps)
	return true

func click_named(control_name: String, limit := 120) -> bool:
	await until(func(): return named(control_name) != null, limit)
	return await click_control(named(control_name))

func click_text(text: String, limit := 120) -> bool:
	await until(func(): return button_with(text) != null, limit)
	return await click_control(button_with(text))

func park_mouse() -> void:
	# The OS pointer is not part of the frame; the game's hover state is: keep it off the action.
	await move_to(Vector2(root.get_visible_rect().size.x - 4, 4), 2)

# ------------------------------------------------------------------ camera

func stage() -> Node:
	return game.stage

func cam_set(target: Vector3, zoom: float, yaw := INF) -> void:
	var s: Node = stage()
	game.followed_army = ""
	s.target = target
	s.zoom = zoom
	if yaw != INF and s.get("world_yaw") != null:
		s.world_yaw = yaw
	s.update_camera(0.0, true)

## Smooth camera move over `dur` seconds of game time (smootherstep), drawn frame by frame.
func cam_move(to_target: Vector3, to_zoom: float, dur: float, to_yaw := INF) -> void:
	var s: Node = stage()
	var a_t: Vector3 = s.target
	var a_z: float = s.zoom
	var a_y: float = s.world_yaw if s.get("world_yaw") != null else 0.0
	var b_y: float = a_y if to_yaw == INF else to_yaw
	var n := maxi(1, int(round(dur * FPS)))
	for i in n:
		var k := float(i + 1) / n
		k = k * k * k * (k * (k * 6.0 - 15.0) + 10.0)
		game.followed_army = ""
		s.target = a_t.lerp(to_target, k)
		s.zoom = lerpf(a_z, to_zoom, k)
		if s.get("world_yaw") != null:
			s.world_yaw = lerp_angle(a_y, b_y, k)
		s.update_camera(0.0, true)
		await frames(1)

func hud(on: bool) -> void:
	game.hud.visible = on

## Drawing on/off: set-up frames are not drawn (a CPU frame costs seconds), recorded frames are.
func render(on: bool) -> void:
	RenderingServer.render_loop_enabled = on
	if args.has("plain_setup"):
		return
	# Godot 4.6 still draws the viewports while resources are uploading (a scene being built, world
	# tiles streaming), whatever the render loop says: set-up frames skip the 3D pass altogether.
	root.disable_3d = not on
	# … and even the 2D layer of a 1920x1080 window costs seconds per frame on this CPU renderer (screen
	# blurs, vignettes): set-up frames run in a 192x108 window (same 1366x768 canvas, same layout).
	var full := Vector2i(int(args.get("width", "1920")), int(args.get("height", "1080")))
	var size := full if on else full / 10
	if root.size != size:
		root.size = size

## The capture look: the game's own level (--level, default balanced), then --aa=smaa replaces MSAA with
## SMAA and --scale3d=<0.5..1> draws the 3D at that share of 1920x1080 with FSR 1.0 upscaling.
func capture_profile() -> void:
	var g: Node = root.find_child("PcGraphics", true, false)
	if g != null:
		g.set_level(String(args.get("level", "balanced")))
	if String(args.get("aa", "")) == "smaa":
		root.msaa_3d = Viewport.MSAA_DISABLED
		root.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	var scale := float(args.get("scale3d", "1.0"))
	if scale < 0.999:
		root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		root.scaling_3d_scale = scale
		root.fsr_sharpness = 0.3
	else:
		root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		root.scaling_3d_scale = 1.0

## A look at the current frame without recording (dry runs): draws one frame and saves it.
func snapshot(label: String) -> void:
	var was := RenderingServer.render_loop_enabled
	capture_profile()
	render(true)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_jpg(session.path_join("snap_%04d_%s.jpg" % [frame_no, label]), 0.85)
	render(was)

# ------------------------------------------------------------------ boot

func run() -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(int(args.get("width", "1920")), int(args.get("height", "1080")))
	root.position = Vector2i.ZERO
	var scene: Node = load("res://main.tscn").instantiate()
	scene.set_script(load(String(args.get("main", ""))))
	game = scene
	if args.has("offline"):
		# Fixture-fed, as the build's own QA movies do: an unreachable loopback endpoint, so accept()
		# takes the shipped forest states and nothing reaches any server.
		game.endpoint = "http://127.0.0.1:9"
		game.loopback = true
	root.add_child(game)
	clock_http = HTTPRequest.new()
	root.add_child(clock_http)
	clock_http.request_completed.connect(_on_clock_done)
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Music"), true)   # the trailer has its own score
	log_line("booting; window %s" % str(root.size))
	var offline := args.has("offline")
	await until(func(): return (game.launch_done or offline) and is_instance_valid(game.stage) and not game.scene_loading, 100000)
	log_line("settlement ready; window %s canvas %s" % [str(root.size), str(root.get_visible_rect().size)])
	AudioServer.set_bus_mute(AudioServer.get_bus_index("Music"), true)
	capture_profile()
	render(false)
	if not args.has("offline"):
		await start_virtual_clock()
	var Shots = load(String(args.get("shots_script", "")))
	var shots: Node = Shots.new(self)
	root.add_child(shots)
	for name in String(args.get("shots", "")).split(",", false):
		log_line("shot %s: begin" % name)
		await shots.call(name)
		if not recording.is_empty():
			rec_off()
		log_line("shot %s: end" % name)
	var f := FileAccess.open(session.path_join("director-log.txt"), FileAccess.WRITE)
	f.store_string("\n".join(shot_log) + "\n")
	f.close()
	mark("END")
	await frames(2)
	get_tree().quit(0)
