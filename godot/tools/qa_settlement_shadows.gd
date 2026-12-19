extends SceneTree
## Check the baked ambient visibility against the ORIGINAL ordered surfaces.
## A reordered face list has the same sizes but would light the wrong vertices.
const Weather = preload("res://src/weathered_surfaces.gd")
const WIDTH := 2048
var checks := 0
var failures := 0
var vertices := 0
var surfaces := 0
var mapped := 0
var verges := 0
var fingerprint := HashingContext.new()

func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures <= 10:
			push_error(why)

func _initialize() -> void:
	call_deferred("run")

func verify(path: String) -> void:
	var name := path.get_file().get_basename()
	var scene: Node3D = load(path).instantiate()
	var arch := scene.get_node("Architecture") as MeshInstance3D
	var mesh := arch.mesh as ArrayMesh
	var mode := arch.cast_shadow
	var aabb := arch.get_aabb()
	var original := scene.find_children("*", "MeshInstance3D", true, false)
	var offsets: PackedInt32Array = Weather.offsets.get(name, PackedInt32Array())
	var size := 0
	check(offsets.size() == mesh.get_surface_count() + 1, name + " visibility slots")
	if offsets.size() != mesh.get_surface_count() + 1:
		scene.free()
		return
	for i in mesh.get_surface_count():
		var n := mesh.surface_get_array_len(i)
		var label := "%s:%d " % [name, i]
		check(n > 0 and n % 3 == 0 and mesh.surface_get_array_index_len(i) <= 0, label + "triangle list")
		check(offsets[i] == vertices + size and offsets[i + 1] - offsets[i] == n, label + "range")
		Weather.prepare_surface(arch, i)
		var active := arch.get_active_material(i)
		Weather.prepare_surface(arch, i)
		check(arch.get_active_material(i) == active, label + "repeated material pass")
		if active is ShaderMaterial:
			mapped += 1
			var mat := active as ShaderMaterial
			var construction := Weather.construction(mat)
			for instance: ShaderMaterial in [mat, construction]:
				check(instance.get_shader_parameter("ambient_map") == Weather.AMBIENT, label + "atlas")
				check(instance.get_shader_parameter("surface_offset") == offsets[i], label + "first texel")
			var pair := [Weather.SURFACE, Weather.CONSTRUCTION]
			if mat.shader == Weather.GROUND:
				verges += 1
				pair = [Weather.GROUND, Weather.GROUND_CONSTRUCTION]
				var width: float = mat.get_shader_parameter("half_width")
				var boundary: Vector4 = mat.get_shader_parameter("boundary")
				var bounds := AABB()
				var points: PackedVector3Array = mesh.surface_get_arrays(i)[Mesh.ARRAY_VERTEX]
				bounds = AABB(points[0], Vector3.ZERO)
				for point in points:
					bounds = bounds.expand(point)
				if width == 0.0:
					check(name.begins_with("MIL-02-") and bounds.size.y >= 1.49, label + "berm")
				elif width < -1.5:
					var surface := -INF
					for v in points:
						if v.y < 0.1:
							surface = maxf(surface, v.y)
					check(name.begins_with("ALT-07-") and is_equal_approx(surface, 0.01), label + " water under pier")
					check((bounds.end.y > 1.25) == (int(name.right(1)) >= 3), label + " elevated washbasin")
					var centre := Vector2(boundary.x, boundary.y)
					var radius := Vector2(boundary.z, boundary.w)
					var water := Rect2(Vector2(bounds.position.x, bounds.position.z), Vector2(bounds.size.x, bounds.size.z))
					check(water.encloses(Rect2(centre - radius * 1.27, radius * 2.54)), label + " water margin")
				else:
					check(bounds.end.y < 0.1, label + "road at grade")
					var rect := Rect2(Vector2(bounds.position.x, bounds.position.z), Vector2(bounds.size.x, bounds.size.z))
					for edge in [Vector2(boundary.x, boundary.y), Vector2(boundary.z, boundary.w)]:
						check(rect.grow(0.05).has_point(edge), label + "lane boundary")
				if name.begins_with("SUP-03-"):
					check(is_equal_approx(width, 1.75) and boundary == Vector4(0, 6.4, 0, -6.4), label + "gate apron")
			check(construction != active and mat.shader == pair[0] and construction.shader == pair[1],
				label + "shared build clock")
		surfaces += 1
		size += n
	# Same binary order as the off-line visibility generator, including the
	# vertex count before each building. Include every unmapped surface too.
	var header := PackedByteArray()
	header.resize(4)
	header.encode_u32(0, size)
	fingerprint.update(header)
	for field: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL]:
		for i in mesh.get_surface_count():
			var values: PackedVector3Array = mesh.surface_get_arrays(i)[field]
			fingerprint.update(values.to_byte_array())
	vertices += size
	check(arch.mesh == mesh and arch.get_aabb() == aabb, name + " mesh or bounds changed")
	check(mode == arch.cast_shadow and mode != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, name + " shadows")
	check(scene.find_children("*", "MeshInstance3D", true, false) == original, name + " duplicate geometry")
	scene.free()

func run() -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var names: Array = cfg.levelModels.keys()
	names.sort()
	fingerprint.start(HashingContext.HASH_SHA256)
	for family: String in names:
		for level in range(1, 6):
			verify(cfg.levelModels[family][str(level)].path)
	var texture := Weather.AMBIENT
	var image := texture.get_image()
	check(texture.get_meta(&"mesh_sha256", "") == fingerprint.finish().hex_encode(), "stale visibility data")
	check(texture.get_width() == WIDTH and texture.get_height() == ceili(float(vertices) / WIDTH), "atlas dimensions")
	check(image != null and image.get_format() == Image.FORMAT_R8 and not image.has_mipmaps(), "atlas format")
	if image:
		var texels := image.get_data()
		check(texels.size() >= vertices and texels.size() < vertices + WIDTH, "atlas length")
		var exposed := false
		var shaded := false
		for i in mini(texels.size(), vertices):
			if texels[i] > 241:
				exposed = true
			elif texels[i] < 76:
				shaded = true
			if exposed and shaded:
				break
		check(exposed and shaded, "missing contact or sky visibility")
	check(Weather.offsets.size() == names.size() * 5 and mapped > 0, "incomplete coverage")
	check(verges == 40, "eight ground finishes per level")
	print(JSON.stringify({"checks":checks, "failures":failures, "levels":Weather.offsets.size(),
		"vertices":vertices, "surfaces":surfaces, "lit_surfaces":mapped}))
	await process_frame
	quit(int(failures > 0))
