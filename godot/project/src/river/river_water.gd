extends RefCounted
## Build 1035 «широкая река»: the settlement river's water, one mesh and one material (one draw call).
## The strip runs between the server's wet edges (river_shape.gd) and a little under both banks, so the
## shoreline is where the ground meets the water. Columns are dense near the banks; per vertex:
##   UV2.x  perpendicular distance (m) to the nearest wet edge (< 0 under the bank),
##   UV2.y  water depth (m) over the ground,
##   COLOR  .rg the current's direction (xz, 0.5 + 0.5 v), .b the beach of the nearest bank (0 steep .. 1
##          the low sandy far bank of the upper reach), .a 1.
## river_water.gdshader paints it (deep slate teal in the middle, lighter and sandy towards the banks,
## calm drifting ripples, sparse whitecaps and glints, a broken foam line): opaque, unshaded, no screen
## reads (cheap on mobile). The ripple normal map ships baked (assets/river/ripple_normal.res, made by
## src/river/tools/make_ripple_normal.gd); the noise is generated once (C++ image calls); the mesh is built
## once per run (~40 ms) and shared by later city scenes.

const MapProfile = preload("res://src/map_profile.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const SHADER = preload("res://src/river/river_water.gdshader")
const NODE_NAME := "River1035"
## Rows: 1.5 m apart on the city ground (|z| ≤ 140, about the ground grid's step), 6 m beyond (the river runs
## on to the horizon, as the v92 strip did, z ±336).
const Z_LIMIT := 336.0
const FINE_Z := 140.0
const FINE_STEP := 1.5
const COARSE_STEP := 6.0
const RIPPLE := "res://assets/river/ripple_normal.res"
## Columns: perpendicular metres from each wet edge (dense at the bank, where the colour changes fastest).
const OFFSETS := [-2.5, 0.0, 0.45, 1.1, 2.0, 3.2, 4.8, 6.8, 9.4, 12.8, 17.0, 22.0]

static var _ripple: Texture2D
static var _noise: ImageTexture
static var _legacy_mesh := false
static var _mesh: ArrayMesh


static func build(stage: Node3D) -> MeshInstance3D:
	var old := stage.get_node_or_null(NODE_NAME)
	if old != null:
		old.free()
	var node := MeshInstance3D.new()
	node.name = NODE_NAME
	if _mesh == null or _legacy_mesh != MapProfile.legacy:
		_mesh = build_mesh()
		_legacy_mesh = MapProfile.legacy
	node.mesh = _mesh
	node.material_override = make_material()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	stage.add_child(node)
	return node


static func rows() -> PackedFloat32Array:
	var zs := PackedFloat32Array()
	var z := -Z_LIMIT
	while z <= Z_LIMIT + 0.001:
		zs.append(z)
		z += FINE_STEP if absf(z) < FINE_Z else COARSE_STEP
	return zs


static func build_mesh() -> ArrayMesh:
	var zs := rows()
	var n := zs.size()
	var west := PackedFloat32Array()
	var east := PackedFloat32Array()
	west.resize(n)
	east.resize(n)
	for r in n:
		west[r] = RiverShape.wet_edge_fine(zs[r], -1.0)
		east[r] = RiverShape.wet_edge_fine(zs[r], 1.0)
	var columns := 2 * OFFSETS.size() + 1
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var colors := PackedColorArray()
	var index := PackedInt32Array()
	verts.resize(n * columns)
	normals.resize(n * columns)
	uv.resize(n * columns)
	uv2.resize(n * columns)
	colors.resize(n * columns)
	normals.fill(Vector3.UP)
	for r in n:
		var z := zs[r]
		var r0 := maxi(r - 1, 0)
		var r1 := mini(r + 1, n - 1)
		var dz := maxf(zs[r1] - zs[r0], 0.001)
		# bank directions: x per metre of z; perpendicular metres = x metres * k
		var kw := 1.0 / sqrt(1.0 + pow((west[r1] - west[r0]) / dz, 2.0))
		var ke := 1.0 / sqrt(1.0 + pow((east[r1] - east[r0]) / dz, 2.0))
		var a := west[r]
		var b := east[r]
		var mid := (a + b) * 0.5
		var xs: Array = []
		for o in OFFSETS:
			var x: float = a + float(o) / kw
			if x < mid - 0.25:
				xs.append(x)
		xs.append(mid)
		var right: Array = []
		for o in OFFSETS:
			var x: float = b - float(o) / ke
			if x > mid + 0.25:
				right.push_front(x)
		xs.append_array(right)
		while xs.size() < columns:
			var gi := 0
			var gw := -1.0
			for i in xs.size() - 1:
				if float(xs[i + 1]) - float(xs[i]) > gw:
					gw = float(xs[i + 1]) - float(xs[i])
					gi = i
			xs.insert(gi + 1, (float(xs[gi]) + float(xs[gi + 1])) * 0.5)
		# the current: down the river's middle line (smoothed over ±3 rows), towards +z
		var c0 := (west[maxi(r - 3, 0)] + east[maxi(r - 3, 0)]) * 0.5
		var c1 := (west[mini(r + 3, n - 1)] + east[mini(r + 3, n - 1)]) * 0.5
		var flow := Vector2(c1 - c0, zs[mini(r + 3, n - 1)] - zs[maxi(r - 3, 0)]).normalized()
		var beach := RiverShape.plain_weight(z)
		for i in columns:
			var x: float = xs[i]
			var dw := (x - a) * kw
			var de := (b - x) * ke
			var d := minf(dw, de)
			# the depth matters only near a bank (the shallows); the channel is deep
			var depth := maxf(0.0, RiverShape.WATER_LEVEL - RiverShape.surface(x, z)) if d < 7.0 else 1.5
			var k := r * columns + i
			verts[k] = Vector3(x, RiverShape.WATER_LEVEL, z)
			uv[k] = Vector2(x, z)
			uv2[k] = Vector2(d, depth)
			colors[k] = Color(flow.x * 0.5 + 0.5, flow.y * 0.5 + 0.5, beach if de < dw else 0.0, 1.0)
		if r > 0:
			var base := r * columns
			var prev := base - columns
			for i in columns - 1:
				index.append_array(PackedInt32Array([prev + i, prev + i + 1, base + i, prev + i + 1, base + i + 1, base + i]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func make_material() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("noise_tex", noise_texture())
	material.set_shader_parameter("ripple_tex", ripple_texture())
	return material


## Tileable ripple normal map: the baked one, else (a missing file) one from a seamless FBM height field.
static func ripple_texture() -> Texture2D:
	if _ripple != null:
		return _ripple
	if ResourceLoader.exists(RIPPLE):
		_ripple = load(RIPPLE)
		return _ripple
	var noise := FastNoiseLite.new()
	noise.seed = 1035
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55
	noise.frequency = 7.0 / 256.0
	var image := noise.get_seamless_image(256, 256, false, false, 0.12, true)
	image.convert(Image.FORMAT_RGBA8)
	image.bump_map_to_normal_map(6.0)
	image.generate_mipmaps()
	_ripple = ImageTexture.create_from_image(image)
	return _ripple


## Tileable soft noise (256², L8 + mipmaps): pools, foam breaks, glint sparkle.
static func noise_texture() -> ImageTexture:
	if _noise != null:
		return _noise
	var noise := FastNoiseLite.new()
	noise.seed = 2207
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.frequency = 5.0 / 256.0
	var image := noise.get_seamless_image(256, 256, false, false, 0.1, true)
	image.convert(Image.FORMAT_L8)
	image.generate_mipmaps()
	_noise = ImageTexture.create_from_image(image)
	return _noise


## Forest layer: the bridge deck's shade (x, z, w, d) and the reedy lake (forest_world.gd).
static func set_forest(node: MeshInstance3D, bridge_rect: Vector4, lake_circle: Vector4, lake_shape: Vector4) -> void:
	var material := node.material_override as ShaderMaterial
	if material == null:
		return
	material.set_shader_parameter("bridge_rect", bridge_rect)
	material.set_shader_parameter("lake_circle", lake_circle)
	material.set_shader_parameter("lake_shape", lake_shape)
