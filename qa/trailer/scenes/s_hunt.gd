extends RefCounted
## The first hunt: «Hunt targets» → Tenerys → the squad marches out → the fight in the glade →
## «Victory». Two versions of the same play (HUNT_STYLE):
##   play   the HUD on, the player's clicks, the march, the fight and the result (the climax);
##   open   no HUD, close on the beast as the squad reaches it (the cold open of the trailer);
##   kill   the same play, recorded from the last blows to the result window opening by itself.
const C = preload("common.gd")

func beast_marker(d: Node, id: String) -> Vector3:
	for m in d.stage().creature_markers:
		if m.id == id:
			return m.position - Vector3.UP * 2.5
	return Vector3.INF

func army_position(d: Node) -> Vector3:
	var markers: Array = d.stage().army_markers
	return markers[0].position if not markers.is_empty() else Vector3.INF

func run(d: Node) -> void:
	var game: Node = d.game
	var style: String = d.env("HUNT_STYLE", "play")
	var fight_zoom := float(d.env("HUNT_ZOOM", "24" if style == "play" else "17"))
	await C.play_until(d, "train")
	d.own_camera(true)
	var beast: Dictionary = game.state.encounters[0]
	for e in game.state.encounters:
		if int(e.level) == 1:
			beast = e
	d.say("beast %s level %s at %s" % [beast.id, beast.level, beast.position])
	# The quest board folded, as a player who knows the way keeps it.
	var board: Node = game.story_flow.board
	if board != null and not board.folded:
		board.toggle_fold()
	d.camera_set(Vector3(2, 0, 6), 46.0)
	game.message.text = ""
	await d.secs(0.5)

	# ---------------------------------------------------------------- the player's clicks
	game.show_city_hunt()
	await d.until(func(): return d.named("Hunt_" + str(beast.id)) != null, 10.0)
	await d.secs(0.6)
	var card: Node = d.named("Hunt_" + str(beast.id))
	var open_button: BaseButton = null
	for b in card.find_children("*", "BaseButton", true, false):
		open_button = b
	d.show_pointer(Vector2(820, 470))
	if style == "play":
		await d.take("hunt_ui")
		await d.secs(0.45)
	else:
		await d.secs(0.45)
	await d.click_control(open_button)
	await d.until(func(): return d.button_with("Attack") != null, 10.0)
	await d.secs(0.75)
	await d.click_control(d.button_with("Attack"))
	await d.until(func(): return d.named("MarchSend") != null, 10.0)
	await d.secs(0.9)
	await d.click_control(d.named("MarchSend"))
	d.mark("march_sent")
	await d.until(func(): return not game.state.get("armies", []).is_empty(), 10.0)
	var army: Dictionary = game.state.armies[0]
	var sent_ms: float = game.server_time()
	var arrive_ms := float(army.arrivesAt)
	d.say("march: now %.1f arrives in %.1f s, units %s" % [sent_ms / 1000.0, (arrive_ms - sent_ms) / 1000.0, army.get("units")])
	await d.secs(0.5)
	if style == "play":
		d.cut()
	d.hide_pointer()
	game.message.text = ""

	# ---------------------------------------------------------------- the march
	await d.until(func(): return army_position(d) != Vector3.INF and game.server_time() >= float(army.get("startsAt", sent_ms)) + 1600.0, 10.0)
	if style == "play":
		var at := army_position(d)
		d.camera_set(Vector3(at.x + 3.0, 0, at.z + 1.0), 27.0)
		await d.take("hunt_march")
		for i in int(3.2 * d.fps):
			at = army_position(d)
			if at != Vector3.INF:
				var s: Node = d.stage()
				s.target = s.target.lerp(Vector3(at.x + 3.0, 0, at.z + 1.0), 0.10)
				s.commit_direct_manipulation()
			await d.frames(1)
		d.cut()

	# ---------------------------------------------------------------- the glade
	var spot := beast_marker(d, str(beast.id))
	var lead := 3.4 if style == "play" else 3.0
	await d.until(func(): return game.server_time() >= arrive_ms - lead * 1000.0, 30.0)
	spot = beast_marker(d, str(beast.id))
	# The beast right of centre and a little low: the squad comes down from the settlement (screen top).
	var offset := Vector3(-2.5, 0, -2.5) if style == "play" else Vector3(-1.2, 0, -1.2)
	if style == "open":
		d.hud(false)
	d.camera_set(spot + offset, fight_zoom + (3.0 if style == "play" else 2.0))
	if style != "kill":
		await d.take("hunt_fight" if style == "play" else "open_beast")
	d.camera_to(spot + offset, fight_zoom, 3.0, "out", false)
	await d.until(func(): return not game.state.armies.is_empty() and game.state.armies[0].status == "fighting", 20.0)
	d.mark("fight_start")
	var ends_ms := float(game.state.armies[0].get("battleEndsAt", game.server_time() + 6000.0))
	d.say("fight: %.1f s" % ((ends_ms - float(game.state.armies[0].battleAt)) / 1000.0))
	if style == "open":
		# The cold open needs the charge and the first clash only.
		await d.secs(3.4)
		d.cut()
		d.hud(true)
		return
	await d.until(func(): return game.server_time() >= ends_ms, 30.0)
	d.mark("fight_end")
	if style == "kill":
		# The picture of the fight runs on after the realm has settled it: the last blows, the beast
		# down, the squad turning home, and the result window opening by itself.
		await d.secs(float(d.env("KILL_LEAD", "3.6")))
		await d.take("hunt_kill")
		await d.until(func(): return game.modal.visible and game.modal_title.text == "Victory", 30.0)
		d.mark("victory_opens")
		await d.secs(3.4)
		d.cut()
		return
	await d.secs(2.2)
	d.cut()

	# ---------------------------------------------------------------- the result
	await d.until(func(): return game.modal.visible and game.modal_title.text == "Victory", 30.0)
	d.set_fast(false)
	await d.frames(2)
	# The window slides in: recorded from the frame it opened on would miss it, so it is opened again.
	game.close_modal()
	await d.secs(0.4)
	await d.take("hunt_victory")
	await d.secs(0.3)
	game.show_report(game.state.reports[0], true)
	await d.secs(3.2)
	d.cut()
	d.say("reports %s" % JSON.stringify(game.state.reports[0].get("rewards", {})))
