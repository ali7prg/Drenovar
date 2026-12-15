extends "res://qa_world_field_1036.gd"
## Fresh loopback server per run. Use DRENOVAR_QA_HALL=5 and adventure + conditional.
## Run twice, with the default phone canvas and with DRENOVAR_PC=1. No direct button signals.
var desktop := false

func run() -> void:
	var local_server := false
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--server="):
			local_server = arg.trim_prefix("--server=http://127.0.0.1:").is_valid_int()
	if not local_server or OS.get_cmdline_user_args().has("--hosted"):
		quit(2)
		return
	desktop = OS.get_environment("DRENOVAR_PC") == "1"
	root.size = Vector2i(1600, 900) if desktop else Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	game.single_scene = not desktop
	root.add_child(game)
	if not check(await wait_until(func(): return not game.scene_loading and is_instance_valid(game.stage) and game.loopback and game.v6_panels.enabled(), 90.0), "local V6 session"):
		quit(1)
		return
	fm = game.field_march
	await frames(10)
	if is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	game.modal_required = false
	game.close_modal()
	await skip_forest_intro()
	await test_post("/test/army", {"units": PARTY})
	await test_post("/test/fog?explored=all")
	await refresh()
	await settle_city()
	check((game.pc_profile != null) == desktop, "correct input profile")
	await try_map("city")
	if failures.is_empty():
		await verify_brightness()
	if failures.is_empty():
		await game.show_scene("world")
		check(game.stage.camera.environment.tonemap_exposure < game.stage.daylight_exposure, "world kept city light preference")
		await try_map("world")
	if not desktop and failures.is_empty():
		await verify_mobile_swaps()
	if failures.is_empty():
		await reset_brightness()
	print("FIELD_CONTROLS ", JSON.stringify({"pc": desktop, "checks": checks, "failures": failures}))
	game.drain_retired_scenes(true)
	game.queue_free()
	await process_frame
	# The dummy mixer releases stopped voices on its next audio ticks.
	# Fixed-FPS test frames alone can finish before a single tick elapses.
	var audio := root.get_node_or_null("Sound")
	if is_instance_valid(audio):
		audio.queue_free()
		var audio_deadline := Time.get_ticks_msec() + 750
		while Time.get_ticks_msec() < audio_deadline:
			await process_frame
			OS.delay_msec(4)
		await process_frame
	quit(0 if failures.is_empty() else 1)

func open_brightness() -> HSlider:
	game.show_controls_menu()
	await frames(6)
	var tile: Button = game.modal.find_child("Tile_map_light", true, false)
	if not check(is_instance_valid(tile), "map light tile"):
		return null
	game.modal_scroll.ensure_control_visible(tile)
	await frames(4)
	# Allow for the time-based tap guard on an accelerated headless clock.
	await wait_until(func(): return Time.get_ticks_msec() >= game.modal_scroll.armed_at)
	await click_button(tile)
	await frames(5)
	var bar: HSlider = game.modal.find_child("MapBrightness", true, false)
	if not check(is_instance_valid(bar) and bar.is_visible_in_tree(), "brightness slider opened"):
		return null
	await wait_until(func(): return Time.get_ticks_msec() >= game.modal_scroll.armed_at)
	return bar

func verify_brightness() -> void:
	var bar := await open_brightness()
	if bar == null:
		return
	check(bar.value == 50 and game.dimmer.color.a == 0 and not root.disable_3d, "preview at default without dimming")
	var middle := bar.get_global_rect().get_center()
	var left := middle - Vector2(bar.size.x * 0.3, 0.0)
	var before: float = game.stage.camera.environment.tonemap_exposure
	send_pointer(middle, true)
	slide(middle, left)
	await frames(2)
	check(game.stage.camera.environment.tonemap_exposure < before and game.map_brightness < 50, "preview updates during drag")
	send_pointer(left, false)
	await frames(4)
	await click_button(game.modal.find_child("MapBrightnessDone", true, false))
	var saved := ConfigFile.new()
	check(not game.modal.visible and saved.load(game.HUD_STATE_PATH) == OK and saved.get_value("settings", "map_brightness") == game.map_brightness, "stored brightness after close")

func reset_brightness() -> void:
	var bar := await open_brightness()
	if bar == null:
		return
	check(bar.value < 50 and game.stage.camera.environment.tonemap_exposure < game.stage.daylight_exposure, "map light persisted across scenes")
	await click_button(game.modal.find_child("MapBrightnessReset", true, false))
	check(bar.value == 50 and is_equal_approx(game.stage.camera.environment.tonemap_exposure, game.stage.daylight_exposure), "reset restores this map's exposure")
	game.close_modal()

func verify_mobile_swaps() -> void:
	var forest = game.forest_game
	if not check(is_instance_valid(forest), "adventure loaded before mobile scene changes"):
		return
	for which in ["city", "world", "city"]:
		if which == "city" and not check(forest.actors.rigs.is_empty() and forest.actors.handoffs.is_empty(), "no stale forest actors on the world map"):
			return
		await game.show_scene(which)
		await frames(10)
		check(game.map_name == which and game.scene_cache.size() == 1 and game.scene_cache.has(which), "only current map retained on phone")
		if which == "city":
			if not check(await forest.ensure_world(), "forest restored on city re-entry"):
				return
			if not check(await wait_until(func(): return not forest.actors.rigs.is_empty() and is_instance_valid(forest.actors.root), 15.0), "forest actors reattached"):
				return
			for rig: Variant in forest.actors.rigs.values():
				if not is_instance_valid(rig) or not game.stage.is_ancestor_of(rig):
					check(false, "actor retained outside the current city")
					return

func field_rows() -> Array:
	return fm._armies(game.state).filter(func(a): return a.get("field", false) and fm.own(a) and a.get("status") != "returned")

func send_pointer(at: Vector2, down: bool) -> void:
	if desktop:
		mouse(at, down)
	else:
		touch(at, down)

func slide(from: Vector2, to: Vector2) -> void:
	if desktop:
		mouse_move(from, to)
	else:
		drag_event(from, to)

func hit(at: Vector2, roll := false) -> void:
	send_pointer(at, true)
	if roll:
		# A finger rolling at rest may travel >10 px without leaving a 4px disc.
		var prev := at
		for offset: float in [4.0, -4.0, 3.0, 0.0]:
			slide(prev, at + Vector2(offset, 0))
			prev = at + Vector2(offset, 0)
	send_pointer(at, false)

func click_button(b: Button) -> void:
	var at := b.get_global_rect().get_center()
	if desktop or not Input.emulate_mouse_from_touch:
		hit(at)
	else:
		# Window.push_input bypasses the platform's touch -> mouse conversion.
		# Feed actual touch events into Input for ordinary HUD buttons.
		for down: bool in [true, false]:
			var ev := InputEventScreenTouch.new()
			ev.pressed = down
			ev.position = root.get_final_transform() * at
			ev.window_id = root.get_window_id()
			Input.parse_input_event(ev)
			await step()
	await frames(3)

func try_map(which: String) -> void:
	if not check(await wait_until(func(): return game.map_name == which and fm.enabled() and fm.solids != null and fm.solids.signature == fm.solids.current_key(stage()) and not fm.solids.signature.is_empty(), 40.0), which + " ready"):
		return
	await clear_modals()
	var city := which == "city"
	var p: Vector3
	if city:
		p = find_spot(Vector2(10, 52), 7.0, "", [], true, fm.radius_of({"units": PARTY}), 85)
	else:
		var blocked: Vector3 = stage().ground_point(Vector3(-1, 0, -1))
		await look_at(blocked, 145.0)
		hit(screen(blocked))
		await frames(3)
		check(fm.card.get("reason") == FieldRulesScript.BLOCKED and not fm.overlay.card.visible, "world obstacle rejected at overview zoom")
		p = stage().ground_point(Vector3(-1, 0, 4))
	if not check(p.is_finite(), which + " has a destination"):
		return
	await look_at(p, 36.0 if city else 145.0)
	var hold: Vector3 = stage().target
	var here := screen(p)
	print("POINT ", which, " ",p, " at ", here, " zoom ", stage().camera_zoom, " input emulation ", Input.emulate_mouse_from_touch)
	hit(here, true)
	await frames(3)
	check(hold.is_equal_approx(stage().target), which + " tap did not pan")
	if not check(await wait_until(func(): return fm.overlay.card.visible, 3.0), which + " open field card after pointer jitter"):
		print("MISS ", fm.card, " blocker ", blocker(here), " modal ", game.modal.visible)
		return
	await click_button(fm.overlay.card.go)
	if not check(game.modal.visible, which + " clicked March on the card"):
		return
	var send: Button = root.find_child("MarchSend", true, false)
	if not check(await wait_until(func(): return is_instance_valid(send) and not send.disabled and send.get_meta("route_ready", false), 12.0), which + " route ready"):
		print("PREVIEW ", game.message.text)
		return
	await click_button(send)
	if not check(await wait_until(func(): return field_rows().size() == 1, 5.0), which + " sent exactly one army"):
		print("SEND ",game.message.text)
		return
	var army: Dictionary = field_rows()[0]
	var id := str(army.id)
	await test_post("/test/clock", {"time": float(army.arrivesAt) + 100})
	await refresh()
	await look_at(p, 34.0)
	if not check(await wait_until(func(): return row(id).get("status") == "stationed" and fm.shapes.has(id)), which + " arrived"):
		return
	await frames(12)
	var start := screen(fm.shapes[id].center)
	var dest := Vector2.INF
	for i in 48:
		var q := Vector2(p.x, p.z) + Vector2.from_angle(i * TAU / 48) * 7.0
		var spot: Vector3 = stage().ground_point(Vector3(q.x, 0, q.y))
		if fm._drop_reason(id, fm.ground_at(screen(spot))).is_empty():
			dest = screen(spot)
			break
	if not check(dest.is_finite(), which + " free drop target"):
		return
	hold = stage().target
	send_pointer(start, true)
	slide(start, dest)
	await frames(2)
	check(fm.dragging() and fm.grab.get("reason") == "", which + " holding own army")
	send_pointer(dest, false)
	check(stage().target.is_equal_approx(hold), which + " camera stayed still during drag")
	if not check(await wait_until(func(): return int(row(id).get("moves", 0)) == 1, 5.0), which + " same army moved once"):
		return
	await test_post("/test/clock", {"time": float(row(id).arrivesAt) + 100})
	await refresh()
	if not check(await wait_until(func(): return row(id).get("status") == "stationed" and fm.shapes.has(id)), which + " reached new position"):
		return
	await frames(10)
	hit(screen(fm.shapes[id].center))
	await frames(6)
	if not check(fm.overlay.return_button.visible, which + " selected, return offered"):
		return
	await click_button(fm.overlay.return_button)
	if not check(await wait_until(func(): return row(id).get("status") == "returning", 5.0), which + " recall button worked"):
		return
	await test_post("/test/clock", {"time": float(row(id).returnsAt) + 100})
	await refresh()
	check(field_rows().is_empty(), which + " army home")
	check(await wait_until(func(): return not fm.shapes.has(id) and not fm.overlay.return_button.visible, 4.0), which + " no army or recall control after arrival")
