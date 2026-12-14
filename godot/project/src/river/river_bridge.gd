extends RefCounted
## Build 1035: the forest adventure's bridge over the river (z 20) rebuilt as a long timber bridge like the
## Viking Rise reference: a plank deck on three stringers, timber trestle bents (piles, cap beams, cross
## braces) standing in the water, railings on both sides and tall timber gate posts at both ends (the red
## banners of art/01 fly from them). Same deck as before: 27 m along x, 4 m wide, its top at y 1.1 (the
## walkable deck of ForestAtlas.bridge_deck_rect / ForestTerrain.height_at), centred on the atlas bridge.
## One merged mesh, one material (the forest kit's painted wood): one draw call.

const RiverShape = preload("res://src/river/river_shape.gd")
const HALF_LENGTH := 13.7
const HALF_WIDTH := 2.0
const DECK_TOP := 1.1
const BENTS := [-10.8, -5.4, 0.0, 5.4, 10.8]
## Gate posts (local x, z) and their top: the banners stand on them.
const GATE_POSTS := [Vector2(-13.9, -2.35), Vector2(-13.9, 2.35), Vector2(13.9, -2.35), Vector2(13.9, 2.35)]
const GATE_TOP := 3.9


## The bridge in the landmark holder's space (the holder stands at `origin`, yaw 0, scale 1).
static func build(origin: Vector3, wood: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var box := BoxMesh.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 1035
	# deck boards across the deck, a little uneven
	var x := -HALF_LENGTH + 0.16
	var k := 0
	while x < HALF_LENGTH:
		var length := HALF_WIDTH * 2.0 + 0.1 + (0.18 if k % 4 == 1 else 0.0) - (0.1 if k % 5 == 3 else 0.0)
		_box(st, box, Vector3(x, DECK_TOP - 0.05 + rng.randf_range(-0.012, 0.012), rng.randf_range(-0.05, 0.05)), Vector3(0.29, 0.1, length), rng.randf_range(-0.015, 0.015))
		x += 0.33
		k += 1
	# stringers
	for z in [-1.45, 0.0, 1.45]:
		_box(st, box, Vector3(0.0, DECK_TOP - 0.26, z), Vector3(HALF_LENGTH * 2.0, 0.3, 0.26))
	# trestle bents: piles to below the river bed, a cap beam, two cross braces
	for bx: float in BENTS:
		var bottom := minf(_ground(origin, bx, 0.0), RiverShape.WATER_LEVEL) - 0.6
		for z in [-1.75, 0.0, 1.75]:
			var top := DECK_TOP - 0.4
			_box(st, box, Vector3(bx + (0.08 if z == 0.0 else 0.0), (top + bottom) * 0.5, z), Vector3(0.34, top - bottom, 0.34))
		_box(st, box, Vector3(bx, DECK_TOP - 0.52, 0.0), Vector3(0.36, 0.3, HALF_WIDTH * 2.0 + 0.7))
		for sign: float in [-1.0, 1.0]:
			var low := maxf(bottom + 0.2, RiverShape.WATER_LEVEL - 0.3)
			var high := DECK_TOP - 0.7
			var span := Vector2(3.5, high - low)
			var tilt := sign * (PI * 0.5 - atan2(span.y, span.x))
			_box(st, box, Vector3(bx + 0.2 * sign, (low + high) * 0.5, 0.0), Vector3(0.16, span.length(), 0.2), 0.0, Vector3(1, 0, 0), tilt)
	# railings: posts, a top rail and a mid rail on both sides
	for z in [-HALF_WIDTH - 0.05, HALF_WIDTH + 0.05]:
		var px := -HALF_LENGTH + 0.3
		while px <= HALF_LENGTH:
			_box(st, box, Vector3(px, DECK_TOP + 0.52, z), Vector3(0.17, 1.05, 0.17))
			px += 2.27
		_box(st, box, Vector3(0.0, DECK_TOP + 1.02, z), Vector3(HALF_LENGTH * 2.0 - 0.2, 0.13, 0.15))
		_box(st, box, Vector3(0.0, DECK_TOP + 0.55, z), Vector3(HALF_LENGTH * 2.0 - 0.2, 0.09, 0.1))
	# gate posts with a cap and a carved head
	for g: Vector2 in GATE_POSTS:
		var foot := _ground(origin, g.x, g.y) - 0.3
		_box(st, box, Vector3(g.x, (GATE_TOP + foot) * 0.5, g.y), Vector3(0.5, GATE_TOP - foot, 0.5))
		_box(st, box, Vector3(g.x, GATE_TOP + 0.08, g.y), Vector3(0.72, 0.16, 0.72))
		_box(st, box, Vector3(g.x, GATE_TOP + 0.36, g.y), Vector3(0.38, 0.42, 0.38), PI * 0.25)
		# a short rail from the post to the deck rail
		_box(st, box, Vector3(g.x + signf(g.x) * -0.15, DECK_TOP + 1.02, g.y * 0.94), Vector3(0.6, 0.13, 0.15))
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.name = "TimberBridge"
	var mesh := st.commit()
	mesh.surface_set_material(0, wood)
	node.mesh = mesh
	return node


static func _ground(origin: Vector3, lx: float, lz: float) -> float:
	return RiverShape.surface(origin.x + lx, origin.z + lz)


## A unit box scaled to `size`, turned by `yaw` about y (and `tilt` about `axis`), centred at `at`.
static func _box(st: SurfaceTool, box: BoxMesh, at: Vector3, size: Vector3, yaw := 0.0, axis := Vector3.ZERO, tilt := 0.0) -> void:
	var basis := Basis(Vector3.UP, yaw)
	if tilt != 0.0 and axis != Vector3.ZERO:
		basis = basis * Basis(axis, tilt)
	st.append_from(box, 0, Transform3D(basis.scaled_local(size), at))
