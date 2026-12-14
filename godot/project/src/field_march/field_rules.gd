extends RefCounted
## Build 1035 «войско в любое место» (server patch field-march-v1, drenovar-server v6/field.mjs): where an
## army may stand in the open field of the city map, checked on the device the way the server checks it
## (checkPoint): a pin turns red under the finger with the server's own reason and nothing is asked of the
## server while an army is dragged. The server stays final: a refused order rolls back with its reason.
##
## Every rule is measured with the army's own block radius r (field_block.gd radius_for: the same layout as the
## server's field-block.mjs); a tap on the ground, before an army is chosen, uses the smallest block
## (TAP_RADIUS) and the troop window's preview asks the server again with the army chosen.
##  · |x|, |z| ≤ FIELD_BOUND and open, dry, gentle ground (river_shape.plantable, the server's plantable());
##    not on a building's plot (5 m square, validCityPoint) — BLOCKED;
##  · round 4 (R4.2): the whole body (r + 1) on land the player has seen — the adventure's fog cells the
##    server sends (state.adventure.fog.visibleBase64; without them the city map's own square), and the cells round
##    the city beasts' lairs (beasts-visible-1035 round 10: BeastGlades.fog_bits_of, set_lairs) — FOG;
##  · outside the wall line the client draws (the plan it sends, march_wall: centre, radii rounded to 0.1 m),
##    or the server's yard plan when no wall is drawn (Town Hall I: yardPlan) — INSIDE; and r + PALISADE
##    beyond it (half the thickest wall footing, 1.13 m, and 1.5 m of free ground) — NEAR_WALL;
##  · clear of every gate of the wall plan: half the opening (its half width in samples + 0.5), the gate
##    towers (GATE_TOWER) and r — GATE;
##  · the standing block r + SOLID_GAP clear of every solid (solids.mjs blocker): the map's edge and water at
##    the spot and on two rings (r/2: 8 points, r: 16 points) — BLOCKED; a building's plot — BUILDINGS; a
##    live tree's trunk (data.woods, village trees only in a kingdom city, on plantable ground, not felled and
##    not gone by the forest-yard rule, where the forest layer draws it: data/field_march/field_forest.json
##    remap) or one of the forest layer's own trees — TREES; its rocks, fallen trunks and the adventure's
##    landmarks (the same file) — BLOCKED;
##  · round 4: r + LAIR_GAP from a city beast's lair and patrol (state.encounters) — LAIR;
##  · r + the other army's radius + SPACING_GAP from another field army's spot (its own spot excluded while
##    it is moved) — TAKEN.
## Texts are the server's (field.mjs), so the reason on the pin and the reason of a refusal read the same.

const RiverShape = preload("res://src/river/river_shape.gd")
const YardRule = preload("res://src/trees/yard_rule.gd")
const BeastGlades = preload("res://src/beasts/beast_glades.gd")  # beasts-visible-1035: the glades round the beasts' lairs

## Round 4 (R4.2): the field is the known land round the town; a block's body stays 10 m inside the fog
## clouds' clear half (124 m, src/fog/edge_clouds.gd CLEAR_HALF); the server's solids.mjs FIELD_BOUND.
const FIELD_BOUND := 114.0
const CITY_LIMIT := FIELD_BOUND
const CITY_BOUND := FIELD_BOUND
const LAIR_GAP := 4.0
## A gate whose field point is in a beast's way is passed over for one this much farther (wall-route.mjs BEAST_DETOUR).
const BEAST_DETOUR := 30.0
const FOREST := "res://data/field_march/field_forest.json"
## The adventure's fog cells (fog.mjs FOG_SPEC): 4 m cells from -112, 56 x 56.
const FOG_MIN := -112.0
const FOG_CELL := 4.0
const FOG_SIDE := 56
const PALISADE := 2.63
const GATE_TOWER := 4.5
const SPACING_GAP := 1.0
const SOLID_GAP := 1.0
const TRUNK_R := 0.4
## The block of one foot soldier (field_block.gd radius_for({"ENG-01": 1})); field.mjs FIELD_TAP_RADIUS.
const TAP_RADIUS := 0.6801
## The largest block drawn (24 riders, or 20 riders and 2 crossbowmen: 6.85 m).
const BLOCK_RADIUS := 6.9
const WALL_SAMPLES := 144
## A tap further out than this is not a field tap.
const TAP_REACH := FIELD_BOUND
## Server yard plan (navigation.mjs yardPlan / wallRadius) for a town without a wall.
const YARD_BY_HALL := [31.0, 31.0, 34.0, 38.0, 42.0, 46.0]
const WALL_ASPECT_X := 1.1
const WALL_SHAPE := 2.6
const WALL_BUILDING_CLEARANCE := 12.0
const WALL_SMOOTH := PI / 22.0

const INSIDE := "Выберите место за стенами поселения"
const NEAR_WALL := "Слишком близко к стене"
const GATE := "Не загораживайте ворота"
const BLOCKED := "Сюда войско пройти не может"
const TAKEN := "Здесь уже стоит ваш отряд"
const TREES := "Мешают деревья"
const BUILDINGS := "Мешают постройки"
const HERE := "Отряд уже здесь"
const FOG := "Местность не разведана"
const LAIR := "Здесь логово зверя"

## The wall plan the server is sent (march_wall) or {}: cx, cz, radii (0.1 m), gates.
var wall: Dictionary = {}
var radii := PackedFloat32Array()
var centre := Vector2.ZERO
## Gates of the wall plan: [Vector2 centre on the wall line, float keep-clear radius] (field.mjs gateSpots).
var gate_spots: Array = []
## Without a wall: the server's yard (centre, half, blocks [angle, need, spread]).
var yard_half := 0.0
var yard_blocks: Array = []
## Building plots (Vector2) and other field armies' spots: refreshed with the state.
var plots: PackedVector2Array = PackedVector2Array()
var spots: Array = []  # [army id, Vector2, block radius]
## The solids' discs (live trees at their drawn spots, the forest layer's trees, rocks and landmarks): centre,
## radius, kind (TREES / BLOCKED), and a 4 m hash of them.
var trees := PackedVector2Array()
var tree_r := PackedFloat32Array()
var tree_kind := PackedStringArray()
var tree_cells := {}
var reach_max := TRUNK_R
## Round 5 (R5.1): the same discs in 64-bit (x, z, r triples) and the building plots (x, z pairs), for the reach
## map (field_reach.gd measures them exactly as the server does).
var discs64 := PackedFloat64Array()
var plots64 := PackedFloat64Array()
## The fog cells seen (bits, fog.mjs order) and the city's beasts (polylines).
var fog_bits := PackedByteArray()
var lairs: Array = []
static var forest: Dictionary = {}


## From the client's wall plan (march_wall) or, without one, the server's yard rule for this hall.
func set_plan(wall_plan: Dictionary, hall_level: int, yard_centre: Vector2, building_points: Array) -> void:
	wall = wall_plan
	plots = PackedVector2Array(building_points)
	if not wall.is_empty():
		centre = Vector2(float(wall.cx), float(wall.cz))
		radii = PackedFloat32Array(wall.radii)
		yard_blocks = []
		gate_spots = []
		for gate: Array in wall.get("gates", []):
			var g := int(gate[0])
			var r: float = radii[g]
			var angle := TAU * g / WALL_SAMPLES
			var step := TAU * r / WALL_SAMPLES
			gate_spots.append([centre + Vector2(cos(angle), sin(angle)) * r, (float(gate[1]) + 0.5) * step + GATE_TOWER])
		return
	gate_spots = []
	radii = PackedFloat32Array()
	centre = yard_centre
	yard_half = YARD_BY_HALL[clampi(hall_level, 1, 5)]
	yard_blocks = []
	for q: Vector2 in building_points:
		var d := q.distance_to(centre)
		var spread := PI if d <= WALL_BUILDING_CLEARANCE else asin(WALL_BUILDING_CLEARANCE / d) + WALL_SMOOTH
		yard_blocks.append([atan2(q.y - centre.y, q.x - centre.x), d + WALL_BUILDING_CLEARANCE, spread])


## Metres beyond the wall line (negative inside): the server's wallOffset / lairSight.outside.
func wall_offset(p: Vector2) -> float:
	if radii.size() == WALL_SAMPLES:
		var f := fposmod(atan2(p.y - centre.y, p.x - centre.x), TAU) / TAU * WALL_SAMPLES
		var i := int(floor(f)) % WALL_SAMPLES
		var r: float = radii[i] + (radii[(i + 1) % WALL_SAMPLES] - radii[i]) * (f - floor(f))
		return p.distance_to(centre) - r
	var d := p.distance_to(centre)
	if d < 1.0:
		return -INF
	var angle := atan2(p.y - centre.y, p.x - centre.x)
	var cx := absf(cos(angle)) / WALL_ASPECT_X
	var cz := absf(sin(angle))
	var r: float = yard_half / pow(pow(cx, WALL_SHAPE) + pow(cz, WALL_SHAPE), 1.0 / WALL_SHAPE)
	for b: Array in yard_blocks:
		var gap := absf(fposmod(angle - float(b[0]) + PI, TAU) - PI)
		if gap <= float(b[2]):
			r = maxf(r, float(b[1]))
	return d - r


## The forest layer's solids (data/field_march/field_forest.json, the server's v6/field-forest.json).
static func forest_data() -> Dictionary:
	if forest.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FOREST))
		forest = parsed if parsed is Dictionary else {"remap": {}, "trees": [], "rocks": [], "marks": []}
	return forest


## Where the forest layer draws a resource tree (its own spot when the plan leaves it there).
static func drawn_at(tree: Dictionary) -> Vector2:
	var at: Variant = forest_data().remap.get(tree.id)
	return Vector2(float(at[0]), float(at[1])) if at is Array else Vector2(float(tree.p[0]), float(tree.p[2]))


## Round 5 (R5.2): the meadow band round the town from Town Hall III (YardRule: the server's yard line plus its
## margin, or the troops' district): no tree of any layer there — the plan's own trees and the fallen trunks
## (a log whole, by its own spot) are left out (the server's solids.mjs meadowRule; forest_world.gd draws none).
## ctx: OwnerTrees.yard_context (empty: no band).
static func in_meadow(ctx: Dictionary, p: Vector2) -> bool:
	return not ctx.is_empty() and YardRule.in_yard(ctx.city, ctx.plan, int(ctx.level), p)


## The live trees (positions of their trunks), with the forest layer's own trees, rocks, fallen trunks and
## landmarks (round 5: the trees and trunks in the meadow band of `ctx` left out).
func set_trees(points: PackedVector2Array, ctx: Dictionary = {}, points64: PackedFloat64Array = PackedFloat64Array()) -> void:
	trees = PackedVector2Array()
	tree_r = PackedFloat32Array()
	tree_kind = PackedStringArray()
	discs64 = PackedFloat64Array()
	reach_max = TRUNK_R
	var bound := FIELD_BOUND + 10.0
	for k in points.size():
		var q := points[k]
		if maxf(absf(q.x), absf(q.y)) <= bound:
			trees.append(q)
			tree_r.append(TRUNK_R)
			tree_kind.append(TREES)
			if points64.size() == points.size() * 2:
				discs64.append_array(PackedFloat64Array([points64[k * 2], points64[k * 2 + 1], TRUNK_R]))
			else:
				discs64.append_array(PackedFloat64Array([q.x, q.y, TRUNK_R]))
	var data := forest_data()
	var glades: Array = ctx.get("glades", [])
	for section: Array in [[data.trees, TREES, true, true], [data.rocks, BLOCKED, false, true], [data.get("trunks", []), BLOCKED, true, true], [data.marks, BLOCKED, false, false]]:
		for d: Array in section[0]:
			var q := Vector2(float(d[0]), float(d[1]))
			if maxf(absf(q.x), absf(q.y)) > bound:
				continue
			if section[2] and in_meadow(ctx, Vector2(float(d[3]), float(d[4])) if d.size() > 4 else q):
				continue
			# beasts-visible-1035: no tree, rock or fallen trunk (by its own spot) in a beast's glade (BeastGlades,
			# the server's solids.mjs); the landmarks stay
			if section[3] and BeastGlades.covers(Vector2(float(d[3]), float(d[4])) if d.size() > 4 else q, 0.0, glades):
				continue
			trees.append(q)
			tree_r.append(float(d[2]))
			tree_kind.append(section[1])
			discs64.append_array(PackedFloat64Array([float(d[0]), float(d[1]), float(d[2])]))
			reach_max = maxf(reach_max, float(d[2]))
	tree_cells.clear()
	for i in trees.size():
		var cell := Vector2i(floori(trees[i].x / 4.0), floori(trees[i].y / 4.0))
		if not tree_cells.has(cell):
			tree_cells[cell] = PackedInt32Array()
		var list: PackedInt32Array = tree_cells[cell]
		list.append(i)
		tree_cells[cell] = list


## The fog cells seen: the server's projection (base64, fog.mjs bit order), else the city map's square.
func set_fog(visible_base64: String) -> void:
	fog_bits = Marshalls.base64_to_raw(visible_base64) if not visible_base64.is_empty() else PackedByteArray()
	if fog_bits.size() != ceili(FOG_SIDE * FOG_SIDE / 8.0):
		fog_bits = PackedByteArray()
		fog_bits.resize(ceili(FOG_SIDE * FOG_SIDE / 8.0))
		for z in range(-54, 55, 4):
			for x in range(-54, 55, 4):
				var i := _fog_cell(float(x), float(z))
				fog_bits[i >> 3] |= 1 << (i & 7)


static func _fog_cell(x: float, z: float) -> int:
	var c := floori((x - FOG_MIN) / FOG_CELL)
	var r := floori((z - FOG_MIN) / FOG_CELL)
	return -1 if c < 0 or r < 0 or c >= FOG_SIDE or r >= FOG_SIDE else r * FOG_SIDE + c


func seen(x: float, z: float) -> bool:
	if fog_bits.is_empty():
		set_fog("")
	var i := _fog_cell(x, z)
	return i >= 0 and (fog_bits[i >> 3] & (1 << (i & 7))) != 0


## wall-route.mjs bodySeen: the centre and two rings (8 and 16 points) of a body of radius r on seen land.
func body_seen(q: Vector2, r: float) -> bool:
	if not seen(q.x, q.y):
		return false
	for k in 16:
		var a := k * PI / 8.0
		if not seen(q.x + cos(a) * r, q.y + sin(a) * r):
			return false
		if k % 2 == 0 and not seen(q.x + cos(a) * r * 0.5, q.y + sin(a) * r * 0.5):
			return false
	return true


## The city's beasts (state.encounters on the city map): home and patrol as a polyline each.
func set_lairs(encounters: Array) -> void:
	lairs = []
	for e: Variant in encounters:
		if not (e is Dictionary) or str(e.get("map", "city")) != "city":
			continue
		var line := PackedVector2Array()
		var start: Variant = e.get("home", e.get("position"))
		if start is Dictionary:
			line.append(Vector2(float(start.x), float(start.z)))
		for q: Variant in e.get("patrol", []):
			if q is Dictionary:
				line.append(Vector2(float(q.x), float(q.z)))
		if not line.is_empty():
			lairs.append(line)
	# [beasts-visible-1035 hook] round 10: the ground round a beast's lair is seen land (the server's field.mjs
	# fieldSeenBytes ORs the same cells, lair-room.mjs lairFogCells)
	if fog_bits.is_empty():
		set_fog("")
	BeastGlades.add_fog(fog_bits, BeastGlades.fog_bits_of(encounters))


static func lair_gap(q: Vector2, line: PackedVector2Array) -> float:
	if line.size() == 1:
		return q.distance_to(line[0])
	var best := INF
	for i in range(1, line.size()):
		best = minf(best, Geometry2D.get_closest_point_to_segment(q, line[i - 1], line[i]).distance_to(q))
	return best


## Metres from p to the nearest disc's edge (searched up to `cap`) and its kind: solids.mjs discClearance.
func disc_clearance(p: Vector2, cap: float) -> Array:
	var best := cap
	var kind := ""
	var span := cap + reach_max
	for cx in range(floori((p.x - span) / 4.0), floori((p.x + span) / 4.0) + 1):
		for cz in range(floori((p.y - span) / 4.0), floori((p.y + span) / 4.0) + 1):
			var list: Variant = tree_cells.get(Vector2i(cx, cz))
			if list == null:
				continue
			for i: int in list:
				var d := p.distance_to(trees[i]) - tree_r[i]
				if d < best:
					best = d
					kind = tree_kind[i]
	return [best, kind]


func tree_clearance(p: Vector2, cap: float) -> float:
	return float(disc_clearance(p, cap)[0])


## solids.mjs blocker(): what a body of `radius` at p stands on or against ("" when nothing).
func blocker(p: Vector2, radius: float) -> String:
	if maxf(absf(p.x), absf(p.y)) > CITY_BOUND:
		return BLOCKED
	var ring := [Vector2.ZERO]
	for k in 8:
		ring.append(Vector2(cos(k * PI / 4.0), sin(k * PI / 4.0)) * radius * 0.5)
	for k in 16:
		ring.append(Vector2(cos(k * PI / 8.0), sin(k * PI / 8.0)) * radius)
	for d: Vector2 in ring:
		var q := p + d
		if maxf(absf(q.x), absf(q.y)) > CITY_BOUND or not RiverShape.plantable(q.x, q.y):
			return BLOCKED
	for b: Vector2 in plots:
		if maxf(absf(p.x - b.x), absf(p.y - b.y)) - 5.0 < radius:
			return BUILDINGS
	var near := disc_clearance(p, radius + 1.0)
	if float(near[0]) < radius:
		return str(near[1])
	return ""


## "" where an army of block radius `radius` may stand, else the server's reason. `except`: the army being moved.
func check(p: Vector2, except := "", radius := TAP_RADIUS) -> String:
	var q := Vector2(roundf(p.x * 100.0) / 100.0, roundf(p.y * 100.0) / 100.0)
	if maxf(absf(q.x), absf(q.y)) > FIELD_BOUND or not RiverShape.plantable(q.x, q.y):
		return BLOCKED
	for b: Vector2 in plots:
		if absf(q.x - b.x) < 5.0 and absf(q.y - b.y) < 5.0:
			return BLOCKED
	if not body_seen(q, radius + SOLID_GAP):
		return FOG
	var outside := wall_offset(q)
	if outside <= 0.0:
		return INSIDE
	if outside < radius + PALISADE:
		return NEAR_WALL
	for gate: Array in gate_spots:
		if (gate[0] as Vector2).distance_to(q) < float(gate[1]) + radius:
			return GATE
	var solid := blocker(q, radius + SOLID_GAP)
	if not solid.is_empty():
		return solid
	for line: PackedVector2Array in lairs:
		if lair_gap(q, line) < radius + LAIR_GAP:
			return LAIR
	for spot: Array in spots:
		if spot[0] != except and (spot[1] as Vector2).distance_to(q) < radius + float(spot[2]) + SPACING_GAP:
			return TAKEN
	return ""


## Round 5 (R5.1): the gates' field points for a block of radius r (wall-route.mjs gatePoints / gatePoint): on
## the gate's radius r + GATE_TOWER beyond the wall line, up to GATE_STEPS steps of GATE_FROM further where a
## solid, unseen land or a beast is in the way; a gate with none clear of the beasts keeps its plain point
## (beasts: true). [{gate, x, z, beasts}] in 64-bit, rounded as the server rounds.
const GATE_FROM := 0.5
const GATE_STEPS := 12
func gate_points(r: float) -> Array:
	var out: Array = []
	if wall.is_empty() or (wall.get("radii", []) as Array).size() != WALL_SAMPLES:
		return out
	for gate: Array in wall.get("gates", []):
		var g := int(gate[0])
		var clear := _gate_point(g, r, true)
		if clear.size() == 2:
			out.append({"gate": g, "x": clear[0], "z": clear[1], "beasts": false})
			continue
		var plain := _gate_point(g, r, false)
		if plain.size() == 2:
			out.append({"gate": g, "x": plain[0], "z": plain[1], "beasts": true})
	return out


func _gate_point(g: int, r: float, keep_off_beasts: bool) -> Array:
	var a := float(g) / WALL_SAMPLES * TAU
	var dx := cos(a)
	var dz := sin(a)
	var rg := float(wall.radii[g])
	var cx := float(wall.cx)
	var cz := float(wall.cz)
	for k in GATE_STEPS + 1:
		var m := r + GATE_TOWER + k * GATE_FROM
		var x: float = floor((cx + dx * (rg + m)) * 100.0 + 0.5) / 100.0
		var z: float = floor((cz + dz * (rg + m)) * 100.0 + 0.5) / 100.0
		var q := Vector2(x, z)
		if not blocker(q, r + SOLID_GAP).is_empty() or not body_seen(q, r + SOLID_GAP):
			continue
		if keep_off_beasts and not lairs.all(func(line: PackedVector2Array) -> bool: return lair_gap(q, line) >= r + LAIR_GAP):
			continue
		return [x, z]
	return []


## woodland.js plotPosition in 64-bit (yard_rule.gd plot_position's rule): [x, z] or [].
static func plot_xy(id: String, woods: Dictionary = {}) -> Array:
	if id.begins_with("v1-"):
		var n := id.trim_prefix("v1-")
		if n.is_valid_int() and int(n) >= 0 and int(n) < YardRule.VILLAGE_PLOTS.size() and str(int(n)) == n:
			var p: Array = YardRule.VILLAGE_PLOTS[int(n)]
			return [float(p[0]), float(p[1])]
		return []
	if id.begins_with("plot-"):
		var m := id.trim_prefix("plot-")
		if not m.is_empty() and RegEx.create_from_string("^[0-9]+$").search(m) != null:
			var k := int(m)
			return [(k % 6 - 2.5) * 12.0 * 0.82, (floori(k / 6.0) - 2.5) * 12.0 * 0.82] if k < 36 else []
		return []
	if id.begins_with("site-"):
		var tree: Variant = woods.get(id.substr(5))
		if tree is Dictionary:
			return [float(tree.p[0]), float(tree.p[2])]
	return []


## The building plots of this city in 64-bit (solids.mjs: every building's plotPosition).
func set_plots64(city: Dictionary, woods: Dictionary) -> void:
	plots64 = PackedFloat64Array()
	for b: Dictionary in city.get("buildings", []):
		var at := plot_xy(str(b.get("plotId", "")), woods)
		if at.size() == 2:
			plots64.append_array(PackedFloat64Array([at[0], at[1]]))


## Where the forest layer draws this tree, in 64-bit (drawn_at).
static func drawn_xz(tree: Dictionary) -> Array:
	var at: Variant = forest_data().remap.get(tree.id)
	return [float(at[0]), float(at[1])] if at is Array else [float(tree.p[0]), float(tree.p[2])]


## Whether a tap here is a tap on the open field (outside the town, on or near the city map).
func field_tap(p: Vector2) -> bool:
	return maxf(absf(p.x), absf(p.y)) <= TAP_REACH and wall_offset(p) >= 0.0
