extends RefCounted
## Distant landscape, outside the entire play grid. The city GLBs extend to
## ±336 m. Beyond ±140 their vertex spacing changes from 140/96 to 7 m.
## Keep the existing tile count and refine only the coarse river banks.
const River = preload("res://src/river/river_shape.gd")
const EDGE := 140.0
const FINE := EDGE / 96.0
const COARSE := 7.0
const BANK_END := 252.0

# Height and horizontal derivatives of low, overlapping wooded ridges.
static func ridge(x: float, z: float) -> Vector3:
	var extent := maxf(absf(x), absf(z))
	if extent <= EDGE:
		return Vector3.ZERO
	var a := 0.073 * x + 0.029 * z
	var b := 0.071 * z - 0.033 * x
	var c := 0.13 * x - 0.174 * z
	var wave := 4.8 + 2.6 * sin(a) + 2.1 * cos(b) + 0.9 * sin(c)
	var slope_x := 0.19 * cos(a) + 0.069 * sin(b) + 0.117 * cos(c)
	var slope_z := 0.075 * cos(a) - 0.149 * sin(b) - 0.157 * cos(c)
	var rise := smoothstep(EDGE, 198.0, extent) * smoothstep(6.5, 29.0, River.distance(x, z))
	return Vector3(slope_x, wave, slope_z) * rise

static func vertex_y(x: float, z: float) -> float:
	return River.surface(x, z) + ridge(x, z).y - bed_correction(maxf(absf(x), absf(z)), River.distance(x, z))

# Tree placement on dry land (14 m clear of the bank). Match the GLB's
# (1,0)-(0,1) diagonal instead of sampling the hill between lattice points.
static func height(x: float, z: float) -> float:
	var dx := COARSE if x < -EDGE or x >= EDGE else FINE
	var dz := COARSE if z < -EDGE or z >= EDGE else FINE
	var x0 := floorf(x / dx) * dx
	var z0 := floorf(z / dz) * dz
	var u := (x - x0) / dx
	var v := (z - z0) / dz
	var h10 := vertex_y(x0 + dx, z0)
	var h01 := vertex_y(x0, z0 + dz)
	if u + v <= 1.0:
		return vertex_y(x0, z0) * (1.0 - u - v) + h10 * u + h01 * v
	return vertex_y(x0 + dx, z0 + dz) * (u + v - 1.0) + h10 * (1.0 - v) + h01 * (1.0 - u)

var vertices: PackedVector3Array
var normals: PackedVector3Array
var tangents: PackedFloat32Array
var colors: PackedColorArray
var uv: PackedVector2Array
var uv2: PackedVector2Array
var shared := {}

# The original outer cells can span the whole channel in one diagonal.
# Split just those coarse triangles three ways on each edge. The correction
# falls to zero before an unsplit edge, keeping the same linear seam.
func dress(arrays: Array) -> void:
	vertices = arrays[Mesh.ARRAY_VERTEX]
	normals = arrays[Mesh.ARRAY_NORMAL]
	tangents = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
	colors = arrays[Mesh.ARRAY_COLOR]
	uv = arrays[Mesh.ARRAY_TEX_UV]
	uv2 = arrays[Mesh.ARRAY_TEX_UV2]
	var affected := PackedByteArray()
	affected.resize(vertices.size())
	for i in vertices.size():
		var p := vertices[i]
		var far := maxf(absf(p.x), absf(p.z))
		if far <= EDGE:
			continue
		var relief := ridge(p.x, p.z)
		vertices[i].y += relief.y
		normals[i] = (normals[i] - Vector3(relief.x, 0.0, relief.z)).normalized()
		if far <= BANK_END and River.distance(p.x, p.z) < 18.0:
			affected[i] = 1
			vertices[i].y -= bed_correction(far, River.distance(p.x, p.z))
	if affected.has(1):
		var old: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var indices := PackedInt32Array()
		for i in range(0, old.size(), 3):
			var a := old[i]
			var b := old[i + 1]
			var c := old[i + 2]
			if not (affected[a] or affected[b] or affected[c]):
				indices.append(a)
				indices.append(b)
				indices.append(c)
				continue
			var ab := third(a, a, b)
			var ba := third(b, b, a)
			var bc := third(b, b, c)
			var cb := third(c, c, b)
			var ca := third(c, c, a)
			var ac := third(a, a, c)
			var mid := third(a, b, c)
			indices.append_array(PackedInt32Array([a, ab, ac, ab, ba, mid, ab, mid, ac, ac, mid, ca,
				ba, b, bc, ba, bc, mid, mid, bc, cb, mid, cb, ca, ca, cb, c]))
		arrays[Mesh.ARRAY_INDEX] = indices
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	if not tangents.is_empty():
		arrays[Mesh.ARRAY_TANGENT] = tangents
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2

# Below the water only. At an oblique crossing the interpolated triangle
# rides above the curved bed. Keep a continuous submerged centre.
static func bed_correction(far: float, d: float) -> float:
	return (1.0 - smoothstep(0.48, 2.25, d)) * smoothstep(EDGE, 146.0, far) * (1.0 - smoothstep(BANK_END - 14.0, BANK_END, far)) * 2.95

func third(a: int, b: int, c: int) -> int:
	var p := (vertices[a] + vertices[b] + vertices[c]) / 3.0
	var key := Vector2i((Vector2(p.x, p.z) * 256.0).round())
	if shared.has(key):
		return shared[key]
	var index := vertices.size()
	shared[key] = index
	var n := (normals[a] + normals[b] + normals[c]).normalized()
	var far := maxf(absf(p.x), absf(p.z))
	var d := River.distance(p.x, p.z)
	var weight := smoothstep(EDGE, 143.0, far) * (1.0 - smoothstep(BANK_END - 14.0, BANK_END, far)) * (1.0 - smoothstep(5.4, 10.0, d))
	if weight > 0.0:
		p.y = lerpf(p.y, vertex_y(p.x, p.z), weight)
		var dx := River.surface(p.x + 0.5, p.z) - River.surface(p.x - 0.5, p.z)
		var dz := River.surface(p.x, p.z + 0.5) - River.surface(p.x, p.z - 0.5)
		n = n.lerp(Vector3(-dx, 1.0, -dz).normalized(), weight).normalized()
	vertices.append(p)
	normals.append(n)
	colors.append((colors[a] + colors[b] + colors[c]) / 3.0)
	uv.append((uv[a] + uv[b] + uv[c]) / 3.0)
	uv2.append((uv2[a] + uv2[b] + uv2[c]) / 3.0)
	if not tangents.is_empty():
		var tangent := Vector3(n.y, -n.x, 0.0).normalized()
		tangents.append_array(PackedFloat32Array([tangent.x, tangent.y, tangent.z, tangents[a * 4 + 3]]))
	return index
