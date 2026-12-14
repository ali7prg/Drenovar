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

## Footprints of a soldier for the solids: a disc on foot; a rider's horse as three discs along its heading.
const FOOT_R := 0.36
const RIDER_R := 0.5
const RIDER_AHEAD := 0.8
## Build 1035, solids (task #12): the table itself (the forest layer, the wall from city_walls.gd's parts, the main
## gate scene, the meadow band) is march_lanes.gd's now, shared by every march on the city map.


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
