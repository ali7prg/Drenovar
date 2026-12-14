extends RefCounted
## Build 1035 «лошадь идёт сквозь забор» (the owner's PC video, Town Hall V, «Bring the people home:
## Charcoal Ring»). The forest trails were laid out for a settlement within ±56 m, but the city wall
## (CityWalls) grows with the town hall and bulges ~12 m round every building and round the drill yard:
## at hall IV–V it stands 55–68 m from the yard centre, right on the trail that circles the town at
## 62–70 m, on the home reception (server node (-8, -52)) and the horse origin (-8, -55). Nothing kept an
## actor out of it: the squad walked the trail at the wall foot and through towers and curtain, rested on
## the wall or the drill yard, and the reception's label and beacon stood there too.
##
## Presentation only — the server's nodes, paths, timing and rules are untouched:
## * bend(): every drawn trail (ForestWorld's dirt ribbon) and every walked route keeps ROUTE_CLEAR m of
##   open ground outside the masonry (curtain footing, towers, gate houses): a point closer than that is
##   moved straight out from the yard centre onto the guard line, through a C¹ soft band so the trail
##   curves round a bulge instead of kinking. One function for the ribbon and the routes, so the actors
##   walk the drawn trail.
## * anchor(): lf_home_reception / lf_horse_origin keep their server spot while it is clear of the wall and
##   the city camera sees it; otherwise a spot outside the wall chosen by a fixed search round the server
##   spot: near it, seen by the camera over the wall and towers, out of the tree crowns, on ground the fog
##   leaves open (the mare's spot from the intro on, the reception after the first step out), the mare's
##   spot 2.8–5 m from the reception (their server spur is 3 m). Same city, same spot on every client and
##   reload. ForestGame.target_position returns it: label, beacon, rest poses, camera and taps use it.
## * route(): a walk that starts or ends at a moved anchor leaves out the bit of trail the wall swallowed,
##   leaves / joins the trail where it passes the anchor (a short curve along the trail, no corner) and
##   starts / ends on the anchor; everything else is bent. The route dots and the preview dots use it too.
## * keep_out(): last guard for any pose (a start spot, a choreography spot): an actor's centre stays a body
##   radius outside the masonry; the rescued people may pass a gate opening on their way home.
## * The rescued people, once they have thanked, walk round the wall to the nearest gate and in through it
##   (exit_path / exit_pose), fading out inside; with no gate within EXIT_REACH they head towards it and
##   fade on the open ground.
## Tables are rebuilt only when the wall plan changes (walls.signature); per-frame calls cost a few float
## operations and allocate nothing.

const RES := 288
const STEP := TAU / RES
## Soft band (m): a route point within it is eased outward (bend), never pulled in.
const SOFT := 2.5
## Open ground (m) between the masonry and a walked route's centre line: the column's widest slot is the
## mare's lane (2.1 m to the side) plus her half-length, and a little more so nobody brushes the stones.
const ROUTE_CLEAR := 4.4
## Resting spots (the reception, the mare's spot): a metre more, the formation stands round them.
const SPOT_CLEAR := 5.4
## Body radii (m) kept out of the masonry by keep_out().
const PERSON := 0.45
const MARE := 1.3
## The anchor search: ± SEARCH_DEG round the server spot, up to SEARCH_OUT m beyond the spot line.
const SEARCH_DEG := 40.0
const SEARCH_OUT := 12.0
## The fixed city camera (landscape.apply_camera_pose: target + (75, 83, 75)): ground direction towards it
## and the rise of a sight line per metre.
const CAMERA_DIR := Vector2(0.70710678, 0.70710678)
const CAMERA_RISE := 0.7825
## The people's way home: a gate within this arc (m) is walked to, else they fade out on the way to it.
const EXIT_REACH := 60.0
const EXIT_SHORT := 7.0
const EXIT_SPEED := 1.15
const EXIT_FADE := 2.5
## landscape.gd GATE_SCENE_HALF_SPAN: the main gate scene's half span at scale 1 (main_gate_span / this = its scale).
const GATE_SCENE_HALF_SPAN := 5.9

var game: Node

## Build 1035, solids (task #12, the owner 2026-12-13: «войско сквозь стены, сквозь камни… не проходили… и деревьям,
## и камням»): the forest's solids as the city's marches meet them (march_lanes.gd: the forest layer's trees, rocks
## and fallen trunks, the town's trees and building lots; the sites' landmarks left out, the squad walks onto its
## site), made in slices whenever the city changes; keep_out() moves each actor's body out of them too: a person's
## disc, the mare's three along her heading. Presentation only, like the rest of this guard.
const MarchLanes = preload("res://src/march_lanes.gd")
const FOREST_PERSON := 0.4
const FOREST_MARE := 0.6
const FOREST_MARE_HALF := 1.1
var forest = null
var forest_ready := false
var forest_busy := false
var walls: Object
var active := false
var signature := ""
var walls_id := 0
var center := Vector2.ZERO
var half_width := 0.5
var wall_height := 4.0
var line_r := PackedFloat32Array()     # the wall's centre line
var route_r := PackedFloat32Array()    # guard line of a walked route's centre
var spot_r := PackedFloat32Array()     # guard line of a resting spot
var person_r := PackedFloat32Array()   # a person's centre
var mare_r := PackedFloat32Array()     # the mare's centre
var towers: Array = []                 # [centre: Vector2, half-diagonal: float, top: float]
var openings: Array = []               # {mid, out, along, half, angle}
var anchors: Dictionary = {}           # id -> [server Vector3, anchor Vector3, forest build key]
## Bumped whenever an anchor lands somewhere new (the director bends its routes again).
var epoch := 0
var trees: Array = []                  # [trunk Vector2, crown radius] near the anchor being chosen
var corridor: Dictionary = {}          # the fog's entrance corridor {from, to, radius}
var early_path := PackedVector2Array() # what every first walk from home reveals (fog checkpoints)
## Rebuilds of the tables (QA / perf probe) and the time of the last one (usec).
var builds := 0
var build_usec := 0
var anchor_usec := 0


func setup(owner_game: Node) -> void:
	game = owner_game


# ------------------------------------------------------------------ plan
## Brings the tables up to the stage's current wall plan; false when no wall stands.
func refresh(stage: Object = null) -> bool:
	if stage == null and game != null:
		stage = game.get("stage")
	forest_refresh(stage)
	var plan: Object = stage.get("walls") if stage != null and is_instance_valid(stage) else null
	# (src/city_walls.gd is the stage's own: reached through the plan, not preloaded into the forest layers)
	if plan == null or not bool(plan.visible) or (plan.radii as PackedFloat32Array).size() != int(plan.get_script().SAMPLES):
		if active or walls_id != 0:
			active = false
			walls_id = 0
			signature = ""
			anchors.clear()
		return false
	if plan.get_instance_id() == walls_id and String(plan.signature) == signature and plan.center == center:
		return active
	build(plan)
	return active


func build(plan: Object) -> void:
	var started := Time.get_ticks_usec()
	walls = plan
	walls_id = plan.get_instance_id()
	signature = String(plan.signature)
	center = plan.center
	anchors.clear()
	var level := clampi(int(plan.wall_level), 1, 5)
	var walls_script: Variant = plan.get_script()
	var style: Dictionary = walls_script.style(level)
	half_width = (float(style.thick) + 0.55) * 0.5
	wall_height = float(walls_script.wall_top(level)) + (1.0 if level == 5 else 0.3)
	line_r.resize(RES)
	for i in RES:
		var a := i * STEP
		line_r[i] = float(plan.radius_at(center.x + cos(a), center.y + sin(a)))
	towers.clear()
	var parts := {}
	plan.collect(parts)
	var tower_top := float(style.tower_height) + 6.0
	for xf: Transform3D in parts.get("tower_footing", {}).get("transforms", []):
		towers.append([Vector2(xf.origin.x, xf.origin.z), xf.basis.get_scale().x * 0.5 * sqrt(2.0), tower_top])
	openings.clear()
	for k in plan.gates.size():
		var g: int = plan.gates[k]
		var h: int = plan.gate_half(k)
		var left: Vector2 = plan.wall_point(g - h)
		var right: Vector2 = plan.wall_point(g + h)
		var mid := (left + right) * 0.5
		var out: Vector2 = plan.direction(g)
		var half := maxf(1.2, left.distance_to(right) * 0.5 - (float(style.tower) + 1.4) * 0.5)
		var front := half_width + 3.0
		var inside := 6.0
		if k == 0 and bool(plan.custom_main_gate):
			# The "walls and gate" scene (SUP-03-N.tscn × its scale) stands in the main opening: masonry over
			# local x ±6.5, z −2.3…1.8 (+z outward), the arch passage |x| < 1.2. Discs along that slab.
			var scale := float(plan.main_gate_span) / GATE_SCENE_HALF_SPAN
			var at := Vector2(plan.main_gate.x, plan.main_gate.z)
			var outward := Vector2(plan.main_gate_outward.x, plan.main_gate_outward.z).normalized()
			var along := Vector2(-outward.y, outward.x)
			var rho := 2.05 * scale
			var x := -6.5 * scale + rho
			while x <= 6.5 * scale - rho + 0.01:
				towers.append([at + along * x - outward * 0.25 * scale, rho, tower_top + 2.0])
				x += 0.9 * scale
			mid = at
			out = outward
			half = 1.2 * scale
			front = 1.8 * scale + 2.5
			inside = 2.3 * scale + 3.0
		openings.append({"mid": mid, "out": out, "along": Vector2(-out.y, out.x), "half": half, "front": front,
			"inside": inside, "angle": atan2(mid.y - center.y, mid.x - center.x)})
	route_r = dilate(half_width + ROUTE_CLEAR, ROUTE_CLEAR)
	spot_r = dilate(half_width + SPOT_CLEAR, SPOT_CLEAR)
	person_r = dilate(half_width + PERSON, PERSON)
	mare_r = dilate(half_width + MARE, MARE)
	active = true
	builds += 1
	build_usec = Time.get_ticks_usec() - started


## Outer boundary (radius along each ray from the yard centre) of the masonry grown by `grow` m: discs
## round the wall's centre line (half-width + grow) and round every tower (half-diagonal + tower_grow).
func dilate(grow: float, tower_grow: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(RES)
	for i in RES:
		out[i] = line_r[i] + grow
	for i in RES:
		var a := i * STEP
		out = stamp(out, center + Vector2(cos(a), sin(a)) * line_r[i], grow)
	for tower in towers:
		out = stamp(out, tower[0], float(tower[1]) + tower_grow)
	# Soften the scallops between the discs (only ever outward).
	var smooth := out.duplicate()
	for i in RES:
		smooth[i] = maxf(out[i], (out[posmod(i - 1, RES)] + 2.0 * out[i] + out[(i + 1) % RES]) * 0.25)
	return smooth


func stamp(out: PackedFloat32Array, c: Vector2, rho: float) -> PackedFloat32Array:
	var offset := c - center
	var d := offset.length()
	if d < 0.01:
		return out
	var spread := PI if d <= rho else asin(rho / d)
	var reach := int(ceil(spread / STEP)) + 1
	var mid := int(round(fposmod(atan2(offset.y, offset.x), TAU) / STEP))
	for k in range(-reach, reach + 1):
		var i := posmod(mid + k, RES)
		var a := i * STEP
		var proj := cos(a) * offset.x + sin(a) * offset.y
		var disc := rho * rho - (d * d - proj * proj)
		if disc >= 0.0:
			out[i] = maxf(out[i], proj + sqrt(disc))
	return out


func ring(table: PackedFloat32Array, x: float, z: float) -> float:
	var f := fposmod(atan2(z - center.y, x - center.x), TAU) / STEP
	var i := int(f) % RES
	return lerpf(table[i], table[(i + 1) % RES], f - floorf(f))


## Metres a point lies beyond a guard line (negative: inside it).
func beyond(table: PackedFloat32Array, x: float, z: float) -> float:
	return Vector2(x - center.x, z - center.y).length() - ring(table, x, z)


func wet(x: float, z: float) -> bool:
	return walls != null and walls.height_at.is_valid() and float(walls.height_at.call(x, z)) < -0.25


# ------------------------------------------------------------------ routes
## A route point moved clear of the wall: inside the guard line onto it, within the soft band eased
## outward (s(u) = SOFT·e^((u − SOFT)/SOFT) ≥ u, C¹ at u = SOFT), beyond it unchanged. y is kept.
func bend(p: Vector3) -> Vector3:
	if not active:
		return p
	var offset := Vector2(p.x - center.x, p.z - center.y)
	var r := offset.length()
	var g := ring(route_r, p.x, p.z)
	var u := r - g
	if u >= SOFT:
		return p
	var dir := offset / r if r > 0.001 else Vector2.RIGHT
	var want := g + SOFT * exp((u - SOFT) / SOFT)
	var q := center + dir * want
	if wet(q.x, q.y) and not wet(p.x, p.z):
		# Where the wall stands on the river bank (it pulls back from the water) the trail keeps to the
		# bank: out only as far as the ground stays dry, never closer than a person's clearance.
		var low := maxf(r, ring(person_r, p.x, p.z) + 0.6)
		var reach := want
		while reach - 0.25 > low and wet(center.x + dir.x * reach, center.y + dir.y * reach):
			reach -= 0.25
		q = center + dir * maxf(reach, low)
	return Vector3(q.x, p.y, q.y)


## A walked route (Vector3 / {x,y,z} points) clear of the wall. A start / end on the server spot of a moved
## anchor (moved: [[server Vector2, anchor Vector3], …]) becomes the anchor, and the points the wall swallowed
## round that spot (inside the soft band within CUT m of it) are left out; gaps are walked straight, bent.
const CUT := 9.0
func route(points: Array, moved: Array) -> Array:
	if not active or points.size() < 2:
		return points
	var n := points.size()
	var first := as_point(points[0])
	var last := as_point(points[n - 1])
	var start_at := Vector3.INF
	var end_at := Vector3.INF
	for entry in moved:
		if Vector2(first.x, first.z).distance_to(entry[0]) < 0.75:
			start_at = entry[1]
		if Vector2(last.x, last.z).distance_to(entry[0]) < 0.75:
			end_at = entry[1]
	var kept: Array = []
	for i in n:
		if (i == 0 and start_at != Vector3.INF) or (i == n - 1 and end_at != Vector3.INF):
			continue
		var p := as_point(points[i])
		if swallowed(p, moved):
			continue
		append_walked(kept, bend(p))
	# The anchor may lie by the trail before its swallowed end (the reception moved along the trail): the
	# walk leaves the trail where it passes closest, never overshooting and turning back.
	# It turns off a little before that point (CHAMFER m, never more than half the way to the spot), so the
	# turn onto the spot is a gentle diagonal and the column keeps its order through it.
	if end_at != Vector3.INF and not kept.is_empty():
		var i := nearest_index(kept, end_at)
		i = back_off(kept, i, -1, minf(CHAMFER, 0.5 * flat_distance(kept[i], end_at)))
		kept.resize(i + 1)
	if start_at != Vector3.INF and not kept.is_empty():
		var j := nearest_index(kept, start_at)
		j = back_off(kept, j, 1, minf(CHAMFER, 0.5 * flat_distance(kept[j], start_at)))
		kept = kept.slice(j)
	var out: Array = []
	if start_at != Vector3.INF:
		out.append(start_at)
		if kept.size() >= 2:
			# Joins the trail along it (a curve, not a corner).
			out.append_array(curve(start_at, kept[0], kept[0] * 2.0 - kept[1], false))
	for p in kept:
		append_walked(out, p)
	if end_at != Vector3.INF:
		if kept.size() >= 2:
			out.append_array(curve(kept[-1], end_at, kept[-1] * 2.0 - kept[-2], true))
		append_walked(out, end_at)
	if out.size() < 2:
		return [first if start_at == Vector3.INF else start_at, last if end_at == Vector3.INF else end_at]
	return out


const CHAMFER := 3.0

## Inner points (≤ 0.6 m apart, bent) of a quadratic curve from a to b that leaves the trail along its
## direction: `toward` is a point one trail step past the trail end (at a: leave_from_a; else arriving at b).
func curve(a: Vector3, b: Vector3, toward: Vector3, leave_from_a: bool) -> Array:
	var points: Array = []
	var span := flat_distance(a, b)
	if span < 0.8:
		return points
	var trail_end: Vector3 = a if leave_from_a else b
	var dir := Vector3(toward.x - trail_end.x, 0, toward.z - trail_end.z)
	if dir.length_squared() < 0.0001:
		return points
	var control := trail_end + dir.normalized() * (span * 0.45)
	var steps := ceili(span / 0.6)
	for s in range(1, steps):
		var t := float(s) / steps
		var q := a.lerp(control, t).lerp(control.lerp(b, t), t)
		points.append(bend(Vector3(q.x, lerpf(a.y, b.y, t), q.z)))
	return points

static func flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## Index `metres` of walked trail before (dir −1) / after (dir +1) index i.
static func back_off(points: Array, i: int, dir: int, metres: float) -> int:
	var walked := 0.0
	var k := i
	while walked < metres and k + dir >= 0 and k + dir < points.size():
		walked += flat_distance(points[k], points[k + dir])
		k += dir
	return k


static func nearest_index(points: Array, q: Vector3) -> int:
	var best := 0
	var gap := INF
	for i in points.size():
		var p: Vector3 = points[i]
		var d := Vector2(p.x - q.x, p.z - q.z).length_squared()
		if d < gap:
			gap = d
			best = i
	return best


## A point of the server's way to a moved spot: near the old spot and inside the wall's soft band, or nearer
## the old spot than the new one (the spur between the reception and the mare's spot).
func swallowed(p: Vector3, moved: Array) -> bool:
	var q := Vector2(p.x, p.z)
	for entry in moved:
		var old_d := q.distance_to(entry[0])
		if old_d < CUT and (beyond(route_r, p.x, p.z) < SOFT or old_d < q.distance_to(Vector2(entry[1].x, entry[1].z))):
			return true
	return false


## Appends q, walking a longer gap straight in ≤ 0.8 m steps, each bent.
func append_walked(out: Array, q: Vector3) -> void:
	if not out.is_empty():
		var p: Vector3 = out.back()
		var gap := Vector2(q.x - p.x, q.z - p.z).length()
		if gap > 1.2:
			var steps := ceili(gap / 0.8)
			for s in range(1, steps):
				out.append(bend(p.lerp(q, float(s) / steps)))
	out.append(q)


static func as_point(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if value is Dictionary:
		return Vector3(float(value.get("x", 0)), float(value.get("y", 0)), float(value.get("z", 0)))
	return Vector3.ZERO


# ------------------------------------------------------------------ poses
## An actor's centre kept a body radius outside the masonry (moved straight out from the yard centre).
## allow_gate: inside a gate opening (and the yard behind it) is allowed — the people going home.
func keep_out(p: Vector3, mare := false, allow_gate := false) -> Vector3:
	p = forest_out(p, mare)
	if not active:
		return p
	var table := mare_r if mare else person_r
	var offset := Vector2(p.x - center.x, p.z - center.y)
	var r := offset.length()
	var g := ring(table, p.x, p.z)
	if r >= g or (allow_gate and in_opening(Vector2(p.x, p.z))):
		return p
	var q := center + (offset / r if r > 0.001 else Vector2.RIGHT) * g
	return Vector3(q.x, p.y, q.y)


func in_opening(q: Vector2) -> bool:
	for gate: Dictionary in openings:
		var d: Vector2 = q - gate.mid
		if absf(d.dot(gate.along)) <= float(gate.half) - PERSON and d.dot(gate.out) < 4.0:
			return true
	return false


## Whether a resting spot (the mare's, the squad's) stands too close to the wall.
func spot_blocked(p: Vector3) -> bool:
	return active and beyond(spot_r, p.x, p.z) < 0.0


## A resting spot moved out to the spot line if it is too close.
func clear_spot(p: Vector3) -> Vector3:
	if not active or beyond(spot_r, p.x, p.z) >= 0.0:
		return p
	var offset := Vector2(p.x - center.x, p.z - center.y)
	var q := center + offset.normalized() * (ring(spot_r, p.x, p.z) + 0.05)
	return ground(q.x, q.y)


func ground(x: float, z: float) -> Vector3:
	if game != null:
		return game.ground(x, z)
	return Vector3(x, float(walls.height_at.call(x, z)) if walls != null else 0.0, z)


# ------------------------------------------------------------------ anchors
## The wall-safe spot of lf_home_reception / lf_horse_origin (server: the node's server position).
func anchor(id: String, server: Vector3) -> Vector3:
	if server == Vector3.INF or not refresh():
		return server
	# (per frame, several times: no allocation on this path)
	var forest := forest_key()
	var cached: Array = anchors[id] if anchors.has(id) else EMPTY
	if not cached.is_empty() and (cached[0] as Vector3).is_equal_approx(server) and (int(cached[2]) == forest or forest == FOREST_BUILDING):
		return cached[1]   # (while the forest is being rebuilt the spot stays where it is)
	var other_id := "lf_horse_origin" if id == "lf_home_reception" else "lf_home_reception"
	var other: Vector3 = Vector3.INF
	if id == "lf_horse_origin":
		# The mare's spot is placed after the reception's, beside it (never on it).
		var home_server: Vector3 = game.server_anchor_point(other_id) if game != null and game.has_method("server_anchor_point") else Vector3.INF
		if home_server != Vector3.INF:
			other = anchor(other_id, home_server)
	var started := Time.get_ticks_usec()
	collect_trees(server)
	var p := pick(server, other)
	anchor_usec = Time.get_ticks_usec() - started
	if cached.is_empty() or not (cached[1] as Vector3).is_equal_approx(p):
		epoch += 1
	anchors[id] = [server, p, forest]
	return p


## The trees stand where the city's forest build put them (the wall band and the trails kept clear): an
## anchor is chosen again once a build has finished, so it never stands in a crown. Same city, same spot.
const FOREST_BUILDING := -2
const EMPTY := []
func forest_key() -> int:
	var world: Variant = game.get("world") if game != null else null
	if world == null or not is_instance_valid(world):
		return -1
	if not bool(world.get("_built_ok")):
		return FOREST_BUILDING
	return int(world.get("_forest_build_serial"))


## Trunks and crown radii of the trees within 36 m of p (the world's canopy).
func collect_trees(p: Vector3) -> void:
	trees.clear()
	var world: Variant = game.get("world") if game != null else null
	var canopy: Variant = world.get("canopy") if world != null and is_instance_valid(world) else null
	if canopy == null:
		return
	var meshes: Array = canopy.meshes
	for cell in canopy.cell_buffers:
		var mid: Vector2 = canopy.cell_center(cell)
		if mid.distance_to(Vector2(p.x, p.z)) > 36.0 + 10.0:
			continue
		var buffers: Dictionary = canopy.cell_buffers[cell]
		for mesh_index in buffers:
			var spec: Dictionary = meshes[mesh_index]
			if int(spec.kind) != 0:
				continue
			var buffer: PackedFloat32Array = buffers[mesh_index]
			for n in buffer.size() / 16:
				var o := n * 16
				var at := Vector2(buffer[o + 3], buffer[o + 11])
				if at.distance_to(Vector2(p.x, p.z)) < 36.0:
					var scale := Vector3(buffer[o], buffer[o + 4], buffer[o + 8]).length()
					trees.append([at, float(spec.radius) * scale, float(spec.height) * scale])


## 0 on open ground … 1 under a crown (up to TREE_MARGIN m outside its edge counts too).
const TREE_MARGIN := 1.8
func under_trees(q: Vector2) -> float:
	var worst := 0.0
	for tree in trees:
		var edge: float = q.distance_to(tree[0]) - float(tree[1])
		worst = maxf(worst, clampf((TREE_MARGIN - edge) / (TREE_MARGIN + 1.0), 0.0, 1.0))
	return worst


## [[server xz, anchor]] of the anchors that left their server spot (route()).
func moved_anchors() -> Array:
	var out: Array = []
	if not refresh():
		return out
	if game != null and game.has_method("server_anchor_point"):
		for id in ["lf_home_reception", "lf_horse_origin"]:
			anchor(id, game.server_anchor_point(id))
	for id in anchors:
		var entry: Array = anchors[id]
		var s: Vector3 = entry[0]
		var a: Vector3 = entry[1]
		if Vector2(s.x - a.x, s.z - a.z).length() > 0.3:
			out.append([Vector2(s.x, s.z), a])
	return out


## The mare's spot keeps MARE_APART m from the reception: the server's spur between them is 3 m, walked
## in under two seconds (the prologue's first step), so its drawn length stays close to that.
const MARE_APART := Vector2(2.8, 5.0)
func pick(server: Vector3, keep_from: Vector3) -> Vector3:
	var s := Vector2(server.x, server.z)
	var gap := Vector2(keep_from.x, keep_from.z).distance_to(s) if keep_from != Vector3.INF else 3.0
	var apart := gap >= MARE_APART.x and gap <= MARE_APART.y
	# A spot the wall leaves alone stays where the server put it (trees there are no reason to move it).
	if beyond(spot_r, s.x, s.y) >= 0.0 and apart and hidden(server, false) < 0.34 and not wet(s.x, s.y) and fog_cost(s, keep_from != Vector3.INF) == 0.0:
		return server
	var theta := atan2(s.y - center.y, s.x - center.x)
	var spread := int(round(deg_to_rad(SEARCH_DEG) / STEP))
	var best := Vector3.INF
	var best_cost := INF
	for k in range(-spread, spread + 1):
		var a := theta + k * STEP
		var dir := Vector2(cos(a), sin(a))
		var base := ring(spot_r, center.x + dir.x, center.y + dir.y)
		var extra := 0.0
		while extra <= SEARCH_OUT:
			var q := center + dir * (base + extra)
			extra += 0.75
			if wet(q.x, q.y) or beyond(spot_r, q.x, q.y) < 0.0:
				continue
			if keep_from != Vector3.INF:
				var d := Vector2(keep_from.x, keep_from.z).distance_to(q)
				if d < MARE_APART.x or d > MARE_APART.y:
					continue
			var cost := q.distance_to(s) * (0.3 if keep_from != Vector3.INF else 1.0) + 12.0 * under_trees(q) + fog_cost(q, keep_from != Vector3.INF)
			if keep_from != Vector3.INF:
				# The mare's spot lies beyond the reception (towards the forest), as the server's does.
				cost += 1.5 * maxf(0.0, beyond(line_r, keep_from.x, keep_from.z) + 1.5 - beyond(line_r, q.x, q.y))
			if cost >= best_cost - 0.0001:
				continue
			var g := ground(q.x, q.y)
			cost += 16.0 * hidden(g)
			if cost < best_cost - 0.0001:
				best_cost = cost
				best = g
	if best == Vector3.INF and keep_from != Vector3.INF:
		# Nothing clear in reach of the reception: beside it, moved out to the spot line.
		var out := Vector2(keep_from.x - center.x, keep_from.z - center.y).normalized()
		return clear_spot(keep_from + Vector3(out.x, 0, out.y) * MARE_APART.x)
	return best if best != Vector3.INF else clear_spot(server)


## Fog on a candidate spot. The mare's spot (intro: she walks out of the mist onto it) must be open from
## the start; the reception may also lie in what the very first step out of it reveals (fog.mjs: 10 m round
## the walked path's checkpoints; every walk from home passes the spur and the entrance corridor).
func fog_cost(q: Vector2, mare: bool) -> float:
	if known(q):
		return 0.0
	if not mare and revealed_by_first_walk(q):
		return 4.0
	return 30.0


func revealed_by_first_walk(q: Vector2) -> bool:
	if early_path.is_empty():
		known_cell(q)
		# Every walk out of home: the spur, the entrance corridor, then the trail to the stones junction.
		var line: Array = [Vector2(corridor.from.x, corridor.from.y + 3.0), corridor.from, corridor.to]
		var trail: Variant = game.world_call("route_points", ["lf_trail_junction_corridor__junction_stones"]) if game != null else null
		if trail is PackedVector3Array:
			for p: Vector3 in trail:
				line.append(Vector2(p.x, p.z))
		for k in range(1, line.size()):
			var a: Vector2 = line[k - 1]
			var b: Vector2 = line[k]
			var steps := maxi(1, ceili(a.distance_to(b) / 4.0))
			for i in steps:
				early_path.append(a.lerp(b, float(i) / steps))
		early_path.append(line.back())
	var cell := Vector2(floorf((q.x + 112.0) / 4.0) * 4.0 - 110.0, floorf((q.y + 112.0) / 4.0) * 4.0 - 110.0)
	for p: Vector2 in early_path:
		if p.distance_to(cell) <= 10.0 - 1.2:
			return true
	return false


## Ground the fog never covers once the forest is open (fog.mjs createFogState + the entrance corridor):
## the cells of the ±56 town square and those within the corridor's radius of it, with 0.8 m to spare.
func known(q: Vector2) -> bool:
	for d: Vector2 in [Vector2.ZERO, Vector2(0.8, 0), Vector2(-0.8, 0), Vector2(0, 0.8), Vector2(0, -0.8)]:
		if not known_cell(q + d):
			return false
	return true


func known_cell(q: Vector2) -> bool:
	var cx := floorf((q.x + 112.0) / 4.0) * 4.0 - 110.0
	var cz := floorf((q.y + 112.0) / 4.0) * 4.0 - 110.0
	if absf(cx) <= 54.0 and absf(cz) <= 54.0:
		return true
	if corridor.is_empty():
		var spec: Variant = game.world_call("entrance_corridor_spec") if game != null else null
		corridor = spec if spec is Dictionary and not (spec as Dictionary).is_empty() else {"from": Vector2(-8, -55), "to": Vector2(-12, -60), "radius": 3.0}
	var a: Vector2 = corridor.from
	var b: Vector2 = corridor.to
	for i in 9:
		if a.lerp(b, i / 8.0).distance_to(Vector2(cx, cz)) <= float(corridor.radius):
			return true
	return false


## Share (0…1) of the sight lines from a spot (legs, body, head) to the city camera the wall or a tower cuts.
func hidden(p: Vector3, with_trees := true) -> float:
	var base := Vector2(p.x, p.z)
	var near: Array = []
	for tower in towers:
		if base.distance_to(tower[0]) < 32.0:
			near.append(tower)
	var crowns: Array = []
	for tree in trees:
		if with_trees and base.distance_to(tree[0]) < 26.0:
			crowns.append(tree)
	var cut := [false, false, false]
	var leaves := [false, false, false]
	var lifts := [0.4, 1.2, 2.0]
	for step in range(1, 56):
		var dist := step * 0.5
		var q := base + CAMERA_DIR * dist
		var top := -INF
		if absf(q.distance_to(center) - ring(line_r, q.x, q.y)) <= half_width + 0.4:
			top = wall_height
		for tower in near:
			if q.distance_to(tower[0]) <= float(tower[1]) + 0.6:
				top = maxf(top, float(tower[2]))
		if top != -INF:
			var ground_y := float(walls.height_at.call(q.x, q.y)) if walls.height_at.is_valid() else p.y
			for k in 3:
				if not cut[k] and p.y + float(lifts[k]) + dist * CAMERA_RISE < ground_y + top:
					cut[k] = true
		# A crown in the way (its lower third is trunk): the occluder fade thins it, so it counts half.
		for tree in crowns:
			if q.distance_to(tree[0]) <= float(tree[1]) * 0.8:
				var h: float = tree[2]
				for k in 3:
					var y: float = float(lifts[k]) + dist * CAMERA_RISE
					if y > h * 0.35 and y < h:
						leaves[k] = true
	var score := 0.0
	for k in 3:
		score += 1.0 if cut[k] else (0.5 if leaves[k] else 0.0)
	return score / 3.0


# ------------------------------------------------------------------ the reception
## Where rescued person `index` stands at the reception: a row in front of it, facing the town.
func arrival_spot(home: Vector3, index: int) -> Vector3:
	var inward := Vector2(center.x - home.x, center.y - home.z).normalized() if active else Vector2(0, 1)
	var side := Vector2(-inward.y, inward.x)
	var q := Vector2(home.x, home.z) + inward * 1.6 + side * (-1.3 + 1.3 * index)
	return keep_out(ground(q.x, q.y))


## The supply pile of escrowed rewards beside the reception.
func supplies_spot(home: Vector3) -> Vector3:
	var inward := Vector2(center.x - home.x, center.y - home.z).normalized() if active else Vector2(0, 1)
	var side := Vector2(-inward.y, inward.x)
	var q := Vector2(home.x, home.z) - side * 3.4 + inward * 0.6
	return keep_out(ground(q.x, q.y))


## The people's way from `from` into the town: round the wall (on the route line) to the nearest gate's
## front and in through the opening; {points, fade_from (m along the way), length}.
func exit_path(from: Vector3) -> Dictionary:
	var points := PackedVector3Array([from])
	if not active or openings.is_empty():
		return {"points": points, "fade_from": 0.0, "length": 0.0}
	var theta := atan2(from.z - center.y, from.x - center.x)
	var best: Dictionary = {}
	var best_arc := INF
	for gate: Dictionary in openings:
		var arc := absf(angle_difference(theta, float(gate.angle))) * ring(route_r, from.x, from.z)
		if arc < best_arc:
			best_arc = arc
			best = gate
	var target_angle := float(best.angle)
	var turn := angle_difference(theta, target_angle)
	var reach := best_arc <= EXIT_REACH
	var sweep := turn if reach else signf(turn) * minf(absf(turn), EXIT_SHORT / maxf(ring(route_r, from.x, from.z), 1.0))
	var steps := maxi(1, ceili(absf(sweep) / STEP))
	for s in range(1, steps + 1):
		var a := theta + sweep * float(s) / steps
		var dir := Vector2(cos(a), sin(a))
		var r := ring(route_r, center.x + dir.x, center.y + dir.y) + 0.6
		var q := center + dir * r
		points.append(ground(q.x, q.y))
	var fade_from := 0.0
	if reach:
		var mid: Vector2 = best.mid
		var out: Vector2 = best.out
		for q: Vector2 in [mid + out * float(best.front), mid, mid - out * float(best.inside)]:
			points.append(ground(q.x, q.y))
	var length := 0.0
	for i in range(1, points.size()):
		length += Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length()
	if reach:
		# Fading once through the opening.
		fade_from = maxf(0.0, length - float(best.inside))
	else:
		fade_from = maxf(0.0, length - EXIT_FADE)
	return {"points": points, "fade_from": fade_from, "length": length}


## Pose on an exit path `seconds` after the people set off: {position, yaw, moving, fade (0 shown … 1 gone)}.
static func exit_pose(path: Dictionary, seconds: float) -> Dictionary:
	var points: PackedVector3Array = path.points
	var d := maxf(0.0, seconds) * EXIT_SPEED
	var length := float(path.length)
	if points.size() < 2 or length <= 0.01:
		return {"position": points[0] if not points.is_empty() else Vector3.ZERO, "yaw": 0.0, "moving": false, "fade": 1.0}
	var walked := 0.0
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var span := Vector2(b.x - a.x, b.z - a.z).length()
		if walked + span >= d or i == points.size() - 1:
			var t := clampf((d - walked) / maxf(span, 0.001), 0.0, 1.0)
			var fade := clampf((d - float(path.fade_from)) / maxf(length - float(path.fade_from), 0.01), 0.0, 1.0)
			return {"position": a.lerp(b, t), "yaw": atan2(b.x - a.x, b.z - a.z), "moving": d < length, "fade": fade}
		walked += span
	return {"position": points[-1], "yaw": 0.0, "moving": false, "fade": 1.0}


## Fades a rig (all its meshes) out: 0 = shown, 1 = gone. meshes: the rig's GeometryInstance3D list.
static func fade(meshes: Array, amount: float) -> void:
	for mesh in meshes:
		if is_instance_valid(mesh):
			(mesh as GeometryInstance3D).transparency = clampf(amount, 0.0, 1.0)


# ------------------------------------------------------------------ the forest's solids (build 1035, task #12)
## The table follows the city (its key: the trees felled or rebuilt, the buildings, the wall); planned in the
## background in the lanes' slices, used once it describes the city as it is.
func forest_refresh(stage: Object) -> void:
	if forest_busy or stage == null or not is_instance_valid(stage) or String(stage.get("map_name")) != "city":
		return
	if forest == null:
		forest = MarchLanes.new()
		forest.with_marks = false
	if forest_ready and forest.signature == forest.current_key(stage):
		return
	forest_ready = false
	forest_busy = true
	await forest.prepare(stage)
	forest_busy = false
	forest_ready = forest.signature != "" and is_instance_valid(stage) and forest.signature == forest.current_key(stage)


## p with the actor's body moved out of the forest's solids (the mare's three discs along `heading`, else as the
## director last turned her).
func forest_out(p: Vector3, mare: bool, heading := NAN) -> Vector3:
	if not forest_ready:
		return p
	var q := Vector2(p.x, p.z)
	if not mare:
		q = forest.push_out(q, FOREST_PERSON)
		return Vector3(q.x, p.y, q.y)
	var yaw := 0.0 if is_nan(heading) else heading
	var director: Variant = game.get("actors") if game != null and is_nan(heading) else null
	if director != null and director.get("motion") is Dictionary:
		yaw = float(director.motion.get("horse", {}).get("yaw", 0.0))
	var along := Vector2(sin(yaw), cos(yaw)) * FOREST_MARE_HALF
	for _pass in 6:
		var worst := Vector2.ZERO
		for k in [-1.0, 0.0, 1.0]:
			var c: Vector2 = q + along * k
			var push: Vector2 = forest.push_out(c, FOREST_MARE) - c
			if push.length_squared() > worst.length_squared():
				worst = push
		if worst.length_squared() < 0.000001:
			break
		q += worst
	return Vector3(q.x, p.y, q.y)
