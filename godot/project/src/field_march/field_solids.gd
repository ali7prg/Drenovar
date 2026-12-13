extends "res://src/march_lanes.gd"
## Build 1035 field march, round 3 (R3.7 «войско не проходит сквозь твёрдое»): the solid things of the city
## map as the soldiers of a field army meet them — the same tables as the march lanes (march_lanes.gd: a
## trunk's disc for every standing tree, a box for every building lot), with the wall taken from
## city_walls.gd's own parts (the footing of the palisade, the towers' footings and stone bases, the open
## leaves of the side gates) rather than from the drawn multimeshes, so a run without a screen (--headless,
## where a multimesh keeps no transforms) sees the same wall as the game; and the main gate's posts and
## palisade read from its scene's meshes (the lanes take the box round the whole scene, whose ground slab
## reaches 12 m in front of the wall).
##
## Used by field_block.gd (a soldier against a solid steps in, one still in it is pushed out) and by
## qa_field_march_1035 (no soldier footprint in a solid on any frame). Its own instance, prepared in slices
## like the lanes, so the hunts' lanes are not touched. Round 4: also the forest layer's trees, rocks and the
## adventure's landmarks round the town (data/field_march/field_forest.json).
## Built for reuse: hunts and adventure squads may take the same tables next.

const FieldRules = preload("res://src/field_march/field_rules.gd")
const WALL_PARTS := ["footing", "tower_footing", "tower_base_stone", "gate_doors"]
## Footprints of a soldier for the solids: a disc on foot; a rider's horse as three discs along its heading.
const FOOT_R := 0.36
const RIDER_R := 0.5
const RIDER_AHEAD := 0.8

## The gate scene is read in cells of GATE_CELL of its own units, between GATE_LOW and GATE_HIGH of them above
## its origin (a soldier's body; its ground slab lies below).
const GATE_CELL := 0.25
const GATE_LOW := 0.16
const GATE_HIGH := 1.05


## Round 5 (R5.2): the meadow band of this city (OwnerTrees.yard_context, set by field_march.gd before prepare).
var meadow: Dictionary = {}


func add_wall() -> void:
	# Round 4 (R4.2): the forest layer's own trees, rocks, fallen trunks and the adventure's landmarks round the
	# town (data/field_march/field_forest.json, the same discs as the spot rules and the server); round 5: the
	# trees and trunks of the meadow band are not there.
	var forest: Dictionary = FieldRules.forest_data()
	for section: String in ["trees", "rocks", "trunks", "marks"]:
		for d: Array in forest.get(section, []):
			if maxf(absf(float(d[0])), absf(float(d[1]))) > FieldRules.FIELD_BOUND + 10.0:
				continue
			if section in ["trees", "trunks"] and FieldRules.in_meadow(meadow, Vector2(float(d[3]), float(d[4])) if d.size() > 4 else Vector2(float(d[0]), float(d[1]))):
				continue
			add_disc(Vector2(float(d[0]), float(d[1])), float(d[2]))
	var walls = stage.walls
	if walls == null or not walls.visible or walls.radii.size() != walls.SAMPLES:
		return
	var parts := {}
	walls.collect(parts)
	for label: String in WALL_PARTS:
		for xform: Transform3D in parts.get(label, {}).get("transforms", []):
			add_transformed_box(xform, Vector2.ZERO, Vector2(0.5, 0.5))
	# The main gate's own scene (the B18 level scene): its posts and palisade as they are modelled — every part
	# of its meshes between GATE_LOW and GATE_HIGH above its ground, rasterised on its own axes — not the
	# box round the whole scene (its ground slab reaches far out in front of the wall and is walked over).
	var gate: Node3D = stage.gate_node
	if walls.custom_main_gate and is_instance_valid(gate):
		_add_scene(gate)


## The solid parts of a scene (its meshes' triangles between GATE_LOW and GATE_HIGH, in its own axes), as boxes:
## each row of occupied cells merged into runs.
func _add_scene(scene: Node3D) -> void:
	var inv := scene.global_transform.affine_inverse()
	var occupied := {}
	for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		if mesh.mesh == null:
			continue
		var to_local: Transform3D = inv * mesh.global_transform
		for s in mesh.mesh.get_surface_count():
			var arrays: Array = mesh.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
			var count := idx.size() if not idx.is_empty() else verts.size()
			for k in range(0, count - 2, 3):
				var a: Vector3 = to_local * verts[idx[k] if not idx.is_empty() else k]
				var b: Vector3 = to_local * verts[idx[k + 1] if not idx.is_empty() else k + 1]
				var c: Vector3 = to_local * verts[idx[k + 2] if not idx.is_empty() else k + 2]
				if maxf(a.y, maxf(b.y, c.y)) < GATE_LOW or minf(a.y, minf(b.y, c.y)) > GATE_HIGH:
					continue
				var n := maxi(1, ceili(maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a))) / GATE_CELL))
				for i in n + 1:
					for j in n + 1 - i:
						var p: Vector3 = a + (b - a) * (float(i) / n) + (c - a) * (float(j) / n)
						if p.y >= GATE_LOW and p.y <= GATE_HIGH:
							occupied[Vector2i(floori(p.x / GATE_CELL), floori(p.z / GATE_CELL))] = true
	var rows := {}
	for cell: Vector2i in occupied:
		if not rows.has(cell.y):
			rows[cell.y] = []
		rows[cell.y].append(cell.x)
	for z: int in rows:
		var xs: Array = rows[z]
		xs.sort()
		var start: int = xs[0]
		for i in range(1, xs.size() + 1):
			if i == xs.size() or int(xs[i]) != int(xs[i - 1]) + 1:
				var end: int = xs[i - 1]
				var centre := Vector2((start + end + 1) * 0.5, z + 0.5) * GATE_CELL
				add_transformed_box(scene.global_transform, centre, Vector2((end - start + 1) * 0.5, 0.5) * GATE_CELL)
				if i < xs.size():
					start = xs[i]


## The discs of a soldier's footprint at p facing `forward` (unit, on the ground): [centre, radius] pairs.
static func footprint(p: Vector2, forward: Vector2, rider: bool, scale: float) -> Array:
	if not rider:
		return [[p, FOOT_R * scale]]
	var ahead := forward * RIDER_AHEAD * scale
	return [[p, RIDER_R * scale], [p + ahead, RIDER_R * scale], [p - ahead, RIDER_R * scale]]


## How deep a soldier's footprint stands in a solid (0 when clear).
func intrusion(p: Vector2, forward: Vector2, rider: bool, scale: float) -> float:
	var worst := 0.0
	for disc: Array in footprint(p, forward, rider, scale):
		worst = maxf(worst, float(disc[1]) - clearance(disc[0], float(disc[1]) + 0.01))
	return worst


## The soldier moved (as one) out of every solid its footprint overlaps: each disc pushed out in turn,
## the body following the largest push, a few times over.
func free_place(p: Vector2, forward: Vector2, rider: bool, scale: float) -> Vector2:
	if cells.is_empty():
		return p
	for _pass in 4:
		var best := Vector2.ZERO
		for disc: Array in footprint(p, forward, rider, scale):
			var c: Vector2 = disc[0]
			var push := push_out(c, float(disc[1]) + 0.02) - c
			if push.length_squared() > best.length_squared():
				best = push
		if best == Vector2.ZERO:
			return p
		p += best
	return p
