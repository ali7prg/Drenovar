extends RefCounted
## Short grass, yarrow and buttercups at the edges of the town and woodland.
## No resource ids or solids. A whole patch is one instance in a canopy cell.
const Kit = preload("res://src/forest_rescue/world/forest_kit.gd")
const Canopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const Wind = preload("res://src/forest_rescue/world/forest_wind_under.gdshader")
const STEPS := 32
const SPACING := 4.0
const SEED := 765172
const MESH := "under:meadow:flowers"
static var lods: Array = []
static var counts: Array = []
static var seeds := PackedVector2Array()
static var material: ShaderMaterial

var v := PackedVector3Array()
var n := PackedVector3Array()
var colours := PackedColorArray()

func _triangle(a: Vector3, b: Vector3, c: Vector3, base: Color, tip: Color) -> void:
	var normal := (b - a).cross(c - a).normalized()
	if normal.y < 0.0:
		normal = -normal
	v.append_array(PackedVector3Array([a,c,b]))
	n.append_array(PackedVector3Array([normal,normal,normal]))
	colours.append_array(PackedColorArray([base,tip,base]))

func _clump(lod: int) -> ArrayMesh:
	v.clear()
	n.clear()
	colours.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var green := Color(0.165, 0.209, 0.044)
	var straw := Color(0.362, 0.306, 0.078)
	var ochre := Color(0.85, 0.47, 0.048)
	for i in int([38,24,13][lod]):
		# Vogel spiral with a broken rim. All LODs retain the same hearts.
		var a: float = 2.39996 * i + rng.randf_range(-0.3,0.3)
		var r := 0.83 * sqrt(fmod(i * 0.61803, 1.0))
		var p := Vector3(cos(a) * r,-0.07,sin(a) * r * 0.72)
		var axis := Vector3(cos(3.0*a),0,sin(3.0*a))
		var w := 0.031 + 0.022 * lod
		var right := Vector3(axis.z,0,-axis.x) * w
		var h := rng.randf_range(0.235,0.478) + 0.12 * (1.0 - r)
		var tip := p + Vector3.UP * h + axis * (0.106 + 0.06 * cos(a))
		var tint := green.lerp(straw,rng.randf())
		_triangle(p - right,p + right,tip,Color(0.028,0.033,0.009),tint)
		if lod == 0:
			_triangle(p - axis * w,p + axis * w,tip + right*3,tint * 0.3,tint)
		if i >= 8:
			continue
		var bloom := ochre if i % 3 == 0 else Color(0.79,0.744,0.575)
		var size := 0.052 + 0.026 * lod + 0.018 * sin(a)
		var sides: int = [8,5,3][lod]
		for j in sides:
			var phase: float = TAU * j / sides + a
			var end: float = phase + TAU / sides
			var petal := Vector3(cos(phase),0.16,sin(phase)) * size
			var next := Vector3(cos(end),0.16,sin(end)) * size
			_triangle(tip + petal,tip + next,tip, bloom, ochre if lod == 0 else bloom)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n
	arrays[Mesh.ARRAY_COLOR] = colours
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	mesh.surface_set_material(0,material)
	return mesh

func register(canopy: Node3D, reduced: bool) -> int:
	if material == null:
		material = ShaderMaterial.new()
		material.shader = Wind
		material.set_shader_parameter("plant_height", 0.61)
		material.set_shader_parameter("use_albedo_texture",false)
		material.set_shader_parameter("wildflowers",true)
		material.set_shader_parameter("flex",0.112)
		Kit.fog_receivers.append(material)
		for i in 3:
			lods.append(_clump(i))
			counts.append(int(v.size() / 3.0))
	material.set_shader_parameter("wind_on",not reduced)
	return canopy.register_mesh(MESH,lods,counts,Canopy.KIND_SHRUB,0.99,0.66)

static func candidates() -> PackedVector2Array:
	if not seeds.is_empty():
		return seeds
	var noise := FastNoiseLite.new()
	noise.seed = SEED
	noise.frequency = 0.088
	noise.fractal_octaves = 2
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	for z in range(-STEPS, STEPS):
		for x in range(-STEPS, STEPS):
			var p := Vector2(x + rng.randf(), z + rng.randf()) * SPACING
			if p.length_squared() > 128.0 * 128.0 or noise.get_noise_2dv(p) < 0.036:
				continue
			seeds.append(p)
	return seeds


## The nominal kit radius is half the width. The mesh is asymmetric,
## so measure the real XZ radius once across every LOD, including the
## overview. This keeps a rotated shoulder within its existing solid.
static func stone_extent(layers: Array) -> Vector2:
	var radius_sq := 0.0
	var top := 0.0
	for mesh: Mesh in layers:
		for surface in mesh.get_surface_count():
			var points: PackedVector3Array = mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
			for point in points:
				radius_sq = maxf(radius_sq, point.x * point.x + point.z * point.z)
				top = maxf(top, point.y)
	return Vector2(sqrt(radius_sq), top).max(Vector2(0.01, 0.01))


## Sample the authored roads in metres, independent of the current level,
## camera and reveal state. XY is the centre, ZW the direction of the seam.
## The caller tests the whole patch against the actual terrain and reserves.
static func roadside(routes: Array) -> PackedVector4Array:
	var out := PackedVector4Array()
	var rng := RandomNumberGenerator.new()
	for route: Dictionary in routes:
		if route.get("bridge", false):
			continue
		rng.seed = SEED ^ String(route.id).hash()
		var points: PackedVector3Array = route.points
		var gap := rng.randf_range(3.0, 11.0)
		for i in range(1, points.size()):
			var p := Vector2(points[i].x, points[i].z)
			var d := p - Vector2(points[i - 1].x, points[i - 1].z)
			gap -= d.length()
			if gap > 0.0 or d.is_zero_approx():
				continue
			gap += rng.randf_range(6.5, 13.5)
			var axis := d.normalized() * (-1.0 if rng.randf() < 0.5 else 1.0)
			var q := p + axis.orthogonal() * (float(route.clear) + rng.randf_range(1.45, 2.45))
			if maxf(absf(q.x), absf(q.y)) > 58.0:
				out.append(Vector4(q.x, q.y, axis.x, axis.y))
	return out
