extends RefCounted
## Build 1035: which server trees (TREE_POOL / data.woods) are out of the game. The server applies the same
## rule (drenovar-server patch); this file is an exact port of its functions, so client and server agree on
## every id:
##  1. the meadow trees: the young trees between the inner groves of the owner tree plan, by id
##     (data/trees/owner_meadow_ids.json), removed at every hall level;
##  2. the yard trees: from Town Hall III a tree inside the server's yard line plus YARD_MARGIN metres, or
##     inside the troop district plus DISTRICT_MARGIN metres:
##       wallLevel(city) >= 3 and (lairSight(yardPlan(city), t).outside < M or insideDistrict(city, t, M2))
## Ported from DRENOVAR-Server-v92: gameplay37/server/navigation.mjs (YARD_BY_HALL, WALL_ASPECT_X, WALL_SHAPE,
## WALL_BUILDING_CLEARANCE, WALL_SMOOTH, wallLevel, yardPlan, wallRadius, lairSight), dist/city/woodland.js
## (plotPosition), dist/city/village-layout29.js (VILLAGE_PLOTS) and dist/city/garrison-layout.js
## (insideDistrict). M and M2 were measured by qa_trees_1035 (-- --yard): with them no tree the server keeps
## stands inside the client's drawn wall (city_walls.gd) or within 1 m outside it, in every QA layout.
## A removed tree is not drawn, not tappable, not offered to the workers and leaves no stump.

const MapProfile = preload("res://src/map_profile.gd")
const MEADOW_IDS := "res://data/trees/owner_meadow_ids.json"
## Round 3 of the field march (R3.2): M is the meadow band round the town where armies stand and walk round
## the wall (it was 6 m, measured by qa_trees_1035 --yard as the least that keeps trees off the drawn wall).
const YARD_MARGIN := 18.0         # M (server forest-yard.mjs YARD_TREE_MARGIN)
const DISTRICT_MARGIN := 16.0     # M2
const FROM_HALL := 3

const YARD_BY_HALL := [31.0, 31.0, 34.0, 38.0, 42.0, 46.0]
const WALL_ASPECT_X := 1.1
const WALL_SHAPE := 2.6
const WALL_BUILDING_CLEARANCE := 12.0
const WALL_SMOOTH := PI / 22.0
const VILLAGE_PLOTS := [[-5, -5], [-16, -5], [7, -4], [-5, 8], [-19, 10], [9, 11], [-6, -21], [9, -20], [-22, -21], [-33, -5],
	[-33, 11], [-20, 26], [-5, 26], [10, 27], [24, 12], [24, -5], [24, -22], [-35, -23], [-34, 29], [-18, 43], [-3, 43],
	[12, 44], [28, 30], [39, 13], [39, -5], [-50, -8], [-49, 10], [-48, 28], [-35, 45], [-21, -38], [-6, -38], [9, -38],
	[26, -39], [-38, -40], [-51, -26], [40, -24]]

static var _meadow: Dictionary = {}
static var _meadow_loaded := false
## Round 5 of the field march (R5.2): the forest layer draws a tree at its owner-plan slot (the remap of
## data/field_march/field_forest.json; the server's forest-yard.mjs drawnAt): a tree drawn in the meadow band is
## gone too, wherever its own spot is, so the band clears every tree layer.
const FOREST := "res://data/field_march/field_forest.json"
static var _remap: Dictionary = {}
static var _remap_loaded := false


## Where the forest layer draws this tree (its remapped slot, else its own spot).
static func drawn_spot(tree: Dictionary) -> Vector2:
	# Legacy servers target each tree at its original TREE_POOL coordinate.
	if MapProfile.legacy:
		return Vector2(float(tree.p[0]), float(tree.p[2]))
	if not _remap_loaded:
		_remap_loaded = true
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FOREST)) if FileAccess.file_exists(FOREST) else null
		if parsed is Dictionary and parsed.get("remap") is Dictionary:
			_remap = parsed.remap
	var at: Variant = _remap.get(String(tree.get("id", "")))
	return Vector2(float(at[0]), float(at[1])) if at is Array else Vector2(float(tree.p[0]), float(tree.p[2]))


static func meadow_ids() -> Dictionary:
	if not _meadow_loaded:
		_meadow_loaded = true
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(MEADOW_IDS)) if FileAccess.file_exists(MEADOW_IDS) else null
		if parsed is Array:
			for id in parsed:
				_meadow[String(id)] = true
	return _meadow


static func is_meadow(id: String) -> bool:
	return meadow_ids().has(id)


## base type of a building type (kingdom29 baseType: defs.get(type)?.base ?? type); bases: {type: base}.
static func base_type(type: String, bases: Dictionary) -> String:
	return String(bases.get(type, type))


static func bases_of(data: Dictionary) -> Dictionary:
	var out := {}
	for definition in data.get("buildings", []):
		out[String(definition.id)] = String(definition.get("base", definition.id))
	return out


## woodland.js plotPosition(id) (null -> Vector2.INF). woods: {id: tree} for "site-<tree id>" plots.
static func plot_position(id: String, woods: Dictionary = {}) -> Vector2:
	if id.begins_with("v1-"):
		var n := id.trim_prefix("v1-")
		if n.is_valid_int() and int(n) >= 0 and int(n) < VILLAGE_PLOTS.size() and str(int(n)) == n:
			var p: Array = VILLAGE_PLOTS[int(n)]
			return Vector2(float(p[0]), float(p[1]))
		return Vector2.INF
	if id.begins_with("plot-"):
		# /^plot-(\d+)$/ and Number(digits) < 36
		var m := id.trim_prefix("plot-")
		if not m.is_empty() and RegEx.create_from_string("^[0-9]+$").search(m) != null:
			var k := int(m)
			return Vector2((k % 6 - 2.5) * 12.0 * 0.82, (floori(k / 6.0) - 2.5) * 12.0 * 0.82) if k < 36 else Vector2.INF
		return Vector2.INF
	if id.begins_with("site-"):
		var tree: Variant = woods.get(id.substr(5))
		if tree is Dictionary:
			return Vector2(float(tree.p[0]), float(tree.p[2]))
	return Vector2.INF


## navigation.mjs wallLevel(city): min(5, max(1, max level of the ECO-05 buildings)).
static func wall_level(city: Dictionary, bases: Dictionary) -> int:
	var level := 1
	for b in city.get("buildings", []):
		if base_type(String(b.get("type", "")), bases) == "ECO-05":
			level = maxi(level, int(b.get("level", 1)) if b.get("level") != null else 1)
	return mini(5, maxi(1, level))


## navigation.mjs yardPlan(city): {center, half, blocks: [{angle, need, spread}]}.
static func yard_plan(city: Dictionary, bases: Dictionary, woods: Dictionary = {}) -> Dictionary:
	var at := Vector2.INF
	for b in city.get("buildings", []):
		if base_type(String(b.get("type", "")), bases) == "ECO-05":
			at = plot_position(String(b.get("plotId", "")), woods)
			break
	if at == Vector2.INF:
		at = Vector2(-5, -5) if city.get("kingdom") is Dictionary else Vector2.ZERO
	var center := Vector2(at.x, at.y + 5.0)
	var blocks: Array = []
	for b in city.get("buildings", []):
		var q := plot_position(String(b.get("plotId", "")), woods)
		if q == Vector2.INF:
			continue
		var d := q.distance_to(center)
		blocks.append({"angle": atan2(q.y - center.y, q.x - center.x), "need": d + WALL_BUILDING_CLEARANCE,
			"spread": PI if d <= WALL_BUILDING_CLEARANCE else asin(WALL_BUILDING_CLEARANCE / d) + WALL_SMOOTH})
	return {"center": center, "half": float(YARD_BY_HALL[wall_level(city, bases)]), "blocks": blocks}


## navigation.mjs wallRadius(plan, angle).
static func wall_radius(plan: Dictionary, angle: float) -> float:
	var cx := absf(cos(angle)) / WALL_ASPECT_X
	var cz := absf(sin(angle))
	var r := float(plan.half) / pow(pow(cx, WALL_SHAPE) + pow(cz, WALL_SHAPE), 1.0 / WALL_SHAPE)
	for b: Dictionary in plan.blocks:
		# JS: Math.abs(((angle - b.angle) % (2π) + 3π) % (2π) - π)  (% keeps the dividend's sign)
		var a := fmod(fmod(angle - float(b.angle), TAU) + 3.0 * PI, TAU)
		var d := absf(a - PI)
		if d <= float(b.spread):
			r = maxf(r, float(b.need))
	return r


## navigation.mjs lairSight(plan, p).outside: metres beyond the yard line (-INF within 1 m of the centre).
static func outside(plan: Dictionary, p: Vector2) -> float:
	var c: Vector2 = plan.center
	var d := p.distance_to(c)
	if d < 1.0:
		return -INF
	return d - wall_radius(plan, atan2(p.y - c.y, p.x - c.x))


## garrison-layout.js insideDistrict(city, p, margin).
static func inside_district(city: Dictionary, p: Vector2, margin := 0.0) -> bool:
	var military: Variant = city.get("military")
	var d: Variant = military.get("garrison") if military is Dictionary else null
	if not d is Dictionary:
		return false
	return absf(p.x - float(d.x)) < float(d.get("halfWidth", 14)) + margin and absf(p.y - float(d.z)) < float(d.get("halfDepth", 11)) + margin


## The yard part of the rule for one tree position (server spot), with the plan precomputed.
static func in_yard(city: Dictionary, plan: Dictionary, level: int, p: Vector2, margin := YARD_MARGIN, district_margin := DISTRICT_MARGIN) -> bool:
	if level < FROM_HALL:
		return false
	return outside(plan, p) < margin or inside_district(city, p, district_margin)


## Per-city context for many trees: {plan, level, city}.
static func context(city: Dictionary, data: Dictionary, woods: Dictionary = {}) -> Dictionary:
	var bases := bases_of(data)
	return {"city": city, "plan": yard_plan(city, bases, woods), "level": wall_level(city, bases)}


## True when the tree is out of the game for this city (meadow id, or a yard tree from hall III).
static func removed(tree: Dictionary, ctx: Dictionary) -> bool:
	if is_meadow(String(tree.get("id", ""))):
		return true
	return in_yard_drawn(tree, ctx)


## The yard part of the rule for a tree: its own spot or where it is drawn (round 5).
static func in_yard_drawn(tree: Dictionary, ctx: Dictionary) -> bool:
	var level := int(ctx.level)
	if level < FROM_HALL:
		return false
	return in_yard(ctx.city, ctx.plan, level, Vector2(float(tree.p[0]), float(tree.p[2]))) or in_yard(ctx.city, ctx.plan, level, drawn_spot(tree))


## Felling-1035 (task #9; the owner, 2026-12-12/13: no tree felling from Town Hall III). The server's
## forest-yard.mjs fellingRefusal: felling is open below FELLING_UNTIL_HALL only (the town hall's level as
## wall_level reads it, the level that also clears the yard and the meadow band). From it every tree is scenery:
## no felling card, no grove clearing, no quest pointer to a tree. Below it, in a kingdom city (the player's level
## is the town hall), a tree of level III (more than 53 m out) and the groves of level III and IV are never felled:
## such a tree is too far (FELLING_FAR), such a grove clears on its own at hall III (CLEARING_BY_HALL).
const FELLING_UNTIL_HALL := 3


static func felling_open(city: Dictionary, data: Dictionary) -> bool:
	return wall_level(city, bases_of(data)) < FELLING_UNTIL_HALL


## A tree of level III in a kingdom city: never felled (server FELLING_FAR).
static func felling_far(tree: Dictionary, city: Dictionary) -> bool:
	return city.get("kingdom") is Dictionary and int(tree.get("level", 1)) >= FELLING_UNTIL_HALL


## A grove of level III or IV in a kingdom city: cleared by the hall-III meadow band, not by work (CLEARING_BY_HALL).
static func grove_by_hall(grove: Dictionary, city: Dictionary) -> bool:
	return city.get("kingdom") is Dictionary and int(grove.get("level", 1)) >= FELLING_UNTIL_HALL
