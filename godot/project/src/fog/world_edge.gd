extends RefCounted
## A continuous cloud bank at the world map's cut edge. Outside the heightfield the
## shore texture clamps, so a water plane alone shows columns of foam beyond the cliffs.
## Match the actual triangles over the last 12.5 metres, then carry the edge out beyond
## every view. The camera can be *outside* the map looking back at the land.
## One static draw, no collisions, height queries during play, screen copies or depth reads.

const SHADER = preload("res://src/fog/world_edge.gdshader")
const HALF := Vector2i(120, 96)
const STEP := 1.25
const WATER := 1.13
const BAND := 10
const OUTSIDE := [8.0, 26.0, 60.0, 160.0, 2000.0]
static var _noise: ImageTexture
static var _puffs: ImageTexture


static func build(stage: Node3D) -> void:
	# The next map may be prewarming while the player scrolls. Prepare CPU data
	# away from the main thread; publish the complete bank once, before activation.
	var tree := stage.get_tree()
	var heights: PackedFloat32Array = stage.world_heights
	var result := {}
	var work := _prepare.bind(heights, _noise == null, result)
	var task := WorkerThreadPool.add_task(work, false, "world edge clouds")
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	if not is_instance_valid(stage) or not stage.is_inside_tree():
		return
	if _noise == null:
		_noise = ImageTexture.create_from_image(result.mass)
		_puffs = ImageTexture.create_from_image(result.puff)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, result.arrays)
	var bank := MeshInstance3D.new()
	bank.name = "WorldEdgeClouds"
	bank.mesh = mesh
	bank.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("billows", _noise)
	material.set_shader_parameter("puffs", _puffs)
	material.set_shader_parameter("half_map", Vector2(HALF) * STEP)
	# The clouds go behind transparent scenery and units. Keep the deck still for reduced motion.
	material.render_priority = -100
	bank.material_override = material
	stage.add_child(bank)


static func _prepare(heights: PackedFloat32Array, make_noise: bool, result: Dictionary) -> void:
	result.arrays = _shell(heights)
	if not make_noise:
		return
	# Tileable billows, lit in the shader. Native noise generation once, mipmapped for the overview.
	var noise := FastNoiseLite.new()
	noise.seed = 1701
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 6.0 / 128.0
	noise.fractal_octaves = 3
	var image := noise.get_seamless_image(128, 128, false, false, 0.15, true)
	image.generate_mipmaps()
	result.mass = image
	noise.noise_type = FastNoiseLite.TYPE_CELLULAR
	noise.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
	noise.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	image = noise.get_seamless_image(128, 128, true, false, 0.15, true)
	image.generate_mipmaps()
	result.puff = image


static func _coordinate(cell: int, half_span: int) -> float:
	var beyond := absi(cell) - half_span
	return STEP * cell if beyond <= 0 else signi(cell) * (STEP * half_span + float(OUTSIDE[beyond - 1]))


static func _shell(heights: PackedFloat32Array) -> Array:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var span := HALF + Vector2i.ONE * OUTSIDE.size()
	var stride := span.x * 2 + 1
	var lookup := PackedInt32Array()
	lookup.resize(stride * (span.y * 2 + 1))
	for j in range(-span.y, span.y + 1):
		var z := _coordinate(j, HALF.y)
		var row := (clampi(j, -HALF.y, HALF.y) + HALF.y) * (HALF.x * 2 + 1)
		for i in range(-span.x, span.x + 1):
			if absi(j) < HALF.y - BAND and absi(i) < HALF.x - BAND:
				continue
			var x := _coordinate(i, HALF.x)
			var y := maxf(WATER, heights[row + clampi(i, -HALF.x, HALF.x) + HALF.x])
			var outside := maxf(absf(x) - HALF.x * STEP, absf(z) - HALF.y * STEP)
			var k := (j + span.y) * stride + i + span.x
			lookup[k] = vertices.size()
			vertices.append(Vector3(x, lerpf(y + 0.35, 4.0, smoothstep(0.0, 60.0, outside)), z))
			if i == -span.x or j == -span.y:
				continue
			if i > -HALF.x + BAND and i <= HALF.x - BAND and j > -HALF.y + BAND and j <= HALF.y - BAND:
				continue
			# Same diagonal as Landscape.terrain_y. Reuse vertices across rows, including the corners.
			indices.append(lookup[k - stride - 1])
			indices.append(lookup[k - stride])
			indices.append(lookup[k - 1])
			indices.append(lookup[k - 1])
			indices.append(lookup[k - stride])
			indices.append(lookup[k])
	# On a steep downhill, a grazing ray can pass through a transparent wisp, miss
	# the ground by centimetres and slip under the bank. Close the inner face of
	# the cut down to the water. Walk clockwise to make these faces point inward.
	var border := PackedInt32Array()
	var corner := (span.y - HALF.y) * stride + span.x - HALF.x
	for i in HALF.x * 2:
		border.append(lookup[corner + i])
	for j in HALF.y * 2:
		border.append(lookup[corner + HALF.x * 2 + j * stride])
	for i in HALF.x * 2:
		border.append(lookup[corner + HALF.y * 2 * stride + HALF.x * 2 - i])
	for j in HALF.y * 2:
		border.append(lookup[corner + (HALF.y * 2 - j) * stride])
	# Draw the inner face first, behind any billows in front of it.
	var skirt := PackedInt32Array()
	var start := vertices.size()
	for i in border.size():
		var v := vertices[border[i]]
		vertices.append(Vector3(v.x, WATER, v.z))
		var j := (i + 1) % border.size()
		skirt.append_array(PackedInt32Array([border[i], border[j], start + i, start + i, border[j], start + j]))
	skirt.append_array(indices)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = skirt
	return arrays
