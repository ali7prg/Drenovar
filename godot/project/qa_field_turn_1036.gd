extends "res://qa_field_march_1035.gd"
## Offline regression. Reproduce a preempted frame while a mixed party or a full
## formation of riders turns about. Run with --headless -s qa_field_turn_1036.gd.
const Fade = preload("res://src/field_march/field_fade.gd")
const Reach = preload("res://src/field_march/field_reach.gd")


class TestWall:
	const SAMPLES := 1
	var visible := true
	var center := Vector2.ZERO
	var radii := [4.0]

	func radius_at(_x: float, _z: float) -> float:
		return radii[0]


class TestStage extends Node3D:
	var map_name := "city"
	var walls := TestWall.new()
	var actors := Node3D.new()
	var march_lines := Node3D.new()
	var army_routes := {}
	var foot_contacts := {"puffs": []}

	func _init() -> void:
		add_child(actors)
		add_child(march_lines)


class StraightStage extends TestStage:
	func route_heading(_cache: Dictionary, _travel: float, _fallback: float, _window: float) -> float:
		return 0.0

	func column_point(_cache: Dictionary, travel: float, side: float, rear: float, _angle: float, _from_start: bool) -> Array:
		return [Vector3(10.0 + side, 0, travel - rear), 0.0]


class RedirectStage extends TestStage:
	func route_heading(cache: Dictionary, _at: float, _fallback: float, _span: float) -> float:
		var d: Vector3 = cache.points[1] - cache.points[0]
		return atan2(d.x, d.z)

	func column_point(cache: Dictionary, travel: float, side: float, rear: float, _heading: float, _start: bool) -> Array:
		var h := route_heading(cache, 0, 0, 0)
		return [cache.points[0] + Vector3(side, 0, travel - rear).rotated(Vector3.UP, h), h]

	func leg(cache: Dictionary, start: Vector3, end: Vector3) -> void:
		cache.source = [start, end]
		cache.points = PackedVector3Array([start, end])
		cache.distances = PackedFloat32Array([0.0, start.distance_to(end)])

	func draw_rows(cache: Dictionary, travel: float, ms: float) -> PackedVector3Array:
		var result := PackedVector3Array()
		for slot: Dictionary in cache.slots:
			result.append(FieldBlock.row(self, cache, {"field": true}, slot, travel, 0.0, ms)[0])
		return result


func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	for party in [{"ENG-01": 40, "ENG-06": 20}, {"ENG-06": 40}]:
		for step_ms in [5, 17, 33, 40]:
			check(turn_overlaps(data.englishRoster, party, step_ms) == 0,
				"no overlaps while turning %s with a %d ms step" % [party, step_ms])
	for party in [{"ENG-01": 40, "ENG-06": 20}, {"ENG-01": 8, "ENG-06": 16}, {"ENG-06": 20}, {"ENG-06": 24}]:
		for bend: float in [0.025, 0.05, 0.10, 0.16, 0.20, 0.25, 0.30]:
			check(arc_overlaps(data.englishRoster, party, bend) == 0,
				"no overlaps while moving %s along a %.3f rad bend" % [party, bend])
	var owner := Node3D.new()
	var fade := Fade.new(owner)
	var home := {"status": "returning", "returnsAt": 5000, "hidden": [0, 5.4]}
	for reduced in [false, true]:
		fade.reduced_motion = reduced
		check(fade._block_alpha(home, 1000, 1.35) == 0.0 and fade._block_alpha(home, 4800, 1.35) == 0.0,
			"a recall during a hidden transfer stays out of sight")
		check(fade._block_alpha({"status": "returning", "returnsAt": 5000}, 1000, 1.35) == 1.0,
			"a normal recall is visible")
	owner.free()
	transfer_frames()
	var rules := FieldRulesScript.new()
	rules.set_fog("")
	var map := Reach.new()
	map.fog = rules.fog_bits
	if check(Reach.load_wet(), "city terrain is available"):
		map.build()
		check(not map.seen_at(-70, 8) and map.seen_at(-48, -48) and not Reach.zones_reach(map.zone(-70, 8), map.zone(-48, -48)),
			"the older field order is outside the visible cells")
		check(map.reach_move(-70, 8, -48, -48, []), "a wall-free town can recover the army via the server route")
		map.need = 1.96  # three files of infantry and their margin
		map.wall_radii.resize(Reach.WALL_SAMPLES)
		map.wall_radii.fill(20.0)
		map.build()
		check(not map.reach_move(-70, 8, -48, -48, []), "a walled town still needs a reachable route")
		check(map.seen_at(54, 15) and map.seen[Reach.cell_of(54, 15)] == 0 and map.seen[Reach.cell_of(53, 15)] == 1,
			"the marching width and half a diagonal fit before the edge of exploration")
		fog_lane(rules.fog_bits)
		for riders in [22, 23, 24]:
			fog_tail(data.englishRoster, rules.fog_bits, riders)
			for mirrored in [false, true]:
				mounted_lane(data.englishRoster, riders, mirrored)
				for elapsed in [100, 200, 300, 500, 5000]:
					redirect(data.englishRoster, riders, mirrored, elapsed)
	for riders in [1, 8, 21, 22, 23, 24]:
		for elapsed in [100, 200, 300, 500]:
			redirect(data.englishRoster, riders, false, elapsed, true)
	print("FIELD_TURN_QA ", JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)


func fog_lane(fog: PackedByteArray) -> void:
	var corner := fog.duplicate()
	var i := 29 * Reach.FOG_SIDE + 29  # the unseen square starts at (4, 4)
	corner[i >> 3] &= ~(1 << (i & 7))
	check(Reach.seen_disc(corner, 2.7, 2.7, 1.8) and not Reach.seen_disc(corner, 2.7, 2.7, 1.9),
		"the outside of the column can touch a diagonal fog cell")
	var city := TestStage.new()
	var route := {"points": PackedVector3Array([Vector3(53, 0, -10), Vector3(53, 0, 10)]),
		"distances": PackedFloat32Array([0, 20])}
	var block := {"radius": 6.4, "half_b": 3.68}
	FieldBlock.fog_bits = fog
	check(FieldBlock._lane(city, route, block, 10, 20) == 2, "riders narrow alongside an unseen strip")
	FieldBlock.fog_bits = PackedByteArray()
	check(FieldBlock._lane(city, route, block, 10, 20) == 1, "an unrestricted lane permits the full width")
	city.free()


## Hall III, western gate to (-47.63, -31.71). While the front approaches
## its spot the last rank is still beside unexplored land at x = -56.
## Use the measured centreline of the final bend, from the destination back.
func fog_tail(roster: Array, fog: PackedByteArray, riders: int) -> void:
	var slots: Array = FieldBlock.Formations.field_slots({"ENG-06": riders}, roster)
	var cache := {"slots": slots}
	FieldBlock.setup(cache, {"field": true}, 1.0)
	var fb: Dictionary = cache.field_block
	var route := PackedVector2Array([Vector2(-47.63, -31.71), Vector2(-50.63, -16.76), Vector2(-51.66, -11.37),
		Vector2(-52.14, -8.42), Vector2(-52.46, -5.95), Vector2(-52.63, -3.97), Vector2(-52.73, -1.49), Vector2(-52.75, 1.50)])
	var unseen := 0
	var overlaps := 0
	for step in 161:
		var remaining := FieldBlock.RIGID_M * step / 160.0
		var k := smoothstep(0.0, FieldBlock.RIGID_M, remaining)
		var places := PackedVector2Array()
		for slot: Dictionary in slots:
			var p := FieldBlock.place(slot, k, fb)
			for other in places:
				if absf(p.x - other.x) < 1.24 and absf(p.y - other.y) < 2.56:
					overlaps += 1
			places.append(p)
			var back: float = remaining + p.y - fb.centre
			for i in range(1, route.size()):
				var segment := route[i] - route[i - 1]
				if back <= segment.length():
					var along := segment.normalized()
					var centre := route[i - 1] + along * back - along.orthogonal() * p.x
					for offset in [-0.67, 0.0, 0.67]:
						var q: Vector2 = centre + along * offset
						if not Reach.seen_disc(fog, q.x, q.y, 0.61):
							unseen += 1
					break
				back -= segment.length()
	check(unseen == 0, "the tail of %d riders opens only after clearing the fog edge (%d hits)" % [riders, unseen])
	check(overlaps == 0, "all %d riders keep their places while opening and closing ranks" % riders)


## Walk both ways through two narrow stretches with a long open field
## in between. Every slot must move forward during the changes of depth.
func mounted_lane(roster: Array, riders: int, mirrored: bool) -> void:
	var slots: Array = FieldBlock.Formations.field_slots({"ENG-06": riders}, roster)
	var stage := StraightStage.new()
	var cache := {"slots": slots, "source": [], "points": PackedVector3Array([Vector3(10, 0, 0), Vector3(10, 0, 250)]),
		"distances": PackedFloat32Array([0, 250])}
	var army := {"field": true}
	FieldBlock.setup(cache, army, 1.0)
	var fb: Dictionary = cache.field_block
	fb.mirror = mirrored
	fb.points = cache.points
	fb.start_out = true
	fb.end_out = true
	var lane := PackedByteArray()
	for i in 501:
		lane.append(2 if (i >= 40 and i <= 92) or (i >= 360 and i <= 422) else 1)
	fb.lane = lane
	var previous := {}
	var slowest := INF
	var shape_ok := true
	for i in 501:
		var travel := i * 0.5
		for slot in slots:
			var row := FieldBlock.row(stage, cache, army, slot, travel, 0, travel / 8.75 * 1000.0)
			if i > 0:
				slowest = minf(slowest, row[0].z - previous[slot.fi])
			previous[slot.fi] = row[0].z
		if i in [0, 250, 500]:
			shape_ok = shape_ok and fb.k == 0.0
		if i in [55, 390]:
			shape_ok = shape_ok and fb.k == 1.0
	check(slowest > 0.0, "%d riders all advance while changing ranks, reversed %s (least step %.3f m)" % [riders, mirrored, slowest])
	check(shape_ok, "%d riders open in clear ground between lanes and at both ends, reversed %s" % [riders, mirrored])
	cache.slots = FieldBlock.Formations.field_slots({"ENG-01": 6, "ENG-06": 2}, roster)
	FieldBlock.setup(cache, army, 1.0)
	check(not cache.field_block.has("long_fold") and not cache.field_block.has("row_poses") and not cache.field_block.has("lane"),
		"mixed party discards the previous %d-rider layout" % riders)
	stage.free()


## Reverse after a short leg or while still turning through a right angle.
## The first frame of the pivot must start at the previous drawn position.
func redirect(roster: Array, riders: int, recall: bool, elapsed: int, right_angle := false) -> void:
	var stage := RedirectStage.new()
	var cache := {"slots": FieldBlock.Formations.field_slots({"ENG-06": riders}, roster)}
	FieldBlock.setup(cache, {"field": true}, 1.0)
	var origin := Vector3(-35, 0, 20)
	stage.leg(cache, origin - Vector3(0, 0, 70), origin)
	stage.draw_rows(cache, 70, 10000)
	var short_leg := elapsed == 5000
	var along := Vector3.BACK if short_leg else Vector3.RIGHT
	stage.leg(cache, origin, origin + along * (20.0 if short_leg else 70.0))
	stage.draw_rows(cache, 0, 10100)
	var distance := 20.0 if short_leg else elapsed * 0.00875
	var previous := stage.draw_rows(cache, distance, 10100 + elapsed)
	var stop := origin + along * distance
	stage.leg(cache, stop, stop + Vector3.BACK * 55.0 if right_angle else origin - along * 50.0)
	if recall:
		FieldBlock.setup(cache, {"field": true}, 1.0)
	var now := stage.draw_rows(cache, 0, 10133 + elapsed)
	var worst := 0.0
	for i in now.size():
		worst = maxf(worst, now[i].distance_to(previous[i]))
	check(now.size() == riders and worst < 0.001,
		"redirect %d riders at %d ms, recall %s, right angle %s, first-frame shift %.5f m" % [riders, elapsed, recall, right_angle, worst])
	stage.free()


## Deliberately miss some intermediate frames during both gate ramps.
func transfer_frames() -> void:
	var city := TestStage.new()
	root.add_child(city)
	var actor := Node3D.new()
	actor.name = "transfer"
	city.actors.add_child(actor)
	var body := Node3D.new()
	actor.add_child(body)
	var leg := {"id": "transfer", "field": true, "status": "outbound", "startsAt": 0, "arrivesAt": 4000,
		"path": [{"x": -10, "z": 0}, {"x": 10, "z": 0}], "hidden": [5, 15]}
	var fade := Fade.new(city)
	var previous := 1.0
	var biggest := 0.0
	for ms in [400, 550, 750, 850, 930, 1000, 2000, 3000, 3200, 3400, 3550, 3600]:
		body.position.x = -10.0 + 0.005 * ms
		if ms in [1000, 2000, 3000]:
			# The hidden route can run through a building and force a large
			# correction which would otherwise persist at the other gate.
			actor.set_meta(&"fb_carry", {str(body.name): Vector2(-2.0, 5.0)})
			actor.set_meta(&"fb_hold", 3)
		fade.apply([leg], ms)
		var alpha := float(body.get_meta(Fade.ALPHA, 1.0))
		biggest = maxf(biggest, absf(alpha - previous))
		previous = alpha
		if ms >= 1000 and ms <= 3000:
			check(not actor.has_meta(&"fb_carry") and not actor.has_meta(&"fb_hold"), "no hidden offset at %d ms" % ms)
			check(not body.visible, "the hidden span includes both endpoints at %d ms" % ms)
	check(biggest <= 0.35 and previous == 1.0, "gate fades remain smooth across 200 ms frames")
	body.position.x = 0.0
	fade.apply([leg], 3600)
	check(not body.visible, "the wall always hides a soldier inside it")
	city.free()


func turn_overlaps(roster: Array, party: Dictionary, step_ms: int) -> int:
	var slots: Array = FieldBlock.Formations.field_slots(party, roster)
	var cache := {"slots": slots}
	FieldBlock.setup(cache, {"field": true}, 1.0)
	var actor := Node3D.new()
	root.add_child(actor)
	var feet := []
	for slot in slots:
		var body := Node3D.new()
		body.name = "%s_%d" % [slot.id, slot.index]
		actor.add_child(body)
		feet.append([Vector2.ZERO, Vector2.ZERO, Vector2(0.62, 1.28) if slot.mounted else Vector2(0.51, 0.33)])
	var overlaps := 0
	for ms in range(0, int(FieldBlock.ABOUT_HOLD_MS) + 1, step_ms):
		var angle := PI * smoothstep(0.0, FieldBlock.ABOUT_HOLD_MS, ms)
		for i in slots.size():
			var body := actor.get_child(i) as Node3D
			body.position = Vector3(slots[i].fb.x, 0, -slots[i].fb.y)
			body.rotation.y = angle
		# A depleted budget forces the earliest possible exit from the solver.
		FieldBlock.relax(actor, 1.0, cache.field_block.riders, true, 0)
		for i in slots.size():
			var body := actor.get_child(i) as Node3D
			feet[i][0] = Vector2(body.position.x, body.position.z)
			feet[i][1] = Vector2(body.basis.z.x, body.basis.z.z).normalized()
			for j in i:
				if rects_overlap(feet[i], feet[j]):
					overlaps += 1
	actor.free()
	return overlaps


## On a bend each rank advances 2.6 m along the centre, with the inside file
## covering less ground. Use the real narrow layout and interrupt its solver.
func arc_overlaps(roster: Array, party: Dictionary, bend: float) -> int:
	var slots: Array = FieldBlock.Formations.field_slots(party, roster)
	var cache := {"slots": slots}
	FieldBlock.setup(cache, {"field": true}, 1.0)
	var actor := Node3D.new()
	root.add_child(actor)
	var radius := FieldBlock.RIDER.y / bend
	for slot: Dictionary in slots:
		var body := Node3D.new()
		body.name = "%s_%d" % [slot.id, slot.index]
		actor.add_child(body)
		var angle := float(slot.fc.y) / radius
		var across := Vector2(cos(angle), -sin(angle))
		var p := (Vector2.RIGHT - across) * radius + across * float(slot.fc.x)
		body.position = Vector3(p.x, 0, p.y)
		body.rotation.y = angle
	FieldBlock.relax(actor, 1.0, cache.field_block.riders, false, 0)
	var feet := []
	var overlaps := 0
	for i in slots.size():
		var body := actor.get_child(i) as Node3D
		var half := Vector2(0.62, 1.28) if slots[i].mounted else Vector2(0.51, 0.33)
		var foot := [Vector2(body.position.x, body.position.z), Vector2(body.basis.z.x, body.basis.z.z), half]
		for other: Array in feet:
			if rects_overlap(foot, other):
				overlaps += 1
		feet.append(foot)
	actor.free()
	return overlaps
