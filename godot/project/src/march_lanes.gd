extends RefCounted

# March lanes (build 1021, presentation only). The server's route is a grid path:
# on the world map 5 m cells that know only the height of the ground, in the city
# cells that keep 5 m from the building plots. Up to build 1020 the column was drawn
# exactly on it, so on the owner's phone it walked through the forest, through the
# houses of the villages, along and into the palisade and across the river with its
# rear rows. Here the drawn route keeps the server's start and end and its general
# course, but each metre of it may step up to CORRIDOR metres aside to pass between
# trees, houses, fences, rocks, the wall (only the gates are open) and the water, as
# wide as the column needs where it can; where it cannot, the column closes up
# (squeeze). The army's timing stays the server's: it covers the drawn route in the
# same time (along_route takes a fraction of it).
#
# The route is cut into stations every STEP metres; at each station the lane may lie
# at one of the lateral offsets 0.5 m (city) or LATERAL (world) apart. A dynamic
# programme picks the cheapest sequence of offsets (clearance from obstacles, distance
# from the server's route, turning), shifting at most MAX_SHIFT offsets per station
# (about 1-2 m sideways per metre). Measured on the server's own routes (qa_march_lanes:
# owner-like city with 16 buildings at level V, world map): samples of the drawn route
# inside an obstacle 0-2 instead of 6-45 on 7 of the 10 city routes; 14 instead of 29
# where two routes leave the home square between level-V buildings whose outlines
# touch, 6 instead of 26 on the longest one. Obstacles
# are discs (tree trunks) and oriented boxes (buildings, rocks, fences, the wall
# footing and its towers) in a hash of HASH-metre cells; water is read from the
# ground. Ferry legs of a city route are kept as they are (the raft carries the army).
# The work is done in slices of SLICE_USEC so a departing march never stalls a frame;
# while its column musters (1.4 s on the server, and the shown clock runs at least
# 1.65 s behind it) in slices of MUSTER_SLICE_USEC, so the lane is there before the
# column sets off (the stage sets slice_usec).

const STEP := 1.0
const LATERAL := 0.75
const HASH := 2.0
const MAX_SHIFT := 3
const SLICE_USEC := 2000
const MUSTER_SLICE_USEC := 6000
var slice_usec := SLICE_USEC
# Tools that render a frame in a second plan in one go (0: the game's slices).
static var slice_override := 0
const FOOTPRINTS := "res://assets/environment/scenery-footprints.json"
# World scenery the soldiers walk over (ground patches, grass, flat stones, a bridge).
const WALKABLE := {"dry_soil": true, "green_plain": true, "sandy_ground": true, "snow_patch": true,
	"stony_ground": true, "marsh_ground": true, "grass_hill": true, "small_hill": true, "farmland": true,
	"fern": true, "grass_tuft": true, "wildflowers": true, "fallen_branches": true, "forest_mushrooms": true,
	"pebbles": true, "flat_stone": true, "tall_reeds": true, "dry_shrub": true, "tiny_stone": true,
	"stone_bridge": true}
# Trunk radius of a tree per unit of its scale (the same as the battle places use).
const TRUNK := 0.24
# Free passage of the B18 gate scenes at scale 1 (measured from the meshes: the
# ground slab 0.3-2.2 m is empty for |x| < 1.25; the scene spans |x| < 5.6, |z| < 6.4).
const GATE_PASSAGE := 1.25
const GATE_SPAN := Vector2(5.6, 6.4)
# Costs per metre of lane.
const BLOCKED := 10000.0
const W_CLEAR := 3.0
const W_OFFSET := 0.12
const W_TURN := 0.25
const W_WATER := 40.0
## A server route that keeps a body clear of every solid is the lane itself (build 1035 solids, round 7): the column
## walks the very line the server timed.
const END_SKIP := 2.5

static var footprints := {}

var stage
var disc_c := PackedVector2Array()
var disc_r := PackedFloat32Array()
var box_c := PackedVector2Array()
var box_h := PackedVector2Array()
var box_axis := PackedVector2Array()
var cells := {}
var signature := ""
var slice_end := 0
# Diagnostics of the last plan (QA, debug overlay).
var last := {}

# Set when the scene went away while a plan waited for the next frame (a switch to the
# other map on the phone frees the scene): the plan stops and nothing is drawn from it.
var aborted := false

func pause() -> void:
	if Time.get_ticks_usec() < slice_end:
		return
	if not is_instance_valid(stage) or not stage.is_inside_tree():
		aborted = true
		return
	await stage.get_tree().process_frame
	if not is_instance_valid(stage) or not stage.is_inside_tree():
		aborted = true
	slice_end = Time.get_ticks_usec() + (slice_override if slice_override > 0 else slice_usec)

func clear() -> void:
	clear_cache.clear()
	body_memo.clear()
	disc_c.clear(); disc_r.clear(); box_c.clear(); box_h.clear(); box_axis.clear(); cells.clear()

func insert(code: int, centre: Vector2, reach: float) -> void:
	if not clear_cache.is_empty() or not body_memo.is_empty():  # (round 8: a solid added: what was worked out goes)
		clear_cache.clear()
		body_memo.clear()
	var x0 := floori((centre.x - reach) / HASH)
	var x1 := floori((centre.x + reach) / HASH)
	var z0 := floori((centre.y - reach) / HASH)
	var z1 := floori((centre.y + reach) / HASH)
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var key := Vector2i(cx, cz)
			if not cells.has(key):
				cells[key] = PackedInt32Array()
			cells[key].append(code)

func add_disc(centre: Vector2, radius: float) -> void:
	disc_c.append(centre)
	disc_r.append(radius)
	insert(disc_c.size() - 1, centre, radius)

# An oriented box: centre, half extents along its own axes, `axis` = its local x
# direction on the ground (unit vector).
func add_box(centre: Vector2, half: Vector2, axis: Vector2) -> void:
	box_c.append(centre)
	box_h.append(half)
	box_axis.append(axis.normalized() if axis.length_squared() > 0.0 else Vector2.RIGHT)
	insert(-box_c.size(), centre, half.length())

func add_transformed_box(xform: Transform3D, local_centre: Vector2, local_half: Vector2) -> void:
	var c := xform * Vector3(local_centre.x, 0.0, local_centre.y)
	var ax := xform.basis.x
	var az := xform.basis.z
	var half := Vector2(local_half.x * Vector2(ax.x, ax.z).length(), local_half.y * Vector2(az.x, az.z).length())
	add_box(Vector2(c.x, c.z), half, Vector2(ax.x, ax.z))

const WORLD_TABLE := "res://data/world_march/world_solids.json"
static var world_solids := {}
static var cliff_cells := {}
## clearance() counts the world map's cliffs (the lanes); a body check of the things alone sets it false.
var with_cliffs := true

static func world_table() -> Dictionary:
	if world_solids.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(WORLD_TABLE))
		world_solids = parsed if parsed is Dictionary else {"discs": [], "boxes": []}
	return world_solids

static func footprint_table() -> Dictionary:
	if footprints.is_empty() and FileAccess.file_exists(FOOTPRINTS):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(FOOTPRINTS))
		if parsed is Dictionary:
			footprints = parsed
	return footprints

# The obstacle tables of the stage; rebuilt when the city's buildings, wall or trees change.
func prepare(owner) -> void:
	stage = owner
	aborted = false
	var key := "world" if stage.map_name == "world" else "%d/%d/%s" % [stage.vegetation_rebuilds, stage.town_rebuilds, stage.walls.signature]
	if key == signature:
		return
	slice_end = Time.get_ticks_usec() + slice_usec
	clear()
	if stage.map_name == "world":
		# Build 1035, solids (task #12): the world map's solids as the server plans round them (one table:
		# data/world_march/world_solids.json, godot/tools/world-solids-1035.mjs): trunks, rocks, the mountain
		# models, fences, ruins, the towns' halls and houses; ferns, grass, bushes and the like are walked through.
		var counted := 0
		var world_list := world_table()
		if cliff_cells.is_empty():
			for kind in ["cliffs", "sea"]:
				for run: Array in world_list.get(kind, []):
					for x in range(int(run[0]), int(run[1]) + 1):
						cliff_cells[Vector2i(x, int(run[2]))] = true
		for d: Array in world_list.get("discs", []):
			counted += 1
			if counted % 256 == 0:
				await pause()
				if aborted:
					signature = ""
					return
			add_disc(Vector2(float(d[0]), float(d[1])), float(d[2]))
		for b: Array in world_list.get("boxes", []):
			counted += 1
			if counted % 128 == 0:
				await pause()
				if aborted:
					signature = ""
					return
			add_box(Vector2(float(b[0]), float(b[1])), Vector2(float(b[2]), float(b[3])), Vector2(float(b[4]), float(b[5])))
	else:
		# (the forest may be rebuilt while this waits between slices: a cell gone since is skipped, and the key
		# taken at the start no longer matches, so the table is made again — build 1035 solids)
		for cell in stage.standing_tree_cells.keys():
			await pause()
			if aborted:
				signature = ""
				return
			for tree: Vector2 in stage.standing_tree_cells.get(cell, []):
				add_disc(tree, 0.4)
		for lot: Dictionary in stage.town_plan.lots:
			var body: Rect2 = lot.body
			add_box(body.get_center(), body.size * 0.5 + Vector2(0.2, 0.2), Vector2.RIGHT)
		await pause()
		if aborted:
			signature = ""
			return
		add_wall()
	signature = key

# Build 1035, solids (task #12; was field_solids.gd since round 3): every solid of the city map the soldiers meet,
# for the lanes and for each soldier's footprint (free_body):
#  · the forest layer's own trees, rocks, fallen trunks and the adventure's landmarks round the town
#    (data/field_march/field_forest.json, the same discs as the server's solids.mjs), the trees and trunks of the
#    meadow band round the town left out from Town Hall III (FieldRules.in_meadow; the layer draws none there);
#  · the wall from city_walls.gd's own parts (the footing of the palisade, the towers' footings and stone bases, the
#    open leaves of the side gates) rather than from the drawn multimeshes, so a run without a screen (--headless,
#    where a multimesh keeps no transforms) sees the same wall as the game;
#  · the main gate's posts and palisade read from its scene's meshes (the box round the whole scene reaches 12 m
#    in front of the wall over its ground slab, which is walked over).
const FieldRules = preload("res://src/field_march/field_rules.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const BeastGlades = preload("res://src/beasts/beast_glades.gd")
const WALL_PARTS := ["footing", "tower_footing", "tower_base_stone", "gate_doors"]
## The gate scene is read in cells of GATE_CELL of its own units, between GATE_LOW and GATE_HIGH of them above
## its origin (a soldier's body; its ground slab lies below).
const GATE_CELL := 0.25
const GATE_LOW := 0.16
const GATE_HIGH := 1.05
## The meadow band of this city (OwnerTrees.yard_context); empty: the stage's own city.
var meadow: Dictionary = {}
## The adventure's landmarks (a site's whole ground as one disc: the field keeps off it); the squad walks onto its
## site, so its own table leaves them out.
var with_marks := true


func add_wall() -> void:
	var ctx := meadow
	if ctx.is_empty() and stage.get("forest_last_state") is Dictionary and stage.forest_last_state.get("city") is Dictionary:
		ctx = OwnerTrees.yard_context(stage.forest_last_state.city, stage.data)
	var forest: Dictionary = FieldRules.forest_data()
	for section: String in (["trees", "rocks", "trunks", "marks"] if with_marks else ["trees", "rocks", "trunks"]):
		for d: Array in forest.get(section, []):
			if maxf(absf(float(d[0])), absf(float(d[1]))) > FieldRules.FIELD_BOUND + 10.0:
				continue
			var own := Vector2(float(d[3]), float(d[4])) if d.size() > 4 else Vector2(float(d[0]), float(d[1]))
			if section in ["trees", "trunks"] and FieldRules.in_meadow(ctx, own):
				continue
			# [beasts-visible-1035] no tree, rock or fallen trunk in a beast's glade (BeastGlades; the landmarks stay)
			if section != "marks" and BeastGlades.covers(own, 0.0, ctx.get("glades", [])):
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


## Build 1035, solids (task #12): a soldier's footprint with the models' real sizes (field_block.gd: on foot
## 1.02 x 0.65 m, mounted 1.25 x 2.55 m), as discs [along, across, radius] at soldier scale 1.
const FOOT_DISCS := [[0.0, -0.19, 0.33], [0.0, 0.19, 0.33]]
const RIDER_DISCS := [[-0.67, 0.0, 0.61], [0.0, 0.0, 0.61], [0.67, 0.0, 0.61]]
## Kept between a footprint and a solid by free_body: the body is drawn turned a little behind its heading
## (landscape.gd smooth_yaw), which swings a horse's ends by a few centimetres.
const BODY_MARGIN := 0.12


## The lane's body (landscape.gd request_lane; drenovar-server v6 city-route.mjs bodyHalf): the widest soldier's real
## half width across (a horse 0.61 m, on foot 0.52 m at soldier scale 1).
static func lane_body_for(slots: Array, scale: float) -> float:
	for slot in slots:
		if bool(slot.get("mounted", false)):
			return RIDER_DISCS[0][2] * scale
	return (absf(FOOT_DISCS[0][1]) + FOOT_DISCS[0][2]) * scale


static func body_discs(q: Vector2, heading: float, mounted: bool, scale: float, margin := 0.0) -> Array:
	var ahead := Vector2(sin(heading), cos(heading))
	var side := Vector2(cos(heading), -sin(heading))
	var out: Array = []
	for d: Array in (RIDER_DISCS if mounted else FOOT_DISCS):
		out.append([q + (ahead * float(d[0]) + side * float(d[1])) * scale, (float(d[2]) + margin) * scale])
	return out


## The soldier at q facing `heading` moved (as one) out of every solid its whole footprint overlaps: each disc
## pushed out in turn, the body following the largest push, a few times over; then, if a disc still stands in a
## solid (a place between solids that touch), the nearest place round it where the whole footprint is free.
func free_body(q: Vector2, heading: float, mounted: bool, scale: float) -> Vector2:
	if cells.is_empty():
		return q
	# Round 8 (R8.2): most soldiers stand clear. The 0.5 m cell he stands in knows, once worked out and until the
	# table changes (a column's soldiers walk the same cells, frame after frame), its clearance and the solids near
	# it (_cell, _cell_solids): a body whose whole reach fits in the clearance (less half the cell's diagonal) is free, a
	# lookup and no search; any other is tested and pushed against those few solids, not the table's hash cells.
	var reach: float = (((RIDER_DISCS[2][0] + RIDER_DISCS[2][2]) if mounted else (absf(FOOT_DISCS[0][1]) + FOOT_DISCS[0][2])) + BODY_MARGIN) * scale
	var cell := _cell(q)
	if float(cell[0]) - CLEAR_CELL * 0.71 >= reach + 0.01:
		return q
	var wall := int(cell[3])
	if wall == 1 or (wall == 2 and _unseen(q)):
		return q
	# (the discs' offsets once, no arrays a soldier a frame)
	var ahead := Vector2(sin(heading), cos(heading)) * scale
	var side := Vector2(cos(heading), -sin(heading)) * scale
	var shape: Array = RIDER_DISCS if mounted else FOOT_DISCS
	var offsets := PackedVector2Array()
	var radii := PackedFloat32Array()
	for d: Array in shape:
		offsets.append(ahead * float(d[0]) + side * float(d[1]))
		radii.append((float(d[2]) + BODY_MARGIN) * scale)
	# near a solid but not in it (the usual case by a trunk): a cheap overlap test before any push
	var near := _cell_solids(cell, q, reach + FREE_SPAN)
	if not _body_among(q, offsets, radii, near):
		return q
	# Round 8 (R8.2): one standing where he stood last frame (a halted column, a soldier at his battle place) gets
	# the same answer, kept (the memo goes with the table, and when it grows large).
	var key := Vector4i(roundi(q.x * 1000.0), roundi(q.y * 1000.0), roundi(heading * 1000.0), roundi(scale * 1000.0) * 2 + (1 if mounted else 0))
	var known: Variant = body_memo.get(key)
	if known != null:
		return known
	var free := _free_from(q, offsets, radii, near, BODY_MARGIN * scale)
	if body_memo.size() >= BODY_MEMO_MAX:
		body_memo.clear()
	body_memo[key] = free
	return free


const BODY_MEMO_MAX := 4096
var body_memo := {}


## Round 8 (R8.2): on the city map a soldier inside the wall line is never drawn (field_fade.gd: every march, a
## field army, a hunt, the way home): his footprint is not tested — the rear of a column still in the gate and
## the town, where the passage between the towers is narrower than a horse and its margin (the ring search
## moved such a rider 3-4 m, on every frame he stood there, unseen). _wall_state: for a cell, 1 all of it
## inside the line, 0 none of it (or no wall), 2 the line crosses it (_unseen tests the soldier's own point).
func _unseen(q: Vector2) -> bool:
	if stage == null or not is_instance_valid(stage) or stage.map_name != "city":
		return false
	var w = stage.walls
	return w != null and w.visible and w.radii.size() == w.SAMPLES and w.inside(q.x, q.y, 0.0)


func _wall_state(middle: Vector2) -> int:
	if stage == null or not is_instance_valid(stage) or stage.map_name != "city":
		return 0
	var w = stage.walls
	if w == null or not w.visible or w.radii.size() != w.SAMPLES:
		return 0
	if w.inside(middle.x, middle.y, CLEAR_CELL * 0.71):
		return 1
	return 2 if w.inside(middle.x, middle.y, -CLEAR_CELL * 0.71) else 0


## free_body's push: each disc pushed out in turn (push_out's three passes, not its own ring search: the body's
## comes after), the body following the largest push, a few times over; then, if a disc still stands in a solid
## (a place between solids that touch), the nearest place round it where the whole footprint is free — the first
## free one on the nearest ring (round 8: they are all as near; it searched on through the ring).
## Round 8 (R8.2): `near` holds every solid within FREE_SPAN of the body's reach (the cell's, _cell_solids): the
## pushes and the nearer rings test those alone, not the table's hash cells again for each disc and pass; past
## FREE_SPAN the table itself, and a place found past it is checked against the table.
## Round 8: where the body and its margin (`margin`, BODY_MARGIN) find no way out by pushes, half the margin and
## then the body alone are pushed before any ring search. The main gate between its towers is wider than a horse
## (the server's route keeps a horse clear there) but not than a horse and its margin: the ring search moved each
## rider of a rank leaving the gate 2-4 m aside, all onto one spot, frame after frame (hall V, the perf march).
const FREE_SPAN := 1.2
func _free_from(q: Vector2, offsets: PackedVector2Array, radii: PackedFloat32Array, near: PackedInt32Array, margin: float) -> Vector2:
	var start := q
	var bare := radii
	for tier in 3:
		var r := radii
		if tier > 0:
			r = PackedFloat32Array()
			for k in radii.size():
				r.append(radii[k] - margin * (0.5 if tier == 1 else 1.0))
		var got := _passes(start, offsets, r, near)
		if got[1]:
			return got[0]
		q = got[0]
		bare = r
	for ring in range(1, 41):
		var dist := ring * 0.2
		var local := q.distance_to(start) + dist <= FREE_SPAN
		for k in 24:
			var c := q + Vector2.from_angle(TAU * k / 24.0) * dist
			if local:
				if _body_among(c, offsets, bare, near):
					continue
				if not _body_in(c, offsets, bare):
					return c
			elif not _body_in(c, offsets, bare):
				return c
	return q


## Up to six pushes of the body from q (free_body); [where it ends, whether the body is free there].
func _passes(q: Vector2, offsets: PackedVector2Array, radii: PackedFloat32Array, near: PackedInt32Array) -> Array:
	var start := q
	for _pass in 6:
		var local := q.distance_to(start) <= FREE_SPAN
		var worst := Vector2.ZERO
		for k in offsets.size():
			var c: Vector2 = q + offsets[k]
			var push := (_push_among(c, radii[k], near) if local else push_out(c, radii[k], false)) - c
			if push.length_squared() > worst.length_squared():
				worst = push
		if worst.length_squared() < 0.000001:
			if local:
				return [q, true]  # (the gathered solids are all those within the body's reach here)
			break
		q += worst
	return [q, not _body_in(q, offsets, radii)]


## The footprint (discs at these offsets from q, these radii) overlaps a solid.
func _body_in(q: Vector2, offsets: PackedVector2Array, radii: PackedFloat32Array) -> bool:
	for k in offsets.size():
		if overlaps(q + offsets[k], radii[k]):
			return true
	return false


## push_out's three passes on these solids only.
func _push_among(q: Vector2, radius: float, near: PackedInt32Array) -> Vector2:
	for _pass in 3:
		var moved := false
		for code: int in near:
			if code >= 0:
				var c: Vector2 = disc_c[code]
				var r: float = disc_r[code] + radius
				var d := q.distance_to(c)
				if d < r - 0.0005:
					q = c + ((q - c) / d if d > 0.0001 else Vector2.RIGHT) * r
					moved = true
			else:
				var k := -code - 1
				var axis: Vector2 = box_axis[k]
				var across := Vector2(-axis.y, axis.x)
				var rel: Vector2 = q - box_c[k]
				var lx := rel.dot(axis)
				var lz := rel.dot(across)
				var half: Vector2 = box_h[k] + Vector2(radius, radius)
				if absf(lx) < half.x - 0.0005 and absf(lz) < half.y - 0.0005:
					if half.x - absf(lx) < half.y - absf(lz):
						lx = half.x if lx >= 0.0 else -half.x
					else:
						lz = half.y if lz >= 0.0 else -half.y
					q = box_c[k] + axis * lx + across * lz
					moved = true
		if not moved:
			break
	return q


## The footprint overlaps one of these solids (overlaps() on them only).
func _body_among(q: Vector2, offsets: PackedVector2Array, radii: PackedFloat32Array, near: PackedInt32Array) -> bool:
	for k in offsets.size():
		var c: Vector2 = q + offsets[k]
		var radius: float = radii[k]
		for code: int in near:
			if code >= 0:
				if c.distance_to(disc_c[code]) < disc_r[code] + radius - 0.001:
					return true
			else:
				var j := -code - 1
				var axis: Vector2 = box_axis[j]
				var rel: Vector2 = c - box_c[j]
				var half: Vector2 = box_h[j] + Vector2(radius, radius)
				if absf(rel.dot(axis)) < half.x - 0.001 and absf(rel.dot(Vector2(-axis.y, axis.x))) < half.y - 0.001:
					return true
	return false


## Round 8 (R8.2): q's CLEAR_CELL cell, [the table's clearance at its middle (its discs and boxes, no cliffs: a
## mountain's side is no body's solid; at most CLEAR_CAP), the solids near it (_cell_solids), their span, where
## the wall line is (_wall_state)] — worked out once and kept until the table changes.
const CLEAR_CELL := 0.5
const CLEAR_CAP := 2.5
var clear_cache := {}
func _cell(q: Vector2) -> Array:
	var key := Vector2i(floori(q.x / CLEAR_CELL), floori(q.y / CLEAR_CELL))
	var known: Variant = clear_cache.get(key)
	if known != null:
		return known
	var keep := with_cliffs
	with_cliffs = false
	var middle := (Vector2(key) + Vector2(0.5, 0.5)) * CLEAR_CELL
	var info := [clearance(middle, CLEAR_CAP), PackedInt32Array(), -1.0, _wall_state(middle)]
	with_cliffs = keep
	clear_cache[key] = info
	return info


## The solids (codes) within `span` of any point of q's cell, gathered the first time a body there is not clear
## (the cell's info, _cell; a wider span asked gathers again).
func _cell_solids(info: Array, q: Vector2, span: float) -> PackedInt32Array:
	if float(info[2]) >= span:
		return info[1]
	var middle := (Vector2(floori(q.x / CLEAR_CELL), floori(q.y / CLEAR_CELL)) + Vector2(0.5, 0.5)) * CLEAR_CELL
	var reach := span + CLEAR_CELL * 0.71
	var near := PackedInt32Array()
	for cz in range(floori((middle.y - reach) / HASH), floori((middle.y + reach) / HASH) + 1):
		for cx in range(floori((middle.x - reach) / HASH), floori((middle.x + reach) / HASH) + 1):
			var list: Variant = cells.get(Vector2i(cx, cz))
			if list == null:
				continue
			for code: int in list:
				if near.has(code):
					continue
				var d: float
				if code >= 0:
					d = middle.distance_to(disc_c[code]) - disc_r[code]
				else:
					var k := -code - 1
					var rel: Vector2 = middle - box_c[k]
					var axis: Vector2 = box_axis[k]
					var local := Vector2(absf(rel.dot(axis)), absf(rel.dot(Vector2(-axis.y, axis.x)))) - box_h[k]
					d = Vector2(maxf(local.x, 0.0), maxf(local.y, 0.0)).length()
				if d < reach:
					near.append(code)
	info[1] = near
	info[2] = span
	return near


func body_overlaps(q: Vector2, heading: float, mounted: bool, scale: float) -> bool:
	for d: Array in body_discs(q, heading, mounted, scale, BODY_MARGIN):
		if overlaps(d[0], float(d[1])):
			return true
	return false


# Distance from q to the nearest obstacle, at most `cap` (0 on water in the city).
func clearance(q: Vector2, cap: float) -> float:
	var best := cap
	var x0 := floori((q.x - cap) / HASH)
	var x1 := floori((q.x + cap) / HASH)
	var z0 := floori((q.y - cap) / HASH)
	var z1 := floori((q.y + cap) / HASH)
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var list: Variant = cells.get(Vector2i(cx, cz))
			if list == null:
				continue
			for code: int in list:
				var d: float
				if code >= 0:
					d = q.distance_to(disc_c[code]) - disc_r[code]
				else:
					var k := -code - 1
					var rel: Vector2 = q - box_c[k]
					var axis: Vector2 = box_axis[k]
					var local := Vector2(absf(rel.dot(axis)), absf(rel.dot(Vector2(-axis.y, axis.x)))) - box_h[k]
					d = Vector2(maxf(local.x, 0.0), maxf(local.y, 0.0)).length() + minf(maxf(local.x, local.y), 0.0)
				if d < best:
					best = d
	if with_cliffs and not cliff_cells.is_empty() and stage != null and stage.map_name == "world":
		best = minf(best, cliff_distance(q, best))  # build 1035 solids: the lane keeps off a mountain's side
	return maxf(best, 0.0)


## Build 1035, solids (task #12): on the world map, metres from q to the nearest cliff or sea cell (world_solids.json:
## 1 m cells), at most `cap`. For the lanes (their clearance and the column's squeeze), not for a soldier's body: a
## town with no way down but over a mountain's side still walks its server route.
func cliff_distance(q: Vector2, cap: float) -> float:
	var best := cap
	var r := ceili(cap + 0.5)
	var cx := roundi(q.x)
	var cz := roundi(q.y)
	for z in range(cz - r, cz + r + 1):
		for x in range(cx - r, cx + r + 1):
			if not cliff_cells.has(Vector2i(x, z)):
				continue
			var d := Vector2(maxf(absf(q.x - x) - 0.5, 0.0), maxf(absf(q.y - z) - 0.5, 0.0)).length()
			if d < best:
				best = d
	return best

## Build 1030 QA («отряд проходит сквозь препятствия»): the lane is a corridor for the column's
## centre line; a soldier's own place (muster, the rows spread across, the ends of the route, a lane
## not yet in place) could still stand in a house, a trunk, a boulder or the wall (a rider 3.7 m inside
## a store at the start, a spearman 0.5 m inside a boulder). This moves a body of `radius` at q out of
## every solid zone it overlaps, to the nearest free point (a box grown by the radius, a trunk's disc
## plus the radius), in up to three passes for a place between two zones. The result is a continuous
## function of q, so a soldier walking past a corner slides along it instead of jumping. Returns q
## when it is free or when the obstacle tables are not built for this map yet.
func push_out(q: Vector2, radius: float, ring_search := true) -> Vector2:
	if cells.is_empty():
		return q
	for _pass in 3:
		var moved := false
		var x0 := floori((q.x - radius) / HASH)
		var x1 := floori((q.x + radius) / HASH)
		var z0 := floori((q.y - radius) / HASH)
		var z1 := floori((q.y + radius) / HASH)
		for cz in range(z0, z1 + 1):
			for cx in range(x0, x1 + 1):
				var list: Variant = cells.get(Vector2i(cx, cz))
				if list == null:
					continue
				for code: int in list:
					if code >= 0:
						var c: Vector2 = disc_c[code]
						var r: float = disc_r[code] + radius
						var d := q.distance_to(c)
						if d < r - 0.0005:
							q = c + ((q - c) / d if d > 0.0001 else Vector2.RIGHT) * r
							moved = true
					else:
						var k := -code - 1
						var axis: Vector2 = box_axis[k]
						var across := Vector2(-axis.y, axis.x)
						var rel: Vector2 = q - box_c[k]
						var lx := rel.dot(axis)
						var lz := rel.dot(across)
						var half: Vector2 = box_h[k] + Vector2(radius, radius)
						if absf(lx) < half.x - 0.0005 and absf(lz) < half.y - 0.0005:
							if half.x - absf(lx) < half.y - absf(lz):
								lx = half.x if lx >= 0.0 else -half.x
							else:
								lz = half.y if lz >= 0.0 else -half.y
							q = box_c[k] + axis * lx + across * lz
							moved = true
		if not moved:
			return q
	# Still in a zone after three passes: a place between zones that touch (two level-V houses whose
	# outlines meet, a house against the wall). The nearest free point on rings around it.
	if not ring_search or not overlaps(q, radius):  # (round 8: free_body searches for the whole body itself)
		return q
	for ring in range(1, 33):
		var dist := ring * 0.2
		var best := Vector2.INF
		for k in 24:
			var c := q + Vector2.from_angle(TAU * k / 24.0) * dist
			if not overlaps(c, radius) and (best == Vector2.INF or c.distance_squared_to(q) < best.distance_squared_to(q)):
				best = c
		if best != Vector2.INF:
			return best
	return q

## A body of `radius` at q overlaps a solid zone.
func overlaps(q: Vector2, radius: float) -> bool:
	var x0 := floori((q.x - radius) / HASH)
	var x1 := floori((q.x + radius) / HASH)
	var z0 := floori((q.y - radius) / HASH)
	var z1 := floori((q.y + radius) / HASH)
	for cz in range(z0, z1 + 1):
		for cx in range(x0, x1 + 1):
			var list: Variant = cells.get(Vector2i(cx, cz))
			if list == null:
				continue
			for code: int in list:
				if code >= 0:
					if q.distance_to(disc_c[code]) < disc_r[code] + radius - 0.001:
						return true
				else:
					var k := -code - 1
					var axis: Vector2 = box_axis[k]
					var rel: Vector2 = q - box_c[k]
					var half: Vector2 = box_h[k] + Vector2(radius, radius)
					if absf(rel.dot(axis)) < half.x - 0.001 and absf(rel.dot(Vector2(-axis.y, axis.x))) < half.y - 0.001:
						return true
	return false

## True when the tables describe the stage's map as it is now (a building placed or moved, the wall
## or the trees rebuilt change the key; a lane planned on an older key is planned again).
func current_key(owner) -> String:
	return "world" if owner.map_name == "world" else "%d/%d/%s" % [owner.vegetation_rebuilds, owner.town_rebuilds, owner.walls.signature]

## Samples of a finished lane (every 0.25 m, ferry legs and the route's own ends excluded) whose
## centre line has less than `body` of clearance: what is left after smoothing and simplify.
func unsafe_samples(points: PackedVector3Array, ferry: PackedByteArray, body: float) -> int:
	var bad := 0
	# (the things alone: a world route over a mountain's side is the server's choice for a town shut in by cliffs)
	var cliffs_kept := with_cliffs
	with_cliffs = false
	var first := Vector2(points[0].x, points[0].z)
	var last := Vector2(points[-1].x, points[-1].z)
	for i in range(1, points.size()):
		if ferry.size() > i and ferry[i] == 1:
			continue
		var a := Vector2(points[i - 1].x, points[i - 1].z)
		var b := Vector2(points[i].x, points[i].z)
		var n := maxi(1, ceili(a.distance_to(b) / 0.25))
		for s in range(0, n + 1):
			var q := a.lerp(b, float(s) / n)
			# (build 1035 solids: the route's own ends — a barracks door, a town's hall, the creature — by distance,
			# whatever the legs there; it was the first and the last leg only)
			if q.distance_to(first) < END_SKIP or q.distance_to(last) < END_SKIP:
				continue
			if clearance(q, body) < body * 0.999:
				bad += 1
	with_cliffs = cliffs_kept
	return bad

## Build 1035, solids (task #12): each sample of the lane (every 0.5 m, ferry legs and the route's own ends left
## out) closer than `body` to a solid becomes a vertex moved out to a body's clearance. [points, ferry].
func repair(points: PackedVector3Array, ferry: PackedByteArray, body: float) -> Array:
	var out := PackedVector3Array([points[0]])
	var out_ferry := PackedByteArray([ferry[0] if ferry.size() > 0 else 0])
	var first := Vector2(points[0].x, points[0].z)
	var last := Vector2(points[-1].x, points[-1].z)
	for i in range(1, points.size()):
		if not (ferry.size() > i and ferry[i] == 1):
			var a := points[i - 1]
			var b := points[i]
			var n := maxi(1, ceili(Vector2(b.x - a.x, b.z - a.z).length() / 0.5))
			for k in range(1, n):
				var q := a.lerp(b, float(k) / n)
				var flat := Vector2(q.x, q.z)
				if flat.distance_to(first) < END_SKIP or flat.distance_to(last) < END_SKIP:
					continue
				if clearance(flat, body) < body - 0.001:
					var moved := push_out(flat, body + 0.02)
					out.append(Vector3(moved.x, q.y, moved.y))
					out_ferry.append(0)
		out.append(points[i])
		out_ferry.append(ferry[i] if ferry.size() > i else 0)
	return [out, out_ferry]


## Build 1035, solids (task #12): on the world map, a mountain's side or the sea (the table's 1 m cliff cells, as the
## server's route goes round them).
func steep(q: Vector2) -> bool:
	return stage.map_name == "world" and cliff_cells.has(Vector2i(roundi(q.x), roundi(q.y)))


func wet(q: Vector2) -> bool:
	return not stage.dry_ground(Vector3(q.x, 0.0, q.y))

# A lane for `points` (the route as drawn so far, with its ferry legs flagged).
# `half_width`: half the column's width (largest |side| plus a soldier); `body`: a
# soldier's radius. Returns {points, ferry, clearance (per STEP metre of the lane),
# moved (largest offset)} or {} when the server's route is kept.
func plan(owner, points: PackedVector3Array, ferry: PackedByteArray, half_width: float, body: float, corridor: float) -> Dictionary:
	await prepare(owner)
	slice_end = Time.get_ticks_usec() + slice_usec
	if aborted or points.size() < 2:
		return {}
	# Build 1035, solids (task #12, round 7): a server route that already keeps a body clear of every solid
	# (drenovar-server v6 city-route.mjs, world-route.mjs) is the lane itself, so the column walks the line the
	# server timed; an older route through solids gets the whole corridor as before.
	var safe := unsafe_samples(points, ferry, body) == 0
	var given := 0.0
	for i in range(1, points.size()):
		given += Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length()
	var out_points := PackedVector3Array()
	var out_ferry := PackedByteArray()
	var start := 0
	var moved := 0.0
	var reference := 0.0
	for i in range(1, points.size()):
		reference += Vector2(points[i].x - points[i - 1].x, points[i].z - points[i - 1].z).length()
	# Dry stretches between ferry legs; a ferry leg is copied as it is.
	var k := 1 if not safe else points.size() + 1
	if safe:
		out_points = points.duplicate()
		for i in points.size():
			out_ferry.append(1 if ferry.size() > i and ferry[i] == 1 else 0)
	while k <= points.size():
		var leg := k < points.size() and ferry.size() > k and ferry[k] == 1
		if k == points.size() or leg:
			var stretch := points.slice(start, k)
			var lane: Dictionary = await plan_stretch(stretch, half_width, body, corridor)
			if aborted:
				return {}
			var drawn: PackedVector3Array = lane.get("points", stretch)
			moved = maxf(moved, float(lane.get("moved", 0.0)))
			for n in drawn.size():
				if not out_points.is_empty() and n == 0 and out_points[-1].is_equal_approx(drawn[0]):
					continue
				out_points.append(drawn[n])
				out_ferry.append(0)
			if leg:
				out_points.append(points[k])
				out_ferry.append(1)
				start = k
		k += 1
	# Build 1035, solids (task #12): a corner that smoothing or simplify cut too close to a solid is moved out.
	for _pass in (0 if safe else 2):
		var mended := repair(out_points, out_ferry, body)
		out_points = mended[0]
		out_ferry = mended[1]
	var length := 0.0
	for i in range(1, out_points.size()):
		length += Vector2(out_points[i].x - out_points[i - 1].x, out_points[i].z - out_points[i - 1].z).length()
	# Each row walks this far in the same time: a much longer lane would hurry the army.
	if length > given * 1.3 + 4.0:
		last = {"kept": "detour", "reference": given, "length": length}
		return {}
	var profile := PackedFloat32Array()
	var cap := half_width + 0.5
	var walked := 0.0
	var i := 1
	while i < out_points.size():
		var a := Vector2(out_points[i - 1].x, out_points[i - 1].z)
		var b := Vector2(out_points[i].x, out_points[i].z)
		var span := a.distance_to(b)
		while walked <= span and span > 0.0:
			var q := a.lerp(b, walked / span)
			profile.append(cap if out_ferry[i] == 1 else clearance(q, cap))
			walked += STEP
		walked -= span
		i += 1
		await pause()
		if aborted:
			return {}
	profile.append(cap)
	# What the lane is after every transformation (offsets, smoothing, simplify, the ends): samples of
	# its centre line closer than a body to a solid zone. The soldiers themselves are kept out of the
	# zones by push_out (landscape.gd) whatever this says; a lane with such samples is still drawn when
	# it is better than the server's route, and the count is reported.
	var unsafe := unsafe_samples(out_points, out_ferry, body)
	last = {"reference": given, "length": length, "moved": moved, "stations": profile.size(), "unsafe": unsafe, "key": signature}
	return {"points": out_points, "ferry": out_ferry, "clearance": profile, "moved": moved, "length": length,
		"unsafe": unsafe, "key": signature}

# One dry stretch: stations along the route, lateral offsets, cheapest sequence.
func plan_stretch(route: PackedVector3Array, half_width: float, body: float, corridor: float) -> Dictionary:
	var total := 0.0
	var marks := PackedFloat32Array([0.0])
	for i in range(1, route.size()):
		total += Vector2(route[i].x - route[i - 1].x, route[i].z - route[i - 1].z).length()
		marks.append(total)
	if total < STEP * 3.0:
		return {}
	var count := int(ceil(total / STEP)) + 1
	var stations := PackedVector2Array()
	for s in count:
		stations.append(at_distance(route, marks, minf(s * STEP, total)))
	# Smoothed directions (the grid route turns in 45-degree steps).
	var normals := PackedVector2Array()
	var reach := PackedFloat32Array()
	for s in count:
		var ahead := stations[mini(s + 3, count - 1)] - stations[maxi(s - 3, 0)]
		var t := ahead.normalized() if ahead.length_squared() > 0.0001 else Vector2.RIGHT
		normals.append(Vector2(-t.y, t.x))
	# The lane may not swing wider than the route's own turn allows (no loops on the
	# inner side of a corner): the offset stays within 0.8 of the local turn radius.
	for s in count:
		var before := normals[maxi(s - 2, 0)]
		var after := normals[mini(s + 2, count - 1)]
		var turn := absf(before.angle_to(after))
		var radius := (4.0 * STEP) / maxf(turn, 0.001)
		reach.append(minf(corridor, radius * 0.8))
	# Finer between the town's buildings, coarser on the open world map.
	var lateral := 0.5 if stage.map_name == "city" else LATERAL
	var lanes := int(round(corridor / lateral)) * 2 + 1
	var middle := lanes / 2
	var cap := half_width + 0.5
	var costs := PackedFloat32Array()
	costs.resize(count * lanes)
	for s in count:
		var side_sign := signf(normals[maxi(s - 2, 0)].cross(normals[mini(s + 2, count - 1)]))
		for j in lanes:
			var d := (j - middle) * lateral
			var cost := 0.0
			# Inner side of a turn beyond the turn radius: not allowed.
			if absf(d) > reach[s] + 0.001 and signf(d) == -side_sign and side_sign != 0.0:
				cost = BLOCKED
			elif absf(d) > corridor + 0.001:
				cost = BLOCKED
			else:
				var q := stations[s] + normals[s] * d
				var c := clearance(q, cap)
				var endpoint := s == 0 or s == count - 1
				if c < body and not endpoint:
					cost = BLOCKED
				else:
					cost = W_CLEAR * pow(maxf(0.0, half_width - c), 2.0) + W_OFFSET * absf(d)
				if wet(q) and not endpoint:
					cost += BLOCKED if stage.map_name == "city" else W_WATER
				if steep(q) and not endpoint:
					cost = BLOCKED  # build 1035 solids: a mountain's side or the sea (world_solids.json cliffs)
			costs[s * lanes + j] = cost
		await pause()
		if aborted:
			return {}
	# The lane starts and ends on the server's route.
	var best := PackedFloat32Array()
	best.resize(count * lanes)
	best.fill(INF)
	var from := PackedInt32Array()
	from.resize(count * lanes)
	best[middle] = costs[middle]
	for s in range(1, count):
		for j in lanes:
			var here := costs[s * lanes + j]
			var choice := -1
			var value := INF
			for shift in range(-MAX_SHIFT, MAX_SHIFT + 1):
				var p := j + shift
				if p < 0 or p >= lanes:
					continue
				var v := best[(s - 1) * lanes + p] + W_TURN * absf(shift)
				if v < value:
					value = v
					choice = p
			best[s * lanes + j] = value + here
			from[s * lanes + j] = choice
		if s % 8 == 0:
			await pause()
			if aborted:
				return {}
	var end := (count - 1) * lanes + middle
	var blocked := best[end] >= BLOCKED
	if blocked:
		# Somewhere nothing is free within the corridor: the cheapest lane goes on, marked blocked (the
		# soldiers' own places are still kept out of the solid zones, push_out).
		last = {"kept": "blocked"}
	var offsets := PackedFloat32Array()
	offsets.resize(count)
	var j := middle
	for s in range(count - 1, -1, -1):
		offsets[s] = (j - middle) * lateral
		if s > 0:
			j = from[s * lanes + j]
	# A light smoothing of the offsets (never onto an obstacle).
	var smooth := offsets.duplicate()
	for s in range(1, count - 1):
		var v := (offsets[s - 1] + offsets[s] * 2.0 + offsets[s + 1]) * 0.25
		var q := stations[s] + normals[s] * v
		if clearance(q, body + 0.01) >= body:
			smooth[s] = v
	var moved := 0.0
	var lane := PackedVector3Array()
	for s in count:
		var q := stations[s] + normals[s] * smooth[s]
		moved = maxf(moved, absf(smooth[s]))
		lane.append(Vector3(q.x, 0.0, q.y))
	lane[0] = route[0]
	lane[count - 1] = route[route.size() - 1]
	return {"points": simplify(lane, 0.06), "moved": moved, "blocked": blocked}

static func at_distance(route: PackedVector3Array, marks: PackedFloat32Array, at: float) -> Vector2:
	var i := clampi(marks.bsearch(at), 1, marks.size() - 1)
	var span := marks[i] - marks[i - 1]
	var w := (at - marks[i - 1]) / span if span > 0.0 else 0.0
	var p := route[i - 1].lerp(route[i], w)
	return Vector2(p.x, p.z)

# Drops points that lie within `tolerance` of the straight line of their neighbours.
static func simplify(points: PackedVector3Array, tolerance: float) -> PackedVector3Array:
	if points.size() < 3:
		return points
	var kept := PackedVector3Array([points[0]])
	var anchor := 0
	for i in range(1, points.size() - 1):
		var a := Vector2(points[anchor].x, points[anchor].z)
		var b := Vector2(points[i + 1].x, points[i + 1].z)
		var worst := 0.0
		for k in range(anchor + 1, i + 1):
			var q := Vector2(points[k].x, points[k].z)
			worst = maxf(worst, q.distance_to(Geometry2D.get_closest_point_to_segment(q, a, b)))
		if worst > tolerance:
			kept.append(points[i])
			anchor = i
	kept.append(points[-1])
	return kept

# How far a row of the column may spread across at `at` metres along the lane:
# 1 = as formed, less where the lane passes close to an obstacle.
static func squeeze(lane: Dictionary, at: float, half_width: float, body: float) -> float:
	var profile: PackedFloat32Array = lane.get("clearance", PackedFloat32Array())
	if profile.is_empty() or half_width <= body:
		return 1.0
	var f := clampf(at / STEP, 0.0, profile.size() - 1.0)
	var i := floori(f)
	var c := lerpf(profile[i], profile[mini(i + 1, profile.size() - 1)], f - i)
	return clampf((c - body) / maxf(0.01, half_width - body), 0.15, 1.0)
