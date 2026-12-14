extends Node3D
## Build 1035 field march: the marks on the ground of the city (field_ground.gdshader). A fixed set of
## meshes made once (destination rings, the tap marker, the selection circle, the drag line, the order's
## arrows); moving a mark only sets its shader parameters and, when it moved, a few sampled ground heights.
## Nothing is created or freed while the player taps or drags.

const SHADER := preload("res://src/field_march/field_ground.gdshader")
const SHADER_TOP := preload("res://src/field_march/field_ground_top.gdshader")
const GREEN := Color(0.20, 0.78, 0.32, 1.0)
const GREEN_CORE := Color(0.62, 1.0, 0.62, 1.0)
const RED := Color(0.82, 0.18, 0.14, 1.0)
const RED_CORE := Color(1.0, 0.42, 0.36, 1.0)
const WHITE := Color(0.98, 0.98, 0.96, 1.0)
const ARROW_GREEN := Color(0.42, 0.96, 0.50, 0.95)
## Round 3 (R3.5, Viking Rise drag_1): the route's dashes, the flag's disc and the flag.
const DASH_WIDTH := 0.42
const FLAG_DISC := 1.2
const FLAG_SIZE := Vector2(2.2, 3.0)
const FLAG_SHADER := preload("res://src/field_march/field_flag.gdshader")
## The route's line is hidden inside the town and fades in from MASK_IN to MASK_OUT metres beyond the wall line.
const MASK_IN := 2.5
const MASK_OUT := 4.5
const WATER_TOP := -1.3

static var disc_mesh: PlaneMesh
static var strip_mesh: ArrayMesh

var stage: Node3D
var reduced_motion := false
var rings: Array[MeshInstance3D] = []
var tap_mark: MeshInstance3D
var circle: MeshInstance3D
var drag_line: MeshInstance3D
var arrows: Array[MeshInstance3D] = []
## Round 2: the routes of walking field armies (mode 4), one strip per route, kept while the route is.
var routes: Array[MeshInstance3D] = []
## Round 3: the green flags at the armies' spots (field_flag.gdshader), depth-tested like the ground marks.
var flags: Array[MeshInstance3D] = []
static var flag_mesh: QuadMesh


func _init(owner_stage: Node3D) -> void:
	stage = owner_stage
	name = "FieldMarchGround"
	if disc_mesh == null:
		disc_mesh = PlaneMesh.new()
		disc_mesh.size = Vector2(2, 2)
		disc_mesh.subdivide_width = 15
		disc_mesh.subdivide_depth = 15
		strip_mesh = _strip(48)
	tap_mark = _make(0, 3, true)
	circle = _make(1, 0)
	drag_line = _make(2, 2, true)


static func _strip(segments: int) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for i in segments + 1:
		var t := float(i) / segments
		for s in 2:
			vertices.append(Vector3(t, 0.0, float(s)))
			uvs.append(Vector2(t, float(s)))
	for i in segments:
		var k := i * 2
		indices.append_array([k, k + 1, k + 2, k + 2, k + 1, k + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _make(mode: int, priority: int, on_top := false) -> MeshInstance3D:
	var mark := MeshInstance3D.new()
	mark.mesh = disc_mesh if mode <= 1 else strip_mesh
	mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mark.custom_aabb = AABB(Vector3(-400, -100, -400), Vector3(800, 200, 800))
	mark.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var material := ShaderMaterial.new()
	material.shader = SHADER_TOP if on_top else SHADER
	material.render_priority = priority
	material.set_shader_parameter("mode", mode)
	mark.material_override = material
	mark.visible = false
	mark.set_meta("key", PackedFloat32Array())
	var heights := PackedFloat32Array()
	heights.resize(81)
	mark.set_meta("heights", heights)
	add_child(mark)
	return mark


func height(x: float, z: float) -> float:
	return maxf(stage.ground_point(Vector3(x, 0.0, z)).y, WATER_TOP)


func clock() -> float:
	return 0.0 if reduced_motion else fposmod(Time.get_ticks_msec() / 1000.0, 3600.0)


## A disc mark (ring or selection circle) centred at `c` with radius `r`.
func place_disc(mark: MeshInstance3D, c: Vector3, r: float, tint: Color, core := Color.WHITE, alpha := 1.0, invalid := false) -> void:
	var material := mark.material_override as ShaderMaterial
	var key: PackedFloat32Array = mark.get_meta("key")
	if key.size() != 3 or absf(key[0] - c.x) > 0.08 or absf(key[1] - c.z) > 0.08 or absf(key[2] - r) > 0.05:
		# 5 x 5 samples of the ground, filled out to the shader's 9 x 9 grid.
		var heights: PackedFloat32Array = mark.get_meta("heights")
		for iz in range(0, 9, 2):
			for ix in range(0, 9, 2):
				heights[iz * 9 + ix] = height(c.x + (ix / 4.0 - 1.0) * r, c.z + (iz / 4.0 - 1.0) * r)
		for iz in range(0, 9, 2):
			for ix in range(1, 9, 2):
				heights[iz * 9 + ix] = (heights[iz * 9 + ix - 1] + heights[iz * 9 + ix + 1]) * 0.5
		for iz in range(1, 9, 2):
			for ix in 9:
				heights[iz * 9 + ix] = (heights[(iz - 1) * 9 + ix] + heights[(iz + 1) * 9 + ix]) * 0.5
		material.set_shader_parameter("heights", heights)
		material.set_shader_parameter("center", c)
		material.set_shader_parameter("radius", r)
		mark.set_meta("key", PackedFloat32Array([c.x, c.z, r]))
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("core", core)
	material.set_shader_parameter("alpha", alpha)
	material.set_shader_parameter("invalid", 1.0 if invalid else 0.0)
	material.set_shader_parameter("clock", clock())
	mark.visible = alpha > 0.002


## A line mark from `a` to `b` on the ground.
func place_line(mark: MeshInstance3D, a: Vector3, b: Vector3, tint: Color, line_width: float, alpha := 1.0) -> void:
	var material := mark.material_override as ShaderMaterial
	var key: PackedFloat32Array = mark.get_meta("key")
	if key.size() != 4 or absf(key[0] - a.x) > 0.04 or absf(key[1] - a.z) > 0.04 or absf(key[2] - b.x) > 0.04 or absf(key[3] - b.z) > 0.04:
		# 13 samples along the line (every 4th of the shader's 49), the rest in between.
		var heights: PackedFloat32Array = mark.get_meta("heights")
		for i in range(0, 49, 4):
			var t := i / 48.0
			heights[i] = height(lerpf(a.x, b.x, t), lerpf(a.z, b.z, t))
		for i in 49:
			if i % 4 != 0:
				var k := i - i % 4
				heights[i] = lerpf(heights[k], heights[k + 4], (i % 4) / 4.0)
		material.set_shader_parameter("heights", heights)
		material.set_shader_parameter("a", a)
		material.set_shader_parameter("b", b)
		mark.set_meta("key", PackedFloat32Array([a.x, a.z, b.x, b.z]))
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("width", line_width)
	material.set_shader_parameter("alpha", alpha)
	material.set_shader_parameter("clock", clock())
	mark.visible = alpha > 0.002 and Vector2(b.x - a.x, b.z - a.z).length() > 0.3


## Destination ring number `index` (made on first use, kept for reuse).
func ring(index: int) -> MeshInstance3D:
	while rings.size() <= index:
		rings.append(_make(0, 3))  # round 3: depth-tested, never over the wall or a tower
	return rings[index]


## The flag mark `index` (a small green standard on a pole, turned to the camera).
func flag(index: int) -> MeshInstance3D:
	while flags.size() <= index:
		if flag_mesh == null:
			flag_mesh = QuadMesh.new()
			flag_mesh.size = FLAG_SIZE
			flag_mesh.center_offset = Vector3(0.0, FLAG_SIZE.y * 0.5, 0.0)
		var mark := MeshInstance3D.new()
		mark.mesh = flag_mesh
		mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mark.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		var material := ShaderMaterial.new()
		material.shader = FLAG_SHADER
		material.render_priority = 3
		mark.material_override = material
		mark.visible = false
		add_child(mark)
		flags.append(mark)
	return flags[index]


## The flag at `at` (on the ground), its scale `k` (the soldiers' scale).
func place_flag(mark: MeshInstance3D, at: Vector3, k: float, alpha := 1.0) -> void:
	mark.position = Vector3(at.x, height(at.x, at.z), at.z)
	mark.scale = Vector3.ONE * k
	var material := mark.material_override as ShaderMaterial
	material.set_shader_parameter("clock", clock())
	material.set_shader_parameter("alpha", alpha)
	mark.visible = true


func hide_flags(first: int) -> void:
	for i in range(first, flags.size()):
		flags[i].visible = false


## Route strip number `index` (mode 4, made on first use, kept for reuse).
func route(index: int) -> MeshInstance3D:
	while routes.size() <= index:
		var mark := _make(4, 2)  # round 3: on the ground, hidden by the wall, its towers and the trees
		mark.mesh = null
		routes.append(mark)
	return routes[index]


## The route `points` (on the ground, the server's route) drawn from `from_m` metres on. The strip is built
## when the route changes (a new march or a move), not while the army walks.
func place_route(mark: MeshInstance3D, key: String, points: PackedVector3Array, from_m: float, tint: Color, line_width: float) -> void:
	var material := mark.material_override as ShaderMaterial
	if mark.get_meta("route_key", "") != key:
		mark.set_meta("route_key", key)
		var built := _route_strip(points, line_width)
		mark.mesh = built[0]
		material.set_shader_parameter("route_m", built[1])
	material.set_shader_parameter("from_m", from_m)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("width", line_width)
	material.set_shader_parameter("alpha", 1.0)
	material.set_shader_parameter("clock", clock())
	mark.visible = mark.mesh != null and float(material.get_shader_parameter("route_m")) - from_m > 1.0


func _route_strip(points: PackedVector3Array, line_width: float) -> Array:
	# Samples every ~1 m along the route, on the ground; the strip's corners turn with the route.
	var samples := PackedVector3Array()
	var along := PackedFloat32Array()
	var total := 0.0
	for i in range(1, points.size()):
		var a := points[i - 1]
		var b := points[i]
		var length := Vector2(b.x - a.x, b.z - a.z).length()
		var steps := maxi(1, ceili(length))
		for k in steps:
			var q := a.lerp(b, float(k) / steps)
			samples.append(Vector3(q.x, height(q.x, q.z), q.z))
			along.append(total + length * k / steps)
		total += length
	if points.is_empty():
		return [null, 1.0]
	var last := points[points.size() - 1]
	samples.append(Vector3(last.x, height(last.x, last.z), last.z))
	along.append(total)
	if samples.size() < 2:
		return [null, 1.0]
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	for i in samples.size():
		var ahead := samples[mini(i + 1, samples.size() - 1)] - samples[maxi(i - 1, 0)]
		var across := Vector3(-ahead.z, 0.0, ahead.x).normalized() * line_width * 0.5
		vertices.append(samples[i] - across)
		vertices.append(samples[i] + across)
		uvs.append(Vector2(along[i], 0.0))
		uvs.append(Vector2(along[i], 1.0))
		# R3.1: not inside the town, not on the wall band (where the gate leg of the route runs)
		var shown := wall_mask(samples[i])
		colours.append(Color(1, 1, 1, shown))
		colours.append(Color(1, 1, 1, shown))
		if i > 0:
			var k := (i - 1) * 2
			indices.append_array([k, k + 1, k + 2, k + 2, k + 1, k + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colours
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return [mesh, total]


## 0 inside the town and on the wall band, 1 from MASK_OUT metres beyond the wall line (1 without a wall).
func wall_mask(p: Vector3) -> float:
	var w = stage.walls
	if w == null or not w.visible or w.radii.size() != w.SAMPLES:
		return 1.0
	var o: float = Vector2(p.x, p.z).distance_to(w.center) - w.radius_at(p.x, p.z)
	return smoothstep(MASK_IN, MASK_OUT, o)


func hide_routes(first: int) -> void:
	for i in range(first, routes.size()):
		routes[i].visible = false


func arrow(index: int) -> MeshInstance3D:
	while arrows.size() <= index:
		arrows.append(_make(3, 2))  # round 3: depth-tested dashes
	return arrows[index]


## Hides every ring / arrow from `first` on.
func hide_rings(first: int) -> void:
	for i in range(first, rings.size()):
		rings[i].visible = false


func hide_arrows(first: int) -> void:
	for i in range(first, arrows.size()):
		arrows[i].visible = false
