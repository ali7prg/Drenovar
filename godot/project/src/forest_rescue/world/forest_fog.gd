extends Node3D
## Fog layer manager (v2): ONE terrain-following shell whose shader draws the cloud deck over unexplored
## forest (forest_fog.gdshader, build 1035 «туман как в Viking Rise»), a 70×70 state texture (the 56×56
## server grid + a 7-cell ring, updated only when the projection changes), a ground
## heightmap and tiling noise textures. All animation is uniforms only (drift, churn, reveal progress): no
## per-frame texture uploads, no particles, alpha overdraw = 1 layer.
##
## The deck's height follows the coverage (a mist layer at the edge, DECK_MAX where the cloud is thick, so
## trees in it are under the deck and veiled like the ground). Per cell the CPU bakes its limit (state B/A,
## fog_tops): capped on the camera-near side of explored ground (the city camera is fixed: a bank H metres
## high hides H·cot(38°) of ground in the view direction, the (-1,-1) cell diagonal) and never falling away
## from the camera faster than the view (the shell never folds over itself: one fog fragment per pixel).
## The tree cull (tree_kept) also reads it: where it is low in dense cloud a crown would stand out.
## The coverage ramp (EDGE_OUT / EDGE_SCALE / WISP_REACH) is shared by the shell, the receivers and
## coverage_range() (the CPU mirror QA reads): explored cell centres stay clear, unexplored ones covered.

signal reveal_finished

const SHADER := preload("res://src/forest_rescue/world/forest_fog.gdshader")
const MapProfile = preload("res://src/map_profile.gd")
const PcGraphics = preload("res://src/pc/pc_graphics.gd")
const COLUMNS := 56
const ROWS := 56
const CELL := 4.0
const ORIGIN := -112.0
const BYTES := 392
const REVEAL_SECONDS := 0.8
const GRID := 70                  # state grid incl. the ring outside the atlas
const GRID_OFFSET := 7
const GRID_ORIGIN := -140.0
const HEIGHT_SIZE := 141          # 2 m samples, including both endpoints
## Uncharted ground ends at ±112. Only when the whole server map is known
## can the decorative woodland outside it be shown to the wide city camera.
const VALLEY_HALF := 218.0
const YARD_MESH_LIMIT := 80.0     # central 4 m squares split through their centre (receiver mirrors this)
const TOWN_HALF := 56.0           # createFogState, in metres. The first unknown centre is a half-cell further.
const LOW_DECK := 0.3             # m over the fog floor (shader's minimum)
const DECK_MAX := 13.5            # m: the deck over thick cloud, above the forest's trees (≤ ~12 m; forest_fog.gdshader)
const TREE_TALL := 12.0           # m: a deck capped lower than this leaves typical crowns standing out of it
const VIEW_DROP := 0.6            # m per m: the steepest the deck may fall away from the camera (the view: 0.78)
const SDF_RANGE := 64.0           # R/G channel: 0.5 + signed distance (m) / SDF_RANGE
const HEIGHT_RANGE := 30.0        # B/A channel scale (m)
const VIEW_SLOPE := 1.28          # cot(38°)
const HEIGHT_LO := -4.0
const HEIGHT_SPAN := 40.0
const LAYERS := [{"name": "FogVolume", "drift": 0.6}]
## Cloud density and deck profile. The final ground/receiver mask (forest_yard.gdshaderinc)
## keeps the feathered edge and all wind lobes on the unknown side of the boundary.
const FRINGE := 1.75              # m, inside the first unexplored cell
const EDGE_OUT := 3.0
const EDGE_SCALE := 8.0
const WISP_REACH := 2.5
const WISP_FLOOR := 2.2           # m: the mist layer's thickness where the fog spills over the edge (deck_height)
const CHURN := 0.02               # 3D puff field evolution (3D-noise depths per second; ~the reference's churn)
## Silver-blue sRGB values under the common FILMIC exposure.
const BODY_COLOR := Color(0.420, 0.474, 0.517)
## What tree parts above the deck fade into (between the body and the thin silver mist).
const MIST_COLOR := Color(0.441, 0.487, 0.525)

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


## Use the same seeded detail on the trails and water before and after a
## return to town. ForestWorld polls noise_ready() before the first upload.
static func detail_texture() -> ImageTexture:
	if _noise_texture == null:
		_finish_noise_task()
		_noise_texture = ImageTexture.create_from_image(_noise_image if _noise_image != null else make_noise_image(256))
	return _noise_texture


static var _dome_texture: ImageTexture
static var _shell_mesh: ArrayMesh
static var _shell_key := ""
const SHELL_KEY := "shell_v10"    # town grade, profile-specific river and ground mist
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
var cap_grid := PackedFloat32Array()   # target deck limit (m) per state cell (fog_tops)
var _uncapped_tops := PackedFloat32Array()
var _yard_caps := PackedFloat32Array()
var _yard_radii := PackedFloat32Array()
var _yard_center := Vector2.INF
var _yard_shape: ImageTexture
var _yard_info := Vector4.ZERO
var _yard_gate_dirs := PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
var _yard_active := false
var valley_confirmed := false
var _valley_open := false
var _town_half := -CELL           # no cutout until the server square is known
static var _town_bits := default_town_bits()
const MORNING_SUN := Vector3(-0.662832, 0.681998, 0.309083)
var _light_dir := MORNING_SUN
var height_texture: ImageTexture   # this fog's height map (the shared one, or a private one: build(…, own))


func _ready() -> void:
	set_process(false)


## own: a private shell and height map (make_prepared(), the edge clouds of a city without the forest layer):
## never the shared cache that the forest layer's fog and its receivers use.
func build(height_fn: Callable, light_dir: Vector3, own := {}) -> void:
	state_image.fill(Color(0, 0, DECK_MAX / HEIGHT_RANGE, DECK_MAX / HEIGHT_RANGE))
	state_texture = ImageTexture.create_from_image(state_image)
	detail_texture()
	if _noise3d == null:
		if _noise3d_images.size() == 24:
			_noise3d = ImageTexture3D.new()
			_noise3d.create(Image.FORMAT_L8, 48, 48, 24, false, _noise3d_images)
		else:
			_noise3d = make_noise_3d(48, 48, 24)
	# A Worker may negotiate a different river and reload Main in this
	# process. Never install a height field prepared for the previous map.
	var key := _surface_key()
	if own.is_empty() and _prepared.get("key", "") != key:
		_prepared = {}
	var source: Dictionary = own if not own.is_empty() else _prepared
	if _dome_texture == null:
		_dome_texture = ImageTexture.create_from_image(source.dome) if source.has("dome") else make_dome_texture(256)
	var shell_mesh: ArrayMesh
	if not own.is_empty():
		shell_mesh = shell_mesh_from(own.shell)
		height_texture = ImageTexture.create_from_image(own.height)
	else:
		if _shell_mesh == null or _shell_key != key:
			_shell_mesh = shell_mesh_from(_prepared.shell) if _prepared.has("shell") else make_shell_mesh(height_fn)
			_height_texture = ImageTexture.create_from_image(_prepared.height) if _prepared.has("height") else make_height_texture(height_fn)
			_shell_key = key
		_prepared = {}
		shell_mesh = _shell_mesh
		height_texture = _height_texture
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.render_priority = 10
	material.set_shader_parameter("state_tex", state_texture)
	material.set_shader_parameter("height_tex", height_texture)
	material.set_shader_parameter("noise_tex", _noise_texture)
	_bind_cloud_light(material)
	material.set_shader_parameter("domain", Vector4(GRID_ORIGIN, GRID_ORIGIN, GRID * CELL, GRID * CELL))
	material.set_shader_parameter("height_range", HEIGHT_RANGE)
	material.set_shader_parameter("height_lo", HEIGHT_LO)
	material.set_shader_parameter("height_span", HEIGHT_SPAN)
	material.set_shader_parameter("drift_speed", 0.0 if reduced_motion else LAYERS[0].drift)
	material.set_shader_parameter("light_dir", light_dir.normalized())
	material.set_shader_parameter("sdf_range", SDF_RANGE)
	material.set_shader_parameter("edge_out", EDGE_OUT)
	material.set_shader_parameter("edge_scale", EDGE_SCALE)
	material.set_shader_parameter("wisp_reach", WISP_REACH)
	material.set_shader_parameter("town_half", _town_half)
	material.set_shader_parameter("valley_half", VALLEY_HALF if _valley_open else 0.0)
	_bind_yard(material)
	_light_dir = light_dir.normalized()
	var shell := MeshInstance3D.new()
	shell.name = LAYERS[0].name
	shell.mesh = shell_mesh
	shell.material_override = material
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.extra_cull_margin = 40.0
	add_child(shell)
	shells.append(shell)
	materials.append(material)


## Both sides of the depth test use the same cloud texture and colour.
## The textures are shared resources, generated only once per process.
func _bind_cloud_light(material: ShaderMaterial) -> void:
	material.set_shader_parameter("noise3d", _noise3d)
	material.set_shader_parameter("dome_tex", _dome_texture)
	material.set_shader_parameter("churn_speed", 0.0 if reduced_motion else CHURN)
	material.set_shader_parameter("body_color", BODY_COLOR)
	material.set_shader_parameter("quality", quality_level())


## Materials that read the fog volume (trees erode/darken under it). Safe to call again.
func set_receivers(list: Array) -> void:
	receivers = list.filter(func(m): return m is ShaderMaterial)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("fog_enabled", true)
		material.set_shader_parameter("fog_state_tex", state_texture)
		material.set_shader_parameter("fog_height_tex", height_texture)
		material.set_shader_parameter("fog_noise_tex", _noise_texture)
		material.set_shader_parameter("fog_domain", Vector4(GRID_ORIGIN, GRID_ORIGIN, GRID * CELL, GRID * CELL))
		material.set_shader_parameter("fog_height_range", HEIGHT_RANGE)
		material.set_shader_parameter("fog_height_lo", HEIGHT_LO)
		material.set_shader_parameter("fog_height_span", HEIGHT_SPAN)
		material.set_shader_parameter("fog_sdf_range", SDF_RANGE)
		material.set_shader_parameter("fog_drift_speed", 0.0 if reduced_motion else LAYERS[0].drift)
		material.set_shader_parameter("fog_edge_out", EDGE_OUT)
		material.set_shader_parameter("fog_edge_scale", EDGE_SCALE)
		material.set_shader_parameter("fog_wisp_reach", WISP_REACH)
		material.set_shader_parameter("fog_town_half", _town_half)
		material.set_shader_parameter("fog_valley_half", VALLEY_HALF if _valley_open else 0.0)
		_bind_yard(material)
		_bind_cloud_light(material)
		material.set_shader_parameter("fog_light_dir", _light_dir)
		material.set_shader_parameter("fog_silhouette", MIST_COLOR)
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


static func _surface_key() -> String:
	return SHELL_KEY + ("_1035" if MapProfile.legacy else "_1036")


## Worker-thread part of build() (pure array / image work; height_fn must be read-only).
static func prepare_build(height_fn: Callable) -> void:
	var key := _surface_key()
	var ready := {}
	if _shell_mesh == null or _shell_key != key:
		ready = _prepare_surface(height_fn)
	if _dome_texture == null:
		ready.dome = make_dome_image(256)
	ready.key = key
	_prepared = ready


## The same work for a private shell (build(…, own)): returned, the shared cache untouched (worker-safe).
static func make_prepared(height_fn: Callable) -> Dictionary:
	var ready := _prepare_surface(height_fn)
	if _dome_texture == null:
		ready.dome = make_dome_image(256)
	return ready


## Shell vertices inside the height map all fall on its 2 m grid. Reuse the
## unquantized floor, avoiding another 13 terrain reads per such vertex.
static func _prepare_surface(height_fn: Callable) -> Dictionary:
	var floor_grid := PackedFloat32Array()
	floor_grid.resize(HEIGHT_SIZE * HEIGHT_SIZE)
	var image := make_height_image(height_fn, floor_grid)
	return {"shell": make_shell_arrays(height_fn, floor_grid), "height": image}


static func make_height_texture(height_fn: Callable) -> ImageTexture:
	return ImageTexture.create_from_image(make_height_image(height_fn))


## R: the smoothed fog floor (the shell, the receivers); G (build 1035): the ground itself, where the view
## ray of a fog pixel lands (its coverage is the coverage of the cell the player sees there); B: the ground
## blurred over ~8 m, where a ray lands instead on a cliff or a gorge wall (the cloud spills softly over the
## edge there: no vertical sheet, no saw-tooth of the 2 m grid along the cliff's silhouette).
static func make_height_image(height_fn: Callable, floor_grid := PackedFloat32Array()) -> Image:
	var n := HEIGHT_SIZE
	var image := Image.create(n, n, false, Image.FORMAT_RGB8)
	var ground := PackedFloat32Array()
	ground.resize(n * n)
	for j in n:
		for i in n:
			ground[j * n + i] = float(height_fn.call(GRID_ORIGIN + i * 2.0, GRID_ORIGIN + j * 2.0))
	var blurred := blur_grid(blur_grid(ground, n, 2), n, 2)
	for j in n:
		for i in n:
			var x := GRID_ORIGIN + i * 2.0
			var z := GRID_ORIGIN + j * 2.0
			var floor_y := smoothed_ground(height_fn, x, z)
			if not floor_grid.is_empty():
				floor_grid[j * n + i] = floor_y
			var v := clampf((floor_y - HEIGHT_LO) / HEIGHT_SPAN, 0.0, 1.0)
			var g := clampf((ground[j * n + i] - HEIGHT_LO) / HEIGHT_SPAN, 0.0, 1.0)
			var b := clampf((blurred[j * n + i] - HEIGHT_LO) / HEIGHT_SPAN, 0.0, 1.0)
			image.set_pixel(i, j, Color(v, g, b, 1.0))
	return image


## Separable box blur of an n×n grid (radius r texels, edges clamped).
static func blur_grid(values: PackedFloat32Array, n: int, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(n * n)
	var out := PackedFloat32Array()
	out.resize(n * n)
	for j in n:
		for i in n:
			var acc := 0.0
			for k in range(-r, r + 1):
				acc += values[j * n + clampi(i + k, 0, n - 1)]
			tmp[j * n + i] = acc / float(2 * r + 1)
	for j in n:
		for i in n:
			var acc := 0.0
			for k in range(-r, r + 1):
				acc += tmp[clampi(j + k, 0, n - 1) * n + i]
			out[j * n + i] = acc / float(2 * r + 1)
	return out


## Terrain-following grid: 4 m inside ±144, 8 m out to ±224, hole over the always-clear town.
static func make_shell_mesh(height_fn: Callable) -> ArrayMesh:
	return shell_mesh_from(make_shell_arrays(height_fn))


static func shell_mesh_from(arrays: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _floor_at(height_fn: Callable, floor_grid: PackedFloat32Array, x: float, z: float) -> float:
	if floor_grid.is_empty() or maxf(absf(x), absf(z)) > -GRID_ORIGIN:
		return smoothed_ground(height_fn, x, z)
	return floor_grid[int((z - GRID_ORIGIN) * 0.5) * HEIGHT_SIZE + int((x - GRID_ORIGIN) * 0.5)]


static func make_shell_arrays(height_fn: Callable, floor_grid := PackedFloat32Array()) -> Array:
	var coords := PackedFloat32Array()
	# Extend beyond the largest camera frustum, even from the pan limits.
	var c := -544.0
	while c <= 544.0001:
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
			vertices[j * n + i] = Vector3(x, _floor_at(height_fn, floor_grid, x, z), z)
			normals[j * n + i] = Vector3.UP
	var indices := PackedInt32Array()
	for j in n - 1:
		for i in n - 1:
			var x0 := coords[i]
			var x1 := coords[i + 1]
			var z0 := coords[j]
			var z1 := coords[j + 1]
			# Ground mist lies at most 22 m from the frontier, outside ±34 m.
			if maxf(absf(x0), absf(x1)) <= 32.0 and maxf(absf(z0), absf(z1)) <= 32.0:
				continue
			var a := j * n + i
			# A single 4 m diagonal can bridge a steep verge at the palisade.
			# Add its 2 m centre, keeping all shared edges intact (no T-junctions).
			var x := (x0 + x1) * 0.5
			var z := (z0 + z1) * 0.5
			if maxf(absf(x), absf(z)) < YARD_MESH_LIMIT:
				var m := vertices.size()
				vertices.append(Vector3(x, _floor_at(height_fn, floor_grid, x, z), z))
				normals.append(Vector3.UP)
				indices.append_array(PackedInt32Array([a, a + 1, m, a + 1, a + n + 1, m,
					a + n + 1, a + n, m, a + n, a, m]))
				continue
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


# A 392-byte grid has 523 base64 symbols and one padding character. Reject malformed input
# before passing it to Marshalls, which reports a decoder error to the engine on invalid data.
static var _fog_encoding := RegEx.create_from_string("\\A[A-Za-z0-9+/]{523}=\\z")


static func decode_base64(text: String) -> PackedByteArray:
	if _fog_encoding.search(text) == null:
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
	var z := -TOWN_HALF + CELL * 0.5
	while z < TOWN_HALF:
		var x := -TOWN_HALF + CELL * 0.5
		while x < TOWN_HALF:
			var cell := cell_of(x, z)
			set_bit(bytes, cell.x, cell.y)
			x += CELL
		z += CELL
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


## A row of server terrain cells fits in one signed 64-bit integer.
const ROW_MASK := (1 << COLUMNS) - 1

static func _fog_row(bits: PackedByteArray, row: int) -> int:
	var pos := row * 7
	return bits.decode_u32(pos) | (bits.decode_u16(pos + 4) << 32) | (bits[pos + 6] << 48)


## Dilation by a two-cell diamond, used for both halves of a morphological
## closing. This acts on the 56 rows at checkpoints, never on camera frames.
static func _expand_rows(rows: PackedInt64Array) -> PackedInt64Array:
	var out := PackedInt64Array()
	out.resize(ROWS)
	for i in ROWS:
		var mid := rows[i]
		var sides := (rows[i - 1] if i > 0 else 0) | (rows[i + 1] if i + 1 < ROWS else 0)
		var ends := (rows[i - 2] if i > 1 else 0) | (rows[i + 2] if i + 2 < ROWS else 0)
		var band := mid | sides
		out[i] = (ends | band | (band << 1) | (band >> 1) | (mid << 2) | (mid >> 2)) & ROW_MASK
	return out


## Only landscape can fill a gap between overlapping exploration discs. Preserve
## every unseen trail, task and landmark plus a buffer. No changes to server
## bits, fog_cleared_at, actors, targeting or the provisional lead of a move.
static func scenery_gaps(bits: PackedByteArray, protected: PackedByteArray) -> PackedByteArray:
	if bits.size() != BYTES or protected.size() != BYTES:
		return PackedByteArray()
	var visible := PackedInt64Array()
	var blocked := PackedInt64Array()
	visible.resize(ROWS)
	blocked.resize(ROWS)
	for i in ROWS:
		visible[i] = _fog_row(bits, i)
		blocked[i] = _fog_row(protected, i) & ~visible[i]
	var expanded := _expand_rows(visible)
	for i in ROWS:
		expanded[i] = ROW_MASK ^ expanded[i]
	var exterior := _expand_rows(expanded)
	var keep := _expand_rows(blocked)
	var result := PackedByteArray()
	result.resize(BYTES)
	# A missing neighbour at the atlas boundary is never considered explored.
	for i in range(2, ROWS - 2):
		var gap := ~(visible[i] | exterior[i] | keep[i]) & ((ROW_MASK >> 2) & ~3)
		for j in 7:
			result[i * 7 + j] = (gap >> (j * 8)) & 255
	return result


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


## Deck limits (m) for the 70×70 state grid (state B/A): the deck the coverage asks for (deck_height of the
## coverage without wisps), capped on the camera-near side of explored ground (the view crosses the ground
## toward (-X, -Z) = cell diagonal (-1, -1): a bank there never hides the explored ground behind it), then
## limited so that, going away from the camera, it never drops faster than VIEW_DROP m per m (less than the
## view's own 0.78): the shell never folds over itself on screen (one fog fragment per pixel).
static func fog_tops(bits: PackedByteArray, sdf: PackedFloat32Array) -> PackedFloat32Array:
	var n := GRID
	var clear := PackedByteArray()
	clear.resize(n * n)
	for row in ROWS:
		for column in COLUMNS:
			if bit(bits, column, row):
				clear[(row + GRID_OFFSET) * n + column + GRID_OFFSET] = 1
	return deck_limits(sdf, clear)


static func deck_limits(sdf: PackedFloat32Array, clear: PackedByteArray) -> PackedFloat32Array:
	var n := GRID
	var tops := PackedFloat32Array()
	tops.resize(n * n)
	for row in n:
		for column in n:
			var k := row * n + column
			var top := deck_height(edge_cover(sdf[k], 0.5))
			if clear.size() == n * n and clear[k] == 0:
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
	_limit_drop(tops)
	return tops


static func _limit_drop(tops: PackedFloat32Array) -> void:
	var n := GRID
	# far (−X, −Z: lower indices) to near: a cell may stand at most VIEW_DROP × its distance along the view
	# above each farther neighbour
	var drop_diag := CELL * 1.41421 * VIEW_DROP
	var drop_axis := CELL * 0.70711 * VIEW_DROP
	for row in n:
		for column in n:
			var k := row * n + column
			var h := tops[k]
			if column > 0:
				h = minf(h, tops[k - 1] + drop_axis)
			if row > 0:
				h = minf(h, tops[k - n] + drop_axis)
				if column > 0:
					h = minf(h, tops[k - n - 1] + drop_diag)
			tops[k] = h


## A high deck can cover a tower even if its foot is clear: the ray lands several metres
## behind its roof. Lower just the shell at the actual wall (including bulges around a
## garrison). Depth testing then puts the wall in front. No map cells are revealed.
func _bind_yard(material: ShaderMaterial) -> void:
	material.set_shader_parameter("fog_yard_info", _yard_info)
	material.set_shader_parameter("fog_yard_tex", _yard_shape)
	material.set_shader_parameter("fog_gate_dirs", _yard_gate_dirs)


static func _encode_yard(radii: PackedFloat32Array) -> Image:
	var data := PackedByteArray()
	var n := radii.size()
	data.resize(2 * (n + 1))
	for i in range(n + 1):
		var r := radii[i % n]
		data[i * 2] = floori(r)
		data[i * 2 + 1] = roundi((r - floorf(r)) * 255.0)
	return Image.create_from_data(n + 1, 1, false, Image.FORMAT_RG8, data)


## The wall can change without a fog revision, or while the new target is still on a worker.
func set_yard(walls) -> void:
	var active: bool = walls.visible and not walls.radii.is_empty()
	var directions := PackedVector2Array()
	directions.resize(4)
	if active and "gates" in walls:
		for i in mini(4, walls.gates.size()):
			var gate: Vector2 = walls.wall_point(walls.gates[i])
			directions[i] = (gate - walls.center).normalized()
	if _yard_active == active and _yard_center == walls.center and _yard_radii == walls.radii and _yard_gate_dirs == directions:
		return
	_yard_gate_dirs = directions
	_yard_center = walls.center
	_yard_radii = walls.radii.duplicate()
	_yard_active = active
	_yard_info = Vector4.ZERO
	if active:
		var shape := _encode_yard(_yard_radii)
		if _yard_shape == null or _yard_shape.get_width() != shape.get_width():
			_yard_shape = ImageTexture.create_from_image(shape)
		else:
			_yard_shape.update(shape)
		var bound := 0.0
		for r in _yard_radii:
			bound = maxf(bound, r)
		_yard_info = Vector4(_yard_center.x, _yard_center.y, bound + 2.0, _yard_radii.size())
	for material in materials:
		_bind_yard(material)
	for material: ShaderMaterial in receivers:
		_bind_yard(material)
	_yard_caps.resize(GRID * GRID)
	_yard_caps.fill(DECK_MAX)
	for i in _yard_radii.size():
		var p: Vector2 = walls.wall_point(i)
		# Two cells each side cover towers, the 4 m shell triangles and their bilinear
		# samples. The inner shell is already absent in the middle of the town.
		var c := floori((p.x - GRID_ORIGIN) / CELL)
		var r := floori((p.y - GRID_ORIGIN) / CELL)
		for row in range(maxi(0, r - 2), mini(GRID, r + 3)):
			for col in range(maxi(0, c - 2), mini(GRID, c + 3)):
				_yard_caps[row * GRID + col] = LOW_DECK
	_limit_drop(_yard_caps)
	if _uncapped_tops.is_empty():
		return
	# Apply a replan immediately, preserving both distance fields and the reveal clock.
	var data := state_image.get_data()
	var changed := false
	for k in GRID * GRID:
		var h := minf(_uncapped_tops[k], _yard_caps[k])
		if h == cap_grid[k]:
			continue
		changed = true
		cap_grid[k] = h
		var o := k * 4
		data[o + 2] = int(h / HEIGHT_RANGE * 255.0)
		data[o + 3] = mini(data[o + 3], data[o + 2]) if revealing else data[o + 2]
	if changed:
		state_image.set_data(GRID, GRID, false, Image.FORMAT_RGBA8, data)
		state_texture.update(state_image)


## Only the permanently explored town can reject wind and cliff spill. A partial or
## legacy projection with missing cells must still show fog over unknown ground.
func _sync_town(bits: PackedByteArray) -> void:
	var half := TOWN_HALF
	for i in BYTES:
		if (bits[i] & _town_bits[i]) != _town_bits[i]:
			half = -CELL
			break
	if half == _town_half:
		return
	_town_half = half
	for material in materials:
		material.set_shader_parameter("town_half", half)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("fog_town_half", half)


## GDScript mirror of forest_fog.gdshader deck_height().
static func deck_height(c: float) -> float:
	return lerpf(0.3, WISP_FLOOR, smoothstep(0.0, 0.06, c)) + (DECK_MAX - WISP_FLOOR) * smoothstep(0.08, 0.7, c)


## The mask that drives the clouds can include small scenery gaps and a
## temporary strip ahead of the horse. Check the original server projection
## as well, so neither can lift the outer bank on a partially explored map.
func confirm_valley(confirmed: PackedByteArray, unlocked: bool) -> void:
	valley_confirmed = unlocked and confirmed.size() == BYTES and confirmed.count(255) == BYTES


func valley_open() -> bool:
	return _valley_open


func _set_valley(open: bool) -> void:
	if _valley_open == open:
		return
	_valley_open = open
	for material in materials:
		material.set_shader_parameter("valley_half", VALLEY_HALF if open else 0.0)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("fog_valley_half", VALLEY_HALF if open else 0.0)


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
	refresh_quality()
	_target_serial += 1
	var serial := _target_serial
	if ((animate and target_bits.size() == BYTES) or threaded_snap) and is_inside_tree():
		# Keep the main thread drawing, but never suspend a coroutine that
		# owns the fog script across scene replacement. Only the worker
		# writes the result until _collect_targets has joined its task.
		var result := {}
		var task := WorkerThreadPool.add_task(func() -> void:
			result.sdf = signed_distance(bits)
			result.tops = fog_tops(bits, result.sdf))
		_jobs[task] = { "serial": serial, "bits": bits, "anchors": anchors,
			"animate": animate, "seconds": seconds, "result": result }
		if not get_tree().process_frame.is_connected(_collect_targets):
			get_tree().process_frame.connect(_collect_targets)
		return
	var sdf := signed_distance(bits)
	_apply_target(serial, bits, anchors, animate, seconds, fog_tops(bits, sdf), sdf)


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
	_sync_town(bits)
	_set_valley(valley_confirmed and bits.count(255) == BYTES)
	if _valley_open:
		# The new rim lies beyond every texel. The shader extends this
		# distance analytically while G/A still carry the old reveal state.
		sdf.fill(SDF_RANGE * 0.5)
		tops.fill(LOW_DECK)
	sdf_grid = sdf
	_uncapped_tops = tops
	cap_grid = tops.duplicate()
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
			if not _yard_caps.is_empty():
				cap_grid[cell] = minf(tops[cell], _yard_caps[cell])
			var target_top := clampi(int(cap_grid[cell] / HEIGHT_RANGE * 255.0), 0, 255)
			var start := target
			var start_top := target_top
			# A later checkpoint may arrive before the previous dissolve ends. Pin
			# all already discovered cells clear in both channels of the new transition.
			if not first and animate and not (after and before):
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


## Build 1035 (src/fog/edge_clouds.gd): a fixed target from a signed distance function (m, + clear) over
## the state grid instead of the server's cells — the clouds at the edge of a city drawn without the forest
## layer. No reveal, no anchors; deck limits as fog_tops() (no explored cells to cap for).
func set_target_sdf(sdf_fn: Callable) -> void:
	valley_confirmed = false
	_set_valley(false)
	_target_serial += 1
	var sdf := PackedFloat32Array()
	sdf.resize(GRID * GRID)
	var data := state_image.get_data()
	for row in GRID:
		for column in GRID:
			var cell := row * GRID + column
			var d: float = sdf_fn.call(GRID_ORIGIN + (column + 0.5) * CELL, GRID_ORIGIN + (row + 0.5) * CELL)
			# the outermost ring stands for everything beyond the texture (clamped): deep cloud
			if row == 0 or column == 0 or row == GRID - 1 or column == GRID - 1:
				d = minf(d, -SDF_RANGE * 0.5)
			sdf[cell] = d
	var tops := deck_limits(sdf, PackedByteArray())
	for cell in GRID * GRID:
		var o := cell * 4
		data[o] = clampi(int((0.5 + sdf[cell] / SDF_RANGE) * 255.0), 0, 255)
		data[o + 1] = data[o]
		data[o + 2] = clampi(int(tops[cell] / HEIGHT_RANGE * 255.0), 0, 255)
		data[o + 3] = data[o + 2]
	state_image.set_data(GRID, GRID, false, Image.FORMAT_RGBA8, data)
	state_texture.update(state_image)
	sdf_grid = sdf
	cap_grid = tops
	target_bits = PackedByteArray()
	target_bits.resize(BYTES)
	target_bits.fill(255)
	reveal_t = 1.0
	revealing = false
	_push_reveal()
	_applied_serial = _target_serial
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
	# A background calculation may still be queued. Change only the main-thread
	# animation request, never wait for the worker or touch its result here.
	for work: Dictionary in _jobs.values():
		if work.serial == _target_serial:
			work.animate = false
	if revealing:
		reveal_t = 1.0
		_process(0.0)


func set_reduced_motion(on: bool) -> void:
	reduced_motion = on
	if on:
		finish_now()
	for material in materials:
		material.set_shader_parameter("drift_speed", 0.0 if on else LAYERS[0].drift)
		material.set_shader_parameter("churn_speed", 0.0 if on else CHURN)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("fog_drift_speed", 0.0 if on else LAYERS[0].drift)
		material.set_shader_parameter("churn_speed", 0.0 if on else CHURN)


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
## (+ inside explored ground, − inside fog). The final rim lies outside the atlas.
func sdf_at(x: float, z: float) -> float:
	if _valley_open:
		return clampf(VALLEY_HALF - maxf(absf(x), absf(z)), -SDF_RANGE * 0.5, SDF_RANGE * 0.5)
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


## CPU mirror of the shader's coverage ramp at (x, z) for the target state: Vector3(least, middle, most)
## coverage the wisps allow (0 clear … 1 opaque). A fog pixel shows the coverage of the ground point it
## looks at (plus any bank in front of it); qa_fog_1035 reads the real thing through the shader's debug view.
func coverage_range(x: float, z: float) -> Vector3:
	var d := sdf_at(x, z)
	if d >= 0.0:
		return Vector3.ZERO
	var depth := -d
	if depth < CELL and sdf_grid.size() == GRID * GRID:
		var pos := (Vector2(x, z) - Vector2.ONE * GRID_ORIGIN) / CELL
		var base := Vector2i((pos - Vector2.ONE * 0.5).floor())
		for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			var tile: Vector2i = base + offset
			var k := clampi(tile.y, 0, GRID - 1) * GRID + clampi(tile.x, 0, GRID - 1)
			var edge := ((pos - Vector2(tile) - Vector2.ONE * 0.5).abs() - Vector2.ONE * 0.5).max(Vector2.ZERO)
			depth = minf(depth, edge.length() * CELL + maxf(0.0, -sdf_grid[k]))
	var outside := smoothstep(_town_half, _town_half + CELL * 0.5, maxf(absf(x), absf(z)))
	outside *= smoothstep(0.0, FRINGE, depth)
	if outside > 0.0 and _town_half > 0.0 and _yard_active:
		var delta := Vector2(x, z) - _yard_center
		var n := _yard_radii.size()
		var f := fposmod(delta.angle(), TAU) / TAU * n
		var i := floori(f) % n
		var radius := lerpf(_yard_radii[i], _yard_radii[(i + 1) % n], f - floorf(f))
		outside *= smoothstep(0.60, 1.75, delta.length() - radius)
	return Vector3(edge_cover(d, 0.0), edge_cover(d, 0.5), edge_cover(d, 1.0)) * outside


static func edge_cover(sdf: float, wisp: float) -> float:
	var x := maxf(EDGE_OUT - sdf + wisp * WISP_REACH, 0.0) / EDGE_SCALE
	return 1.0 - exp(-pow(x, 1.6))


## Shader quality: 0 (one bank sample, no churn tap) where the processor draws the frames (a PC on «light»:
## a software rasterizer or a weak card the Auto governor stepped down); 1 everywhere else.
static func quality_level() -> int:
	return 0 if PcGraphics.active and PcGraphics.level == "light" else 1


## Re-reads the quality (the PC «Auto» governor can step down to «light» during play).
func refresh_quality() -> void:
	var q := quality_level()
	for material in materials:
		material.set_shader_parameter("quality", q)
	for material: ShaderMaterial in receivers:
		material.set_shader_parameter("quality", q)


## Target deck limit (m) at (x, z), bilinear over the state grid (fog_tops).
func cap_at(x: float, z: float) -> float:
	if _valley_open:
		return lerpf(LOW_DECK, DECK_MAX, smoothstep(VALLEY_HALF - 8.0, VALLEY_HALF + 16.0, maxf(absf(x), absf(z))))
	if cap_grid.size() != GRID * GRID:
		return DECK_MAX
	var fx := clampf((x - GRID_ORIGIN) / CELL - 0.5, 0.0, GRID - 1.001)
	var fz := clampf((z - GRID_ORIGIN) / CELL - 0.5, 0.0, GRID - 1.001)
	var i := int(fx)
	var j := int(fz)
	var a := lerpf(cap_grid[j * GRID + i], cap_grid[j * GRID + i + 1], fx - i)
	var b := lerpf(cap_grid[(j + 1) * GRID + i], cap_grid[(j + 1) * GRID + i + 1], fx - i)
	return lerpf(a, b, fz - j)


## The canopy fog cull (ForestWorld): a tree is drawn on explored ground and in the cloud's translucent
## band (`band` m deep), except where the cloud is already dense (coverage ≥ 0.6 without wisps) just in
## front of explored ground (the camera-near cap is below a crown there): its crown is seen against that
## explored ground and would be veiled like it, a lone tree on the cloud. Elsewhere a tree under the deck
## is veiled by the shell like the ground around it on screen.
func tree_kept(x: float, z: float, band: float) -> bool:
	var d := sdf_at(x, z)
	if d < -band:
		return false
	return d >= 0.0 or edge_cover(d, 0.0) < 0.6 or cap_at(x, z) >= TREE_TALL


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
