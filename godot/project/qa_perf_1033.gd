extends SceneTree
## Before/after measurement of build 1033 (QA only, never shipped): the same route on any build of
## the PC client (pc5 = 1032 and 1033), run from the project or against an exported pack:
##   godot --main-pack DRENOVAR.pck --rendering-method forward_plus --resolution 1600x900 \
##     -s qa_perf_1033.gd -- --server=https://drenovar-game-test.ali069587.workers.dev \
##     --secret-file=qa.secret --out=perf.json --label=before
## (DRENOVAR_PC=1 in the environment: the PC profile, keys and mouse of the desktop builds.)
##
## Route (a test account of the test realm: Town Hall V, the other buildings at II):
##   city: idle; continuous pan; direction changes; zoom (keys and wheel); pan + zoom; drag
##   world map: open (click on «Map»); continuous pan; direction changes; turn (Q/E); zoom
##   panels: «Build», «Army», «Reports», «Menu» from the HUD — click → first visible reaction,
##           click → result (window settled with its content)
##   server: a new building from its card: plot → confirmation (cost quote) → «Start» (server-confirmed)
##           and its cancel from the queues — click → reaction, click → confirmed result, network
##           and apply time (main.gd probes)
## Frame times: every frame's delta, the main thread's process time and the renderer's CPU and
## GPU time; hitches (frames over 50 ms) with what the game was doing.

var game: Node
var out_path := "user://perf-1033.json"
var label := "run"
var secret_file := ""
var report := {"segments": {}, "hitches": [], "clicks": [], "server": [], "notes": []}
var frames_ms := PackedFloat32Array()
var cpu_ms := PackedFloat32Array()
var render_cpu := PackedFloat32Array()
var render_gpu := PackedFloat32Array()
var segment := ""
var segment_started := 0
var last_usec := 0
var mouse := Vector2(-1, -1)
var mask := 0
var started_usec := 0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
		elif arg.begins_with("--label="):
			label = arg.trim_prefix("--label=")
		elif arg.begins_with("--secret-file="):
			secret_file = arg.trim_prefix("--secret-file=")
	call_deferred("run")

func note(text: String) -> void:
	print("PERF %7.2f %s" % [(Time.get_ticks_usec() - started_usec) / 1e6, text])
	report.notes.append(text)

func run() -> void:
	started_usec = Time.get_ticks_usec()
	if "--probe-only" in OS.get_cmdline_user_args():
		print("PERF_PROBE the script runs in this executable")
		quit(0)
		return
	if not secret_file.is_empty():
		var secret := FileAccess.get_file_as_string(secret_file).strip_edges()
		var store: Script = load("res://src/session_store.gd")
		store.call("save_session", "device." + secret)
	game = load("res://main.tscn").instantiate()
	game.set("probing", true)
	root.add_child(game)
	process_frame.connect(on_frame)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	var ok := await until(func(): return game.launch_done and is_instance_valid(game.stage) and not game.scene_loading, 900.0)
	report.launch_seconds = snappedf((Time.get_ticks_usec() - started_usec) / 1e6, 0.01)
	note("launched %s in %.1f s" % [ok, report.launch_seconds])
	ok = await until(func(): return not str(game.player_id).is_empty(), 180.0)
	note("account %s (%s)" % [ok, game.player_id])
	report.platform = platform_info()
	await settle_intro()
	await close_windows()
	if "--video" in OS.get_cmdline_user_args():
		await video_route()
		print("PERF_DONE video")
		quit(0)
		return
	await seconds(4.0)
	begin("city_idle")
	await seconds(4.0)
	await city_route()
	await panels_route()
	await server_route()
	await world_route()
	end_segment()
	report.label = label
	report.build = str(ProjectSettings.get_setting("application/config/build_number", ""))
	report.total_seconds = snappedf((Time.get_ticks_usec() - started_usec) / 1e6, 0.1)
	var file := FileAccess.open(out_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "  "))
	file.close()
	print("PERF_DONE " + out_path)
	quit(0)

func platform_info() -> Dictionary:
	return {"os": OS.get_name(), "os_version": OS.get_version(), "cpu": OS.get_processor_name(), "cpu_threads": OS.get_processor_count(),
		"memory_mb": int(OS.get_memory_info().get("physical", 0) / 1048576), "gpu": RenderingServer.get_video_adapter_name(),
		"gpu_vendor": RenderingServer.get_video_adapter_vendor(), "driver": RenderingServer.get_current_rendering_driver_name(),
		"renderer": RenderingServer.get_current_rendering_method(), "window": str(DisplayServer.window_get_size()),
		"vsync": DisplayServer.window_get_vsync_mode(), "max_fps": Engine.max_fps, "msaa": root.msaa_3d, "scale_3d": root.scaling_3d_scale,
		"graphics_level": str(load("res://src/pc/pc_graphics.gd").get("level"))}

# ------------------------------------------------------------------ frames

func on_frame() -> void:
	var now := Time.get_ticks_usec()
	if last_usec > 0 and not segment.is_empty():
		var ms := (now - last_usec) / 1000.0
		frames_ms.append(ms)
		cpu_ms.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		var rid := root.get_viewport_rid()
		render_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu())
		render_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		if ms >= 50.0:
			var probes: Dictionary = game.get("probe_last_frame") if game.get("probe_last_frame") is Dictionary else {}
			var busy := []
			for key: String in probes:
				if float(probes[key]) >= 3.0:
					busy.append("%s %.1f" % [key, float(probes[key])])
			report.hitches.append({"segment": segment, "ms": snappedf(ms, 0.1), "t": snappedf((now - started_usec) / 1e6, 0.01),
				"probes": ", ".join(busy), "loading": bool(game.scene_loading), "window": game.modal.visible})
	last_usec = now

func begin(name: String) -> void:
	end_segment()
	segment = name
	segment_started = Time.get_ticks_usec()
	frames_ms.clear(); cpu_ms.clear(); render_cpu.clear(); render_gpu.clear()

func end_segment() -> void:
	if segment.is_empty():
		return
	var sorted := Array(frames_ms)
	sorted.sort()
	var n := sorted.size()
	var stats := {"frames": n, "seconds": snappedf((Time.get_ticks_usec() - segment_started) / 1e6, 0.01)}
	if n > 0:
		var pick := func(q: float) -> float: return sorted[clampi(floori((n - 1) * q), 0, n - 1)]
		var total := 0.0
		for v in sorted:
			total += v
		var avg := total / n
		# Frame-to-frame jumps: how uneven motion looks (a steady 30 fps is smooth, 16/50/16 is not).
		var jumps := 0.0
		var worst_jump := 0.0
		for i in range(1, frames_ms.size()):
			var d: float = absf(frames_ms[i] - frames_ms[i - 1])
			jumps += d
			worst_jump = maxf(worst_jump, d)
		stats.merge({"avg_ms": snappedf(avg, 0.01), "fps": snappedf(1000.0 / maxf(avg, 0.001), 0.1), "p50_ms": snappedf(pick.call(0.5), 0.01),
			"p95_ms": snappedf(pick.call(0.95), 0.01), "p99_ms": snappedf(pick.call(0.99), 0.01), "max_ms": snappedf(sorted[-1], 0.01),
			"over_33": sorted.filter(func(v): return v > 33.4).size(), "over_50": sorted.filter(func(v): return v > 50.0).size(),
			"over_100": sorted.filter(func(v): return v > 100.0).size(),
			"jitter_ms": snappedf(jumps / maxf(1.0, n - 1), 0.01), "worst_jump_ms": snappedf(worst_jump, 0.01),
			"cpu_process_ms": snappedf(mean(cpu_ms), 0.01), "render_cpu_ms": snappedf(mean(render_cpu), 0.01), "render_gpu_ms": snappedf(mean(render_gpu), 0.01),
			"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)})
	report.segments[segment] = stats
	print("PERF_SEGMENT %s %s" % [segment, JSON.stringify(stats)])
	segment = ""

static func mean(values: PackedFloat32Array) -> float:
	if values.is_empty():
		return 0.0
	var t := 0.0
	for v in values:
		t += v
	return t / values.size()

# ------------------------------------------------------------------ input

func frames(count := 1) -> void:
	for i in count:
		await process_frame

## Game time (the sum of frame deltas): the same as the clock in a live run, and frame-exact in a
## Movie Maker recording (--fixed-fps), where a frame may take seconds to draw.
func seconds(value: float) -> void:
	var left := value
	while left > 0.0:
		await process_frame
		left -= get_process_delta()

func until(condition: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true

func key_event(keycode: Key, down: bool, shift := false) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = down
	event.shift_pressed = shift
	Input.parse_input_event(event)

## Keys held together for `duration` seconds (at least 8 frames). A headless run has no focused
## window (the PC profile reads keys only in a focused one): it moves the camera with the same
## per-frame steps the profile makes (src/pc/pc_profile.gd _process).
func hold(keys: Array, duration: float) -> void:
	var direct := DisplayServer.get_name() == "headless"
	if not direct:
		for k: Key in keys:
			key_event(k, true)
	var left := duration
	var held := 0
	var last := Time.get_ticks_usec()
	while left > 0.0 or held < 8:
		await process_frame
		left -= get_process_delta()
		held += 1
		if direct:
			var now := Time.get_ticks_usec()
			var delta := minf((now - last) / 1e6, 0.05)
			last = now
			var move := Vector2.ZERO
			for k: Key in keys:
				match k:
					KEY_D: move.x += 1.0
					KEY_A: move.x -= 1.0
					KEY_W: move.y -= 1.0
					KEY_S: move.y += 1.0
					KEY_EQUAL: game.stage.change_zoom(exp(1.7 * delta))
					KEY_MINUS: game.stage.change_zoom(exp(-1.7 * delta))
					KEY_Q: game.stage.world_yaw = wrapf(game.stage.world_yaw - 1.5 * delta, -PI, PI)
					KEY_E: game.stage.world_yaw = wrapf(game.stage.world_yaw + 1.5 * delta, -PI, PI)
			if move != Vector2.ZERO:
				game.pc_camera_input_msec = Time.get_ticks_msec()
				game.stage.pan(-move.normalized() * 760.0 * delta)
	if not direct:
		for k: Key in keys:
			key_event(k, false)
	await frames(1)

func get_process_delta() -> float:
	return root.get_process_delta_time()

## The short video (Movie Maker, 30 frames a second of game time): the camera over the settlement
## and the world map, without stopping, with a few windows opened from the HUD.
func video_route() -> void:
	note("video: settlement")
	await seconds(1.0)
	await hold([KEY_D], 2.5)
	await hold([KEY_W, KEY_A], 1.6)
	await hold([KEY_EQUAL], 1.2)
	await hold([KEY_S, KEY_D], 1.4)
	await hold([KEY_MINUS], 1.4)
	for key in ["build", "army"]:
		var control: Control = game.nav_buttons.get(key)
		if control != null and control.is_visible_in_tree():
			motion(to_window(control.get_global_transform_with_canvas() * (control.size * 0.5)))
			await seconds(0.3)
			button(MOUSE_BUTTON_LEFT, true)
			await frames(1)
			button(MOUSE_BUTTON_LEFT, false)
			await seconds(1.6)
			key_event(KEY_ESCAPE, true)
			await frames(1)
			key_event(KEY_ESCAPE, false)
			await seconds(0.5)
	await hold([KEY_A], 1.5)
	if game.world_map_open():
		note("video: world map")
		var map: Control = game.nav_buttons.get("world")
		motion(to_window(map.get_global_transform_with_canvas() * (map.size * 0.5)))
		await seconds(0.3)
		button(MOUSE_BUTTON_LEFT, true)
		await frames(1)
		button(MOUSE_BUTTON_LEFT, false)
		await until(func(): return game.map_name == "world" and not game.scene_loading, 600.0)
		await seconds(0.8)
		await hold([KEY_D], 2.5)
		await hold([KEY_Q], 1.5)
		await hold([KEY_W], 1.5)
		await hold([KEY_EQUAL], 1.0)
		await hold([KEY_E], 1.2)
		await hold([KEY_MINUS], 1.2)
		var city: Control = game.nav_buttons.get("city")
		motion(to_window(city.get_global_transform_with_canvas() * (city.size * 0.5)))
		await seconds(0.3)
		button(MOUSE_BUTTON_LEFT, true)
		await frames(1)
		button(MOUSE_BUTTON_LEFT, false)
		await until(func(): return game.map_name == "city" and not game.scene_loading, 600.0)
		await seconds(1.5)

func to_window(canvas: Vector2) -> Vector2:
	return root.get_final_transform() * canvas

func motion(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = at - mouse if mouse.x >= 0 else Vector2.ZERO
	event.button_mask = mask
	mouse = at
	Input.parse_input_event(event)

func button(index: MouseButton, down: bool) -> void:
	var bit := 1 << (int(index) - 1)
	mask = (mask | bit) if down else (mask & ~bit)
	var event := InputEventMouseButton.new()
	event.position = mouse
	event.global_position = mouse
	event.button_index = index
	event.pressed = down
	event.button_mask = mask
	Input.parse_input_event(event)

func wheel(canvas: Vector2, up: bool, notches: int) -> void:
	motion(to_window(canvas))
	for i in notches:
		var b := MOUSE_BUTTON_WHEEL_UP if up else MOUSE_BUTTON_WHEEL_DOWN
		button(b, true)
		button(b, false)
		await seconds(0.1)

func drag(from: Vector2, to: Vector2, index: MouseButton, duration: float) -> void:
	motion(to_window(from))
	await frames(1)
	button(index, true)
	var begun := Time.get_ticks_msec()
	while Time.get_ticks_msec() - begun < int(duration * 1000.0):
		motion(to_window(from.lerp(to, clampf(float(Time.get_ticks_msec() - begun) / (duration * 1000.0), 0.0, 1.0))))
		await process_frame
	motion(to_window(to))
	await frames(1)
	button(index, false)
	await frames(1)

func center() -> Vector2:
	return root.get_visible_rect().size * 0.5

# ------------------------------------------------------------------ the game

func settle_intro() -> void:
	var forest: Node = game.forest_game
	if forest == null or forest.get("intro") == null or not forest.intro.presenting():
		return
	note("forest intro presenting: skipping it")
	for name in ["IntroSkip", "IntroFollow", "StaticFollow"]:
		var found := root.find_children(name, "BaseButton", true, false)
		if not found.is_empty() and (found[0] as BaseButton).is_visible_in_tree():
			(found[0] as BaseButton).pressed.emit()
			break
	await until(func(): return not forest.intro.presenting(), 60.0)

func close_windows() -> void:
	for i in 5:
		if not game.modal.visible:
			return
		note("closing window «%s»" % game.modal_title.text)
		game.close_modal()
		await seconds(0.6)

func city_route() -> void:
	note("city camera")
	var start: Vector3 = game.stage.target
	begin("city_pan_continuous")
	await hold([KEY_D], 3.0)
	begin("city_direction_changes")
	for i in 2:
		await hold([KEY_W], 0.7)
		await hold([KEY_A], 0.7)
		await hold([KEY_S], 0.7)
		await hold([KEY_D], 0.7)
		await hold([KEY_W, KEY_D], 0.7)
		await hold([KEY_S, KEY_A], 0.7)
	begin("city_zoom")
	await hold([KEY_EQUAL], 1.2)
	await hold([KEY_MINUS], 1.6)
	await wheel(center(), true, 5)
	await wheel(center(), false, 5)
	begin("city_pan_and_zoom")
	await hold([KEY_D, KEY_EQUAL], 1.2)
	await hold([KEY_A, KEY_MINUS], 1.2)
	begin("city_drag")
	await drag(center() + Vector2(220, 80), center() + Vector2(-200, -60), MOUSE_BUTTON_RIGHT, 1.2)
	await drag(center() + Vector2(-200, 60), center() + Vector2(200, -60), MOUSE_BUTTON_RIGHT, 1.2)
	end_segment()
	report.city_moved_m = snappedf(start.distance_to(game.stage.target), 0.1)
	key_event(KEY_HOME, true)
	await frames(1)
	key_event(KEY_HOME, false)
	await seconds(1.0)

func world_route() -> void:
	if not game.world_map_open():
		note("world map closed for this account")
		return
	note("world map")
	var map_button: Control = game.nav_buttons.get("world")
	var row := await click_and_wait(map_button, "Map → world map", func(): return game.map_name == "world" and not game.scene_loading and is_instance_valid(game.stage),
		func(): return game.scene_loading or game.map_name == "world", 120.0)
	report.clicks.append(row)
	await seconds(2.0)
	begin("world_pan_continuous")
	await hold([KEY_D], 3.0)
	begin("world_direction_changes")
	for i in 2:
		await hold([KEY_W], 0.7)
		await hold([KEY_A], 0.7)
		await hold([KEY_S], 0.7)
		await hold([KEY_D], 0.7)
	begin("world_turn")
	await hold([KEY_Q], 1.0)
	await hold([KEY_E], 1.0)
	begin("world_zoom")
	await hold([KEY_EQUAL], 1.2)
	await hold([KEY_MINUS], 1.6)
	await wheel(center(), true, 4)
	await wheel(center(), false, 4)
	begin("world_drag")
	await drag(center() + Vector2(220, 80), center() + Vector2(-200, -60), MOUSE_BUTTON_RIGHT, 1.2)
	end_segment()
	var back := await click_and_wait(game.nav_buttons.get("city"), "Settlement button → back to the settlement", func(): return game.map_name == "city" and not game.scene_loading,
		func(): return game.scene_loading or game.map_name == "city", 120.0)
	report.clicks.append(back)

## Click on `control` with the mouse; `reacted` is the first visible answer, `done` the result.
func click_and_wait(control: Control, what: String, done: Callable, reacted: Callable, timeout := 30.0) -> Dictionary:
	var row := {"action": what}
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		row.result = "no control"
		note("%s: no control" % what)
		return row
	# A button below the fold of its window is scrolled into view first, as a player would.
	var scroller := control.get_parent()
	while scroller != null and not scroller is ScrollContainer:
		scroller = scroller.get_parent()
	if scroller is ScrollContainer:
		(scroller as ScrollContainer).ensure_control_visible(control)
		await frames(3)
	var at: Vector2 = control.get_global_transform_with_canvas() * (control.size * 0.5)
	motion(to_window(at))
	await frames(2)
	begin("click " + what)
	var t0 := Time.get_ticks_usec()
	button(MOUSE_BUTTON_LEFT, true)
	await frames(1)
	button(MOUSE_BUTTON_LEFT, false)
	var reaction := -1.0
	var deadline := t0 + int(timeout * 1e6)
	while Time.get_ticks_usec() < deadline:
		await process_frame
		var now := Time.get_ticks_usec()
		if reaction < 0.0 and (reacted.call() or done.call()):
			reaction = (now - t0) / 1000.0
		if done.call():
			row.result_ms = snappedf((now - t0) / 1000.0, 0.1)
			break
	row.reaction_ms = snappedf(reaction, 0.1)
	row.result = "ok" if row.has("result_ms") else "timeout"
	var seg: Dictionary = {}
	end_segment()
	seg = report.segments.get("click " + what, {})
	row.worst_frame_ms = seg.get("max_ms", 0.0)
	note("%s: reaction %s ms, result %s ms, worst frame %s ms" % [what, row.reaction_ms, row.get("result_ms", "—"), row.worst_frame_ms])
	return row

func window_settled() -> bool:
	return game.modal.visible and game.modal.scale.is_equal_approx(Vector2.ONE) and is_equal_approx(game.modal.modulate.a, 1.0) and game.modal_body.get_child_count() > 0

func panels_route() -> void:
	for key in ["build", "army", "reports", "menu"]:
		var control: Control = game.nav_buttons.get(key)
		var calm := {"frames": 0, "count": -1}
		# The result: the window open, settled, and its content unchanged for 3 frames.
		var done := func() -> bool:
			if not window_settled():
				calm.frames = 0
				return false
			var count: int = game.modal_body.get_child_count()
			calm.frames = calm.frames + 1 if count == calm.count else 0
			calm.count = count
			return calm.frames >= 3
		var row := await click_and_wait(control, "HUD " + key, done, func(): return game.modal.visible or game.get("dimmer") != null and game.dimmer.visible, 30.0)
		report.clicks.append(row)
		await seconds(0.5)
		key_event(KEY_ESCAPE, true)
		await frames(1)
		key_event(KEY_ESCAPE, false)
		await until(func(): return not game.modal.visible, 5.0)
		game.close_modal()
		await seconds(0.8)

## A new building from its card (plot → confirmation → «Start»), then its cancel in the queues.
func server_route() -> void:
	var panels = game.v6_panels
	if panels == null or not panels.enabled():
		note("no V6 panels: server route skipped")
		return
	# A new building (level I) on a free plot from its card's plot list: the confirmation window,
	# «Start» (server), then its cancel in the queues (server). The account keeps its buildings.
	var upgrade: BaseButton = null
	for type in ["B02", "B03", "B04", "B05", "B07", "B10", "B20"]:
		if not panels.building(type).is_empty():
			continue
		panels.inspect(type)
		await until(func(): return game.modal.visible and plot_button() != null, 8.0)
		await seconds(0.8)
		upgrade = plot_button()
		if upgrade != null:
			note("server action: build %s on «%s»" % [type, upgrade.text])
			report.server_building = type
			break
		game.close_modal()
		await seconds(0.5)
	if upgrade == null:
		note("no building with a free plot: server route skipped")
		return
	var title_before: String = game.modal_title.text
	var confirm_ready := func() -> bool: return find_button(["Начать", "Start"]) != null
	var row := await click_and_wait(upgrade, "Plot → confirmation window", confirm_ready,
		func(): return game.modal_title.text != title_before, 30.0)
	report.server.append(row)
	await seconds(0.6)
	var go := find_button(["Начать", "Start"])
	var orders_before: int = game.state.get("v6", {}).get("orders", []).size()
	var probe_before := float(game.get("probe_last_frame").get("accept_state", 0.0)) if game.get("probe_last_frame") is Dictionary else 0.0
	var sent := {"at": 0}
	var started := func() -> bool:
		if sent.at == 0 and (game.command_in_progress or game.busy):
			sent.at = Time.get_ticks_usec()
		return game.command_in_progress or game.busy or game.modal_status.visible
	var confirmed := func() -> bool:
		return game.state.get("v6", {}).get("orders", []).size() > orders_before and not game.command_in_progress
	var t0 := Time.get_ticks_usec()
	var start_row := await click_and_wait(go, "Start the building (server)", confirmed, started, 60.0)
	start_row.network_ms = snappedf(float(game.last_command_ms), 0.1)
	start_row.sent_after_ms = snappedf((sent.at - t0) / 1000.0, 0.1) if sent.at > 0 else -1.0
	report.server.append(start_row)
	await seconds(1.0)
	game.close_modal()
	await seconds(0.6)
	# The cancel: the queues window and the order's cancel (a level I that already finished has none).
	if game.state.get("v6", {}).get("orders", []).filter(func(o): return o.get("status", "") == "pending").is_empty():
		note("the new building finished at once: no cancel to measure")
		return
	panels.queues()
	await until(func(): return game.modal.visible and named_button("QueueCancel") != null, 30.0)
	await seconds(0.8)
	var cancel := named_button("QueueCancel")
	if cancel == null:
		var seen := []
		for node in root.find_children("*", "BaseButton", true, false):
			if (node as BaseButton).is_visible_in_tree():
				seen.append("%s:%s%s" % [node.name, str(node.get("text")).left(24), " (off)" if (node as BaseButton).disabled else ""])
		note("queues «%s»: %s" % [game.modal_title.text, ", ".join(seen)])
	var orders_now: int = game.state.get("v6", {}).get("orders", []).filter(func(o): return o.get("status", "") == "pending").size()
	var cancelled := func() -> bool:
		return game.state.get("v6", {}).get("orders", []).filter(func(o): return o.get("status", "") == "pending").size() < orders_now and not game.command_in_progress
	var cancel_row := await click_and_wait(cancel, "Cancel the building (server)", cancelled,
		func(): return game.command_in_progress or game.busy or (is_instance_valid(cancel) and cancel.disabled), 60.0)
	cancel_row.network_ms = snappedf(float(game.last_command_ms), 0.1)
	report.server.append(cancel_row)
	await seconds(1.0)
	game.close_modal()
	await seconds(0.6)

func plot_button() -> BaseButton:
	for node in root.find_children("PlotList", "Container", true, false):
		if (node as Control).is_visible_in_tree():
			for child in (node as Node).get_children():
				if child is BaseButton and (child as BaseButton).is_visible_in_tree() and not (child as BaseButton).disabled:
					return child
	return null

func named_button(node_name: String) -> BaseButton:
	for node in root.find_children(node_name, "BaseButton", true, false):
		if (node as BaseButton).is_visible_in_tree() and not (node as BaseButton).disabled:
			return node
	return null

func find_button(texts: Array, prefix := false) -> BaseButton:
	for node in root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if not b.is_visible_in_tree() or b.disabled:
			continue
		var caption := str(b.get("text")) if b.get("text") != null else ""
		for t: String in texts:
			if caption == t or (prefix and caption.begins_with(t)):
				return b
	return null
