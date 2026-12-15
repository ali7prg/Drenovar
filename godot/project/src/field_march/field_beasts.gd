extends RefCounted
## Build 1035 field march, round 5 (R5.3 «звери не проходят сквозь войско»): how a city beast is drawn round the
## field armies (landscape.gd creature loop, a short hook, before its place is grounded).
##  · a beast whose lair the server moved off a gate (drenovar-server v6/gate-lairs.mjs: encounter.relocate
##    {path, at, until}) walks that path round the town to its new lair in that time, so it never jumps in view;
##  · a patrolling beast never walks through a field army, standing or walking: where its next step would take
##    its body within the army's block radius + KEEP_M (or across that circle), it stops where it is and waits
##    (an army walking into it: it steps back to the edge of that circle); when the way is clear it walks on to
##    where its patrol has got to at CATCH_SPEED, then keeps to the patrol again.
## Only the drawing changes: the server's beast stays on its patrol (a hunt aims where the server has it).
## field_march.gd sets the armies' circles once a frame (set_armies) and reads the counts for the QA.

const RiverShape = preload("res://src/river/river_shape.gd")
const KEEP_M := 1.0
const CATCH_SPEED := 4.0
## A jump of the clock longer than this (a reload, a new state after a pause) puts the beast on its patrol.
const JUMP_S := 2.0

## [Vector2 centre, float block radius] of every field army drawn this frame.
static var armies: Array = []
static var _stage_id := 0
static var _army_frame := -1
## id -> {"p": Vector3, "ms": server ms, "held": bool}
static var shown := {}
static var stats := {"held_frames": 0, "relocate_frames": 0, "beasts": 0}


static func set_armies(list: Array) -> void:
	armies = list
	_army_frame = Engine.get_process_frames()


## Test only a visual sidestep, never change a server patrol or a hunt target.
## The far bank is steep and curves sharply, so checking only the destination's
## x at one z can leave the body over water or jump across a bend on the way back.
static func _dry_leg(a: Vector2, b: Vector2) -> bool:
	var n := ceili(a.distance_to(b))
	for i in range(1, n):
		var p := a.lerp(b, float(i) / n)
		if RiverShape.distance(p.x, p.y) < 2.5:
			return false
	return true


static func _step_back(at: Vector2, to: Vector2, centre: Vector2, keep: float, body: float) -> Vector2:
	var away := (at - centre).normalized() if at.distance_to(centre) > 0.01 else Vector2.RIGHT
	# Try the nearest point on the army's circle first, then walk its rim
	# on either side until the beast fits on this bank, clear of other armies.
	for i in 36:
		var angle := ceilf(i * 0.5) * (TAU / 36.0) * (1.0 if i % 2 else -1.0)
		var q := centre + away.rotated(angle) * (keep + 0.001)
		if RiverShape.distance(q.x, q.y) <= 3.7:
			continue
		var clear := true
		for army: Array in armies:
			if q.distance_to(army[0]) < float(army[1]) + KEEP_M + body:
				clear = false
				break
		if not clear:
			continue
		# Circumscribe the full turning body, including the ends of the stride.
		for j in 8:
			var edge := q + Vector2.from_angle(j * TAU / 8.0) * (body / cos(PI / 8.0))
			if RiverShape.distance(edge.x, edge.y) < 2.5:
				clear = false
				break
		if clear and _dry_leg(at, q) and _dry_leg(q, to):
			return q
	return at


## The beast's place this frame: [Vector3 place (not grounded), heading, moving].
static func place(stage: Node3D, encounter: Dictionary, p: Vector3, heading: float, moving: bool, server_ms: float) -> Array:
	var stage_id := stage.get_instance_id() if stage != null else 0
	if _stage_id != stage_id:
		_stage_id = stage_id
		shown.clear()
		if _army_frame != Engine.get_process_frames():
			armies = []
	var id := str(encounter.get("id", ""))
	var relocate: Variant = encounter.get("relocate")
	if relocate is Dictionary and relocate.get("path") is Array and (relocate.path as Array).size() >= 2 and server_ms < float(relocate.get("until", 0.0)):
		# the walk to the new lair round the town (gate-lairs.mjs bandWalk / relocatePosition)
		var path: Array = relocate.path
		var t := clampf((server_ms - float(relocate.get("at", 0.0))) / maxf(1.0, float(relocate.until) - float(relocate.get("at", 0.0))), 0.0, 1.0)
		var total := 0.0
		for i in range(1, path.size()):
			total += Vector2(float(path[i].x) - float(path[i - 1].x), float(path[i].z) - float(path[i - 1].z)).length()
		var left := total * t
		for i in range(1, path.size()):
			var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
			var b := Vector2(float(path[i].x), float(path[i].z))
			var d := a.distance_to(b)
			if left <= d or i == path.size() - 1:
				var q := a.lerp(b, clampf(left / d, 0.0, 1.0) if d > 0.0 else 1.0)
				p = Vector3(q.x, p.y, q.y)
				if d > 0.01:
					heading = atan2(b.x - a.x, b.y - a.y)
				break
			left -= d
		moving = t < 1.0
		stats.relocate_frames += 1
	var body := 1.0
	if stage != null and stage.has_method("creature_body"):
		body = float(stage.creature_body(encounter).x)
	var state: Dictionary = shown.get(id, {})
	var last: Vector3 = state.get("p", p)
	var dt := (server_ms - float(state.get("ms", server_ms))) / 1000.0
	# An instant server relocation (e.g. a new hall or bank) has no walk
	# between lairs. Do not interpolate from the old shore through the river.
	var lair: Variant = encounter.get("home")
	var home := Vector2(float(lair.x), float(lair.z)) if lair is Dictionary and lair.has("x") and lair.has("z") else Vector2.INF
	if dt < 0.0 or dt > JUMP_S or state.get("home", home) != home:
		last = p
		dt = 0.0
	var target := p
	var held := false
	var at := Vector2(last.x, last.z)
	var initial := at
	var to := Vector2(target.x, target.z)
	for army: Array in armies:
		var c: Vector2 = army[0]
		var keep := float(army[1]) + KEEP_M + body
		var gap := at.distance_to(c)
		var shore := dt > 0.0 and gap <= keep + body + 0.01 and RiverShape.distance(at.x, at.y) < 2.0 * keep + body
		if gap < keep - (minf(CATCH_SPEED * dt, body) if shore else 0.0):
			# the army came to it: it steps back to the edge of the army's circle
			at = _step_back(at, to, c, keep, body)
			held = true
		elif shore:
			# Near a bank start moving aside one body radius early. Waiting
			# until contact can force a jump to the next dry opening.
			if gap < keep + body:
				var goal := _step_back(at, to, c, keep + body, body)
				var slide := at.move_toward(goal, CATCH_SPEED * dt)
				if slide.distance_to(c) < keep:
					slide = c + (slide - c).normalized() * (keep + 0.001)
				if RiverShape.distance(slide.x, slide.y) >= 3.7:
					at = slide
				elif gap < keep:
					at = _step_back(at, to, c, keep, body)
				held = true
			keep += body
		if Geometry2D.get_closest_point_to_segment(c, at, to).distance_to(c) < keep:
			held = true
	var out := Vector3(at.x, p.y, at.y)
	if not held:
		var step := to - at
		var most := CATCH_SPEED * dt if dt > 0.0 else INF
		if step.length() > most:
			out = Vector3(at.x, p.y, at.y) + Vector3(step.x, 0.0, step.y).normalized() * most
			moving = true
			heading = atan2(step.x, step.y)
		else:
			out = target
	else:
		moving = at.distance_to(initial) > 0.001
		if moving:
			heading = atan2(at.x - initial.x, at.y - initial.y)
		stats.held_frames += 1
	shown[id] = {"p": out, "ms": server_ms, "held": held, "home": home, "body": body, "frame": Engine.get_process_frames()}
	return [out, heading, moving]


## The QA: for every beast drawn this frame (or the one before), the soldiers (Vector2, radius) its body overlaps.
static func overlaps(soldiers: Array) -> int:
	var count := 0
	var frame := Engine.get_process_frames()
	for id in shown:
		var s: Dictionary = shown[id]
		if int(s.get("frame", -9)) < frame - 1:
			continue
		var b := Vector2((s.p as Vector3).x, (s.p as Vector3).z)
		for soldier: Array in soldiers:
			if b.distance_to(soldier[0]) < float(s.body) + float(soldier[1]):
				count += 1
	return count
