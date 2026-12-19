extends RefCounted
## The atlas deck stays 27 × 4 m, y = 1.1, centred on the surveyed crossing.
## Boards project a little beyond both abutments. The handrails stay outside
## the walking rectangle. One indexed surface, one fog-aware oak material.

const RiverShape = preload("res://src/river/river_shape.gd")
const HALF_LENGTH := 13.7
const HALF_WIDTH := 2.0
const DECK_TOP := 1.1
const BENTS := [-10.8, -5.4, 0.0, 5.4, 10.8]
const RAIL_Z := HALF_WIDTH + 0.23
const PILE_Z := 2.02
const POST_TOP := DECK_TOP + 1.52


## In the landmark holder's space (the holder stands at 'origin', yaw 0, scale 1).
static func build(origin: Vector3, wood: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1035
	# Each board has two eased top edges. Keep a constant walking height and
	# vary the cut ends and the grain independently of the collision surface.
	const BOARDS := 83
	var pitch := HALF_LENGTH * 2.0 / BOARDS
	for i in BOARDS:
		var x := (i + 0.5) * pitch - HALF_LENGTH
		var y := DECK_TOP - 0.06
		var left := -RAIL_Z - rng.randf_range(0.01, 0.11)
		var right := RAIL_Z + rng.randf_range(0.01, 0.11)
		_timber(st, Vector3(x, y, left), Vector3(x, y, right), pitch - 0.009, 0.12, rng.randf_range(0.69, 1.0), 0.016)
	# Sink a sill into each bank under the last board to close the seam
	# where the sides of the sloping approach fall below the deck.
	for side: float in [-1.0, 1.0]:
		var x := side * (HALF_LENGTH - 0.15)
		var y := DECK_TOP - 0.31
		_timber(st, Vector3(x, y, -RAIL_Z), Vector3(x, y, RAIL_Z), 0.27, 0.38, 0.62)
	# Stringers rest on the caps of five trestles.
	for z: float in [-PILE_Z, 0.0, PILE_Z]:
		var y := DECK_TOP - 0.27
		_timber(st, Vector3(-HALF_LENGTH, y, z), Vector3(HALF_LENGTH, y, z), 0.37, 0.33, 0.42)
	for x: float in BENTS:
		var cap_y := DECK_TOP - 0.57
		_timber(st, Vector3(x, cap_y, -2.36), Vector3(x, cap_y, 2.36), 0.49, 0.34, 0.65)
		for z: float in [-PILE_Z, 0.0, PILE_Z]:
			var bottom := minf(_ground(origin, x, z), RiverShape.WATER_LEVEL) - 0.42
			var wet := RiverShape.WATER_LEVEL + 0.28
			_timber(st, Vector3(x, bottom, z), Vector3(x, wet, z), 0.50, 0.50, 0.22)
			_timber(st, Vector3(x, wet, z), Vector3(x, cap_y, z), 0.48, 0.48, 0.71)
		for side: float in [-1.0, 1.0]:
			# Cross-braces sit on opposite faces of the trestle.
			var bx := x + side * 0.31
			_timber(st, Vector3(bx, RiverShape.WATER_LEVEL - 0.12, -side * PILE_Z),
				Vector3(bx, cap_y, side * PILE_Z), 0.18, 0.24, 0.47)
			# Splayed knees support the long outside stringers, visible from the bank.
			for z: float in [-PILE_Z, PILE_Z]:
				_timber(st, Vector3(x, cap_y - 1.35, z), Vector3(x + side * 1.57, cap_y + 0.21, z), 0.26, 0.27, 0.74)
	for side: float in [-1.0, 1.0]:
		var z := side * RAIL_Z
		var last := -HALF_LENGTH
		for i in 11:
			var x := (i - 5) * 2.70
			var end := i == 0 or i == 10
			var foot := minf(_ground(origin, x, z) - 0.28, DECK_TOP - 0.3) if end else DECK_TOP - 0.26
			var top := POST_TOP + (0.10 if end else rng.randf_range(-0.025, 0.025))
			var post := 0.35 if end else 0.32
			_timber(st, Vector3(x, foot, z), Vector3(x, top, z), post, post, 0.33)
			_timber(st, Vector3(x, top, z), Vector3(x, top + 0.15, z), post + 0.06, post + 0.06, 1.0)
			if i > 0:
				_timber(st, Vector3(last, DECK_TOP + 1.18, z), Vector3(x, DECK_TOP + 1.18, z), 0.24, 0.215, 0.49, 0.032)
				_timber(st, Vector3(last, DECK_TOP + 0.51, z), Vector3(x, DECK_TOP + 0.51, z), 0.13, 0.135, 0.33)
			last = x
	st.index()
	st.generate_tangents()
	var node := MeshInstance3D.new()
	node.name = "TimberBridge"
	var mesh := st.commit()
	# Sun-bleached oak. Keep the shared fog receiver on this one-off material.
	if wood is ShaderMaterial and wood.resource_name == "lf_proc_bridge_oak":
		# Darker oak on the sides and posts, fresh exposed end grain
		# on the caps. Keep the compressed vertex alpha as the AO channel.
		wood.set_shader_parameter("ao_floor", 0.14)
		wood.set_shader_parameter("albedo_gain", 1.69)
		wood.set_shader_parameter("albedo_sat", 0.47)
		wood.set_shader_parameter("albedo_color", Color(1.0, 1.02, 1.04))
	mesh.surface_set_material(0, wood)
	node.mesh = mesh
	return node


static func _ground(origin: Vector3, lx: float, lz: float) -> float:
	return RiverShape.surface(origin.x + lx, origin.z + lz)


## Extrude the section in a local frame. V follows the grain in metres. UV
## offsets select a different cut of the tiled oak on each beam. Alpha is AO.
static func _timber(st: SurfaceTool, a: Vector3, b: Vector3, width: float, height: float, shade: float, bevel := 0.0) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.UP).normalized() if absf(axis.y) < 0.99 else Vector3.RIGHT
	var up := side.cross(axis)
	var u := side * width * 0.5
	var v := up * height * 0.5
	var profile := PackedVector3Array([-u - v, u - v, u + v - up * bevel])
	if bevel > 0.0:
		profile.append(u + v - side * bevel)
		profile.append(-u + v + side * bevel)
	profile.append(-u + v - up * bevel)
	var start := Vector2(a.x * 0.471 + a.y * 0.297, a.z * 0.641 + a.x * 0.183)
	var length := a.distance_to(b) / 2.15
	var n := profile.size()
	st.set_color(Color(1, 1, 1, shade))
	for i in n:
		var p := profile[i]
		var q := profile[(i + 1) % n]
		var span := p.distance_to(q) / 1.85
		st.set_normal(axis.cross(q - p).normalized())
		var quad := [a + p, a + q, b + q, b + p]
		var uv := [start, start + Vector2(span, 0.0), start + Vector2(span, length), start + Vector2(0.0, length)]
		for k in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uv[k])
			st.add_vertex(quad[k])
		start.x += span
	for cap in [false, true]:
		st.set_normal(axis if cap else -axis)
		for i in range(1, n - 1):
			for k in ([0, i, i + 1] if cap else [0, i + 1, i]):
				var p := profile[k]
				st.set_uv(start + Vector2(side.dot(p), up.dot(p)) * 0.61)
				st.add_vertex((b if cap else a) + p)
