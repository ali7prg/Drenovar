extends RefCounted
## What an upgrade gives: the Town Hall, «Upgrade» (level I → II, the cost, the next level's model
## turned with the mouse), the confirmation, the building site, and the finished Town Hall II.
const C = preload("common.gd")

func run(d: Node) -> void:
	var game: Node = d.game
	await C.play_until(d, "tree")
	d.own_camera(true)
	game.message.text = ""
	var zoom := float(d.env("CAM_ZOOM", "32"))
	var hall := C.marker(d, "B01")
	# The Town Hall right of the quest board and low enough for its ring to open clear of the top bar.
	C.frame_point(d, hall.position, Vector2(float(d.env("HALL_SX", "830")), float(d.env("HALL_SY", "440"))), zoom)
	await d.secs(0.5)
	var hall_at: Vector2 = d.screen_of(hall.position) + Vector2(0, 26)
	d.show_pointer(hall_at + Vector2(210, 150))

	# ---------------------------------------------------------------- the window
	await d.take("upgrade_ui")
	await d.secs(0.5)
	await d.click(hall_at, 0.6)
	await d.until(func(): return game.action_ring.is_open() and C.ring_button(d, "Upgrade") != null, 5.0)
	await d.secs(0.45)
	await d.click_control(C.ring_button(d, "Upgrade"), Vector2.ZERO, 0.45)
	await d.until(func(): return game.modal.visible and game.modal_hero.get_node_or_null("BuildingStage") != null, 10.0)
	var model: Node = game.modal_hero.get_node_or_null("BuildingStage")
	await d.until(func(): return int(model.get("models_placed")) >= 2, 10.0)
	d.mark("window_open")
	await d.secs(0.7)
	# The next level's model, turned by hand.
	var r: Rect2 = model.get_global_rect()
	var a := r.position + r.size * Vector2(0.62, 0.56)
	await d.drag(a, a + Vector2(-r.size.x * 0.30, 0), 1.25)
	d.say("model spin %s levels %s" % [model.get("spin"), model.get("levels")])
	await d.secs(0.25)
	var box: Node = d.named("KitTimeAction")
	var up: BaseButton = null
	for b in box.find_children("*", "BaseButton", true, false):
		up = b
	await d.click_control(up)
	d.mark("upgrade_pressed")
	await d.until(func(): return d.button_with("Start") != null and d.named("QuotePending") == null, 10.0)
	await d.secs(0.7)
	await d.click_control(d.button_with("Start"))
	d.mark("start_pressed")
	await d.until(func(): return game.modal.visible and game.modal_title.text == "Settlement queues", 10.0)
	await d.secs(1.1)
	d.cut(false)

	# ---------------------------------------------------------------- the site
	game.close_modal()
	game.message.text = ""
	d.hide_pointer()
	await d.secs(0.6)
	var order: Dictionary = C.open_orders(d)[0]
	d.say("order ends in %.0f s" % (float(order.ends_at) - game.server_time() / 1000.0))
	# Past the delivery, to the hammering.
	d.set_fast(true)
	d.jump(14.0)
	await d.secs(1.0)
	await d.take("upgrade_site")
	await d.secs(3.2)
	d.cut()
	# ---------------------------------------------------------------- done
	var left: float = float(order.ends_at) - game.server_time() / 1000.0
	d.jump(left - 2.6)
	await d.secs(0.4)
	await d.take("upgrade_done")
	await d.until(func(): return C.building_level(d, "B01") == 2, 20.0)
	d.mark("level_2")
	await d.secs(4.0)
	d.cut()
	d.say("hall %d stock %s" % [C.building_level(d, "B01"), game.state.v6.stock])
