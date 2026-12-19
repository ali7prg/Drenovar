extends RefCounted
## Build 1035 «широкая река»: the settlement river's water, one mesh and one material (one draw call).
## The strip runs between the server's wet edges (river_shape.gd) and a little under both banks, so the
## shoreline is where the ground meets the water. Columns are dense near the banks; per vertex:
##   UV     stream coordinates in metres (cross-channel, distance along the centreline),
##   UV2.x  perpendicular distance (m) to the nearest wet edge (< 0 under the bank),
##   UV2.y  water depth (m) over the ground,
##   COLOR  .rg the current's direction (xz, 0.5 + 0.5 v), .b the beach of the nearest bank (0 steep .. 1
##          the low sandy far bank of the upper reach), .a diffuse skylight from the west bank.
## river_water.gdshader paints it (deep teal, with a stony bed and sand towards the banks,
## calm drifting ripples, sparse whitecaps and glints, a broken foam line): opaque, sunlit, no screen
## reads (cheap on mobile). The ripple normal map ships baked (assets/river/ripple_normal.res, made by
## src/river/tools/make_ripple_normal.gd); the noise is generated once (C++ image calls); the mesh is built
## once per map profile and shared by later city scenes.

const MapProfile = preload("res://src/map_profile.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const SHADER = preload("res://src/river/river_water.gdshader")
const NODE_NAME := "River1035"
## Rows: 1.5 m apart on the playable ground, 2 m in the extended landscape
## and 6 m beyond it. Keep all original rows and subdivide only the outer spans.
const Z_LIMIT := 336.0
const FINE_Z := 140.0
const EXTENDED_Z := 246.0
const FINE_STEP := 1.5
const COARSE_STEP := 6.0
const RIPPLE := "res://assets/river/ripple_normal.res"
const CURRENT := "res://assets/river/current.res"
## Columns: perpendicular metres from each wet edge (dense at the bank, where the colour changes fastest).
const OFFSETS := [-2.5, 0.0, 0.45, 1.1, 2.0, 3.2, 4.8, 6.8, 9.4, 12.8, 17.0, 22.0]

static var _ripple: Texture2D
static var _noise: ImageTexture
static var _stones: ImageTexture
static var _wake: ImageTexture
static var _legacy_wake := false
static var _wake_key := 0
static var _legacy_mesh := false
static var _mesh: ArrayMesh
static var _mouth_mesh: ArrayMesh
static var _mouth_center := Vector2.INF


static func build(stage: Node3D) -> MeshInstance3D:
	var old := stage.get_node_or_null(NODE_NAME)
	if old != null:
		old.free()
	var node := MeshInstance3D.new()
	node.name = NODE_NAME
	if _mesh == null or _legacy_mesh != MapProfile.legacy:
		_mesh = build_mesh()
		_mouth_mesh = null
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
		var step := FINE_STEP if absf(z) < FINE_Z else COARSE_STEP
		if step == COARSE_STEP and absf(z + step * 0.5) <= EXTENDED_Z:
			zs.append(z + step / 3.0)
			zs.append(z + step * 2.0 / 3.0)
		z += step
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
	var arc := 0.0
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
		# Use the integral of speed along the channel, not dot(world, tangent).
		# A change of direction then turns the ripples without stretching them at a bend.
		if r > 0:
			arc += (z - zs[r - 1]) / flow.y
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
			uv[k] = Vector2((x - mid) * 0.74, arc + (x - mid) * 0.43)
			uv2[k] = Vector2(d, depth)
			var sky := smoothstep(-0.2, 9.0, dw) * (0.77 + 0.23 * smoothstep(0.0, 3.3, de))
			colors[k] = Color(flow.x * 0.5 + 0.5, flow.y * 0.5 + 0.5, beach if de < dw else 0.0, sky)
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
	material.set_shader_parameter("bed_tex", bed_texture())
	material.set_shader_parameter("current_tex", load(CURRENT))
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


## Mipmapped distances between riverbed pebbles. The shader refracts this stationary
## pattern through the animated normal field only where the bed is visible.
static func bed_texture() -> ImageTexture:
	if _stones != null:
		return _stones
	var noise := FastNoiseLite.new()
	noise.seed = 2134
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_DIV
	noise.frequency = 13.0 / 256.0
	var image := noise.get_seamless_image(256, 256, false, false, 0.12, true)
	image.convert(Image.FORMAT_L8)
	image.generate_mipmaps()
	_stones = ImageTexture.create_from_image(image)
	return _stones


## One static mask per negotiated map, in the same coordinate space as the bank
## batches. Draw only the footprint of boulders that actually intersect the water.
## R: bow wave and curved eddies. G: contact shadow. No screen texture or decals.
const WAKE_ORIGIN := Vector2(-32.0, -96.0)
const WAKE_SIZE := 512
const WAKE_SPAN := 160.0
const TEXELS_PER_M := WAKE_SIZE / WAKE_SPAN


## CPU-only. Build the field from a private list of transforms. No scene
## nodes, textures or cached resources are touched on the worker.
static func wake_image(rocks: Array) -> Image:
	var image := Image.create(WAKE_SIZE, WAKE_SIZE, false, Image.FORMAT_RG8)
	for rock: Transform3D in rocks:
		var base := rock.origin
		var wet := (RiverShape.WATER_LEVEL - base.y) / (rock.basis.y.length() * 1.243)
		if wet < -0.15 or wet > 1.0:
			continue
		var radius := rock.basis.x.length() * lerpf(0.97, 0.42, smoothstep(0.3, 1.0, wet))
		# Over a submerged crest the flow curls beyond the visible crown.
		# Make the footprint a little wider than its exposed tip.
		var spring := not MapProfile.legacy and RiverShape.distance(base.x, base.z) < -4.5 and rock.basis.y.length() > 1.2
		_stamp_wake(image, Vector2(base.x, base.z), maxf(radius, 0.82 * rock.basis.x.length()) if spring else radius, spring)
	image.generate_mipmaps()
	return image


static func set_rocks(node: MeshInstance3D, rocks: Array, prepared: Image = null) -> void:
	if node == null or not node.material_override is ShaderMaterial:
		return
	# Two coastlines can have the same rock count but different positions.
	var key := hash(rocks)
	if _wake == null or _legacy_wake != MapProfile.legacy or _wake_key != key:
		_wake = ImageTexture.create_from_image(prepared if prepared != null else wake_image(rocks))
		_legacy_wake = MapProfile.legacy
		_wake_key = key
	var material := node.material_override as ShaderMaterial
	material.set_shader_parameter("wake_tex", _wake)
	material.set_shader_parameter("wake_domain", Vector3(WAKE_ORIGIN.x, WAKE_ORIGIN.y, 1.0 / WAKE_SPAN))


static func _stamp_wake(image: Image, center: Vector2, radius: float, spring := false) -> void:
	var tangent := Vector2(RiverShape.center(center.y + 2.0) - RiverShape.center(center.y - 2.0), 4.0).normalized()
	var across := Vector2(tangent.y, -tangent.x)
	var origin := (center - WAKE_ORIGIN) * TEXELS_PER_M
	# Sparse, short swirls at the shoulders. Larger rocks shed a wider
	# wake but their crests still dissolve within a few metres.
	var tail := clampf(4.65 / radius, 1.58, 3.26)
	if spring:
		tail = clampf(5.7 / radius, 2.75, 5.6)
	var deflect := 0.18 * sin(center.x + center.y * 3.01)
	var extent := sqrt(tail * tail + 3.24) * radius * TEXELS_PER_M
	for j in range(maxi(1, floori(origin.y - extent)), mini(WAKE_SIZE - 1, ceili(origin.y + extent))):
		for i in range(maxi(1, floori(origin.x - extent)), mini(WAKE_SIZE - 1, ceili(origin.x + extent))):
			var p := (Vector2(i + 0.5, j + 0.5) - origin) / (TEXELS_PER_M * radius)
			var along := tangent.dot(p)
			if along < -1.75 or along > maxf(tail, 1.75):
				continue
			var side := across.dot(p)
			var crest := p.length() if along < 0.0 else absf(side - deflect * along) + 0.096 * along * (along - 1.58)
			var foam := (1.0 - smoothstep(0.0, 0.47, absf(crest - 1.0))) * (1.0 - smoothstep(0.0, tail, along))
			foam *= clampf(0.81 + deflect * side * 1.45, 0.39, 1.0)
			if spring:
				var run := absf(side - deflect * along) / (0.77 + maxf(0.0, along) * 0.15)
				foam = maxf(foam, (1.0 - smoothstep(0.0, 1.0, run)) * smoothstep(-0.36, 0.24, along)
					* (1.0 - smoothstep(0.5, tail, along)) * 0.84)
			var shade := 1.0 - smoothstep(0.75, 1.75, p.length())
			if foam + shade > 0.0:
				var prev := image.get_pixel(i, j)
				image.set_pixel(i, j, Color(maxf(prev.r, foam), maxf(prev.g, shade), 0))


## Extend only the submerged skirts into the carved lake. All original wet
## edges and the stream coordinates are preserved. The ground clips this one
## continuous water surface, with no second disc to cover the moving current.
static func _extend_skirt(mesh: ArrayMesh, lake: Vector4) -> ArrayMesh:
	var center := Vector2(lake.x, lake.y)
	if _mouth_mesh != null and center == _mouth_center:
		return _mouth_mesh
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var stream: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var depth: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var columns := 2 * OFFSETS.size() + 1
	for row in rows().size():
		var left := row * columns
		if absf(vertices[left].z - lake.y) > lake.z * 1.23:
			continue
		for i in [left, left + columns - 1]:
			var side := -1.0 if i == left else 1.0
			var dx := side * maxf(0.0, lake.z * 1.23 - side * (vertices[i].x - lake.x))
			vertices[i].x += dx
			stream[i] += Vector2(0.74, 0.43) * dx
			depth[i].x -= absf(dx) * 0.72
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = stream
	arrays[Mesh.ARRAY_TEX_UV2] = depth
	_mouth_mesh = ArrayMesh.new()
	_mouth_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_mouth_center = center
	return _mouth_mesh


## Forest layer: the bridge deck's shade (x, z, w, d) and the reedy lake (forest_world.gd).
static func set_forest(node: MeshInstance3D, bridge_rect: Vector4, lake_circle: Vector4, lake_shape: Vector4) -> void:
	var material := node.material_override as ShaderMaterial
	if material == null:
		return
	if lake_circle.w > 0.0 and _mesh != null:
		node.mesh = _extend_skirt(_mesh, lake_circle)
	material.set_shader_parameter("bridge_rect", bridge_rect)
	material.set_shader_parameter("lake_circle", lake_circle)
	material.set_shader_parameter("lake_shape", lake_shape)
