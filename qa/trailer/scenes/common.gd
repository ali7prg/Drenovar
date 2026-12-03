extends RefCounted
## Shared steps of the trailer scenes: finding things in the settlement and playing the off-camera
## parts of a session (what the player did before the shot) through the game's own commands.

static func marker(d: Node, concept: String) -> Dictionary:
	for m in d.stage().place_markers:
		if str(m.get("item", {}).get("conceptType", "")) == concept:
			return m
	return {}

## Puts the ground point `at` on the screen point `where` (canvas units) at the given zoom.
static func frame_point(d: Node, at: Vector3, where: Vector2, zoom: float) -> void:
	var s: Node = d.stage()
	d.camera_set(Vector3(at.x, 0, at.z), zoom)
	var centre: Vector2 = d.screen_of(Vector3(at.x, 0, at.z))
	var ground: Vector3 = s.ground_at(centre + (centre - where))
	d.camera_set(Vector3(ground.x, 0, ground.z), zoom)

static func building_level(d: Node, concept: String) -> int:
	for b in d.game.state.v6.buildings:
		if b.type == concept:
			return int(b.level)
	return 0

static func quest(d: Node, id: String) -> Dictionary:
	for q in d.game.state.v6.get("starter", []):
		if q.id == id:
			return q
	return {}

static func open_orders(d: Node) -> Array:
	return d.game.state.v6.orders.filter(func(o): return o.get("status", "") not in ["completed", "cancelled"])

static func ring_button(d: Node, caption: String) -> BaseButton:
	for b in d.game.action_ring.buttons:
		if b.tooltip_text == caption:
			return b
	return null

## The quest row's «Claim» button on the settlement screen, or null.
static func claim_button(d: Node, id: String) -> BaseButton:
	var row: Node = d.named("Quest_" + id)
	return row.find_child("Claim", true, false) as BaseButton if row != null else null

## Off camera: a command the player gave earlier in the session (same commands the buttons send).
static func command(d: Node, body: Dictionary) -> void:
	await d.until(func(): return not d.game.busy, 30.0)
	var ok: bool = await d.game.command(body)
	if not ok:
		d.say("off-camera command failed: %s → «%s»" % [JSON.stringify(body).left(160), d.game.message.text])
	await d.frames(4)

## Off camera: the quest is claimed (its reward lands in the stores).
static func claim(d: Node, id: String) -> void:
	await command(d, {"kind": "starter71", "objectiveId": id})
	d.game.story_flow.refresh_flag()
	if d.game.modal.visible:
		d.game.close_modal()
	await d.frames(6)

## Off camera: the first minutes of the settlement up to the given step, the way a player would
## have played them. Steps in order: "camp" (visit the lumber camp, claim), "tree" (fell a tree,
## claim), "hall" (Town Hall II, claim), "train" (ten spearmen, claim).
static func play_until(d: Node, step: String) -> void:
	var order := ["camp", "tree", "hall", "train"]
	var upto := order.find(step)
	if upto < 0:
		return
	var game: Node = d.game
	# camp
	await command(d, {"kind": "v6collect"})
	await claim(d, "wood")
	if upto >= 1:
		var tree_id := ""
		for tree in d.stage().selectable_trees:
			var p: Vector3 = d.stage().array_point(tree.p)
			if Vector2(p.x, p.z).length() < 34.0 and Vector2(p.x - 16.0, p.z + 30.0).length() < 14.0:
				tree_id = str(tree.id)   # a tree behind the settlement, out of the shots
				break
		await command(d, {"kind": "resource", "action": "tree", "id": tree_id})
		d.jump(6.0)
		await d.until(func(): return quest(d, "tree").get("ready", false), 20.0)
		await claim(d, "tree")
	if upto >= 2:
		await command(d, {"kind": "v6", "intent": {"kind": "construction", "building": "B01", "target": 2, "economy_version": game.state.economy_version}})
		if game.modal.visible:
			game.close_modal()
		d.jump(92.0)
		await d.until(func(): return building_level(d, "B01") == 2, 30.0)
		await claim(d, "hall")
	if upto >= 3:
		await command(d, {"kind": "v6", "intent": {"kind": "train", "unit": "ENG-01", "quantity": 10, "economy_version": game.state.economy_version}})
		if game.modal.visible:
			game.close_modal()
		d.jump(302.0)
		await d.until(func(): return int(game.state.v6.healthy.get("ENG-01", 0)) >= 13, 30.0)
		await claim(d, "train")
	if game.modal.visible:
		game.close_modal()
	await d.frames(10)
	d.say("played until «%s»: stock %s, army %s, hall %d" % [step, game.state.v6.stock, game.state.v6.healthy, building_level(d, "B01")])

## The sounds the game played since `from_index` of its own trace (for the credits).
static func sounds_since(d: Node, seen: Dictionary) -> void:
	var sound: Node = d.get_tree().root.get_node_or_null("Sound")
	if sound == null:
		return
	for row in sound.trace:
		var file := str(row.get("file", row.get("stem", "")))
		if not file.is_empty():
			seen[file] = int(seen.get(file, 0)) + 1

## Off camera: the settlement grown the way the quests lead, up to the given Town Hall level. Every
## building and level goes through the game's own construction order (the realm applies its rules:
## requirements, plots, terrain, builders); only the waiting is skipped (the clock jumps) and the
## stores are topped up for each order. For the scenes that show a later settlement.
static func grow(d: Node, hall_target: int, skip := []) -> void:
	var game: Node = d.game
	var panels: Variant = game.v6_panels
	var build: Variant = panels.build
	var guard := 0
	while guard < 40:
		guard += 1
		var progressed := false
		# New buildings on the free plot nearest to the centre.
		for row: Dictionary in panels.catalogue.buildings:
			var type := str(row.building_id)
			if int(row.get("level", 1)) != 1 or type in skip or building_level(d, type) > 0:
				continue
			var info: Dictionary = build.card_state(type)
			if info.state not in ["build", "short"]:
				continue
			var plots: Array = build.free_plots(str(info.row.get("environment", "")))
			if plots.is_empty():
				continue
			plots.sort_custom(func(a, b): return build.plot_position(a).length() < build.plot_position(b).length())
			if await order(d, {"kind": "construction", "building": type, "target": 1, "plot": plots[0]}, info.row.get("cost", {})):
				progressed = true
		# Upgrades of what stands, the Town Hall last.
		var types: Array = game.state.v6.buildings.map(func(b): return str(b.type))
		types.erase("B01")
		types.append("B01")
		for type: String in types:
			var level := building_level(d, type)
			var goal := hall_target if type == "B01" else building_level(d, "B01")
			if level >= goal or level >= 5:
				continue
			var next: Dictionary = panels.row_for(type, level + 1)
			if next.is_empty():
				continue
			if await order(d, {"kind": "construction", "building": type, "target": level + 1}, next.get("cost", {})):
				progressed = true
		if not progressed:
			break
	if game.modal.visible:
		game.close_modal()
	game.message.text = ""
	d.say("grown: hall %d, buildings %s" % [building_level(d, "B01"), str(game.state.v6.buildings.map(func(b): return "%s %d" % [b.type, int(b.level)]))])

## One construction order, paid from topped-up stores and waited out by a clock jump.
static func order(d: Node, intent: Dictionary, cost: Dictionary) -> bool:
	var game: Node = d.game
	var values := {}
	for resource in ["wood", "food", "stone", "iron", "coins"]:
		values[resource] = maxi(int(game.state.v6.stock.get(resource, 0)), int(cost.get(resource, 0)) + 50)
	await d.until(func(): return not game.busy, 30.0)
	await d.post("/cap/player", {"ops": [{"op": "stock", "values": values}]})
	await d.refresh()
	var body := intent.duplicate()
	body.economy_version = game.state.economy_version
	var ok: bool = await game.command({"kind": "v6", "intent": body})
	if game.modal.visible:
		game.close_modal()
	if not ok:
		return false
	await d.frames(3)
	var open: Array = open_orders(d).filter(func(o): return o.get("kind", "") == "construction")
	if open.is_empty():
		return true
	var left: float = float(open[0].ends_at) - game.server_time() / 1000.0
	d.jump(left + 1.5)
	await d.until(func(): return open_orders(d).filter(func(o): return o.get("kind", "") == "construction").is_empty(), 30.0)
	await d.frames(3)
	return true
