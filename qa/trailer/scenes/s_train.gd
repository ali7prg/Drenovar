extends RefCounted
## From townsfolk to soldiers: the Infantry Barracks, «Training», ten Spearmen, «Train», the
## order running, the squad trained — and the same soldiers on the parade ground.
const C = preload("common.gd")

func run(d: Node) -> void:
	var game: Node = d.game
	var s: Node = d.stage()
	await C.play_until(d, "hall")
	d.own_camera(true)
	game.message.text = ""
	var zoom := float(d.env("CAM_ZOOM", "32"))
	var barracks := C.marker(d, "B11")
	C.frame_point(d, barracks.position, Vector2(float(d.env("BARRACKS_SX", "800")), float(d.env("BARRACKS_SY", "430"))), zoom)
	await d.secs(0.5)
	var at: Vector2 = d.screen_of(barracks.position) + Vector2(0, 26)
	d.show_pointer(at + Vector2(260, 60))

	# ---------------------------------------------------------------- the barracks window
	await d.take("train_ui")
	await d.secs(0.4)
	await d.click(at, 0.6)
	await d.until(func(): return game.action_ring.is_open() and C.ring_button(d, "Training") != null, 5.0)
	await d.secs(0.45)
	await d.click_control(C.ring_button(d, "Training"), Vector2.ZERO, 0.45)
	await d.until(func(): return d.named("RecruitTrain") != null, 10.0)
	d.mark("window_open")
	await d.secs(1.5)
	await d.click_control(d.named("RecruitTrain"))
	d.mark("train_pressed")
	await d.until(func(): return d.named("RecruitTimeLeft") != null, 10.0)
	await d.secs(1.8)
	d.cut(false)

	# ---------------------------------------------------------------- trained
	var order: Dictionary = C.open_orders(d)[0]
	var left: float = float(order.ends_at) - game.server_time() / 1000.0
	d.say("training ends in %.0f s" % left)
	d.jump(left - 3.2)
	# The window learns the new time from the realm at once (otherwise at its next poll, seconds later).
	await d.refresh()
	await d.secs(0.2)
	await d.take("train_done")
	await d.until(func(): return int(game.state.v6.healthy.get("ENG-01", 0)) >= 13, 20.0)
	d.mark("trained")
	await d.secs(2.8)
	d.cut()
	var toast: Node = d.named("StageToast")
	d.say("stage toast %s «%s»; army %s" % [toast, toast.get("text") if toast != null else "", game.state.v6.healthy])

	# ---------------------------------------------------------------- the same soldiers, in town
	game.close_modal()
	game.message.text = ""
	d.hide_pointer()
	var parade: Vector3 = s.parade_center
	d.say("parade %s ranks %d" % [parade, s.parade.get_child_count()])
	d.camera_set(parade + Vector3(1.5, 0, 1.5), 27.0)
	await d.secs(0.6)
	await d.take("train_parade")
	d.camera_to(parade + Vector3(0.5, 0, 0.5), 24.0, 3.5, "out", false)
	await d.secs(3.6)
	d.cut()
