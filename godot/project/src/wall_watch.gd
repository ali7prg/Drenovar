extends RefCounted
## Above the patrol lane the wall can carry a watch room on projecting
## corbels. Below it, the piers stay on the exact city-route.mjs footings.
## Keep the two independent: a shifted gate must never bunch up two roofs
## or change a horse's path.

# Approximate pitch, in metres, used to choose an integer number of bays.
# A single elongated roof counts for each secondary entrance.
const PITCH := [0.0, 0.0, 45.0, 38.0, 30.25, 24.0]
const DECK := [0.0, 0.0, 5.57, 7.8, 9.19, 10.94]
const EAVES := [0.0, 0.0, 4.8, 5.64, 6.28, 6.88]
const CLEAR := [0.0, 0.0, 2.24, 2.58, 2.84, 3.12]

var level: int
var parts: Dictionary
var root: Transform3D

func _init(grade: int, groups: Dictionary, xf: Transform3D) -> void:
	level = grade
	parts = groups
	root = xf

func add(frame: Transform3D, key: String, material: String, at: Vector3, size: Vector3, mesh := "box", turn := Basis.IDENTITY) -> void:
	if not parts.has(key):
		parts[key] = {"mesh": mesh, "material": material, "transforms": []}
	parts[key].transforms.append(frame * Transform3D(turn.scaled_local(size), at))

static func flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z)

# gates contains [index of opening, half width in samples, uses SUP-03].
# Interpolate on the actual polyline, including the river bends. A distance
# in sample indices would make short bays near the water and long ones on
# sloping fields. Close each run once, including the wrap through index 0.
static func stations(points: Array, gates: Array, grade: int) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	if grade < 2 or grade > 5 or points.is_empty() or gates.is_empty():
		return result
	# Count bays in ground metres. For the subdivision only, compensate
	# for foreshortening at the standard city azimuth and 38 degree
	# elevation. Never read a live camera: roofs must stay fixed on zoom.
	var view := Vector3(75, 83, 75).normalized()
	var portals := gates.duplicate()
	portals.sort_custom(func(a: Array, b: Array): return a[0] < b[0])
	for gi in portals.size():
		var a: Array = portals[gi]
		var b: Array = portals[(gi + 1) % portals.size()]
		var first: int = a[0] + a[1]
		var arc: int = b[0] - a[0] + (points.size() if gi == portals.size() - 1 else 0)
		var steps: int = arc - a[1] - b[1]
		if steps <= 0:
			continue
		var length := 0.0
		var run := PackedFloat32Array([0.0])
		for k in steps:
			var e: Vector3 = points[(first + k + 1) % points.size()] - points[(first + k) % points.size()]
			var metres := flat(e).length()
			length += metres
			run.append(run[-1] + lerpf(metres, e.slide(view).length(), 0.84))
		# A postern roof extends over its two piers. The main portal already
		# ends at the edge of SUP-03. Equalise daylight between the eaves.
		var start: float = -0.5 * EAVES[grade] if a[2] else 0.0
		var end: float = run[-1] + (0.5 * EAVES[grade] if b[2] else 0.0)
		var bays := maxi(1, roundi((length + end - run[-1] - start) / PITCH[grade]))
		var k := 0
		for j in range(1, bays):
			var s := lerpf(start, end, float(j) / bays)
			while k + 1 < steps and run[k + 1] < s:
				k += 1
			var idx := (first + k) % points.size()
			var p: Vector3 = points[idx]
			var q: Vector3 = points[(idx + 1) % points.size()]
			var f := inverse_lerp(run[k], run[k + 1], s) if run[k + 1] > run[k] else 0.0
			var c := p.lerp(q, f)
			# Smooth the azimuth across the width of the room at a bend.
			var before: Vector3 = points[posmod(idx - 1, points.size())]
			var after: Vector3 = points[(idx + 2) % points.size()]
			var x := flat(before.lerp(p, f) - q.lerp(after, f)).normalized()
			result.append(Transform3D(Basis(x, Vector3.UP, x.cross(Vector3.UP)), c))
	return result

# Braced timber pads leave the skyline to the authored SUP-04 lookout.
func fence_pad(frame: Transform3D, size: float) -> void:
	for side: float in [-1.0, 1.0]:
		var x := side * (size * 0.5 - 0.25)
		add(frame, "tower_body_planks", "dark", Vector3(x, 1.58, 0), Vector3(0.29, 2.04, 0.29))
		for z: float in [-1, 1]:
			add(frame, "braces", "timber", Vector3(x, 1.3, z * 0.83), Vector3(0.18, 2.1, 0.18), "box", Basis(Vector3.RIGHT, -0.91 * z))
	for k in 3:
		var p := Vector3(0, 0.93 + 0.38 * (k >> 1), -0.8 - 0.49 * (k % 2) - 0.24 * (k >> 1))
		add(frame, "spare_logs", "logs", p, Vector3(0.46, size - 0.35, 0.46), "log", Basis(Vector3.FORWARD, PI * 0.5))

func pier(frame: Transform3D, size: float) -> void:
	if level == 1:
		fence_pad(frame, size)
	elif level <= 3:
		var bottom := 0.65 if level == 2 else 1.78
		var top := 3.55 if level == 2 else 5.11
		for side: float in [-1, 1]:
			var x: float = side * size * 0.34
			add(frame, "tower_body_planks", "dark", Vector3(x, (top + bottom) * 0.5, 0), Vector3(0.27, top - bottom, 0.34))
			for z: float in [-1, 1]:
				var v := Vector3(0, top - bottom - 0.34, -z * size * 0.43)
				add(frame, "braces", "timber", Vector3(x, bottom + v.y * 0.5, z * size * 0.237), Vector3(0.24, v.length(), 0.24), "box", Basis(Vector3.RIGHT, atan2(v.z, v.y)))
	else:
		# Battered buttress below the wall walk. Two courses, with a drip
		# edge and chamfered corners, bridge the stepping stone foundation.
		var high := 5.14 if level == 4 else 6.43
		add(frame, "buttress", "stone_wall", Vector3.UP * (high + 0.5) * 0.5, Vector3(size * 0.51, high - 0.5, size * 0.845), "keep")
		add(frame, "stone_course", "stone", Vector3.UP * high, Vector3(size * 0.57, 0.29, size * 0.89))

# The dormer below a lookout is only as deep as the wall at foot level.
# Its first projecting joists stay above the headroom of mounted units.
func lookout(station: Transform3D, serial: int) -> void:
	var frame := root * station
	var size: float = EAVES[level] - 1.46
	var deck: float = DECK[level]
	var eave := deck + float(CLEAR[level])
	var floor_y := 4.15 if level <= 3 else 5.16
	if level <= 3:
		if level == 3:
			add(frame, "tower_room", "oak_boards", Vector3.UP * (floor_y + deck) * 0.5, Vector3(size, deck - floor_y, size), "boarding")
			for h: float in [floor_y + 0.23, deck - 0.43]:
				add(frame, "tower_bands", "dark", Vector3.UP * h, Vector3(size + 0.22, 0.21, size + 0.22))
		else:
			add(frame, "platform", "timber", Vector3.UP * (floor_y + 0.27), Vector3(size + 0.37, 0.23, size + 0.37))
		for x: float in [-1.0, 1.0]:
			for z: float in [-1.0, 1.0]:
				var strong := Vector3(x * size * 0.414, floor_y * 0.5, z * 0.38)
				add(frame, "tower_body_planks", "dark", strong, Vector3(0.38, floor_y + 0.2, 0.32))
				add(frame, "tower_corner_posts", "dark", Vector3(x * size * 0.5, (deck + floor_y) * 0.5, z * size * 0.5), Vector3(0.29, deck - floor_y, 0.29))
	else:
		# Stepped corbelling transfers the projecting drum back to the
		# line of the curtain without encroaching on the road at its foot.
		add(frame, "recessed_base", "stone_wall", Vector3.UP * 2.3, Vector3(size * 0.91, 4.42, 1.78 if level == 4 else 2.05), "keep")
		for i in 4:
			var span := lerpf(2.04 if level == 4 else 2.32, size, float(i + 1) * 0.25)
			var y := floor_y - 1.51 + i * 0.425
			add(frame, "springers", "stone_wall", Vector3.UP * y, Vector3(size * (0.904 + i * 0.033), 0.51, span), "keep")
		var stone_h := deck if level == 5 else deck - 1.58
		add(frame, "tower_body_stone_wall", "stone_wall", Vector3.UP * (floor_y + stone_h) * 0.5, Vector3(size, stone_h - floor_y, size), "keep")
		add(frame, "stone_course", "stone", Vector3.UP * (stone_h - 0.05), Vector3(size + 0.32, 0.31, size + 0.32))
		add(frame, "stone_course", "stone", Vector3.UP * floor_y, Vector3(size + 0.19, 0.31, size + 0.19))
		if level == 4:
			add(frame, "tower_room", "oak_boards", Vector3.UP * (stone_h + deck + 0.05) * 0.5, Vector3(size + 0.38, deck - stone_h, size + 0.38), "boarding")
		for face in 4:
			var side := frame * Transform3D(Basis(Vector3.UP, PI * 0.5 * face), Vector3.ZERO)
			if face == 0 or (face == 2 and serial % 2 == 0):
				banner(side, size * 0.52, stone_h - 0.32, 0.5 * size + 0.23)
			else:
				add(side, "arrow_slits", "recess", Vector3(0, stone_h - 1.37, size * 0.5), Vector3(0.34, 1.23, 0.1))
				add(side, "stone_course", "stone", Vector3(0, stone_h - 0.67, size * 0.5), Vector3(0.84, 0.23, 0.26))
	# A pair of splayed brackets on both sides carries the overhang.
	for x: float in [-1.0, 1.0]:
		for z: float in [-1.0, 1.0]:
			var run := size * 0.43
			var drop := 1.57 if level <= 3 else 1.66
			var v := Vector3(0, drop, z * run)
			var p := Vector3(x * size * 0.40, floor_y - drop * 0.44, z * (run * 0.52 + (0.28 if level <= 3 else 0.79)))
			add(frame, "braces" if level <= 3 else "stone_course", "timber" if level <= 3 else "stone", p, Vector3(0.43 if level <= 3 else 0.55, v.length() + 0.41, 0.45 if level <= 3 else 0.55), "box", Basis(Vector3.RIGHT, atan2(v.z, v.y)))
	room(frame, size, size, deck, eave, false)

func banner(frame: Transform3D, width: float, y: float, z: float) -> void:
	add(frame, "banners", "arms", Vector3(0, y, z), Vector3(width, width * 1.78, width), "pennon")
	add(frame, "banner_spars", "timber", Vector3(0, y, z - 0.1), Vector3(width + 0.44, 0.17, 0.36))

# One lookout at each station. The long version spans BOTH postern piers.
# Keep a recessed interior and a thin, sunlit sill below the dark windows.
func room(frame: Transform3D, width: float, depth: float, deck: float, eave: float, long: bool) -> void:
	var h := eave - deck
	var base := frame.translated_local(Vector3.UP * deck)
	add(base, "tower_deck", "timber", Vector3.UP * 0.14, Vector3(width + 0.83, 0.32, depth + 0.83))
	add(base, "lookout_inside", "shadowed_oak", Vector3.UP * (0.5 * h + 0.24), Vector3(width - 0.71, h - 0.58, depth - 0.71))
	for face in 4:
		var side := base * Transform3D(Basis(Vector3.UP, PI * 0.5 * face), Vector3.ZERO)
		var span := (width if face % 2 == 0 else depth) + 0.36
		var z := 0.5 * (depth if face % 2 == 0 else width) + 0.18
		var bays := maxi(2, roundi(span / 1.85))
		var rail := 1.16 if level > 2 else 0.94
		for j in bays:
			var x := (float(j) / bays - 0.5) * span
			var thick := 0.29 if j == 0 else 0.19
			add(side, "tower_pillars", "timber", Vector3(x, h * 0.5 + 0.04, z), Vector3(thick, h - 0.22, thick))
			if level == 5:
				add(side, "tower_merlons", "stone_wall", Vector3(x + span * 0.5 / bays, 0.56, z), Vector3(0.87, 0.66, 0.36))
		if level < 5:
			add(side, "lookout_panels", "oak_boards", Vector3(0, 0.5 * rail + 0.1, z), Vector3(span - 0.18, rail - 0.18, 0.15), "boards")
		if level >= 3:
			for sign_x: float in [-1.0, 1.0]:
				var knee := Vector3(sign_x * (span * 0.5 - 0.37), h - 0.54, z + 0.02)
				add(side, "knees", "timber", knee, Vector3(0.21, 1.12, 0.21), "box", Basis(Vector3.BACK, sign_x * 0.79))
		add(side, "tower_sills", "timber", Vector3(0, rail, z), Vector3(span + 0.35, 0.18, 0.36))
		# A darker tie beam and a narrow lighter drip edge catch the sun.
		add(side, "ties", "dark", Vector3(0, h - 0.24, z + 0.04), Vector3(span + 0.56, 0.25, 0.38))
		add(side, "tower_lintels", "timber", Vector3(0, h - 0.1, z), Vector3(span + 0.66, 0.31, 0.36))
		add(side, "fascia", "timber", Vector3(0, h - 0.046, z + 0.4), Vector3(span + 1.04, 0.16, 0.21))
	var breadth := depth + 1.46
	var rise := breadth * (0.404 if level <= 3 or long else 0.505)
	add(base, "gate_roof" if long else "tower_roofs", "shakes", Vector3.UP * h, Vector3(width + 1.46, rise, breadth), "gate_hip" if long else "hip")
	if long:
		var ridge := (width + 1.46) * 0.604
		add(base, "ridge", "timber", Vector3.UP * (h + rise + 0.055), Vector3(ridge + 0.2, 0.21, 0.32))
		for sign_x: float in [-1, 1]:
			add(base, "finials", "arms", Vector3(sign_x * ridge * 0.5, h + rise + 0.08, 0), Vector3.ONE * 0.83, "finial")
	elif level >= 3:
		add(base, "finials", "arms", Vector3.UP * (h + rise + 0.07), Vector3.ONE * (0.78 if level == 3 else 1.04), "finial")

func postern(left: Vector3, right: Vector3, outward: Vector3, size: float) -> void:
	var center := (left + right) * 0.5
	center.y = maxf(left.y, right.y)
	var along := flat(left - right)
	var width := along.length()
	along = along.normalized()
	var frame := root * Transform3D(Basis(along, Vector3.UP, along.cross(Vector3.UP)), center)
	var deck := float(DECK[level]) - 0.12
	var pier_size := size - 0.18
	var stone := level >= 4
	for at: Vector3 in [left, right]:
		var cap := root * Transform3D(Basis(Vector3.UP, atan2(outward.x, outward.z)), at)
		var high := center.y - at.y + deck
		var bottom := 1.71 if level == 3 else 0.46
		var body := Vector3.UP * (high + bottom) * 0.5
		var box := Vector3(pier_size, high - bottom, pier_size)
		if stone:
			add(cap, "tower_body_stone_wall", "stone_wall", body, box, "keep")
			add(cap, "stone_course", "stone", Vector3.UP * (high - 0.17), Vector3(size + 0.16, 0.34, size + 0.16))
			banner(cap, minf(2.26, size * 0.5), high - 0.58, size * 0.5 + 0.12)
		else:
			add(cap, "tower_room", "oak_boards", body, box, "boarding")
			for x: float in [-1, 1]:
				for z: float in [-1, 1]:
					add(cap, "tower_corner_posts", "dark", body + Vector3(x, 0, z) * pier_size * 0.5, Vector3(0.22, box.y, 0.22))
	# Seat even the wide rim of the arch inside the two inscribed circles.
	# This leaves the underside above the mounted clearance on a slope.
	var length := width - size * 0.54
	var depth := size * 0.61
	if stone:
		const SPRING := 4.15
		add(frame, "gate_vault", "stone_wall", Vector3.UP * (deck + SPRING) * 0.5, Vector3(length, deck - SPRING, depth), "postern")
	add(frame, "gate_bridge", "dark", Vector3.UP * (deck - 0.2), Vector3(length + 0.5, 0.48, depth + 0.12))
	room(frame, width + size, size, deck, deck + float(CLEAR[level]) * 0.88, true)
