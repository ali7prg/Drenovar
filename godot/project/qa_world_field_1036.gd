extends "res://qa_field_march_1035.gd"
## Use a fresh local qa-v6-1022-server.mjs (adventure on, Hall V).
## godot --headless --path godot/project --fixed-fps 30 -s qa_world_field_1036.gd -- --server=http://127.0.0.1:8816
## With --report=/tmp/world.json, check all sampled points using godot/tools/qa-world-field-1036.mjs.
const WorldRules = preload("res://src/field_march/world_field_rules.gd")
const PARTY := {"ENG-01": 6}


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var local_server := false
	for arg in args:
		if arg.begins_with("--server="):
			local_server = arg.trim_prefix("--server=http://127.0.0.1:").is_valid_int()
	if not local_server or args.has("--hosted"):
		push_error("Use the synthetic loopback server")
		quit(2)
		return
	root.size = Vector2i(1600, 900)
	game = load("res://main.tscn").instantiate()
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
	await refresh()
	await settle_city()
	await game.show_scene("world")
	if check(await wait_until(func(): return game.map_name == "world" and fm.enabled() and fm.solids != null and fm.solids.signature == "world", 30.0), "world field ready"):
		await exercise()
	print("WORLD_FIELD_QA ", JSON.stringify({"checks": checks, "failures": failures, "stats": fm.stats}))
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)


## Finish the city's asynchronous forest setup before switching maps in the fixture.
## An early exit can otherwise leave a suspended terrain or fog update behind.
func settle_city() -> void:
	if game.forest_game != null and await game.forest_game.ensure_world(60000):
		var forest = game.stage.forest_world
		await wait_until(func(): return not forest.fog.target_pending())


func field_rows() -> Array:
	return game.state.world.armies.filter(func(a): return a.get("field", false) and fm.own(a) and a.get("status") != "returned")


func row(id: String) -> Dictionary:
	for a: Dictionary in field_rows():
		if str(a.id) == id:
			return a
	return {}


func exercise() -> void:
	var version: int = int(game.state.v6.world_field_march)
	game.state.v6.world_field_march = 0
	check(not fm.enabled(), "older servers offer no world field orders")
	game.state.v6.world_field_march = version
	check(fm.world_rules.sites.size() == 64, "all town sites including empty plots")
	check(fm.world_rules.patrols.size() == 27, "world patrols")
	check(fm.card_verdict(Vector2(141, 0)) == FieldRulesScript.BLOCKED, "world boundary")
	check(fm.card_verdict(Vector2(46, -40)) == FieldRulesScript.BLOCKED, "lake")
	check(fm.card_verdict(fm.world_rules.sites[0]) == WorldRules.OCCUPIED, "settlement")
	var samples := []
	var open: Array[Vector2] = []
	var solids := 0
	for x in range(-141, 142, 5):
		for z in range(-111, 112, 5):
			for delta in [Vector2.ZERO, Vector2(1.73, -2.49)]:
				var p: Vector2 = Vector2(x, z) + delta
				var reason: String = fm.verdict(p, PARTY)
				var px := snappedf(p.x, 0.01)
				var pz := snappedf(p.y, 0.01)
				var y := WorldRules.height(px, pz, game.data.worldRivers)
				samples.append([px, pz, y, reason])
				if reason.is_empty() and absf(x) < 82 and absf(z) < 62:
					open.append(p)
				elif reason == FieldRulesScript.BLOCKED and y > WorldRules.MIN_HEIGHT and absf(px) <= 140 and absf(pz) <= 110:
					solids += 1
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):
			var f := FileAccess.open(arg.trim_prefix("--report="), FileAccess.WRITE)
			f.store_string(JSON.stringify({"units": PARTY, "samples": samples}, "", false, true))
			f.close()
	check(solids > 100, "world objects block destinations on dry land")
	if not check(open.size() > 3, "world has open ground"):
		return
	open.sort_custom(func(a, b): return a.length_squared() < b.length_squared())
	var point := Vector3.INF
	for q: Vector2 in open.slice(0, 20):
		var result: Dictionary = await game.request("march-preview", {"map": "world", "point": {"x": q.x, "z": q.y}, "units": PARTY})
		if not result.get("path", []).is_empty():
			point = stage().ground_point(Vector3(q.x, 0, q.y))
			break
	if not check(point != Vector3.INF, "world preview has a route"):
		return
	await look_at(point, 30.0)
	await clear_modals()
	tap(screen(point))
	await frames(3)
	if not check(fm.overlay.card.visible, "world ground tap opens the field card"):
		return
	fm.overlay.card.go.emit_signal("pressed")
	await frames(3)
	var order: Dictionary = fm.order(PARTY)
	check(order.map == "world" and not order.has("wall"), "world order omits city gates")
	var send: Button = root.find_child("MarchSend", true, false)
	if not check(await wait_until(func(): return send != null and not send.disabled and send.get_meta("route_ready", false), 12.0), "party preview accepted"):
		return
	send.emit_signal("pressed")
	if not check(await wait_until(func(): return field_rows().size() == 1), "field march sent"):
		return
	var army: Dictionary = field_rows()[0]
	var id := str(army.id)
	check(army.map == "world" and army.fieldPoint is Dictionary and army.homePoint is Dictionary, "movement metadata projected")
	await test_post("/test/clock", {"time": float(army.arrivesAt) + 100})
	await refresh()
	if not check(await wait_until(func(): return row(id).get("status") == "stationed" and fm.shapes.has(id)), "standing army after refresh"):
		return
	var held: Dictionary = row(id).fieldPoint
	check(fm.card_verdict(Vector2(held.x, held.z)) == FieldRulesScript.TAKEN, "another troop cannot use its spot")
	await game.show_scene("city")
	await frames(5)
	check(not fm.rows.has(id), "world army is absent in the city")
	await settle_city()
	await game.show_scene("world")
	await look_at(point, 30.0)
	if not check(await wait_until(func(): return fm.shapes.has(id) and fm.solids.signature == "world"), "world army survives map changes"):
		return
	check(fm._drop_reason(id, point) == FieldRulesScript.HERE, "a drag onto the current position cannot send")
	var target := Vector3.INF
	var preview := {}
	for i in 48:
		var q := Vector2(held.x, held.z) + Vector2.from_angle(i * TAU / 48) * 7.0
		var spot: Vector3 = stage().ground_point(Vector3(q.x, 0, q.y))
		var hit: Vector3 = fm.ground_at(screen(spot))
		if not fm._drop_reason(id, hit).is_empty():
			continue
		preview = await game.request("march-preview", {"armyId": id, "point": {"x": snappedf(hit.x, 0.01), "z": snappedf(hit.z, 0.01)}})
		if preview.get("path", []).size() > 1:
			target = spot
			break
	if not check(target != Vector3.INF, "a nearby spot for a drag"):
		return
	var start := screen(fm.shapes[id].center)
	mouse(start, true)
	await step()
	mouse_move(start, screen(target))
	await frames(2)
	check(fm.dragging() and fm.grab.get("reason", "") == "", "a world army can be dragged")
	mouse(screen(target), false)
	if not check(await wait_until(func(): return int(row(id).get("moves", 0)) > 0 and row(id).get("fieldPoint") != held), "fieldMove keeps the world army id"):
		return
	check(row(id).path == preview.path, "a stationed army receives its previewed route")
	await fm.recall(id)
	check(row(id).get("status") == "returning", "world army returning")
	if row(id).get("returnsAt") != null:
		await test_post("/test/clock", {"time": float(row(id).returnsAt) + 100})
		await refresh()
		check(field_rows().is_empty(), "recalled army returned home")
