extends RefCounted
## Build 1035 field march (Viking Rise «отряд в поле», videos 88430551 / b13d221e): a field army walks and
## stands as one compact block, about √n soldiers wide, evenly and tightly spaced, facing where it marches —
## not the five-wide hunting column (Formations.field_slots). landscape.gd present_armies asks this module for
## each soldier's place (short hooks); the column logic there (each rank on the route at its own distance, so
## the block turns rank by rank) is used as it is.
##
##  · round 4 (R4.1): always a block, never a column. The server's routes start and end at a gate's field
##    point outside the wall (wall-route.mjs gatePoint), where the block fades in already formed and fades
##    out (field_fade.gd), and keep the block's own radius from every solid and the wall; nothing folds;
##  · a new route (a move, the call home): the block turns as one about its middle to the new heading over
##    TURN_MS and walks on, every soldier keeping his place in it; back the way it came (more than REVERSE
##    round) every soldier turns about where he stands (ABOUT_HOLD_MS, round 3 R3.6) and the last rank leads
##    (mirror) — no one walks through the others;
##  · the route: the server's, exactly as the arrows draw it (no march lane); trees fade round the walkers;
##  · standing: centred on its spot — the block walks a little further than the route's end, spread over
##    the march (`shift`), and the ranks near the end keep the last heading (a rigid block, not bent);
##  · spacing: neighbours never overlap — layout spacing above the body sizes, and relax() pushes apart any
##    pair a turn of the route has brought too close (run after present_armies, before the fade);
##  · solids (R3.7, field_solids.gd): a soldier whose place is against one steps in towards the block's
##    middle line, and relax() moves a footprint still in one out of it, last of all.
##  · round 5 (R5.2): in a tight lane the walking block narrows to its narrow block — three files on foot, two
##    mounted (layout()'s narrow places: front to back as in the block, left to right within a rank, so no two
##    soldiers' ways cross) — and widens again after; never fewer files, so it stays a block. The server's
##    routes keep that narrow block's half width clear (field-block.mjs narrowHalf); the whole block stands at
##    its spot and appears whole at the gate's field point. Where the lane (the solids, field_solids.gd, and
##    the wall line less PALISADE) leaves less room than the whole block's half width, the block is narrow from
##    NARROW_RAMP_M before its front reaches it until its rear has left it (narrow_k).
## BLOCK_RADIUS: the farthest body edge from the spot of the largest block drawn (FIELD_LIMIT = 24); the
## server's FIELD_BLOCK_RADIUS (field.mjs) and the spot rules (field_rules.gd) follow it.

const FieldReach = preload("res://src/field_march/field_reach.gd")
const Formations = preload("res://src/formations.gd")

## Spacing (across, along) in metres at soldier scale 1 (the city): wider and longer than a body with its
## weapon and shield (the models' bounds, measured by qa_field_march_1035: on foot 1.02 x 0.65 m, a rider
## 1.25 x 2.55 m), so neighbours never overlap.
const FOOT := Vector2(1.15, 1.25)
const RIDER := Vector2(1.45, 2.6)
## Half a body (across, along) from its place, the farthest way (a rider's shield side, a horse's head).
const FOOT_BODY := Vector2(0.51, 0.45)
const RIDER_BODY := Vector2(0.78, 1.34)
const GROUP_GAP := 0.3
## The narrow layout (three abreast on foot, two mounted) layout() still reports (the hunting column's width).
const COLUMN_FOOT := 3
const COLUMN_RIDERS := 2
## The turn to a new heading: this long for a half turn, at least TURN_MIN_MS.
const TURN_MS := 900.0
const TURN_MIN_MS := 250.0
## A new route this far round from the block's heading goes back the way it came: the soldiers turn about.
const REVERSE := 2.1
## The ranks within this many metres of the route's end stand as a rigid block on the last heading.
const RIGID_M := 6.0
const BLOCK_RADIUS := 6.9
## relax(): a soldier's footprint, half across and along (the models' bounds with weapon and shield, a
## little more); overlapping footprints are pushed apart along the axis of least overlap.
const FOOT_RECT := Vector2(0.54, 0.36)
const RIDER_RECT := Vector2(0.65, 1.3)
## Task #15 (round 14): relax() is made cheap rather than given more passes (60 passes cost up to 8 ms on a hard
## frame: a hitch on a phone). Its first LIST_FROM passes look at every pair, the later ones only at the pairs that can
## touch (a neighbour list with NEAR_MARGIN to spare; a long push turns the rest of that pass and the next back to
## every pair), and from the second pass on only at the pairs one of whom moved since they were last looked at (a pair
## that stood apart and did not move still stands apart): the same pushes in the same order as before, for a fraction
## of the work; free_place is not asked for a soldier no solid can reach (FOOT_REACH, RIDER_REACH). RELAX_PASSES and
## RELAX_USEC (looked at between passes and within them after the minimum work) bound the solver. A frame
## that has not settled by then leaves where it got to for the next ones (CARRY: they start from it, fading over
## CARRY_HOLD frames), so a jam is worked on over a few frames and no frame of it costs more than its budget.
const RELAX_PASSES := 60
const RELAX_USEC := 1300
## A rider rotating in place temporarily needs more room than his file. A single
## scheduler pause can exhaust the time budget on the first push and leave him
## across the next rider. Guarantee enough passes for a turn, still exiting as
## soon as every pair separates. The inside file compresses on bends.
## A column up to four ranks deep needs four passes, rising to twenty
## at the maximum of twelve ranks of two riders.
const TURN_PASSES := 16
## Twelve mounted pairs turning on a bend can take 30 passes to settle.
## Exit earlier whenever the last pair separates.
const LONG_TURN_PASSES := 32
const RIDER_PASSES := 4
const MAX_RIDER_PASSES := 20
const NEAR_MARGIN := 0.6
const LIST_FROM := 2
const NO_CARRY := {}
const CARRY_HOLD := 8
const CARRY_KEEP := 0.85
const CARRY_EPS := 0.01
## How near a solid may come before free_place can move a soldier (field_solids.gd: his footprint's discs, radius
## FOOT_R or RIDER_R plus 0.02, a horse's ±RIDER_AHEAD; push_out takes a box grown by that radius with square corners,
## so up to √2 of it from a corner): on foot 0.38 × √2, a rider 0.8 + 0.52 × √2, a little over.
const FOOT_REACH := 0.56
const RIDER_REACH := 1.56
const LATERAL_COST := 1.5
## The ranks standing on the last heading take it over this many metres of the route before its end.
const END_WINDOW_M := 3.0
const COLUMN_TURN_M := 2.5
## relax(): a soldier whose centre is this near a solid is kept out of it during the passes (a rider's horse
## reaches 1.3 m from his place).
const SOLID_NEAR := 2.2
## A soldier against a solid tries this many places on the way in to the block's middle line.
const SQUEEZE_STEPS := 8
## The turn about: soldiers turn where they stand, then walk on and catch the clock up.
const ABOUT_HOLD_MS := 450.0
const ABOUT_CATCH_MS := 900.0
## Round 5 (R5.2): the lane is read every NARROW_STEP metres of the route; the block narrows over NARROW_RAMP_M
## before a tight place and widens over as much after; the route's margin and the wall's gap (field.mjs
## FIELD_ROUTE_MARGIN, field_rules.gd PALISADE) count against the room.
const NARROW_STEP := 0.5
const NARROW_RAMP_M := 3.0
const NARROW_MARGIN := 0.3
const NARROW_WALL := 2.63

## The solids of the city (field_solids.gd), set by field_march.gd; null or empty: no solid rule.
static var solids: RefCounted = null
static var fog_bits := PackedByteArray()
static var reduced_motion := false
## QA (task #15): the passes the last relax() took, and whether it ended with every pair apart.
static var relax_passes := 0
static var relax_settled := true
static var relax_usec := 0
## QA: frames that started from a carried jam (relax() CARRY)
static var carry_frames := 0
## QA: microseconds of the last relax() before its first pass (reading the soldiers, their room to the solids)
static var relax_setup_usec := 0


## The block radius of an army of these units at soldier scale `scale` (the server's field-block.mjs
## blockRadius: the spot rules use it on both sides).
static func radius_for(units: Dictionary, roster: Array, scale := 1.0) -> float:
	var slots: Array = Formations.field_slots(units, roster)
	if slots.is_empty():
		return 0.0
	return float(layout(slots, scale).radius)


static func is_field(army: Dictionary) -> bool:
	return army.get("field", false)


## Block and column layouts of these slots (Formations.field_slots order: foot, riders, crossbows, siege).
## Returns block / column: Array of Vector2 (side, rear) per slot, centre (the block's middle, rear metres),
## radius (farthest body edge from that middle), half_b / half_c (widest side + body), depth_b / depth_c.
static func layout(slots: Array, scale := 1.0, foot_files := COLUMN_FOOT, rider_files := COLUMN_RIDERS) -> Dictionary:
	var groups: Array = []
	var key := ""
	for i in slots.size():
		var slot: Dictionary = slots[i]
		var mounted: bool = slot.get("mounted", false)
		var k := "%s|%s|%s" % [mounted, slot.get("ranged", false), str(slot.get("id", "")).begins_with("SIEGE")]
		if k != key:
			groups.append({"mounted": mounted, "members": []})
			key = k
		groups[-1].members.append(i)
	var best: Dictionary = {}
	var widest := 0.0
	for g: Dictionary in groups:
		widest = maxf(widest, (RIDER.x if g.mounted else FOOT.x) * g.members.size())
	var w := FOOT.x
	while w <= maxf(FOOT.x, widest) + 0.01:
		var trial := _stack(groups, slots.size(), func(g: Dictionary) -> int:
			return clampi(roundi(w / (RIDER.x if g.mounted else FOOT.x)), 1, g.members.size()), scale)
		if best.is_empty() or float(trial.radius) < float(best.radius) - 0.01:
			best = trial
		w += 0.2
	var column := _stack(groups, slots.size(), func(g: Dictionary) -> int:
		return mini(rider_files if g.mounted else foot_files, g.members.size()), scale)
	# Who takes which place in the column: front to back as in the block, and within each rank of the column
	# left to right as they stood, so folding in and spreading out never crosses two soldiers' ways.
	var places: Array = column.places.duplicate()
	for g: Dictionary in groups:
		var members: Array = g.members.duplicate()
		var spots: Array = members.map(func(i: int) -> Vector2: return column.places[i])
		members.sort_custom(func(a: int, b: int) -> bool:
			var pa: Vector2 = best.places[a]
			var pb: Vector2 = best.places[b]
			return pa.y < pb.y - 0.01 or (absf(pa.y - pb.y) <= 0.01 and pa.x < pb.x))
		spots.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y < b.y - 0.01 or (absf(a.y - b.y) <= 0.01 and a.x < b.x))
		var k := 0
		while k < spots.size():
			var end := k
			while end < spots.size() and absf((spots[end] as Vector2).y - (spots[k] as Vector2).y) <= 0.01:
				end += 1
			var rank: Array = members.slice(k, end)
			rank.sort_custom(func(a: int, b: int) -> bool: return (best.places[a] as Vector2).x < (best.places[b] as Vector2).x)
			for j in rank.size():
				places[rank[j]] = spots[k + j]
			k = end
	return {"block": best.places, "column": places, "centre": best.centre, "centre_c": column.centre, "radius": best.radius,
		"half_b": best.half, "half_c": column.half, "depth_b": best.depth, "depth_c": column.depth}


static func _stack(groups: Array, count: int, files_of: Callable, scale: float) -> Dictionary:
	# Ranks front to back: [members (slot indices), bodies, spacing across, rear, files]. A small group that
	# fits the free files of the rank before it stands there (a lone crossbowman behind 22 riders added a rank).
	var ranks: Array = []
	var rear := 0.0
	var last_body := 0.0
	for g: Dictionary in groups:
		var spacing: Vector2 = (RIDER if g.mounted else FOOT) * scale
		var body: Vector2 = (RIDER_BODY if g.mounted else FOOT_BODY) * scale
		var n: int = g.members.size()
		if not ranks.is_empty() and n <= int(ranks[-1][4]) - (ranks[-1][0] as Array).size():
			for j in n:
				ranks[-1][0].append(g.members[j])
				ranks[-1][1].append(body)
			continue
		var files: int = files_of.call(g)
		var count_ranks := ceili(float(n) / files)
		files = ceili(float(n) / count_ranks)  # even ranks: no near-empty last rank
		if not ranks.is_empty():
			rear += last_body + body.y + GROUP_GAP * scale
		for r in count_ranks:
			var members: Array = []
			var bodies: Array = []
			for j in range(r * files, mini(n, (r + 1) * files)):
				members.append(g.members[j])
				bodies.append(body)
			ranks.append([members, bodies, spacing.x, rear + r * spacing.y, files])
		rear += (count_ranks - 1) * spacing.y
		last_body = body.y
	var places: Array = []
	places.resize(count)
	var all_bodies: Array = []
	all_bodies.resize(count)
	for rank: Array in ranks:
		var k: int = (rank[0] as Array).size()
		for j in k:
			places[rank[0][j]] = Vector2((j - (k - 1) * 0.5) * float(rank[2]), float(rank[3]))
			all_bodies[rank[0][j]] = rank[1][j]
	var front := INF
	var back := -INF
	for i in count:
		front = minf(front, places[i].y - all_bodies[i].y)
		back = maxf(back, places[i].y + all_bodies[i].y)
	var centre := (front + back) * 0.5
	var radius := 0.0
	var half := 0.0
	for i in count:
		var p: Vector2 = places[i]
		var b: Vector2 = all_bodies[i]
		radius = maxf(radius, Vector2(absf(p.x) + b.x, absf(p.y - centre) + b.y).length())
		half = maxf(half, absf(p.x) + b.x)
	return {"places": places, "centre": centre, "radius": radius, "half": half, "depth": back - front}


## landscape.gd hook (the slots of a field army were (re)made): its block, the slots' side/rear set to it (the
## lane is planned for it, formation_extent measures it).
static func setup(cache: Dictionary, army: Dictionary, scale: float) -> void:
	if not is_field(army) or cache.get("slots", []).is_empty():
		cache.erase("field_block")
		return
	var slots: Array = cache.slots
	var shape := layout(slots, scale)
	var riders := {}
	var mounted := PackedByteArray()
	mounted.resize(slots.size())
	for i in slots.size():
		if slots[i].get("mounted", false):
			riders["%s_%d" % [slots[i].id, int(slots[i].index)]] = true
		mounted[i] = 1 if slots[i].get("mounted", false) else 0
		var b: Vector2 = shape.block[i]
		slots[i].fb = b
		slots[i].fc = shape.column[i]  # round 5: his place in the narrow block
		slots[i].fi = i  # build 1035 solids, round 8: his index in the folds (_fold)
		slots[i].side = b.x
		slots[i].rear = b.y
	var old: Dictionary = cache.get("field_block", {})
	# Route clearance and cached poses belong to this layout. A regenerated
	# army must not inherit the depth or slot indices of a deeper column.
	if old.has("mounted") and (old.mounted != mounted or old.scale != scale):
		old = {}
	shape.ms = float(old.get("ms", -1.0))
	for key: String in ["source", "now_centre", "now_heading", "turn", "mirror", "about", "s0", "points", "start_out", "end_out", "shift", "lane", "k", "k_ms",
			"long_fold", "fold_m", "closing", "fold_shift", "entry_k", "row_poses"]:
		if old.has(key):
			shape[key] = old[key]
	shape.scale = scale
	shape.riders = riders
	shape.mounted = mounted
	shape.track_rows = mounted.size() >= 22 and not mounted.has(0)
	cache.field_block = shape


## landscape.gd hook, in place of column_point: where this soldier of a field army walks or stands.
## Returns [position (not grounded), heading].
static func row(stage: Node3D, cache: Dictionary, army: Dictionary, slot: Dictionary, travel: float, heading: float, server_ms: float) -> Array:
	var fb: Dictionary = cache.field_block
	_update(stage, cache, fb, army, travel, server_ms)
	travel = _held(fb, travel, server_ms)
	# round 5 (R5.2): his place between the whole block and the narrow one, as the lane asks
	var narrowed := narrow_k(stage, cache, fb, travel, server_ms)
	var b := place(slot, narrowed, fb)
	var local := _local(fb, b.x, b.y)
	var depth := lerpf(float(fb.depth_b), float(fb.depth_c), narrowed)
	var place := _point(stage, cache, travel, local.x, local.y, heading, depth)
	# R3.7: a soldier whose place is against a solid (a trunk by the route, a rock) steps in towards the
	# block's middle line (the route keeps the block's radius clear: this is the last metre's guard).
	if _solid_ready():
		var need := (RIDER_BODY.x if slot.get("mounted", false) else FOOT_BODY.x) * float(fb.scale) + 0.1
		var at: Vector3 = place[0]
		if solids.clearance(Vector2(at.x, at.z), need) < need:
			var x0 := local.x
			for k in range(1, SQUEEZE_STEPS + 1):
				var x := lerpf(x0, 0.0, float(k) / SQUEEZE_STEPS)
				var trial := _point(stage, cache, travel, x, local.y, heading, depth)
				var q: Vector3 = trial[0]
				if k == SQUEEZE_STEPS or solids.clearance(Vector2(q.x, q.z), need) >= need:
					local.x = x
					place = trial
					break
	var about: Dictionary = fb.get("about", {})
	if not about.is_empty():
		# Turned about: he faces the old way and turns round where he stands (always the same hand).
		var u := clampf((server_ms - float(about.at)) / ABOUT_HOLD_MS, 0.0, 1.0)
		u = u * u * (3.0 - 2.0 * u)
		if about.has("start") and about.start.has(slot.fi):
			var previous: Array = about.start[slot.fi]
			place[0] = (previous[0] as Vector3).lerp(place[0], u)
			place[1] = lerp_angle(float(previous[1]) + PI, float(place[1]), u)
		place[1] = float(place[1]) + PI * (1.0 - u)
	var turn: Dictionary = fb.get("turn", {})
	if not turn.is_empty():
		# Turning to the new route: the block as one, from its old middle and heading to the new ones.
		var u := clampf((server_ms - float(turn.at)) / float(turn.ms), 0.0, 1.0)
		u = u * u * (3.0 - 2.0 * u)
		var angle := lerp_angle(float(turn.heading), float(fb.now_heading), u)
		var middle: Vector3 = (turn.centre as Vector3).lerp(fb.now_centre, u)
		var ahead := float(fb.middle_rear) - local.y
		var rigid := middle + Vector3(sin(angle), 0.0, cos(angle)) * ahead + Vector3(cos(angle), 0.0, -sin(angle)) * local.x
		# A second command can arrive before this turn has settled. Record the
		# visible axes so a subsequent turn starts from the displayed formation.
		turn.shown_heading = lerp_angle(angle, float(fb.now_heading), u * u)
		turn.shown_centre = middle.lerp(fb.now_centre, u * u)
		if turn.has("start") and turn.start.has(slot.fi):
			var old_pose: Array = turn.start[slot.fi]
			var offset: Vector3 = old_pose[0] - turn.centre
			var delta_angle := angle_difference(float(turn.heading), angle)
			rigid = (middle + offset.rotated(Vector3.UP, delta_angle)).lerp(rigid, u)
			angle = lerp_angle(float(old_pose[1]) + delta_angle, angle, u)
		place = [rigid.lerp(place[0], u * u), lerp_angle(angle, float(place[1]), u * u)]
	# A reversal starts from the last drawn pose, including an unfinished turn.
	# Keep recording on short connecting legs between two long marches.
	if fb.get("track_rows", false) or not turn.is_empty() or not about.is_empty():
		if not fb.has("row_poses"):
			fb.row_poses = {}
		fb.row_poses[slot.fi] = place
	return place


## Round 5 (R5.2): a soldier's place in the block narrowed by k (0 the whole block, 1 the narrow one).
## Build 1035 solids, round 8 (R8.1): part way, between the two folds of the block (_fold) either side of k.
static func place(slot: Dictionary, k: float, fb: Dictionary = {}) -> Vector2:
	var b: Vector2 = slot.fb
	if k <= 0.0 or not slot.has("fc"):
		return b
	if k < 1.0 and slot.has("fi") and fb.has("column") and fb.has("mounted"):
		var x := k * FOLD_STEPS
		var s := mini(int(x), FOLD_STEPS - 1)
		var i := int(slot.fi)
		return _fold(fb, s)[i].lerp(_fold(fb, s + 1)[i], x - s)
	return b.lerp(slot.fc, k)


## Build 1035 solids, round 8 (R8.1): the block's places `s` steps of FOLD_STEPS from the whole block to the
## narrow one, no two footprints in each other — each made once, when first asked. The places were a straight
## lerp: a rank of riders folding into two files brought two of them 1.4 m apart nose to tail half way (a horse
## is 2.6 m long), and relax() pushed the front one up to 2 m off his place on every frame of the fold (field
## QA R4.1, 2 runs in 6; no solid within 4 m of him). Now each soldier first moves back (or up) to his rank of
## the narrow block, over the first half, and then across to his file, over the second (widening: out to his
## file first, then up into his rank): no two meet on the way (every mix of foot, riders and crossbows up to 24,
## at 1/1600 steps). Any pair that still overlapped would be pushed apart here as relax() does (they all face
## the block's way: upright rectangles), so relax() has nothing left to do; the soldiers walk fold to fold.
const FOLD_STEPS := 16
const FOLD_PASSES := 40
static func _fold(fb: Dictionary, s: int) -> PackedVector2Array:
	var bank := "folds"
	if fb.get("long_fold", false):
		bank = "fold_in" if fb.closing else "fold_out"
	var folds: Array = fb.get(bank, [])
	if folds.size() != FOLD_STEPS + 1:
		folds = []
		folds.resize(FOLD_STEPS + 1)
		fb[bank] = folds
	if folds[s] != null:
		return folds[s]
	var block: Array = fb.block
	var column: Array = fb.column
	var mounted: PackedByteArray = fb.mounted
	var n := block.size()
	var u := float(s) / FOLD_STEPS
	var pos := PackedVector2Array()
	pos.resize(n)
	var half := PackedVector2Array()
	half.resize(n)
	# back (or up) first, then in: along the way over the first half, across over the second
	var along := smoothstep(0.0, 0.5, u)
	var across := smoothstep(0.5, 1.0, u)
	for i in n:
		var b: Vector2 = block[i]
		var c: Vector2 = column[i]
		pos[i] = Vector2(lerpf(b.x, c.x, across), lerpf(b.y, c.y, along))
		half[i] = (RIDER_RECT if mounted[i] == 1 else FOOT_RECT) * float(fb.scale)
	if s > 0 and s < FOLD_STEPS:
		if n > 0 and not mounted.has(0) and column[-1].y - block[-1].y > 3.0 * RIGID_M:
			_spread_ranks(pos, block, column, s, fb.get("long_fold", false), fb.get("closing", false))
		for _pass in FOLD_PASSES:
			var any := false
			for i in n:
				for j in range(i + 1, n):
					var d := pos[j] - pos[i]
					var gx := half[i].x + half[j].x - absf(d.x)
					if gx <= 0.001:
						continue
					var gy := half[i].y + half[j].y - absf(d.y)
					if gy <= 0.001:
						continue
					# the least push, one across the way dearer (relax()'s LATERAL_COST): half each
					var push := Vector2(1.0 if d.x >= 0.0 else -1.0, 0.0) * (gx * 0.5 + 0.002)
					if gx * (1.0 + LATERAL_COST) >= gy:
						push = Vector2(0.0, 1.0 if d.y >= 0.0 else -1.0) * (gy * 0.5 + 0.002)
					pos[i] -= push
					pos[j] += push
					any = true
			if not any:
				break
	folds[s] = pos
	return pos


## A long mounted column can still have its tail 20 m up the lane as the
## front stops. Opening all ranks at once puts that tail across the lane
## edge. Open the front rank first, then let its files draw level. Each
## following rank advances by the same distance, opening in its own turn.
## Reversing the sequence folds the block back into the narrow lane.
static func _spread_ranks(pos: PackedVector2Array, block: Array, column: Array, s: int, long_fold: bool, closing: bool) -> void:
	var starts := [0]
	for i in range(1, block.size()):
		if block[i].y != block[i - 1].y:
			if column[i].y == column[i - 1].y:
				return  # a pair shared by two ranks must keep the common timing
			starts.append(i)
	starts.append(block.size())
	var ranks := starts.size() - 1
	var delay := floori(float(FOLD_STEPS) / (2 * ranks))
	var span := (FOLD_STEPS - delay * (ranks - 1)) * 0.5
	var advanced := 0.0
	for rank in ranks:
		var t := float(FOLD_STEPS - s - rank * delay)
		var across := smoothstep(0.0, span, t)
		var along := smoothstep(span, 2.0 * span, t)
		if long_fold:
			# Over 16 samples, four ranks each spend three steps drawing
			# level and four moving across. Each starts three steps after
			# its predecessor. The lead rank changes first both ways.
			var phase := float(s if closing else FOLD_STEPS - s) - rank * 3.0
			if closing:
				along = 1.0 - clampf(phase / 3.0, 0.0, 1.0)
				across = 1.0 - smoothstep(3.0, 7.0, phase)
			else:
				along = clampf((phase - 4.0) / 3.0, 0.0, 1.0)
				across = smoothstep(0.0, 4.0, phase)
		var first: int = starts[rank]
		var gained := 0.0
		for i in range(first, starts[rank + 1]):
			gained = (column[i].y - column[first].y) * along
			pos[i] = Vector2(lerpf(column[i].x, block[i].x, across), column[i].y - advanced - gained)
		advanced += gained


## Round 5 (R5.2): how narrow the block walks with its front at `travel` (0..1), once a frame. A tight place of
## the route (lane()) within the block's length behind its front (the narrow block's depth) makes it narrow;
## it narrows over NARROW_RAMP_M before the front gets there (no sooner than it left the gate's field point)
## and widens over as much after its rear has left it; where it stands square at its spot it is whole.
static func narrow_k(stage: Node3D, cache: Dictionary, fb: Dictionary, travel: float, server_ms: float) -> float:
	if float(fb.get("k_ms", -1.0)) == server_ms and fb.has("k"):
		return float(fb.k)
	var points: PackedVector3Array = cache.points
	var total := maxf(0.001, float(cache.distances[-1]))
	var lane: PackedByteArray = fb.get("lane", PackedByteArray())
	var count := int(ceil(total / NARROW_STEP)) + 1
	if lane.size() != count:
		lane = PackedByteArray()
		lane.resize(count)
		lane.fill(0)
	if fb.get("long_fold", false):
		var k := _mounted_narrowing(stage, cache, fb, lane, travel, total)
		fb.lane = lane
		fb.k = k
		fb.k_ms = server_ms
		return k
	var depth := float(fb.depth_c)
	# Build 1035 solids, round 7 (R7.4): turned about (mirror: a drag back the way it came) the ranks stand ahead
	# of the anchor, not behind it — the block covers [travel, travel + depth] and narrows for a tight place there;
	# it looked behind the anchor only. (Round 8: the rider 2 m off his place met no tree — no solid within 4 m of
	# him; two riders folding stood in each other, _fold.)
	var behind := depth if not fb.get("mirror", false) else 0.0
	var before := 0.0 if not fb.get("mirror", false) else depth
	var lo := maxi(0, int(floor((travel - behind - NARROW_RAMP_M) / NARROW_STEP)))
	var hi := mini(count - 1, int(ceil((travel + before + NARROW_RAMP_M) / NARROW_STEP)))
	var k := 0.0
	for j in range(lo, hi + 1):
		if lane[j] == 0:
			lane[j] = _lane(stage, cache, fb, j * NARROW_STEP, total)
		if lane[j] != 2:
			continue
		var u := j * NARROW_STEP
		var away := 0.0
		if u > travel + before:
			away = (u - travel - before) / maxf(0.001, minf(NARROW_RAMP_M, u))
		elif u < travel - behind:
			away = (travel - behind - u) / NARROW_RAMP_M
		k = maxf(k, clampf(1.0 - away, 0.0, 1.0))
		if k >= 1.0:
			break
	fb.lane = lane
	# standing square at the spot (field_block _point: the last RIGID_M), it is the whole block again
	var rigid := smoothstep(total - RIGID_M, total, travel) if total > RIGID_M * 1.5 else (1.0 if travel >= total else 0.0)
	k *= 1.0 - rigid
	fb.k = k
	fb.k_ms = server_ms
	return k


## The anchor stays in the middle of deep mounted ranks, so read equally
## far ahead and behind it. Join gaps too short to open and close again.
## A half-fold never switches to the other rank sequence in mid-transition.
static func _mounted_narrowing(stage: Node3D, cache: Dictionary, fb: Dictionary, lane: PackedByteArray, travel: float, total: float) -> float:
	var ramp := float(fb.fold_m)
	var half := float(fb.depth_c) * 0.5
	var reach := half + 2.0 * ramp
	var lo := maxi(0, floori((travel - reach) / NARROW_STEP))
	var hi := mini(lane.size() - 1, ceili((travel + reach) / NARROW_STEP))
	var ahead := INF
	var behind := INF
	for i in range(lo, hi + 1):
		var offset := i * NARROW_STEP - travel
		if lane[i] == 0:
			lane[i] = _lane(stage, cache, fb, i * NARROW_STEP, total)
		if lane[i] != 2:
			continue
		if offset < 0.0:
			behind = -offset
		else:
			ahead = offset
			break
	var k := clampf((half + ramp - minf(ahead, behind)) / ramp, 0.0, 1.0)
	if ahead + behind <= 2.0 * (half + ramp):
		k = 1.0
	var closing := ahead <= behind
	var entry := float(fb.get("entry_k", 0.0))
	if entry + travel / ramp < k:
		k = entry + travel / ramp
		closing = true
	if k > (total - travel) / ramp:
		k = (total - travel) / ramp
		closing = false
	fb.closing = closing != fb.get("mirror", false)
	return k


## 1 where the route at `u` metres leaves room for the whole block, 2 where it does not (lane() of narrow_k).
## The gate's field point and the spot keep the whole block clear: the first and last block radius count wide.
static func _lane(stage: Node3D, cache: Dictionary, fb: Dictionary, u: float, total: float) -> int:
	var r := float(fb.radius)
	if u <= r or u >= total - r:
		return 1
	var points: PackedVector3Array = cache.points
	var distances: PackedFloat32Array = cache.distances
	var i := distances.bsearch(u)
	i = clampi(i, 1, points.size() - 1)
	var a: Vector3 = points[i - 1]
	var b: Vector3 = points[i]
	var span := float(distances[i]) - float(distances[i - 1])
	var p: Vector3 = a.lerp(b, clampf((u - float(distances[i - 1])) / span, 0.0, 1.0)) if span > 0.0 else b
	var half := float(fb.half_b)
	var room := INF
	var offset := wall_offset(stage, p)
	if offset != INF:
		room = offset - NARROW_WALL
		# The route keeps the narrow column in sight. Fold before the wider
		# ranks can touch fog between consecutive half-metre lane samples.
		if not fog_bits.is_empty() and not FieldReach.seen_disc(fog_bits, p.x, p.z, half + NARROW_MARGIN + NARROW_STEP * 0.5):
			return 2
	if _solid_ready():
		room = minf(room, solids.clearance(Vector2(p.x, p.z), half + NARROW_MARGIN + 0.5) - NARROW_MARGIN)
	return 2 if room < half else 1


## A soldier's (side, rear) from the anchor on this route: the layout behind the anchor, less the centring
## shift; turned about (mirror, after a route that goes back the way it came) the ranks stand ahead of it,
## each where he was, the last rank leading.
static func _local(fb: Dictionary, side: float, rear: float) -> Vector2:
	if fb.get("mirror", false):
		return Vector2(-side, -(rear - float(fb.shift)))
	return Vector2(side, rear - float(fb.shift))


## The anchor's travel during a turn about: held where it was for ABOUT_HOLD_MS while the soldiers turn, then
## eased onto the server's clock over ABOUT_CATCH_MS (with less motion: no hold).
static func _held(fb: Dictionary, travel: float, server_ms: float) -> float:
	var about: Dictionary = fb.get("about", {})
	if about.is_empty():
		return travel
	var t := server_ms - float(about.at)
	var k := smoothstep(ABOUT_HOLD_MS, ABOUT_HOLD_MS + ABOUT_CATCH_MS, t)
	return lerpf(minf(float(about.travel), travel), travel, k)


## On the route `rear` metres behind the anchor (column_point); past the end straight on along the last
## heading; within RIGID_M of the end the ranks of a block keep that heading (it stands square).
static func _point(stage: Node3D, route: Dictionary, travel: float, side: float, rear: float, heading: float, depth := 0.0) -> Array:
	var total := maxf(0.001, float(route.distances[-1]))
	var at := travel - rear
	if at < 0.0 and wall_offset(stage, route.points[0]) < 0.0:
		# Behind a start inside the town (2 m inside the gate): on into the town, away from the wall line (the
		# first leg backwards ran along the wall when the route met the gate at a slant, and came out of it).
		var start: Vector3 = route.points[0]
		var inward := Vector3(stage.walls.center.x - start.x, 0.0, stage.walls.center.y - start.z).normalized()
		var first: float = stage.route_heading(route, 0.0, heading, COLUMN_TURN_M)
		return [start + inward * (-at) + Vector3(cos(first), 0.0, -sin(first)) * side, first]
	var end_heading: float = stage.route_heading(route, maxf(0.0, total - END_WINDOW_M), heading, END_WINDOW_M)
	var end: Vector3 = route.points[route.points.size() - 1]
	var rigid := smoothstep(total - RIGID_M, total, travel) if total > RIGID_M * 1.5 else (1.0 if travel >= total else 0.0)
	# only the ranks of the block at the end, not the rest of a column still on its way behind it
	rigid *= 1.0 - smoothstep(depth + 1.0, depth + 4.0, total - at)
	if at > total or rigid >= 1.0:
		var base := end + Vector3(sin(end_heading), 0.0, cos(end_heading)) * (at - total)
		return [base + Vector3(cos(end_heading), 0.0, -sin(end_heading)) * side, end_heading]
	var follow: Array = stage.column_point(route, travel, side, rear, heading, false)
	if rigid <= 0.0:
		return follow
	var straight := end + Vector3(sin(end_heading), 0.0, cos(end_heading)) * (at - total)
	straight += Vector3(cos(end_heading), 0.0, -sin(end_heading)) * side
	return [(follow[0] as Vector3).lerp(straight, rigid), lerp_angle(float(follow[1]), end_heading, rigid)]


static func wall_offset(stage: Node3D, p: Vector3) -> float:
	var walls = stage.walls
	if walls == null or not walls.visible or walls.radii.size() != walls.SAMPLES:
		return INF
	return Vector2(p.x, p.z).distance_to(walls.center) - walls.radius_at(p.x, p.z)


## Once a frame per army: the centring shift and, on a new route, the turn (or the turn about).
static func _update(stage: Node3D, cache: Dictionary, fb: Dictionary, army: Dictionary, travel: float, server_ms: float) -> void:
	if float(fb.get("ms", -1.0)) == server_ms and fb.has("shift"):
		return
	var points: PackedVector3Array = cache.points
	var total := maxf(0.001, float(cache.distances[-1]))
	var last := float(fb.get("ms", -1.0))
	var dt := (server_ms - last) / 1000.0
	var fresh := fb.has("source") and not is_same(fb.source, cache.source)
	if fb.get("points", PackedVector3Array()) != points:
		fb.entry_k = float(fb.get("k", 0.0)) if fresh and fb.get("long_fold", false) and dt >= 0.0 and dt <= 1.5 else 0.0
		fb.points = points
		fb.start_out = wall_offset(stage, points[0]) > 0.0
		fb.end_out = wall_offset(stage, points[points.size() - 1]) > 0.0
		fb.erase("s0")
		fb.erase("long_fold")
		fb.erase("lane")  # round 5: the new route's lane is read afresh
	if fresh and fb.has("now_heading") and dt >= 0.0 and dt <= 1.5:
		# Back the way it came (the call home, a drag behind it): every soldier turns about where he stands.
		var way: float = stage.route_heading(cache, minf(travel + 1.5, total), float(fb.now_heading), 1.5)
		if absf(angle_difference(float(fb.now_heading), way)) > REVERSE:
			fb.mirror = not fb.get("mirror", false)
			fb.erase("turn")
			fresh = false
			# R3.6: every soldier stays where he stood (the centring shift goes on from its last value)
			fb.s0 = float(fb.get("shift", 0.0)) - float(fb.get("fold_shift", 0.0))
			if not reduced_motion:
				fb.about = {"at": server_ms, "travel": travel}
				if fb.has("row_poses"):
					fb.about.start = fb.row_poses
					fb.erase("row_poses")
	var interrupted: Dictionary = {}
	if fb.has("row_poses"):
		if fresh and dt >= 0.0 and dt <= 1.5 and (fb.has("turn") or fb.has("about")):
			interrupted = fb.row_poses
			fb.erase("row_poses")
			fb.erase("about")
		else:
			fb.row_poses.clear()  # never reuse a slot that was not drawn this frame
	if fb.has("about") and server_ms - float(fb.about.at) >= ABOUT_HOLD_MS + ABOUT_CATCH_MS:
		fb.erase("about")
	travel = _held(fb, travel, server_ms)
	var fraction := clampf(travel / total, 0.0, 1.0)
	var centre := float(fb.centre)
	var s0: float = fb.get("s0", centre if fb.start_out else 0.0)
	var s1 := centre if fb.end_out else (s0 if fb.get("mirror", false) else 0.0)
	fb.shift = lerpf(s0, s1, fraction)
	if not fb.has("long_fold"):
		# Four ranks of up to six horses grow by as much as 20.8 m
		# in a two-file lane. Spend that distance changing formation
		# and share the change between front and rear. Short routes,
		# other party layouts and standing positions keep their rules.
		var growth := float(fb.column[-1].y) - float(fb.block[-1].y)
		fb.fold_m = growth
		fb.long_fold = fb.track_rows \
			and growth > 3.0 * RIGID_M and total >= (2.0 - float(fb.get("entry_k", 0.0))) * fb.fold_m
	if fb.long_fold:
		var k := narrow_k(stage, cache, fb, travel, server_ms)
		var tail := place(cache.slots[-1], k, fb)
		fb.fold_shift = (tail.y - float(fb.block[-1].y)) * 0.5
		fb.shift += fb.fold_shift
	else:
		fb.fold_shift = 0.0
	fb.ms = server_ms
	# The block's middle and heading now; a new route (not a turn about) starts a turn from the last ones.
	centre += fb.fold_shift
	fb.middle_rear = _local(fb, 0.0, centre).y
	# the front edge of the block (the route's arrows start there)
	var half_depth := float(fb.depth_b) * 0.5 + float(fb.fold_shift)
	fb.front_rear = minf(_local(fb, 0.0, centre - half_depth).y, _local(fb, 0.0, centre + half_depth).y)
	var middle := _point(stage, cache, travel, 0.0, float(fb.middle_rear), float(fb.get("now_heading", 0.0)), float(fb.depth_b))
	if fresh and fb.has("now_centre") and dt >= 0.0 and dt <= 1.5:
		var previous: Dictionary = fb.get("turn", {})
		var heading := float(previous.get("shown_heading", fb.now_heading))
		var change := absf(angle_difference(heading, float(middle[1])))
		fb.turn = {"at": server_ms, "centre": previous.get("shown_centre", fb.now_centre), "heading": heading,
			"ms": maxf(TURN_MIN_MS, TURN_MS * change / PI)}
		if not interrupted.is_empty():
			fb.turn.start = interrupted
	elif fb.has("turn") and server_ms - float(fb.turn.at) >= float(fb.turn.ms):
		fb.erase("turn")
	fb.source = cache.source
	fb.now_centre = middle[0]
	fb.now_heading = float(middle[1])


static func _solid_ready() -> bool:
	return solids != null and not solids.cells.is_empty()


## After present_armies: no two soldiers of a field army stand in each other. Footprints are rectangles on
## each soldier's heading; an overlapping pair is pushed apart along the axis of least overlap, half each,
## up to RELAX_PASSES times (a turn of the route brings the inner files of a column together); then no
## footprint is left in a solid (field_solids.gd free_place).
## Every pair i < j of n soldiers (relax()'s first passes; made once per n).
static var _pairs_by_n := {}
static func _all_pairs(n: int) -> Array:
	var known: Variant = _pairs_by_n.get(n)
	if known != null:
		return known
	var a := PackedInt32Array()
	var b := PackedInt32Array()
	for i in n:
		for j in range(i + 1, n):
			a.append(i)
			b.append(j)
	_pairs_by_n[n] = [a, b]
	return _pairs_by_n[n]


## The pairs that can touch (relax(), round 14): within their reach plus `margin`, in the order i < j.
static func _near_pairs(pos: PackedVector2Array, reach: PackedFloat32Array, margin: float, pa: PackedInt32Array, pb: PackedInt32Array) -> void:
	pa.clear()
	pb.clear()
	var n := pos.size()
	for i in n:
		for j in range(i + 1, n):
			if pos[j].distance_to(pos[i]) < reach[i] + reach[j] + margin:
				pa.append(i)
				pb.append(j)


static func clear_carry(actor: Node) -> void:
	actor.remove_meta(&"fb_carry")
	actor.remove_meta(&"fb_hold")


static func relax(actor: Node3D, scale: float, riders: Dictionary, turning := false, budget_usec := RELAX_USEC) -> int:
	var units: Array[Node3D] = []
	for unit: Node in actor.get_children():
		if unit is Node3D and unit.name != &"Ferry":
			units.append(unit as Node3D)
	var n := units.size()
	if n < 2:
		clear_carry(actor)
		return 0
	var t0 := Time.get_ticks_usec()
	var pos := PackedVector2Array()
	var fwd := PackedVector2Array()
	var side := PackedVector2Array()
	var half := PackedVector2Array()
	var reach := PackedFloat32Array()
	var names := PackedStringArray()
	for u: Node3D in units:
		pos.append(Vector2(u.position.x, u.position.z))
		var z := u.basis.z
		var f := Vector2(z.x, z.z)
		f = f.normalized() if f.length_squared() > 0.000001 else Vector2(0, 1)
		fwd.append(f)
		side.append(f.orthogonal())
		names.append(String(u.name))
		var h: Vector2 = (RIDER_RECT if riders.has(names[-1]) else FOOT_RECT) * scale
		half.append(h)
		reach.append(h.length())
	var start := pos.duplicate()
	# round 14: the rest of the last frame's unsettled relax (CARRY): its soldiers start where they had been pushed to
	var carry: Dictionary = actor.get_meta(&"fb_carry") if actor.has_meta(&"fb_carry") else NO_CARRY
	if not carry.is_empty():
		carry_frames += 1
		for i in n:
			var off: Variant = carry.get(names[i])
			if off is Vector2:
				pos[i] += off
	# R3.7: the soldiers near a solid are also kept out of it on every fifth pass (and last of all), so the
	# push of a neighbour and the push of a trunk or a post settle together.
	var near_solid := PackedByteArray()
	near_solid.resize(n)
	var solid_ok := PackedByteArray()   # round 14: free_place left him where he was and he has not moved since
	solid_ok.resize(n)
	var origin := Vector2(actor.global_position.x, actor.global_position.z)
	var rider := PackedByteArray()
	rider.resize(n)
	var ready := _solid_ready()
	# round 14: how far each stands from the nearest solid now (capped at SOLID_NEAR): while he has moved less than that
	# less his footprint's reach, no solid can touch him and free_place would leave him where he is (not asked)
	var room0 := PackedFloat32Array()
	room0.resize(n)
	var reach_s := PackedFloat32Array()
	reach_s.resize(n)
	var p0 := pos.duplicate()
	for i in n:
		rider[i] = 1 if riders.has(names[i]) else 0
		reach_s[i] = (RIDER_REACH if rider[i] == 1 else FOOT_REACH) * scale
		if ready:
			room0[i] = solids.clearance(origin + pos[i], SOLID_NEAR * scale)
			near_solid[i] = 1 if room0[i] < SOLID_NEAR * scale else 0
	# the pairs that can touch: within their reach plus NEAR_MARGIN (made again when anyone has moved half of it)
	var margin := NEAR_MARGIN * scale
	var pa := PackedInt32Array()
	var pb := PackedInt32Array()
	var built := PackedVector2Array()
	var moved_prev := PackedByteArray()
	moved_prev.resize(n)
	var moved_now := PackedByteArray()
	moved_now.resize(n)
	var drift := margin * margin * 0.25
	var every_next := false
	relax_passes = RELAX_PASSES
	relax_settled = false
	# the budget is the passes' (reading the soldiers and their room to the solids above is the same as before)
	var t_pass := Time.get_ticks_usec()
	relax_setup_usec = t_pass - t0
	var minimum := 1
	if not riders.is_empty():
		var ranks := ceili(float(riders.size()) / COLUMN_RIDERS)
		minimum = clampi(2 * ranks - 4, RIDER_PASSES, MAX_RIDER_PASSES)
		if turning:
			minimum = maxi(minimum, LONG_TURN_PASSES if riders.size() == n and n >= 22 else TURN_PASSES)
	for _pass in RELAX_PASSES:
		var timed := _pass >= minimum
		if timed and Time.get_ticks_usec() - t_pass > budget_usec:
			relax_passes = _pass
			break
		moved_now.fill(0)
		if ready and _pass % 5 == 4:
			# only those a solid can touch (round 14), and within the budget
			var late := false
			for i in n:
				if timed and Time.get_ticks_usec() - t_pass > budget_usec:
					late = true
					break
				if near_solid[i] == 1 and solid_ok[i] == 0:
					if room0[i] - pos[i].distance_to(p0[i]) > reach_s[i]:
						continue
					var q: Vector2 = solids.free_place(origin + pos[i], fwd[i], rider[i] == 1, scale) - origin
					if q != pos[i]:
						pos[i] = q
						moved_now[i] = 1
					else:
						solid_ok[i] = 1
			if late:
				relax_passes = _pass
				break
		# The first passes look at every pair (most frames settle in a few); from LIST_FROM on, only the pairs that
		# can touch (the list), made again when anyone has moved half of NEAR_MARGIN since it was made.
		var use_list := _pass >= LIST_FROM and not every_next
		var every := _pass == 0 or every_next
		every_next = false
		if use_list:
			var stale := built.is_empty()
			if not stale:
				for i in n:
					if pos[i].distance_squared_to(built[i]) > drift:
						stale = true
						break
			if stale:
				_near_pairs(pos, reach, margin, pa, pb)
				built = pos.duplicate()
				every = true   # a pair new to the list was never looked at
		var la := pa
		var lb := pb
		var listed := use_list
		if not use_list:
			var every_pair: Array = _all_pairs(n)
			la = every_pair[0]
			lb = every_pair[1]
		var any := false
		var over := false
		var k := 0
		while k < la.size():
			# the budget is looked at within a pass too: a pass over a hard jam (most pairs in each other) costs ~1 ms
			if timed and (k & 31) == 31 and Time.get_ticks_usec() - t_pass > budget_usec:
				over = true
				break
			var i := la[k]
			var j := lb[k]
			k += 1
			if not every and moved_prev[i] == 0 and moved_prev[j] == 0 and moved_now[i] == 0 and moved_now[j] == 0:
				continue
			var d := pos[j] - pos[i]
			if d.length() >= reach[i] + reach[j]:
				continue
			# Separating axes of two oriented rectangles: the least overlap and its axis.
			var fi := fwd[i]
			var si := side[i]
			var fj := fwd[j]
			var sj := side[j]
			var hi := half[i]
			var hj := half[j]
			# (the four axes written out: fi, si, fj, sj; a push across the way is dearer: the files of a column stay
			# on their lines at a corner — cost = gap × (1 + LATERAL_COST × |a·si|))
			var gap := (absf(fi.dot(fi)) * hi.y + absf(si.dot(fi)) * hi.x) + (absf(fj.dot(fi)) * hj.y + absf(sj.dot(fi)) * hj.x) - absf(d.dot(fi))
			if gap <= 0.0:
				continue
			var least := gap * (1.0 + LATERAL_COST * absf(fi.dot(si)))
			var need := gap
			var axis := fi if d.dot(fi) >= 0.0 else -fi
			gap = (absf(fi.dot(si)) * hi.y + absf(si.dot(si)) * hi.x) + (absf(fj.dot(si)) * hj.y + absf(sj.dot(si)) * hj.x) - absf(d.dot(si))
			if gap <= 0.0:
				continue
			var cost := gap * (1.0 + LATERAL_COST * absf(si.dot(si)))
			if cost < least:
				least = cost
				need = gap
				axis = si if d.dot(si) >= 0.0 else -si
			gap = (absf(fi.dot(fj)) * hi.y + absf(si.dot(fj)) * hi.x) + (absf(fj.dot(fj)) * hj.y + absf(sj.dot(fj)) * hj.x) - absf(d.dot(fj))
			if gap <= 0.0:
				continue
			cost = gap * (1.0 + LATERAL_COST * absf(fj.dot(si)))
			if cost < least:
				least = cost
				need = gap
				axis = fj if d.dot(fj) >= 0.0 else -fj
			gap = (absf(fi.dot(sj)) * hi.y + absf(si.dot(sj)) * hi.x) + (absf(fj.dot(sj)) * hj.y + absf(sj.dot(sj)) * hj.x) - absf(d.dot(sj))
			if gap <= 0.0:
				continue
			cost = gap * (1.0 + LATERAL_COST * absf(sj.dot(si)))
			if cost < least:
				least = cost
				need = gap
				axis = sj if d.dot(sj) >= 0.0 else -sj
			var push := axis * (need * 0.6 + 0.01)
			pos[i] -= push
			pos[j] += push
			moved_now[i] = 1
			moved_now[j] = 1
			solid_ok[i] = 0
			solid_ok[j] = 0
			any = true
			if listed and (pos[i].distance_squared_to(built[i]) > drift or pos[j].distance_squared_to(built[j]) > drift):
				# a long push: the rest of this pass and the next one go over every pair, from the one after this
				# (the same pairs, in the same order, as a pass over all of them); the list is made again after
				var every_pair: Array = _all_pairs(n)
				la = every_pair[0]
				lb = every_pair[1]
				k = i * (2 * n - i - 1) / 2 + (j - i - 1) + 1
				listed = false
				every = true
				every_next = true
				built = PackedVector2Array()
		if over:
			relax_passes = _pass + 1
			break
		if not any:
			# Task #15: the pairs are clear; a soldier near a solid still in it is moved out now, and when that moves
			# anyone the pairs are looked at again. The solid step after the loop alone could put him into his
			# neighbour: after a drag (the block turned about) two soldiers stood 0.62 m apart, a trunk 0.4 m from one.
			var shifted := false
			if ready:
				for i in n:
					if solid_ok[i] == 1 or room0[i] - pos[i].distance_to(p0[i]) > reach_s[i]:
						continue
					if near_solid[i] == 0 and solids.clearance(origin + pos[i], SOLID_NEAR * scale) >= SOLID_NEAR * scale:
						continue
					var q: Vector2 = solids.free_place(origin + pos[i], fwd[i], rider[i] == 1, scale) - origin
					if q.distance_squared_to(pos[i]) > 0.000001:
						pos[i] = q
						moved_now[i] = 1
						shifted = true
					else:
						solid_ok[i] = 1
			if not shifted:
				relax_passes = _pass + 1
				relax_settled = true
				break
		var swap := moved_prev
		moved_prev = moved_now
		moved_now = swap
	# R3.7: last of all, a footprint still in a trunk, a lot or the wall is moved out of it.
	if ready:
		for i in n:
			if solid_ok[i] == 1 or room0[i] - pos[i].distance_to(p0[i]) > reach_s[i]:
				continue
			if near_solid[i] == 0 and solids.clearance(origin + pos[i], SOLID_NEAR * scale) >= SOLID_NEAR * scale:
				continue
			pos[i] = solids.free_place(origin + pos[i], fwd[i], rider[i] == 1, scale) - origin
	# round 14 (CARRY): a frame that did not settle within its budget leaves where it got to for the next one, which
	# starts from there; the frames after it go on carrying, fading (CARRY_KEEP), for CARRY_HOLD frames after the last
	# one that did not settle, so a jam is worked on over a few frames instead of in one long frame and does not come
	# back cold every other frame. A march whose frames settle carries nothing: it is pushed as before.
	var hold := int(actor.get_meta(&"fb_hold", 0))
	if not relax_settled:
		hold = CARRY_HOLD
	elif hold > 0:
		hold -= 1
	if hold > 0:
		var rest := {}
		var keep := 1.0 if not relax_settled else CARRY_KEEP
		var largest := 0.0
		for i in n:
			var off := (pos[i] - start[i]) * keep
			rest[names[i]] = off
			largest = maxf(largest, off.length())
		if largest >= CARRY_EPS * scale:
			actor.set_meta(&"fb_carry", rest)
			actor.set_meta(&"fb_hold", hold)
		else:
			hold = 0
	if hold <= 0 and (not carry.is_empty() or actor.has_meta(&"fb_hold")):
		clear_carry(actor)
	relax_usec = Time.get_ticks_usec() - t0
	var moved := 0
	for i in n:
		if pos[i].distance_squared_to(start[i]) > 0.000001:
			units[i].position.x = pos[i].x
			units[i].position.z = pos[i].y
			moved += 1
	return moved
