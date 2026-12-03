extends RefCounted
## What comes later: a settlement at Town Hall III (grown off camera through the game's own
## orders), the «Map» button, the world map with the player's own settlement on it, and a last
## wide look at the town.
const C = preload("common.gd")

func run(d: Node) -> void:
	var game: Node = d.game
	await C.play_until(d, "train")
	await C.grow(d, 3)
	for q in game.state.v6.starter:
		if q.claimable:
			await C.claim(d, str(q.id))
	await d.realm([{"op": "army", "units": {"ENG-01": 48, "ENG-02": 36}}])
	var board: Node = game.story_flow.board
	if board != null and not board.folded:
		board.toggle_fold()
	game.message.text = ""
	d.own_camera(true)
	var town := Vector3(float(d.env("CAM_X", "-3")), 0, float(d.env("CAM_Z", "2")))
	d.camera_set(town, 50.0)
	# The map scene loads in the background a few seconds after the settlement rests (the game's own prewarm).
	await d.secs(6.0)
	d.say("hall %d, world lock %s, stock %s" % [C.building_level(d, "B01"), game.nav_buttons.world.get("locked"), game.state.v6.stock])

	# ---------------------------------------------------------------- the town, and «Map»
	var map_button: Control = game.nav_buttons.world
	d.show_pointer(d.center_of(map_button) + Vector2(-330, -210))
	if d.env("WORLD_STYLE", "") != "city":
		await d.take("late_town")
	d.camera_to(town, 46.0, 2.4, "out", false)
	await d.secs(1.3)
	await d.click_control(map_button, Vector2(0, -8))
	d.mark("map_pressed")
	var ok: bool = await d.until(func(): return game.map_name == "world" and not game.scene_loading, 120.0)
	d.say("world open %s" % ok)
	await d.secs(0.4)
	d.cut(false)

	# ---------------------------------------------------------------- the world map
	d.hide_pointer()
	d.own_camera(true)
	var s: Node = d.stage()
	var home := Vector3.ZERO
	for m in s.place_markers:
		if str(m.get("kind", "")) == "settlement" and str(m.get("item", {}).get("id", "")) == game.player_id:
			home = Vector3(m.position.x, 1.0, m.position.z)
	d.say("home on the map %s; start target %s zoom %s" % [home, s.target, s.zoom])
	d.camera_set(home + Vector3(float(d.env("W_DX", "26")), 0, float(d.env("W_DZ", "18"))), float(d.env("W_Z0", "190")))
	await d.secs(0.8)
	var city_only: bool = d.env("WORLD_STYLE", "") == "city"
	if not city_only:
		await d.take("world_map")
	d.camera_to(home + Vector3(2, 0, 3), float(d.env("W_Z1", "62")), 4.2, "inout", false)
	await d.secs(5.0)
	if not city_only:
		d.cut()
	else:
		# The landmark: the player's own settlement, tapped on the map.
		var mine := Vector3.ZERO
		for m in s.place_markers:
			if str(m.get("kind", "")) == "settlement" and str(m.get("item", {}).get("id", "")) == game.player_id:
				mine = m.position
		d.show_pointer(d.screen_of(mine) + Vector2(230, 150))
		await d.take("world_city")
		await d.secs(0.5)
		await d.click(d.screen_of(mine), 0.7)
		d.mark("city_pressed")
		await d.until(func(): return game.modal.visible, 5.0)
		await d.secs(0.4)
		d.dump(40)
		await d.secs(2.4)
		d.cut()
		return

	# ---------------------------------------------------------------- back in town: the last wide look
	await game.show_scene("city")
	await d.until(func(): return game.map_name == "city" and not game.scene_loading, 120.0)
	d.own_camera(true)
	d.hud(false)
	game.message.text = ""
	d.camera_set(town + Vector3(-2, 0, -2), 40.0)
	await d.secs(1.0)
	await d.take("final_wide")
	d.camera_to(town, 58.0, 4.5, "out", false)
	await d.secs(4.6)
	d.cut()
	d.hud(true)
