extends RefCounted
## Forest kit loader. Picks up kit GLBs automatically when the asset agents deliver them:
##   res://assets/forest_rescue/forest/forest_kit.json  (if present: explicit species → files)
##   res://assets/forest_rescue/forest/<asset_id>*.glb   (fallback discovery by file name)
## Inside a GLB, meshes named *_LOD0/_LOD1/_LOD2 (optionally *_v1.._v3_*) give variants/LODs.
## Vertex colours (COLOR_0): A = ambient occlusion (R/G/B were wind channels; build 1035: nothing sways).
## Solid props retain normal/roughness maps. Foliage and actors keep painted light with k from
## <asset>.meta.json paintedLightMix (lf_foliage_vol 0.5); meshes keep their authored real-metre
## size (meta heightM/footprintM) — the world layer scales instances, it never normalises.
## A species that is missing falls back to a clearly logged legacy stand-in so the layout is
## still visible; kit_status() reports exactly what is missing.

const KIT_DIR := "res://assets/forest_rescue/forest/"
const KIT_JSON := KIT_DIR + "forest_kit.json"
## P2.7b: the kit fallen trunk's unseen faces were mirrored "camo" strips; this copy of its atlas carries real
## painted bark / moss from the trunk's own painted side, tiled along the log without mirroring (the vendor
## file stays unchanged; forest_rescue/qa/ingame/integration: look_trunk12).
const FALLEN_BARK_V2 := KIT_DIR + "lf_bark_fallen_v2_c.jpg"
const SURFACE := preload("res://src/forest_rescue/world/forest_surface.gdshader")
const WIND_SHADER := preload("res://src/forest_rescue/world/forest_wind.gdshader")
const CUTOUT_SHADER := preload("res://src/forest_rescue/world/forest_wind_cutout.gdshader")
const VOLUME_LIGHT_MIX := 0.5            # lf_foliage_vol (forest_kit.json "shading")
## Close-zoom foliage (zoom 24–30: mechanism UI, battles): the leaf-card atlas is never sampled finer than this
## mip (forest_painted.gdshaderinc foliage_min_lod), so bushes and young crowns read as clean painted clusters;
## zoom 68 / 120 already sample coarser mips (unchanged).
const FOLIAGE_MIN_LOD := 0.65
const DEFAULT_LIGHT_MIX := 0.3

## Legacy stand-ins (game.json model keys / cityDetails keys), used only when a kit asset is absent.
const LEGACY_TREES := {
	"lf_env_golden_oak": ["tree3", "tree4", "tree5"],
	"lf_env_dark_pine": ["tree0", "tree1", "tree2"],
	"lf_env_birch": ["tree1", "tree0", "tree2"],
	"lf_env_willow": ["tree4", "tree5", "tree3"],
	"lf_env_hollow_oak": ["tree5", "tree3", "tree4"],
}
const LEGACY_UNDERSTORY := {
	"fern": ["fern"], "reed": ["tall_reeds"], "bramble": ["berry_bush", "round_bush"],
	"rock": ["mossy_rocks"], "trunk": ["fallen_branches"], "stump": ["tree_stump"],
}

static var _cache: Dictionary = {}      # asset key -> entry (shared across scene rebuilds)
static var _kit_json: Dictionary = {}
static var _kit_json_mtime := -1

var data: Dictionary                    # game.json (for legacy stand-ins)
var _scene_meshes := {}                  # retains the current landscape material only for this kit
var scenery_material: Material          # landscape material for legacy city details
var missing: Dictionary = {}            # asset id -> reason
var loaded: Dictionary = {}             # asset id -> source path
static var materials: Array = []         # every painted kit ShaderMaterial (forest instances)
static var fog_receivers: Array = []     # every painted ShaderMaterial (fog-aware mist fade/silhouettes)
static var light_dir := Vector3(0.45, 0.74, 0.5)   # direction TO the sun (set by ForestWorld)
## Layout pass 3 (art/01): the kit vegetation and rocks (crowns, bark, rocks) are lit from the screen's upper
## left; landmarks, camps, cages, mechanisms and actors keep `light_dir` (their textures carry the painting's
## own light). Set by ForestWorld; null-vector = use light_dir.
static var crown_light_dir := Vector3.ZERO
const CROWN_LIGHT_PREFIXES := ["lf_bark", "lf_foliage", "lf_rock"]
static var _metas: Dictionary = {}


func _init(game_data: Dictionary, legacy_detail_material: Material) -> void:
	data = game_data
	scenery_material = legacy_detail_material


static func clear_cache() -> void:
	_cache.clear()
	_kit_json.clear()
	_kit_json_mtime = -1
	_metas.clear()


## <asset_id>.meta.json (cached): paintedLightMix, heroScale, recommendedScale, variants{heightM, footprintM}.
static func meta(asset_id: String) -> Dictionary:
	if _metas.has(asset_id):
		return _metas[asset_id]
	var path := KIT_DIR + asset_id + ".meta.json"
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	_metas[asset_id] = parsed if parsed is Dictionary else {}
	return _metas[asset_id]


static func light_mix(asset_id: String) -> float:
	return float(meta(asset_id).get("paintedLightMix", DEFAULT_LIGHT_MIX))


func kit_status() -> Dictionary:
	return {"loaded": loaded.duplicate(), "missing": missing.duplicate(), "kitJson": FileAccess.file_exists(KIT_JSON)}


## Golden-oak meshes re-textured with the baked green-broadleaf atlas copy (palette zoning,
## tools/bake_green_oak_atlas.py; no runtime tint).
const GREEN_OAK_ID := "lf_env_golden_oak_green"
const GREEN_ATLAS := KIT_DIR + "lf_foliage_atlas_green.png"
static var _green_materials: Dictionary = {}


func _green_oak() -> Dictionary:
	var key := "tree:" + GREEN_OAK_ID
	if _cache.has(key):
		_note(GREEN_OAK_ID, _cache[key])
		return _cache[key]
	var base := tree_asset("lf_env_golden_oak")
	if not base.get("kit", false) or not ResourceLoader.exists(GREEN_ATLAS):
		return base
	var atlas: Texture2D = load(GREEN_ATLAS)
	var result: Dictionary = base.duplicate()
	result.variants = []
	result.source = String(base.source) + " + lf_foliage_atlas_green.png"
	for entry: Dictionary in base.variants:
		var copy := entry.duplicate()
		var lods: Array = []
		for mesh: Mesh in entry.lods:
			lods.append(_retextured(mesh, atlas))
		copy.lods = lods
		result.variants.append(copy)
	_cache[key] = result
	_note(GREEN_OAK_ID, result)
	return result


static func _retextured(mesh: Mesh, atlas: Texture2D) -> Mesh:
	var copy: ArrayMesh = mesh.duplicate()
	for s in copy.get_surface_count():
		var material := copy.surface_get_material(s)
		if material is ShaderMaterial and String(material.resource_name).to_lower().contains("foliage"):
			var id := material.get_instance_id()
			if not _green_materials.has(id):
				var green: ShaderMaterial = material.duplicate()
				green.set_shader_parameter("albedo_texture", atlas)
				_green_materials[id] = green
				materials.append(green)
				fog_receivers.append(green)
			copy.surface_set_material(s, _green_materials[id])
	return copy


## Returns {variants: [{lods: [Mesh, Mesh, Mesh], tris: [int,int,int], height: float, source}], kit: bool}
func tree_asset(asset_id: String) -> Dictionary:
	if asset_id == GREEN_OAK_ID:
		return _green_oak()
	var key := "tree:" + asset_id
	if _cache.has(key) and (_cache[key].kit or not _kit_available(asset_id)):
		_note(asset_id, _cache[key])
		return _cache[key]
	var entry := _load_kit(asset_id)
	if entry.is_empty():
		entry = _legacy_tree(asset_id)
	_cache[key] = entry
	_note(asset_id, entry)
	return entry


## The mossy rock GLB is large enough to stall a pan on the first
## distant grove. Use the regular kit lookup, keep the scenes through
## conversion, and match every request even if the player leaves.
func prepare_understory(kind: String, asset_id: String, next_frame: Callable) -> bool:
	if _cache.has("under:" + kind):
		return true
	var held: Array[Resource] = []
	for path in _kit_files(asset_id):
		if ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
			continue
		while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			if not await next_frame.call():
				ResourceLoader.load_threaded_get(path)
				return false
		held.append(ResourceLoader.load_threaded_get(path))
	understory_asset(kind, asset_id)
	return true


func understory_asset(kind: String, asset_id: String) -> Dictionary:
	var key := "under:" + kind
	if _cache.has(key) and (_cache[key].kit or not _kit_available(asset_id)):
		_note(asset_id + "#" + kind, _cache[key])
		return _cache[key]
	var entry := _load_kit(asset_id)
	if not entry.is_empty():
		# Named variants (reed_v1, fern_v2 …): keep the ones matching the requested kind.
		var matching: Array = entry.variants.filter(func(v): return String(v.get("name", "")).begins_with(kind))
		if not matching.is_empty():
			entry = entry.duplicate()
			entry.variants = matching
	if entry.is_empty():
		entry = _legacy_detail(kind)
	_cache[key] = entry
	_note(asset_id + "#" + kind, entry)
	return entry


## Legacy stump for felled resource trees (not a tree model).
func stump_asset() -> Dictionary:
	var kit := _load_kit("lf_env_stump")
	if not kit.is_empty():
		return kit
	return _legacy_detail("stump")


func _note(asset_id: String, entry: Dictionary) -> void:
	if entry.get("kit", false):
		loaded[asset_id] = entry.get("source", "")
		missing.erase(asset_id)
	else:
		missing[asset_id] = "kit GLB not delivered yet → legacy stand-in " + str(entry.get("source", ""))


func _kit_available(asset_id: String) -> bool:
	return not _kit_files(asset_id).is_empty()


func _read_kit_json() -> Dictionary:
	if not FileAccess.file_exists(KIT_JSON):
		return {}
	var mtime := FileAccess.get_modified_time(KIT_JSON)
	if mtime != _kit_json_mtime:
		_kit_json_mtime = mtime
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(KIT_JSON))
		_kit_json = parsed if parsed is Dictionary else {}
	return _kit_json


## Candidate GLB files for an asset id (kit json first, then name discovery).
func _kit_files(asset_id: String) -> PackedStringArray:
	var files := PackedStringArray()
	var kit := _read_kit_json()
	for section in ["species", "assets", "items", "trees", "understory"]:
		var block: Variant = kit.get(section)
		var entries: Array = []
		if block is Dictionary:
			for id in block:
				var value: Variant = block[id]
				if value is Dictionary:
					var copy: Dictionary = value.duplicate()
					copy["id"] = copy.get("id", id)
					entries.append(copy)
		elif block is Array:
			entries = block
		for item in entries:
			if not item is Dictionary or String(item.get("id", "")) != asset_id:
				continue
			for field in ["glb", "path", "file"]:
				if item.get(field) is String:
					files.append(_res(item[field]))
			for variant in item.get("variants", []):
				if variant is Dictionary:
					for field in ["glb", "path", "file"]:
						if variant.get(field) is String:
							files.append(_res(variant[field]))
				elif variant is String and variant.ends_with(".glb"):
					files.append(_res(variant))
	if files.is_empty():
		# ResourceLoader.list_directory: works in an exported pack too (DirAccess lists *.glb.import there)
		for file in ResourceLoader.list_directory(KIT_DIR):
			if file.ends_with(".glb") and file.begins_with(asset_id):
				files.append(KIT_DIR + file)
	var existing := PackedStringArray()
	for file in files:
		if ResourceLoader.exists(file) and not existing.has(file):
			existing.append(file)
	existing.sort()
	return existing


func _res(path: String) -> String:
	if path.begins_with("res://"):
		return path
	return KIT_DIR + path.get_file() if not path.contains("/") else "res://" + path.trim_prefix("godot/project/")


func _load_kit(asset_id: String) -> Dictionary:
	var files := _kit_files(asset_id)
	if files.is_empty():
		return {}
	var variants := {}       # variant number -> [Mesh, Mesh, Mesh]
	var lod_regex := RegEx.create_from_string("(?i)_LOD(\\d)")
	var variant_regex := RegEx.create_from_string("(?i)_v(\\d)")
	# Kit GLBs lay variants side by side for display; meta.json carries that offset per variant.
	var offsets := {}
	var meta_path := KIT_DIR + asset_id + ".meta.json"
	if FileAccess.file_exists(meta_path):
		var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
		if meta is Dictionary and meta.get("variants") is Dictionary:
			for key in meta.variants:
				var info: Dictionary = meta.variants[key]
				var number := int(String(key).trim_prefix("v"))
				var offset: Array = info.get("display_offset_gltf", [0, 0, 0])
				offsets[number] = Vector3(float(offset[0]), float(offset[1]), float(offset[2]))
	var named := {}
	if FileAccess.file_exists(meta_path):
		var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(meta_path))
		if meta is Dictionary and meta.get("variants") is Dictionary:
			named = meta.variants
	if not named.is_empty():
		var result_named := _load_named(files, named, light_mix(asset_id))
		if not result_named.is_empty():
			return result_named
	for file in files:
		var scene: Variant = load(file)
		if not scene is PackedScene:
			continue
		var root: Node = scene.instantiate()
		var file_variant := variant_regex.search(file.get_file())
		for part: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
			if part.mesh == null:
				continue
			var name := String(part.name)
			var lod_match := lod_regex.search(name)
			var lod := int(lod_match.get_string(1)) if lod_match != null else 0
			var variant_match := variant_regex.search(name)
			var variant := int(variant_match.get_string(1)) if variant_match != null else (int(file_variant.get_string(1)) if file_variant != null else 1)
			if not variants.has(variant):
				variants[variant] = [null, null, null]
			if lod <= 2:
				var transform := Transform3D.IDENTITY
				var node: Node = part
				while node != null and node != root:
					if node is Node3D:
						transform = (node as Node3D).transform * transform
					node = node.get_parent()
				transform.origin -= offsets.get(variant, Vector3.ZERO)
				variants[variant][lod] = _wind_mesh(part.mesh, transform, light_mix(asset_id))
		root.free()
	if variants.is_empty():
		return {}
	var result := {"kit": true, "source": ", ".join(files), "variants": []}
	var keys := variants.keys()
	keys.sort()
	for key in keys:
		var lods: Array = variants[key]
		for i in 3:
			if lods[i] == null:
				lods[i] = lods[i - 1] if i > 0 and lods[i - 1] != null else lods.filter(func(m): return m != null)[0]
		result.variants.append(_variant_entry(lods, file_label(files)))
	return result


## Variants described by <asset>.meta.json: {name: {nodes: [LOD0, LOD1, LOD2], display_offset_gltf}}.
func _load_named(files: PackedStringArray, named: Dictionary, k := DEFAULT_LIGHT_MIX) -> Dictionary:
	var parts := {}
	var roots: Array = []
	for file in files:
		var scene: Variant = load(file)
		if not scene is PackedScene:
			continue
		var root: Node = scene.instantiate()
		roots.append(root)
		for part: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
			var transform := Transform3D.IDENTITY
			var node: Node = part
			while node != null and node != root:
				if node is Node3D:
					transform = (node as Node3D).transform * transform
				node = node.get_parent()
			parts[String(part.name)] = [part.mesh, transform]
	var result := {"kit": true, "source": file_label(files), "variants": []}
	var keys := named.keys()
	keys.sort()
	for key in keys:
		var info: Dictionary = named[key]
		var offset_list: Array = info.get("display_offset_gltf", [0, 0, 0])
		var offset := Vector3(float(offset_list[0]), float(offset_list[1]), float(offset_list[2]))
		var lods: Array = []
		for node_name in info.get("nodes", []):
			if parts.has(node_name) and parts[node_name][0] != null:
				var transform: Transform3D = parts[node_name][1]
				transform.origin -= offset
				lods.append(_wind_mesh(parts[node_name][0], transform, k))
		if lods.is_empty():
			continue
		while lods.size() < 3:
			lods.append(lods[-1])
		var entry := _variant_entry(lods.slice(0, 3), result.source)
		entry.name = String(key)
		# Authored real-metre size (meta heightM / footprintM) when present.
		if info.has("heightM"):
			entry.height = float(info.heightM)
		var footprint: Variant = info.get("footprintM")
		if footprint is Array and footprint.size() >= 2:
			entry.radius = maxf(float(footprint[0]), float(footprint[1])) * 0.5
		result.variants.append(entry)
	for root in roots:
		root.free()
	return result if not result.variants.is_empty() else {}


func file_label(files: PackedStringArray) -> String:
	return files[0].get_file() if files.size() == 1 else "%d files" % files.size()


func _variant_entry(lods: Array, source: String) -> Dictionary:
	var tris := []
	for mesh: Mesh in lods:
		tris.append(mesh_triangles(mesh))
	var aabb: AABB = lods[0].get_aabb()
	return {"lods": lods, "tris": tris, "height": aabb.end.y, "radius": maxf(aabb.size.x, aabb.size.z) * 0.5, "source": source}


static func mesh_triangles(mesh: Mesh) -> int:
	var total := 0
	if mesh is ArrayMesh:
		var array_mesh := mesh as ArrayMesh
		for s in array_mesh.get_surface_count():
			var count: int = array_mesh.surface_get_array_index_len(s)
			total += (count if count > 0 else array_mesh.surface_get_array_len(s)) / 3
	return total


## Copies a kit mesh with painted ShaderMaterials (texture maps carried over from the GLB).
func _wind_mesh(mesh: Mesh, transform: Transform3D, k := DEFAULT_LIGHT_MIX) -> Mesh:
	var source: Mesh = mesh
	var copy := ArrayMesh.new()
	for s in source.get_surface_count():
		var arrays := source.surface_get_arrays(s)
		if transform != Transform3D.IDENTITY:
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			arrays[Mesh.ARRAY_VERTEX] = transform * vertices
		# Display offsets in kit metadata are rounded to millimetres.
		# A translation, however small, affects positions only. Preserve
		# the imported shading frame instead of rebuilding it per vertex.
		if transform.basis != Basis.IDENTITY:
			if arrays[Mesh.ARRAY_NORMAL] != null:
				var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				var normal_basis := transform.basis.inverse().transposed()
				for i in normals.size():
					normals[i] = (normal_basis * normals[i]).normalized()
				arrays[Mesh.ARRAY_NORMAL] = normals
			if arrays[Mesh.ARRAY_TANGENT] != null:
				var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
				var sign_w := signf(transform.basis.determinant())
				for i in range(0, tangents.size(), 4):
					var dir := (transform.basis * Vector3(tangents[i], tangents[i+1], tangents[i+2])).normalized()
					tangents[i] = dir.x
					tangents[i+1] = dir.y
					tangents[i+2] = dir.z
					tangents[i+3] *= sign_w
				arrays[Mesh.ARRAY_TANGENT] = tangents
		copy.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var original := source.surface_get_material(s)
		copy.surface_set_material(s, painted_material(original, arrays[Mesh.ARRAY_COLOR] != null, k))
	return copy


static var _painted: Dictionary = {}     # (painted inputs, flags) -> shared ShaderMaterial


## Painted-light override for a GLB material (kit trees/understory and landmarks share it).
## k: meta paintedLightMix; lf_foliage_vol surfaces use 0.5. A GLB reload creates new material IDs. Cache only the inputs used below.
## _no_wind: kept for the callers' argument order only — build 1035 removed every wind / sway.
static func painted_material(original: Material, has_colors: bool, k: float, _no_wind := false, fade := true) -> Material:
	if not original is BaseMaterial3D:
		return original
	var base := original as BaseMaterial3D
	var key := [base.resource_name, base.albedo_texture, base.albedo_color, base.transparency,
		base.alpha_scissor_threshold, has_colors, k, fade, light_dir, crown_light_dir,
		base.normal_texture, base.normal_scale, base.roughness_texture, base.roughness, base.metallic, base.metallic_texture, base.ao_texture, base.roughness_texture_channel]
	if _painted.has(key) and is_instance_valid(_painted[key]):
		return _painted[key]
	var name := String(base.resource_name).to_lower()
	var cutout := base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	var material := ShaderMaterial.new()
	var solid := not cutout and use_surface(name)
	material.shader = SURFACE if solid else (CUTOUT_SHADER if cutout else WIND_SHADER)
	material.resource_name = base.resource_name
	var albedo: Texture2D = base.albedo_texture
	if name.begins_with("lf_civilian_") and name.ends_with("_portrait"):
		material.set_shader_parameter("portrait", true)
		albedo = preload("res://assets/forest_rescue/humans/civilian_faces.png")
	if name == "lf_bark_fallen" and ResourceLoader.exists(FALLEN_BARK_V2):
		albedo = load(FALLEN_BARK_V2)
	material.set_shader_parameter("albedo_texture", albedo)
	material.set_shader_parameter("albedo_color", base.albedo_color)
	material.set_shader_parameter("use_albedo_texture", base.albedo_texture != null)
	if solid:
		set_relief(material, base, name)
	else:
		set_painted_light(material, base, name, cutout, k)
	material.set_shader_parameter("use_ao", has_colors)
	material.set_shader_parameter("grade_regions", is_forest_material(name))
	if fade:
		materials.append(material)
	fog_receivers.append(material)
	_painted[key] = material
	return material


static func use_surface(name: String) -> bool:
	# Keep the silhouettes and lit colours of the three shipped tree
	# impostors, skinned actors, emissive inserts and opacity copies.
	if name.begins_with("owner_tree") or name.contains("_glow") or name.begins_with("lf_foliage"):
		return false
	return is_forest_material(name) or name.begins_with("lf_artifact_") or name.begins_with("lf_mechanism_") or name.begins_with("lf_cage_")


static func set_relief(m: ShaderMaterial, base: BaseMaterial3D, name: String) -> void:
	if base.normal_texture != null:
		m.set_shader_parameter("relief", base.normal_texture)
		m.set_shader_parameter("relief_depth", base.normal_scale * 0.88)
	var alloy := name.contains("_iron") or name.contains("_brass") or name.contains("_metal")
	var rough := base.roughness_texture
	var packed := rough != null and base.metallic_texture == rough and base.metallic > 0.0
	var packed_ao := rough != null and base.ao_texture == rough
	var single := base.roughness_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_RED
	# Small props whose atlas has only colour or colour and relief: supply
	# fine wear separately, never overwrite their authored colour or UV set.
	if rough == null and not name.contains("_lod") and (name.begins_with("lf_mechanism_") or name.begins_with("lf_cage_")):
		var family := "forge" if alloy else ("loam" if name.ends_with("_ground") else "oak")
		var path := "res://assets/city/surfaces/" + family
		rough = load(path + "-orm.png")
		packed_ao = true
		single = false
		m.set_shader_parameter("wear", true)
		if base.normal_texture == null:
			m.set_shader_parameter("relief", load(path + "-normal.png"))
			m.set_shader_parameter("relief_depth", 0.43)
	m.set_shader_parameter("packed_metal", packed)
	m.set_shader_parameter("packed_ao", packed_ao)
	m.set_shader_parameter("red_roughness", single)
	m.set_shader_parameter("metal", 0.53 if alloy else base.metallic)
	m.set_shader_parameter("base_roughness", 0.99 if packed_ao else (0.58 if alloy else minf(1.0, base.roughness)))
	if rough != null:
		m.set_shader_parameter("surface_data", rough)


static func set_painted_light(material: ShaderMaterial, base: BaseMaterial3D, name: String, cutout: bool, k: float) -> void:
	material.set_shader_parameter("alpha_cut", base.alpha_scissor_threshold if base.alpha_scissor_threshold > 0.0 else 0.5)
	if cutout and name.begins_with("lf_foliage") and not OS.get_cmdline_user_args().has("--no-foliage-min-lod"):
		material.set_shader_parameter("foliage_min_lod", FOLIAGE_MIN_LOD)
	material.set_shader_parameter("painted_light_mix", VOLUME_LIGHT_MIX if name.contains("_vol") else k)
	var crown := crown_light_dir != Vector3.ZERO and CROWN_LIGHT_PREFIXES.any(func(prefix): return name.begins_with(prefix))
	material.set_shader_parameter("light_dir_world", (crown_light_dir if crown else light_dir).normalized())
	material.set_shader_parameter("wrap_light", crown)       # pass 4: lit top-left without black backs

## Pass 2: the art/01 region colour grade applies to the forest's own materials only (kit
## vegetation, rocks, logs, landmark / arena / camp materials) — never actors, cages, mechanisms,
## artifacts or anything of the city.
## Build 1035: + the owner's trees ("owner_tree_*"), graded like their impostors (forest_impostor.gdshader grades
## every card), so a tree does not change colour between its 3D LOD, its impostor and its falling copy.
const FOREST_MATERIAL_PREFIXES := ["lf_bark", "lf_foliage", "lf_rock", "lf_env_", "lm_", "lf_arena", "m_lf_arena",
	"lf_proc_", "lf_props_supplies", "lf_boss_arena", "owner_tree"]


## Share a look only when the source and all overrides match. Fog receivers are static,
## so registering a fresh copy for each landscape would keep every previous one alive.
static var _shaded: Dictionary = {}


static func shaded_copy(source: ShaderMaterial, params: Dictionary) -> ShaderMaterial:
	var key := [source, params]
	if _shaded.has(key):
		return _shaded[key]
	var copy := source.duplicate() as ShaderMaterial
	for param in params:
		copy.set_shader_parameter(param, params[param])
	fog_receivers.append(copy)
	if materials.has(source):
		materials.append(copy)
	_shaded[key] = copy
	return copy


## QA (layout pass 3, city-unchanged proof): switch the forest colour grade ("boost") on / off on every
## painted material made so far (forest materials only ever carry it).
static func set_grade_enabled(enabled: bool) -> void:
	for key in _painted:
		var material: Variant = _painted[key]
		if material is ShaderMaterial and is_instance_valid(material):
			var m := material as ShaderMaterial
			m.set_shader_parameter("grade_regions", enabled and is_forest_material(String(m.resource_name)))


static func is_forest_material(material_name: String) -> bool:
	var n := material_name.to_lower()
	for prefix in FOREST_MATERIAL_PREFIXES:
		if n.begins_with(prefix):
			return true
	return false


## Replaces every surface material under `root` by its painted override (landmarks, arena).
static func paint_scene(root: Node, k: float) -> void:
	for part: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if part.mesh == null:
			continue
		for s in part.mesh.get_surface_count():
			var original: Material = part.get_active_material(s)
			var has_colors := false
			if part.mesh is ArrayMesh:
				has_colors = (part.mesh.surface_get_format(s) & Mesh.ARRAY_FORMAT_COLOR) != 0
			part.set_surface_override_material(s, painted_material(original, has_colors, k, false, false))


func _legacy_tree(asset_id: String) -> Dictionary:
	var keys: Array = LEGACY_TREES.get(asset_id, ["tree0"])
	var result := {"kit": false, "source": "legacy " + ",".join(keys), "variants": []}
	for key in keys:
		var lods := []
		for suffix in ["", "mid", "far"]:
			var spec: Dictionary = data.models.get(key + suffix, data.models[key])
			lods.append(_scene_mesh(spec.path, null))
		result.variants.append(_variant_entry(lods, "legacy " + key))
	return result


func _legacy_detail(kind: String) -> Dictionary:
	var keys: Array = LEGACY_UNDERSTORY.get(kind, ["fern"])
	var result := {"kit": false, "source": "legacy " + ",".join(keys), "variants": []}
	for key in keys:
		var mesh := _scene_mesh(data.cityDetails[key], scenery_material)
		result.variants.append(_variant_entry([mesh, mesh, mesh], "legacy " + key))
	return result


## First mesh of a scene with its node transform baked in (and an optional material).
func _scene_mesh(path: String, material: Material) -> Mesh:
	var key := "mesh:" + path + ":" + str(material.get_instance_id() if material != null else 0)
	if _scene_meshes.has(key):
		return _scene_meshes[key]
	var root: Node = load(path).instantiate()
	var parts := root.find_children("*", "MeshInstance3D", true, false)
	var result := ArrayMesh.new()
	for part: MeshInstance3D in parts:
		var transform := Transform3D.IDENTITY
		var node: Node = part
		while node != null and node != root:
			if node is Node3D:
				transform = (node as Node3D).transform * transform
			node = node.get_parent()
		for s in part.mesh.get_surface_count():
			var arrays := part.mesh.surface_get_arrays(s)
			if transform != Transform3D.IDENTITY:
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				for i in vertices.size():
					vertices[i] = transform * vertices[i]
				arrays[Mesh.ARRAY_VERTEX] = vertices
			result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var surface_material: Material = material if material != null else part.get_active_material(s)
			if surface_material is BaseMaterial3D and material == null:
				surface_material = surface_material.duplicate()
				surface_material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
			result.surface_set_material(result.get_surface_count() - 1, surface_material)
	root.free()
	_scene_meshes[key] = result
	return result
