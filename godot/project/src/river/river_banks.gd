extends RefCounted
## Build 1035 «широкая река»: the banks of the settlement river, like the Viking Rise reference.
##  * boulders along both waterlines (the city's mossy rocks), big ones on the steep far bank by the
##    plateau (site 10) and in the gorge mouth; reeds in the shallows, thickest on the low sandy far bank
##    of the upper reach. Placed on the waterline band only (the wall stands on dry ground further up,
##    so the dressing never meets it), never on the bridge or the forest trails;
##  * a timber landing stage at each raft landing of the city's crossing (the server's ferry legs: the
##    first walkable 2-m cell from the river centre on each bank, along a line of constant z, LANDING_Z):
##    on the high town bank a top platform where the march arrives, stairs down the bank and a jetty at
##    the water; on the low far beach a short plank ramp and a jetty. The raft docks at the jetty heads. A
##    rowboat is moored at the far jetty. The town stage is shown only while it is clear of the town wall
##    (walls_changed). No bridge crosses the wide reach: armies cross it by raft.
## Deterministic (seeded); a few MultiMesh batches (one per model part / material).

const TownGrade = preload("res://src/town_grade.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const SEED := 1035
const Z_FROM := -60.0
const Z_TO := 14.0
const DECK_Y := RiverShape.WATER_LEVEL + 0.85
## The z of the crossing to the far bank (the far bank's only dry ground left on the city map, the NE
## corner); qa_river_1035 checks the landings against the server's own raft legs.
const LANDING_Z := -54.0
const JETTY_LENGTH := [4.5, 3.5]     # town, far: metres of jetty over the water
const STAGE_WIDTH := 2.2
const WALL_GAP := 3.2       # m outside the wall line (curtain ≤ 1.7 m, towers ≤ 5 m square on the line)


static func build(stage: Node3D) -> Dictionary:
	var old := stage.get_node_or_null("RiverBanks")
	if old != null:
		old.free()
	var group := Node3D.new()
	group.name = "RiverBanks"
	stage.add_child(group)
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var rocks: Array = []
	var reeds: Array = []
	var stages := landing_stages()
	var z := Z_FROM
	while z < Z_TO:
		for side in [-1.0, 1.0]:
			var edge := RiverShape.wet_edge_fine(z, side)
			var far: bool = side > 0.0
			var beach := RiverShape.plain_weight(z) if far else 0.0
			var cliff := 0.0
			if far:
				# the plateau bank by site 10 and the gorge mouth: high and steep
				cliff = clampf((TownGrade.surface(edge + 4.0, z) - RiverShape.WATER_LEVEL - 2.0) / 3.0, 0.0, 1.0)
			if absf(z - LANDING_Z) < 4.5:
				continue   # the landing stages and the raft's way
			var roll := rng.randf()
			if roll < 0.26 + 0.3 * cliff - 0.12 * beach:
				var x: float = edge + side * rng.randf_range(-1.1, 0.5)
				var s := rng.randf_range(0.55, 1.25) * (1.0 + 1.3 * cliff * float(rng.randf() < 0.55))
				rocks.append(placed(x, z + rng.randf_range(-0.6, 0.6), s, rng.randf() * TAU, -0.25 * s))
				if cliff > 0.4 and rng.randf() < 0.6:
					var up: float = edge + side * rng.randf_range(1.2, 4.5)
					rocks.append(placed(up, z + rng.randf_range(-1.0, 1.0), rng.randf_range(1.4, 2.6), rng.randf() * TAU, -0.45))
			elif roll < 0.5 + 0.35 * beach:
				var count := rng.randi_range(2, 4) + int(beach * 3.0)
				for k in count:
					var x: float = edge - side * rng.randf_range(-0.3, 1.3 + beach * 1.5)
					var zz: float = z + rng.randf_range(-1.4, 1.4)
					var y := maxf(TownGrade.surface(x, zz), RiverShape.WATER_LEVEL - 0.35)
					reeds.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.75, 1.25)), Vector3(x, y, zz)))
		z += rng.randf_range(1.3, 3.0)
	var rock_model: String = stage.data.cityDetails.get("mossy_rocks", "")
	var reed_model: String = stage.data.cityDetails.get("tall_reeds", "")
	var layer := {"city": true, "far": true, "detail": true, "resource": false}
	if not rock_model.is_empty():
		stage.batch_model(group, rock_model, rocks, stage.scenery_material, layer)
	if not reed_model.is_empty():
		stage.batch_model(group, reed_model, reeds, stage.scenery_material, layer)
	var parts := build_stages(stage, group, stages)
	walls_changed(stage)
	return {"rocks": rocks.size(), "reeds": reeds.size(), "stages": stages.size(), "stage_parts": parts}


static func placed(x: float, z: float, s: float, yaw: float, sink: float) -> Transform3D:
	var y := TownGrade.surface(x, z) + sink
	return Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s * 0.85, s)), Vector3(x, y, z))


## The server's ferry landings at z: the first walkable 2-m grid cell from the river centre on each bank
## (navigation.mjs ferryLandings; no building stands near them). [town, far] Vector2, or [] when a bank has none.
static func landings(z := LANDING_Z) -> Array:
	var c := RiverShape.center(z)
	var out: Array = []
	for side in [-1.0, 1.0]:
		var found := Vector2.INF
		var x := ceilf(c / 2.0) * 2.0
		while x >= -56.0 and x <= 58.0:
			if signf(x - c) == side and absf(x) <= 56.0 and absf(z) <= 56.0 and RiverShape.plantable(x, z):
				found = Vector2(x, z)
				break
			if absf(x - c) > 15.0 + RiverShape.reach(z):
				break
			x += side * 2.0
		if found == Vector2.INF:
			return []
		out.append(found)
	return out


## One landing stage per landing: {name, land (Vector2: where the march arrives), dir (+1/-1 along x towards
## the water), top (ground y there), foot (x where the bank meets the deck height), head (x of the jetty end)}.
static func landing_stages() -> Array:
	var pair := landings()
	var out: Array = []
	for i in pair.size():
		var land: Vector2 = pair[i]
		var dir := 1.0 if i == 0 else -1.0
		var foot := land.x
		while TownGrade.surface(foot, land.y) > DECK_Y and absf(foot - land.x) < 20.0:
			foot += dir * 0.1
		out.append({"name": "RiverLanding" + ("Town" if i == 0 else "Far"), "land": land, "dir": dir,
			"top": TownGrade.surface(land.x, land.y), "foot": foot, "head": foot + dir * float(JETTY_LENGTH[i])})
	return out


## Footprint samples of a stage (x, z) for the wall test.
static func stage_points(st: Dictionary) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var land: Vector2 = st.land
	var x0: float = land.x - float(st.dir) * 1.2
	var x1: float = st.head
	var n := int(ceil(absf(x1 - x0) / 0.5))
	for k in n + 1:
		for dz in [-STAGE_WIDTH * 0.5, 0.0, STAGE_WIDTH * 0.5]:
			pts.append(Vector2(lerpf(x0, x1, float(k) / n), land.y + dz))
	return pts


## The wall was planned again (another hall level / buildings): the town stage shows only while every part
## of it is WALL_GAP outside the wall line (else it would stand in the curtain or a tower, or in the yard).
static func walls_changed(stage: Node3D) -> void:
	var group := stage.get_node_or_null("RiverBanks")
	if group == null:
		return
	var node := group.get_node_or_null("RiverLandingTown") as Node3D
	if node == null:
		return
	var walls = stage.walls
	var clear := true
	if walls.visible and not walls.radii.is_empty():
		# every part of the stage outside the wall line, clear of its curtain and towers (a gate road
		# leading to it is welcome: that is how the march reaches it)
		for q: Vector2 in node.get_meta("points", PackedVector2Array()):
			if q.distance_to(walls.center) - walls.radius_at(q.x, q.y) < WALL_GAP:
				clear = false
				break
	node.visible = clear


static func build_stages(stage: Node3D, group: Node3D, stages: Array) -> int:
	var walls = stage.walls
	var surfaces: Dictionary = walls.surfaces()
	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.5
	post_mesh.bottom_radius = 0.5
	post_mesh.height = 1.0
	post_mesh.radial_segments = 7
	post_mesh.rings = 1
	var count := 0
	for st: Dictionary in stages:
		var boards: Array = []
		var posts: Array = []
		var beams: Array = []
		var land: Vector2 = st.land
		var dir: float = st.dir
		var z0 := land.y
		var top: float = st.top
		var foot: float = st.foot
		var head: float = st.head
		var along := Basis()   # boxes: x along the stage, z across
		# the top platform where the march arrives (high bank) / the start of the ramp (low bank)
		var plat0 := land.x - dir * 1.2
		var plat1 := land.x + dir * 0.6
		var high := top - DECK_Y > 1.1
		if high:
			_planks(boards, plat0, plat1, top + 0.08, z0)
			for corner in [Vector2(plat0, -1.0), Vector2(plat1, -1.0), Vector2(plat0, 1.0), Vector2(plat1, 1.0)]:
				_post(posts, Vector2(float(corner.x), z0 + float(corner.y) * (STAGE_WIDTH * 0.5 - 0.1)), top + 0.05, TownGrade.surface(float(corner.x), z0 + float(corner.y)) - 0.3)
		# stairs (high bank) or a plank ramp (low bank) from the platform down to the deck at the bank foot
		var x0 := plat1 if high else land.x
		var y0 := top + 0.08
		var rise := y0 - DECK_Y
		var steps := maxi(2, int(ceil(rise / (0.24 if high else 0.12))))
		for k in steps + 1:
			var t := float(k) / steps
			var x := lerpf(x0, foot, t)
			var y := lerpf(y0, DECK_Y, t)
			boards.append(Transform3D(along.scaled_local(Vector3(0.34 if high else 0.31, 0.07, STAGE_WIDTH - 0.3)), Vector3(x, y, z0)))
		for side in [-1.0, 1.0]:
			var a := Vector3(x0, y0 - 0.12, z0 + side * (STAGE_WIDTH * 0.5 - 0.15))
			var b := Vector3(foot, DECK_Y - 0.12, z0 + side * (STAGE_WIDTH * 0.5 - 0.15))
			beams.append(_beam(a, b, 0.14, 0.28))
			if high:
				# a hand rail on posts
				beams.append(_beam(a + Vector3.UP * 0.95, b + Vector3.UP * 0.95, 0.08, 0.08))
				var n := int(ceil(absf(foot - x0) / 1.4))
				for k in n + 1:
					var q := a.lerp(b, float(k) / n)
					_post(posts, Vector2(q.x, q.z), q.y + 1.0, TownGrade.surface(q.x, q.z) - 0.3, 0.09)
		# the jetty over the water: boards across, two stringers, pairs of piles every 1.6 m, a cross beam
		_planks(boards, foot, head, DECK_Y, z0)
		for side in [-1.0, 1.0]:
			beams.append(_beam(Vector3(foot, DECK_Y - 0.16, z0 + side * 0.85), Vector3(head, DECK_Y - 0.16, z0 + side * 0.85), 0.2, 0.22))
		var at := 0.0
		var span := absf(head - foot)
		while at <= span + 0.01:
			var x := foot + dir * at
			for side in [-1.0, 1.0]:
				var tip := at >= span - 0.05
				_post(posts, Vector2(x, z0 + side * 1.05), DECK_Y + (0.55 if tip else 0.08), minf(TownGrade.surface(x, z0), RiverShape.WATER_LEVEL) - 0.4, 0.12)
			beams.append(Transform3D(along.scaled_local(Vector3(0.18, 0.16, STAGE_WIDTH + 0.3)), Vector3(x, DECK_Y - 0.3, z0)))
			at += 1.6
		var node := Node3D.new()
		node.name = String(st.name)
		node.set_meta("points", stage_points(st))
		group.add_child(node)
		walls.batch(node, "Boards", BoxMesh.new(), surfaces.get("planks"), boards)
		walls.batch(node, "Posts", post_mesh, surfaces.get("logs"), posts)
		walls.batch(node, "Beams", BoxMesh.new(), surfaces.get("dark"), beams)
		count += boards.size() + posts.size() + beams.size()
		if String(st.name).ends_with("Far"):
			var boat := build_boat(st, surfaces)
			if boat != null:
				node.add_child(boat)
	return count


## Deck boards across a stage from x0 to x1 at height y.
static func _planks(boards: Array, x0: float, x1: float, y: float, z0: float) -> void:
	var n := maxi(1, int(ceil(absf(x1 - x0) / 0.31)))
	for k in n:
		var x := lerpf(x0, x1, (k + 0.5) / n)
		var w := STAGE_WIDTH + (0.12 if k % 3 == 0 else 0.0) - (0.08 if k % 5 == 2 else 0.0)
		boards.append(Transform3D(Basis().scaled_local(Vector3(0.28, 0.08, w)), Vector3(x, y + 0.015 * sin(k * 1.7), z0)))


static func _post(posts: Array, at: Vector2, top: float, bottom: float, radius := 0.11) -> void:
	if top - bottom < 0.05:
		return
	posts.append(Transform3D(Basis().scaled(Vector3(radius * 2.0, top - bottom, radius * 2.0)), Vector3(at.x, (top + bottom) * 0.5, at.y)))


## A box from a to b (its long side along a-b), `width` across, `height` tall.
static func _beam(a: Vector3, b: Vector3, width: float, height: float) -> Transform3D:
	var d := b - a
	var basis := Basis.looking_at(d.normalized(), Vector3.UP)
	return Transform3D(basis.scaled_local(Vector3(width, height, d.length())), (a + b) * 0.5)


## A rowboat moored alongside a jetty: a lofted clinker-style hull with a pointed bow and stern and a raised
## sheer (dark oak), a gunwale rail, floorboards and two thwarts (light timber). Two surfaces, one node.
static func build_boat(st: Dictionary, surfaces: Dictionary) -> MeshInstance3D:
	if st.is_empty():
		return null
	# alongside the jetty, on its downstream (water) side
	var dir := Vector2(float(st.dir), 0.0)
	var land: Vector2 = st.land
	var at := Vector2(lerpf(float(st.foot), float(st.head), 0.65), land.y + 2.6)
	const SECTIONS := 16
	const RING := 9
	var length := 4.6
	var beam := 0.78
	var depth := 0.66
	var half_at := func(t: float) -> float: return beam * pow(maxf(0.0, 1.0 - t * t), 0.8)
	var sheer_at := func(t: float) -> float: return 0.22 * t * t * t * t + 0.06 * t * t
	var rings: Array = []
	for i in SECTIONS + 1:
		var t := -1.0 + 2.0 * i / SECTIONS
		var half: float = half_at.call(t)
		var keel := -depth * (1.0 - pow(absf(t), 2.5) * 0.6)
		var sheer: float = sheer_at.call(t)
		var ring := PackedVector3Array()
		for j in RING:
			var a := PI * j / (RING - 1)   # 0 = port gunwale, PI = starboard gunwale
			ring.append(Vector3(-cos(a) * half, sheer + (keel - sheer) * sin(a), t * length * 0.5))
		rings.append(ring)
	var hull := SurfaceTool.new()
	hull.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in SECTIONS:
		for j in RING - 1:
			var p0: Vector3 = rings[i][j]
			var p1: Vector3 = rings[i][j + 1]
			var p2: Vector3 = rings[i + 1][j]
			var p3: Vector3 = rings[i + 1][j + 1]
			for v in [p0, p2, p1, p1, p2, p3]:
				hull.add_vertex(v)
	hull.generate_normals()
	var fit := SurfaceTool.new()
	fit.begin(Mesh.PRIMITIVE_TRIANGLES)
	var box := BoxMesh.new()
	# gunwale rail along both sides
	for side in [-1.0, 1.0]:
		for i in SECTIONS:
			var ta := -1.0 + 2.0 * i / SECTIONS
			var tb := -1.0 + 2.0 * (i + 1) / SECTIONS
			var a := Vector3(side * float(half_at.call(ta)), float(sheer_at.call(ta)) + 0.03, ta * length * 0.5)
			var b := Vector3(side * float(half_at.call(tb)), float(sheer_at.call(tb)) + 0.03, tb * length * 0.5)
			var d := b - a
			var basis := Basis.looking_at(d.normalized(), Vector3.UP)
			fit.append_from(box, 0, Transform3D(basis.scaled_local(Vector3(0.09, 0.07, d.length() + 0.02)), (a + b) * 0.5))
	# floorboards (above the waterline: the hull below it is under the opaque water) and two thwarts
	for i in 10:
		var t := -0.7 + 1.4 * (i + 0.5) / 10.0
		var w: float = float(half_at.call(t)) * 1.5
		fit.append_from(box, 0, Transform3D(Basis().scaled(Vector3(w, 0.04, length * 0.14 - 0.03)), Vector3(0.0, -0.32, t * length * 0.5)))
	for zt in [-0.55, 0.6]:
		var w: float = float(half_at.call(zt / (length * 0.5))) * 2.0
		fit.append_from(box, 0, Transform3D(Basis().scaled(Vector3(w, 0.06, 0.24)), Vector3(0.0, -0.02, zt)))
	fit.generate_normals()
	var mesh := hull.commit()
	fit.commit(mesh)
	var dark: Material = surfaces.get("dark")
	if dark is BaseMaterial3D:
		dark = (dark as BaseMaterial3D).duplicate()
		(dark as BaseMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, dark)
	mesh.surface_set_material(1, surfaces.get("timber"))
	var node := MeshInstance3D.new()
	node.name = "RiverBoat"
	node.mesh = mesh
	node.transform = Transform3D(Basis(Vector3.UP, atan2(dir.x, dir.y) + 0.06), Vector3(at.x, RiverShape.WATER_LEVEL + 0.4, at.y))
	return node
