extends Node3D

# Draws a TownPlan (src/town_plan.gd): the town ground (earth yards and lanes, paved
# streets, town square and forecourts) as one mesh over the painted cells, and the
# yard dressing that grows with the building level, the same for every building:
#   I    earth yard
#   II   timber kerb around the yard (an opening at the door)
#   III  paved forecourt from the door to the yard front
#   IV   stone kerb and two stone gate posts at the door
#   V    paved yard and lanterns on the gate posts
# The town hall always stands on the paved town square.

const TownPlan = preload("res://src/town_plan.gd")
const FishingBank = preload("res://src/fishing_bank.gd")
const SHADER = preload("res://src/town_ground.gdshader")
const MATERIALS := "res://assets/city/architecture-v2/materials/"
const LIFT := 0.08
const POST := 0.42

var ground: MeshInstance3D
var dressing: Array[MeshInstance3D] = []
var material: ShaderMaterial
var mask_texture: ImageTexture
var wear_texture: ImageTexture
var use_texture: ImageTexture
var kerb_pieces := 0
var post_count := 0
var lantern_count := 0
var ground_cells := PackedByteArray()
var ground_heights := ""
var ground_builds := 0
var near_segments: Array = []
var near_lots: Array = []

static func ground_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("sward_tex", load("res://assets/city/surfaces/sward-albedo.png"))
	m.set_shader_parameter("sward_normal", load("res://assets/city/surfaces/sward-normal.png"))
	m.set_shader_parameter("earth_tex", load("res://assets/city/surfaces/loam-albedo.png"))
	m.set_shader_parameter("stone_tex", load("res://assets/city/premium/surfaces07/stone-albedo.jpg"))
	m.set_shader_parameter("weather", load("res://assets/city/surfaces/terrain.png"))
	m.set_shader_parameter("soil_normal", load("res://assets/city/surfaces/loam-normal.png"))
	m.set_shader_parameter("stone_normal", load("res://assets/city/premium/surfaces07/stone-normal.png"))
	m.set_shader_parameter("area", Vector4(-TownPlan.HALF, -TownPlan.HALF, TownPlan.HALF * 2.0, TownPlan.HALF * 2.0))
	return m

func clear(keep_ground := false) -> void:
	if is_instance_valid(ground) and not keep_ground:
		ground.free()
	for node in dressing:
		if is_instance_valid(node):
			node.free()
	dressing.clear()
	kerb_pieces = 0
	post_count = 0
	lantern_count = 0

## `heights` names the ground the mesh follows (landscape.gd: the building pads' signature).
func build(plan: TownPlan, height: Callable, heights := "") -> void:
	# The ground mesh only covers painted cells: reused while they and the ground under them are the
	# same (an upgrade repaints the mask). An upgrade can also change the building's pad, and with it
	# the ground under the yard: up to 1033 pc7 the old mesh stayed, up to 0.14 off the ground of a
	# reload of the same city around the market after its I→II (QA 1033 pc7).
	var same_cells := is_instance_valid(ground) and ground_cells == plan.coarse and ground_heights == heights
	clear(same_cells)
	if material == null:
		material = ground_material()
	var display := FishingBank.paint(plan)
	material.set_shader_parameter("has_docks", display != plan.mask)
	if mask_texture == null or mask_texture.get_width() != display.get_width():
		mask_texture = ImageTexture.create_from_image(display)
	else:
		mask_texture.update(display)
	material.set_shader_parameter("mask", mask_texture)
	var wear := plan.surface_wear()
	if wear_texture == null or wear_texture.get_width() != wear.get_width():
		wear_texture = ImageTexture.create_from_image(wear)
	else:
		wear_texture.update(wear)
	material.set_shader_parameter("wear", wear_texture)
	var traffic := plan.surface_use()
	if use_texture == null or use_texture.get_width() != traffic.get_width():
		use_texture = ImageTexture.create_from_image(traffic)
	else:
		use_texture.update(traffic)
	material.set_shader_parameter("traffic", use_texture)
	# The hall sets the finish of the streets. A lone building's preview
	# uses its own level, including when no hall has been established yet.
	var level := 1 if plan.lots.is_empty() else int(plan.lots[0].level)
	for lot: Dictionary in plan.lots:
		if lot.hall:
			level = int(lot.level)
			break
	material.set_shader_parameter("town_level", float(level))
	var gate_end := Vector2(256, 256)
	if not plan.segments.is_empty() and plan.segments[0].gate:
		gate_end = plan.segments[0].b
	material.set_shader_parameter("gate_end", gate_end)
	material.set_shader_parameter("square", Vector4(plan.plaza.get_center().x, plan.plaza.get_center().y, plan.plaza.size.x * 0.5, plan.plaza.size.y * 0.5))
	if not same_cells:
		ground_cells = plan.coarse.duplicate()
		ground_heights = heights
		ground = build_ground(plan, height)
		ground_builds += 1
		if ground != null:
			ground.material_override = material
			ground.name = "TownGround"
			add_child(ground)
	build_dressing(plan, height)

func build_ground(plan: TownPlan, height: Callable) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var heights := {}
	var cells := 0
	var step := TownPlan.COARSE * 0.5
	for cz in TownPlan.COARSE_SIZE:
		for cx in TownPlan.COARSE_SIZE:
			if not plan.coarse_cell(cx, cz):
				continue
			cells += 1
			var x0 := cx * TownPlan.COARSE - TownPlan.HALF
			var z0 := cz * TownPlan.COARSE - TownPlan.HALF
			for sz in 2:
				for sx in 2:
					var corners: Array[Vector3] = []
					for c: Vector2 in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
						var x := x0 + (sx + c.x) * step
						var z := z0 + (sz + c.y) * step
						var key := Vector2(x, z)
						if not heights.has(key):
							heights[key] = float(height.call(x, z)) + LIFT
						corners.append(Vector3(x, heights[key], z))
					for i in [0, 1, 2, 2, 1, 3]:
						st.add_vertex(corners[i])
	if cells == 0:
		return null
	st.index()
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node

# ------------------------------------------------------------------ dressing

func on_street(plan: TownPlan, p: Vector2, margin: float, segments: Array = []) -> bool:
	for s: Dictionary in (segments if not segments.is_empty() else plan.segments):
		var q := Geometry2D.get_closest_point_to_segment(p, s.a, s.b)
		if p.distance_to(q) < float(s.w) * 0.5 + margin:
			return true
	return false

func build_dressing(plan: TownPlan, height: Callable) -> void:
	var timber := SurfaceTool.new()
	var stone := SurfaceTool.new()
	var posts := SurfaceTool.new()
	var iron := SurfaceTool.new()
	var glow := SurfaceTool.new()
	for st in [timber, stone, posts, iron, glow]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for lot: Dictionary in plan.lots:
		var level := int(lot.level)
		var r: Rect2 = lot.rect
		var door_x := float(lot.door_x)
		near_segments = plan.segments.filter(func(sg): return plan.street_rect(sg).grow(0.6).intersects(r.grow(0.6)))
		near_lots = plan.lots.filter(func(other): return other != lot and other.rect.grow(0.2).intersects(r.grow(0.2)))
		if TownPlan.own_square(lot):
			continue
		if level >= 2 and not lot.hall:
			var kerb := stone if level >= 4 else timber
			var width := 0.24 if level >= 4 else 0.16
			var tall := 0.2 if level >= 4 else 0.15
			var inset := width * 0.5 + 0.08
			var edges := [
				[Vector2(r.position.x + inset, r.position.y + inset), Vector2(r.position.x + inset, r.end.y - inset), lot.open[0]],
				[Vector2(r.end.x - inset, r.position.y + inset), Vector2(r.end.x - inset, r.end.y - inset), lot.open[1]],
				[Vector2(r.position.x + inset, r.position.y + inset), Vector2(r.end.x - inset, r.position.y + inset), lot.open[2]],
				[Vector2(r.position.x + inset, r.end.y - inset), Vector2(r.end.x - inset, r.end.y - inset), lot.open[3]],
			]
			for e in edges.size():
				if not edges[e][2]:
					continue
				var front: bool = e == 3
				add_kerb_runs(plan, lot, kerb, edges[e][0], edges[e][1], width, tall, front, height)
		var gate_level := 3 if lot.hall else 4
		if level >= gate_level:
			var z := r.end.y - 0.3
			for side: float in [-1.0, 1.0]:
				var x := door_x + side * (TownPlan.DOOR_GAP * 0.5 + POST * 0.5)
				var p := Vector2(x, z)
				if not TownPlan.inside(r, 0.1, p) or on_street(plan, p, 0.3) and not lot.hall:
					continue
				if lot.hall and on_street(plan, p, 0.2) and not plan.plaza.has_point(p):
					continue
				var y := float(height.call(x, z))
				add_box(posts, Vector3(x, y - 0.1, z), Vector3(POST, 1.05, POST), Color(0.92, 0.9, 0.86))
				add_box(posts, Vector3(x, y + 0.95, z), Vector3(POST + 0.12, 0.1, POST + 0.12), Color(1, 1, 1))
				post_count += 1
				if level >= 5:
					add_box(iron, Vector3(x, y + 1.05, z), Vector3(0.26, 0.05, 0.26), Color(1, 1, 1))
					add_box(glow, Vector3(x, y + 1.1, z), Vector3(0.18, 0.24, 0.18), Color(1, 1, 1))
					add_box(iron, Vector3(x, y + 1.34, z), Vector3(0.3, 0.06, 0.3), Color(1, 1, 1))
					lantern_count += 1
	var looks := {timber: "dark_oak", stone: "stone_light", posts: "stone", iron: "iron", glow: "glow"}
	for st: SurfaceTool in looks:
		var mesh := st.commit()
		if mesh.get_surface_count() == 0:
			continue
		var node := MeshInstance3D.new()
		node.mesh = mesh
		node.material_override = load(MATERIALS + looks[st] + ".tres")
		preload("res://src/weathered_surfaces.gd").prepare(node.material_override)
		node.name = "Town_" + looks[st]
		add_child(node)
		dressing.append(node)

# A kerb along one yard edge, broken at the door, at streets and where another yard is.
func add_kerb_runs(plan: TownPlan, lot: Dictionary, st: SurfaceTool, a: Vector2, b: Vector2, width: float, tall: float, front: bool, height: Callable) -> void:
	var length := a.distance_to(b)
	var steps := maxi(1, ceili(length / 0.4))
	var run_start: Variant = null
	var previous := a
	for k in range(steps + 1):
		var p := a.lerp(b, float(k) / steps)
		var free := near_segments.is_empty() or not on_street(plan, p, 0.15, near_segments)
		if front and absf(p.x - float(lot.door_x)) < TownPlan.DOOR_GAP * 0.5:
			free = false
		if free:
			for other: Dictionary in near_lots:
				if other.rect.grow(0.05).has_point(p):
					free = false
					break
		if free and run_start == null:
			run_start = p
		if (not free or k == steps) and run_start != null:
			var end := p if free else previous
			add_kerb(st, run_start, end, width, tall, height, front, float(lot.door_x))
			run_start = null
		previous = p

func add_kerb(st: SurfaceTool, a: Vector2, b: Vector2, width: float, tall: float, height: Callable, front: bool, door_x: float) -> void:
	var length := a.distance_to(b)
	if length < 0.3:
		return
	var pieces := maxi(1, ceili(length / 1.2))
	for i in pieces:
		var p := a.lerp(b, float(i) / pieces)
		var q := a.lerp(b, float(i + 1) / pieces)
		# Timber and stone remain exposed in short runs, especially at the
		# entry. Skip buried sections so grass can meet the neighbouring lot.
		var mid := (p + q) * 0.5
		var weather := 0.72 * sin(mid.x * 0.95 + mid.y * 1.25) + 0.42 * sin(mid.y * 0.49 - mid.x * 0.63)
		var jamb := front and absf(mid.x - door_x) < 3.05
		if not jamb and weather < (-0.06 if front else 0.39):
			continue
		var settled := sin(p.x * 8.31 + p.y * 5.07)
		var gap := (q - p).normalized() * (0.054 + settled * 0.032)
		p += gap
		q -= gap
		var top := lerpf(LIFT, tall, 1.0 if jamb else 0.52 + 0.28 * weather) + settled * 0.013
		var beam_width := width * (0.91 + settled * 0.09)
		add_beam(st, Vector3(p.x, float(height.call(p.x, p.y)), p.y), Vector3(q.x, float(height.call(q.x, q.y)), q.y), beam_width, top)
		kerb_pieces += 1

# A box between two ground points whose top follows the ground (sheared on slopes).
func add_beam(st: SurfaceTool, a: Vector3, b: Vector3, width: float, tall: float) -> void:
	var along := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
	var across := Vector3(-along.z, 0.0, along.x) * width * 0.5
	var low := -0.12
	var corners := [
		a - across + Vector3.UP * low, a + across + Vector3.UP * low, b + across + Vector3.UP * low, b - across + Vector3.UP * low,
		a - across + Vector3.UP * tall, a + across + Vector3.UP * tall, b + across + Vector3.UP * tall, b - across + Vector3.UP * tall,
	]
	add_quads(st, corners)

func add_box(st: SurfaceTool, base: Vector3, size: Vector3, tint: Color) -> void:
	var h := Vector3(size.x * 0.5, 0.0, size.z * 0.5)
	var corners := [
		base + Vector3(-h.x, 0, -h.z), base + Vector3(h.x, 0, -h.z), base + Vector3(h.x, 0, h.z), base + Vector3(-h.x, 0, h.z),
		base + Vector3(-h.x, size.y, -h.z), base + Vector3(h.x, size.y, -h.z), base + Vector3(h.x, size.y, h.z), base + Vector3(-h.x, size.y, h.z),
	]
	add_quads(st, corners, tint)

# Top and four sides of a hexahedron (0-3 bottom ring, 4-7 top ring). Darker at the
# foot like the baked ground shading of the reworked buildings.
func add_quads(st: SurfaceTool, c: Array, tint := Color(1, 1, 1)) -> void:
	var faces := [[4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
	for f in faces:
		var p0: Vector3 = c[f[0]]
		var p1: Vector3 = c[f[1]]
		var p2: Vector3 = c[f[2]]
		var p3: Vector3 = c[f[3]]
		var normal := (p1 - p0).cross(p3 - p0).normalized()
		if f == faces[0]:
			normal = (p3 - p0).cross(p1 - p0).normalized()
			if normal.y < 0.0:
				normal = -normal
		var center := (p0 + p1 + p2 + p3) * 0.25
		var middle: Vector3 = (c[0] + c[1] + c[2] + c[3] + c[4] + c[5] + c[6] + c[7]) / 8.0
		var outward := center - middle
		if normal.dot(outward) < 0.0:
			normal = -normal
		var quad := [p0, p1, p2, p0, p2, p3]
		# Godot's front faces wind clockwise seen from outside.
		if (p1 - p0).cross(p2 - p0).dot(normal) > 0.0:
			quad = [p0, p2, p1, p0, p3, p2]
		for v: Vector3 in quad:
			var foot := 0.72 if v.y <= minf(minf(p0.y, p1.y), minf(p2.y, p3.y)) + 0.01 and f != faces[0] else 1.0
			st.set_color(Color(tint.r * foot, tint.g * foot, tint.b * foot))
			st.set_normal(normal)
			st.add_vertex(v)

# The yard of one building alone (upgrade window), on flat ground.
static func preview(table: Dictionary, type: String, level: int) -> Node3D:
	var plan := TownPlan.new()
	plan.plan([{"id": "preview", "type": type, "level": level, "x": 0.0, "z": 0.0, "hall": false}], table, [], [], [], Callable())
	var node := new()
	node.build(plan, func(_x, _z): return 0.0)
	return node
