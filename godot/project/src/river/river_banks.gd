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

const MapProfile = preload("res://src/map_profile.gd")
const TownGrade = preload("res://src/town_grade.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const RiverWater = preload("res://src/river/river_water.gd")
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
					var crown := placed(up, z + rng.randf_range(-1.0, 1.0), rng.randf_range(1.4, 2.6), rng.randf() * TAU, -0.45)
					# ForestWater owns the high eastern ledge above the ferry and
					# filters its rocks by explored cells. A second city boulder
					# here would cover the spillway and pierce the fog. Keep the
					# seeded sequence for all the other stones and reeds intact.
					if crown.origin.z > LANDING_Z:
						rocks.append(crown)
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
		_shoals(rocks)
		var river := stage.get_node_or_null(RiverWater.NODE_NAME)
		# On the current map the river owns the granite and the foam.
		# Retain the original city GLB on the narrow legacy channel.
		if river == null or MapProfile.legacy:
			stage.batch_model(group, rock_model, rocks, stage.scenery_material, layer)
		if river != null:
			river.set_meta("bank_rocks", rocks)
			RiverWater.set_rocks(river, rocks)
	if not reed_model.is_empty():
		stage.batch_model(group, reed_model, reeds, stage.scenery_material, layer)
	var parts := build_stages(stage, group, stages)
	walls_changed(stage)
	return {"rocks": rocks.size(), "reeds": reeds.size(), "stages": stages.size(), "stage_parts": parts}


## Low groups of partially submerged stones break up the longer straight banks.
## Keep the ferry, the bridge and the full deck approaches clear. These are visual
## instances in the existing batch, always on the wet side of the surveyed shore.
static func _shoals(rocks: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7462
	for group in [[-83.0, -1.0], [-74.0, 1.0], [-65.0, -1.0], [-40.0, 1.0],
			[-30.0, -1.0], [-22.0, 1.0], [-18.0, -1.0], [-10.0, -1.0],
			[-6.0, 1.0], [0.0, -1.0], [12.5, 1.0], [48.0, -1.0]]:
		var side: float = group[1]
		var size := rng.randf_range(1.1, 1.8)
		for i in rng.randi_range(2, 3):
			var z := float(group[0]) + size * (0.0 if i == 0 else (1.25 if i == 1 else -1.15))
			var s := size * (1.0 if i == 0 else rng.randf_range(0.42, 0.77))
			var x := RiverShape.wet_edge_fine(z, side) - side * s * rng.randf_range(0.1, 0.47)
			rocks.append(placed(x, z, s, rng.randf() * TAU, -0.18 * s))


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


## Three joint patterns share one atlas and material. Each river section has
## one draw per pattern. The wet base, fracture and moss are vertex colours.
static var _granite := {}
static var _granite_material: StandardMaterial3D


static func granite_material() -> StandardMaterial3D:
	if _granite_material != null:
		return _granite_material
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.albedo_color = Color(0.796, 0.779, 0.748)
	material.metallic_specular = 0.13
	const STRATA := "res://assets/city/surfaces/settlement/gneiss"
	if ResourceLoader.exists(STRATA + "-albedo.png"):
		material.albedo_texture = load(STRATA + "-albedo.png")
		material.normal_enabled = true
		material.normal_texture = load(STRATA + "-normal.png")
		material.normal_scale = 0.97
		# The same mesh represents both flat shoals and the high walls of
		# the gorge. Project the seams at a fixed scale in world metres.
		if RenderingServer.get_current_rendering_method() == "forward_plus":
			material.uv1_triplanar = true
			material.uv1_world_triplanar = true
			material.uv1_scale = Vector3.ONE / 4.75
			material.uv1_triplanar_sharpness = 3.4
		material.roughness_texture = load(STRATA + "-orm.png")
		material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		material.ao_enabled = true
		material.ao_texture = material.roughness_texture
		material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_granite_material = material
	return material


static func granite_mesh(pattern: int) -> ArrayMesh:
	if _granite.has(pattern):
		return _granite[pattern]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 16507 + pattern * 915
	# A tilted mineral seam cuts into only one side of each block. The
	# blunt shoulders support a broad, broken cap, with a dark wet foot.
	const SIDES := 8
	const RINGS := 6
	var radii := [0.85, 1.0, 0.94, 0.96, 0.89, 0.66 - 0.09 * pattern]
	var split := 0.39 + pattern * 0.10
	var heights := [0.0, 0.21, split, split + 0.064, 0.77, 0.95]
	var points := PackedVector3Array()
	var hues := PackedColorArray()
	for i in SIDES:
		var a := TAU * (i + rng.randf_range(-0.19, 0.19)) / SIDES
		var radial := Vector3(cos(a), 0, sin(a))
		var width := rng.randf_range(0.82, 1.0)
		var cleft := smoothstep(-0.3, 0.95, sin(a + pattern * 1.71))
		var moss := smoothstep(-0.34, 0.75, cos(a * 1.8 + pattern) + rng.randf_range(-0.42, 0.36))
		var tilt := radial.x * (0.05 - 0.06 * pattern) + radial.z * 0.063
		for j in RINGS:
			var y: float = heights[j]
			var r := width * float(radii[j]) * rng.randf_range(0.94, 1.02)
			if j == 2:
				r *= 1.0 - 0.16 * cleft
			if i == pattern + 1 and j > 3:
				r *= 0.62
			var p := radial * r + Vector3(0.09, 0.0, -0.09) * y
			p.y = y + tilt * smoothstep(0.0, 0.37, y) + rng.randf_range(-0.025, 0.025)
			points.append(p)
			var c := Color(0.17, 0.21, 0.23).lerp(Color(0.91, 0.88, 0.81), smoothstep(0.04, 0.90, y))
			if j == 2:
				c = c.lerp(Color(0.17, 0.16, 0.135), cleft)
			var cover := moss * smoothstep(0.58, 0.91, y) * (0.92 - 0.17 * pattern)
			hues.append(c.lerp(Color(0.30, 0.39, 0.108), cover))
	points.append(Vector3(0.08, 0.99, -0.07))
	hues.append(Color(0.47, 0.55, 0.20) if pattern == 0 else Color(0.79, 0.78, 0.71))
	for i in SIDES:
		var a := i * RINGS
		var b := ((i + 1) % SIDES) * RINGS
		for j in RINGS:
			var cap := j == RINGS - 1
			var face := [a + j, b + j, points.size() - 1] if cap else [a + j, b + j, b + j + 1, a + j + 1]
			var p := points[face[0]]
			var normal := (points[face[2]] - p).cross(points[face[1]] - p).normalized()
			st.set_normal(normal)
			for k in ([0, 1, 2] if cap else [0, 1, 2, 0, 2, 3]):
				var q := points[face[k]]
				var uv := Vector2(q.x, q.z) if normal.y > 0.67 else Vector2(q.dot(normal.cross(Vector3.UP)), q.y)
				st.set_color(hues[face[k]])
				st.set_uv(uv * 0.81 + Vector2(0.07 * i, 0.0))
				st.add_vertex(q)
	st.index()
	st.generate_tangents()
	var mesh := st.commit()
	mesh.surface_set_material(0, granite_material())
	_granite[pattern] = mesh
	return mesh


## A rock is only decoration. Keep a margin to the paths, ferry, bridge,
## glades and arena and sink each base below the final terrain triangles.
static func _rock(atlas: RefCounted, height_fn: Callable, transforms: Array, p: Vector2, radii: Vector2, top: float, yaw: float, landing_end := INF) -> void:
	var radius := maxf(radii.x, radii.y) * 1.16
	# Usually the whole east-west strip is clear. On the outside bend
	# past the ramp, test the distance to the end of the actual stage.
	var offset := Vector2(maxf(0.0, p.x - landing_end), p.y - LANDING_Z)
	if offset.length() < radius + 4.3:
		return
	if atlas.bridge_deck_rect().grow(radius + 0.9).has_point(p):
		return
	if float(atlas.nearest_route(p.x, p.y).get("distance", INF)) < radius + 1.85:
		return
	for site in atlas.sites:
		if p.distance_to(Vector2(site.center.x, site.center.z)) < site.radius + radius:
			return
	if p.distance_to(Vector2(atlas.arena_center.x, atlas.arena_center.z)) < atlas.ARENA_RADIUS + radius:
		return
	var ground: float = height_fn.call(p.x, p.y)
	if top < ground + 0.21:
		return
	var base := ground - maxf(0.33, radius * 0.51)
	if ground < RiverShape.WATER_LEVEL + 1.5 or RiverShape.distance(p.x, p.y) < radius * 1.8 + 0.85:
		base = minf(base, RiverShape.WATER_LEVEL - 0.62)
	var basis := Basis(Vector3.UP, yaw).scaled_local(Vector3(radii.x, top - base, radii.y))
	transforms.append(Transform3D(basis, Vector3(p.x, base, p.y)))


## Keep colour tied to the original stone as the fog compacts the batch.
static func place_rock(mm: MultiMesh, slot: int, stone: Transform3D) -> void:
	var phase := stone.origin.x * 7.29 + stone.origin.z * 0.83
	var shade := 0.81 + 0.18 * sin(phase)
	var warmth := 0.08 * cos(phase * 1.79)
	mm.set_instance_transform(slot, stone)
	mm.set_instance_color(slot, Color(shade, shade * (1.0 - warmth * 0.37), shade * (1.0 - warmth)))


static func rock_batch(transforms: Array, index: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.mesh = granite_mesh(index % 3)
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = transforms.size()
	for i in transforms.size():
		place_rock(mm, i, transforms[i])
	var node := MultiMeshInstance3D.new()
	node.name = "BankGranite%d" % index
	node.multimesh = mm
	return node


## In the widened reach the ground drops into the floodplain immediately
## above the far jetty. Broad boulders would overhang the dock. Break the
## steep, dry face into shallow granite ribs following the actual triangles.
static func ferry_cut(atlas: RefCounted, height_fn: Callable) -> MeshInstance3D:
	if RiverShape.reach(LANDING_Z) <= 0.0:
		return null
	var rng := RandomNumberGenerator.new()
	rng.seed = 30317
	var columns := [21.8, 22.8, 23.3, 24.6, 25.3, 26.6, 27.6, 28.3, 29.4, 30.9, 31.6, 32.8, 34.2, 35.5]
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	var safe := PackedByteArray()
	const ROWS := 9
	for i in columns.size():
		var x: float = columns[i]
		var near_z := LANDING_Z - STAGE_WIDTH * 0.5 - 0.88
		while near_z > -59.0 and height_fn.call(x, near_z) < RiverShape.WATER_LEVEL + 0.58:
			near_z -= 0.2
		var shift := rng.randf_range(0.0, 0.33)
		for j in ROWS:
			var u := float(j) / (ROWS - 1)
			var z := lerpf(near_z, -59.9, u) + rng.randf_range(-0.07, 0.07)
			var xx := x + u * 0.46 + rng.randf_range(-0.12, 0.12)
			var y: float = height_fn.call(xx, z)
			var rise: float = height_fn.call(xx, z - 0.34) - height_fn.call(xx, z + 0.34)
			var rim := i == 0 or i == columns.size()-1 or j == 0 or j == ROWS-1
			var offset := (0.26 + shift + rng.randf_range(-0.11, 0.19)) * smoothstep(0.45, 1.06, rise)
			if rim or rise < 0.45:
				offset = -0.23
			var dry := y > RiverShape.WATER_LEVEL + 0.28
			var clear := float(atlas.nearest_route(xx, z).get("distance", INF)) > 3.4
			safe.append(int(dry and clear))
			points.append(Vector3(xx, y + offset, z))
			var tint := Color(0.33, 0.34, 0.33).lerp(Color(0.79, 0.75, 0.69), u + shift)
			colors.append(tint.lerp(Color(0.31, 0.38, 0.14), smoothstep(0.47, 0.89, u) * rng.randf()))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := 0
	for i in columns.size() - 1:
		for j in ROWS - 1:
			var k := i * ROWS + j
			for tri in [[k, k + 1, k + ROWS], [k + ROWS, k + 1, k + ROWS + 1]]:
				if not safe[tri[0]] or not safe[tri[1]] or not safe[tri[2]]:
					continue
				var a := points[tri[0]]
				var n := (points[tri[2]] - a).cross(points[tri[1]] - a).normalized()
				st.set_normal(n)
				for v in tri:
					var p := points[v]
					st.set_color(colors[v])
					st.set_uv(Vector2(p.x, p.y - p.z * 0.25) * 0.24)
					st.add_vertex(p)
				faces += 1
	if faces == 0:
		return null
	st.index()
	st.generate_tangents()
	var mesh := st.commit()
	mesh.surface_set_material(0, granite_material())
	var node := MeshInstance3D.new()
	node.name = "GraniteAboveLanding"
	node.mesh = mesh
	return node


## The flooded shelf below the bridge reaches farther than the river spline.
## Follow the actual carved ground there so boulders don't run across the lake.
static func _bank_x(z: float, side: float, height_fn: Callable) -> float:
	var x := RiverShape.wet_edge_fine(z, side)
	if z > 22.0 and z < 49.0:
		for i in 46:
			if height_fn.call(x, z) >= RiverShape.WATER_LEVEL - 0.08:
				break
			x += side * 0.5
	return x


static func _group(atlas: RefCounted, height_fn: Callable, stones: Array, rng: RandomNumberGenerator, z: float, side: float) -> float:
	const W := RiverShape.WATER_LEVEL
	var edge := Vector2(_bank_x(z, side, height_fn), z)
	var dx := _bank_x(z + 0.9, side, height_fn) - _bank_x(z - 0.9, side, height_fn)
	var along := Vector2(dx, 1.8).normalized()
	var out := Vector2(along.y, -along.x) * side
	var yaw := atan2(along.x, along.y) + rng.randf_range(-0.43, 0.43)
	var shelf: float = height_fn.call(edge.x + side * 4.4, z) - W
	var high := smoothstep(2.6, 6.0, shelf)
	var town := side < 0.0 and z > -57.0 and z < 17.0
	var broad := smoothstep(5.0, 13.0, RiverShape.half_width(z))
	var size := rng.randf_range(1.05, 2.68) + high * 0.82
	var cluster := rng.randf() > 0.32
	if town:
		size = rng.randf_range(1.14, 2.46)
		high = 0.0
	var reach := size * rng.randf_range(0.93, 1.51)
	var setback := size * rng.randf_range(0.49, 0.95) * high
	if town or (cluster and high < 0.35):
		setback -= broad * rng.randf_range(0.20, 1.31)
	var front := edge + out * setback
	var top := lerpf(size * rng.randf_range(0.55, 1.41), shelf * rng.randf_range(0.67, 1.11), high)
	_rock(atlas, height_fn, stones, front, Vector2(size, reach), W + top, yaw)
	# The vein rises behind some crowns, with a lower broken shoulder in front.
	if high > 0.3 and cluster:
		var rear := edge + out * (size * 0.61 + 1.05) + along * reach * 0.66
		var rear_top := W + shelf + rng.randf_range(0.21, 2.29)
		_rock(atlas, height_fn, stones, rear, Vector2(size * 0.77, reach * 0.83), rear_top, yaw - 0.52)
	var toe := edge - out * rng.randf_range(0.05, 0.49 + broad * 1.73)
	var pieces := rng.randi_range(2, 4) if cluster else rng.randi_range(0, 1)
	for i in pieces:
		var r := size * rng.randf_range(0.39, 0.82) / (1.0 + 0.31 * i)
		if high > 0.35:
			r = minf(r, 1.61 + 0.66 * broad)
		var q := toe + along * reach * rng.randf_range(-1.12, 1.11) - out * i * (0.15 + 0.59 * broad)
		var peak := W + r * rng.randf_range(0.41, 1.22)
		_rock(atlas, height_fn, stones, q, Vector2(r, r * rng.randf_range(0.62, 1.35)), peak, yaw + rng.randf_range(-1.5, 1.5))
	var gap := rng.randf_range(0.0, 2.25) if high < 0.3 and not town else 0.0
	return clampf((reach * rng.randf_range(1.14, 2.35) + gap) * along.y, 1.42, 7.25)


## Broken steps on the far lip below the cascade. Keep the outlet and its
## plunge line open. The main channel widens very quickly after this bend.
static func _cascade_ledge(atlas: RefCounted, height_fn: Callable, stones: Array) -> void:
	# x, z, half-width, half-depth, crown above water, yaw
	for part in [
			[15.3, -63.7, 1.73, 1.22, 3.85, 1.28],
			[16.3, -64.2, 1.38, 1.84, 6.91, 0.78],
			[18.9, -60.1, 0.89, 1.23, 1.51, 1.2],
			[20.3, -60.4, 1.46, 1.63, 5.15, 0.62],
			[21.8, -60.9, 1.87, 1.89, 7.88, 0.28],
			[22.5, -59.8, 1.02, 1.22, 6.79, 1.89],
			[20.4, -59.3, 0.81, 0.75, 2.85, 1.87],
			[19.4, -59.5, 0.69, 0.89, 0.69, 0.73],
			[23.9, -60.2, 1.41, 1.23, 8.69, -0.49],
	]:
		_rock(atlas, height_fn, stones, Vector2(part[0], part[1]), Vector2(part[2], part[3]), RiverShape.WATER_LEVEL + part[4], part[5])


## Two exposed cuts alongside the rapids. Back the old bank with granite
## on steep or drowned ground, away from both the walking grid and landing.
## The lists do not draw from the layout RNG or introduce new materials.
static func _far_bend(atlas: RefCounted, height_fn: Callable, variants: Array, upper: bool) -> void:
	if RiverShape.reach(-28.0) < 20.0:
		return
	var landing_end := INF
	var blocks := []
	if upper:
		# Narrow channel behind the crown. Retain a view of the falling lip.
		blocks = [
			[5.13, -73.60, 1.56, 1.31, 6.13, 0.59], [5.82, -72.11, 1.32, 1.48, 4.17, 1.55],
			[7.77, -72.12, 1.76, 1.63, 7.26, 1.16], [8.65, -70.72, 1.31, 1.68, 5.34, 0.70],
			[7.96, -69.86, 0.97, 1.14, 3.12, 1.78], [10.45, -69.05, 1.42, 1.57, 5.92, 0.23],
			[10.75, -68.27, 1.34, 1.40, 3.99, 0.93], [10.17, -67.83, 0.79, 0.96, 1.36, 0.67]]
	else:
		var crossing := landings()
		if crossing.size() != 2:
			return
		landing_end = crossing[1].x + 1.2
		# Keep gaps between the buttresses for the sand and water reeds.
		blocks = [
			[42.94, -51.40, 1.37, 1.17, 2.23, 0.23], [44.14, -51.08, 1.50, 1.44, 3.19, 0.84],
			[43.68, -50.58, 0.83, 0.95, 0.92, 2.34], [45.42, -50.94, 0.84, 1.18, 2.32, 1.02],
			[46.66, -50.66, 1.11, 0.98, 2.38, 0.76], [47.18, -49.88, 0.84, 0.61, 0.76, 0.54],
			[48.55, -50.29, 1.91, 1.54, 3.74, 0.50], [50.63, -49.73, 1.66, 1.40, 2.73, 0.18],
			[49.98, -49.49, 0.93, 0.79, 1.11, 0.62], [52.28, -49.03, 1.17, 0.95, 1.57, 1.30],
			[53.72, -48.61, 1.77, 1.41, 3.64, 0.40], [55.34, -48.19, 1.88, 1.17, 2.32, 0.17],
			[56.39, -47.83, 1.17, 0.94, 1.61, 1.78]]
	for i in blocks.size():
		var b: Array = blocks[i]
		var q := Vector2(b[0], b[1])
		if RiverShape.plantable(q.x, q.y):
			continue
		_rock(atlas, height_fn, variants[i % 3], q, Vector2(b[2], b[3]),
			RiverShape.WATER_LEVEL + float(b[4]), b[5], landing_end)


## A broken, mostly submerged riffle at the end of the wide pool.
## The passage in the middle is clear. Stay in deep water and share the
## existing rock batches, so this adds no new draws or navigation solids.
static func _riffle(atlas: RefCounted, height_fn: Callable, variants: Array) -> void:
	const Z := -28.0
	if RiverShape.reach(Z) < 20.0:
		return
	var mid := Vector2(RiverShape.center(Z), Z)
	var flow := Vector2(RiverShape.center(Z + 2.0) - RiverShape.center(Z - 2.0), 4.0).normalized()
	var across := Vector2(flow.y, -flow.x)
	# Across, downstream, two radii, crown relative to still water.
	var blocks := [
		[-8.80, -1.40, 1.39, 0.97, 0.55], [-7.13, -0.94, 1.06, 0.79, 0.24],
		[-6.81, 0.82, 0.72, 0.71, 0.14], [-5.42, -0.32, 0.93, 0.63, 0.43],
		[-4.32, 0.36, 0.85, 0.41, 0.03], [-3.12, 0.57, 0.71, 0.59, -0.10],
		[1.75, 1.10, 0.73, 0.46, -0.10], [2.94, 0.32, 1.27, 0.72, 0.12],
		[4.20, 0.19, 0.86, 0.66, 0.24], [5.19, -0.78, 0.88, 0.63, -0.05],
		[6.11, -1.41, 1.12, 0.78, 0.13], [7.68, -1.14, 1.49, 0.95, 0.54],
		[8.96, -2.21, 0.85, 0.78, 0.20], [9.73, -2.10, 0.95, 0.64, 0.39]]
	for i in blocks.size():
		var b: Array = blocks[i]
		var point := mid + across * float(b[0]) + flow * float(b[1])
		if RiverShape.distance(point.x, point.y) > -2.2:
			continue
		_rock(atlas, height_fn, variants[i % 3], point, Vector2(b[2], b[3]),
			RiverShape.WATER_LEVEL + float(b[4]), 0.83 + 0.46 * sin(float(i) * 1.72))


## Water has washed out the grass along the two approach ramps.
## Broken shoulders follow the actual low-water marks, including the
## inlet downstream of the western trestle. The deck and the towpaths
## stay clear. Reuse the cliff meshes, fog batches and wake pass.
static func _bridge_scree(atlas: RefCounted, height_fn: Callable, variants: Array) -> void:
	var center: Vector2 = atlas.bridge_deck_rect().get_center()
	# Along and across the deck, plan radii, exposed height above water, yaw.
	var blocks := [
		[-5.48, 3.78, 0.45, 0.51, 0.49, 0.83],
		[-6.96, 4.36, 1.11, 0.86, 1.43, -0.17],
		[-7.47, 5.22, 0.73, 0.43, 0.32, -0.33],
		[-8.39, 4.02, 0.75, 0.69, 1.72, 0.67],
		[-9.82, 4.70, 1.35, 1.24, 1.30, 0.39],
		[-10.77, 5.43, 0.82, 0.51, 0.58, -1.12],
		[-11.63, 4.31, 0.96, 0.73, 1.88, 0.34],
		[-12.28, 5.84, 0.72, 0.92, 1.32, 0.76],
		[9.81, 3.66, 0.54, 0.47, 0.39, -0.46],
		[10.82, 3.93, 0.84, 0.66, 0.91, -0.51],
		[12.17, 4.51, 1.31, 0.83, 1.70, -0.43],
		[13.77, 4.03, 0.86, 0.57, 2.15, -0.23],
		[14.27, 5.34, 1.27, 0.97, 1.29, 1.07],
		[15.97, 5.69, 0.92, 0.86, 0.96, -0.18],
		[13.00, 5.82, 0.69, 0.41, 0.34, -0.61],
		[-10.28, -4.53, 1.08, 0.77, 0.82, 0.43],
		[-11.29, -4.17, 0.97, 0.72, 1.98, -0.32],
		[-11.92, -5.74, 0.74, 0.81, 1.18, 0.19]]
	for i in blocks.size():
		var piece: Array = blocks[i]
		var xz := center + Vector2(piece[0], piece[1])
		_rock(atlas, height_fn, variants[i % 3], xz, Vector2(piece[2], piece[3]),
				RiverShape.WATER_LEVEL + float(piece[4]), piece[5])


static func cliff_layout(atlas: RefCounted, height_fn: Callable) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 51358
	var reaches := []
	var start := -160.0
	for end: float in [-66.0, 18.0, 108.0]:
		var stones := []
		if start == -66.0:
			_cascade_ledge(atlas, height_fn, stones)
		for side: float in [-1.0, 1.0]:
			var z := start + rng.randf_range(0.0, 2.4)
			while z < end:
				if side > 0.0 and z >= -66.0 and z < -58.0:
					z = -58.0
				if absf(z - LANDING_Z) < 4.3:
					z = LANDING_Z + 4.7
				z += _group(atlas, height_fn, stones, rng, z, side)
		var variants := [[], [], []]
		for stone in stones:
			variants[rng.randi_range(0, 2)].append(stone)
		if start < 0.0:
			_far_bend(atlas, height_fn, variants, start < -66.0)
		if start == -66.0:
			_riffle(atlas, height_fn, variants)
		if start == 18.0:
			_bridge_scree(atlas, height_fn, variants)
		reaches.append_array(variants)
		start = end
	return reaches


## Called after the height grid is final. The worker reads only the
## immutable route grid and terrain, and writes to its private result.
static func prepare_cliffs(atlas: RefCounted, height_fn: Callable, town_rocks: Array, result: Dictionary) -> void:
	var reaches := cliff_layout(atlas, height_fn)
	var wet := town_rocks.duplicate()
	for stones in reaches:
		for stone: Transform3D in stones:
			var p := stone.origin
			if p.y < RiverShape.WATER_LEVEL and p.z > -96.0 and p.z < 64.0:
				if RiverShape.distance(p.x, p.z) < 0.83 + stone.basis.x.length():
					wet.append(stone)
	# Large flat undersides of the city GLB project through the carved
	# banks. Keep every original XZ and wake. Draw their crowns as smaller
	# granite meshes in the existing fog-aware batches for each reach.
	if not MapProfile.legacy:
		for i in town_rocks.size():
			var stone: Transform3D = town_rocks[i]
			var p := stone.origin
			var ground: float = height_fn.call(p.x, p.z)
			var crown := p.y + stone.basis.y.length() * 1.243
			stone.origin.y = minf(p.y, minf(ground - 0.55, RiverShape.WATER_LEVEL - 0.62))
			stone.basis.y = Vector3.UP * (crown - stone.origin.y)
			var first := 0 if p.z < -66.0 else (3 if p.z < 18.0 else 6)
			reaches[first + i % 3].append(stone)
	result.reaches = reaches
	result.rocks = wet
	result.wake = RiverWater.wake_image(wet)


## Tapered, bending rushes. The whole shore is one instanced draw.
static func rushes(points: Array) -> MultiMeshInstance3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = 21108
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 21:
		var axis := Vector3.RIGHT.rotated(Vector3.UP, i * 2.4)
		var base := axis * rng.randf_range(0.0, 0.49)
		var h := rng.randf_range(0.62, 1.39)
		var side := axis.cross(Vector3.UP) * rng.randf_range(0.03, 0.073)
		var elbow := base + Vector3.UP * h * 0.62 + axis * 0.08
		var tip := base + Vector3.UP * h + axis * rng.randf_range(0.16, 0.50)
		var leaf := [base - side, base + side, elbow - side * 0.78, elbow + side * 0.78, tip]
		var tint := Color(0.10, 0.15, 0.034).lerp(Color(0.37, 0.34, 0.09), rng.randf())
		for j in [0, 1, 2, 2, 1, 3, 2, 3, 4]:
			st.set_normal((Vector3.UP + axis * 0.38).normalized())
			st.set_color(tint * (0.37 if j < 2 else (1.32 if j == 4 else 1.0)))
			st.add_vertex(leaf[j])
	st.index()
	var mesh := st.commit()
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0, material)
	var node := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.mesh = mesh
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = points.size()
	for i in points.size():
		mm.set_instance_transform(i, points[i])
	node.name = "MarshRushes"
	node.multimesh = mm
	return node
