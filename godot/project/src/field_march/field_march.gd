extends Node
## Build 1035 «войско в любое место» (Viking Rise reference videos 88430551, b13d221e, 9174896d; server patch
## field-march-v1, drenovar-server v6/field.mjs). The player sends an army to any open spot outside the town,
## drags it to another spot and calls it home:
##  1. a tap on open ground outside the wall: a small green marker on the spot and the card «Открытое поле»
##     with «Марш» (a spot the army cannot take: a red marker and the server's reason, no card);
##  2. «Марш» opens the troop window of a march (main.gd compose_march, kind "field"); «Марш» there sends
##     the order: the window closes at once, the route arrows and the green ring at the spot appear before
##     the server answers (a refusal takes them back with a short notice);
##  3. the army fades in already formed as a block at the field point just outside a gate (its centre
##     radius + clearance beyond the wall line: field_fade.gd), walks the green arrows to the ring as a block
##     under a green name, the march slots at the right count it;
##  4. a tap on the standing (or walking) army: the white dashed circle, the banner (portrait, name, troops)
##     and two round buttons: an emote (a bubble over the army) and «return»;
##  5. press the army and drag: a line to a pin under the finger with the distance (red with the reason where
##     it cannot stand); release: it walks there (fieldMove). The camera stays still while an army is held;
##  6. «return»: it walks home as a block to that field point outside the gate and fades out there.
## Offered only when the server says it has field marches (state v6.field_march); with an older server the
## game behaves exactly as before (no card, no drag, no fade). Field armies are drawn on the live server
## clock (not the delayed clock of fights), so a drop or a recall shows within the network's round trip.
## Round 5: the device knows the way before it offers «Марш» (field_reach.gd: the server's own reach map, built on
## a worker thread; a tap, a dragged pin and the troop window say «Сюда нет пути» at once), a walking block narrows
## in a tight lane (field_block.gd), the beasts keep off the field armies (field_beasts.gd).
## Short hooks call in from main.gd and landscape.gd (marked «[field-march-1035 hook]»).
## The world map (v6.world_field_march) uses its own destination rules and half-sized
## blocks. The march window shows only the server's actual route around the terrain.

const WorldFieldRules = preload("res://src/field_march/world_field_rules.gd")
const FieldRules = preload("res://src/field_march/field_rules.gd")
const FieldFade = preload("res://src/field_march/field_fade.gd")
const FieldGround = preload("res://src/field_march/field_ground.gd")
const FieldOverlay = preload("res://src/field_march/field_overlay.gd")
const FieldBlock = preload("res://src/field_march/field_block.gd")
const FieldSolids = preload("res://src/field_march/field_solids.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const FieldReach = preload("res://src/field_march/field_reach.gd")
const FieldBeasts = preload("res://src/field_march/field_beasts.gd")
const Lang = preload("res://src/i18n/loc.gd")

const CARD_ID := "field-spot"
## A press becomes a drag once the finger moved this far (screen px); less is a tap.
const DRAG_SLOP_PX := 12.0
const EMOTE_MS := 2500.0
const EMOTES := ["Привет!", "Ура!", "Вперёд!"]
const ORDER_TIMEOUT_MS := 20000
const TOAST_MS := 2600
const SELECT_APPEAR_S := 0.16
const CARD_APPEAR_S := 0.12
const TIME_KEYS := ["startsAt", "arrivesAt", "returnStartsAt", "returnsAt", "stationedAt"]
## The camera ray is walked down between these heights (the city's hills stay under 16 m).
## Round 2: a march home ends FIELD_TRIM_INSIDE (2 m) inside the gate (field.mjs / marches.mjs trimInside); the
## column's rear is still outside then. On the device the way home goes on straight into the town for the
## column's depth and this much more, at the same pace, so every soldier walks in through the gate. Hunts only
## since round 4: a field army's way home ends at its gate's field point outside the wall (it fades out there).
const HOME_EXTRA_M := 2.0
const HOME_TRIMMED_M := 3.5
const RAY_TOP := 18.0
const RAY_BOTTOM := -3.5
## Round 5 (R5.1): a route keeps the narrow block's half width and this margin (field.mjs FIELD_ROUTE_MARGIN),
## the wall line ROUTE_LEAST away or the narrow block's own gap (wall-route.mjs routeClear).
const ROUTE_MARGIN := 0.3
const ROUTE_LEAST := 5.0
const CLEAR_SLACK := 0.1
## The card before a party is chosen speaks for the smallest party (one soldier: the spot rules' TAP_RADIUS and
## his route width), as the server would answer for it; the troop window then asks again for the party chosen
## (party_reason: its spot rules and its way) before it lets «Марш» go.
const CARD_UNITS := {"ENG-01": 1}
const WAIT_REASON := "Прокладываем путь…"
const NO_WAY := "Сюда нет пути"
## Reach maps kept (field_reach.gd), one being built on a worker thread at a time.
const REACH_KEEP := 6

var ui: Node
var stage: Node3D
var rules := FieldRules.new()
var world_rules := WorldFieldRules.new()
## Round 3 (R3.7): the solids the soldiers keep out of (field_solids.gd), prepared in slices per city state.
var solids: FieldSolids
var solids_busy := false
var fade: FieldFade
var ground: FieldGround
var overlay: FieldOverlay

## The tapped spot: {point: Vector3, reason: String, at: msec}; empty when no card.
var card := {}
## The spot of the open troop window (INF when none).
var window_point := Vector3.INF
var window_seen := false
var selected := ""
var selected_at := 0
## The held army: {id, index (finger; -2 the mouse), start, at: Vector2, active, point: Vector3, reason}.
var grab := {}
## Orders shown before the server's answer: [{kind: "send" / "move", id, point: Vector3, at: msec}].
var pending: Array = []
## Army id -> [start msec, text].
var emotes := {}
var emote_turn := 0
## Field armies of the frame (live clock), id -> row; their drawn shape, id -> {center, radius, shown}.
var rows := {}
var shapes := {}
var rules_state: Dictionary = {}
var rules_key := ""
var rules_hall := 1
var toast_text := ""
var toast_until := 0
var last_tap_frame := -1
var faded := false
## Everything of the layer is put away (an older server): nothing to redo each frame.
var hidden := false
var slots_state: Dictionary = {}
## army id → [server returnPath, the way home drawn, extra ms]
var homeward := {}
## The clock the field rows were put on this frame (their times are shifted to compare with it).
var shown_ms := 0.0
var live_ms := -INF
var live_ticks := -1
var slots_next := 0
## QA: what the player saw and did.
## Round 5 (R5.1): reach maps by key, the one being built, the keys asked for and who waits for them.
var reach_maps := {}
var reach_build: FieldReach = null
var reach_task := -1
var reach_queue: Array = []
var reach_waiters: Array = []
var woods_by_id := {}
var card_need := 0.0
var fog_hash := 0
var stats := {"cards": 0, "red": 0, "selects": 0, "drags": 0, "moves": 0, "sends": 0, "recalls": 0, "emotes": 0,
	"refused": 0, "card_frame": -1, "tap_frame": -1, "frame_usec": 0, "armies_usec": 0, "input_usec": 0,
	"reach_builds": 0, "reach_ms": 0.0, "no_way": 0}


func _init(main: Node) -> void:
	ui = main
	name = "FieldMarch"
	overlay = FieldOverlay.new()
	overlay.march_pressed.connect(_on_march)
	overlay.emote_pressed.connect(_on_emote)
	overlay.return_pressed.connect(_on_return)
	overlay.slot_pressed.connect(_on_slot)


func _exit_tree() -> void:
	# A language reload or exit can interrupt the first reach build. Join the
	# worker and release its callbacks without waking a window in the old scene.
	if reach_task >= 0:
		WorkerThreadPool.wait_for_task_completion(reach_task)
		reach_task = -1
	reach_waiters.clear()
	if FieldBlock.solids == solids:
		FieldBlock.solids = null
		FieldBlock.fog_bits = PackedByteArray()


# ------------------------------------------------------------------ state

## The world has a separate capability. Older servers omit the destination
## and movement metadata that selection and dragging need after reconnecting.
func recall_only() -> bool:
	return ui.state.get("v6") is Dictionary and ui.state.v6.get("field_recall_only", false) == true


func enabled() -> bool:
	if not is_instance_valid(ui.stage) or ui.scene_loading or ui.player_id.is_empty() or not ui.state.get("v6") is Dictionary:
		return false
	if ui.map_name == "world":
		return ui.state.get("world") is Dictionary and int(ui.state.v6.get("world_field_march", 0)) >= 1
	return ui.map_name == "city" and int(ui.state.v6.get("field_march", 0)) >= 1


func _armies(state: Dictionary) -> Array:
	return state.get("world", {}).get("armies", []) if ui.map_name == "world" else state.get("armies", [])


func _order_wall() -> Dictionary:
	return {} if ui.map_name == "world" else ui.march_wall()


## The wall's gate test follows the server's while it has field marches (city_walls.gd server_gate_rule).
func _gate_rule(on: bool) -> void:
	if is_instance_valid(ui.stage) and ui.stage.walls.server_gate_rule != on:
		ui.stage.walls.server_gate_rule = on
		for cache: Dictionary in ui.stage.army_routes.values():
			cache.erase("source")  # drawn again through the gate the server's route takes


func _bind_stage() -> void:
	if overlay.card.get_parent() == overlay and ui.hud_outer != null and ui.hud_outer.get_parent() != null:
		# The card is a popup over the HUD (Viking Rise draws it above everything); the rest stays under it.
		overlay.card.reparent(ui.hud_outer.get_parent(), false)
	if stage == ui.stage and is_instance_valid(stage):
		return
	_close_all()
	window_point = Vector3.INF
	slots_next = 0
	if is_instance_valid(ground):
		ground.hide()
		ground.queue_free()
	stage = ui.stage
	live_ticks = -1
	solids = FieldSolids.new()
	solids_busy = false
	FieldBlock.solids = null
	FieldBlock.fog_bits = PackedByteArray()
	fade = FieldFade.new(stage)
	ground = FieldGround.new(stage)
	stage.add_child(ground)
	rows.clear()
	shapes.clear()
	rules_key = ""


func me() -> String:
	return str(ui.state.get("playerId", ui.player_id))


func own(army: Dictionary) -> bool:
	return str(army.get("owner", me())) == me()


func army_name() -> String:
	var nick: Variant = ui.state.get("nickname")
	if nick is String and not (nick as String).strip_edges().is_empty():
		return nick
	return str(ui.state.get("city", {}).get("name", Lang.t("Открытое поле")))


func units_of(army: Dictionary) -> Dictionary:
	return army.get("returnUnits", army.get("units", {})) if army.get("status") == "returning" else army.get("units", {})


## The army's most senior soldier: the portrait of its banner (the game has no commanders).
func lead_portrait(army: Dictionary) -> Texture2D:
	var best := ""
	var best_tier := -1
	var best_count := -1
	var units := units_of(army)
	for id: String in units:
		var n := int(units[id])
		if n <= 0 or id == "SIEGE-RAM-01":
			continue
		var tier := int(ui.recruit_tier(id))
		if tier > best_tier or (tier == best_tier and n > best_count):
			best = id
			best_tier = tier
			best_count = n
	return ui.unit_portrait(best, true) if not best.is_empty() else null


func troop_count(army: Dictionary) -> int:
	var n := 0
	var units := units_of(army)
	for id: String in units:
		n += int(units[id])
	return n


func _refresh_rules() -> void:
	var state_changed := not is_same(rules_state, ui.state)
	if ui.map_name == "world":
		if state_changed or rules_key != "world":
			rules_state = ui.state
			rules_key = "world"
			world_rules.configure(ui.data, ui.state.world.get("encounters", []))
			_refresh_spots()
		return
	var wall_key := "%s|%d" % [stage.walls.signature, int(ui.hall_level()) if state_changed or rules_key.is_empty() else rules_hall]
	if not state_changed and wall_key == rules_key:
		return
	rules_state = ui.state
	var points: Array = ui.building_points()
	if wall_key != rules_key:
		rules_key = wall_key
		rules_hall = int(ui.hall_level())
		rules.set_plan(ui.march_wall(), rules_hall, stage.walls.center, points)
	else:
		rules.plots = PackedVector2Array(points)
	if woods_by_id.is_empty():
		for tree: Dictionary in ui.data.get("woods", []):
			woods_by_id[tree.id] = tree
	rules.set_plots64(ui.state.get("city", {}), woods_by_id)  # round 5: the reach map's plots
	_refresh_trees()
	# round 4 (R4.2): the land the player has seen (the adventure's fog cells) and the city's beasts
	var adventure: Variant = ui.state.get("adventure")
	var fog: Variant = adventure.get("fog") if adventure is Dictionary else null
	rules.set_fog(str(fog.get("visibleBase64", "")) if fog is Dictionary and fog.get("visibleBase64") != null else "")
	rules.set_lairs(ui.state.get("encounters", []))  # (round 10 of task #13: also the seen land round the lairs)
	FieldBlock.fog_bits = rules.fog_bits
	fog_hash = hash(rules.fog_bits)  # round 5: a reach map per state of the land seen
	_refresh_spots()


func _refresh_spots() -> void:
	rules.spots.clear()
	for army: Dictionary in _armies(ui.state):
		if army.get("field", false) and own(army) and str(army.get("map", "city")) == ui.map_name \
				and army.get("status") in ["outbound", "stationed"] and army.get("fieldPoint") is Dictionary:
			rules.spots.append([str(army.id), Vector2(float(army.fieldPoint.x), float(army.fieldPoint.z)), radius_of(army)])


## An army's block radius (field_block.gd radius_for, the server's blockRadius).
func radius_of(army: Dictionary) -> float:
	if army.is_empty():
		return FieldRules.TAP_RADIUS
	return FieldBlock.radius_for(units_of(army), ui.data.get("englishRoster", []))


## The live trees of the solids rule (field_rules.gd): the server's set, kept when the felled list, the
## buildings or the hall change.
var trees_key := ""
func _refresh_trees() -> void:
	var city: Dictionary = ui.state.get("city", {})
	var felled: Array = city.get("progress", {}).get("felled", [])
	# beasts-visible-1035: the beasts' glades too (a lair moved: its trees come back, the new glade's go)
	# Different saves can share a count and last id, yet have different live trunks.
	var military: Variant = city.get("military")
	var district: Variant = military.get("garrison") if military is Dictionary else null
	var key := "%d|%d|%s|%s|%s|%d" % [hash(felled), hash(city.get("buildings", [])), rules_key,
		OwnerTrees.BeastGlades.key, city.get("kingdom") is Dictionary, hash(district)]
	if key == trees_key:
		return
	trees_key = key
	var cut := {}
	for id in felled:
		cut[id] = true
	var ctx := OwnerTrees.yard_context(city, ui.data)
	var kingdom: bool = city.get("kingdom") is Dictionary
	var points := PackedVector2Array()
	var points64 := PackedFloat64Array()
	for tree: Dictionary in ui.data.get("woods", []):
		if tree.get("village", false) and not kingdom:
			continue
		if cut.has(tree.id) or OwnerTrees.tree_gone(tree, ctx):
			continue
		var x := float(tree.p[0])
		var z := float(tree.p[2])
		if not FieldRules.RiverShape.plantable(x, z):
			continue
		points.append(FieldRules.drawn_at(tree))  # round 4: where the forest layer draws it
		points64.append_array(PackedFloat64Array(FieldRules.drawn_xz(tree)))
	rules.set_trees(points, ctx, points64)  # round 5: the meadow band of this city; 64-bit for the reach map


# ------------------------------------------------------------------ main.gd hooks: frame

## Before present_armies: field armies on the live server clock (fights keep their delayed clock),
## their status from it.
func adjust_frame(frame: Dictionary) -> void:
	rows.clear()
	if not is_instance_valid(ui.stage):
		return
	var on := enabled()
	_gate_rule(on and ui.map_name == "city")
	if not on:
		return
	_bind_stage()
	# Do not rewind the formation if a very late poll resets the clock offset.
	# Keep walking while amortising the correction against monotonic elapsed time.
	var ticks := Time.get_ticks_msec()
	live_ms = march_time(live_ms, ui.server_time(), ticks - live_ticks if live_ticks >= 0 else -1)
	live_ticks = ticks
	var live := live_ms
	var lag := live - float(frame.time)
	shown_ms = float(frame.time)
	var list: Array = _armies(frame.state)
	var kept := {}
	for i in range(list.size() - 1, -1, -1):
		var army: Dictionary = list[i]
		if str(army.get("map", ui.map_name)) != ui.map_name:
			continue
		if not army.get("field", false):
			# A hunt home: the way into the town drawn on (its row keeps the server's status otherwise).
			if ui.map_name == "city" and army.get("returnPath") is Array and army.get("status") in ["returning", "returned"] and _homeward(army, kept):
				army.status = "returning" if float(frame.time) < float(army.returnsAt) else "returned"
			continue
		if lag != 0.0:
			for key: String in TIME_KEYS:
				if army.get(key) != null:
					army[key] = float(army[key]) - lag
		var shown := float(frame.time)
		if ui.map_name == "city" and army.get("returnPath") is Array and army.get("returnStartsAt") != null:
			_homeward(army, kept)
		if army.get("returnStartsAt") != null and shown >= float(army.returnStartsAt):
			if army.get("returnsAt") != null and shown >= float(army.returnsAt):
				list.remove_at(i)
				continue
			army.status = "returning"
		elif army.get("arrivesAt") != null and shown < float(army.arrivesAt):
			army.status = "outbound"
		elif army.status != "returned":
			army.status = "stationed"
		rows[str(army.id)] = army
	for id: String in homeward.keys():
		if not kept.has(id):
			homeward.erase(id)


static func march_time(previous: float, sample: float, elapsed: int) -> float:
	if elapsed < 0 or sample > previous + elapsed + 2500.0:
		return sample
	return clampf(sample, previous + elapsed * 0.9, previous + elapsed * 1.1)


## A march home that ends just inside the wall (the trimmed route): the way on into the town for the column's
## depth, returnsAt later by the same pace. Only with a wall plan (the server trims only then).
func _homeward(army: Dictionary, kept: Dictionary) -> bool:
	var path: Array = army.returnPath
	if path.size() < 2 or army.get("returnsAt") == null or army.get("returnStartsAt") == null or rules.radii.size() != rules.WALL_SAMPLES:
		return false
	var id := str(army.id)
	var memo: Array = homeward.get(id, [])
	if memo.size() != 3 or memo[0] != path:
		var end := Vector2(float(path[-1].x), float(path[-1].z))
		var offset := rules.wall_offset(end)
		if offset > 0.0 or offset < -HOME_TRIMMED_M:
			homeward[id] = [path, path, 0.0]
		else:
			# on into the town away from the wall line (the last leg went along the wall when it met the gate
			# at a slant): towards the middle of the town
			var dir: Vector2 = (end - Vector2(float(path[-2].x), float(path[-2].z))).normalized()
			if stage.walls.radii.size() == stage.walls.SAMPLES:
				dir = (stage.walls.center - end).normalized()
			var cache: Dictionary = stage.army_routes.get(id, {})
			var depth := 12.0
			if cache.has("field_block"):
				depth = maxf(float(cache.field_block.depth_c), float(cache.field_block.depth_b))
			elif cache.has("slots"):
				depth = 2.5
				for slot: Dictionary in cache.slots:
					depth = maxf(depth, float(slot.rear) + 2.5)
			var length := 0.0
			for k in range(1, path.size()):
				length += Vector2(float(path[k].x) - float(path[k - 1].x), float(path[k].z) - float(path[k - 1].z)).length()
			var span := float(army.returnsAt) - float(army.returnStartsAt)
			var extra := depth + HOME_EXTRA_M
			var drawn := path.duplicate()
			var tip := end + dir * extra
			drawn.append({"x": snappedf(tip.x, 0.01), "z": snappedf(tip.y, 0.01)})
			homeward[id] = [path, drawn, extra / maxf(0.1, length / maxf(1.0, span)) if length > 0.1 else 0.0]
		memo = homeward[id]
	kept[id] = true
	if float(memo[2]) <= 0.0:
		return false
	army.returnPath = memo[1]
	army.returnsAt = float(army.returnsAt) + float(memo[2])
	return true


## After present_armies: the fade at the wall (every city march), the field armies' drawn shape, green arrows.
func after_armies(frame: Dictionary) -> void:
	if not is_instance_valid(ui.stage):
		return
	var started := Time.get_ticks_usec()
	_after_armies(frame)
	stats.armies_usec = Time.get_ticks_usec() - started


func _after_armies(frame: Dictionary) -> void:
	shapes.clear()
	if not enabled():
		if faded and fade != null and fade.stage == ui.stage:
			# The server lost field marches (an older one): every soldier is shown as before.
			fade.restore()
		faded = false
		return
	_bind_stage()
	# Round 2: no two soldiers of a field block stand in each other (a turn of the route can bring ranks close).
	var relaxed := 0
	for army: Dictionary in _armies(frame.state):
		if not army.get("field", false):
			continue
		var cache: Dictionary = stage.army_routes.get(str(army.id), {})
		var actor := stage.actors.get_node_or_null(NodePath(str(army.id))) as Node3D
		if cache.has("field_block") and actor != null and actor.visible:
			relaxed += FieldBlock.relax(actor, float(stage.unit_scale), cache.field_block.riders, cache.field_block.has("about"))
	stats.relaxed = relaxed
	faded = ui.map_name == "city"
	if faded:
		fade.reduced_motion = ui.reduced_motion
		fade.apply(_armies(frame.state), float(frame.time))
	var circles: Array = []
	for id: String in rows:
		var actor := stage.actors.get_node_or_null(NodePath(id)) as Node3D
		var army: Dictionary = rows[id]
		var sum := Vector3.ZERO
		var n := 0
		if actor != null and actor.visible:
			for unit: Node in actor.get_children():
				if unit is Node3D and unit.name != &"Ferry":
					sum += (unit as Node3D).global_position
					n += 1
		if n == 0:
			continue
		var c := sum / n
		var r := 0.0
		var shown := 0
		for unit: Node in actor.get_children():
			if unit is Node3D and unit.name != &"Ferry":
				var q := (unit as Node3D).global_position
				r = maxf(r, Vector2(q.x - c.x, q.z - c.z).length())
				if (unit as Node3D).visible:
					shown += 1
		shapes[id] = {"center": c, "radius": r + 1.0 * float(stage.unit_k), "shown": shown, "army": army}
		if shown > 0:
			circles.append([Vector2(c.x, c.z), r])
		# Viking Rise: the route of the player's own field army is drawn in green; on the way out by the ground
		# layer (_update_rings: the server's route from the block to its ring), home by the march line.
		var line := stage.march_lines.get_node_or_null(NodePath(id)) as MeshInstance3D
		if line != null and line.material_override is ShaderMaterial and own(army):
			(line.material_override as ShaderMaterial).set_shader_parameter("tint", FieldGround.ARROW_GREEN)
			if army.status == "outbound":
				line.visible = false
	# round 5 (R5.3): the beasts keep off these blocks (field_beasts.gd, the landscape's creature loop)
	FieldBeasts.set_armies(circles if ui.map_name == "city" else [])


# ------------------------------------------------------------------ main.gd hooks: input

## _unhandled_input, a press: an own field army under the finger (or the mouse) is held.
func press(event: InputEvent) -> bool:
	if not enabled() or recall_only() or not grab.is_empty() or not ui.placing.is_empty() or ui.v6_panels.build.placing_active():
		return false
	var at := Vector2.INF
	var index := -2
	if event is InputEventScreenTouch and event.pressed:
		if not ui.fingers.is_empty():
			return false
		at = event.position
		index = event.index
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT \
			and event.device != InputEvent.DEVICE_ID_EMULATION:
		at = event.position
	else:
		return false
	var id := army_at(at, true)
	if id.is_empty():
		return false
	grab = {"id": id, "index": index, "start": at, "at": at, "active": false, "point": Vector3.ZERO, "reason": "",
		"frame": Engine.get_process_frames()}
	return true


## _input: the held army's finger (or mouse) moving and lifting; other fingers are ignored meanwhile
## (no camera pan or pinch while an army is held).
func input(event: InputEvent) -> bool:
	if grab.is_empty():
		return false
	var index: int = grab.index
	if event is InputEventScreenDrag:
		if event.index == index:
			_move_grab(event.position)
		return true
	if event is InputEventScreenTouch:
		if event.index == index and not event.pressed:
			_release(event.position, event.canceled)
		return true
	if index == -2:
		if event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
			_move_grab(event.position)
			return true
		if event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
			if event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
				_release(event.position, false)
			return true
	return false


func dragging() -> bool:
	return not grab.is_empty() and grab.active


func _move_grab(at: Vector2) -> void:
	var started := Time.get_ticks_usec()
	_move_grab_now(at)
	stats.input_usec = Time.get_ticks_usec() - started


func _move_grab_now(at: Vector2) -> void:
	grab.at = at
	if not grab.active:
		if at.distance_to(grab.start) < DRAG_SLOP_PX:
			return
		grab.active = true
		stats.drags += 1
		close_card()
		_select(str(grab.id), false)
	var p := ground_at(at)
	grab.point = p
	grab.reason = _drop_reason(str(grab.id), p)


func _release(at: Vector2, canceled: bool) -> void:
	var held := grab
	grab = {}
	if not held.active:
		if not canceled:
			close_card()
			_select(str(held.id), true)
		return
	# Viking Rise: the army lets go of its circle when it is dropped.
	deselect()
	if canceled:
		return
	_move_grab_preview(held, at)
	if held.reason != "":
		Sound.ui("error")
		return
	move(str(held.id), held.point)


func _move_grab_preview(held: Dictionary, at: Vector2) -> void:
	if ui.map_name == "world" or at.distance_to(held.at) > 0.5:
		var p := ground_at(at)
		held.point = p
		held.reason = _drop_reason(str(held.id), p)


## Where a held army may be dropped: the server's rules, and not where it already is (fieldMove: «Отряд
## уже здесь» within a metre of where the server has it; the drawn column's head is that place).
func _drop_reason(id: String, p: Vector3) -> String:
	if not rows.has(id) or rows[id].status not in ["outbound", "stationed"]:
		return FieldRules.BLOCKED
	_refresh_rules()
	var reason := _spot_reason(Vector2(p.x, p.z), id, radius_of(rows.get(id, {})))
	if not reason.is_empty():
		return reason
	if ui.map_name == "world":
		# The row's timestamps have already been shifted to the frame clock.
		var from := server_point(rows[id], shown_ms)
		var to := Vector2(snappedf(p.x, 0.01), snappedf(p.z, 0.01))
		return FieldRules.HERE if from.distance_to(to) < 1.0 else ""
	var actor := stage.actors.get_node_or_null(NodePath(id)) as Node3D
	if actor != null and Vector2(actor.position.x - p.x, actor.position.z - p.z).length() < 1.5:
		return FieldRules.HERE
	# round 5 (R5.1): no way there for this army (red pin, the server's words)
	var ok: Variant = reach_drop(id, p)
	if ok == null:
		return WAIT_REASON
	return "" if ok else NO_WAY


## pick_marker, before anything else is picked: a tap on an own field army selects it; any other tap
## closes the card and the selection and goes on (a building, a creature, the ground).
func tap(screen: Vector2) -> bool:
	if not enabled():
		_close_all()
		return false
	last_tap_frame = Engine.get_process_frames()
	var id := army_at(screen, false)
	if not id.is_empty():
		close_card()
		_select(id, true)
		return true
	close_card()
	deselect()
	return false


## pick_marker, nothing else under the finger in the city: open ground outside the wall.
func tap_ground(screen: Vector2) -> bool:
	if not enabled() or recall_only():
		return false
	_bind_stage()
	var p := ground_at(screen)
	if ui.map_name == "city" and not rules.field_tap(Vector2(p.x, p.z)):
		return false
	open_card(p)
	return true


# ------------------------------------------------------------------ the card

func _spot_reason(p: Vector2, except := "", radius := FieldRules.TAP_RADIUS) -> String:
	if ui.map_name == "world":
		if solids == null or solids.signature != "world":
			return WAIT_REASON
		return world_rules.check(p, radius, except, rules.spots, solids)
	return rules.check(p, except, radius)


func open_card(p: Vector3) -> void:
	if recall_only():
		return
	_refresh_rules()
	var reason := _spot_reason(Vector2(p.x, p.z))
	card = {"point": p, "reason": reason, "at": Time.get_ticks_msec()}
	# round 5 (R5.1): a spot the block can stand on but no way leads to: «Сюда нет пути» at once (the map is
	# ready ahead of the tap; while it is built the card waits for it)
	if reason.is_empty() and ui.map_name == "city":
		_card_reach()
	stats.tap_frame = Engine.get_process_frames()
	if reason.is_empty():
		stats.cards += 1
	else:
		stats.red += 1
	Sound.ui("building_tap")
	_update_card()
	stats.card_frame = Engine.get_process_frames()


func _card_reach() -> void:
	if ui.map_name != "city" or card.is_empty() or not str(card.reason).is_empty() and str(card.reason) != WAIT_REASON:
		return
	var shape := shape_of(CARD_UNITS)
	var ok: Variant = reach_spot(card.point, FieldRules.TAP_RADIUS, float(shape.need), Callable(self, "_card_reach"))
	card.reason = WAIT_REASON if ok == null else ("" if ok else NO_WAY)
	if ok == false:
		stats.no_way += 1


func close_card() -> void:
	card = {}
	overlay.card.visible = false
	overlay.tag = {}
	if is_instance_valid(ground) and window_point == Vector3.INF:
		ground.tap_mark.visible = false


func _update_card() -> void:
	if card.is_empty():
		overlay.card.visible = false
		overlay.tag = {}
		if window_point == Vector3.INF and is_instance_valid(ground):
			ground.tap_mark.visible = false
		return
	var p: Vector3 = card.point
	if ui.map_name == "world" and str(card.reason) == WAIT_REASON:
		card.reason = _spot_reason(Vector2(p.x, p.z))
	if str(card.reason) == WAIT_REASON:
		ground.place_disc(ground.tap_mark, p, 1.25, FieldGround.GREEN, FieldGround.GREEN_CORE, 0.5)
		overlay.card.visible = false
		overlay.tag = {}
		return
	var ok: bool = str(card.reason).is_empty()
	var age := (Time.get_ticks_msec() - int(card.at)) / 1000.0
	ground.place_disc(ground.tap_mark, p, 1.25, FieldGround.GREEN if ok else FieldGround.RED,
		FieldGround.GREEN_CORE if ok else FieldGround.RED_CORE, 1.0, not ok)
	var cam: Camera3D = stage.camera
	if cam.is_position_behind(p):
		overlay.card.visible = false
		overlay.tag = {}
		return
	var s := cam.unproject_position(p)
	if not ok:
		overlay.card.visible = false
		overlay.tag = {"at": s + Vector2(0, -16), "text": Lang.t(str(card.reason))}
		return
	overlay.tag = {}
	var c: FieldOverlay.FieldCard = overlay.card
	var safe: Rect2 = ui.hud_outer.get_global_rect() if ui.hud_outer != null else overlay.get_global_rect()
	var w := c.WIDTH
	var h := c.HEIGHT
	var x := s.x - w - 24.0
	c.pointer_right = true
	if x < safe.position.x:
		x = s.x + 24.0
		c.pointer_right = false
	x = clampf(x, safe.position.x, maxf(safe.position.x, safe.end.x - w))
	var y := clampf(s.y - h * 0.5, safe.position.y + 56.0, maxf(safe.position.y + 56.0, safe.end.y - h - 76.0))
	c.position = Vector2(x, y)
	c.pointer_y = s.y - y
	var t := 1.0 if ui.reduced_motion else clampf(age / CARD_APPEAR_S, 0.0, 1.0)
	c.modulate.a = t
	c.pivot_offset = Vector2(w if c.pointer_right else 0.0, c.pointer_y)
	c.scale = Vector2.ONE * lerpf(0.9, 1.0, t * (2.0 - t))
	if not c.visible:
		c.visible = true
	c.queue_redraw()


func _on_march() -> void:
	if recall_only():
		toast(Lang.t("Новые марши временно недоступны. Отряд можно вернуть домой."))
		return
	if card.is_empty() or not str(card.reason).is_empty():
		return
	_refresh_rules()
	var out := marches_out()
	var allowed := int(ui.state.get("v6", {}).get("march_parallel", 0))
	if allowed > 0 and out >= allowed:
		toast(Lang.t("Все походные отряды заняты"))
		return
	window_point = card.point
	window_seen = false
	card = {}
	overlay.card.visible = false
	ui.compose_march("field", CARD_ID, Lang.t("Открытое поле"))


## compose_march: the window is the open field's.
func owns(id: String) -> bool:
	return id == CARD_ID


## compose_march: the order (and the route preview's body) for the chosen party.
func order(units: Dictionary) -> Dictionary:
	var p := window_point if window_point != Vector3.INF else Vector3.ZERO
	var result := {"kind": "fieldMarch", "point": {"x": snappedf(p.x, 0.01), "z": snappedf(p.z, 0.01)}, "map": ui.map_name,
		"units": units.duplicate(), "requestId": Crypto.new().generate_random_bytes(16).hex_encode()}
	var wall: Dictionary = _order_wall()
	if not wall.is_empty():
		result.wall = wall
	return result


## compose_march «Назад»: back to the card of the spot.
func back_to_card() -> void:
	var p := window_point
	window_point = Vector3.INF
	ui.close_modal()
	if p != Vector3.INF:
		open_card(p)


## show_local_march: the window's small map before the server's preview: troop base → gate → spot.
func show_local(route_map) -> bool:
	if ui.map_name == "world":
		return false  # The server's preview supplies the route around the mountains.
	if window_point == Vector3.INF or not is_instance_valid(stage) or stage.parade_center == Vector3.ZERO:
		return false
	var path := [{"x": 0.0, "z": 16.0}, {"x": window_point.x, "z": window_point.z}]
	stage.show_route(path)
	route_map.set_path(stage.march_path(path))
	return true


## compose_march «Марш»: the window closes at once, the arrows and the ring are there before the answer.
func send(the_order: Dictionary) -> void:
	if recall_only():
		toast(Lang.t("Новые марши временно недоступны. Отряд можно вернуть домой."))
		return
	var p := window_point
	window_point = Vector3.INF
	ui.close_modal()
	var entry := {"map": ui.map_name, "kind": "send", "id": "", "point": p, "at": Time.get_ticks_msec()}
	pending.append(entry)
	stats.sends += 1
	Sound.ui("march")
	Sound.sfx("combat/horn", null, -8.0)
	var ok: bool = await ui.command(the_order, Callable(self, "_no_op"))
	pending.erase(entry)
	_quiet_done()
	if not ok:
		_refused()


func _no_op() -> void:
	pass


## Drop: the army walks to `p`.
func move(id: String, p: Vector3) -> void:
	if recall_only():
		toast(Lang.t("Новые марши временно недоступны. Отряд можно вернуть домой."))
		return
	var the_order := {"kind": "fieldMove", "armyId": id, "point": {"x": snappedf(p.x, 0.01), "z": snappedf(p.z, 0.01)}}
	var wall: Dictionary = _order_wall()
	if not wall.is_empty():
		the_order.wall = wall
	var entry := {"map": ui.map_name, "kind": "move", "id": id, "point": p, "at": Time.get_ticks_msec()}
	pending.append(entry)
	stats.moves += 1
	Sound.ui("march")
	var ok: bool = await ui.command(the_order, Callable(self, "_no_op"))
	pending.erase(entry)
	_quiet_done()
	if not ok:
		_refused()


func recall(id: String) -> void:
	var the_order := {"kind": "recall", "armyId": id}
	var wall: Dictionary = _order_wall()
	if not wall.is_empty():
		the_order.wall = wall
	var entry := {"map": ui.map_name, "kind": "recall", "id": id, "point": Vector3.ZERO, "at": Time.get_ticks_msec()}
	pending.append(entry)
	stats.recalls += 1
	deselect()
	Sound.ui("press")
	var ok: bool = await ui.command(the_order, Callable(self, "_no_op"))
	pending.erase(entry)
	_quiet_done()
	if not ok:
		_refused()


func _refused() -> void:
	stats.refused += 1
	toast(str(ui.last_command_error))


## An order of this layer needs no «Действие выполнено» notice: the army itself shows it.
func _quiet_done() -> void:
	if ui.message.text == Lang.t("Действие выполнено"):
		ui.message.text = ""


func toast(text: String) -> void:
	Sound.ui("error")
	ui.message_tone = "warn"
	ui.message_warn_text = text
	ui.message.text = text
	toast_text = text
	toast_until = Time.get_ticks_msec() + TOAST_MS


# ------------------------------------------------------------------ selection

func _select(id: String, with_buttons: bool) -> void:
	if selected != id:
		selected_at = Time.get_ticks_msec()
		if with_buttons:
			Sound.ui("building_tap")
	selected = id
	stats.selects += 1
	ui.action_ring.close()


func deselect() -> void:
	selected = ""
	overlay.banner = {}
	overlay.place_buttons(Vector2.INF, 0.0, false)
	if is_instance_valid(ground):
		ground.circle.visible = false


func _close_all() -> void:
	close_card()
	deselect()
	grab = {}


func _on_emote() -> void:
	if selected.is_empty():
		return
	emotes[selected] = [Time.get_ticks_msec(), EMOTES[emote_turn % EMOTES.size()]]
	emote_turn += 1
	stats.emotes += 1
	var shape: Dictionary = shapes.get(selected, {})
	Sound.sfx("voice/war_cry", shape.get("center"), -10.0)


func _on_return() -> void:
	if selected.is_empty():
		return
	recall(selected)


func _on_slot(id: String) -> void:
	var army: Dictionary = rows.get(id, {})
	if army.is_empty():
		for row: Dictionary in _armies(ui.state):
			if str(row.id) == id:
				army = row
	if army.is_empty():
		return
	var shape: Dictionary = shapes.get(id, {})
	var at: Vector3 = shape.get("center", Vector3.INF) as Vector3
	if at == Vector3.INF and army.get("position") is Dictionary:
		at = stage.ground_point(Vector3(float(army.position.x), 0.0, float(army.position.z)))
	if at != Vector3.INF:
		stage.target = Vector3(at.x, stage.target.y, at.z)
	if army.get("field", false):
		close_card()
		_select(id, true)
	else:
		ui.inspect_army(army)


# ------------------------------------------------------------------ picking

## The own field army drawn under a screen point ("" when none). `movable`: only one that may be moved
## (walking out or standing).
func army_at(screen: Vector2, movable: bool) -> String:
	var cam: Camera3D = stage.camera
	var best := ""
	var best_gap := INF
	for id: String in shapes:
		var shape: Dictionary = shapes[id]
		var army: Dictionary = shape.army
		if not own(army) or int(shape.shown) == 0:
			continue
		if movable and not (army.get("status") in ["outbound", "stationed"]):
			continue
		var c: Vector3 = shape.center
		if cam.is_position_behind(c):
			continue
		var s := cam.unproject_position(c)
		var edge := cam.unproject_position(c + cam.global_basis.x * float(shape.radius))
		var reach := maxf(34.0, s.distance_to(edge) * 1.05)
		var gap := s.distance_to(screen)
		var lifted := cam.unproject_position(c + Vector3.UP * 1.6).distance_to(screen)
		gap = minf(gap, lifted)
		if gap < reach and gap < best_gap:
			best = id
			best_gap = gap
	return best


## The ground under a screen point: the camera's ray walked down from above the highest ground of the city
## until it meets the terrain, then refined (a flat plane missed the spot by metres on the hills).
func ground_at(screen: Vector2) -> Vector3:
	var cam: Camera3D = stage.camera
	var origin := cam.project_ray_origin(screen)
	var ray := cam.project_ray_normal(screen)
	if ray.y > -0.05:
		return stage.camera_target
	var t_top := (RAY_TOP - origin.y) / ray.y
	if ui.map_name == "world":
		t_top = maxf(0.0, (60.0 - origin.y) / ray.y)
	var t_bottom := (RAY_BOTTOM - origin.y) / ray.y
	var steps := 80 if ui.map_name == "world" else 40
	var before := t_top
	for i in range(1, steps + 1):
		var t := lerpf(t_top, t_bottom, float(i) / steps)
		var p := origin + ray * t
		if p.y <= ground.height(p.x, p.z):
			var lo := before
			var hi := t
			for k in 8:
				var mid := (lo + hi) * 0.5
				var q := origin + ray * mid
				if q.y <= ground.height(q.x, q.z):
					hi = mid
				else:
					lo = mid
			var hit := origin + ray * hi
			return Vector3(hit.x, ground.height(hit.x, hit.z), hit.z)
		before = t
	var flat: Vector3 = origin + ray * ((stage.camera_target.y - origin.y) / ray.y)
	return Vector3(flat.x, ground.height(flat.x, flat.z), flat.z)


func marches_out() -> int:
	var n := 0
	for army: Dictionary in ui.state.get("armies", []):
		if own(army) and army.get("status") != "returned":
			n += 1
	for army: Dictionary in ui.state.get("world", {}).get("armies", []):
		if str(army.get("owner", "")) == me() and army.get("status") != "returned":
			n += 1
	return n


# ------------------------------------------------------------------ every frame

func _process(_delta: float) -> void:
	var started := Time.get_ticks_usec()
	_frame()
	stats.frame_usec = Time.get_ticks_usec() - started


func _frame() -> void:
	if not is_instance_valid(ui.stage) or ui.scene_loading or not enabled():
		_hide_everything()
		return
	_bind_stage()
	_refresh_rules()
	_prepare_solids()
	_pump_reach()
	if stage.map_name == "city":
		# round 5: the maps ready before the first tap or press (the card's width, then each own army's)
		if card_need <= 0.0:
			card_need = float(shape_of(CARD_UNITS).need)
		reach_for(card_need)
		for id: String in rows:
			if own(rows[id]) and rows[id].get("status") in ["outbound", "stationed"]:
				reach_for(float(shape_of(units_of(rows[id])).need))
	hidden = false
	var reduced: bool = ui.reduced_motion
	FieldBlock.reduced_motion = reduced
	overlay.reduced_motion = reduced
	ground.reduced_motion = reduced
	var now := Time.get_ticks_msec()
	if toast_until > 0 and now >= toast_until:
		toast_until = 0
		if ui.message.text == toast_text:
			ui.message.text = ""
	if ui.modal.visible:
		# A window over the city: the transient marks go; the spot of the troop window stays marked.
		if window_point != Vector3.INF:
			window_seen = true
		card = {}
		overlay.card.visible = false
		overlay.tag = {}
		grab = {}
		if not selected.is_empty():
			deselect()
	elif window_point != Vector3.INF and window_seen:
		# The troop window was closed without a march.
		window_point = Vector3.INF
		ground.tap_mark.visible = false
	if window_point != Vector3.INF:
		ground.place_disc(ground.tap_mark, window_point, 1.25, FieldGround.GREEN, FieldGround.GREEN_CORE)
	else:
		_update_card()
	_update_rings()
	_update_selection(now, reduced)
	_update_drag()
	_update_labels(now)
	_update_slots()
	overlay.queue_redraw()


## The current map's solid tables, rebuilt in slices and used by field_block.gd once ready.
func _prepare_solids() -> void:
	var key: String = solids.current_key(stage)
	var ready := solids.signature == key and not solids.signature.is_empty()
	FieldBlock.solids = solids if ready else null
	if ready or solids_busy:
		return
	solids_busy = true
	if stage.map_name == "city":
		solids.meadow = OwnerTrees.yard_context(ui.state.get("city", {}), ui.data)
	var building := solids
	await building.prepare(stage)
	if building == solids:
		solids_busy = false


# ------------------------------------------------------------------ round 5 (R5.1): reach

## A party's block radius, and the route width it keeps (the narrow block's half width and the margin).
var shapes_by_party := {}
func shape_of(units: Dictionary) -> Dictionary:
	var key := JSON.stringify(units, "", true)
	if shapes_by_party.has(key):
		return shapes_by_party[key]
	var slots: Array = FieldBlock.Formations.field_slots(units, ui.data.get("englishRoster", []))
	var out := {"r": FieldRules.TAP_RADIUS, "need": ROUTE_MARGIN}
	if not slots.is_empty():
		var shape := FieldBlock.layout(slots)
		out = {"r": float(shape.radius), "need": float(shape.half_c) + ROUTE_MARGIN}
	if shapes_by_party.size() > 64:
		shapes_by_party.clear()
	shapes_by_party[key] = out
	return out


func reach_key(need: float) -> String:
	return "%s|%s|%d|%d|%.5f" % [rules_key, trees_key, fog_hash, rules.plots64.size(), need]


## The reach map of this route width for the city as it is now, or null while it is built (it is then asked
## for: a worker thread builds it; `waiter` is called once it is ready).
func reach_for(need: float, waiter := Callable()) -> FieldReach:
	if stage == null or stage.map_name != "city" or not FieldReach.load_wet():
		return null
	var key := reach_key(need)
	var known: FieldReach = reach_maps.get(key)
	if known != null:
		return known
	if waiter.is_valid() and not reach_waiters.has(waiter):
		reach_waiters.append(waiter)
	if not reach_queue.any(func(job: FieldReach) -> bool: return job.key == key) and (reach_build == null or reach_build.key != key):
		var job := FieldReach.new()
		job.key = key
		job.need = need
		job.clear = maxf(ROUTE_LEAST, need - ROUTE_MARGIN + FieldRules.PALISADE) + CLEAR_SLACK
		if (rules.wall.get("radii", []) as Array).size() == FieldRules.WALL_SAMPLES:
			job.wall_cx = float(rules.wall.cx)
			job.wall_cz = float(rules.wall.cz)
			job.wall_radii = PackedFloat64Array(rules.wall.radii)
		job.fog = rules.fog_bits.duplicate()
		job.plots = rules.plots64.duplicate()
		job.discs = rules.discs64.duplicate()
		reach_queue.append(job)
	_pump_reach()
	return null


## The same, built at once on this thread (the QA's agreement sweeps).
func reach_now(need: float) -> FieldReach:
	var map := reach_for(need)
	if map != null:
		return map
	if reach_build != null and reach_build.key == reach_key(need):
		WorkerThreadPool.wait_for_task_completion(reach_task)
		reach_task = -1
		_store_reach(reach_build)
		reach_build = null
		_pump_reach()
		return reach_maps.get(reach_key(need))
	for job: FieldReach in reach_queue:
		if job.key == reach_key(need):
			reach_queue.erase(job)
			job.build()
			_store_reach(job)
			return job
	return null


func _pump_reach() -> void:
	if reach_build != null and reach_task >= 0:
		if not WorkerThreadPool.is_task_completed(reach_task):
			return
		WorkerThreadPool.wait_for_task_completion(reach_task)
		reach_task = -1
		_store_reach(reach_build)
		reach_build = null
	if reach_queue.is_empty():
		return
	reach_build = reach_queue.pop_front()
	reach_task = WorkerThreadPool.add_task(reach_build.build, false, "field reach")


func _store_reach(job: FieldReach) -> void:
	reach_maps[job.key] = job
	stats.reach_builds += 1
	stats.reach_ms = job.build_ms
	while reach_maps.size() > REACH_KEEP:
		reach_maps.erase(reach_maps.keys()[0])
	var waiting := reach_waiters
	reach_waiters = []
	for waiter: Callable in waiting:
		if waiter.is_valid():
			waiter.call()


## Whether a new march of a party of block radius r (route width need) reaches the spot: true / false, or null
## while the map is built.
func reach_spot(p: Vector3, r: float, need: float, waiter := Callable()) -> Variant:
	var map := reach_for(need, waiter)
	if map == null:
		return null
	return map.reach_out(FieldReach.round2(snappedf(p.x, 0.01)), FieldReach.round2(snappedf(p.z, 0.01)), _exits(r))


## The gates' field points for a block of radius r (field_rules.gd gate_points), kept for this city state.
var exits_by_key := {}
func _exits(r: float) -> Array:
	var key := "%s|%.4f|%d" % [reach_key(0.0), r, hash(rules.lairs)]
	if not exits_by_key.has(key):
		if exits_by_key.size() > 16:
			exits_by_key.clear()
		exits_by_key[key] = rules.gate_points(r)
	return exits_by_key[key]


## Where the server has this army now (field.mjs fieldPosition, rounded as it rounds).
func server_point(army: Dictionary, server_ms: float) -> Vector2:
	var path: Array = []
	var fraction := 1.0
	if army.get("status") == "outbound" and army.get("path") is Array:
		path = army.path
		fraction = (server_ms - float(army.get("startsAt", 0))) / maxf(1.0, float(army.get("travelMs", 1)))
	elif army.get("status") == "returning" and army.get("returnPath") is Array:
		path = army.returnPath
		fraction = (server_ms - float(army.get("returnStartsAt", 0))) / maxf(1.0, float(army.get("returnsAt", 0)) - float(army.get("returnStartsAt", 0)))
	elif army.get("path") is Array:
		path = army.path
	if path.is_empty():
		var fp: Dictionary = army.get("fieldPoint", {})
		return Vector2(float(fp.get("x", 0.0)), float(fp.get("z", 0.0)))
	var total := 0.0
	for i in range(1, path.size()):
		total += sqrt(pow(float(path[i].x) - float(path[i - 1].x), 2.0) + pow(float(path[i].z) - float(path[i - 1].z), 2.0))
	var left := total * clampf(fraction, 0.0, 1.0)
	var x := float(path[-1].x)
	var z := float(path[-1].z)
	for i in range(1, path.size()):
		var ax := float(path[i - 1].x)
		var az := float(path[i - 1].z)
		var d := sqrt(pow(float(path[i].x) - ax, 2.0) + pow(float(path[i].z) - az, 2.0))
		if left <= d:
			var f := left / d if d > 0.0 else 0.0
			x = ax + (float(path[i].x) - ax) * f
			z = az + (float(path[i].z) - az) * f
			break
		left -= d
	return Vector2(FieldReach.round2(x), FieldReach.round2(z))


## Whether this army can be moved to p (round the outside or across the town): true / false, or null while
## its map is built.
func reach_drop(id: String, p: Vector3, waiter := Callable()) -> Variant:
	var army: Dictionary = rows.get(id, {})
	var shape := shape_of(units_of(army))
	var map := reach_for(float(shape.need), waiter)
	if map == null:
		return null
	var from := server_point(army, ui.server_time())
	return map.reach_move(from.x, from.y, FieldReach.round2(snappedf(p.x, 0.01)), FieldReach.round2(snappedf(p.z, 0.01)), _exits(float(shape.r)))


## The device's whole verdict for a new march of this party to p, the map built at once if it is not ready (the
## QA's agreement sweeps): the spot rules, then the way (NO_WAY).
func verdict(p: Vector2, units: Dictionary) -> String:
	_refresh_rules()
	var shape := shape_of(units)
	if ui.map_name == "world":
		return _spot_reason(p, "", float(shape.r))
	var reason := rules.check(p, "", float(shape.r))
	if not reason.is_empty():
		return reason
	var map := reach_now(float(shape.need))
	if map == null:
		return WAIT_REASON
	return "" if map.reach_out(FieldReach.round2(snappedf(p.x, 0.01)), FieldReach.round2(snappedf(p.y, 0.01)), _exits(float(shape.r))) else NO_WAY


## The card's verdict at p (open_card), the map built at once if it is not ready (the QA's tap sweep).
func card_verdict(p: Vector2) -> String:
	_refresh_rules()
	if ui.map_name == "world":
		return _spot_reason(p)
	var reason := rules.check(p)
	if not reason.is_empty():
		return reason
	if card_need <= 0.0:
		card_need = float(shape_of(CARD_UNITS).need)
	var map := reach_now(card_need)
	if map == null:
		return WAIT_REASON
	return "" if map.reach_out(FieldReach.round2(snappedf(p.x, 0.01)), FieldReach.round2(snappedf(p.y, 0.01)), _exits(FieldRules.TAP_RADIUS)) else NO_WAY


## main.gd compose_march hook (round 5): why the chosen party cannot march to the window's spot ("" when it
## can): the spot rules for its block, then a way there for it (WAIT_REASON while its map is built; `refresh`
## is called when it is ready).
func party_reason(units: Dictionary, refresh := Callable()) -> String:
	if window_point == Vector3.INF:
		return ""
	_refresh_rules()
	var shape := shape_of(units)
	var reason := _spot_reason(Vector2(window_point.x, window_point.z), "", float(shape.r))
	if ui.map_name == "world":
		return reason
	if not reason.is_empty():
		return reason
	var again := func() -> void:
		if refresh.is_valid() and window_point != Vector3.INF and ui.modal.visible:
			refresh.call()
	var ok: Variant = reach_spot(window_point, float(shape.r), float(shape.need), again if refresh.is_valid() else Callable())
	if ok == null:
		return WAIT_REASON
	return "" if ok else NO_WAY


func _hide_everything() -> void:
	FieldBeasts.set_armies([])
	if not card.is_empty() or not selected.is_empty() or not grab.is_empty():
		_close_all()
	if hidden:
		return
	hidden = true
	overlay.card.visible = false
	overlay.labels.clear()
	overlay.bubbles.clear()
	overlay.pin = {}
	overlay.tag = {}
	overlay.banner = {}
	overlay.place_buttons(Vector2.INF, 0.0, false)
	overlay.slots.visible = false
	slots_next = 0
	overlay.queue_redraw()
	if is_instance_valid(ground):
		ground.visible = false


func _update_rings() -> void:
	ground.visible = true
	var n := 0
	var arrows := 0
	var moving := {}
	for entry: Dictionary in pending:
		if entry.map != ui.map_name or Time.get_ticks_msec() - int(entry.at) > ORDER_TIMEOUT_MS:
			continue
		if entry.kind == "move":
			moving[str(entry.id)] = entry
		if entry.kind in ["send", "move"]:
			ground.place_disc(ground.ring(n), entry.point, FieldGround.FLAG_DISC, FieldGround.GREEN, FieldGround.GREEN_CORE)
			ground.place_flag(ground.flag(n), entry.point, float(stage.unit_k) / 0.85)
			n += 1
			if ui.map_name == "world":
				continue  # A straight arrow can cross a mountain before the real route arrives.
			# The order's arrows before the server's route comes: from the gate (a new march) or from the army.
			var from := Vector3.INF
			if entry.kind == "move" and shapes.has(str(entry.id)):
				from = shapes[str(entry.id)].center
			elif entry.kind == "send":
				from = _gate_exit(entry.point)
			if from != Vector3.INF:
				ground.place_line(ground.arrow(arrows), from, entry.point, FieldGround.ARROW_GREEN, FieldGround.DASH_WIDTH)
				arrows += 1
	var routes := 0
	# the rows' times compare with the frame's clock (adjust_frame shifted them onto it)
	var live: float = shown_ms if shown_ms > 0.0 else ui.server_time()
	for id: String in rows:
		var army: Dictionary = rows[id]
		if moving.has(id) or not own(army) or army.status != "outbound" or not (army.get("fieldPoint") is Dictionary):
			continue
		if pending.any(func(e): return e.kind == "recall" and e.id == id):
			continue
		var at: Vector3 = stage.ground_point(Vector3(float(army.fieldPoint.x), 0.0, float(army.fieldPoint.z)))
		ground.place_disc(ground.ring(n), at, FieldGround.FLAG_DISC, FieldGround.GREEN, FieldGround.GREEN_CORE)
		ground.place_flag(ground.flag(n), at, float(stage.unit_k) / 0.85)
		n += 1
		# Round 2 (Viking Rise drag_1): while it walks, green arrows along the server's route from the block to
		# the ring, until it is there.
		var cache: Dictionary = stage.army_routes.get(id, {})
		var given: Dictionary = cache.get("server_route", {})
		var points: PackedVector3Array = given.get("points", PackedVector3Array())
		if points.size() < 2:
			continue
		var length := 0.0
		for k in range(1, points.size()):
			length += Vector2(points[k].x - points[k - 1].x, points[k].z - points[k - 1].z).length()
		var start := float(army.get("startsAt", live))
		var f := clampf((live - start) / maxf(1.0, float(army.get("arrivesAt", start)) - start), 0.0, 1.0)
		# R3.1 / R3.5 (Viking Rise drag_1): a thin dashed line from the block's front edge to the flag
		var front := f * length - float(cache.get("field_block", {}).get("front_rear", 0.0)) + 0.6
		ground.place_route(ground.route(routes), "%s|%s|%s|%d" % [id, points[0], points[points.size() - 1], points.size()], points, maxf(front, 0.0),
			FieldGround.ARROW_GREEN, FieldGround.DASH_WIDTH)
		routes += 1
	ground.hide_rings(n)
	ground.hide_flags(n)
	ground.hide_arrows(arrows)
	ground.hide_routes(routes)


## Where a new march to `to` comes out of the town: a gate's field point (the server's route starts at one;
## the troop base itself without a wall).
func _gate_exit(to: Vector3) -> Vector3:
	var w = stage.walls
	if fade.active() and not w.gates.is_empty():
		# round 4 (R4.1): the army appears at a gate's field point (wall-route.mjs gatePoint: its radius +
		# 4.5 m beyond the wall line; a middling block here) — the one nearest the spot until the server answers;
		# like the server (wall-route.mjs nearestExit), a gate with a beast's lair or patrol at its field point
		# only when the way from a gate clear of them is more than BEAST_DETOUR longer (here: straight lines)
		var best := Vector2.INF
		var best_way := INF
		for g: int in w.gates:
			var out: Vector2 = w.wall_point(g) + w.direction(g) * (4.0 + FieldRules.GATE_TOWER)
			var way := out.distance_to(Vector2(to.x, to.z))
			for line: PackedVector2Array in rules.lairs:
				if FieldRules.lair_gap(out, line) < 4.0 + FieldRules.LAIR_GAP:
					way += FieldRules.BEAST_DETOUR
					break
			if way < best_way:
				best_way = way
				best = out
		return stage.ground_point(Vector3(best.x, 0.0, best.y))
	return stage.ground_point(stage.parade_center) if stage.parade_center != Vector3.ZERO else Vector3.INF


func _update_selection(now: int, reduced: bool) -> void:
	if selected.is_empty():
		return
	var army: Dictionary = rows.get(selected, {})
	var shape: Dictionary = shapes.get(selected, {})
	if army.is_empty():
		# Home again: nothing to select.
		deselect()
		return
	if shape.is_empty() or int(shape.shown) == 0:
		# Out of sight or inside the wall: no circle and no buttons until it is seen again.
		overlay.banner = {}
		overlay.place_buttons(Vector2.INF, 0.0, false)
		ground.circle.visible = false
		return
	var cam: Camera3D = stage.camera
	var c: Vector3 = shape.center
	var r: float = float(shape.radius) + 0.6
	var age := (now - selected_at) / 1000.0
	var t := 1.0 if reduced else clampf(age / SELECT_APPEAR_S, 0.0, 1.0)
	ground.place_disc(ground.circle, c, r * lerpf(0.82, 1.0, t * (2.0 - t)), FieldGround.WHITE, Color.WHITE, t)
	var s := cam.unproject_position(c)
	var edge := cam.unproject_position(c + Vector3(r * 0.7071, 0.0, r * 0.7071))
	var top := cam.unproject_position(c + Vector3.UP * 3.4 * float(stage.unit_k) / 0.85)
	overlay.banner = {"at": Vector2(s.x, minf(top.y, s.y - 30.0)), "portrait": lead_portrait(army), "name": army_name(),
		"count": ui.format_balance(troop_count(army)), "t": t}
	var movable: bool = army.status in ["outbound", "stationed"] and not pending.any(func(e): return e.kind == "recall" and e.id == selected)
	if dragging():
		overlay.place_buttons(Vector2.INF, 0.0, false)
	elif movable:
		overlay.place_buttons(Vector2(s.x, maxf(edge.y, s.y + 20.0) + 40.0), t, true)
	else:
		overlay.place_buttons(Vector2.INF, 0.0, false)


func _update_drag() -> void:
	if not dragging():
		overlay.pin = {}
		ground.drag_line.visible = false
		return
	var cam: Camera3D = stage.camera
	var shape: Dictionary = shapes.get(str(grab.id), {})
	var p: Vector3 = grab.point
	var ok: bool = str(grab.reason).is_empty()
	if not shape.is_empty() and ok:
		var c: Vector3 = shape.center
		var r: float = float(shape.radius) + 0.6
		var dir := Vector3(p.x - c.x, 0.0, p.z - c.z)
		var from := c + (dir.normalized() * r if dir.length() > r else Vector3.ZERO)
		ground.place_line(ground.drag_line, from, p, FieldGround.WHITE, 0.32)
	else:
		# Viking Rise: a spot the army cannot take gets the red pin alone, no line to it.
		ground.drag_line.visible = false
	if cam.is_position_behind(p):
		overlay.pin = {}
		return
	var metres := 0.0
	if not shape.is_empty():
		metres = Vector2(p.x - shape.center.x, p.z - shape.center.z).length()
	overlay.pin = {"ground": cam.unproject_position(p), "ok": ok,
		"text": (Lang.t("%d м") % roundi(metres)) if ok else Lang.t(str(grab.reason))}


func _update_labels(now: int) -> void:
	var cam: Camera3D = stage.camera
	overlay.labels.clear()
	overlay.bubbles.clear()
	var name_text := army_name()
	for id: String in shapes:
		var shape: Dictionary = shapes[id]
		var army: Dictionary = shape.army
		if not own(army) or int(shape.shown) == 0:
			continue
		var c: Vector3 = shape.center
		var top := cam.unproject_position(c + Vector3.UP * 3.4 * float(stage.unit_k) / 0.85)
		var s := cam.unproject_position(c)
		var head := Vector2(s.x, minf(top.y, s.y - 30.0))
		if id != selected:
			overlay.labels.append([head, name_text, clampf(float(shape.shown) / maxf(1.0, (stage.actors.get_node(id) as Node).get_child_count()), 0.0, 1.0)])
		if emotes.has(id):
			var age := (now - int(emotes[id][0])) / EMOTE_MS
			if age >= 1.0:
				emotes.erase(id)
			else:
				overlay.bubbles.append([head + Vector2(0, -70.0 if id == selected else -24.0), Lang.t(str(emotes[id][1])), age])
	for id in emotes.keys():
		if not shapes.has(id):
			emotes.erase(id)


func _update_slots() -> void:
	# The list changes with the state or a march's phase: rebuilt four times a second at most.
	var now := Time.get_ticks_msec()
	if is_same(slots_state, ui.state) and now < slots_next:
		return
	slots_state = ui.state
	slots_next = now + 250
	var list: Array = []
	for army: Dictionary in _armies(ui.state):
		if not own(army) or army.get("status") == "returned":
			continue
		var shown: Dictionary = rows.get(str(army.id), army)
		var state := "go"
		if shown.get("status") == "stationed":
			state = "stand"
		elif shown.get("status") == "returning":
			state = "back"
		list.append([str(army.id), lead_portrait(army), state])
	var out := marches_out()
	var slots: FieldOverlay.FieldSlots = overlay.slots
	if out == 0:
		slots.visible = false
		return
	slots.set_entries(out, int(ui.state.get("v6", {}).get("march_parallel", 0)), list)
	var safe: Rect2 = ui.hud_outer.get_global_rect() if ui.hud_outer != null else overlay.get_global_rect()
	slots.position = Vector2(safe.end.x - slots.size.x, safe.position.y + 74.0)
	slots.visible = true
