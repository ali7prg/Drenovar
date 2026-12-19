extends Node
## Autopilot for the PC builds' acceptance runs: plays the main route the way a player does, with
## mouse and keyboard events pushed through Input.parse_input_event (the same path the window's
## own events take: viewport stretch, GUI hit testing, _unhandled_input), and measures every frame.
##
## Only created when the game is started with the user argument --autoplay=<route>; a normal start
## never loads it. Routes:
##   full     test realm (the local server with the production server code, --server=http://127.0.0.1:N):
##            launch → settlement → camera (keys, wheel, drag) → building → troops → forest → move
##            order → guardian fight → home → world map → hunt on Velkor or Rootbreaker → battle
##   restart  the same realm after a restart: the settlement and the forest progress come back
##   live     the production server without an account: launch, account screen, camera, windows
##   tour     no server: launch, demo settlement, camera and windows only
##   accounts the windows of accounts-v1 (1033), one --autoplay-step per launch: src/pc/pc_accounts_audit.gd
##   gpu      what each graphics setting costs this graphics card (settlement, world map): src/pc/pc_gpu_audit.gd
##   buttons  test realm: every window from the HUD, the buildings and the world map, every button
##            in it clicked with the mouse (reach, press, answer time, server time, layout); see
##            src/pc/pc_button_audit.gd
## Options: --autoplay-out=<dir> (report and screenshots; default user://autoplay),
##          --autoplay-fast (test realm only: the realm clock skips walking time, /test/clock),
##          --autoplay-quit (quit when done; exit code 0 = every check passed, 3 = failures).
## Report: <out>/autoplay-<route>.json (checks, steps, frame-time segments, hitches over 50 ms).

const Lang = preload("res://src/i18n/loc.gd")
const ButtonAudit = preload("res://src/pc/pc_button_audit.gd")
const AccountsAudit = preload("res://src/pc/pc_accounts_audit.gd")
const GpuAudit = preload("res://src/pc/pc_gpu_audit.gd")

var ui: Node
var route := "full"
var out_dir := "user://autoplay"
var fast := false
var quit_when_done := false
var report := {}
var started_usec := 0
var mouse := Vector2(-1, -1)
var mask := 0
var shot_index := 0
var last_note := ""
# Frame timing: the current segment and every finished one.
var segment := ""
var segment_frames := PackedFloat32Array()
var segment_cpu := PackedFloat32Array()
var segment_started := 0
var all_frames := PackedFloat32Array()
var last_frame_usec := 0
var finished := false

static func requested() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay="):
			return arg.trim_prefix("--autoplay=")
	return ""

func _init(host: Node, route_name: String) -> void:
	ui = host
	route = route_name
	name = "PcAutoplay"
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = -1000
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay-out="):
			out_dir = arg.trim_prefix("--autoplay-out=")
		elif arg == "--autoplay-fast":
			fast = true
		elif arg == "--autoplay-quit":
			quit_when_done = true

var segment_render_cpu := PackedFloat32Array()
var segment_render_gpu := PackedFloat32Array()

func _ready() -> void:
	started_usec = Time.get_ticks_usec()
	# Render time per frame (CPU side of the renderer, GPU time from timestamp queries), so the
	# report separates the game's own work from drawing.
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	DirAccess.make_dir_recursive_absolute(out_dir)
	report = {"route": route, "build": str(ProjectSettings.get_setting("application/config/build_number", "")),
		"version": str(ProjectSettings.get_setting("application/config/version", "")),
		"platform": platform_info(), "checks": [], "failures": [], "steps": [], "segments": {}, "hitches": [],
		"screenshots": []}
	run.call_deferred()

func platform_info() -> Dictionary:
	return {"os": OS.get_name(), "os_version": OS.get_version(), "distribution": OS.get_distribution_name(),
		"cpu": OS.get_processor_name(), "cpu_threads": OS.get_processor_count(),
		"memory_mb": int(OS.get_memory_info().get("physical", 0) / 1048576),
		"gpu": RenderingServer.get_video_adapter_name(), "gpu_vendor": RenderingServer.get_video_adapter_vendor(),
		"gpu_api": RenderingServer.get_video_adapter_api_version(), "renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(), "gpu_type": RenderingServer.get_video_adapter_type(),
		"window": str(DisplayServer.window_get_size()), "screen": str(DisplayServer.screen_get_size()),
		"window_mode": DisplayServer.window_get_mode(), "canvas": str(get_viewport().get_visible_rect().size),
		"vsync": DisplayServer.window_get_vsync_mode(), "executable": OS.get_executable_path(),
		"pack": ProjectSettings.globalize_path("res://")}

# ------------------------------------------------------------------ frames

var intro_seen := false

func _process(_delta: float) -> void:
	if ui.forest_game != null and ui.forest_game.intro != null and ui.forest_game.intro.presenting():
		intro_seen = true
	var now := Time.get_ticks_usec()
	if last_frame_usec > 0:
		var ms := (now - last_frame_usec) / 1000.0
		all_frames.append(ms)
		if not segment.is_empty():
			segment_frames.append(ms)
			segment_cpu.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
			var rid := get_viewport().get_viewport_rid()
			segment_render_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu())
			segment_render_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
			if ms >= 50.0:
				report.hitches.append({"t": snappedf((now - started_usec) / 1e6, 0.01), "segment": segment, "ms": snappedf(ms, 0.1),
					"after": last_note, "objects": Performance.get_monitor(Performance.OBJECT_COUNT), "context": context()})
				print("AUTOPLAY_HITCH %.2f %.1f ms %s | %s" % [(now - started_usec) / 1e6, ms, segment, report.hitches[-1].context])
	last_frame_usec = now

## What the game was doing on a long frame: loading stages and the probes main.gd recorded.
func context() -> String:
	var parts: Array = []
	if ui.scene_loading:
		parts.append("scene loading")
	if ui.forest_game_loading:
		parts.append("forest game layer loading")
	if is_instance_valid(ui.stage):
		var attach := str(ui.stage.get("forest_attach_state"))
		var world: Variant = ui.stage.get("forest_world")
		if world is Node and is_instance_valid(world):
			parts.append("forest %s/%s" % [attach, str(world.get("setup_stage"))])
		elif not attach.is_empty():
			parts.append("forest " + attach)
	if ui.modal.visible:
		parts.append("window " + ui.modal_title.text)
	var probes: Dictionary = ui.get("probe_last_frame") if ui.get("probe_last_frame") is Dictionary else {}
	for label: String in probes:
		if float(probes[label]) >= 3.0:
			parts.append("%s %.1f ms" % [label, float(probes[label])])
	return ", ".join(parts)

func begin_segment(label: String) -> void:
	if not segment.is_empty():
		end_segment()
	segment = label
	segment_frames = PackedFloat32Array()
	segment_cpu = PackedFloat32Array()
	segment_render_cpu = PackedFloat32Array()
	segment_render_gpu = PackedFloat32Array()
	segment_started = Time.get_ticks_usec()

func end_segment() -> Dictionary:
	if segment.is_empty():
		return {}
	var stats := frame_stats(segment_frames)
	stats["cpu_process_ms_avg"] = snappedf(average(segment_cpu), 0.01)
	stats["render_cpu_ms_avg"] = snappedf(average(segment_render_cpu), 0.01)
	stats["render_gpu_ms_avg"] = snappedf(average(segment_render_gpu), 0.01)
	stats["seconds"] = snappedf((Time.get_ticks_usec() - segment_started) / 1e6, 0.01)
	stats["draw_calls"] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	stats["primitives"] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	stats["video_mb"] = snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)
	report.segments[segment] = stats
	print("AUTOPLAY_SEGMENT %s %s" % [segment, JSON.stringify(stats)])
	segment = ""
	return stats

static func average(values: PackedFloat32Array) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for v in values:
		total += v
	return total / values.size()

static func frame_stats(frames: PackedFloat32Array) -> Dictionary:
	if frames.is_empty():
		return {"frames": 0}
	var sorted := Array(frames)
	sorted.sort()
	var count := sorted.size()
	var pick := func(q: float) -> float: return sorted[clampi(floori((count - 1) * q), 0, count - 1)]
	var avg := average(frames)
	var over := func(limit: float) -> int: return sorted.filter(func(v): return v > limit).size()
	var result := {"frames": count, "avg_ms": snappedf(avg, 0.01), "fps_avg": snappedf(1000.0 / maxf(avg, 0.001), 0.1),
		"p50_ms": snappedf(pick.call(0.5), 0.01), "p95_ms": snappedf(pick.call(0.95), 0.01), "p99_ms": snappedf(pick.call(0.99), 0.01),
		"max_ms": snappedf(sorted[-1], 0.01), "over_16_7": over.call(16.7), "over_33": over.call(33.4), "over_50": over.call(50.0),
		"over_100": over.call(100.0)}
	# Low FPS is the reciprocal of the mean of the slowest frame times.
	# Omit a statistic if the recording has less than one full percentile bin.
	for denominator: int in [100, 1000]:
		if count < denominator:
			continue
		var tail := ceili(float(count) / denominator)
		var total_ms := 0.0
		for i in range(count - tail, count):
			total_ms += float(sorted[i])
		if total_ms > 0.0:
			var key := "fps_low_1pct" if denominator == 100 else "fps_low_0_1pct"
			result[key] = snappedf(1000.0 * tail / total_ms, 0.001)
	return result

# ------------------------------------------------------------------ log and checks

func note(text: String) -> void:
	last_note = text
	var t := snappedf((Time.get_ticks_usec() - started_usec) / 1e6, 0.01)
	report.steps.append({"t": t, "step": text})
	print("AUTOPLAY_STEP %.2f %s" % [t, text])

func check(ok: bool, text: String) -> bool:
	report.checks.append({"ok": ok, "check": text})
	print("AUTOPLAY_CHECK %s %s" % ["PASS" if ok else "FAIL", text])
	if not ok:
		report.failures.append(text)
	# The report is on disk after every check: a run stopped by its time limit (a slow software
	# renderer) still tells how far it got.
	save_report()
	return ok

func headless() -> bool:
	return DisplayServer.get_name() == "headless"

func shot(label: String) -> void:
	if headless():
		await frames(1)
		return
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	shot_index += 1
	var file := "%02d-%s.png" % [shot_index, label]
	if image != null:
		image.save_png(out_dir.path_join(file))
		report.screenshots.append(file)

func save_report() -> void:
	report["all_frames"] = frame_stats(all_frames)
	report["seconds"] = snappedf((Time.get_ticks_usec() - started_usec) / 1e6, 0.01)
	report["passed"] = report.failures.is_empty() and finished
	report["finished"] = finished
	var file := FileAccess.open(out_dir.path_join("autoplay-%s.json" % route), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "  "))
		file.close()

func frames(count := 1) -> void:
	for i in count:
		await get_tree().process_frame

func seconds(value: float) -> void:
	var until := Time.get_ticks_msec() + int(value * 1000.0)
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame

## Waits until `condition` holds (checked every frame) or `timeout` seconds pass.
func until(condition: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await get_tree().process_frame
	return true

# ------------------------------------------------------------------ mouse and keyboard

## Canvas units (what Controls and Camera3D.unproject_position use) to window pixels.
func to_window(canvas: Vector2) -> Vector2:
	return get_viewport().get_final_transform() * canvas

func push_motion(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - mouse if mouse.x >= 0 else Vector2.ZERO
	event.button_mask = mask
	mouse = at
	Input.parse_input_event(event)

## Moves the pointer in a few steps (hover, then the target), like a hand on a mouse.
func move_to(canvas: Vector2, steps := 5) -> void:
	var target := to_window(canvas)
	var from := mouse if mouse.x >= 0 else target
	for i in steps:
		push_motion(from.lerp(target, float(i + 1) / steps))
		await frames(1)

func button_event(button: MouseButton, down: bool, double := false) -> void:
	var bit := 1 << (int(button) - 1)
	mask = (mask | bit) if down else (mask & ~bit)
	var event := InputEventMouseButton.new()
	event.position = mouse
	event.global_position = mouse
	event.button_index = button
	event.pressed = down
	event.double_click = double
	event.button_mask = mask
	Input.parse_input_event(event)

func click(canvas: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	await move_to(canvas)
	await frames(1)
	button_event(button, true)
	await frames(2)
	button_event(button, false)
	await frames(2)

func wheel(canvas: Vector2, up: bool, notches := 1) -> void:
	await move_to(canvas, 2)
	for i in notches:
		var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		button_event(b, true)
		button_event(b, false)
		await seconds(0.12)

func drag(from: Vector2, to: Vector2, button := MOUSE_BUTTON_LEFT, duration := 0.6) -> void:
	await move_to(from, 2)
	button_event(button, true)
	await frames(1)
	var until_ms := Time.get_ticks_msec() + int(duration * 1000.0)
	var begun := Time.get_ticks_msec()
	while Time.get_ticks_msec() < until_ms:
		var k := float(Time.get_ticks_msec() - begun) / (duration * 1000.0)
		push_motion(to_window(from.lerp(to, clampf(k, 0.0, 1.0))))
		await frames(1)
	push_motion(to_window(to))
	await frames(1)
	button_event(button, false)
	await frames(2)

func key_event(keycode: Key, down: bool, shift := false, alt := false) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = down
	event.shift_pressed = shift
	event.alt_pressed = alt
	Input.parse_input_event(event)

func hold_key(keycode: Key, duration: float, shift := false) -> void:
	if shift:
		key_event(KEY_SHIFT, true)
	key_event(keycode, true, shift)
	# At least 8 frames: a machine drawing a frame a second still sees the key held over several.
	var until_ms := Time.get_ticks_msec() + int(duration * 1000.0)
	var held_frames := 0
	while Time.get_ticks_msec() < until_ms or held_frames < 8:
		await get_tree().process_frame
		held_frames += 1
	key_event(keycode, false, shift)
	if shift:
		key_event(KEY_SHIFT, false)
	await frames(2)

func tap_key(keycode: Key, alt := false) -> void:
	if alt:
		key_event(KEY_ALT, true)
	key_event(keycode, true, false, alt)
	await frames(2)
	key_event(keycode, false, false, alt)
	if alt:
		key_event(KEY_ALT, false)
	await frames(2)

# ------------------------------------------------------------------ finding the interface

func visible_controls(root: Node) -> Array:
	var found: Array = []
	for node in root.find_children("*", "Control", true, false):
		if (node as Control).is_visible_in_tree():
			found.append(node)
	return found

func named(control_name: String) -> Control:
	for node in get_tree().root.find_children(control_name, "Control", true, false):
		if (node as Control).is_visible_in_tree():
			return node
	return null

## The visible enabled button whose caption, tooltip or accessible name is `text` (or starts with it).
func button_with(text: String) -> BaseButton:
	var best: BaseButton = null
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if not b.is_visible_in_tree() or b.disabled:
			continue
		var caption := str(b.get("text")) if b.get("text") != null else ""
		for value in [caption, b.tooltip_text, b.accessibility_name]:
			if value == text:
				return b
			if best == null and not value.is_empty() and value.begins_with(text):
				best = b
	return best

## Scrolls `control` into its list with the wheel (as a player would), then clicks its middle.
func click_control(control: Control) -> bool:
	if control == null or not control.is_visible_in_tree():
		return false
	var scroller := control.get_parent()
	while scroller != null and not scroller is ScrollContainer:
		scroller = scroller.get_parent()
	if scroller is ScrollContainer:
		var view: Rect2 = (scroller as ScrollContainer).get_global_rect()
		for i in 30:
			var rect := control.get_global_rect()
			if view.encloses(rect) or (rect.get_center().y > view.position.y + 4 and rect.get_center().y < view.end.y - 4 and \
					rect.get_center().x > view.position.x + 4 and rect.get_center().x < view.end.x - 4):
				break
			var down := rect.get_center().y > view.get_center().y or rect.get_center().x > view.get_center().x
			await wheel(view.get_center(), not down, 1)
	# Windows settle (scale, fade, slide-in) before a click: the button must stand still on screen.
	if ui.modal != null and ui.modal.visible:
		await until(func(): return ui.modal.scale.is_equal_approx(Vector2.ONE), 2.0)
	var view := get_viewport().get_visible_rect()
	var last := Vector2.INF
	var still := 0
	var settle_deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < settle_deadline and is_instance_valid(control):
		var now_at := control.get_global_transform_with_canvas() * (control.size * 0.5)
		still = still + 1 if now_at.distance_to(last) < 0.5 and view.has_point(now_at) else 0
		last = now_at
		if still >= 3:
			break
		await frames(1)
	if not is_instance_valid(control):
		return false
	var at := control.get_global_transform_with_canvas() * (control.size * 0.5)
	await move_to(at)
	var under: Control = get_viewport().gui_get_hovered_control()
	if under != control and (under == null or not control.is_ancestor_of(under)):
		note("click on %s at %s: the pointer is over %s" % [control.name, at.round(), under.get_path() if under != null else "nothing"])
	var fired := {"down": false, "pressed": false}
	var on_down := func(): fired.down = true
	var on_pressed := func(): fired.pressed = true
	var is_button := control is BaseButton
	if is_button:
		control.button_down.connect(on_down)
		control.pressed.connect(on_pressed)
	await click(at)
	if is_button and is_instance_valid(control):
		control.button_down.disconnect(on_down)
		control.pressed.disconnect(on_pressed)
		if not fired.pressed:
			note("click on %s did not press it (down %s, disabled %s, mode %d, under %s)" % [control.name, fired.down,
				(control as BaseButton).disabled, (control as BaseButton).action_mode, get_viewport().gui_get_hovered_control().get_path() if get_viewport().gui_get_hovered_control() != null else "nothing"])
	return true

func click_named(control_name: String, timeout := 10.0) -> bool:
	await until(func(): return named(control_name) != null, timeout)
	return await click_control(named(control_name))

func click_text(text: String, timeout := 10.0) -> bool:
	await until(func(): return button_with(text) != null, timeout)
	var control: BaseButton = button_with(text)
	if control == null:
		note("no button «%s»; visible: %s" % [text, ", ".join(visible_buttons())])
		return false
	return await click_control(control)

func visible_buttons() -> Array:
	var names: Array = []
	for node in get_tree().root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if b.is_visible_in_tree():
			names.append("%s%s«%s»" % [b.name, "(off)" if b.disabled else "", str(b.get("text")) if b.get("text") != null else b.tooltip_text])
	return names.slice(0, 40)

func center() -> Vector2:
	return get_viewport().get_visible_rect().size * 0.5

# ------------------------------------------------------------------ test realm controls

func realm_post(path: String, body: Variant = null) -> Dictionary:
	if not ui.loopback:
		return {}
	var client := HTTPRequest.new()
	add_child(client)
	client.request(ui.endpoint + path, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST,
		"" if body == null else JSON.stringify(body))
	var result: Array = await client.request_completed
	client.queue_free()
	var parsed: Variant = JSON.parse_string(result[3].get_string_from_utf8()) if not result[3].is_empty() else {}
	return parsed if parsed is Dictionary else {}

## Fast mode on the test realm: the realm clock jumps to `server_ms` (walks and timers end).
func skip_to(server_ms: float) -> void:
	if not fast or not ui.loopback:
		return
	# Never beside a command of the game: wait for its own requests first (as qa_forest_e2e does).
	await until(func(): return not ui.busy and (forest() == null or (not forest().acting and not forest().client.in_flight)), 60.0)
	await realm_post("/test/clock?time=%d" % int(ceil(server_ms)))
	await until(func(): return not ui.busy, 60.0)
	var response: Dictionary = await ui.request("state")
	if response.has("city"):
		ui.accept(response)
	await frames(3)

# ------------------------------------------------------------------ the route

func run() -> void:
	note("route %s, out %s, fast %s" % [route, ProjectSettings.globalize_path(out_dir), fast])
	var ok := await until(func(): return ui.launch_done and is_instance_valid(ui.stage) and not ui.scene_loading, 900.0)
	report["launch_seconds"] = snappedf((Time.get_ticks_usec() - started_usec) / 1e6, 0.01)
	report["platform"] = platform_info()
	check(ok, "the settlement opens after launch (%.1f s)" % report.launch_seconds)
	if not ok:
		await finish()
		return
	note("final transform %s, canvas %s, window %s" % [get_viewport().get_final_transform(), get_viewport().get_visible_rect().size, DisplayServer.window_get_size()])
	begin_segment("settlement_first_seconds")
	await seconds(6.0)
	end_segment()
	await shot("settlement")
	match route:
		"full":
			await window_checks()
			await camera_checks()
			await building_checks()
			await click_through_checks()
			await settings_checks()
			await forest_route()
			await world_route()
		"restart":
			await restart_checks()
		"compare":
			await compare_shots()
		"buttons":
			await ButtonAudit.new(self).run()
		"accounts":
			await AccountsAudit.new(self).run()
		"gpu":
			await GpuAudit.new(self).run()
		"live", "tour":
			# A new device on the production server opens on the account window, which holds the
			# camera (keys and wheel act on the map only with no window open): read it, close it.
			await close_windows()
			await camera_checks()
			await account_checks()
	await finish()

func finish() -> void:
	if not segment.is_empty():
		end_segment()
	finished = true
	save_report()
	note("done: %d checks, %d failures" % [report.checks.size(), report.failures.size()])
	print("AUTOPLAY_RESULT %s %d/%d" % ["PASS" if report.failures.is_empty() else "FAIL", report.checks.size() - report.failures.size(), report.checks.size()])
	if quit_when_done:
		# Only on an unattended QA exit, after reporting. Stop music and
		# ambience while the audio driver can return its playback buffers.
		var sound := get_node_or_null("/root/Sound")
		if sound != null:
			ui.process_mode = Node.PROCESS_MODE_DISABLED
			sound.process_mode = Node.PROCESS_MODE_DISABLED
			for child in sound.get_children():
				if child is AudioStreamPlayer or child is AudioStreamPlayer3D:
					child.stop()
					child.stream = null
			var drain := Time.get_ticks_msec() + 300
			while Time.get_ticks_msec() < drain:
				await get_tree().process_frame
		get_tree().quit(0 if report.failures.is_empty() else 3)

# The camera: keys, wheel, right-button drag, a fast sweep. The forest's intro takes the camera
# when it starts (the first time the forest opens): a pass it interrupted is played again after it.
func camera_checks() -> void:
	for attempt in 2:
		await settle_intro()
		intro_seen = false
		var checks_before: int = report.checks.size()
		var failures_before: int = report.failures.size()
		await camera_pass()
		if not intro_seen or attempt == 1:
			return
		note("camera: the forest intro interrupted the checks; again after it")
		report.checks.resize(checks_before)
		report.failures.resize(failures_before)

func camera_pass() -> void:
	var stage: Node = ui.stage
	await click(center() + Vector2(0, 40))    # focus the window like a player's first click
	if ui.action_ring.is_open():
		ui.action_ring.close()
	if ui.modal.visible:
		ui.close_modal()
	await scan_check("settlement-hud", "no click-through on the settlement HUD")
	note("camera: keyboard")
	begin_segment("camera_keys")
	var start: Vector3 = stage.target
	await hold_key(KEY_D, 1.2)
	var after_d: Vector3 = stage.target
	await hold_key(KEY_W, 1.0)
	await hold_key(KEY_A, 1.2)
	await hold_key(KEY_S, 1.0)
	end_segment()
	check(after_d.distance_to(start) > 2.0, "D moves the camera (%.1f m)" % after_d.distance_to(start))
	var right: Vector3 = stage.camera.global_basis.x
	check((after_d - start).dot(Vector3(right.x, 0, right.z)) > 0.0, "D moves the view to the right")
	note("camera: wheel")
	begin_segment("camera_wheel")
	var zoom_before: float = stage.zoom
	await wheel(center(), true, 4)
	var zoom_in: float = stage.zoom
	await wheel(center(), false, 7)
	var zoom_out: float = stage.zoom
	await wheel(center(), true, 3)
	end_segment()
	check(zoom_in < zoom_before, "wheel up zooms in (%.1f → %.1f)" % [zoom_before, zoom_in])
	check(zoom_out > zoom_in, "wheel down zooms out (%.1f → %.1f)" % [zoom_in, zoom_out])
	note("camera: right-button drag")
	begin_segment("camera_drag")
	var before_drag: Vector3 = stage.target
	await drag(center() + Vector2(180, 60), center() + Vector2(-160, -40), MOUSE_BUTTON_RIGHT, 0.8)
	check(stage.target.distance_to(before_drag) > 2.0, "right-button drag moves the map")
	before_drag = stage.target
	await drag(center() + Vector2(-150, 80), center() + Vector2(120, -30), MOUSE_BUTTON_LEFT, 0.8)
	check(stage.target.distance_to(before_drag) > 2.0, "left-button drag moves the map")
	end_segment()
	note("camera: fast sweep (Shift)")
	begin_segment("camera_fast")
	await hold_key(KEY_D, 1.6, true)
	await hold_key(KEY_A, 1.6, true)
	await hold_key(KEY_W, 1.0, true)
	await hold_key(KEY_S, 1.0, true)
	await wheel(center(), false, 6)
	await hold_key(KEY_D, 1.2, true)
	await hold_key(KEY_A, 1.2, true)
	await wheel(center(), true, 6)
	end_segment()
	await tap_key(KEY_HOME)
	await seconds(1.5)
	check(ui.map_name == "city", "Home keeps the settlement in view")
	await shot("camera-home")
	# Home on the world map: back to the settlement, its Town Hall centred (QA 1032-pc3).
	if ui.world_map_open():
		await ui.show_scene("world")
		await seconds(0.5)
		await tap_key(KEY_HOME)
		var home_deadline := Time.get_ticks_msec() + 20000
		while (ui.map_name != "city" or ui.scene_loading) and Time.get_ticks_msec() < home_deadline:
			await get_tree().process_frame
		check(ui.map_name == "city", "Home on the world map returns to the settlement")

## Window modes: F11 to a window, a resize (as a drag of the window's corner), Alt+Enter back to
## full screen. The canvas keeps 1366 units of width and grows in height; the HUD stays inside.
func window_checks() -> void:
	if headless() or ui.pc_profile == null:
		return
	note("window: full screen → window → resize → full screen")
	var window := get_window()
	check(window.mode == Window.MODE_FULLSCREEN or OS.get_environment("DRENOVAR_PC_WINDOW") == "keep", "the game starts in full screen")
	await tap_key(KEY_F11)
	await seconds(2.0)
	check(window.mode == Window.MODE_WINDOWED, "F11 switches to a window")
	for size: Vector2i in [Vector2i(1280, 720), Vector2i(1600, 1000), Vector2i(1024, 600)]:
		window.size = size   # what dragging the window's corner does
		await seconds(2.5)
		var canvas := get_viewport().get_visible_rect().size
		var inside := true
		for key: String in ui.nav_buttons:
			var b: Control = ui.nav_buttons[key]
			if b.is_visible_in_tree() and not Rect2(Vector2.ZERO, canvas).grow(1.0).encloses(b.get_global_rect()):
				inside = false
		# «expand»: the canvas keeps at least 1366 x 630 units and grows along the window's longer side.
		check(canvas.x >= 1365.0 and canvas.y >= 629.0 and inside,
			"window %dx%d: canvas %dx%d, HUD inside" % [window.size.x, window.size.y, canvas.x, canvas.y])
		await shot("window-%dx%d" % [window.size.x, window.size.y])
	await tap_key(KEY_ENTER, true)
	await seconds(2.5)
	check(window.mode == Window.MODE_FULLSCREEN, "Alt+Enter returns to full screen")
	await shot("fullscreen-again")

## Reads and closes whatever window is open (a battle report, a reward), with Esc like a player.
func close_windows() -> void:
	for i in 4:
		if not ui.modal.visible and not ui.dimmer.visible:
			return
		note("window «%s» open — read and closed (Esc)" % ui.modal_title.text)
		await seconds(1.0)
		await shot("window-%s" % ui.modal_title.text.validate_filename().left(24))
		await tap_key(KEY_ESCAPE)
		await until(func(): return not ui.modal.visible, 4.0)

func marker_of(kinds: Array, types: Array) -> Dictionary:
	for marker in ui.stage.place_markers:
		var item: Variant = marker.get("item")
		if item is Dictionary and str(item.get("type", "")) in types and str(marker.get("kind", "")) in kinds:
			return marker
	return {}

func screen_of(position: Vector3) -> Vector2:
	return ui.stage.camera.unproject_position(position)

## Opens a building the way a player does: a click on it, then the ring's «Training».
func building_checks() -> void:
	await settle_intro()
	note("building: barracks")
	var marker := marker_of(["building"], ["B11", "MIL-01"])
	if marker.is_empty():
		marker = marker_of(["building"], ui.stage.place_markers.map(func(m): return str(m.get("item", {}).get("type", ""))))
	if not check(not marker.is_empty(), "a training building on the map"):
		return
	ui.stage.target = marker.position
	await seconds(1.2)
	begin_segment("open_building")
	await click(screen_of(marker.position))
	var ring := await until(func(): return ui.action_ring.is_open(), 8.0)
	check(ring, "a click on the barracks opens its ring")
	await seconds(0.6)
	await shot("barracks-ring")
	if ring:
		var training := Lang.t("Обучение")
		var target: BaseButton = null
		for b in ui.action_ring.buttons:
			if b.tooltip_text == training:
				target = b
		if target == null and not ui.action_ring.buttons.is_empty():
			target = ui.action_ring.buttons[0]
		await click_control(target)
		var opened := await until(func(): return ui.modal.visible, 20.0)
		check(opened, "the ring opens the barracks window (%s)" % (target.tooltip_text if target != null else "?"))
		await seconds(2.0)
		end_segment()
		await shot("barracks-window")
		await scan_check("barracks-window", "no click-through on the barracks window")
		# Troops: the recruitment window lists the units; a click on the first «+» selects one.
		var plus := named("Plus")
		if plus != null:
			await click_control(plus)
		await tap_key(KEY_ESCAPE)
		check(await until(func(): return not ui.modal.visible, 5.0), "Esc closes the window")
	end_segment()

## Clicks on windows and HUD never reach the map: a click on a window's empty area and on HUD
## buttons opens nothing behind them.
func click_through_checks() -> void:
	await settle_intro()
	note("click-through: window background and HUD")
	for control_name in ["ProfileButton", "army", "reports"]:
		var control: Control = named(control_name) if control_name == "ProfileButton" else ui.nav_buttons.get(control_name)
		if control == null:
			continue
		ui.action_ring.close()
		await click_control(control)
		await seconds(1.0)
		check(not ui.action_ring.is_open(), "a click on %s opens no building ring behind it" % control_name)
		if ui.modal.visible:
			# Empty corners and the padding of the open window: nothing behind may react.
			var rect: Rect2 = ui.modal.get_global_rect()
			var spots := [rect.position + Vector2(18, rect.size.y * 0.5), rect.end - Vector2(18, 18), rect.position + Vector2(rect.size.x * 0.5, 10)]
			var generation: int = ui.modal_generation
			for spot in spots:
				await click(spot)
				await seconds(0.5)
			check(not ui.action_ring.is_open() and ui.modal.visible, "clicks on the window's empty areas reach nothing behind it")
			# The wheel over the window does not zoom the map behind it, and scrolls a long list.
			var zoom: float = ui.stage.zoom
			await wheel(rect.get_center(), false, 3)
			check(is_equal_approx(zoom, ui.stage.zoom), "the wheel over a window leaves the map zoom alone")
			for node in ui.modal.find_children("*", "ScrollContainer", true, false):
				var list := node as ScrollContainer
				var bar := list.get_v_scroll_bar()
				if list.is_visible_in_tree() and bar.max_value - bar.page > 40.0:
					list.scroll_vertical = 0
					await frames(2)
					await wheel(list.get_global_rect().get_center(), false, 4)
					await seconds(0.5)
					check(list.scroll_vertical > 0, "the wheel scrolls the list of the %s window (%d px)" % [control_name, list.scroll_vertical])
					break
			await tap_key(KEY_ESCAPE)
			await until(func(): return not ui.modal.visible, 4.0)
			check(generation <= ui.modal_generation, "window generation consistent")

## Menu → «Smoothness on this device»: the PC switches (graphics level, full screen) work with the
## mouse, and the long window scrolls with the wheel.
func settings_checks() -> void:
	if ui.pc_profile == null:
		return
	note("settings: menu → smoothness on this device")
	await close_windows()
	await click_control(ui.nav_buttons.menu)
	if not await click_named("Tile_gauge", 15.0):
		check(false, "the menu offers «Smoothness on this device»")
		return
	if not check(await until(func(): return named("GraphicsChoice_auto") != null, 15.0), "the smoothness window shows the PC settings"):
		return
	await seconds(1.0)
	await shot("settings-pc")
	var graphics: Node = ui.pc_profile.graphics
	var before_choice: String = graphics.choice
	await click_named("GraphicsChoice_high")
	await seconds(1.0)
	check(graphics.choice == "high" and graphics.level == "high", "«High» draws the high level (%s / %s)" % [graphics.choice, graphics.level])
	await click_named("GraphicsChoice_auto")
	await seconds(1.0)
	check(graphics.choice == "auto" and graphics.level in ["balanced", "light"], "«Auto» starts below «High» (%s)" % graphics.level)
	if before_choice != "auto":
		graphics.set_choice(before_choice)
	for node in ui.modal.find_children("*", "ScrollContainer", true, false):
		var list := node as ScrollContainer
		var bar := list.get_v_scroll_bar()
		if list.is_visible_in_tree() and bar.max_value - bar.page > 40.0:
			list.scroll_vertical = 0
			await frames(2)
			var zoom: float = ui.stage.zoom
			await wheel(list.get_global_rect().get_center(), false, 4)
			await seconds(0.5)
			check(list.scroll_vertical > 0 and is_equal_approx(zoom, ui.stage.zoom), "the wheel scrolls the settings list (%d px), the map stays" % list.scroll_vertical)
			break
	await tap_key(KEY_ESCAPE)
	await until(func(): return not ui.modal.visible, 4.0)

# ------------------------------------------------------------------ forest

## The forest's intro plays by itself the first time the forest opens (it drives the camera): the
## player follows it, and «Follow» opens the squad window, where the troops are chosen.
func settle_intro() -> void:
	var game := forest()
	if game == null or game.intro == null or not game.intro.presenting():
		return
	note("forest: the intro plays; follow it")
	await seconds(2.0)
	await shot("forest-intro")
	if not await until(func(): return named("IntroFollow") != null or named("StaticFollow") != null, 90.0):
		check(false, "the intro offers «Follow»")
		return
	note("forest: intro mode %s, status %s" % [game.intro.mode, str(game.intro.intro_state())])
	if not await click_named("IntroFollow", 2.0):
		await click_named("StaticFollow", 2.0)
	await frames(3)
	note("forest: after «Follow»: mode %s, status %s, acting %s" % [game.intro.mode, str(game.intro.intro_state().get("status", "")), game.acting])
	await until(func(): return not game.intro.presenting(), 30.0)
	note("forest: intro now mode %s, status %s" % [game.intro.mode, str(game.intro.intro_state())])
	if await until(func(): return named("SquadAll") != null, 15.0):
		await form_squad()
	elif ui.modal.visible:
		await tap_key(KEY_ESCAPE)

func form_squad() -> void:
	var game := forest()
	note("forest: troops for the squad")
	await shot("forest-squad")
	await scan_check("forest-squad", "no click-through on the squad window")
	await click_named("SquadAll")
	await seconds(0.5)
	await click_named("SquadSubmit")
	check(await until(func(): return game.total_units(game.client.squad().get("units", {})) > 0, 30.0), "the squad is formed from the panel")

func forest() -> Node:
	return ui.forest_game

func forest_ready() -> bool:
	return forest() != null and forest().world_ready() and forest().client.unlocked()

func forest_route() -> void:
	note("forest: waiting for the Forest of the Lost")
	begin_segment("forest_preparation")
	var ready := await until(forest_ready, 1200.0)
	end_segment()
	if not check(ready, "the Forest of the Lost is ready"):
		return
	var game := forest()
	report["forest_ready_seconds"] = snappedf((Time.get_ticks_usec() - started_usec) / 1e6, 0.01)
	await seconds(2.0)
	if game.intro.presenting():
		await settle_intro()
	elif named("IntroInvite") != null:
		note("forest: intro invitation")
		await click_named("IntroInvite", 3.0)
		await until(func(): return game.intro.presenting(), 10.0)
		await settle_intro()
	await shot("forest")
	await scan_check("forest-hud", "no click-through on the forest HUD")
	# Headless runs too: the advice pill over the map (bottom left) keeps a click to itself.
	var pill: Control = game.hud.hint if game.hud != null else null
	if pill != null and pill.is_visible_in_tree():
		var at := pill.get_global_rect().get_center()
		hover_now(at)
		check(not reaches_world(at), "a click on the forest's advice pill stays on it")
	var battles := 0
	var guard := 0
	var last_signature := ""
	var stuck := 0
	while guard < 60:
		guard += 1
		await until(func(): return not game.acting and not game.client.in_flight, 30.0)
		# A window over the forest (the battle report, a reward) is read and closed first.
		if ui.modal.visible:
			note("forest: window «%s» — read and closed (Esc)" % ui.modal_title.text)
			await seconds(1.5)
			await shot("forest-window")
			await tap_key(KEY_ESCAPE)
			await until(func(): return not ui.modal.visible, 5.0)
		var step: Dictionary = game.guide()
		var signature := JSON.stringify([step.get("action", ""), step.get("fields", {}), step.get("panel", ""), game.client.revision()])
		stuck = stuck + 1 if signature == last_signature else 0
		last_signature = signature
		if stuck > 4:
			check(false, "forest guide stuck at " + signature)
			break
		var next: Variant = game.client.adv.get("nextTask")
		var site_id := String(next.get("siteId", "")) if next is Dictionary and next.get("siteId") != null else ""
		var task_id := String(next.get("taskId", "")) if next is Dictionary and next.get("taskId") != null else ""
		var squad: Dictionary = game.client.squad()
		if squad.get("move") is Dictionary and not game.arrived_locally(squad.move):
			note("forest: the squad walks to %s" % str(squad.move.get("targetId", "")))
			begin_segment("forest_walk")
			await seconds(4.0)
			await skip_to(float(squad.move.get("arriveAt", 0)) + 400.0)
			await until(func(): return not game.client.squad().get("move") is Dictionary or game.arrived_locally(game.client.squad().move), 600.0)
			end_segment()
			continue
		var fight: Dictionary = game.client.battle()
		if not fight.is_empty() and String(fight.get("outcome", "pending")) == "pending" and bool(fight.get("active", true)):
			await forest_fight(fight)
			battles += 1
			continue
		var panel := String(step.get("panel", ""))
		if panel == "squad":
			await click_control(forest().hud.continue_button)
			if await until(func(): return named("SquadAll") != null, 10.0):
				await form_squad()
			else:
				note("no squad window; buttons: %s" % ", ".join(visible_buttons()))
			continue
		if panel == "mechanism":
			await forest_mechanism(site_id)
			continue
		var action := String(step.get("action", ""))
		if not bool(step.get("enabled", false)) or action.is_empty():
			note("forest: nothing to press (%s)" % String(step.get("hint", "")))
			break
		if action == "move":
			note("forest: move order → %s" % str(step.get("fields", {}).get("targetId", "")))
		elif action == "engage_guardian":
			note("forest: attack the guardian of %s" % site_id)
		else:
			note("forest: %s %s" % [action, str(step.get("fields", {}))])
		var revision: int = game.client.revision()
		var sent_before: int = game.client.sent_log.size()
		await click_control(forest().hud.continue_button)
		await until(func(): return game.client.revision() != revision or game.client.squad().get("move") is Dictionary, 30.0)
		if game.client.sent_log.size() == sent_before:
			note("forest: «Continue» sent nothing (acting %s, in_flight %s, main busy %s, enabled %s, button disabled %s, battle %s)" % [
				game.acting, game.client.in_flight, ui.busy, step.get("enabled", false), game.hud.continue_button.disabled,
				str(game.client.battle().get("outcome", "-"))])
			var same: Array = get_tree().root.find_children("ContinueButton", "Control", true, false)
			note("forest: %d nodes named ContinueButton (%s); the HUD's is %s" % [same.size(), ", ".join(same.map(func(n): return str(n.get_path()) + ("" if n.is_visible_in_tree() else " (hidden)"))), game.hud.continue_button.get_path()])
		if action == "move":
			check(game.client.squad().get("move") is Dictionary or String(game.client.squad().get("node", "")) == String(step.fields.get("targetId", "")), "the squad takes the move order")
		if action == "attempt_task" and task_id == "escort_home":
			check(true, "captives escorted home from %s" % site_id)
			await shot("forest-home")
			break
		if action == "engage_guardian":
			var started := await until(func(): return not game.client.battle().is_empty(), 30.0)
			check(started, "the attack starts a battle")
			if started:
				await forest_fight(game.client.battle())
				battles += 1
	report["forest_battles"] = battles

func forest_fight(fight: Dictionary) -> void:
	var game := forest()
	var species := String(fight.get("species", "?"))
	note("forest: battle with %s" % species)
	begin_segment("forest_battle" if not report.segments.has("forest_battle") else "forest_battle_2")
	var ends := float(fight.get("endsAt", fight.get("battleEndsAt", 0)))
	# The fight lasts seconds of server time: shots from its first frames on (a slow machine draws
	# only a few frames of it).
	await frames(1)
	await shot("forest-battle-%s" % species)
	await seconds(1.5)
	await shot("forest-battle-%s-b" % species)
	var visible_units := 0
	var actors_root: Node = game.actors_root()
	if actors_root != null:
		visible_units = actors_root.find_children("*", "Node3D", true, false).filter(func(n): return n.is_visible_in_tree()).size()
	check(visible_units > 0, "squad and creature models stay in the scene during the fight (%d nodes)" % visible_units)
	await seconds(2.5)
	await shot("forest-battle-%s-hits" % species)
	if ends > 0.0:
		await skip_to(ends - 2000.0)
	var done := await until(func(): return String(game.client.battle().get("outcome", "pending")) != "pending" or game.client.battle().is_empty() or ui.modal.visible, 900.0)
	end_segment()
	check(done, "the fight with %s ends" % species)
	report["forest_fight"] = {"species": species, "outcome": String(game.client.battle().get("outcome", "done"))}
	await seconds(2.0)
	await shot("forest-after-battle")

func forest_mechanism(site_id: String) -> void:
	var game := forest()
	note("forest: the seal of %s" % site_id)
	await click_control(forest().hud.continue_button)
	if not await until(func(): return named("MechanismPanel") != null, 15.0):
		check(false, "mechanism window opens for " + site_id)
		return
	await seconds(1.0)
	var site: Dictionary = game.content.site(site_id)
	var solution: Array = site.get("artifact", {}).get("puzzle", {}).get("solution", [])
	if String(site.get("variation", "")) == "paired_latch":
		await click_named("OccupyPlates")
		await until(func(): return not game.client.in_flight, 30.0)
	for symbol in solution:
		var before := int(game.mech.mechanism().get("progress", 0))
		await until(func(): return not game.mech.sending and not game.acting and not game.client.in_flight, 30.0)
		await click_named("Symbol_" + String(symbol))
		# Trail landmarks: the squad walks to the landmark first (the input goes when it arrives).
		await until(func(): return game.client.squad().get("move") is Dictionary or int(game.mech.mechanism().get("progress", 0)) > before, 10.0)
		var walk: Variant = game.client.squad().get("move")
		if walk is Dictionary:
			await skip_to(float(walk.get("arriveAt", 0)) + 400.0)
		await until(func(): return int(game.mech.mechanism().get("progress", 0)) > before or bool(game.mech.mechanism().get("solved", false)), 120.0)
		await seconds(0.4)
	check(bool(game.mech.mechanism().get("solved", false)), "the seal of %s is solved with the mouse" % site_id)
	await until(func(): return not game.mech.sending and not game.acting and not game.client.in_flight, 30.0)
	# Back to the forest; «Continue» leads on (to the key, then the guardian).
	if named("MechanismClose") != null:
		await click_named("MechanismClose")
	await seconds(1.0)

# ------------------------------------------------------------------ world map

func world_route() -> void:
	await settle_intro()
	note("world: open the map")
	if ui.modal.visible:
		await tap_key(KEY_ESCAPE)
	begin_segment("to_world_map")
	await click_control(ui.nav_buttons.world)
	var opened := await until(func(): return ui.map_name == "world" and not ui.scene_loading and is_instance_valid(ui.stage), 600.0)
	end_segment()
	if not check(opened, "the world map opens from the HUD"):
		return
	await seconds(3.0)
	await shot("world")
	begin_segment("world_camera")
	await hold_key(KEY_Q, 1.0)
	await hold_key(KEY_E, 1.0)
	await wheel(center(), false, 4)
	await hold_key(KEY_D, 1.0, true)
	await wheel(center(), true, 4)
	end_segment()
	# Hunt: the nearest Velkor or Rootbreaker.
	var target := {}
	for encounter in ui.v6_panels.world_view.nearest_first(ui.state.world.encounters):
		var species := str(encounter.get("species", encounter.get("spec", {}).get("id", "")))
		if species in ["velkor", "kornelom"] and encounter.get("status") == "alive" and ui.hall_level() >= int(encounter.spec.get("requiredHall", 1)):
			target = encounter
			break
	if not check(not target.is_empty(), "a Velkor or Rootbreaker to hunt"):
		return
	var species := str(target.get("species", target.spec.get("id", "")))
	note("world: hunt %s %s" % [species, str(target.id)])
	ui.stage.target = ui.stage.ground_point(ui.stage.point(target.position))
	ui.stage.zoom = 80.0
	await seconds(2.5)
	var marker := {}
	for m in ui.stage.creature_markers:
		if m.id == target.id:
			marker = m
	if not marker.is_empty():
		await click(screen_of(marker.position))
	if not await until(func(): return ui.modal.visible, 8.0):
		ui.inspect_encounter(target)   # the creature walked off the click: open it from the list
		await until(func(): return ui.modal.visible, 8.0)
	await shot("world-hunt-%s" % species)
	await scan_check("world-hunt", "no click-through on the hunt window")
	await click_text(Lang.t("Собрать отряд"), 10.0)
	if not check(await until(func(): return named("MarchSend") != null, 15.0), "the hunt opens the troops window"):
		note("window «%s»; buttons: %s" % [ui.modal_title.text, ", ".join(visible_buttons())])
		return
	await click_text(Lang.t("Все доступные"), 10.0)
	await until(func(): return named("MarchSend") != null and not (named("MarchSend") as BaseButton).disabled, 30.0)
	var send := named("MarchSend") as BaseButton
	await shot("world-troops")
	var armies_before: int = ui.state.world.get("armies", []).size()
	# Waiting for the server: the test realm holds the answer to this command for 15 s. Meanwhile
	# the camera and the windows must stay responsive; the client's retry (same key) marches once.
	var held: bool = ui.loopback and not (await realm_post("/qa/fault", {"kind": "*", "count": 1, "mode": "timeout"})).is_empty()
	await click_control(send)
	if held:
		note("server wait: the answer is held for 15 s; camera and windows meanwhile")
		begin_segment("server_wait")
		await seconds(0.5)
		if ui.modal.visible:
			await tap_key(KEY_ESCAPE)   # the march window (its button shows the sending state)
			await until(func(): return not ui.modal.visible, 3.0)
		var before_wait: Vector3 = ui.stage.target
		await hold_key(KEY_D, 1.5)
		await wheel(center(), false, 2)
		check(ui.stage.target.distance_to(before_wait) > 1.0, "the camera moves while the server answer is pending")
		if ui.modal.visible:
			await tap_key(KEY_ESCAPE)
		await click_control(named("ProfileButton"))
		check(await until(func(): return ui.modal.visible, 10.0), "a window opens while the server answer is pending")
		await seconds(1.0)
		await tap_key(KEY_ESCAPE)
		await seconds(2.0)
		end_segment()
	var marched := await until(func(): return ui.state.world.get("armies", []).any(func(a): return a.get("target") == target.id), 60.0)
	check(marched, "the troops march on %s" % species)
	if held:
		check(ui.state.world.get("armies", []).filter(func(a): return a.get("target") == target.id).size() == 1, "the held command marched once (no double march after the retry)")
	if not marched:
		return
	if ui.modal.visible:
		await tap_key(KEY_ESCAPE)
	var army: Dictionary = ui.state.world.armies.filter(func(a): return a.get("target") == target.id)[0]
	note("world: march (army %s, arrives %s)" % [str(army.get("id", "")), str(army.get("arrivesAt", ""))])
	begin_segment("world_march")
	await seconds(5.0)
	await skip_to(float(army.get("arrivesAt", 0)) - 2500.0)
	await until(func(): return ui.server_time() >= float(army.get("arrivesAt", 0)), 900.0)
	end_segment()
	begin_segment("world_battle")
	await frames(1)
	await shot("world-battle-%s" % species)
	var fresh: Array = ui.state.world.armies.filter(func(a): return a.get("target") == target.id)
	var ends := float(fresh[0].get("battleEndsAt", 0)) if not fresh.is_empty() else 0.0
	await seconds(2.5)
	await shot("world-battle-%s-b" % species)
	await seconds(2.5)
	await shot("world-battle-%s-hits" % species)
	if ends > 0.0:
		var left: float = (ends - float(ui.server_time())) / 1000.0
		if left > 25.0:
			await seconds(10.0)
			await skip_to(ends - 3000.0)
	var reported := await until(func(): return ui.state.get("reports", []).any(func(r): return str(r.get("creature", {}).get("species", "")) == species), 900.0)
	end_segment()
	check(reported, "the battle with %s ends with a report" % species)
	await seconds(2.0)
	await shot("world-after-battle")
	# Back home: the army returns; the HUD's map button goes back to the settlement.
	note("world: back to the settlement")
	await close_windows()
	await click_control(ui.nav_buttons.city)
	await until(func(): return ui.map_name == "city" and not ui.scene_loading, 600.0)
	check(ui.map_name == "city", "back to the settlement from the map")
	await seconds(2.0)
	await shot("back-home")

# ------------------------------------------------------------------ after a restart

func restart_checks() -> void:
	note("restart: the settlement and the forest come back")
	check(ui.state.get("city", {}).get("buildings", []).size() > 0, "the settlement is restored after the restart")
	if ui.forest_game != null:
		var ready := await until(forest_ready, 1200.0)
		check(ready, "the forest is ready after the restart")
		if ready:
			var units: Dictionary = ui.forest_game.client.squad().get("units", {})
			check(ui.forest_game.total_units(units) > 0, "the forest squad is still formed after the restart")
			await shot("restart-forest")
	await camera_checks()

func account_checks() -> void:
	note("account window")
	if ui.modal.visible:
		await tap_key(KEY_ESCAPE)
	var profile := named("ProfileButton")
	if profile != null:
		await click_control(profile)
		check(await until(func(): return ui.modal.visible, 30.0), "the account window opens")
		await seconds(2.0)
		await shot("account")
		if route == "live":
			# The production server answered: its sign-in choices are offered (nothing is pressed).
			var offers := await until(func(): return button_with(Lang.t("Войти через ChatGPT")) != null or button_with(Lang.t("Подключить устройство")) != null, 30.0)
			check(offers, "the production server's sign-in choices are shown (%s)" % ui.endpoint)
		await tap_key(KEY_ESCAPE)

# ------------------------------------------------------------------ same-scene comparison shots

## Fixed camera poses for before/after comparisons of the graphics profile (run it once per
## profile against a fresh test realm: the scenes, the camera and the server time are the same).
func pose(target: Vector3, zoom: float, settle := 4.0) -> void:
	ui.followed_army = ""
	ui.stage.target = target
	ui.stage.zoom = zoom
	ui.stage.update_camera(0.0, true)
	await seconds(settle)

func compare_shots() -> void:
	var hall := marker_of(["building"], ["B01", "ECO-05"])
	var center_city: Vector3 = hall.position if not hall.is_empty() else ui.stage.target
	if ui.modal.visible:
		ui.close_modal()
	await pose(center_city, 120.0)
	await shot("cmp-city-far")
	await pose(center_city, 64.0)
	await shot("cmp-city-mid")
	var barracks := marker_of(["building"], ["B11", "MIL-01"])
	await pose(barracks.position if not barracks.is_empty() else center_city, 26.0)
	await shot("cmp-city-near")
	begin_segment("forest_preparation")
	var ready := await until(forest_ready, 1200.0)
	end_segment()
	if ready:
		var game := forest()
		await until(func(): return not game.intro.presenting(), 5.0)
		if named("IntroFollow") != null:
			await click_named("IntroFollow", 3.0)
		if ui.modal.visible:
			ui.close_modal()
		var anchor: Dictionary = game.site_anchor("lf_site_01")
		var spot: Vector3 = anchor.get("guardian", anchor.get("center", center_city))
		await pose(spot, 28.0, 6.0)
		await shot("cmp-forest-site")
		await pose(spot, 70.0, 5.0)
		await shot("cmp-forest-wide")
	await click_control(ui.nav_buttons.world)
	if await until(func(): return ui.map_name == "world" and not ui.scene_loading and is_instance_valid(ui.stage), 600.0):
		await seconds(3.0)
		ui.stage.fit_world()
		ui.stage.update_camera(0.0, true)
		await seconds(4.0)
		await shot("cmp-world-far")
		for encounter in ui.v6_panels.world_view.nearest_first(ui.state.world.encounters):
			if str(encounter.get("species", "")) in ["velkor", "kornelom"]:
				await pose(ui.stage.ground_point(ui.stage.point(encounter.position)), 60.0, 5.0)
				await shot("cmp-world-creature")
				break

# ------------------------------------------------------------------ interface coverage scan

## Finds places where the interface is drawn but a click would still reach the map behind it:
## the screen is drawn without the 3D world (interface pixels only), then the pointer visits a grid
## of the drawn pixels and the GUI's own hover answer decides where a press would go.
func scan_check(label: String, text: String) -> void:
	if headless():
		return
	check(await ui_scan(label) == 0, text)

func ui_scan(label: String, step := 40.0) -> int:
	if headless():
		return 0
	var view := get_viewport()
	var was_transparent := view.transparent_bg
	var overlays := world_overlays()
	for c: Control in overlays:
		c.visible = false
	view.transparent_bg = true
	view.disable_3d = true
	await frames(2)
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	view.disable_3d = false
	view.transparent_bg = was_transparent
	for c: Control in overlays:
		if is_instance_valid(c):
			c.visible = true
	if image == null:
		return 0
	var scale := Vector2(image.get_size()) / view.get_visible_rect().size
	var leaks: Array = []
	var tested := 0
	var y := step * 0.5
	while y < view.get_visible_rect().size.y:
		var x := step * 0.5
		while x < view.get_visible_rect().size.x:
			var pixel := Vector2i(Vector2(x, y) * scale)
			if image.get_pixelv(pixel.clamp(Vector2i.ZERO, image.get_size() - Vector2i.ONE)).a > 0.6:
				tested += 1
				hover_now(Vector2(x, y))
				if reaches_world(Vector2(x, y)):
					leaks.append([int(x), int(y), describe_at(Vector2(x, y))])
			x += step
		y += step
	report["ui_scan_" + label] = {"tested": tested, "leaks": leaks.size(), "examples": leaks.slice(0, 12)}
	print("AUTOPLAY_UISCAN %s tested=%d leaks=%d %s" % [label, tested, leaks.size(), JSON.stringify(leaks.slice(0, 6))])
	return leaks.size()

## Hover at once (no frame wait): the motion goes straight to the viewport, which updates the
## control under the pointer before returning.
func hover_now(canvas: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	var at := to_window(canvas)
	event.position = at
	event.global_position = at
	mouse = at
	get_viewport().push_input(event, false)

## Overlays anchored to the world (the building name plates, the forest's name tags of places and
## the target arrow): a click on them is meant to reach the building or place under them. They are
## hidden while the interface pixels are captured, so they never count as interface.
const WORLD_OVERLAYS := ["res://src/building_plates.gd"]
const WORLD_OVERLAY_NAMES := ["TargetArrow"]

func world_overlays() -> Array:
	var found: Array = []
	for node in get_tree().root.find_children("*", "Control", true, false):
		var c := node as Control
		var script: Script = c.get_script()
		if c.visible and ((script != null and script.resource_path in WORLD_OVERLAYS) or String(c.name) in WORLD_OVERLAY_NAMES):
			found.append(c)
	return found

## Would a press at `at` reach main.gd's _unhandled_input and act on the map?
func reaches_world(at: Vector2) -> bool:
	var control: Control = get_viewport().gui_get_hovered_control()
	var node: Control = control
	while node != null:
		if node.mouse_filter == Control.MOUSE_FILTER_STOP:
			return false
		node = node.get_parent() as Control
	if ui.pc_profile != null and ui.pointer_over_ui(at):
		return false
	return true

## Names of the visible controls under `at` (diagnostics for a leak).
func describe_at(at: Vector2) -> String:
	var names: Array = []
	for node in get_tree().root.find_children("*", "Control", true, false):
		var c := node as Control
		if c.is_visible_in_tree() and c.get_global_rect().has_point(at) and c.get_global_rect().get_area() < 900000.0:
			names.append("%s(%s,%d)" % [c.name, c.get_class(), c.mouse_filter])
	return ",".join(names.slice(max(0, names.size() - 4)))

