extends SceneTree
## Build 1035 «войско в любое место» (Viking Rise videos 88430551, b13d221e, 9174896d; server field-march-v1):
## the open-field card, the troop window, the march out of the gate, standing in the field, the selection
## (circle, banner, emote, return), dragging a standing and a walking army, the way home — and that no
## army is ever seen inside the town wall. Runs the real game against the synthetic V6 fixture of a
## drenovar-server checkout with field-march-v1 (and its capability flag v6.field_march):
##   DRENOVAR_SERVER_ROOT=<server> DRENOVAR_QA_ADVENTURE=1 DRENOVAR_QA_CONDITIONAL=1 DRENOVAR_QA_HALL=5 \
##     node --experimental-sqlite godot/tools/qa-v6-1022-server.mjs
##   DRENOVAR_LANGUAGE=ru godot --headless --path godot/project --fixed-fps 30 -s qa_field_march_1035.gd -- \
##     --server=http://127.0.0.1:8799
##   rendered stills and the fade sequences: xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot/project \
##     --rendering-driver opengl3 --fixed-fps 10 -s qa_field_march_1035.gd -- --server=… --out=/abs/dir
## Checks (QA_FAIL lines; FIELD_QA {…} summary; exit 1 on a failure):
##  · capability: without v6.field_march no card, no army grab (the camera pans), no fade;
##  · a tap on open ground: the card on the same frame; red marker + the server's reason (inside the wall,
##    water, off the map, a taken spot), the same reason the server gives for that spot;
##  · the window's preview and the order carry the point, map 'city' and the wall plan; «Марш» closes the
##    window at once and shows the ring and arrows before the answer;
##  · every frame of a field march out, a drag of the walking army, a drag of the standing army, the
##    recall and a hunt out and home: 0 soldiers drawn inside the wall line; the alpha ramp at the gate;
##  · standing: no ring, a green name; a tap: circle, banner, emote and return; the emote bubble;
##  · drag: the camera does not move, the pin, an invalid spot is red and sends nothing, fieldMove sent;
##  · less motion: no ramp (a cut at the wall), the card at once; latency: tap → card frames, drag cost.
## Round 2 (review of 2026-12-12):
##  · «Марш» → the block drawn at a gate within 2 s, for two gates (round 4: the route starts at the gate's field
##    point outside the wall, where the block fades in already formed);
##  · a move from one side of the town to the other (hall III) goes round the outside: the server's route
##    keeps off the wall, the drawn route is the server's, the army is seen on every frame of the walk;
##  · spot reasons: inside the walls / too close to the wall / in front of a gate, the same as the server's;
##  · the block: no two soldiers overlap on any frame, a gate column (within 6 m of the wall line every
##    soldier walks within 1.8 m of the route), a square-ish block centred on its spot when standing, the
##    largest block within BLOCK_RADIUS, the models' bodies within the layout's;
##  · the ring and the route arrows on the ground mid-walk: out of the gate, after a drag, after a move;
##  · the emote sticker (bigger, gone after 2.5 s); the drag pin keeps off the army's banner.

const Lang = preload("res://src/i18n/loc.gd")
const FieldBlock = preload("res://src/field_march/field_block.gd")
const FieldRulesScript = preload("res://src/field_march/field_rules.gd")
const FieldBeasts = preload("res://src/field_march/field_beasts.gd")
const FieldSolidsScript = preload("res://src/field_march/field_solids.gd")
const UiKit = preload("res://src/ui_kit.gd")

var game: Node
var fm: Node
var out := ""
var checks := 0
var failures: Array = []
var notes := {}
var shot_index := 0
## The controlled clock of the rendered sequences (-1: the real one).
var virtual := -1.0
## --drag-sweep=N (task #15): only N drags of walking armies at hall III (drag_sweep), then the summary.
var sweep := 0
var sweep_from := 0
## --drag-sweep-case=K: every drag of the sweep is case K (a repro of one case)
var sweep_case := -1
## the first overlap's details in a sweep (why relax() left it)
var sweep_probe := {}
## round 14: every frame's army time (ms) and relax time (us) over the sweep, and the frames with an overlap
var sweep_army_ms := PackedFloat32Array()
var sweep_relax_us := PackedFloat32Array()
var sweep_after_us := PackedFloat32Array()
var sweep_setup_us := PackedFloat32Array()
var sweep_pass_us := PackedFloat32Array()
var sweep_worst := {}
var sweep_overlap_frames := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--drag-sweep="):
			sweep = int(arg.trim_prefix("--drag-sweep="))
		elif arg.begins_with("--drag-sweep-from="):
			sweep_from = int(arg.trim_prefix("--drag-sweep-from="))
		elif arg.begins_with("--drag-sweep-case="):
			sweep_case = int(arg.trim_prefix("--drag-sweep-case="))
	call_deferred("run")


func rendered() -> bool:
	return not out.is_empty() and DisplayServer.get_name() != "headless"


func frames(count: int) -> void:
	for i in count:
		await step()


## One frame; with the controlled clock the game's server time is set before the frame runs.
func step() -> void:
	await process_frame
	if virtual >= 0.0:
		game.server_offset = virtual - Time.get_unix_time_from_system() * 1000.0
		game.clock_target = game.server_offset
		game.poll = -1000.0


func wait_until(condition: Callable, seconds := 10.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await step()
	return condition.call()


func check(ok: bool, what: String) -> bool:
	checks += 1
	if not ok:
		failures.append(what)
		print("QA_FAIL ", what)
	else:
		print("QA_OK ", what)
	return ok


func shot(label: String) -> void:
	if not rendered():
		return
	await RenderingServer.frame_post_draw
	shot_index += 1
	DirAccess.make_dir_recursive_absolute(out)
	root.get_texture().get_image().save_png(out.path_join("%02d_%s.png" % [shot_index, label]))


func test_post(path: String, body: Variant = null) -> Dictionary:
	var client := HTTPRequest.new()
	root.add_child(client)
	client.request(game.endpoint + path, PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST, "" if body == null else JSON.stringify(body))
	var result: Array = await client.request_completed
	client.queue_free()
	var parsed: Variant = JSON.parse_string(result[3].get_string_from_utf8()) if not result[3].is_empty() else {}
	return parsed if parsed is Dictionary else {}


func refresh() -> void:
	while game.busy:
		await step()
	var response: Dictionary = await game.request("state")
	if response.has("city"):
		game.accept(response)
	await frames(2)


func stage() -> Node3D:
	return game.stage


func look_at(p: Vector3, zoom := 44.0) -> void:
	game.fling_velocity = Vector2.ZERO
	game.followed_army = ""
	stage().target = Vector3(p.x, stage().target.y, p.z)
	stage().zoom = zoom
	stage().update_camera(0.0, true)
	await frames(3)


func screen(p: Vector3) -> Vector2:
	return stage().camera.unproject_position(p)


func touch(at: Vector2, pressed: bool, index := 0) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = at
	event.pressed = pressed
	root.push_input(event, true)


func drag_event(from: Vector2, to: Vector2, index := 0) -> void:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = to
	event.relative = to - from
	root.push_input(event, true)


func mouse(at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = at
	event.global_position = at
	event.pressed = pressed
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(event, true)


func mouse_move(from: Vector2, to: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = to
	event.global_position = to
	event.relative = to - from
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


## A tap the way a finger makes it (press, release on the same spot).
func tap(at: Vector2) -> void:
	touch(at, true)
	touch(at, false)


func field_rows() -> Array:
	return game.state.get("armies", []).filter(func(a): return a.get("field", false) and a.get("status") != "returned")


func row(id: String) -> Dictionary:
	for a: Dictionary in game.state.get("armies", []):
		if str(a.id) == id:
			return a
	return {}


## Open ground for an army, in view of a camera looking at `near`, `gap` metres beyond the wall line.
## `tappable`: also clear of tree crowns and creatures (a real tap there opens the field card, not the tree);
## the field layer's own ground tap (tap_ground) and a drop need not be.
## Round 3: checked with the army's own block radius (`radius`, or the radius of the army `except` being moved).
func find_spot(near: Vector2, gap := 7.0, except := "", away: Array = [], tappable := false, radius := -1.0, reach := 52) -> Vector3:
	fm._refresh_rules()
	if radius < 0.0:
		radius = fm.radius_of(row(except)) if not except.is_empty() else FieldRulesScript.TAP_RADIUS
	var candidates: Array = []
	for x in range(-reach, reach + 1, 2):
		for z in range(-reach, reach + 1, 2):
			var q := Vector2(x + 0.37, z + 0.29)
			if fm.rules.check(q, except, radius) != "" or fm.rules.wall_offset(q) < gap or q.x > fm.rules.RiverShape.center(q.y):
				continue
			# round 3: not on the edge of a rule (a tap lands a few centimetres from the point aimed at)
			if [Vector2(0.4, 0), Vector2(-0.4, 0), Vector2(0, 0.4), Vector2(0, -0.4)].any(func(d: Vector2) -> bool: return fm.rules.check(q + d, except, radius) != ""):
				continue
			if away.any(func(a: Vector2): return a.distance_to(q) < 9.0):
				continue
			candidates.append([q.distance_to(near), q])
	candidates.sort_custom(func(a, b): return a[0] < b[0])
	for entry: Array in candidates:
		var q: Vector2 = entry[1]
		if not tappable or (not near_tree(q) and not near_creature(q)):
			return stage().ground_point(Vector3(q.x, 0.0, q.y))
	return Vector3.INF


## A city creature walks its round near: a tap there opens the creature, as before.
func near_creature(q: Vector2) -> bool:
	for e: Dictionary in game.state.get("encounters", []):
		var points: Array = e.get("patrol", [])
		if e.get("position") is Dictionary:
			points = points + [e.position]
		for p: Variant in points:
			if p is Dictionary and Vector2(float(p.x), float(p.z)).distance_to(q) < 13.0:
				return true
	return false


## A tree the player can tap (to fell) under this spot on the screen: its trunk and crown (pick_tree's three
## points up the tree, seen from the city camera at +x+z) cover the ground behind it; a tap there opens the
## tree, as before.
func near_tree(q: Vector2) -> bool:
	var back := Vector2(-0.7071, -0.7071)
	for tree: Dictionary in stage().selectable_trees:
		var p: Vector3 = stage().array_point(tree.p)
		var base := Vector2(p.x, p.z)
		if base.distance_to(q) > 14.0:
			continue
		var top := base + back * 1.28 * 7.0 * float(tree.get("scale", 1.0))
		if Geometry2D.get_closest_point_to_segment(q, base, top).distance_to(q) < 4.0:
			return true
	return false


## Wall line offset of a point (negative inside), the line the client draws.
func offset(p: Vector3) -> float:
	return Vector2(p.x, p.z).distance_to(stage().walls.center) - stage().walls.radius_at(p.x, p.z)


## Where the army's drawn route crosses the wall line (out, or in on the way home); round 4: a field army's
## gate field point (where it fades in, or out on the way home).
func crossing(id: String, entering: bool) -> Vector3:
	var cache: Dictionary = stage().army_routes.get(id, {})
	var army := row(id)
	if army.get("field", false) and cache.has("points"):
		var pts: PackedVector3Array = cache.points
		return pts[pts.size() - 1] if entering else pts[0]
	if cache.is_empty():
		return stage().walls.main_gate
	var at_m: float = fm.fade._enter_at(cache) if entering else fm.fade._leave_at(cache)
	return stage().ground_point(stage().along_route(cache, at_m / maxf(0.001, float(cache.distances[-1]))))


# ------------------------------------------------------------------ frame sampling

## Samples every frame until `done` (or the time is up): every soldier of the army `id` drawn on that frame
## (visible, alpha > 0) must stand outside the wall line. Records, per soldier, the server times of the
## first frame he is drawn and the first frame he is drawn fully (and the reverse on the way home).
func sample(id: String, done: Callable, seconds: float, label: String, reduced := false, follow := true, observed := {}) -> Dictionary:
	var result := {"frames": 0, "drawn": 0, "inside": 0, "fading": 0, "ramps": [], "outs": [], "seen": false,
		"overlaps": 0, "gate_wide": 0, "gate_frames": 0, "gaps": 0, "seen_frames": 0, "worst_lateral": 0.0, "min_gap": INF,
		"marks_frames": 0, "marks_missing": 0,
		"solid_hits": 0, "solid_worst": 0.0, "solid_frames": 0, "solids_unready": 0, "wall_min": INF, "hug_min": INF, "alpha_jump": 0.0, "alphas": {},
		"slot_frames": 0, "slot_worst": 0.0, "slot_over": 0}
	var first := observed.duplicate()
	var full := {}
	var last_full := {}
	var partial := {}
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	game.reduced_motion = reduced
	while Time.get_ticks_msec() < deadline and not done.call():
		await step()
		result.frames += 1
		if follow and fm.shapes.has(id):
			var c: Vector3 = fm.shapes[id].center
			stage().target = Vector3(c.x, stage().target.y, c.z)
		var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		if actor == null or not actor.visible:
			# (round 8: the column hidden as a whole the frame its last soldiers reach alpha 0 — at home, at the
			# gate's field point — ends their fade then; their own zero-alpha frame is never drawn, and the way home
			# measured nothing, «median -1 ms», when that frame fell on the same tick)
			if result.seen and not fm.rows.has(id):
				var gone_at: float = game.server_time()
				for key: String in last_full:
					record_fade_out(result, key, gone_at, partial)
			continue
		var now: float = game.server_time()
		var drawn_now := 0
		for unit: Node in actor.get_children():
			if not (unit is Node3D) or unit.name == &"Ferry":
				continue
			var body := unit as Node3D
			var alpha := float(body.get_meta("fm_alpha", 1.0)) if body.visible else 0.0
			var key := String(body.name)
			if alpha > 0.0:
				drawn_now += 1
				result.drawn += 1
				result.seen = true
				if offset(body.global_position) <= 0.0:
					result.inside += 1
				if alpha < 1.0:
					result.fading += 1
				if not first.has(key):
					first[key] = now
				if alpha >= 1.0 and not full.has(key):
					full[key] = now
					result.ramps.append(now - float(first[key]))
				if alpha >= 1.0:
					last_full[key] = now
					partial.erase(key)
				elif last_full.has(key):
					if not partial.has(key):
						partial[key] = [(float(last_full[key]) + now) * 0.5, now]
					else:
						partial[key][1] = now
			elif last_full.has(key):
				record_fade_out(result, key, now, partial)
		if drawn_now > 0:
			result.seen_frames += 1
		elif result.seen and fm.rows.get(id, {}).get("status") in ["outbound", "stationed"]:
			result.gaps += 1
		if stage().army_routes.get(id, {}).has("field_block"):
			block_metrics(id, result)
			walk_marks_frame(id, result)
			solid_metrics(id, result)
			slot_metrics(id, result)
		alpha_metrics(actor, result)
		beast_metrics(result)
	game.reduced_motion = false
	result.ramps.sort()
	result.outs.sort()
	var median := func(list: Array) -> float: return float(list[list.size() / 2]) if not list.is_empty() else -1.0
	result.ramp_ms = median.call(result.ramps)
	result.out_ms = median.call(result.outs)
	print("SAMPLE %s frames=%d drawn=%d inside=%d fading=%d ramp_in=%.0f ms (n=%d) ramp_out=%.0f ms (n=%d)" % [label,
		result.frames, result.drawn, result.inside, result.fading, result.ramp_ms, result.ramps.size(), result.out_ms, result.outs.size()])
	notes["sample_" + label] = {"frames": result.frames, "drawn": result.drawn, "inside": result.inside,
		"ramp_in_ms": roundi(result.ramp_ms), "ramp_out_ms": roundi(result.out_ms), "fading_frames": result.fading,
		"overlapping_pairs": result.overlaps, "gate_frames": result.gate_frames, "gate_wide": result.gate_wide,
		"worst_gate_lateral_m": snappedf(float(result.worst_lateral), 0.01), "min_body_gap_m": snappedf(float(result.min_gap), 0.01) if result.min_gap < INF else -1,
		"seen_frames": result.seen_frames, "unseen_frames_after_first": result.gaps,
		"walking_frames_needing_marks": result.marks_frames, "frames_without_ring_or_arrows": result.marks_missing}
	if stage().army_routes.get(id, {}).has("field_block") or result.solid_frames > 0:
		round3[label] = {"solid_soldier_frames": result.solid_hits, "worst_intrusion_m": snappedf(float(result.solid_worst), 0.01),
			"frames_checked": result.solid_frames, "frames_without_solids": result.solids_unready,
			"min_soldier_to_wall_m": snappedf(float(result.wall_min), 0.01) if result.wall_min < INF else -1,
			"route_min_wall_m": snappedf(float(result.hug_min), 0.01) if result.hug_min < INF else -1,
			"max_alpha_step": snappedf(float(result.alpha_jump), 0.01), "walking_frames": result.slot_frames,
			"worst_off_slot_m": snappedf(float(result.slot_worst), 0.01), "soldier_frames_off_slot": result.slot_over,
			"off_slot_note": result.get("slot_note", ""), "off_slot_log": result.get("slot_log", [])}
		if result.solid_hits > 0 or result.wall_min < WALL_KEEP:
			print("SAMPLE %s solids: %d soldier-frames (worst %.2f m: %s); nearest to the wall %.2f m (%s)" % [label, result.solid_hits,
				result.solid_worst, result.get("solid_note", ""), result.wall_min, result.get("wall_note", "")])
	if result.overlaps > 0 or result.gate_wide > 0:
		print("SAMPLE %s overlapping pairs %d, gate soldier-frames wider than the column %d (worst %.2f m: %s) first overlap: %s" % [label, result.overlaps, result.gate_wide, result.worst_lateral, result.get("worst_note", ""), result.get("overlap_note", "")])
	return result


## The two transitions occur between sampled frames. Use the midpoint of each
## pair bracketing a transition, so a slow frame at either end is not counted
## in full as part of the fade. No intermediate alpha means an instant cut.
func record_fade_out(result: Dictionary, key: String, hidden_at: float, partial: Dictionary) -> void:
	if result.has("out_" + key):
		return
	result["out_" + key] = true
	if partial.has(key):
		var duration := (hidden_at + float(partial[key][1])) * 0.5 - float(partial[key][0])
		result.outs.append(duration)
	else:
		result.outs.append(0.0)


## Round 5 (R5.3): on this frame no beast's body overlaps a soldier of any field army (field_beasts.gd places).
var round5 := {"beast_frames": 0, "beast_hits": 0, "held_frames_start": 0}
func beast_metrics(result: Dictionary) -> void:
	var soldiers: Array = []
	for aid: String in fm.rows:
		var actor := stage().actors.get_node_or_null(NodePath(aid)) as Node3D
		if actor == null or not actor.visible:
			continue
		var riders: Dictionary = stage().army_routes.get(aid, {}).get("field_block", {}).get("riders", {})
		for unit: Node in actor.get_children():
			if unit is Node3D and unit.name != &"Ferry" and (unit as Node3D).visible and float(unit.get_meta("fm_alpha", 1.0)) > 0.0:
				var q := (unit as Node3D).global_position
				var r := (FieldSolidsScript.RIDER_R if riders.has(String(unit.name)) else FieldSolidsScript.FOOT_R) * float(stage().unit_scale)
				soldiers.append([Vector2(q.x, q.z), r])
	if soldiers.is_empty():
		return
	var hits := FieldBeasts.overlaps(soldiers)
	round5.beast_frames += 1
	round5.beast_hits += hits
	result.beast_hits = int(result.get("beast_hits", 0)) + hits


## Round 2: footprints of the drawn soldiers of an army: [centre, forward, half (across, along), name].
func footprints(id: String) -> Array:
	var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
	var cache: Dictionary = stage().army_routes.get(id, {})
	var riders: Dictionary = cache.get("field_block", {}).get("riders", {})
	var k := float(stage().unit_scale)
	var result: Array = []
	if actor == null or not actor.visible:
		return result
	for unit: Node in actor.get_children():
		if not (unit is Node3D) or unit.name == &"Ferry" or not (unit as Node3D).visible:
			continue
		var body := unit as Node3D
		if float(body.get_meta("fm_alpha", 1.0)) <= 0.0:
			continue
		var p := body.global_position
		var z := body.global_basis.z
		var f := Vector2(z.x, z.z)
		f = f.normalized() if f.length_squared() > 0.000001 else Vector2(0, 1)
		# the models' bounds with weapon and shield (body_sizes): on foot 1.02 x 0.65 m, a rider 1.25 x 2.55 m
		var half := Vector2(0.62, 1.28) * k if riders.has(String(body.name)) else Vector2(0.51, 0.33) * k
		result.append([Vector2(p.x, p.z), f, half, String(body.name)])
	return result


## Separating axes: do two oriented rectangles [centre, forward, half (across, along)] overlap?
static func rects_overlap(a: Array, b: Array) -> bool:
	var fa: Vector2 = a[1]
	var fb: Vector2 = b[1]
	var d: Vector2 = b[0] - a[0]
	for axis: Vector2 in [fa, fa.orthogonal(), fb, fb.orthogonal()]:
		var ra := absf(fa.dot(axis)) * float(a[2].y) + absf(fa.orthogonal().dot(axis)) * float(a[2].x)
		var rb := absf(fb.dot(axis)) * float(b[2].y) + absf(fb.orthogonal().dot(axis)) * float(b[2].x)
		if absf(d.dot(axis)) > ra + rb:
			return false
	return true


## Per frame of an own field army walking to its spot (its soldiers' middle more than 4 m away, drawn): the green ring at the spot
## and the arrows to it (the route strip, or the order's arrows before the answer) are on the ground.
func walk_marks_frame(id: String, result: Dictionary) -> void:
	var army: Dictionary = fm.rows.get(id, {})
	if army.get("status") != "outbound" or not (army.get("fieldPoint") is Dictionary) or not fm.shapes.has(id) or int(fm.shapes[id].shown) == 0:
		return
	var spot := Vector2(float(army.fieldPoint.x), float(army.fieldPoint.z))
	var c: Vector3 = fm.shapes[id].center
	if Vector2(c.x, c.z).distance_to(spot) <= 4.0:
		return
	var points: Array = [spot]
	for e: Dictionary in fm.pending:
		if e.get("id") == id:
			points.append(Vector2(e.point.x, e.point.z))
	var ring := false
	for r: MeshInstance3D in fm.ground.rings:
		if r.visible:
			var at: Vector3 = (r.material_override as ShaderMaterial).get_shader_parameter("center")
			for q: Vector2 in points:
				ring = ring or Vector2(at.x, at.z).distance_to(q) < 0.3
	var arrows := false
	for m: MeshInstance3D in fm.ground.routes:
		var mine: bool = str(m.get_meta("route_key", "")).begins_with(id + "|")
		var mat := m.material_override as ShaderMaterial
		# round 3: the line starts at the block's front edge, so it is done once the front is at the flag
		var done: bool = mine and float(mat.get_shader_parameter("route_m")) - float(mat.get_shader_parameter("from_m")) <= 1.0
		arrows = arrows or (m.visible and mine) or done
	for m: MeshInstance3D in fm.ground.arrows:
		arrows = arrows or (m.visible and points.size() > 1)
	result.marks_frames += 1
	if not (ring and arrows):
		result.marks_missing += 1
		if result.marks_missing <= 3:
			var states: Array = []
			for m: MeshInstance3D in fm.ground.routes:
				var mat := m.material_override as ShaderMaterial
				states.append([m.visible, str(m.get_meta("route_key", "")).left(12), mat.get_shader_parameter("route_m"), mat.get_shader_parameter("from_m")])
			print("QA_NOTE marks missing: ring %s arrows %s, spot %s, pending %d, routes %s" % [ring, arrows, spot, fm.pending.size(), states])


## Per frame of a field army: overlapping bodies; near the wall line, how far each soldier walks off the route.
func block_metrics(id: String, result: Dictionary) -> void:
	if sweep > 0:
		result.relax_max = maxi(int(result.get("relax_max", 0)), FieldBlock.relax_passes)
		result.relax_unsettled = int(result.get("relax_unsettled", 0)) + (0 if FieldBlock.relax_settled else 1)
		result.armies_usec_max = maxi(int(result.get("armies_usec_max", 0)), int(fm.stats.armies_usec))
		# round 14: the army frame (main.gd probe «armies»: the frame of every army, present_armies, after_armies with
		# relax) and relax() alone, every frame of the sweep
		sweep_army_ms.append(float(game.probe_last_frame.get("armies", 0.0)))
		sweep_relax_us.append(float(FieldBlock.relax_usec))
		sweep_after_us.append(float(fm.stats.armies_usec))
		sweep_setup_us.append(float(FieldBlock.relax_setup_usec))
		sweep_pass_us.append(float(FieldBlock.relax_usec - FieldBlock.relax_setup_usec))
		if FieldBlock.relax_usec - FieldBlock.relax_setup_usec > int(sweep_worst.get("passes_us", -1)):
			sweep_worst = {"passes_us": FieldBlock.relax_usec - FieldBlock.relax_setup_usec, "passes": FieldBlock.relax_passes,
				"settled": FieldBlock.relax_settled, "relax_us": FieldBlock.relax_usec}
	var feet := footprints(id)
	var overlapped := false
	for i in feet.size():
		for j in range(i + 1, feet.size()):
			if rects_overlap(feet[i], feet[j]):
				result.overlaps += 1
				if sweep > 0 and not overlapped:
					overlapped = true
					sweep_overlap_frames += 1
				if sweep > 0 and sweep_probe.is_empty():
					sweep_probe = overlap_probe(id, feet[i], feet[j])
				if not result.has("overlap_note"):
					var fbo: Dictionary = stage().army_routes.get(id, {}).get("field_block", {})
					var qa: Vector2 = feet[i][0]
					result.overlap_note = "%s/%s %.2f m apart, %.1f m beyond the line, w %.2f, mirror %s, turning %s, status %s" % [feet[i][3], feet[j][3],
						qa.distance_to(feet[j][0]), offset(Vector3(qa.x, 0, qa.y)), float(fbo.get("w", -1)), fbo.get("mirror", false), fbo.has("turn"), fm.rows.get(id, {}).get("status")]
			result.min_gap = minf(result.min_gap, (feet[i][0] as Vector2).distance_to(feet[j][0]))
	var cache: Dictionary = stage().army_routes.get(id, {})
	var points: PackedVector3Array = cache.get("points", PackedVector3Array())
	if points.size() < 2 or stage().walls.radii.size() != stage().walls.SAMPLES or not stage().walls.visible:
		return
	# walking only, at a gate: a block standing at its spot may reach 2.6 m from the line (the spot rule)
	var status: String = fm.rows.get(id, {}).get("status", "")
	if not (status in ["outbound", "returning"]):
		return
	var gates: Array = []
	var cuts: PackedFloat32Array = fm.fade._crossings(id, cache)
	var total := maxf(0.001, float(cache.distances[-1]))
	for k in range(0, cuts.size(), 2):
		var g: Vector3 = stage().along_route(cache, cuts[k] / total)
		gates.append(Vector2(g.x, g.z))
	var near_gate := false
	for f: Array in feet:
		var q: Vector2 = f[0]
		var o: float = q.distance_to(stage().walls.center) - stage().walls.radius_at(q.x, q.y)
		if o > 6.0 or not gates.any(func(g: Vector2) -> bool: return g.distance_to(q) <= 12.0):
			continue
		near_gate = true
		var best := INF
		for k in range(1, points.size()):
			var a := Vector2(points[k - 1].x, points[k - 1].z)
			var b := Vector2(points[k].x, points[k].z)
			best = minf(best, Geometry2D.get_closest_point_to_segment(q, a, b).distance_to(q))
		result.worst_lateral = maxf(result.worst_lateral, best)
		if best > 1.8:
			result.gate_wide += 1
			if best >= float(result.worst_lateral) - 0.001:
				var fb: Dictionary = cache.get("field_block", {})
				var army: Dictionary = fm.rows.get(id, {})
				var t0 := float(army.get("returnStartsAt" if status == "returning" else "startsAt", 0))
				var t1 := float(army.get("returnsAt" if status == "returning" else "arrivesAt", 1))
				result.worst_note = ("%s %.2f m off the route, %.1f m beyond the line, %.1f m from the gate, w %.2f, mirror %s, f %.2f, route %.1f m" % [f[3], best, o,
					gates.map(func(g: Vector2) -> float: return g.distance_to(q)).min(), float(fb.get("w", -1)), fb.get("mirror", false),
					(game.server_time() - t0) / maxf(1.0, t1 - t0), total])
	if near_gate:
		result.gate_frames += 1


## Round 3 metrics of every field walk, by sample label (field_*, called_home, around_town, through_town, early_recall).
var round3 := {}
## R3.1: a soldier drawn outside the gate zone keeps this far from the wall line; a route point outside the
## gate zones and the ends keeps ROUTE_KEEP (the server's wallHugs, wall-route.mjs).
const WALL_KEEP := 3.0
const ROUTE_KEEP := 5.0
const GATE_ZONE := 8.0
const ROUTE_GATE_ZONE := 13.0
const ROUTE_END_ZONE := 8.0


## R3.7 / R3.1, per frame of a field army: no drawn soldier's footprint in a solid (field_solids.gd, the trunks,
## lots and wall parts as drawn); outside the gates' zones no soldier nearer the wall line than WALL_KEEP; the
## route itself (once per route) outside the gate and end zones ROUTE_KEEP beyond the line.
func solid_metrics(id: String, result: Dictionary) -> void:
	var sol = fm.solids
	if sol == null or sol.cells.is_empty() or sol.signature != sol.current_key(stage()):
		result.solids_unready += 1
		return
	result.solid_frames += 1
	var cache: Dictionary = stage().army_routes.get(id, {})
	var riders: Dictionary = cache.get("field_block", {}).get("riders", {})
	var k := float(stage().unit_scale)
	var w = stage().walls
	var walled: bool = w.visible and w.radii.size() == w.SAMPLES
	var gates: Array = []
	if walled:
		for g: int in w.gates:
			gates.append(w.wall_point(g))
	for f: Array in footprints(id):
		var q: Vector2 = f[0]
		var depth: float = sol.intrusion(q, f[1], riders.has(f[3]), k)
		if depth > 0.01:
			result.solid_hits += 1
			if depth > float(result.solid_worst):
				result.solid_worst = depth
				var fb: Dictionary = cache.get("field_block", {})
				result.solid_note = "%s at (%.1f, %.1f), %.1f m beyond the wall line, w %.2f, variant %d, status %s" % [f[3], q.x, q.y,
					offset(Vector3(q.x, 0, q.y)), float(fb.get("w", -1)), int(fb.get("variant", -1)), fm.rows.get(id, {}).get("status")]
		if walled and not gates.any(func(g: Vector2) -> bool: return g.distance_to(q) <= GATE_ZONE):
			var o := absf(offset(Vector3(q.x, 0, q.y)))
			if o < float(result.wall_min):
				result.wall_min = o
				result.wall_note = "%s at (%.1f, %.1f), status %s" % [f[3], q.x, q.y, fm.rows.get(id, {}).get("status")]
	var given: PackedVector3Array = cache.get("server_route", {}).get("points", PackedVector3Array())
	var key := "%s|%d" % [given[0] if given.size() > 0 else Vector3.ZERO, given.size()]
	if walled and given.size() > 1 and result.get("hug_key", "") != key:
		result.hug_key = key
		result.hug_min = minf(float(result.hug_min), route_hug(given, gates))


## The nearest a route comes to the wall line outside the gate zones and the zones of its two ends (∞ if never).
func route_hug(points: PackedVector3Array, gates: Array) -> float:
	var least := INF
	var a0 := Vector2(points[0].x, points[0].z)
	var b0 := Vector2(points[points.size() - 1].x, points[points.size() - 1].z)
	for i in range(1, points.size()):
		var a := Vector2(points[i - 1].x, points[i - 1].z)
		var b := Vector2(points[i].x, points[i].z)
		var n := maxi(1, ceili(a.distance_to(b) * 2.0))
		for j in n + 1:
			var q := a.lerp(b, float(j) / n)
			if q.distance_to(a0) <= ROUTE_END_ZONE or q.distance_to(b0) <= ROUTE_END_ZONE:
				continue
			if gates.any(func(g: Vector2) -> bool: return g.distance_to(q) <= ROUTE_GATE_ZONE):
				continue
			var o := offset(Vector3(q.x, 0, q.y))
			if o > 0.0:
				least = minf(least, o)
	return least


## R4.1: walking (a turn or a turn about excluded), no soldier more than SLOT_KEEP metres from his place in the
## block: where field_block.gd's block places him on the route (the soldier's own slot, no relax, no squeeze).
const SLOT_KEEP := 1.5
func slot_metrics(id: String, result: Dictionary) -> void:
	var army: Dictionary = fm.rows.get(id, {})
	var status: String = army.get("status", "")
	if not (status in ["outbound", "returning"]):
		return
	var cache: Dictionary = stage().army_routes.get(id, {})
	var fb: Dictionary = cache.get("field_block", {})
	if fb.is_empty() or fb.has("turn") or fb.has("about") or not cache.has("slots"):
		return
	var returning := status == "returning"
	var t0 := float(army.get("returnStartsAt" if returning else "startsAt", 0.0))
	var t1 := float(army.get("returnsAt" if returning else "arrivesAt", 0.0))
	var ms: float = fm.shown_ms if fm.shown_ms > 0.0 else game.server_time()
	if ms < t0 or ms > t1:
		return
	var total := maxf(0.001, float(cache.distances[-1]))
	var travel: float = FieldBlock._held(fb, clampf((ms - t0) / maxf(1.0, t1 - t0), 0.0, 1.0) * total, ms)
	var by_name := {}
	for slot: Dictionary in cache.slots:
		by_name["%s_%d" % [slot.id, int(slot.index)]] = slot
	var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
	if actor == null:
		return
	result.slot_frames += 1
	if float(fb.get("k", 0.0)) > 0.5:
		result.narrow_frames = int(result.get("narrow_frames", 0)) + 1
	var wants := {}  # (round 8: each soldier's place, for the note on a neighbour of one off his place)
	for unit: Node in actor.get_children():
		if not (unit is Node3D) or not (unit as Node3D).visible or float(unit.get_meta("fm_alpha", 1.0)) <= 0.0:
			continue
		var slot: Dictionary = by_name.get(String(unit.name), {})
		if slot.is_empty() or not slot.has("fb"):
			continue
		# round 5 (R5.2): his place in the block as narrowed this frame
		var k := float(fb.get("k", 0.0))
		var b: Vector2 = FieldBlock.place(slot, k, fb)
		var local: Vector2 = FieldBlock._local(fb, b.x, b.y)
		var want: Array = FieldBlock._point(stage(), cache, travel, local.x, local.y, float(fb.get("now_heading", 0.0)), lerpf(float(fb.depth_b), float(fb.depth_c), k))
		wants[unit] = want[0]
	for unit: Node in wants:
		var want: Array = [wants[unit]]
		var at := (unit as Node3D).global_position
		var off := Vector2(at.x - want[0].x, at.z - want[0].z).length()
		if off > float(result.slot_worst):
			result.slot_worst = off
			result.slot_note = "%s %.2f m off at (%.1f, %.1f), status %s" % [unit.name, off, at.x, at.z, status]
		if off > SLOT_KEEP:
			result.slot_over += 1
			# (build 1035 solids, round 7: what the block was doing when a soldier stood off his place)
			var log: Array = result.get("slot_log", [])
			if log.size() == 0:
				log.append("solid: " + solid_note(Vector2(at.x, at.z)))
			if log.size() < 12:
				log.append("%s %.2f m t=%.0f ms travel %.1f k %.2f fb.ms %.0f keys %s" % [unit.name, off, ms - t0, travel, float(fb.get("k", 0.0)),
					float(fb.get("ms", -1.0)) - t0, ",".join(PackedStringArray(fb.keys().filter(func(k): return k in ["turn", "about", "mirror", "s0", "lane", "k_ms"])))])
				# round 8 (R8.1): at, place, the route's end, and the nearest neighbour (where he is, his place)
				var near: Node3D = null
				for other: Node in wants:
					if other != unit and (near == null or (other as Node3D).global_position.distance_to(at) < near.global_position.distance_to(at)):
						near = other as Node3D
				var end: Vector3 = cache.points[cache.points.size() - 1]
				var line := "   at (%.2f, %.2f) place (%.2f, %.2f) end (%.2f, %.2f) total %.1f" % [at.x, at.z, want[0].x, want[0].z, end.x, end.z, total]
				if near != null:
					var nw: Vector3 = wants[near]
					line += " near %s at (%.2f, %.2f) place (%.2f, %.2f): apart %.2f, places apart %.2f" % [near.name, near.global_position.x, near.global_position.z,
						nw.x, nw.z, Vector2(near.global_position.x - at.x, near.global_position.z - at.z).length(), Vector2(nw.x - want[0].x, nw.z - want[0].z).length()]
				# who stands within 3 m of his place (any child of the column, shown or not)
				for other: Node in actor.get_children():
					if other == unit or not (other is Node3D):
						continue
					var og := (other as Node3D).global_position
					if Vector2(og.x - want[0].x, og.z - want[0].z).length() < 3.0:
						var op: Variant = wants.get(other)
						line += " | %s at (%.2f, %.2f) vis %s a %.2f place %s fwd (%.2f, %.2f)" % [other.name, og.x, og.z, (other as Node3D).visible, float(other.get_meta("fm_alpha", 1.0)),
							"(%.2f, %.2f)" % [op.x, op.z] if op != null else "-", (other as Node3D).basis.z.x, (other as Node3D).basis.z.z]
				line += " | own fwd (%.2f, %.2f)" % [(unit as Node3D).basis.z.x, (unit as Node3D).basis.z.z]
				log.append(line)
				result.slot_log = log


## Round 8 (R8.1): the solid nearest a soldier off his place, and the tree it is (its id, its layout spot, the
## forest layer's spot for it and where it is drawn).
func solid_note(q: Vector2) -> String:
	var solids = FieldBlock.solids
	if solids == null:
		return "no table"
	var what: String = load("res://qa_solids_1035.gd").nearest_solid(solids, q)
	var world = stage().get("forest_world")
	if world == null:
		return what
	var remap: Dictionary = load("res://src/field_march/field_rules.gd").forest_data().get("remap", {})
	var best := ""
	var best_d := 2.5
	for id in world.visual_pos:
		var v: Vector2 = world.visual_pos[id]
		if v.distance_to(q) < best_d:
			best_d = v.distance_to(q)
			var r: Variant = remap.get(id)
			var original := Vector2.INF
			for tree in game.data.woods:
				if tree.id == id:
					original = Vector2(float(tree.p[0]), float(tree.p[2]))
					break
			best = "tree %s drawn (%.2f, %.2f) layout spot (%.2f, %.2f) forest spot %s" % [id, v.x, v.y, original.x, original.y, str(r)]
	return "%s; nearest drawn tree: %s" % [what, best]


## R3.4: no soldier pops in or out: the largest change of a soldier's alpha from one frame to the next.
func alpha_metrics(actor: Node3D, result: Dictionary) -> void:
	var alphas: Dictionary = result.alphas
	for unit: Node in actor.get_children():
		if not (unit is Node3D) or unit.name == &"Ferry":
			continue
		var body := unit as Node3D
		var alpha := float(body.get_meta("fm_alpha", 1.0)) if body.visible else 0.0
		var key := String(body.name)
		if alphas.has(key):
			result.alpha_jump = maxf(float(result.alpha_jump), absf(alpha - float(alphas[key])))
		alphas[key] = alpha


## Rendered: the soldiers crossing the wall line at the gate in slow motion (the game's clock held and
## stepped 100 ms a frame), 12 frames from shortly before the first one crosses.
func gate_sequence(id: String, label: String, entering: bool) -> void:
	if not rendered():
		return
	var army := row(id)
	var cache: Dictionary = stage().army_routes.get(id, {})
	if army.is_empty() or cache.is_empty():
		return
	var returning: bool = army.status == "returning"
	var start := float(army.returnStartsAt if returning else army.startsAt)
	var end := float(army.returnsAt if returning else army.arrivesAt)
	var lag := float(game.server_time()) - float(game.stage.combat_view.frame_time) if not army.get("field", false) else 0.0
	var at_m: float = fm.fade._enter_at(cache) if entering else fm.fade._leave_at(cache)
	var total := float(cache.distances[-1])
	var cross := start + (end - start) * at_m / maxf(0.001, total) + lag
	if army.get("field", false):
		# round 4: the block fades in at the start of its walk, out over its last 0.6 s
		cross = (end - 600.0) if entering else (start + 900.0)
	var begin := cross - (900.0 if not entering else 1500.0)
	# Wait (real time) until shortly before, then hold the clock and step it.
	await wait_until(func(): return game.server_time() >= begin - 400.0, 60.0)
	virtual = maxf(game.server_time(), begin)
	await look_at(crossing(id, entering), 30.0)
	for i in 14:
		virtual += 100.0
		await step()
		if i >= 2:
			await shot("%s_%02d" % [label, i - 2])
	virtual = -1.0
	game.poll = 0.0


# ------------------------------------------------------------------ run

func run() -> void:
	root.size = Vector2i(1600, 900) if not rendered() else Vector2i(1366, 768)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 600000
	while (game.scene_loading or not is_instance_valid(game.stage) or game.player_id.is_empty()) and Time.get_ticks_msec() < deadline:
		await process_frame
	await wait_until(func(): return game.v6_panels.enabled(), 60.0)
	fm = game.field_march
	await frames(20)
	if game.story_flow.intro != null and is_instance_valid(game.story_flow.intro) and game.story_flow.intro.has_method("skip"):
		game.story_flow.intro.skip()
	game.modal_required = false
	if game.modal.visible:
		game.close_modal()
	await skip_forest_intro()
	await test_post("/test/army", {"units": {"ENG-01": 40, "ENG-02": 40, "ENG-03": 40, "ENG-04": 20, "ENG-06": 20}})
	# round 4 (R4.2): a Town Hall V player who has explored the forest round the town (through_town and the
	# end of known_land use the unexplored state)
	await test_post("/test/fog?explored=all")
	await refresh()
	check(int(game.state.v6.get("field_march", 0)) >= 1, "the server says it has field marches (v6.field_march = %s)" % game.state.v6.get("field_march"))
	check(fm.enabled(), "the field layer is on in the city")
	if sweep > 0:
		game.probing = true  # round 14: the per-frame army time (main.gd probe_add «armies»)
		await test_post("/test/hall?level=3")
		await refresh()
		await frames(40)
		await drag_sweep(sweep)
		print("FIELD_QA ", JSON.stringify({"checks": checks, "failures": failures.size(), "notes": notes}))
		quit(1 if not failures.is_empty() else 0)
		return
	block_sizes()
	open_sides()
	# Town Hall V (round 2, item 1): «Марш» → the first soldier at the gate, two marches by two gates, both
	# called home at once (the way home ends 2 m inside a gate, narrow before it, no overlaps).
	var first := await send_from_card(Vector2(50, 40), {"ENG-01": 40, "ENG-06": 20}, "gate_a", false)
	if not first.is_empty():
		await press_sequence(str(first.id), "v_gate_a")
		await call_home(str(first.id))
	# (round 3: a block of 30 foot and 10 riders, 5.4 m round, has room at hall V only east of the town:
	# the second march is 24 foot, 4.1 m round, which has room south-west of it)
	var second := await send_from_card(Vector2(-46, 54), {"ENG-01": 24}, "gate_b", false)
	if not second.is_empty():
		await press_sequence(str(second.id), "v_gate_b")
		await call_home(str(second.id))
	if not first.is_empty() and not second.is_empty():
		check(int(second.gate) != int(first.gate), "hall V: the two marches leave by different gates (%d, %d)" % [first.gate, second.gate])
	await hunt()
	# the hunt's report over the city, and the whole army back for the rest
	game.close_modal()
	await test_post("/test/army", {"units": {"ENG-01": 40, "ENG-02": 40, "ENG-03": 40, "ENG-04": 20, "ENG-06": 20}})
	await refresh()
	# The rest at Town Hall III: at hall V the whole open field (9.5 m beyond the wall, clear of the gates) is
	# the forest of the map's corners, where a tap picks a tree.
	await test_post("/test/hall?level=3")
	await refresh()
	await frames(40)
	await capability_off()
	await taps()
	var main := await send_from_card(Vector2(6, 50), {"ENG-01": 40, "ENG-06": 20}, "hall3_main")
	var a: String = main.get("id", "")
	if not a.is_empty():
		await march_out(a, main.first_visible)
		await stand_and_select(a)
		await drags(a)
		await recall(a)
	await early_recall()
	await around_town()
	await through_town()
	await known_land()
	await round5_checks()
	await latency()
	round3_checks()
	round5_summary()
	notes.relax_carry_frames = FieldBlock.carry_frames  # round 14: frames a carried jam was worked on (0: never jammed)
	var summary := {"checks": checks, "failures": failures.size(), "notes": notes, "stats": fm.stats}
	print("FIELD_QA ", JSON.stringify(summary))
	quit(1 if not failures.is_empty() else 0)


func skip_forest_intro() -> void:
	await wait_until(func(): return game.forest_game != null, 20.0)
	var forest = game.forest_game
	if forest == null:
		return
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		var status := String(forest.client.adv.get("intro", {}).get("status", ""))
		if status in ["acknowledged", "deferred", "finished"] or (status.is_empty() and not forest.intro.presenting()):
			break
		if forest.intro.presenting():
			forest.intro.on_skip()
		else:
			await forest.request_action("skip_intro", {}, "adventure_intro")
		await frames(10)
		while forest.acting or forest.client.in_flight:
			await step()
	game.close_modal()
	await frames(10)


# ------------------------------------------------------------------ capability

func blocker(at: Vector2) -> String:
	var forest = game.forest_game
	var intro := ""
	if forest != null:
		intro = "%s presenting=%s" % [forest.client.adv.get("intro", {}).get("status", ""), forest.intro.presenting()]
	var under := ""
	for node: Node in root.find_children("*", "Control", true, false):
		var c := node as Control
		if c.is_visible_in_tree() and c.mouse_filter == Control.MOUSE_FILTER_STOP and c.get_global_rect().has_point(at):
			under += c.name + "(" + c.get_class() + ") "
	return "modal=%s title=%s intro=[%s] under=[%s]" % [game.modal.visible, game.modal_title.text if game.modal_title else "", intro, under]


func capability_off() -> void:
	game.close_modal()
	await frames(3)
	var spot := find_spot(Vector2(10, 52), 7.0, "", [], true)
	if not check(spot != Vector3.INF, "an open spot outside the wall exists"):
		return
	await look_at(spot)
	var flag: Variant = game.state.v6.get("field_march")
	game.state.v6.erase("field_march")
	await frames(2)
	check(not fm.enabled(), "without the server's flag the layer is off")
	var target_before: Vector3 = stage().target
	tap(screen(spot))
	await frames(2)
	check(not fm.overlay.card.visible and fm.card.is_empty(), "an old server: a tap on open ground opens no card (as before)")
	check(fm.press(_press_event(screen(spot))) == false, "an old server: no army can be held")
	# The camera pans from a press anywhere (the army grab is off): a drag moves the view.
	await clear_modals()
	target_before = stage().target
	var from := screen(spot)
	touch(from, true)
	for i in 6:
		drag_event(from + Vector2(i * 12, 0), from + Vector2((i + 1) * 12, 0))
		await step()
	touch(from + Vector2(72, 0), false)
	await frames(3)
	check(stage().target.distance_to(target_before) > 0.5, "an old server: a drag pans the camera as before (moved %.2f m; under the finger: %s; following «%s»; modal %s)" % [
		stage().target.distance_to(target_before), blocker(from), game.followed_army, game.modal.visible])
	game.state.v6.field_march = flag
	game.close_modal()
	await frames(2)
	check(fm.enabled(), "the flag back: the layer is on again")


func _press_event(at: Vector2) -> InputEventScreenTouch:
	var event := InputEventScreenTouch.new()
	event.position = at
	event.pressed = true
	return event


# ------------------------------------------------------------------ taps

func taps() -> void:
	game.close_modal()
	await frames(3)
	var spot := find_spot(Vector2(10, 52), 7.0, "", [], true)
	await look_at(spot)
	await clear_modals()
	# The card on the same frame as the tap (and drawn by the next one).
	var frame := Engine.get_process_frames()
	tap(screen(spot))
	var same_frame: bool = fm.overlay.card.visible
	if not same_frame:
		print("QA_NOTE the tap did not open the card: ", blocker(screen(spot)))
	await step()
	notes.tap_to_card_frames = (fm.stats.card_frame - frame) if fm.stats.card_frame >= 0 else -1
	check(same_frame, "a tap on open ground shows the card on the same frame (card frame %d, tap frame %d)" % [fm.stats.card_frame, frame])
	check(fm.ground.tap_mark.visible, "a green marker on the tapped spot")
	check(fm.overlay.card.title.text == Lang.t("Открытое поле") and fm.overlay.card.go.text == Lang.t("Марш"), "the card reads «Открытое поле» and «Марш»")
	check(not fm.overlay.card.go.disabled, "«Марш» is on")
	await frames(4)
	await shot("card")
	# A tap elsewhere (a building) closes it.
	var hall_marker: Dictionary = {}
	for marker: Dictionary in stage().place_markers:
		if marker.get("kind", "") == "building":
			hall_marker = marker
			break
	tap(screen(spot) + Vector2(0, 0))
	await frames(2)
	check(fm.overlay.card.visible, "a second tap on open ground keeps a card (moved to the new spot)")
	game.field_march.tap(screen(spot) + Vector2(400, -300))
	await frames(2)
	check(not fm.overlay.card.visible and fm.card.is_empty(), "a tap elsewhere closes the card")
	# Invalid spots: the marker turns red with the server's reason, no card, the server refuses the same way.
	# Round 2: three reasons by the wall — inside it, too close to it, in front of a gate.
	# (a tap inside the wall is the town's, not a field tap: this reason is the drag's, see drags())
	await invalid_spot(wall_spot(-3.0, fm.rules.INSIDE), "Выберите место за стенами поселения", "inside the wall (3 m)", false)
	# (round 3: the gap is the army's radius + 2.63 m; a tap is checked with the smallest block, 0.68 m)
	await invalid_spot(wall_spot(2.0, fm.rules.NEAR_WALL), "Слишком близко к стене", "near the wall (2 m beyond)")
	var gate_front := Vector3.INF
	var w = stage().walls
	for g: int in w.gates:
		var q: Vector2 = w.wall_point(g) + w.direction(g) * (fm.rules.TAP_RADIUS + fm.rules.PALISADE + 1.5)
		if fm.rules.check(q) == fm.rules.GATE and maxf(absf(q.x), absf(q.y)) < 52.0:
			gate_front = stage().ground_point(Vector3(q.x, 0, q.y))
			break
	await invalid_spot(gate_front, "Не загораживайте ворота", "in front of a gate")
	var water := Vector3.INF
	for z in range(-40, 30, 2):
		var x: float = fm.rules.RiverShape.center(float(z))
		var q := Vector2(x, z)
		if absf(x) <= 54.0 and fm.rules.wall_offset(q) > 6.0 and fm.rules.check(q) == fm.rules.BLOCKED:
			water = stage().ground_point(Vector3(q.x, 0, q.y))
			break
	await invalid_spot(water, "Сюда войско пройти не может", "the river")
	var far := Vector3.INF
	for z in range(-50, 50, 3):
		var q := Vector2(-115.0, z)
		if fm.rules.check(q) == fm.rules.BLOCKED:
			far = stage().ground_point(Vector3(q.x, 0, q.y))
			break
	# round 4: the field is the known land (±114 m); beyond it a tap is not a field tap at all
	await invalid_spot(far, "Сюда войско пройти не может", "beyond the known land (|x| > 114)", false)
	fm.close_card()
	# A tap inside the town is not a field tap (the town behaves as before).
	var yard: Vector3 = stage().ground_point(Vector3(stage().walls.center.x + 8.0, 0, stage().walls.center.y - 14.0))
	check(not fm.rules.field_tap(Vector2(yard.x, yard.z)), "a tap inside the wall is not a field tap")
	await verdict_parity()
	open_sides()


## R3.2 / R3.3 / R3.7: the device's verdict on a spot is the server's for armies of different sizes (the gap to
## the wall, the gates, trees and water by the army's own radius), at points round the wall; and two blocks
## keep rA + rB + SPACING_GAP apart.
func verdict_parity() -> void:
	fm._refresh_rules()
	var w = stage().walls
	var wall: Dictionary = game.march_wall()
	var roster: Array = game.data.get("englishRoster", [])
	var tried := 0
	var same := 0
	var no_way := 0
	var verdicts := {}
	var off: Array = []
	for units: Dictionary in [{"ENG-01": 1}, {"ENG-01": 30}, {"ENG-06": 20}]:
		var r: float = FieldBlock.radius_for(units, roster)
		for k in range(0, 144, 9):
			for beyond: float in [3.0, 5.5, 8.0, 11.0, 15.0]:
				var d: Vector2 = w.direction(k)
				var q: Vector2 = w.center + d * (w.radius_at(w.center.x + d.x * 40.0, w.center.y + d.y * 40.0) + beyond)
				q = Vector2(snappedf(q.x, 0.01), snappedf(q.y, 0.01))
				if maxf(absf(q.x), absf(q.y)) > 56.0:
					continue
				# round 5 (R5.1): the device's whole verdict, the way there included (field_reach.gd)
				var local: String = fm.verdict(q, units)
				var body := {"point": {"x": q.x, "z": q.y}, "map": "city", "units": units, "wall": wall}
				var answer: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview", body)
				var server: String = str(answer.get("error", ""))
				tried += 1
				verdicts[local] = int(verdicts.get(local, 0)) + 1
				if local == NO_WAY:
					no_way += 1
				if Lang.t(local) == server:
					same += 1
				elif off.size() < 6:
					off.append([units, q, local, server])
	notes.verdict_parity = {"tried": tried, "same": same, "no_way": no_way, "by_reason": verdicts, "differ": str(off)}
	check(tried >= 120 and same == tried, "the device's whole verdict (the way there included) is the server's at %d points round the wall for 1, 30 and 20 riders (%d differ: %s; %d with no way to them)" % [tried, tried - same, off, no_way])
	# spacing: rA + rB + 1 m from another army's spot, the same rule as the server (field.mjs FIELD_TAKEN)
	var ra: float = FieldBlock.radius_for({"ENG-01": 30}, roster)
	var rb: float = FieldBlock.radius_for({"ENG-06": 20}, roster)
	var base := Vector2.INF
	var way := Vector2.ZERO
	for x in range(-50, 51, 2):
		for z in range(-50, 51, 2):
			var q := Vector2(x, z)
			if base != Vector2.INF or fm.rules.check(q, "", rb) != "":
				continue
			for d: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]:
				if base == Vector2.INF and fm.rules.check(q + d * (ra + rb + 0.9), "", ra) == "" and fm.rules.check(q + d * (ra + rb + 1.1), "", ra) == "":
					base = q
					way = d
	if not check(base != Vector2.INF, "a place to test the spacing of two blocks"):
		return
	var kept: Array = fm.rules.spots.duplicate()
	fm.rules.spots.append(["spacing-test", base, rb])
	var near: String = fm.rules.check(base + way * (ra + rb + 0.9), "", ra)
	var clear: String = fm.rules.check(base + way * (ra + rb + 1.1), "", ra)
	fm.rules.spots = kept
	check(near == fm.rules.TAKEN and clear == "", "two blocks keep rA + rB + 1 m (%.2f + %.2f + 1): «%s» at 0.9, «%s» at 1.1" % [ra, rb, near, clear])


## R3.2: round the wall at this hall, the share of sides where a tap on the meadow just outside it gets the
## card (a valid spot for the smallest block within 12 m of the wall line), of the sides where the map leaves
## dry ground there.
func open_sides() -> void:
	fm._refresh_rules()
	var w = stage().walls
	var room := 0
	var open := 0
	for k in 72:
		var d := Vector2.from_angle(TAU * k / 72.0)
		var line: float = w.radius_at(w.center.x + d.x * 40.0, w.center.y + d.y * 40.0)
		var has_room := false
		var has_spot := false
		var beyond := FieldRulesScript.TAP_RADIUS + FieldRulesScript.PALISADE
		while beyond <= 12.0:
			var q: Vector2 = w.center + d * (line + beyond)
			if maxf(absf(q.x), absf(q.y)) <= 54.0 and fm.rules.RiverShape.plantable(q.x, q.y):
				has_room = true
				has_spot = has_spot or fm.rules.check(q) == ""
			beyond += 0.5
		room += 1 if has_room else 0
		open += 1 if has_spot else 0
	notes["open_sides_hall%d" % int(game.hall_level())] = {"sides_with_room": room, "sides_with_a_spot": open, "of": 72}
	check(room > 0 and float(open) / room >= 0.8, "hall %d: a tap on the meadow just outside the wall gets the card on most sides (%d of the %d of 72 with room)" % [int(game.hall_level()), open, room])


## Open ground `beyond` metres outside the wall line (negative: inside) where the device's rule says `reason`.
## The hunt's report («Победа») may open over the city a while after the fight: closed before a tap.
func clear_modals() -> void:
	for i in 3:
		if game.modal.visible:
			game.close_modal()
		await frames(2)


func wall_spot(beyond: float, reason: String) -> Vector3:
	var w = stage().walls
	for k in range(0, 144, 3):
		var d: Vector2 = w.direction(k)
		var r: float = w.radius_at(w.center.x + d.x * 40.0, w.center.y + d.y * 40.0)
		var q: Vector2 = w.center + d * (r + beyond)
		if maxf(absf(q.x), absf(q.y)) < 50.0 and fm.rules.check(q) == reason:
			return stage().ground_point(Vector3(q.x, 0, q.y))
	return Vector3.INF


func invalid_spot(p: Vector3, reason: String, what: String, tapped := true) -> void:
	if not check(p != Vector3.INF, "an invalid spot to try: " + what):
		return
	await look_at(p)
	var local: String = fm.rules.check(Vector2(p.x, p.z))
	check(local == reason, "%s: the device's reason is the server's text (%s)" % [what, local])
	if tapped:
		await clear_modals()
		fm.tap_ground(screen(p))
		await frames(2)
		check(not fm.overlay.card.visible and fm.ground.tap_mark.visible and \
			float((fm.ground.tap_mark.material_override as ShaderMaterial).get_shader_parameter("invalid")) > 0.5,
			"%s: a red marker with a cross, no card" % what)
		check(str(fm.overlay.tag.get("text", "")) == Lang.t(reason), "%s: the reason on the marker «%s»" % [what, fm.overlay.tag.get("text", "")])
	var body := {"point": {"x": snappedf(p.x, 0.01), "z": snappedf(p.z, 0.01)}, "map": "city", "units": {"ENG-01": 1}}
	var wall: Dictionary = game.march_wall()
	if not wall.is_empty():
		body.wall = wall
	var answer: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview", body)
	check(str(answer.get("error", "")) == Lang.t(reason), "%s: the server refuses it with the same reason (%s)" % [what, answer.get("error", answer.keys())])
	await shot("invalid_" + what.split(" ")[0])


# ------------------------------------------------------------------ send

## Round 4: the gate whose field point line q stands on (on its radius, r + 4.5 m or a little more beyond the
## wall line), or -1.
func field_point_gate(q: Vector2, r: float) -> int:
	var w = stage().walls
	for g: int in w.gates:
		var c: Vector2 = w.wall_point(g)
		var d: Vector2 = w.direction(g)
		var along := (q - c).dot(d)
		var across := absf((q - c).dot(d.orthogonal()))
		if across < 0.3 and along >= r + FieldRulesScript.GATE_TOWER - 0.3 and along <= r + FieldRulesScript.GATE_TOWER + 6.5:
			return g
	return -1


## Round 2: the wall sample of the gate nearest to a point on the wall line.
func gate_of(p: Vector2) -> int:
	var w = stage().walls
	var f: float = fposmod(atan2(p.y - w.center.y, p.x - w.center.x), TAU) / TAU * w.SAMPLES
	var best := -1
	var best_d := INF
	for g: int in w.gates:
		var d := absf(f - g)
		d = minf(d, w.SAMPLES - d)
		if d < best_d:
			best_d = d
			best = g
	return best


## Where a server path first crosses the wall line the client draws.
func path_crossing(path: Array) -> Vector2:
	for i in range(1, path.size()):
		var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
		var b := Vector2(float(path[i].x), float(path[i].z))
		var n := maxi(1, ceili(a.distance_to(b) * 10.0))
		for k in range(1, n + 1):
			var q := a.lerp(b, float(k) / n)
			if (offset(Vector3(q.x, 0, q.y)) > 0.0) != (offset(Vector3(a.x, 0, a.y)) > 0.0):
				return q
	return Vector2.INF


func send_from_card(near: Vector2, units: Dictionary, label: String, full := true, reach := 52) -> Dictionary:
	var away: Array = []
	for r: Dictionary in field_rows():
		if r.get("fieldPoint") is Dictionary:
			away.append(Vector2(float(r.fieldPoint.x), float(r.fieldPoint.z)))
	# round 4: a spot the server also finds a way to for this block (a block that cannot fold cannot reach every
	# spot it can stand on; the device cannot know before it asks: «Сюда нет пути»)
	var spot := Vector3.INF
	var tried: Array = away.duplicate()
	await refresh()
	await test_post("/test/army", {"units": units})
	await refresh()
	var wall_plan: Dictionary = game.march_wall()
	for attempt in 8:
		var q := find_spot(near, 5.0, "", tried, false, FieldBlock.radius_for(units, game.data.get("englishRoster", [])), reach)
		if q == Vector3.INF:
			break
		var quote: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview",
			{"point": {"x": snappedf(q.x, 0.01), "z": snappedf(q.z, 0.01)}, "map": "city", "units": units, "wall": wall_plan})
		if str(quote.get("error", "")).is_empty() and not quote.is_empty():
			spot = q
			break
		notes["no_way_" + label] = int(notes.get("no_way_" + label, 0)) + 1
		tried.append(Vector2(q.x, q.z))
	if not check(spot != Vector3.INF, "%s: a spot for the march" % label):
		return {}
	await look_at(spot)
	# (a state read first: an army that came home meanwhile is back in the town before the army is set)
	await refresh()
	await test_post("/test/army", {"units": units})
	await refresh()
	await clear_modals()
	fm.tap_ground(screen(spot))
	await frames(2)
	# (a rendered frame's tap can land a metre off the point aimed at, past the edge of a rule for this army:
	# the card is then opened on the point itself, as a second tap there would)
	var tapped: Vector3 = fm.card.get("point", Vector3.INF)
	if tapped == Vector3.INF or Vector2(tapped.x - spot.x, tapped.z - spot.z).length() > 0.5:
		notes["tap_offset_" + label] = snappedf(Vector2(tapped.x - spot.x, tapped.z - spot.z).length(), 0.01) if tapped != Vector3.INF else -1
		fm.open_card(spot)
		await frames(2)
	fm.overlay.card.go.emit_signal("pressed")
	await frames(3)
	check(game.modal.visible, "%s: «Марш» on the card opens the troop window (%s)" % [label, game.message.text])
	var send: Button = root.find_child("MarchSend", true, false)
	await wait_until(func(): return send != null and not send.disabled and send.get_meta("route_ready", false), 15.0)
	if full:
		var quote: Label = root.find_child("MarchQuote", true, false)
		check(quote != null and quote.text.begins_with(Lang.t("Прибытие через %d с%s").split("%")[0]), "the window's preview answered (%s)" % (quote.text if quote else "-"))
		var order: Dictionary = fm.order({"ENG-01": 1})
		check(order.kind == "fieldMarch" and order.map == "city" and is_equal_approx(float(order.point.x), snappedf(spot.x, 0.01)) and \
			order.get("wall", {}).get("radii", []).size() == 144 and not order.wall.get("gates", []).is_empty(),
			"the order: fieldMarch, the point, map city, the wall plan (144 radii, %d gates)" % order.get("wall", {}).get("gates", []).size())
		await shot("troop_window")
	var before: Array = field_rows().map(func(r): return str(r.id))
	var exit: Vector3 = fm._gate_exit(spot)
	var pressed_at: float = game.server_time()
	send.emit_signal("pressed")
	var closed: bool = not game.modal.visible
	# The order is on its way: the frame drawn next shows its ring and arrows (the answer is not in yet).
	var waiting: bool = fm.pending.size() == 1
	fm._update_rings()
	var ring_now: bool = fm.ground.rings.size() > 0 and fm.ground.rings[0].visible
	var arrows_now: bool = fm.ground.arrows.size() > 0 and fm.ground.arrows[0].visible
	check(closed, "%s: «Марш» in the window closes it at once" % label)
	check(waiting and ring_now and arrows_now, "%s: the ring and the arrows are on the ground before the server answers" % label)
	if full:
		await shot("sent_optimistic")
	# Round 2 (item 1): from the press, the first soldier drawn at the gate, on the real clock.
	await look_at(exit, 40.0)
	var id := ""
	var first := -1.0
	var first_visible := {}
	var answered := -1.0
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline and first < 0.0:
		await step()
		if id.is_empty():
			for r: Dictionary in field_rows():
				if not before.has(str(r.id)):
					id = str(r.id)
					answered = game.server_time()
					# round 5: the camera on the field point the server chose (the device's guess may be another gate)
					var path0: Array = r.get("path", [])
					if not path0.is_empty() and not rendered():
						await look_at(stage().ground_point(Vector3(float(path0[0].x), 0.0, float(path0[0].z))), 40.0)
			if rendered() and not id.is_empty():
				break  # the stills step the clock themselves (gate_sequence); the timing is the headless run's
			continue
		var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		if actor != null and actor.visible:
			for unit: Node in actor.get_children():
				if unit is Node3D and unit.name != &"Ferry" and (unit as Node3D).visible and float(unit.get_meta("fm_alpha", 1.0)) > 0.0:
					if first < 0.0:
						first = game.server_time()
					first_visible[String(unit.name)] = first
	if not check(not id.is_empty(), "%s: the server took the field march (message «%s», toast «%s», pending %d, field rows %d)" % [label, game.message.text, fm.toast_text, fm.pending.size(), field_rows().size()]):
		return {}
	var army := row(id)
	var ms := first - pressed_at if first >= 0.0 else INF
	var start := Vector3(float(army.path[0].x), 0, float(army.path[0].z))
	var r: float = fm.radius_of(army)
	var gate := field_point_gate(Vector2(start.x, start.z), r)
	notes["first_soldier_" + label] = {"pressed_ms": roundi(pressed_at), "answer_ms": roundi(answered - pressed_at),
		"starts_ms": roundi(float(army.startsAt) - pressed_at), "first_drawn_ms": roundi(ms) if ms < INF else -1, "gate": gate,
		"exit": [snappedf(start.x, 0.1), snappedf(start.z, 0.1)]}
	if not rendered():
		check(ms <= 2000.0, "%s: «Марш» → the block appears at the gate in %.0f ms (≤ 2000; answer %.0f ms, set off %+.0f ms)" % [label, ms, answered - pressed_at, float(army.startsAt) - pressed_at])
	check(Vector2(float(army.fieldPoint.x), float(army.fieldPoint.z)).distance_to(Vector2(spot.x, spot.z)) < 0.05, "%s: the army goes to the tapped spot" % label)
	check(gate >= 0 and army.get("homePoint") is Dictionary and Vector2(float(army.homePoint.x), float(army.homePoint.z)).distance_to(Vector2(start.x, start.z)) < 0.01,
		"%s: the route starts at gate %d's field point, %.2f m beyond the wall line (its radius %.2f + 4.5), and that is its home point" % [label, gate, offset(start), r])
	var inside := 0
	for k in range(1, army.path.size()):
		var a := Vector2(float(army.path[k - 1].x), float(army.path[k - 1].z))
		var b := Vector2(float(army.path[k].x), float(army.path[k].z))
		for j in 9:
			var q := a.lerp(b, j / 8.0)
			inside += 1 if offset(Vector3(q.x, 0, q.y)) <= 0.0 else 0
	check(inside == 0, "%s: the route never enters the town nor a gate (%d points inside)" % [label, inside])
	notes["send_travel_ms_" + label] = float(army.arrivesAt) - float(army.startsAt)
	notes["send_path_" + label] = army.path.map(func(p): return [snappedf(float(p.x), 0.1), snappedf(float(p.z), 0.1)])
	return {"id": id, "ms": ms, "gate": gate, "first_visible": first_visible}


func march_out(id: String, first_visible := {}) -> void:
	await wait_until(func(): return stage().army_routes.has(id), 10.0)
	var gate := crossing(id, false)
	notes.field_exit = [snappedf(gate.x, 0.1), snappedf(gate.z, 0.1)]
	await look_at(gate, 40.0)
	if rendered():
		await gate_sequence(id, "gate_out", false)
	var walking := func() -> bool:
		var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		if actor == null:
			return false
		var shown := 0
		var total := 0
		for unit: Node in actor.get_children():
			if unit is Node3D and unit.name != &"Ferry":
				total += 1
				if float(unit.get_meta("fm_alpha", 1.0)) >= 1.0 and (unit as Node3D).visible:
					shown += 1
		return total > 0 and (shown == total or fm.rows.get(id, {}).get("status") == "stationed")
	# send_from_card observed these soldiers before look_at advanced the camera
	# by three frames. Keep that first visible frame in the fade measurement.
	var out_sample := await sample(id, walking, 40.0, "field_out", false, true, first_visible)
	check(out_sample.seen and out_sample.inside == 0, "march out: %d soldier-frames drawn, 0 inside the wall (%d)" % [out_sample.drawn, out_sample.inside])
	check(out_sample.ramp_ms >= 350.0 and out_sample.ramp_ms <= 700.0, "march out: the block fades in over ~0.5 s at the gate's field point (median %.0f ms)" % out_sample.ramp_ms)
	check(out_sample.overlaps == 0, "march out: no two soldiers overlap on any frame (%d pairs; nearest centres %.2f m)" % [out_sample.overlaps, out_sample.min_gap])
	check(out_sample.slot_frames > 0 and out_sample.slot_over == 0, "march out: a block from the gate on — no soldier more than %.1f m from his place in it (%d frames, worst %.2f m: %s)" % [SLOT_KEEP, out_sample.slot_frames, out_sample.slot_worst, out_sample.get("slot_note", "")])
	var shape: Dictionary = fm.shapes.get(id, {})
	if not shape.is_empty():
		await look_at(shape.center, 40.0)
	check(out_sample.marks_frames > 0 and out_sample.marks_missing == 0, "march out: the ring and the arrows on every frame of the walk (%d frames, %d without)" % [out_sample.marks_frames, out_sample.marks_missing])
	await shot("walking_out")
	# Drag while it walks: it turns to the new spot (fieldMove from where it is).
	var here := Vector2(shape.center.x, shape.center.z) if not shape.is_empty() else Vector2.ZERO
	var army := row(id)
	var dest := Vector2(float(army.fieldPoint.x), float(army.fieldPoint.z))
	var other := find_spot(here + (dest - here).normalized().orthogonal() * 12.0, 5.0, id, [here, dest])
	if other != Vector3.INF and Vector2(other.x, other.z).distance_to(here) > 26.0:
		notes.walking_drag_skipped = "no other spot within 26 m (%.0f m)" % Vector2(other.x, other.z).distance_to(here)
		other = Vector3.INF
	if not shape.is_empty() and other != Vector3.INF:
		await drag_army(id, other, "walking")
		await shot("walking_moved")
	var arrived := func() -> bool: return fm.rows.get(id, {}).get("status") == "stationed"
	var rest := await sample(id, arrived, 40.0, "field_to_spot")
	check(rest.inside == 0, "walking to the spot: 0 inside the wall")
	check(rest.overlaps == 0, "walking to the spot: no two soldiers overlap (%d pairs)" % rest.overlaps)
	check(rest.marks_frames > 0 and rest.marks_missing == 0, "walking to the spot (after a drag): the ring and the arrows on every frame (%d frames, %d without)" % [rest.marks_frames, rest.marks_missing])
	check(fm.rows.get(id, {}).get("status") == "stationed", "the army stands at the spot")


func drag_army(id: String, to: Vector3, what: String, use_mouse := false) -> bool:
	var shape: Dictionary = fm.shapes.get(id, {})
	if shape.is_empty():
		check(false, "%s: the army is drawn to be dragged" % what)
		return false
	var from := screen(shape.center)
	var target := screen(to)
	var cam_target: Vector3 = stage().target
	var cam_at: Vector3 = stage().camera_target
	var moves_before := int(fm.stats.moves)
	var fieldpoint_before: Variant = row(id).get("fieldPoint")
	if use_mouse:
		mouse(from, true)
	else:
		touch(from, true)
	await step()
	check(not fm.grab.is_empty(), "%s: a press on the army holds it" % what)
	var steps := 12
	var worst_usec := 0
	var moved := false
	for i in steps:
		var a := from.lerp(target, float(i) / steps)
		var b := from.lerp(target, float(i + 1) / steps)
		if use_mouse:
			mouse_move(a, b)
		else:
			drag_event(a, b)
		worst_usec = maxi(worst_usec, int(fm.stats.input_usec))
		await step()
		moved = moved or stage().target.distance_to(cam_target) > 0.001 or stage().camera_target.distance_to(cam_at) > 0.001
	check(fm.dragging(), "%s: the army is dragged" % what)
	check(not moved, "%s: the camera did not move during the drag" % what)
	check(not fm.overlay.pin.is_empty() and fm.overlay.pin.ok and fm.ground.drag_line.visible, "%s: the line and a green pin with the distance (%s)" % [what, fm.overlay.pin.get("text", "")])
	notes["drag_input_usec_" + what] = worst_usec
	notes["drag_frame_usec_" + what] = int(fm.stats.frame_usec)
	await shot("drag_" + what)
	if use_mouse:
		mouse(target, false)
	else:
		touch(target, false)
	await step()
	check(int(fm.stats.moves) == moves_before + 1, "%s: the drop sends fieldMove" % what)
	check(fm.ground.rings.size() > 0 and fm.ground.rings[0].visible, "%s: the ring is at the new spot before the answer" % what)
	await wait_until(func(): return row(id).get("fieldPoint") != fieldpoint_before, 8.0)
	await frames(3)
	var now := row(id)
	notes["move_path_" + what] = now.get("path", []).map(func(p): return [snappedf(float(p.x), 0.1), snappedf(float(p.z), 0.1)])
	check(now.get("status") == "outbound" and Vector2(float(now.fieldPoint.x), float(now.fieldPoint.z)).distance_to(Vector2(to.x, to.z)) < 0.6,
		"%s: the server moved it (%s → %s; %s)" % [what, fieldpoint_before, now.get("fieldPoint"), game.last_command_error])
	return true


# ------------------------------------------------------------------ standing

func stand_and_select(id: String) -> void:
	var spot: Dictionary = row(id).get("fieldPoint", {})
	if not spot.is_empty():
		await look_at(stage().ground_point(Vector3(float(spot.x), 0, float(spot.z))), 40.0)
	await frames(4)
	var shape: Dictionary = fm.shapes.get(id, {})
	if not check(not shape.is_empty(), "the standing army is drawn"):
		return
	await look_at(shape.center, 40.0)
	shape = fm.shapes.get(id, {})
	var rings_on: int = fm.ground.rings.filter(func(r): return r.visible).size()
	check(rings_on == 0, "standing: no destination ring (%d)" % rings_on)
	# formed up: the gate column spreads into the block once it stands (FieldBlock.RATE, under a second)
	await wait_until(func(): return float(stage().army_routes.get(id, {}).get("field_block", {}).get("w", 0.0)) <= 0.001, 5.0)
	await frames(10)
	standing_block(id)
	body_sizes(id)
	check(fm.overlay.labels.size() >= 1 and str(fm.overlay.labels[0][1]) == fm.army_name(), "standing: the green name over it (%s; labels %s, selected %s)" % [fm.army_name(), fm.overlay.labels, fm.selected])
	await shot("standing")
	tap(screen(shape.center))
	await frames(8)
	check(fm.selected == id, "a tap selects the army")
	check(fm.ground.circle.visible, "the white dashed circle round it")
	check(not fm.overlay.banner.is_empty() and fm.overlay.banner.get("portrait") != null and str(fm.overlay.banner.count) == game.format_balance(fm.troop_count(row(id))),
		"the banner: portrait, name, troops (%s)" % fm.overlay.banner.get("count", "-"))
	check(fm.overlay.emote_button.visible and fm.overlay.return_button.visible, "two round buttons: emote and return")
	await shot("selected")
	fm.overlay.emote_button.emit_signal("pressed")
	if rendered():
		# the sticker: popping in, settled, floating, fading
		var said := Time.get_ticks_msec()
		for at: int in [120, 260, 1200, 2350]:
			await wait_until(func(): return Time.get_ticks_msec() - said >= at, 4.0)
			await shot("sticker_%04dms" % at)
		fm.overlay.emote_button.emit_signal("pressed")
	await frames(6)
	check(fm.emotes.has(id) and fm.overlay.bubbles.size() == 1, "the emote: a bubble over the army")
	check(fm.overlay.BUBBLE_H >= 60.0 and fm.overlay.BUBBLE_FONT >= 24 and is_equal_approx(fm.EMOTE_MS, 2500.0),
		"the emote is a sticker: %d px tall, %d px text, gone after %.1f s" % [fm.overlay.BUBBLE_H, fm.overlay.BUBBLE_FONT, fm.EMOTE_MS / 1000.0])
	await shot("emote")
	var said := Time.get_ticks_msec()
	await wait_until(func(): return not fm.emotes.has(id), 5.0)
	var lasted := Time.get_ticks_msec() - said
	check(not fm.emotes.has(id) and fm.overlay.bubbles.is_empty() and lasted <= 2700, "the sticker fades away by 2.5 s (%d ms after the shot)" % lasted)
	await frames(4)
	# A second tap on the ground closes the selection.
	fm.tap(screen(shape.center) + Vector2(300, 200))
	await frames(2)
	check(fm.selected.is_empty() and not fm.ground.circle.visible, "a tap elsewhere closes the selection")


func drags(id: String) -> void:
	var shape: Dictionary = fm.shapes.get(id, {})
	if shape.is_empty():
		return
	await look_at(shape.center, 44.0)
	# An invalid drop (onto the wall): red pin with the reason, nothing sent, the army stays.
	shape = fm.shapes.get(id, {})
	var c: Vector3 = shape.center
	var w = stage().walls
	var toward: Vector2 = (w.center - Vector2(c.x, c.z)).normalized()
	var bad: Vector3 = stage().ground_point(Vector3(c.x + toward.x * (offset(c) + 1.0), 0, c.z + toward.y * (offset(c) + 1.0)))
	var from := screen(c)
	var moves := int(fm.stats.moves)
	# selected first: its banner is over it while it is dragged (round 2: the pin keeps off the banner)
	tap(from)
	await frames(8)
	touch(from, true)
	await step()
	for i in 10:
		drag_event(from.lerp(screen(bad), i / 10.0), from.lerp(screen(bad), (i + 1) / 10.0))
		await step()
	check(fm.dragging() and not fm.overlay.pin.is_empty() and not fm.overlay.pin.ok and str(fm.overlay.pin.text) == Lang.t(fm.rules.INSIDE),
		"a drag onto the wall: a red pin with «%s»" % fm.overlay.pin.get("text", ""))
	var font: Font = UiKit.LABEL_FONT
	var width := font.get_string_size(str(fm.overlay.pin.get("text", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var banner: Rect2 = fm.overlay.banner_box()
	var boxes: Array = fm.overlay.pin_boxes(fm.overlay.pin_head(fm.overlay.pin.get("ground", Vector2.ZERO), width), width)
	check(banner.size != Vector2.ZERO and not banner.intersects(boxes[0]) and not banner.intersects(boxes[1]),
		"the red pin and its reason keep off the army's banner (banner %s, label %s)" % [banner, boxes[0]])
	# the same pin dropped right next to the banner: moved off it
	var close: Vector2 = banner.get_center() + Vector2(0, banner.size.y * 0.5 + 60.0)
	var moved: Array = fm.overlay.pin_boxes(fm.overlay.pin_head(close, width), width)
	check(not banner.intersects(moved[0]) and not banner.intersects(moved[1]), "a pin whose label would cover the banner is moved off it")
	await shot("drag_invalid")
	touch(screen(bad), false)
	await frames(3)
	check(int(fm.stats.moves) == moves and fm.rows.get(id, {}).get("status") == "stationed", "an invalid drop sends nothing; the army stands")
	# A drag of the standing army with the mouse (PC).
	var spot := find_spot(Vector2(c.x, c.z) + Vector2(-10, 4), 5.0, id, [Vector2(c.x, c.z)])
	if spot != Vector3.INF:
		await drag_army(id, spot, "standing_mouse", true)
		await frames(10)
		await shot("moving_to_new_spot")
		var arrived := func() -> bool: return fm.rows.get(id, {}).get("status") == "stationed"
		var walk := await sample(id, arrived, 40.0, "field_moved")
		check(walk.inside == 0, "the walk to the new spot: 0 inside the wall")
		check(walk.overlaps == 0, "the walk to the new spot: no two soldiers overlap (%d pairs)" % walk.overlaps)
		check(walk.marks_frames > 0 and walk.marks_missing == 0, "the walk to the new spot: the ring and the arrows on every frame (%d frames, %d without)" % [walk.marks_frames, walk.marks_missing])


# ------------------------------------------------------------------ a hunt (fade for every march)

func hunt() -> void:
	var target := {}
	await refresh()
	for e: Dictionary in game.state.get("encounters", []):
		if e.get("status") == "alive" and (target.is_empty() or int(e.get("level", 0)) < int(target.get("level", 0))):
			target = e
	if not check(not target.is_empty(), "a creature to hunt (%s)" % [str(game.state.get("encounters", []).map(func(e): return [e.get("level"), e.get("status")]))]):
		return
	await test_post("/test/army", {"units": {"ENG-02": 20, "ENG-03": 20}})
	await refresh()
	var units := {"ENG-02": 20, "ENG-03": 20}
	var order := {"kind": "deploy", "encounterId": target.id, "units": units}
	var wall: Dictionary = game.march_wall()
	if not wall.is_empty():
		order.wall = wall
	var before: int = game.state.armies.size()
	var ok: bool = await game.command(order, Callable(self, "_noop"))
	if not check(ok, "a hunt is sent (%s)" % game.last_command_error):
		return
	var army: Dictionary = {}
	for a: Dictionary in game.state.armies:
		if str(a.get("target", "")) == str(target.id) and a.status == "outbound":
			army = a
	if army.is_empty():
		return
	var id := str(army.id)
	var start := Vector3(float(army.path[0].x), 0, float(army.path[0].z))
	check(absf(offset(start) + 2.0) < 0.25, "a hunt sets off 2 m inside the gate it takes (%.2f m)" % offset(start))
	notes.hunt_travel_ms = float(army.arrivesAt) - float(army.startsAt)
	await wait_until(func(): return stage().army_routes.has(id), 10.0)
	await look_at(crossing(id, false), 44.0)
	if rendered():
		await gate_sequence(id, "hunt_gate_out", false)
	var outside := func() -> bool:
		var cache: Dictionary = stage().army_routes.get(id, {})
		return not cache.is_empty() and game.stage.combat_view.frame_time > float(row(id).get("startsAt", INF)) + \
			(float(row(id).arrivesAt) - float(row(id).startsAt)) * fm.fade._leave_at(cache) / maxf(0.001, float(cache.distances[-1])) + 2500.0
	var s := await sample(id, outside, 90.0, "hunt_out")
	check(s.seen and s.inside == 0, "a hunt out: %d soldier-frames drawn, 0 inside the wall" % s.drawn)
	check(s.ramp_ms >= 350.0 and s.ramp_ms <= 700.0, "a hunt out: the fade at the gate (median %.0f ms)" % s.ramp_ms)
	notes.hunt_id = id
	# The way home after the fight, with less motion: a cut at the wall line, no partial alpha.
	await wait_until(func(): return row(id).get("status") == "returning" or row(id).is_empty(), 120.0)
	var way_in := path_crossing(row(id).get("returnPath", []))
	if way_in != Vector2.INF:
		await look_at(stage().ground_point(Vector3(way_in.x, 0, way_in.y)), 44.0)
	var back := func() -> bool: return row(id).is_empty() or row(id).get("status") == "returned"
	var home_path: Array = row(id).get("returnPath", [])
	if not home_path.is_empty():
		var end := Vector3(float(home_path[-1].x), 0, float(home_path[-1].z))
		check(absf(offset(end) + 2.0) < 0.25, "a hunt's way home ends 2 m inside the gate (%.2f m)" % offset(end))
	var reduced := await sample(id, back, 120.0, "hunt_home_reduced", true, false)
	check(reduced.seen and reduced.inside == 0, "a hunt home (less motion): %d soldier-frames drawn, 0 inside the wall" % reduced.drawn)
	check(reduced.fading == 0, "less motion: no partial fade, a cut at the wall line (%d fading soldier-frames)" % reduced.fading)


func _noop() -> void:
	pass


# ------------------------------------------------------------------ home

func recall(id: String) -> void:
	var spot: Dictionary = row(id).get("fieldPoint", {})
	if not spot.is_empty():
		await look_at(stage().ground_point(Vector3(float(spot.x), 0, float(spot.z))), 44.0)
	await wait_until(func(): return fm.shapes.has(id) and fm.rows.get(id, {}).get("status") == "stationed", 30.0)
	var shape: Dictionary = fm.shapes.get(id, {})
	if not check(not shape.is_empty(), "the army to call home is drawn"):
		return
	await look_at(shape.center, 44.0)
	# The hunt's report may have opened over the city meanwhile.
	game.close_modal()
	await frames(3)
	tap(screen(fm.shapes[id].center))
	await frames(4)
	check(fm.overlay.return_button.visible, "the return button is there (%s)" % blocker(screen(fm.shapes[id].center)))
	fm.overlay.return_button.emit_signal("pressed")
	await frames(2)
	check(int(fm.stats.recalls) >= 1 and fm.selected.is_empty(), "«return» sends the recall and closes the selection")
	await wait_until(func(): return row(id).get("status") == "returning", 8.0)
	check(row(id).get("status") == "returning", "the army turns home")
	var way: Array = row(id).get("returnPath", [])
	if not way.is_empty():
		var end := Vector3(float(way[-1].x), 0, float(way[-1].z))
		var cross := path_crossing(way)
		var home_gate := field_point_gate(Vector2(end.x, end.z), fm.radius_of(row(id)))
		check(home_gate >= 0 and cross == Vector2.INF, "the way home ends at gate %d's field point, %.2f m beyond the wall line, never in the town" % [home_gate, offset(end)])
	await shot("returning")
	if rendered():
		await gate_sequence(id, "gate_in", true)
	var gone := func() -> bool:
		var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		return not fm.rows.has(id) and (actor == null or not actor.visible)
	var home := await sample(id, gone, 60.0, "field_home")
	check(home.inside == 0, "the way home: 0 soldier-frames inside the wall")
	check(home.overlaps == 0, "the way home: no two soldiers overlap on any frame (%d pairs)" % home.overlaps)
	check(home.slot_frames > 0 and home.slot_over == 0, "the way home: a block to the gate — no soldier more than %.1f m from his place in it (%d frames, worst %.2f m: %s)" % [SLOT_KEEP, home.slot_frames, home.slot_worst, home.get("slot_note", "")])
	check(home.out_ms >= 350.0 and home.out_ms <= 700.0, "the way home: the block fades out at the gate's field point (median %.0f ms)" % home.out_ms)


# ------------------------------------------------------------------ round 2: the block, the way round

## The block of every troop mix the client draws (24 at most) within BLOCK_RADIUS of its spot; the server's
## spot rules use the same radius.
func block_sizes() -> void:
	var worst := 0.0
	var worst_mix := []
	for inf in range(0, 25, 2):
		for cav in range(0, 25 - inf, 2):
			for rng in [0, 2, 24 - inf - cav]:
				if inf + cav + rng == 0 or inf + cav + rng > 24 or rng < 0:
					continue
				var slots: Array = []
				for role: Array in [["ENG-01", false, false, inf], ["ENG-06", true, false, cav], ["ENG-03", false, true, rng]]:
					for k in int(role[3]):
						slots.append({"id": role[0], "index": k, "mounted": role[1], "ranged": role[2]})
				var shape := FieldBlock.layout(slots, 1.0)
				if float(shape.radius) > worst:
					worst = float(shape.radius)
					worst_mix = [inf, cav, rng]
	notes.block_radius_worst = {"m": snappedf(worst, 0.01), "foot_riders_crossbows": worst_mix}
	check(worst <= FieldBlock.BLOCK_RADIUS + 0.001 and is_equal_approx(FieldRulesScript.BLOCK_RADIUS, FieldBlock.BLOCK_RADIUS),
		"the largest block (%s) reaches %.2f m from its spot ≤ BLOCK_RADIUS %.2f (the spot rules' radius)" % [worst_mix, worst, FieldBlock.BLOCK_RADIUS])
	# Round 3: the gap to the wall is the army's own radius + PALISADE, so the nearest standing soldier keeps
	# PALISADE − half the thickest footing (1.7 + 0.55) from the palisade, whatever the army.
	var palisade := FieldRulesScript.PALISADE - (1.7 + 0.55) * 0.5
	check(palisade >= 1.5, "standing at the nearest spot, no soldier within %.2f m of the thickest palisade (≥ 1.5)" % palisade)
	# R3.3: the block radius of an army is the server's (field-block.mjs blockRadius), same numbers.
	var roster: Array = game.data.get("englishRoster", [])
	var table := [[{"ENG-01": 1}, 0.6801], [{"ENG-01": 5}, 1.9777], [{"ENG-01": 24}, 4.0741], [{"ENG-06": 24}, 6.8456],
		[{"ENG-06": 20, "ENG-03": 2}, 6.8504], [{"ENG-01": 40, "ENG-06": 20}, 5.623], [{"ENG-01": 30, "ENG-06": 10}, 5.4388],
		[{"ENG-01": 200, "ENG-02": 3, "ENG-03": 50, "ENG-06": 9}, 4.0561]]
	var off := []
	for entry: Array in table:
		var got := FieldBlock.radius_for(entry[0], roster)
		if absf(got - float(entry[1])) > 0.002:
			off.append([entry[0], snappedf(got, 0.0001), entry[1]])
	check(off.is_empty() and absf(FieldBlock.radius_for({"ENG-01": 1}, roster) - FieldRulesScript.TAP_RADIUS) < 0.001,
		"the block radius of 8 armies is the server's blockRadius table (off: %s)" % [off])
	var riders: Array = []
	for k in 24:
		riders.append({"id": "ENG-06", "index": k, "mounted": true, "ranged": false})
	var tight := FieldBlock.layout(riders, 1.0)
	var files := 0
	for p: Vector2 in tight.block:
		if is_equal_approx(p.y, (tight.block[0] as Vector2).y):
			files += 1
	check(files >= 4 and files <= 7, "24 riders stand %d abreast (about √24)" % files)


## The standing block: centred on its spot, square-ish (about √n wide), facing the way it marched.
func standing_block(id: String) -> void:
	var feet := footprints(id)
	var army := row(id)
	if feet.size() < 4 or not (army.get("fieldPoint") is Dictionary):
		check(false, "standing: the block is drawn (%d)" % feet.size())
		return
	var spot := Vector2(float(army.fieldPoint.x), float(army.fieldPoint.z))
	var centre := Vector2.ZERO
	var forward := Vector2.ZERO
	for f: Array in feet:
		centre += f[0]
		forward += f[1]
	centre /= feet.size()
	forward = forward.normalized()
	var across := forward.orthogonal()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	var reach := 0.0
	for f: Array in feet:
		var d: Vector2 = f[0] - centre
		var q := Vector2(d.dot(across), d.dot(forward))
		lo = lo.min(q)
		hi = hi.max(q)
		var fw: Vector2 = f[1]
		var hf: Vector2 = f[2]
		for corner: Vector2 in [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]:
			var tip: Vector2 = (f[0] as Vector2) + fw.orthogonal() * hf.x * corner.x + fw * hf.y * corner.y
			reach = maxf(reach, tip.distance_to(spot))
	var size := hi - lo
	# the way it came over the last ~6 m of the route drawn (the server's grid route zigzags step by step)
	var heading := forward
	var drawn: PackedVector3Array = stage().army_routes.get(id, {}).get("points", PackedVector3Array())
	if drawn.size() > 1:
		var end := Vector2(drawn[-1].x, drawn[-1].z)
		var back := end
		for k in range(drawn.size() - 2, -1, -1):
			back = Vector2(drawn[k].x, drawn[k].z)
			if back.distance_to(end) >= 6.0:
				break
		heading = (end - back).normalized()
	notes.standing_block = {"soldiers": feet.size(), "width_m": snappedf(size.x, 0.01), "depth_m": snappedf(size.y, 0.01),
		"centre_off_spot_m": snappedf(centre.distance_to(spot), 0.01), "reach_m": snappedf(reach, 0.01)}
	check(centre.distance_to(spot) <= 1.6, "standing: the block is centred on its spot (%.2f m off)" % centre.distance_to(spot))
	check(size.x >= 2.0 and size.x / maxf(0.5, size.y) >= 0.45 and size.x / maxf(0.5, size.y) <= 2.6,
		"standing: a compact block %.1f m wide, %.1f m deep (%d soldiers)" % [size.x, size.y, feet.size()])
	check(forward.dot(heading) > 0.8, "standing: it faces the way it marched (%.2f)" % forward.dot(heading))
	check(reach <= FieldBlock.BLOCK_RADIUS + 0.35, "standing: every soldier within %.2f m of the spot (≤ BLOCK_RADIUS)" % reach)


## The models' bodies (meshes in each soldier's own frame) fit the layout's (FieldBlock FOOT_BODY / RIDER_BODY).
func body_sizes(id: String) -> void:
	var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
	var riders: Dictionary = stage().army_routes.get(id, {}).get("field_block", {}).get("riders", {})
	if actor == null:
		return
	var measured := {}
	for unit: Node in actor.get_children():
		if not (unit is Node3D) or unit.name == &"Ferry":
			continue
		var mounted := riders.has(String(unit.name))
		var kind := "rider" if mounted else "foot"
		if measured.has(kind):
			continue
		var body := unit as Node3D
		var inverse := body.global_transform.affine_inverse()
		var box := AABB()
		var first := true
		for mesh: Node in body.find_children("*", "MeshInstance3D", true, false):
			var m := mesh as MeshInstance3D
			if m.mesh == null:
				continue
			var local := (inverse * m.global_transform) * m.get_aabb()
			box = local if first else box.merge(local)
			first = false
		if not first:
			measured[kind] = Vector2(box.size.x, box.size.z) * body.global_basis.get_scale().x
	var fits := true
	for kind: String in measured:
		var span: Vector2 = measured[kind]
		var spacing: Vector2 = FieldBlock.RIDER if kind == "rider" else FieldBlock.FOOT
		notes["body_" + kind] = {"across_m": snappedf(span.x, 0.01), "along_m": snappedf(span.y, 0.01)}
		# the bounds with weapon and shield: neighbours a file and a rank apart never touch
		fits = fits and span.x <= spacing.x and span.y <= spacing.y
	check(measured.size() == 2 and fits, "the models (with weapons and shields) fit the block's spacing: %s within foot %s, riders %s" % [measured, FieldBlock.FOOT, FieldBlock.RIDER])


## Rendered: `count` stills spread over the rest of an army's walk, the clock held and stepped 100 ms a frame.
func walk_sequence(id: String, label: String, count: int) -> void:
	if not rendered():
		return
	var army := row(id)
	if army.is_empty():
		return
	var end := float(army.arrivesAt)
	virtual = game.server_time()
	var step_ms := maxf(200.0, (end - virtual) / count)
	for i in count:
		var until := minf(virtual + step_ms, end + 400.0)
		while virtual < until:
			virtual += 100.0
			await step()
			if fm.shapes.has(id):
				var c: Vector3 = fm.shapes[id].center
				stage().target = Vector3(c.x, stage().target.y, c.z)
		await shot("%s_%02d" % [label, i])
	virtual = -1.0
	game.poll = 0.0


## Rendered: from the press, the gate every 0.25 s for 2 s (the clock held from the press and stepped).
func press_sequence(id: String, label: String) -> void:
	if not rendered():
		return
	var pressed: float = float(notes.get("first_soldier_" + label.trim_prefix("v_"), {}).get("pressed_ms", 0))
	var army := row(id)
	if pressed <= 0.0 or army.is_empty():
		return
	var cross := path_crossing(army.get("path", []))
	# the clock back to the press first (a rendered frame is slow: the army was already out on the real one)
	virtual = pressed
	await frames(2)
	if cross != Vector2.INF:
		await look_at(stage().ground_point(Vector3(cross.x, 0, cross.y)), 30.0)
	virtual = pressed
	await frames(2)
	for i in 9:
		var until := pressed + i * 250.0
		while virtual < until:
			virtual += 50.0
			game.followed_army = ""
			await step()
		await step()
		await shot("%s_%04dms" % [label, roundi(virtual - pressed)])
	virtual = -1.0
	game.poll = 0.0


## A march called home as soon as it is out (frees its slot): its way home ends at a gate's field point.
func call_home(id: String) -> void:
	var shape: Dictionary = fm.shapes.get(id, {})
	if not shape.is_empty():
		await look_at(shape.center, 40.0)
	await fm.recall(id)
	await wait_until(func(): return row(id).get("status") == "returning", 8.0)
	var way: Array = row(id).get("returnPath", [])
	if not way.is_empty():
		var end := Vector3(float(way[-1].x), 0, float(way[-1].z))
		check(field_point_gate(Vector2(end.x, end.z), fm.radius_of(row(id))) >= 0, "called home at once: the way home ends at a gate's field point (%.2f m beyond the wall line)" % offset(end))
	var gone := func() -> bool:
		var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		return not fm.rows.has(id) and (actor == null or not actor.visible)
	var home := await sample(id, gone, 60.0, "called_home", false, true)
	check(home.inside == 0 and home.overlaps == 0, "called home at once: 0 inside the wall, no overlaps (%d drawn, %d inside, %d pairs)" % [home.drawn, home.inside, home.overlaps])
	check(home.slot_over == 0, "called home at once: a block all the way (worst %.2f m from a place in it)" % home.slot_worst)


## Round 2 (item 2): a move from one side of the town to the other never goes through it (Town Hall III).
func around_town() -> void:
	fm._refresh_rules()
	var w = stage().walls
	var units := {"ENG-01": 30, "ENG-06": 6}
	var r: float = FieldBlock.radius_for(units, game.data.get("englishRoster", []))
	var spots: Array = []
	for x in range(-52, 53, 4):
		for z in range(-52, 53, 4):
			var q := Vector2(x + 0.37, z + 0.29)
			if fm.rules.check(q, "", r) == "" and q.x < fm.rules.RiverShape.center(q.y):
				spots.append(q)
	# round 4: spots the server also finds a way to from a gate for this block (the far side of a narrow band
	# by the wall may have none)
	await test_post("/test/army", {"units": units})
	await refresh()
	var wall_plan: Dictionary = game.march_wall()
	var reachable: Array = []
	for q: Vector2 in spots:
		var quote: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview",
			{"point": {"x": snappedf(q.x, 0.01), "z": snappedf(q.y, 0.01)}, "map": "city", "units": units, "wall": wall_plan})
		if str(quote.get("error", "")).is_empty() and not quote.is_empty():
			reachable.append(q)
	notes.around_town_reachable = [reachable.size(), spots.size()]
	spots = reachable
	var best := []
	var best_d := INF
	for a: Vector2 in spots:
		for b: Vector2 in spots:
			var turn := absf(fposmod(atan2(b.y - w.center.y, b.x - w.center.x) - atan2(a.y - w.center.y, a.x - w.center.x), TAU) - PI)
			if turn < best_d:
				best_d = turn
				best = [a, b]
	if not check(best.size() == 2 and best_d < 0.6, "hall III: two open spots on opposite sides of the town (%.2f rad off)" % best_d):
		await test_post("/test/hall?level=5")
		await refresh()
		return
	var sent := await send_from_card(best[0], units, "hall3", false)
	var id: String = sent.get("id", "")
	if id.is_empty():
		await test_post("/test/hall?level=5")
		await refresh()
		return
	await wait_until(func(): return fm.rows.get(id, {}).get("status") == "stationed", 60.0)
	var far: Vector3 = stage().ground_point(Vector3(best[1].x, 0, best[1].y))
	var straight := false
	for k in 21:
		var q: Vector2 = (best[0] as Vector2).lerp(best[1], k / 20.0)
		straight = straight or fm.rules.wall_offset(q) < 0.0
	check(straight, "hall III: the straight way between the spots crosses the town")
	var shape: Dictionary = fm.shapes.get(id, {})
	if not shape.is_empty():
		await look_at(shape.center, 48.0)
	fm.move(id, far)
	await wait_until(func(): return Vector2(float(row(id).get("fieldPoint", {}).get("x", 0)), float(row(id).get("fieldPoint", {}).get("z", 0))).distance_to(best[1]) < 0.6, 10.0)
	await frames(3)
	var army := row(id)
	var path: Array = army.get("path", [])
	var least := INF
	for i in range(1, path.size()):
		var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
		var b := Vector2(float(path[i].x), float(path[i].z))
		var n := maxi(1, ceili(a.distance_to(b) * 2.0))
		for k in n + 1:
			var q := a.lerp(b, float(k) / n)
			least = minf(least, offset(Vector3(q.x, 0, q.y)))
	notes.around_town = {"from": [snappedf(best[0].x, 0.1), snappedf(best[0].y, 0.1)], "to": [snappedf(best[1].x, 0.1), snappedf(best[1].y, 0.1)],
		"path": path.map(func(p): return [snappedf(float(p.x), 0.1), snappedf(float(p.z), 0.1)]), "nearest_wall_m": snappedf(least, 0.01),
		"travel_ms": float(army.get("arrivesAt", 0)) - float(army.get("startsAt", 0))}
	check(path.size() > 2 and least >= 2.0, "hall III: the server's route goes round the outside of the wall (nearest %.2f m beyond the line)" % least)
	# The route drawn is the server's: every point of each lies on the other.
	var cache: Dictionary = stage().army_routes.get(id, {})
	var drawn: PackedVector3Array = cache.get("server_route", {}).get("points", PackedVector3Array())
	var worst := 0.0
	for p: Dictionary in path:
		var q := Vector2(float(p.x), float(p.z))
		var gap := INF
		for k in range(1, drawn.size()):
			gap = minf(gap, Geometry2D.get_closest_point_to_segment(q, Vector2(drawn[k - 1].x, drawn[k - 1].z), Vector2(drawn[k].x, drawn[k].z)).distance_to(q))
		worst = maxf(worst, gap)
	check(drawn.size() > 1 and worst <= 0.3, "hall III: the route drawn is the server's (worst %.2f m)" % worst)
	if rendered():
		await walk_sequence(id, "around_town", 10)
	var arrived := func() -> bool: return fm.rows.get(id, {}).get("status") == "stationed"
	var walk := await sample(id, arrived, 120.0, "around_town")
	check(walk.inside == 0 and walk.gaps == 0 and walk.seen_frames > 0,
		"hall III: the army is seen on every frame of the way round (%d frames seen, %d unseen, %d soldier-frames inside)" % [walk.seen_frames, walk.gaps, walk.inside])
	check(walk.overlaps == 0, "hall III: no two soldiers overlap on the way round (%d pairs)" % walk.overlaps)
	check(walk.marks_frames > 0 and walk.marks_missing == 0, "hall III: the ring and the arrows on every frame of the way round (%d frames, %d without)" % [walk.marks_frames, walk.marks_missing])
	await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 90.0)
	await test_post("/test/hall?level=5")
	await refresh()
	await frames(20)


# ------------------------------------------------------------------ round 3

## R3.6: called home as soon as the first soldiers are out of the gate, the soldiers turn about where they
## stand (each turns at least 150°, none walks more than ABOUT_STILL m meanwhile), then walk home.
const ABOUT_STILL := 0.9
func early_recall() -> void:
	var sent := await send_from_card(Vector2(30, 52), {"ENG-01": 20}, "early_recall", false)
	var id: String = sent.get("id", "")
	if not check(not id.is_empty(), "an army to call home very early"):
		return
	await wait_until(func(): return stage().army_routes.has(id), 10.0)
	await look_at(crossing(id, false), 36.0)
	# about half the soldiers out of the gate
	var half_out := func() -> bool:
		var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		if actor == null:
			return false
		var shown := 0
		var total := 0
		for unit: Node in actor.get_children():
			if unit is Node3D and unit.name != &"Ferry":
				total += 1
				if (unit as Node3D).visible and float(unit.get_meta("fm_alpha", 1.0)) >= 0.9:
					shown += 1
		return total > 0 and shown * 2 >= total
	await wait_until(half_out, 20.0)
	var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
	var before := {}
	for unit: Node in actor.get_children():
		if unit is Node3D and unit.name != &"Ferry" and (unit as Node3D).visible:
			var z := (unit as Node3D).global_basis.z
			before[String(unit.name)] = [atan2(z.x, z.z), (unit as Node3D).global_position]
	fm.recall(id)
	await wait_until(func(): return row(id).get("status") == "returning", 8.0)
	# the first frame on the way home: where each soldier stands when he starts to turn
	await step()
	actor = stage().actors.get_node_or_null(NodePath(id)) as Node3D
	if actor != null:
		for unit: Node in actor.get_children():
			if before.has(String(unit.name)):
				before[String(unit.name)][1] = (unit as Node3D).global_position
	# follow each soldier who was out: his heading turned so far, how far he walked while turning
	var turned := {}
	var walked := {}
	var last_yaw := {}
	var started: float = game.server_time()
	var rendered_frames := 0
	while game.server_time() - started < FieldBlock.ABOUT_HOLD_MS + 250.0:
		await step()
		if rendered() and rendered_frames < 8 and Engine.get_process_frames() % 2 == 0:
			await shot("early_recall_%02d" % rendered_frames)
			rendered_frames += 1
		actor = stage().actors.get_node_or_null(NodePath(id)) as Node3D
		if actor == null:
			break
		for unit: Node in actor.get_children():
			var key := String(unit.name)
			if not before.has(key) or not (unit as Node3D).visible:
				continue
			var z := (unit as Node3D).global_basis.z
			var yaw := atan2(z.x, z.z)
			var prior: float = last_yaw.get(key, before[key][0])
			turned[key] = float(turned.get(key, 0.0)) + angle_difference(prior, yaw)
			last_yaw[key] = yaw
			var moved: float = Vector2((unit as Node3D).global_position.x - before[key][1].x, (unit as Node3D).global_position.z - before[key][1].z).length()
			if game.server_time() - started <= FieldBlock.ABOUT_HOLD_MS:
				walked[key] = maxf(float(walked.get(key, 0.0)), moved)
	var angles: Array = turned.values().map(func(v: float) -> float: return absf(v))
	angles.sort()
	var steps: Array = walked.values()
	steps.sort()
	var least := float(angles[0]) if not angles.is_empty() else 0.0
	var most_walked := float(steps[-1]) if not steps.is_empty() else INF
	notes.early_recall = {"soldiers": angles.size(), "least_turn_deg": roundi(rad_to_deg(least)), "median_turn_deg": roundi(rad_to_deg(float(angles[angles.size() / 2]))) if not angles.is_empty() else -1,
		"most_walked_while_turning_m": snappedf(most_walked, 0.01)}
	check(angles.size() >= 3 and least >= deg_to_rad(150.0), "called home very early: each soldier out of the gate turns about where he stands (%d soldiers, least %.0f°)" % [angles.size(), rad_to_deg(least)])
	check(most_walked <= ABOUT_STILL, "called home very early: no soldier walks more than %.1f m while he turns (%.2f m)" % [ABOUT_STILL, most_walked])
	var gone := func() -> bool:
		var a := stage().actors.get_node_or_null(NodePath(id)) as Node3D
		return not fm.rows.has(id) and (a == null or not a.visible)
	var home := await sample(id, gone, 60.0, "early_recall")
	check(home.inside == 0 and home.overlaps == 0, "called home very early: 0 inside the wall, no overlaps on the way back (%d, %d pairs)" % [home.inside, home.overlaps])


## R3.4: at Town Hall V the wall touches the map's west edge: a move from the north-west to the south-west has
## no way round, so the server's route crosses the town. The army fades out at one gate and in at the other
## (no soldier pops), none is drawn inside, and the flag and the line stay on the ground all the way.
func through_town() -> void:
	# the forest round the town unexplored: only the city map's square is seen (no way round to the west)
	await test_post("/test/fog?explored=none")
	await test_post("/test/army", {"units": {"ENG-01": 40, "ENG-02": 40, "ENG-03": 40, "ENG-04": 20, "ENG-06": 20}})
	await refresh()
	await frames(20)
	fm._refresh_rules()
	var units := {"ENG-01": 10}
	var r: float = FieldBlock.radius_for(units, game.data.get("englishRoster", []))
	var pick := func(near: Vector2) -> Vector2:
		var best := Vector2.INF
		for x in range(-54, 55, 2):
			for z in range(-54, 55, 2):
				var q := Vector2(x, z)
				if fm.rules.check(q, "", r) == "" and q.distance_to(near) < best.distance_to(near):
					best = q
		return best
	var a: Vector2 = pick.call(Vector2(-51, -47))
	var b: Vector2 = pick.call(Vector2(-51, 47))
	if not check(a != Vector2.INF and b != Vector2.INF and a.distance_to(b) > 40.0, "hall V: spots north-west and south-west of the town (%s, %s)" % [a, b]):
		return
	var sent := await send_from_card(a, units, "through_town", false)
	var id: String = sent.get("id", "")
	if id.is_empty():
		return
	await wait_until(func(): return fm.rows.get(id, {}).get("status") == "stationed", 60.0)
	var shape: Dictionary = fm.shapes.get(id, {})
	if not shape.is_empty():
		await look_at(shape.center, 52.0)
	fm.move(id, stage().ground_point(Vector3(b.x, 0, b.y)))
	await wait_until(func(): return Vector2(float(row(id).get("fieldPoint", {}).get("x", 0)), float(row(id).get("fieldPoint", {}).get("z", 0))).distance_to(b) < 0.6, 10.0)
	var path: Array = row(id).get("path", [])
	var hidden: Variant = row(id).get("hidden")
	var inside := false
	for k in range(1, path.size()):
		var mid := Vector3((float(path[k - 1].x) + float(path[k].x)) * 0.5, 0, (float(path[k - 1].z) + float(path[k].z)) * 0.5)
		inside = inside or offset(mid) < 0.0
	notes.through_town = {"from": [a.x, a.y], "to": [b.x, b.y], "path_points": path.size(), "crosses_town": inside, "hidden": hidden}
	check(inside and hidden is Array and hidden.size() == 2, "hall V: with no way round, the server's route crosses the town unseen between two gates' field points (hidden %s)" % [hidden])
	await frames(3)
	if rendered():
		await walk_sequence(id, "through_town", 12)
	var arrived := func() -> bool: return row(id).get("status") == "stationed" and fm.rows.get(id, {}).get("status") == "stationed"
	var walk := await sample(id, arrived, 120.0, "through_town", false, true)
	check(walk.inside == 0, "through the town: 0 soldier-frames drawn inside the wall (%d)" % walk.inside)
	check(walk.outs.size() > 0 and walk.ramps.size() > 0, "through the town: soldiers fade out at one gate and in at the other (%d out, %d in)" % [walk.outs.size(), walk.ramps.size()])
	check(float(walk.alpha_jump) <= 0.35, "through the town: no soldier pops (largest alpha step %.2f a frame)" % walk.alpha_jump)
	check(walk.marks_frames > 0 and walk.marks_missing == 0, "through the town: the flag and the line on every frame (%d frames, %d without)" % [walk.marks_frames, walk.marks_missing])
	await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 90.0)


const NO_WAY := "Сюда нет пути"


## R4.2: Town Hall V with the forest explored: the known land round the town is the field. The device's verdict
## is the server's there; an army marches out to it, is dragged there with the mouse and by touch, and walks as a
## block clear of every trunk and rock; the field reaches the fog clouds' clear half less 10 m (±114 m).
func known_land() -> void:
	await test_post("/test/fog?explored=all")
	await test_post("/test/army", {"units": {"ENG-01": 60, "ENG-06": 20}})
	await refresh()
	await frames(20)
	fm._refresh_rules()
	var roster: Array = game.data.get("englishRoster", [])
	check(fm.rules.seen(90.0, -90.0) and fm.rules.seen(-100.0, 100.0), "explored: the fog cells the server sends are seen beyond the city map")
	# open ground on the device's rules (2 m grid): the city map, the land beyond it
	var area := {}
	for label: String in ["tap", "spear30", "knights20"]:
		var units: Dictionary = {"tap": {"ENG-01": 1}, "spear30": {"ENG-01": 30}, "knights20": {"ENG-06": 20}}[label]
		var r := FieldBlock.radius_for(units, roster)
		var inner := 0
		var outer := 0
		for x in range(-112, 113, 2):
			for z in range(-112, 113, 2):
				if fm.rules.check(Vector2(x + 0.37, z + 0.29), "", r) == "":
					if maxf(absf(x), absf(z)) <= 54:
						inner += 4
					else:
						outer += 4
		area[label] = {"city_map_m2": inner, "beyond_m2": outer}
	notes.known_land_hall5 = area
	check(int(area.spear30.beyond_m2) >= 1000, "hall V, explored: open ground for 30 spearmen beyond the city map (%d m², on the city map %d m²)" % [area.spear30.beyond_m2, area.spear30.city_map_m2])
	# the device and the server agree out there (trees and rocks of the forest layer, the fog, the edge)
	var wall: Dictionary = game.march_wall()
	var tried := 0
	var differ := 0
	var no_way_far := 0
	var off: Array = []
	for units: Dictionary in [{"ENG-01": 1}, {"ENG-01": 30}]:
		var r := FieldBlock.radius_for(units, roster)
		for k in 48:
			var a := TAU * k / 48.0
			for dist: float in [62.0, 78.0, 95.0, 110.0]:
				var q := Vector2(snappedf(cos(a) * dist, 0.01), snappedf(sin(a) * dist, 0.01))
				var local: String = fm.verdict(q, units)  # round 5: the way there included
				var answer: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview", {"point": {"x": q.x, "z": q.y}, "map": "city", "units": units, "wall": wall})
				var server: String = str(answer.get("error", ""))
				tried += 1
				if local == NO_WAY:
					no_way_far += 1
				if Lang.t(local) != server:
					differ += 1
					if off.size() < 6:
						off.append([units, q, local, server])
	notes.known_land_parity = {"tried": tried, "differ": differ, "no_way": no_way_far, "examples": str(off)}
	check(differ == 0, "the device's whole verdict is the server's at %d points of the known land (%d differ %s; %d with no way to them)" % [tried, differ, off, no_way_far])
	# march out there, drag there (mouse, then touch), home
	var sent := await send_from_card(Vector2(80, -40), {"ENG-01": 30}, "known_land", false, 110)
	var id: String = sent.get("id", "")
	if id.is_empty():
		return
	var arrived := func() -> bool: return row(id).get("status") == "stationed" and fm.rows.get(id, {}).get("status") == "stationed"
	await wait_until(func(): return stage().army_routes.has(id), 10.0)
	var walk := await sample(id, arrived, 120.0, "known_land_out")
	check(walk.inside == 0 and walk.overlaps == 0 and walk.slot_over == 0, "the known land: out as a block, 0 inside, no overlaps (%d, %d pairs, worst %.2f m off a place)" % [walk.inside, walk.overlaps, walk.slot_worst])
	await shot("known_land_standing")
	for use_mouse in [true, false]:
		var shape: Dictionary = fm.shapes.get(id, {})
		if shape.is_empty():
			break
		var c := Vector2(shape.center.x, shape.center.z)
		var to := find_spot(c + c.normalized().orthogonal() * (14.0 if use_mouse else -14.0), 5.0, id, [c], false, -1.0, 110)
		if not check(to != Vector3.INF and to.distance_to(Vector3(c.x, to.y, c.y)) < 40.0, "a spot nearby in the known land to drag to (%s)" % to):
			break
		await look_at(Vector3((c.x + to.x) * 0.5, 0, (c.y + to.z) * 0.5), 48.0)
		var label := "known_land_mouse" if use_mouse else "known_land_touch"
		if await drag_army(id, to, label, use_mouse):
			var moved := await sample(id, arrived, 120.0, label)
			check(moved.inside == 0 and moved.overlaps == 0 and moved.slot_over == 0, "%s: a block to the new spot (%d pairs, worst %.2f m off a place)" % [label, moved.overlaps, moved.slot_worst])
	await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 120.0)
	await test_post("/test/fog?explored=none")
	await refresh()
	await frames(10)
	# unexplored again: the same spot beyond the city map is refused on both sides, «Местность не разведана»
	fm._refresh_rules()
	var q := Vector2(snappedf(cos(0.6) * 85.0, 0.01), snappedf(sin(0.6) * 85.0, 0.01))
	var answer: Dictionary = await game.request("march-preview" if game.loopback else "native/game/march-preview", {"point": {"x": q.x, "z": q.y}, "map": "city", "units": {"ENG-01": 1}, "wall": wall})
	check(fm.rules.check(q) == fm.rules.FOG and str(answer.get("error", "")) == Lang.t(fm.rules.FOG), "unexplored: the device and the server say «%s» / «%s»" % [fm.rules.check(q), answer.get("error", "")])


## R3.1 / R3.7 over every field walk sampled (out, drag, move, round, home, recall, through the town).
func round3_checks() -> void:
	var hits := 0
	var unready := 0
	var frames_checked := 0
	var wall := INF
	var hug := INF
	for label: String in round3:
		if label.begins_with("hunt"):
			continue
		var m: Dictionary = round3[label]
		hits += int(m.solid_soldier_frames)
		frames_checked += int(m.frames_checked)
		unready += int(m.frames_without_solids)
		if float(m.min_soldier_to_wall_m) >= 0.0:
			wall = minf(wall, float(m.min_soldier_to_wall_m))
		if float(m.route_min_wall_m) >= 0.0:
			hug = minf(hug, float(m.route_min_wall_m))
	notes.round3 = round3
	check(frames_checked > 200 and hits == 0, "R3.7: no soldier's footprint in a trunk, a lot or the wall on any frame of %d walks (%d soldier-frames; %d frames checked, %d before the solids were ready)" % [round3.size(), hits, frames_checked, unready])
	check(wall >= WALL_KEEP, "R3.1: outside the gate zones no soldier comes nearer the wall line than %.1f m (%.2f m)" % [WALL_KEEP, wall])
	check(hug >= ROUTE_KEEP, "R3.1: outside the gate and end zones no point of a drawn route is within %.1f m of the wall line (%.2f m)" % [ROUTE_KEEP, hug])
	var off_slot := 0
	var walking := 0
	for label: String in round3:
		if not label.begins_with("hunt"):
			off_slot += int(round3[label].get("soldier_frames_off_slot", 0))
			walking += int(round3[label].get("walking_frames", 0))
	check(walking > 200 and off_slot == 0, "R4.1: on %d walking frames of every walk no soldier is more than %.1f m from his place in the block (%d soldier-frames)" % [walking, SLOT_KEEP, off_slot])


# ------------------------------------------------------------------ round 5

func preview_of(q: Vector2, units: Dictionary, wall: Dictionary) -> Dictionary:
	var body := {"point": {"x": q.x, "z": q.y}, "map": "city", "units": units}
	if not wall.is_empty():
		body.wall = wall
	return await game.request("march-preview" if game.loopback else "native/game/march-preview", body)


## Round 5 at Town Hall V, the forest explored: R5.1 the tap sweep and «Сюда нет пути» on the marker and the pin,
## R5.2 a walk that narrows in a tight lane, R5.3 the beasts off the gates and off the armies.
func round5_checks() -> void:
	await test_post("/test/hall?level=5")
	await test_post("/test/fog?explored=all")
	await test_post("/test/army", {"units": {"ENG-01": 60, "ENG-06": 24, "ENG-02": 20}})
	await refresh()
	await frames(40)
	await clear_modals()
	await reach_sweep()
	await no_way_marks()
	await narrow_walk()
	await beasts_round5()


## R5.1: random taps on the known land: wherever the device offers «Марш» (the card: a block narrowed to three
## files, the smallest party's gates) the server takes a march of one soldier there, and wherever the troop
## window lets a party go (its spot rules and its way) the server takes that party.
const SWEEP_TAPS := 300
func reach_sweep() -> void:
	fm._refresh_rules()
	var wall: Dictionary = game.march_wall()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1035
	var parties := [{"ENG-01": 30}, {"ENG-06": 20}, {"ENG-01": 10, "ENG-06": 5}, {"ENG-01": 3}]
	var taps := 0
	var card_offered := 0
	var card_ok := 0
	var window_offered := 0
	var window_ok := 0
	var no_way := 0
	var refused: Array = []
	var started := Time.get_ticks_msec()
	while taps < SWEEP_TAPS:
		var q := Vector2(snappedf(rng.randf_range(-112.0, 112.0), 0.01), snappedf(rng.randf_range(-112.0, 112.0), 0.01))
		if not fm.rules.field_tap(q):
			continue
		taps += 1
		var card: String = fm.card_verdict(q)
		if card == NO_WAY:
			no_way += 1
		if not card.is_empty():
			continue
		card_offered += 1
		var answer: Dictionary = await preview_of(q, {"ENG-01": 1}, wall)
		if str(answer.get("error", "")).is_empty():
			card_ok += 1
		elif refused.size() < 8:
			refused.append(["card", q, answer.get("error")])
		for party: Dictionary in parties:
			if not fm.verdict(q, party).is_empty():
				continue
			window_offered += 1
			var a2: Dictionary = await preview_of(q, party, wall)
			if str(a2.get("error", "")).is_empty():
				window_ok += 1
			elif refused.size() < 8:
				refused.append([party, q, a2.get("error")])
	notes.reach_sweep = {"taps": taps, "card_offered": card_offered, "card_taken": card_ok, "window_offered": window_offered,
		"window_taken": window_ok, "card_no_way": no_way, "refused": str(refused), "seconds": (Time.get_ticks_msec() - started) / 1000.0,
		"reach_builds": fm.stats.reach_builds, "reach_ms_last": fm.stats.reach_ms}
	check(card_offered >= 40 and card_ok * 100 >= card_offered * 99, "R5.1: %d random taps on the known land: «Марш» offered on %d, the server takes %d (%.1f %%; %d «%s» at once) %s" % [taps, card_offered, card_ok, 100.0 * card_ok / maxi(1, card_offered), no_way, NO_WAY, refused])
	check(window_offered >= 60 and window_ok * 100 >= window_offered * 99, "R5.1: the troop window lets %d parties go there, the server takes %d (%.1f %%)" % [window_offered, window_ok, 100.0 * window_ok / maxi(1, window_offered)])


## R5.1: a spot an army can stand on but not walk to: the red marker says «Сюда нет пути» at once (no card), and
## an army dragged there gets a red pin with it and is not sent; the server says the same.
func no_way_marks() -> void:
	fm._refresh_rules()
	var spot := Vector3.INF
	for x in range(-110, 111, 2):
		for z in range(-110, 111, 2):
			var q := Vector2(x + 0.37, z + 0.29)
			if spot == Vector3.INF and fm.rules.check(q) == "" and fm.card_verdict(q) == NO_WAY and not near_creature(q) and not near_tree(q):
				spot = stage().ground_point(Vector3(q.x, 0.0, q.y))
	if not check(spot != Vector3.INF, "R5.1: a spot the block can stand on with no way to it (hall V)"):
		return
	await look_at(spot, 40.0)
	await clear_modals()
	fm.tap_ground(screen(spot))
	await frames(2)
	check(not fm.overlay.card.visible and fm.ground.tap_mark.visible and str(fm.overlay.tag.get("text", "")) == Lang.t(NO_WAY),
		"R5.1: a tap there: a red marker «%s» at once, no card (%s)" % [Lang.t(NO_WAY), fm.overlay.tag.get("text", "")])
	var answer: Dictionary = await preview_of(Vector2(snappedf(spot.x, 0.01), snappedf(spot.z, 0.01)), {"ENG-01": 1}, game.march_wall())
	check(str(answer.get("error", "")) == Lang.t(NO_WAY), "R5.1: the server says the same (%s)" % answer.get("error", ""))
	await shot("r5_no_way_marker")
	notes.no_way_spot = [snappedf(spot.x, 0.01), snappedf(spot.z, 0.01)]
	fm.close_card()
	# This standing spot fits one soldier, but the only route skirts x = -112
	# and would put his body beyond the last visible fog cell.
	var edge := Vector2(-110, 0)
	var single := {"ENG-01": 1}
	var edge_quote := await preview_of(edge, single, game.march_wall())
	check(fm.rules.check(edge) == "" and fm.verdict(edge, single) == NO_WAY and str(edge_quote.get("error", "")) == Lang.t(NO_WAY),
		"R5.1: neither device nor server routes a soldier across the western edge")
	var beyond := Vector2(-115, 0)
	var beyond_quote := await preview_of(beyond, single, game.march_wall())
	check(fm.verdict(beyond, single) == FieldRulesScript.BLOCKED and str(beyond_quote.get("error", "")) == Lang.t(FieldRulesScript.BLOCKED),
		"R5.1: neither device nor server accepts a destination beyond the map")
	# A blocked tap for one soldier need not have a nearby blocked drop for
	# thirty. Start the drag test near an unreachable spot of its own size.
	var party := {"ENG-01": 30}
	var drag_near := Vector2.INF
	for x in range(-110, 111, 2):
		for z in range(-110, 111, 2):
			var q := Vector2(x + 0.37, z + 0.29)
			if fm.verdict(q, party) == NO_WAY:
				drag_near = q
				break
		if drag_near != Vector2.INF:
			break
	if not check(drag_near != Vector2.INF, "R5.1: a standing spot unreachable by 30 soldiers"):
		return
	notes.no_way_party = [drag_near.x, drag_near.y]
	var sent := await send_from_card(drag_near, party, "no_way_drag", false, 110)
	var id: String = sent.get("id", "")
	if id.is_empty():
		return
	await wait_until(func(): return row(id).get("status") == "stationed" and fm.rows.get(id, {}).get("status") == "stationed", 180.0)
	var fp: Dictionary = row(id).get("fieldPoint", {})
	await look_at(stage().ground_point(Vector3(float(fp.get("x", 0.0)), 0.0, float(fp.get("z", 0.0)))), 44.0)
	await frames(10)
	var shape: Dictionary = fm.shapes.get(id, {})
	if not check(not shape.is_empty(), "R5.1: the army stands for the drag (%s)" % row(id).get("status", "-")):
		await fm.recall(id)
		await wait_until(func(): return not fm.rows.has(id), 90.0)
		return
	var c := Vector2(shape.center.x, shape.center.z)
	var radius: float = fm.radius_of(fm.rows.get(id, {}))
	var target := Vector3.INF
	var best := INF
	for x in range(-110, 111, 2):
		for z in range(-110, 111, 2):
			var q := Vector2(x + 0.37, z + 0.29)
			if q.distance_to(c) > 45.0 or q.distance_to(c) > best or fm.rules.check(q, id, radius) != "":
				continue
			if fm.reach_drop(id, Vector3(q.x, 0.0, q.y)) == false:
				best = q.distance_to(c)
				target = stage().ground_point(Vector3(q.x, 0.0, q.y))
	if not check(target != Vector3.INF, "R5.1: a spot within 45 m it may stand on but not walk to"):
		await fm.recall(id)
		await wait_until(func(): return not fm.rows.has(id), 90.0)
		return
	notes.no_way_drop = [target.x, target.z]
	await look_at(Vector3((c.x + target.x) * 0.5, 0.0, (c.y + target.z) * 0.5), 48.0)
	var moves_before := int(fm.stats.moves)
	var from := screen(fm.shapes[id].center)
	var to := screen(target)
	touch(from, true)
	await step()
	for i in 12:
		drag_event(from.lerp(to, i / 12.0), from.lerp(to, (i + 1) / 12.0))
		await step()
	await frames(3)
	check(fm.dragging() and str(fm.grab.get("reason", "")) == NO_WAY and not fm.overlay.pin.is_empty() and not fm.overlay.pin.ok,
		"R5.1: dragged there: a red pin «%s» (%s)" % [Lang.t(NO_WAY), fm.grab.get("reason", "")])
	await shot("r5_no_way_pin")
	touch(to, false)
	await frames(5)
	check(int(fm.stats.moves) == moves_before, "R5.1: dropped there: no move is sent")
	var move := {"kind": "fieldMove", "armyId": id, "point": {"x": snappedf(target.x, 0.01), "z": snappedf(target.z, 0.01)}, "wall": game.march_wall()}
	var moved: Dictionary = await game.send_request("command", move, false, 10.0, "qa-r5-noway-%d" % Time.get_ticks_msec())
	check(str(moved.get("error", "")) == Lang.t(NO_WAY), "R5.1: the server refuses that move the same way (%s)" % moved.get("error", "ok"))
	await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 90.0)


## R5.2: an army of 30 spearmen to a spot whose way runs through a lane narrower than the whole block: it narrows
## (three files) there and widens after, every soldier in his place, none in a trunk or a rock.
func narrow_walk() -> void:
	fm._refresh_rules()
	var wall: Dictionary = game.march_wall()
	var units := {"ENG-01": 30}
	var shape: Dictionary = fm.shape_of(units)
	var half: float = float(FieldBlock.layout(FieldBlock.Formations.field_slots(units, game.data.get("englishRoster", [])), float(stage().unit_scale)).half_b)
	var best := Vector2.INF
	var best_tight := 0
	var tried := 0
	# a spot the narrow block reaches but the whole block would not (the reach maps of both widths)
	var wide_map = fm.reach_now(half + FieldBlock.NARROW_MARGIN)
	var exits: Array = fm.rules.gate_points(float(shape.r))
	for x in range(-100, 101, 4):
		for z in range(-100, 101, 4):
			var q := Vector2(x + 0.37, z + 0.29)
			if tried >= 40 or fm.verdict(q, units) != "" or wide_map == null or wide_map.reach_out(q.x, q.y, exits):
				continue
			tried += 1
			var answer: Dictionary = await preview_of(q, units, wall)
			var path: Array = answer.get("path", [])
			var tight := lane_tight(path, half, float(shape.r))
			if tight > best_tight:
				best_tight = tight
				best = q
	notes.narrow_lane = {"spots_tried": tried, "tight_samples": best_tight, "spot": [best.x, best.y] if best != Vector2.INF else []}
	if not check(best != Vector2.INF and best_tight >= 3, "R5.2: a way with a lane narrower than the whole block of 30 (%d samples of 0.5 m)" % best_tight):
		return
	var sent := await send_from_card(best, units, "narrow", false, 110)
	var id: String = sent.get("id", "")
	if id.is_empty():
		return
	await wait_until(func(): return stage().army_routes.has(id), 10.0)
	var arrived := func() -> bool: return row(id).get("status") == "stationed" and fm.rows.get(id, {}).get("status") == "stationed"
	var walk := await sample(id, arrived, 150.0, "narrow_lane")
	check(int(walk.get("narrow_frames", 0)) > 0, "R5.2: the block narrows in the lane (%d walking frames narrowed of %d)" % [int(walk.get("narrow_frames", 0)), walk.slot_frames])
	check(walk.slot_over == 0 and walk.solid_hits == 0 and walk.overlaps == 0, "R5.2: narrowing and widening again, every soldier in his place (worst %.2f m), none in a solid (%d), no two overlap (%d)" % [walk.slot_worst, walk.solid_hits, walk.overlaps])
	var fb: Dictionary = stage().army_routes.get(id, {}).get("field_block", {})
	check(float(fb.get("k", 1.0)) == 0.0, "R5.2: standing at its spot it is the whole block again (k %.2f)" % float(fb.get("k", 1.0)))
	await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 120.0)


## Samples (0.5 m) of a route where the room left by the solids and the wall is less than the whole block's half width.
func lane_tight(path: Array, half: float, r: float) -> int:
	if path.size() < 2 or fm.solids == null or fm.solids.cells.is_empty():
		return 0
	var pts: Array = path.map(func(q: Dictionary) -> Vector2: return Vector2(float(q.x), float(q.z)))
	var total := 0.0
	for i in range(1, pts.size()):
		total += (pts[i] as Vector2).distance_to(pts[i - 1])
	var count := 0
	var walked := 0.0
	for i in range(1, pts.size()):
		var a: Vector2 = pts[i - 1]
		var b: Vector2 = pts[i]
		var n := maxi(1, ceili(a.distance_to(b) / 0.5))
		for k in n:
			var q := a.lerp(b, float(k) / n)
			var u := walked + a.distance_to(q)
			if u <= r or u >= total - r:
				continue
			var room := minf(fm.rules.wall_offset(q) - FieldBlock.NARROW_WALL, fm.solids.clearance(q, half + 1.0) - FieldBlock.NARROW_MARGIN)
			if room < half:
				count += 1
		walked += a.distance_to(b)
	return count


## R5.3: the beasts' lairs and patrols keep LAIR_GATE_KEEP off every gate's field point and its approach (the
## server moved them once it knew the gates; they walked there), and a beast whose patrol a field army crosses
## waits for it: no beast's body overlaps a soldier on any frame sampled.
const LAIR_GATE_KEEP := 10.9
const GATE_APPROACH := 17.4
func beasts_round5() -> void:
	await refresh()
	var wait_end := 0.0
	for e: Dictionary in game.state.get("encounters", []):
		if e.get("relocate") is Dictionary:
			wait_end = maxf(wait_end, float(e.relocate.get("until", 0.0)))
	if wait_end > game.server_time():
		await wait_until(func(): return game.server_time() > wait_end + 500.0, 60.0)
	await refresh()
	await frames(10)
	var w = stage().walls
	var worst := INF
	var note := ""
	var lairs := 0
	for e: Dictionary in game.state.get("encounters", []):
		if str(e.get("map", "city")) != "city" or not (e.get("home") is Dictionary):
			continue
		lairs += 1
		var line: Array = [Vector2(float(e.home.x), float(e.home.z))]
		for q: Dictionary in e.get("patrol", []):
			line.append(Vector2(float(q.x), float(q.z)))
		for g: int in w.gates:
			var a: Vector2 = w.wall_point(g)
			var b: Vector2 = a + w.direction(g) * GATE_APPROACH
			for i in line.size():
				var gap := seg_gap(line[i], line[mini(i + 1, line.size() - 1)], a, b)
				if gap < worst:
					worst = gap
					note = "%s L%d to gate %d" % [e.get("species", "?"), int(e.get("level", 0)), g]
	notes.lairs_off_gates = {"lairs": lairs, "least_m": snappedf(worst, 0.01), "note": note}
	check(lairs > 0 and worst >= LAIR_GATE_KEEP - 0.3, "R5.3: every lair and patrol %.1f m or more off each gate's field point and approach (least %.2f m: %s)" % [LAIR_GATE_KEEP, worst, note])
	# a field army walking across a beast's patrol: the beast waits for it
	fm._refresh_rules()
	var wall: Dictionary = game.march_wall()
	var units := {"ENG-01": 30}
	var pick := Vector2.INF
	for e: Dictionary in game.state.get("encounters", []):
		if pick != Vector2.INF or str(e.get("map", "city")) != "city" or e.get("status") != "alive" or (e.get("patrol", []) as Array).size() < 3:
			continue
		var line: Array = (e.patrol as Array).map(func(q: Dictionary) -> Vector2: return Vector2(float(q.x), float(q.z)))
		var tried := 0
		for k in 36:
			var a := TAU * k / 36.0
			for dist: float in [14.0, 20.0, 26.0, 34.0, 44.0]:
				var q := (line[0] as Vector2) + Vector2(cos(a), sin(a)) * dist
				q = Vector2(snappedf(q.x, 0.01), snappedf(q.y, 0.01))
				if pick != Vector2.INF or tried >= 80 or fm.verdict(q, units) != "":
					continue
				tried += 1
				var answer: Dictionary = await preview_of(q, units, wall)
				var path: Array = answer.get("path", [])
				for i in range(1, path.size()):
					for j in range(1, line.size()):
						if Geometry2D.segment_intersects_segment(Vector2(float(path[i - 1].x), float(path[i - 1].z)), Vector2(float(path[i].x), float(path[i].z)), line[j - 1], line[j]) != null:
							pick = q
	notes.beast_crossing = [pick.x, pick.y] if pick != Vector2.INF else []
	if not check(pick != Vector2.INF, "R5.3: a field march whose way crosses a beast's patrol"):
		return
	var held_before := int(FieldBeasts.stats.held_frames)
	var hits_before := int(round5.beast_hits)
	var sent := await send_from_card(pick, units, "beast_crossing", false, 110)
	var id: String = sent.get("id", "")
	if id.is_empty():
		return
	await wait_until(func(): return stage().army_routes.has(id), 10.0)
	var arrived := func() -> bool: return row(id).get("status") == "stationed" and fm.rows.get(id, {}).get("status") == "stationed"
	await sample(id, arrived, 150.0, "beast_crossing")
	check(int(round5.beast_hits) == hits_before, "R5.3: across a beast's patrol, no beast's body overlaps a soldier (%d soldier-frames; the beasts waited %d frames)" % [int(round5.beast_hits) - hits_before, int(FieldBeasts.stats.held_frames) - held_before])
	await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 120.0)


func seg_gap(a: Vector2, b: Vector2, c: Vector2, d: Vector2) -> float:
	if a.distance_to(b) > 0.001 and c.distance_to(d) > 0.001 and Geometry2D.segment_intersects_segment(a, b, c, d) != null:
		return 0.0
	return minf(minf(Geometry2D.get_closest_point_to_segment(a, c, d).distance_to(a), Geometry2D.get_closest_point_to_segment(b, c, d).distance_to(b)),
		minf(Geometry2D.get_closest_point_to_segment(c, a, b).distance_to(c), Geometry2D.get_closest_point_to_segment(d, a, b).distance_to(d)))


## R5.3 over every frame sampled with a field army drawn.
func round5_summary() -> void:
	notes.round5 = {"beast_frames": round5.beast_frames, "beast_soldier_overlaps": round5.beast_hits, "beasts_held_frames": FieldBeasts.stats.held_frames,
		"beasts_relocating_frames": FieldBeasts.stats.relocate_frames}
	check(int(round5.beast_frames) > 200 and int(round5.beast_hits) == 0, "R5.3: on %d frames with field armies drawn no beast's body overlaps a soldier (%d soldier-frames)" % [round5.beast_frames, round5.beast_hits])


# ------------------------------------------------------------------ latency

func latency() -> void:
	game.reduced_motion = true
	var spot := find_spot(Vector2(10, 52))
	await look_at(spot)
	fm.tap_ground(screen(spot))
	check(fm.overlay.card.visible and is_equal_approx(fm.overlay.card.modulate.a, 1.0), "less motion: the card is there at once (alpha %.2f)" % fm.overlay.card.modulate.a)
	check(float(fm.ground.clock()) == 0.0, "less motion: the ground marks stand still (no pulse, no turning circle)")
	fm.close_card()
	game.reduced_motion = false
	notes.field_frame_usec = int(fm.stats.frame_usec)
	notes.field_armies_usec = int(fm.stats.armies_usec)


## Task #15 (round 13): the overlap seen once in the run of 2026-12-14 (after a drag of a walking army: two soldiers
## 0.52 m apart, the block turned about) looked for on purpose: N drags of a walking army at hall III, from five
## starts (three sides of the town), four mixes (foot only, foot and riders, foot and crossbows), at five moments of
## the walk (as soon as the whole block is out of the gate's fade — the moment of the failed run — and at 15, 30, 50
## and 70 % of the walk) and in five directions from its way (both sides, back, back-left, back-right: the turn about
## and the mirror), each sampled on every frame to the new spot.
func drag_sweep(count: int) -> void:
	var starts := [Vector2(6, 50), Vector2(50, 40), Vector2(-46, 54), Vector2(-52, 10), Vector2(30, 52)]
	var mixes := [{"ENG-01": 40, "ENG-06": 20}, {"ENG-01": 24}, {"ENG-01": 30, "ENG-06": 10}, {"ENG-02": 20, "ENG-03": 10}]
	var moments := [0.0, 0.15, 0.3, 0.5, 0.7]
	var turns := [PI / 2.0, -PI / 2.0, PI, 0.75 * PI, -0.75 * PI]
	var cases: Array = []
	var hits := 0
	for run in range(sweep_from, sweep_from + count):
		var i: int = sweep_case if sweep_case >= 0 else run
		var label := "sweep%d_%d" % [i, run]
		sweep_probe = {}
		var mix: Dictionary = mixes[(i / starts.size()) % mixes.size()]
		var moment: float = moments[i % moments.size()]
		var turn: float = turns[(i * 2 + i / moments.size()) % turns.size()]
		var sent := await send_from_card(starts[i % starts.size()], mix, label, false)
		var id: String = sent.get("id", "")
		if id.is_empty():
			continue
		await wait_until(func(): return stage().army_routes.has(id), 10.0)
		var ready := func() -> bool:
			var r := row(id)
			if r.get("status") != "outbound":
				return true
			if moment <= 0.0:
				var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
				if actor == null:
					return false
				for unit: Node in actor.get_children():
					if unit is Node3D and unit.name != &"Ferry" and (float(unit.get_meta("fm_alpha", 1.0)) < 1.0 or not (unit as Node3D).visible):
						return false
				return true
			var span := float(r.arrivesAt) - float(r.startsAt)
			return span > 0.0 and (game.server_time() - float(r.startsAt)) / span >= moment
		var before := await sample(id, ready, 40.0, label + "_out")
		var shape: Dictionary = fm.shapes.get(id, {})
		var army := row(id)
		if shape.is_empty() or army.get("status") != "outbound":
			cases.append({"case": i, "skipped": "arrived before the drag"})
			await home(id)
			continue
		var here := Vector2(shape.center.x, shape.center.z)
		var dest := Vector2(float(army.fieldPoint.x), float(army.fieldPoint.z))
		var way := (dest - here).normalized() if dest.distance_to(here) > 0.5 else Vector2(0, 1)
		var to := find_spot(here + way.rotated(turn) * 12.0, 5.0, id, [here, dest])
		if to == Vector3.INF or Vector2(to.x, to.z).distance_to(here) > 26.0:
			cases.append({"case": i, "skipped": "no spot within 26 m"})
			await home(id)
			continue
		await look_at(shape.center, 40.0)
		await drag_army(id, to, label)
		var arrived := func() -> bool: return fm.rows.get(id, {}).get("status") == "stationed"
		var rest := await sample(id, arrived, 40.0, label + "_moved")
		var fbo: Dictionary = stage().army_routes.get(id, {}).get("field_block", {})
		var row_case := {"case": i, "mix": mix, "moment": moment, "turn_deg": roundi(rad_to_deg(turn)), "overlaps_before": before.overlaps,
			"overlaps": rest.overlaps, "frames": rest.frames, "note": rest.get("overlap_note", ""), "mirror": fbo.get("mirror", false), "probe": sweep_probe,
			"relax_max_passes": rest.get("relax_max", 0), "relax_unsettled_frames": rest.get("relax_unsettled", 0), "armies_usec_max": rest.get("armies_usec_max", 0)}
		cases.append(row_case)
		if before.overlaps + rest.overlaps > 0:
			hits += 1
		print("SWEEP ", JSON.stringify(row_case))
		await home(id)
	notes.drag_sweep = cases
	var stat := func(v: PackedFloat32Array) -> Dictionary:
		var a := Array(v)
		a.sort()
		if a.is_empty():
			return {}
		return {"n": a.size(), "median": snappedf(a[a.size() / 2], 0.001), "p95": snappedf(a[int(a.size() * 0.95)], 0.001),
			"p99": snappedf(a[int(a.size() * 0.99)], 0.001), "worst": snappedf(a[-1], 0.001)}
	notes.sweep_timing = {"army_ms": stat.call(sweep_army_ms), "after_armies_us": stat.call(sweep_after_us), "relax_us": stat.call(sweep_relax_us), "relax_setup_us": stat.call(sweep_setup_us), "relax_passes_us": stat.call(sweep_pass_us),
		"overlap_frames": sweep_overlap_frames, "carry_frames": FieldBlock.carry_frames, "worst_passes_frame": sweep_worst}
	print("SWEEP_TIMING ", JSON.stringify(notes.sweep_timing))
	var done := cases.filter(func(c): return not c.has("skipped")).size()
	check(done >= count / 2, "drag sweep: %d of %d drags made" % [done, count])
	check(hits == 0, "drag sweep: no two soldiers overlap on any frame of %d drags (%d with an overlap)" % [done, hits])


func home(id: String) -> void:
	if not fm.rows.has(id):
		return
	if row(id).get("status") in ["outbound", "stationed"]:
		await fm.recall(id)
	await wait_until(func(): return not fm.rows.has(id), 60.0)
	await frames(5)


## Why a pair overlaps on this frame (task #15 sweep): their places, headings and distances to the nearest solid; whether
## one more relax() separates them (it did not converge) and what is left after it.
func overlap_probe(id: String, a: Array, b: Array) -> Dictionary:
	var actor := stage().actors.get_node_or_null(NodePath(id)) as Node3D
	var cache: Dictionary = stage().army_routes.get(id, {})
	var fbo: Dictionary = cache.get("field_block", {})
	var probe := {"a": a[3], "b": b[3], "pa": [snappedf(a[0].x, 0.01), snappedf(a[0].y, 0.01)], "pb": [snappedf(b[0].x, 0.01), snappedf(b[0].y, 0.01)],
		"heading_a": snappedf(rad_to_deg(atan2(a[1].x, a[1].y)), 0.1), "heading_b": snappedf(rad_to_deg(atan2(b[1].x, b[1].y)), 0.1),
		"about": fbo.has("about"), "turn": fbo.has("turn"), "mirror": fbo.get("mirror", false), "k": fbo.get("k", -1), "relaxed_this_frame": fm.stats.get("relaxed", -1)}
	if FieldBlock.solids != null and not FieldBlock.solids.cells.is_empty():
		probe.solid_a = snappedf(FieldBlock.solids.clearance(a[0], 3.0), 0.01)
		probe.solid_b = snappedf(FieldBlock.solids.clearance(b[0], 3.0), 0.01)
	if actor != null:
		var moved: int = FieldBlock.relax(actor, float(stage().unit_scale), fbo.get("riders", {}))
		var feet := footprints(id)
		var left := 0
		for i in feet.size():
			for j in range(i + 1, feet.size()):
				if rects_overlap(feet[i], feet[j]):
					left += 1
		probe.second_relax_moved = moved
		probe.overlaps_after_second_relax = left
	return probe
