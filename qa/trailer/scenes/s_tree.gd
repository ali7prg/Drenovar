extends RefCounted
## The quiet settlement and the «Fell a tree» quest: the quest on the board, a click on a tree at
## the edge of the settlement, the builder at work, the tree down (+wood), the reward claimed.
const C = preload("common.gd")

func run(d: Node) -> void:
	var game: Node = d.game
	var s: Node = d.stage()
	await C.play_until(d, "camp")
	d.own_camera(true)
	game.message.text = ""
	var view := Vector3(float(d.env("CAM_X", "3")), 0, float(d.env("CAM_Z", "3")))
	var zoom := float(d.env("CAM_ZOOM", "38"))

	# ---------------------------------------------------------------- the quiet settlement
	# Arrives from the forest side (the cold open ends on a fast move this way) and settles.
	d.hud(false)
	d.camera_set(view + Vector3(13, 0, 9), zoom - 6.0)
	await d.secs(0.3)
	await d.take("settlement")
	d.camera_to(view, zoom, 2.2, "out", false)
	await d.secs(2.6)
	d.cut(false)
	d.hud(true)
	await d.frames(2)

	# ---------------------------------------------------------------- the quest and the tree
	var want := Vector2(float(d.env("TREE_SX", "930")), float(d.env("TREE_SY", "400")))
	var best: Dictionary = {}
	var best_gap := INF
	for tree in s.selectable_trees:
		var p: Vector3 = s.array_point(tree.p)
		if Vector2(p.x, p.z).length() > 35.0 or str(tree.name) != d.env("TREE_KIND", "Pine"):
			continue
		var at: Vector2 = d.screen_of(p + Vector3.UP * 7.0 * float(tree.get("scale", 1.0)) * 0.45)
		if at.distance_to(want) < best_gap:
			best_gap = at.distance_to(want)
			best = tree
	var foot: Vector3 = s.array_point(best.p)
	var crown := foot + Vector3.UP * 7.0 * float(best.get("scale", 1.0)) * 0.45
	d.say("tree %s %s wood %s at %s screen %s" % [best.id, best.name, best.get("wood"), foot, d.screen_of(crown)])
	var row: Node = d.named("Quest_tree")
	var row_rect: Rect2 = row.get_global_rect() if row != null else Rect2(52, 220, 430, 80)
	d.show_pointer(row_rect.position + Vector2(row_rect.size.x * 0.55, row_rect.size.y * 0.5))
	await d.take("tree_click")
	await d.secs(0.9)
	await d.click(d.screen_of(crown), 0.75)
	await d.until(func(): return d.button_with("Fell") != null, 10.0)
	await d.secs(0.85)
	await d.click_control(d.button_with("Fell"))
	d.mark("fell_pressed")
	await d.until(func(): return not game.modal.visible, 5.0)
	# The pointer steps aside; the builder walks up and swings.
	await d.move(d.screen_of(crown) + Vector2(120, 70), 0.5)
	await d.until(func(): return C.quest(d, "tree").get("ready", false), 15.0)
	d.mark("tree_down")
	await d.secs(1.9)
	# ---------------------------------------------------------------- the reward
	var claim: BaseButton = C.claim_button(d, "tree")
	if claim != null:
		await d.click_control(claim)
		d.mark("claimed")
	await d.secs(2.6)
	d.cut()
	d.say("stock %s message «%s»" % [game.state.v6.stock, game.message.text])
