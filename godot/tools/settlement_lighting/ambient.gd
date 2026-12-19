extends SceneTree
## Read the original, unindexed architecture meshes and save a separate R8
## visibility texture. No materials, vertices or animation channels are edited.
## Run with -- /path/to/temporary/directory export, then run the baker and
## repeat with "pack" instead of "export". See README.md for reproduction.

const OUTPUT := "res://assets/city/surfaces/settlement/ambient.res"
const WIDTH := 2048

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or args[1] not in ["export", "pack"]:
		push_error("Expected staging directory and export or pack")
		quit(1)
		return
	var status := bake(args[0], args[1] == "export")
	await process_frame
	quit(status)

func bake(folder: String, exporting: bool) -> int:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var names: Array = cfg.levelModels.keys()
	names.sort()
	var out: FileAccess
	if exporting:
		out = FileAccess.open(folder.path_join("faces.bin"), FileAccess.WRITE)
		if not out:
			return 2
	var count := 0
	var slots := {}
	var fingerprint := HashingContext.new()
	fingerprint.start(HashingContext.HASH_SHA256)
	for family: String in names:
		for tier in range(1, 6):
			var path: String = cfg.levelModels[family][str(tier)].path
			var root_node: Node3D = load(path).instantiate()
			var mesh: ArrayMesh = root_node.get_node("Architecture").mesh
			root_node.free()
			var offsets := PackedInt32Array()
			var size := 0
			for i in mesh.get_surface_count():
				var n := mesh.surface_get_array_len(i)
				if n < 3 or n % 3 != 0 or mesh.surface_get_array_index_len(i) > 0:
					push_error("Expected a nonindexed triangle list at %s/%s" % [path, i])
					return 3
				offsets.append(count + size)
				size += n
			offsets.append(count + size)
			slots[path.get_file().get_basename()] = offsets
			count += size
			if exporting:
				out.store_32(size)
			var bytes := PackedByteArray()
			bytes.resize(4)
			bytes.encode_u32(0, size)
			fingerprint.update(bytes)
			for attribute: int in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL]:
				for i in mesh.get_surface_count():
					var v: PackedVector3Array = mesh.surface_get_arrays(i)[attribute]
					bytes = v.to_byte_array()
					fingerprint.update(bytes)
					if exporting:
						out.store_buffer(bytes)
	print("Settlement light, models=", slots.size(), " vertices=", count)
	if exporting:
		out.close()
		return 0
	var source_hash := fingerprint.finish().hex_encode()
	if FileAccess.get_sha256(folder.path_join("faces.bin")) != source_hash:
		push_error("Mesh positions or normals changed since export")
		return 4
	var values := FileAccess.get_file_as_bytes(folder.path_join("ambient.bin"))
	if values.size() != count:
		push_error("Expected %s visibility values, found %s" % [count, values.size()])
		return 4
	var height := ceili(float(count) / WIDTH)
	values.resize(WIDTH * height)
	var texture := ImageTexture.create_from_image(Image.create_from_data(WIDTH, height, false, Image.FORMAT_R8, values))
	texture.set_meta(&"surfaces", slots)
	texture.set_meta(&"mesh_sha256", source_hash)
	return ResourceSaver.save(texture, OUTPUT, ResourceSaver.FLAG_COMPRESS)
