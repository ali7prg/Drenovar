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

	if d.env("TREE_ONLY", "") != "1":
		await quiet_settlement(d, view, zoom)

	# ---------------------------------------------------------------- the quest and the tree
	var tree := clear_tree(d)
	var foot: Vector3 = s.array_point(tree.p)
	var height := 7.0 * float(tree.get("scale", 1.0))
	d.say("tree %s %s wood %s at %s" % [tree.id, tree.name, tree.get("wood"), foot])
	# Wide: the quest board on the left, the houses, the tree right of them.
	frame_point(d, foot, Vector2(float(d.env("TREE_SX", "940")), float(d.env("TREE_SY", "300"))), zoom)
	await d.secs(0.4)
	var crown := foot + Vector3.UP * height * 0.45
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
	var heard: int = d.sounds.size()
	await d.until(func(): return not game.modal.visible, 5.0)
	await d.move(d.screen_of(crown) + Vector2(150, 96), 0.5)
	# The builder walks up; the picture changes on his first blow.
	await d.until(func(): return d.sounds.slice(heard).any(func(row): return row.stem == "city/axe"), 8.0)
	d.cut(false)
	# ---------------------------------------------------------------- close: the builder, the fall, the reward
	frame_point(d, foot, Vector2(float(d.env("CHOP_SX", "900")), float(d.env("CHOP_SY", "400"))), float(d.env("CHOP_ZOOM", "24")))
	d.show_pointer(Vector2(1120, 560))
	await d.take("tree_chop", 0)
	d.mark("first_blow")
	await d.until(func(): return C.quest(d, "tree").get("ready", false), 15.0)
	d.mark("tree_down")
	await d.secs(1.7)
	var claim: BaseButton = C.claim_button(d, "tree")
	if claim != null:
		await d.click_control(claim)
		d.mark("claimed")
	await d.secs(2.6)
	d.cut()
	d.say("stock %s message «%s»" % [game.state.v6.stock, game.message.text])

## Puts the ground point `at` on the screen point `where` (canvas units) at the given zoom.
func frame_point(d: Node, at: Vector3, where: Vector2, zoom: float) -> void:
	var s: Node = d.stage()
	d.camera_set(Vector3(at.x, 0, at.z), zoom)
	var centre: Vector2 = d.screen_of(at)
	var ground: Vector3 = s.ground_at(centre + (centre - where))
	d.camera_set(Vector3(ground.x, 0, ground.z), zoom)

## The pine on the lawn behind the Town Hall: it stands clear of other crowns and roofs as the
## camera sees it (chosen on stills of the candidates), so the builder at its trunk is in view.
func clear_tree(d: Node) -> Dictionary:
	var wanted: String = d.env("TREE_ID", "village-tree-7")
	for tree in d.stage().selectable_trees:
		if str(tree.id) == wanted:
			return tree
	return d.stage().selectable_trees[0]

## Arrives from the forest side (the cold open ends on a fast move this way) and settles.
func quiet_settlement(d: Node, view: Vector3, zoom: float) -> void:
	d.hud(false)
	d.camera_set(view + Vector3(13, 0, 9), zoom - 6.0)
	await d.secs(0.3)
	await d.take("settlement")
	d.camera_to(view, zoom, 2.2, "out", false)
	await d.secs(2.6)
	d.cut(false)
	d.hud(true)
	await d.frames(2)
