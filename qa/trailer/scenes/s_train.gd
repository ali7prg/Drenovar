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
	if d.env("PARADE_ONLY", "") == "1":
		# Re-shoot of the last take: the training itself goes by off camera.
		await C.command(d, {"kind": "v6", "intent": {"kind": "train", "unit": "ENG-01", "quantity": 10, "economy_version": game.state.economy_version}})
		if game.modal.visible:
			game.close_modal()
		d.jump(302.0)
		await d.until(func(): return int(game.state.v6.healthy.get("ENG-01", 0)) >= 13, 30.0)
		await d.secs(1.0)
	else:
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
	# The squad stands on the drill yard under the crowns of the trees beside it: as a player would,
	# the builder first fells the few trees that hide the yard from the camera (the game's own job).
	if d.env("CLEAR_YARD", "1") == "1":
		for round in 2:
			var hiding: Array = []
			var centre := squad_middle(s)
			for tree in s.selectable_trees:
				if tree.id in game.state.city.get("progress", {}).get("felled", []):
					continue
				var gap: Vector3 = s.array_point(tree.p) - centre
				var along := (gap.x + gap.z) * 0.7071      # toward the camera
				var across := absf(gap.x - gap.z) * 0.7071
				if along > -3.0 and along < 12.0 and across < 7.0:
					hiding.append(str(tree.id))
			d.say("trees over the yard: %s" % str(hiding))
			for id in hiding.slice(0, 6):
				await C.command(d, {"kind": "resource", "action": "tree", "id": id})
				d.jump(6.0)
				await d.until(func(): return id in game.state.city.get("progress", {}).get("felled", []), 20.0)
			await d.secs(1.0)
			if hiding.is_empty():
				break
		game.message.text = ""
	var middle := squad_middle(s)
	var count: int = s.parade_slots.size()
	d.say("parade centre %s, figures %d at %s" % [s.parade_center, count, middle])
	var where := Vector2(float(d.env("PARADE_SX", "900")), float(d.env("PARADE_SY", "420")))
	C.frame_point(d, middle, where, 27.0)
	var wide: Vector3 = s.target
	C.frame_point(d, middle, where, float(d.env("PARADE_ZOOM", "22")))
	var close: Vector3 = s.target
	d.camera_set(wide, 27.0)
	await d.secs(0.6)
	await d.take("train_parade")
	d.camera_to(close, float(d.env("PARADE_ZOOM", "22")), 3.4, "out", false)
	await d.secs(3.6)
	d.cut()

func squad_middle(s: Node) -> Vector3:
	var middle := Vector3.ZERO
	for slot in s.parade_slots:
		middle += slot.position
	return middle / maxf(1.0, s.parade_slots.size())
