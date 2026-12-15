extends Node3D
## Fog layer manager (v2): ONE terrain-following shell whose shader raymarches a height-limited
## fog volume (forest_fog.gdshader), a 70×70 state texture (the 56×56 server grid + an always
## fogged 7-cell ring, updated only when the projection changes), a ground heightmap and a
## tiling noise texture. All animation is uniforms only (drift, reveal progress): no per-frame
## texture uploads, no particles, alpha overdraw = 1 layer.
##
## Per cell the CPU bakes the fog-top height: it rises from the floor at the explored edge to
## canopy height FOG_TOP over TOP_RAMP metres, and on the camera-near side of explored ground it
## is capped so a bank never hides ground behind it (the city camera is fixed: a bank H metres
## high hides H·cot(38°) of ground in the view direction, which is the (-1,-1) cell diagonal).

signal reveal_finished

const SHADER := preload("res://src/forest_rescue/world/forest_fog.gdshader")
const COLUMNS := 56
const ROWS := 56
const CELL := 4.0
const ORIGIN := -112.0
const BYTES := 392
const REVEAL_SECONDS := 2.0
const GRID := 70                  # state grid incl. the ring outside the atlas
const GRID_OFFSET := 7
const GRID_ORIGIN := -140.0
const FOG_TOP := 14.0             # deep fog top (m); domes 0.8–1.2× (trees inside deep fog are culled)
const TOP_RAMP := 10.0            # top rises over this distance from the explored edge (opaque soft bank)
const SDF_RANGE := 64.0           # R/G channel: 0.5 + signed distance (m) / SDF_RANGE
const HEIGHT_RANGE := 30.0        # B/A channel scale (m)
const VIEW_SLOPE := 1.28          # cot(38°)
const HEIGHT_LO := -4.0
const HEIGHT_SPAN := 40.0
const LAYERS := [{"name": "FogVolume", "drift": 0.45}]

signal target_applied
var _target_serial := 0

static var _noise_texture: ImageTexture
static var _noise3d: ImageTexture3D
## iPhone entry: the seeded fog noise (pure CPU, ~1-2 s) is generated on a worker thread while the terrain
## bakes (ForestWorld.setup → prepare_noise_async); build() then only wraps the images in textures.
static var _noise_image: Image
static var _noise3d_images: Array[Image] = []
static var _noise_task := -1
## Checkpoint reveals computing on the pool (1032): waited for when the fog leaves the tree.
var _jobs := {}


static func prepare_noise_async() -> void:
	# -2 means the worker has already been joined, even on early scene exit.
	if _noise_task != -1 or _noise_texture != null:
		return
	_noise_task = WorkerThreadPool.add_task(_make_noise_job, true, "forest fog noise")


static func _make_noise_job() -> void:
	_noise_image = make_noise_image(256)
	_noise3d_images = make_noise_3d_images(48, 48, 24)


static func noise_ready() -> bool:
	return _noise_task < 0 or WorkerThreadPool.is_task_completed(_noise_task)


static func _finish_noise_task() -> void:
	if _noise_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_noise_task)
		_noise_task = -2
static var _dome_texture: ImageTexture
const PAINT_TEX := "res://assets/forest_rescue/world/lf_fog_painted.png"
static var _shell_mesh: ArrayMesh
static var _shell_key := ""
static var _height_texture: ImageTexture
## 1022 (iPhone entry): the CPU part of build() — shell grid, height map, dome billows (~0.5 s in one
## frame on desktop) — is prepared on a worker thread (prepare_build); build() creates the resources.
static var _prepared := {}

var state_image := Image.create(GRID, GRID, false, Image.FORMAT_RGBA8)
var state_texture: ImageTexture
var target_bits := PackedByteArray()
var anchor_bits := PackedByteArray()
var materials: Array[ShaderMaterial] = []
var shells: Array[MeshInstance3D] = []
var reveal_t := 1.0
var reveal_seconds := REVEAL_SECONDS
var reduced_motion := false
var revealing := false
var dim_strength := 0.0
var soft_depth := true
var receivers: Array = []         # painted kit/landmark/impostor materials (forest_fog_receiver)
var sdf_grid := PackedFloat32Array()   # target signed distance (m) per state cell (+ explored)


func _ready() -> void:
	set_process(false)


func build(height_fn: Callable, light_dir: Vector3) -> void:
	state_image.fill(Color(0, 0, FOG_TOP / HEIGHT_RANGE, FOG_TOP / HEIGHT_RANGE))
	state_texture = ImageTexture.create_from_image(state_image)
	_finish_noise_task()
	if _noise_texture == null:
		_noise_texture = ImageTexture.create_from_image(_noise_image if _noise_image != null else make_noise_image(256))
	if _noise3d == null:
		if _noise3d_images.size() == 24:
			_noise3d = ImageTexture3D.new()
			_noise3d.create(Image.FORMAT_L8, 48, 48, 24, false, _noise3d_images)
		else:
			_noise3d = make_noise_3d(48, 48, 24)
	if _dome_texture == null:
		_dome_texture = ImageTexture.create_from_image(_prepared.dome) if _prepared.has("dome") else make_dome_texture(256)
	var key := "shell_v5"
	if _shell_mesh == null or _shell_key != key:
		_shell_mesh = shell_mesh_from(_prepared.shell) if _prepared.has("shell") else make_shell_mesh(height_fn)
		_height_texture = ImageTexture.create_from_image(_prepared.height) if _prepared.has("height") else make_height_texture(height_fn)
		_shell_key = key
	_prepared = {}
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.render_priority = 10
	material.set_shader_parameter("state_tex", state_texture)
	material.set_shader_parameter("height_tex", _height_texture)
	material.set_shader_parameter("noise_tex", _noise_texture)
	material.set_shader_parameter("noise3d", _noise3d)
	material.set_shader_parameter("dome_tex", _dome_texture)
	if ResourceLoader.exists(PAINT_TEX):
		material.set_shader_parameter("paint_tex", load(PAINT_TEX))
	material.set_shader_parameter("domain", Vector4(GRID_ORIGIN, GRID_ORIGIN, GRID * CELL, GRID * CELL))
	material.set_shader_parameter("height_range", HEIGHT_RANGE)
	material.set_shader_parameter("height_lo", HEIGHT_LO)
	material.set_shader_parameter("height_span", HEIGHT_SPAN)
	material.set_shader_parameter("drift_speed", LAYERS[0].drift)
	material.set_shader_parameter("light_dir", light_dir.normalized())
	material.set_shader_parameter("sdf_range", SDF_RANGE)
	material.set_shader_parameter("fog_top_abs", FOG_TOP)
	var shell := MeshInstance3D.new()
	shell.name = LAYERS[0].name
	shell.mesh = _shell_mesh
	shell.material_override = material
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.extra_cull_margin = 40.0
	add_child(shell)
	shells.append(shell)
	materials.append(material)


## Materials that read the fog volume (trees erode/darken under it). Safe to call again.
func set_receivers(list: Array) -> void:
	receivers = list.filter(func(m): return m is ShaderMaterial)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("fog_enabled", true)
		material.set_shader_parameter("fog_state_tex", state_texture)
		material.set_shader_parameter("fog_height_tex", _height_texture)
		material.set_shader_parameter("fog_noise_tex", _noise_texture)
		material.set_shader_parameter("fog_dome_tex", _dome_texture)
		material.set_shader_parameter("fog_domain", Vector4(GRID_ORIGIN, GRID_ORIGIN, GRID * CELL, GRID * CELL))
		material.set_shader_parameter("fog_height_range", HEIGHT_RANGE)
		material.set_shader_parameter("fog_height_lo", HEIGHT_LO)
		material.set_shader_parameter("fog_height_span", HEIGHT_SPAN)
		material.set_shader_parameter("fog_sdf_range", SDF_RANGE)
		material.set_shader_parameter("fog_drift_speed", 0.0 if reduced_motion else LAYERS[0].drift)
		material.set_shader_parameter("fog_deep_top", FOG_TOP)
	RenderingServer.global_shader_parameter_set("fog_reveal_t", reveal_t)
	RenderingServer.global_shader_parameter_set("fog_dim_strength", dim_strength)
	_push_sight_globals()


## Smoothed ground for the fog volume floor: max over a 6 m neighbourhood (13 taps), so the
## volume never cuts ridges and bridges the narrow river gorge (no steep fog walls there).
static func smoothed_ground(height_fn: Callable, x: float, z: float) -> float:
	var h := -1.35
	for o in [Vector2.ZERO, Vector2(3, 0), Vector2(-3, 0), Vector2(0, 3), Vector2(0, -3), Vector2(6, 0), Vector2(-6, 0),
			Vector2(0, 6), Vector2(0, -6), Vector2(4.2, 4.2), Vector2(-4.2, 4.2), Vector2(4.2, -4.2), Vector2(-4.2, -4.2)]:
		h = maxf(h, float(height_fn.call(x + o.x, z + o.y)))
	return h


## Worker-thread part of build() (pure array / image work; height_fn must be read-only).
static func prepare_build(height_fn: Callable) -> void:
	var ready := {}
	if _dome_texture == null:
		ready.dome = make_dome_image(256)
	if _shell_mesh == null or _shell_key != "shell_v5":
		ready.shell = make_shell_arrays(height_fn)
		ready.height = make_height_image(height_fn)
	_prepared = ready


static func make_height_texture(height_fn: Callable) -> ImageTexture:
	return ImageTexture.create_from_image(make_height_image(height_fn))


static func make_height_image(height_fn: Callable) -> Image:
	var n := 141
	var image := Image.create(n, n, false, Image.FORMAT_L8)
	for j in n:
		for i in n:
			var x := GRID_ORIGIN + i * 2.0
			var z := GRID_ORIGIN + j * 2.0
			var h := smoothed_ground(height_fn, x, z)
			var v := clampf((h - HEIGHT_LO) / HEIGHT_SPAN, 0.0, 1.0)
			image.set_pixel(i, j, Color(v, v, v, 1.0))
	return image


## Terrain-following grid: 4 m inside ±144, 8 m out to ±224, hole over the always-clear town.
static func make_shell_mesh(height_fn: Callable) -> ArrayMesh:
	return shell_mesh_from(make_shell_arrays(height_fn))


static func shell_mesh_from(arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func make_shell_arrays(height_fn: Callable) -> Array:
	var coords := PackedFloat32Array()
	# pass 3: the shell reaches ±480 m so no camera pose (targets clamp to ±147 / ±118, zoom ≤ 120) ever
	# shows the bare ground beyond the forest
	var c := -480.0
	while c <= 480.0001:
		coords.append(c)
		c += 4.0 if absf(c) < 144.0 else (8.0 if absf(c) < 224.0 else 32.0)
	var n := coords.size()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(n * n)
	normals.resize(n * n)
	for j in n:
		for i in n:
			var x := coords[i]
			var z := coords[j]
			vertices[j * n + i] = Vector3(x, smoothed_ground(height_fn, x, z), z)
			normals[j * n + i] = Vector3.UP
	var indices := PackedInt32Array()
	for j in n - 1:
		for i in n - 1:
			var x0 := coords[i]
			var x1 := coords[i + 1]
			var z0 := coords[j]
			var z1 := coords[j + 1]
			if maxf(absf(x0), absf(x1)) < 50.0 and maxf(absf(z0), absf(z1)) < 50.0:
				continue
			var a := j * n + i
			indices.append_array(PackedInt32Array([a, a + 1, a + n, a + 1, a + n + 1, a + n]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## Cauliflower domes: inverted Worley F1 (distance to the nearest feature point) shaped into round
## caps, two tileable octaves in R (~6 cells per tile) and G (~6 per tile, sampled 2.3× smaller).
static func make_dome_texture(size: int) -> ImageTexture:
	return ImageTexture.create_from_image(make_dome_image(size))


static func make_dome_image(size: int) -> Image:
	var octaves: Array[Image] = []
	for k in 2:
		var noise := FastNoiseLite.new()
		noise.seed = 2207 + k * 31
		noise.noise_type = FastNoiseLite.TYPE_CELLULAR
		noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
		noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
		noise.cellular_jitter = 0.9
		noise.fractal_type = FastNoiseLite.FRACTAL_NONE
		noise.frequency = 6.0 / size
		var image := noise.get_seamless_image(size, size, false, false, 0.1, true)
		image.convert(Image.FORMAT_L8)
		octaves.append(image)
	var out := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var c := Color(0, 0, 0, 1)
			for k in 2:
				var d := clampf(octaves[k].get_pixel(x, y).r * 1.1, 0.0, 1.0)    # 0 at a dome centre
				var cap := (1.0 - d * d) * (1.0 - d * d)                         # soft cauliflower bump
				if k == 0:
					c.r = cap
				else:
					c.g = cap
			out.set_pixel(x, y, c)
	# soften (wrap-around box blur) so neighbouring caps merge into billows, no crater rims
	var soft := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var acc := Color(0, 0, 0, 0)
			for o in [Vector2i(0, 0), Vector2i(3, 0), Vector2i(-3, 0), Vector2i(0, 3), Vector2i(0, -3)]:
				acc += out.get_pixel(posmod(x + o.x, size), posmod(y + o.y, size))
			soft.set_pixel(x, y, Color(acc.r / 5.0, acc.g / 5.0, 0.0, 1.0))
	soft.generate_mipmaps()
	return soft


## Seamless 3D noise (L8, w×h×d) for world-space cloud puffs and wisps (sampled with repeat).
static func make_noise_3d_images(w: int, h: int, d: int) -> Array[Image]:
	var noise := FastNoiseLite.new()
	noise.seed = 2207
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.frequency = 4.0 / w
	var images: Array[Image] = noise.get_seamless_image_3d(w, h, d, false, 0.1, true)
	for image in images:
		if image.get_format() != Image.FORMAT_L8:
			image.convert(Image.FORMAT_L8)
	return images


static func make_noise_3d(w: int, h: int, d: int) -> ImageTexture3D:
	var noise := FastNoiseLite.new()
	noise.seed = 2207
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 3
	noise.frequency = 4.0 / w
	var images: Array[Image] = noise.get_seamless_image_3d(w, h, d, false, 0.1, true)
	for image in images:
		if image.get_format() != Image.FORMAT_L8:
			image.convert(Image.FORMAT_L8)
	var texture := ImageTexture3D.new()
	texture.create(Image.FORMAT_L8, w, h, d, false, images)
	return texture


## RGBA tiling noise: R large billows, G mid, B fine (cellular wisps), A reveal delay.
static func make_noise_image(size: int) -> Image:
	var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var layers: Array[Image] = []
	var specs := [[FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 3, 4.0], [FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4, 6.0],
		[FastNoiseLite.TYPE_CELLULAR, 2, 10.0], [FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 2, 5.0]]
	for k in 4:
		var noise := FastNoiseLite.new()
		noise.seed = 1701 + k * 97
		noise.noise_type = specs[k][0]
		noise.fractal_type = FastNoiseLite.FRACTAL_FBM
		noise.fractal_octaves = specs[k][1]
		noise.frequency = float(specs[k][2]) / size
		if k == 2:
			noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
		var layer := noise.get_seamless_image(size, size, false, false, 0.1, true)
		layer.convert(Image.FORMAT_L8)
		layers.append(layer)
	for y in size:
		for x in size:
			image.set_pixel(x, y, Color(layers[0].get_pixel(x, y).r, layers[1].get_pixel(x, y).r,
				layers[2].get_pixel(x, y).r, layers[3].get_pixel(x, y).r))
	image.generate_mipmaps()
	return image


static func decode_base64(text: String) -> PackedByteArray:
	if text.is_empty():
		return PackedByteArray()
	var bytes := Marshalls.base64_to_raw(text)
	if bytes.size() != BYTES or Marshalls.raw_to_base64(bytes) != text:
		return PackedByteArray()
	return bytes


static func bit(bytes: PackedByteArray, column: int, row: int) -> bool:
	if column < 0 or row < 0 or column >= COLUMNS or row >= ROWS or bytes.size() != BYTES:
		return false
	var index := row * COLUMNS + column
	return (bytes[index >> 3] & (1 << (index & 7))) != 0


static func set_bit(bytes: PackedByteArray, column: int, row: int) -> void:
	if column < 0 or row < 0 or column >= COLUMNS or row >= ROWS:
		return
	var index := row * COLUMNS + column
	bytes[index >> 3] = bytes[index >> 3] | (1 << (index & 7))


static func cell_of(x: float, z: float) -> Vector2i:
	var column := floori((x - ORIGIN) / CELL)
	var row := floori((z - ORIGIN) / CELL)
	if column < 0 or row < 0 or column >= COLUMNS or row >= ROWS:
		return Vector2i(-1, -1)
	return Vector2i(column, row)


## createFogState(): the protected ±56 square (cell centres −54…54).
static func default_town_bits() -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(BYTES)
	var z := -54.0
	while z <= 54.0:
		var x := -54.0
		while x <= 54.0:
			var cell := cell_of(x, z)
			set_bit(bytes, cell.x, cell.y)
			x += 4.0
		z += 4.0
	return bytes


## fog.mjs disc(): marks cells whose centre lies within `radius` of p.
static func stamp_disc(bytes: PackedByteArray, p: Vector2, radius: float) -> void:
	var min_c := maxi(0, ceili((p.x - radius + 110.0) / 4.0))
	var max_c := mini(55, floori((p.x + radius + 110.0) / 4.0))
	var min_r := maxi(0, ceili((p.y - radius + 110.0) / 4.0))
	var max_r := mini(55, floori((p.y + radius + 110.0) / 4.0))
	for r in range(min_r, max_r + 1):
		for c in range(min_c, max_c + 1):
			var cx := -110.0 + c * 4.0
			var cz := -110.0 + r * 4.0
			if Vector2(cx - p.x, cz - p.y).length() <= radius:
				set_bit(bytes, c, r)


static func corridor_bits(from: Vector2, to: Vector2, radius: float) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(BYTES)
	for i in 9:
		stamp_disc(bytes, from.lerp(to, i / 8.0), radius)
	return bytes


static func count_bits(bytes: PackedByteArray) -> int:
	var total := 0
	for value in bytes:
		var v := int(value)
		while v:
			total += v & 1
			v >>= 1
	return total


## Chamfer distance (cells) to the nearest cell with mask == value, over the GRID×GRID grid.
static func _chamfer(mask: PackedByteArray, value: int) -> PackedFloat32Array:
	var n := GRID
	var d := PackedFloat32Array()
	d.resize(n * n)
	for k in n * n:
		d[k] = 0.0 if mask[k] == value else 999.0
	for pass_index in 2:
		var rows := range(n) if pass_index == 0 else range(n - 1, -1, -1)
		var columns := range(n) if pass_index == 0 else range(n - 1, -1, -1)
		var step := -1 if pass_index == 0 else 1
		for row in rows:
			for column in columns:
				var k: int = row * n + column
				var best := d[k]
				for o in [Vector2i(step, 0), Vector2i(0, step), Vector2i(step, step), Vector2i(-step, step)]:
					var c: int = column + o.x
					var r: int = row + o.y
					if c >= 0 and r >= 0 and c < n and r < n:
						best = minf(best, d[r * n + c] + (1.4142 if o.x != 0 and o.y != 0 else 1.0))
				d[k] = best
	return d


## Signed distance (m) to the explored edge per state cell: + inside explored ground.
static func signed_distance(bits: PackedByteArray) -> PackedFloat32Array:
	var n := GRID
	var clear := PackedByteArray()
	clear.resize(n * n)
	for row in ROWS:
		for column in COLUMNS:
			if bit(bits, column, row):
				clear[(row + GRID_OFFSET) * n + column + GRID_OFFSET] = 1
	var to_clear := _chamfer(clear, 1)
	var to_fog := _chamfer(clear, 0)
	var sdf := PackedFloat32Array()
	sdf.resize(n * n)
	for k in n * n:
		sdf[k] = (to_fog[k] * CELL - CELL * 0.5) if clear[k] == 1 else -(to_clear[k] * CELL - CELL * 0.5)
	return sdf


## Fog-top heights (m) for the 70×70 state grid from a 56×56 clear mask: ramp from the explored
## edge (chamfer distance) and the camera-near cap (distance to clear ground along the view).
static func fog_tops(bits: PackedByteArray) -> PackedFloat32Array:
	var n := GRID
	var clear := PackedByteArray()
	clear.resize(n * n)
	for row in ROWS:
		for column in COLUMNS:
			if bit(bits, column, row):
				clear[(row + GRID_OFFSET) * n + column + GRID_OFFSET] = 1
	var d := PackedFloat32Array()
	d.resize(n * n)
	for k in n * n:
		d[k] = 0.0 if clear[k] == 1 else 999.0
	for pass_index in 2:
		var rows := range(n) if pass_index == 0 else range(n - 1, -1, -1)
		var columns := range(n) if pass_index == 0 else range(n - 1, -1, -1)
		var step := -1 if pass_index == 0 else 1
		for row in rows:
			for column in columns:
				var k: int = row * n + column
				var best := d[k]
				for o in [Vector2i(step, 0), Vector2i(0, step), Vector2i(step, step), Vector2i(-step, step)]:
					var c: int = column + o.x
					var r: int = row + o.y
					if c >= 0 and r >= 0 and c < n and r < n:
						best = minf(best, d[r * n + c] + (1.4142 if o.x != 0 and o.y != 0 else 1.0))
				d[k] = best
	var tops := PackedFloat32Array()
	tops.resize(n * n)
	for row in n:
		for column in n:
			var k := row * n + column
			if clear[k] == 1:
				tops[k] = 0.0
				continue
			var edge := maxf(0.0, d[k] * CELL - CELL * 0.5)
			var top := FOG_TOP * smoothstep(0.0, TOP_RAMP, edge + 2.0)
			# Camera-near cap: the view crosses the ground toward (-X, -Z) = cell diagonal (-1, -1).
			for s in range(1, 14):
				var c := column - s
				var r := row - s
				if c < 0 or r < 0:
					break
				if clear[r * n + c] == 1:
					var behind := s * CELL * 1.41421 - CELL * 0.7
					top = minf(top, maxf(0.0, (behind + 2.5) / (VIEW_SLOPE * 1.45)))
					break
			tops[k] = top
	return tops


## Sets the displayed target. animate=false snaps (reduced motion / first frame).
## State texel: R target clear, G previous clear, B target fog top, A previous fog top.
## 1022 lazy attach: while the world layer is still hidden, its first target is computed on a worker
## thread as well (ForestWorld waits for target_pending() before it shows the layer).
var threaded_snap := false
var _applied_serial := 0

func target_pending() -> bool:
	return _applied_serial != _target_serial

func set_target(bits: PackedByteArray, anchors: PackedByteArray, animate: bool, seconds := REVEAL_SECONDS) -> void:
	if bits.size() != BYTES:
		return
	_target_serial += 1
	var serial := _target_serial
	if ((animate and target_bits.size() == BYTES) or threaded_snap) and is_inside_tree():
		# Keep the main thread drawing, but never suspend a coroutine that
		# owns the fog script across scene replacement. Only the worker
		# writes the result until _collect_targets has joined its task.
		var result := {}
		var task := WorkerThreadPool.add_task(func() -> void:
			result.tops = fog_tops(bits)
			result.sdf = signed_distance(bits))
		_jobs[task] = { "serial": serial, "bits": bits, "anchors": anchors,
			"animate": animate, "seconds": seconds, "result": result }
		if not get_tree().process_frame.is_connected(_collect_targets):
			get_tree().process_frame.connect(_collect_targets)
		return
	_apply_target(serial, bits, anchors, animate, seconds, fog_tops(bits), signed_distance(bits))


func _collect_targets() -> void:
	for task: int in _jobs.keys():
		if not WorkerThreadPool.is_task_completed(task):
			continue
		WorkerThreadPool.wait_for_task_completion(task)
		var work: Dictionary = _jobs[task]
		_jobs.erase(task)
		if work.serial == _target_serial:
			_apply_target(work.serial, work.bits, work.anchors, work.animate, work.seconds,
				work.result.tops, work.result.sdf)
			if not is_inside_tree():
				return
	if _jobs.is_empty():
		get_tree().process_frame.disconnect(_collect_targets)


func _apply_target(serial: int, bits: PackedByteArray, anchors: PackedByteArray, animate: bool,
		seconds: float, tops: PackedFloat32Array, sdf: PackedFloat32Array) -> void:
	var previous := target_bits
	target_bits = bits
	anchor_bits = anchors if anchors.size() == BYTES else PackedByteArray()
	sdf_grid = sdf
	var grows := false
	var first := previous.size() != BYTES
	var shown_t := smoothstep(0.0, 1.0, reveal_t)
	# Build 1024: one pass over the raw RGBA8 bytes (was 4900 get_pixel/set_pixel calls on the main
	# thread per target — the lead reveal retargets every ~2 s while the squad walks).
	var data := state_image.get_data()
	var continuing := revealing and not first and animate
	for row in GRID:
		var inner_r := row - GRID_OFFSET
		for column in GRID:
			var inner_c := column - GRID_OFFSET
			var after := false
			var before := false
			if inner_c >= 0 and inner_r >= 0 and inner_c < COLUMNS and inner_r < ROWS:
				var index := inner_r * COLUMNS + inner_c
				var mask := 1 << (index & 7)
				after = (bits[index >> 3] & mask) != 0
				before = not first and (previous[index >> 3] & mask) != 0
			if after and not before:
				grows = true
			var cell := row * GRID + column
			var o := cell * 4
			var target := clampi(int((0.5 + sdf[cell] / SDF_RANGE) * 255.0), 0, 255)
			var target_top := clampi(int(tops[cell] / HEIGHT_RANGE * 255.0), 0, 255)
			var start := target
			var start_top := target_top
			if not first and animate:
				# During an unfinished reveal, continue from what is shown now.
				start = int(lerpf(data[o + 1], data[o], shown_t)) if continuing else data[o]
				start_top = int(lerpf(data[o + 3], data[o + 2], shown_t)) if continuing else data[o + 2]
			data[o] = target
			data[o + 1] = start
			data[o + 2] = target_top
			data[o + 3] = start_top
	state_image.set_data(GRID, GRID, false, Image.FORMAT_RGBA8, data)
	state_texture.update(state_image)
	if animate and grows and not reduced_motion:
		reveal_seconds = maxf(0.05, seconds)
		reveal_t = 0.0
		revealing = true
		set_process(true)
	else:
		reveal_t = 1.0
		revealing = false
		_settle()
	_push_reveal()
	_applied_serial = serial
	target_applied.emit()


func _settle() -> void:
	var data := state_image.get_data()
	for o in range(0, data.size(), 4):
		data[o + 1] = data[o]
		data[o + 3] = data[o + 2]
	state_image.set_data(GRID, GRID, false, Image.FORMAT_RGBA8, data)
	state_texture.update(state_image)


func _process(delta: float) -> void:
	if not revealing:
		set_process(false)
		return
	reveal_t = minf(1.0, reveal_t + delta / reveal_seconds)
	_push_reveal()
	if reveal_t >= 1.0:
		revealing = false
		_settle()
		set_process(false)
		reveal_finished.emit()


func _push_reveal() -> void:
	var curl := sin(PI * clampf(reveal_t, 0.0, 1.0)) if revealing else 0.0
	for material in materials:
		material.set_shader_parameter("reveal_t", reveal_t)
		material.set_shader_parameter("reveal_curl", curl)
	RenderingServer.global_shader_parameter_set("fog_reveal_t", reveal_t)
	RenderingServer.global_shader_parameter_set("fog_reveal_curl", curl)


func finish_now() -> void:
	if revealing:
		reveal_t = 1.0
		_process(0.0)


func set_reduced_motion(on: bool) -> void:
	reduced_motion = on
	if on:
		finish_now()
	for material in materials:
		material.set_shader_parameter("drift_speed", 0.0 if on else LAYERS[0].drift)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("fog_drift_speed", 0.0 if on else LAYERS[0].drift)


func set_dim(strength: float) -> void:
	dim_strength = strength
	for material in materials:
		material.set_shader_parameter("dim_strength", strength)
	RenderingServer.global_shader_parameter_set("fog_dim_strength", strength)


var _sights: Array[Vector4] = []
var _sight_count := 0


func set_sights(points: Array) -> void:
	var packed: Array[Vector4] = []
	for p in points.slice(0, 8):
		packed.append(p)
	_sight_count = packed.size()
	while packed.size() < 8:
		packed.append(Vector4.ZERO)
	_sights = packed
	_push_sights_to(materials, "sights", "sight_count")
	_push_sight_globals()


func _push_sight_globals() -> void:
	if _sights.is_empty():
		return
	for i in 8:
		RenderingServer.global_shader_parameter_set("fog_sight_%d" % i, _sights[i])
	RenderingServer.global_shader_parameter_set("fog_sight_count", _sight_count)


func _push_sights_to(list: Array, array_name: String, count_name: String) -> void:
	if _sights.is_empty():
		return
	for material: ShaderMaterial in list:
		material.set_shader_parameter(array_name, _sights)
		material.set_shader_parameter(count_name, _sight_count)


func set_soft_depth(on: bool) -> void:
	soft_depth = on


## Target signed distance (m) to the explored edge at (x, z), bilinear over the state grid
## (+ inside explored ground, − inside fog; the ring outside the atlas is always fog).
func sdf_at(x: float, z: float) -> float:
	if sdf_grid.size() != GRID * GRID:
		return -99.0
	var fx := clampf((x - GRID_ORIGIN) / CELL - 0.5, 0.0, GRID - 1.001)
	var fz := clampf((z - GRID_ORIGIN) / CELL - 0.5, 0.0, GRID - 1.001)
	var i := int(fx)
	var j := int(fz)
	var u := fx - i
	var v := fz - j
	var a := lerpf(sdf_grid[j * GRID + i], sdf_grid[j * GRID + i + 1], u)
	var b := lerpf(sdf_grid[(j + 1) * GRID + i], sdf_grid[(j + 1) * GRID + i + 1], u)
	return lerpf(a, b, v)


## Displayed clear amount (0..1) at a point, CPU mirror of the shader's state blend.
func displayed_clear(x: float, z: float) -> float:
	var cell := cell_of(x, z)
	if cell.x < 0:
		return 0.0
	var p := state_image.get_pixel(cell.x + GRID_OFFSET, cell.y + GRID_OFFSET)
	return smoothstep(-2.0, 2.0, (lerpf(p.g, p.r, reveal_t) - 0.5) * SDF_RANGE)

## A scene reload while a reveal's distance fields are computing: the job finishes first.
func _exit_tree() -> void:
	if get_tree().process_frame.is_connected(_collect_targets):
		get_tree().process_frame.disconnect(_collect_targets)
	for task: int in _jobs:
		WorkerThreadPool.wait_for_task_completion(task)
	_jobs.clear()
