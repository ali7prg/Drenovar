extends RefCounted
## Visual continuation of the main gate's existing road to the southeast fork
## of the bridge trail. It belongs to the forest ribbon, not to the atlas graph,
## the walk tables or the player's exploration state.

const YardRule = preload("res://src/trees/yard_rule.gd")
const FieldRules = preload("res://src/field_march/field_rules.gd")
const CELL := 0.8
const FORK := "lf_junction_se"

static func points(stage: Node, atlas, terrain) -> PackedVector3Array:
	var out := PackedVector3Array()
	var walls: Variant = stage.get("walls")
	if walls == null or not walls.visible or walls.gate_roads.is_empty() or not atlas.landmark_by_id.has(FORK):
		return out
	var start: Vector2 = walls.gate_roads[0][1]
	var fork: Dictionary = atlas.landmark_by_id[FORK].center
	var end := Vector2(fork.x, fork.z)
	if start.distance_squared_to(end) < 1.0:
		return out

	# Use the static trunk positions even after felling. Moving the town or
	# upgrading its gate may change the approach, cutting a tree must not.
	var area := Rect2(start, Vector2.ZERO).expand(end).grow(12.0)
	var obstacles := PackedVector3Array()
	for tree: Dictionary in stage.data.woods:
		var p := YardRule.drawn_spot(tree)
		if area.has_point(p) and not walls.blocks(p.x, p.y) and not YardRule.is_meadow(tree.id):
			obstacles.append(Vector3(p.x, p.y, FieldRules.TRUNK_R))
	var forest := FieldRules.forest_data()
	for key in ["trees", "rocks", "trunks", "marks"]:
		for disc: Array in forest.get(key, []):
			if area.has_point(Vector2(disc[0], disc[1])):
				obstacles.append(Vector3(disc[0], disc[1], disc[2]))

	# Bake only the short gap on this wall plan. Keep the wider fringe clear
	# when possible, otherwise allow the grass at the very edge under the trees.
	for margin in [1.95, 1.48]:
		var line := find_line(start, end, obstacles, margin)
		if line.size() < 2:
			continue
		for p: Vector2 in line:
			var y: float = terrain.ground_height(p.x, p.y)
			if y < atlas.WATER_LEVEL + 0.25 or atlas.river_bank_distance(p.x, p.y) < 1.35 or walls.inside(p.x, p.y, -2.5):
				out.clear()
				break
			out.append(Vector3(p.x, y, p.y))
		if not out.is_empty():
			break
	return out

static func find_line(start: Vector2, end: Vector2, obstacles: PackedVector3Array, margin: float) -> PackedVector2Array:
	var a := Vector2i((start / CELL).round())
	var b := Vector2i((end / CELL).round())
	var grid := AStarGrid2D.new()
	grid.region = Rect2i(a, Vector2i.ONE).expand(b).grow(9)
	grid.cell_size = Vector2.ONE * CELL
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	for obstacle in obstacles:
		var p := Vector2(obstacle.x, obstacle.y)
		var r := obstacle.z + margin
		var lo := Vector2i(((p - Vector2.ONE * r) / CELL).ceil()).max(grid.region.position)
		var hi := Vector2i(((p + Vector2.ONE * r) / CELL).floor()).min(grid.region.end - Vector2i.ONE)
		for z in range(lo.y, hi.y + 1):
			for x in range(lo.x, hi.x + 1):
				if p.distance_squared_to(Vector2(x, z) * CELL) < r * r:
					grid.set_point_solid(Vector2i(x, z))
	if grid.is_point_solid(a) or grid.is_point_solid(b):
		return PackedVector2Array()
	var line := grid.get_point_path(a, b)
	if line.size() < 2:
		return PackedVector2Array()
	line[0] = start
	line[-1] = end
	# Soften grid turns with fixed endpoints, then sample the same metre-
	# scale terrain as the existing ribbons, including along the shoulders.
	for pass_index in 4:
		var prior := line.duplicate()
		for i in range(1, line.size() - 1):
			line[i] = prior[i] * 0.5 + (prior[i - 1] + prior[i + 1]) * 0.25
	var samples := PackedVector2Array([start])
	for i in range(1, line.size()):
		var steps := maxi(1, ceili(line[i].distance_to(line[i - 1]) / 0.5))
		for k in range(1, steps + 1):
			samples.append(line[i - 1].lerp(line[i], float(k) / steps))
	return samples
