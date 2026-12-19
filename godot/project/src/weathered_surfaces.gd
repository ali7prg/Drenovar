extends RefCounted
## Shared surfaces for all levels, upgrade previews and the instanced wall ring.
## Leave the original V2/V6 art and material identities intact on disk.
const ROOT := "res://assets/city/surfaces/"
const KIT := "res://assets/city/architecture-v2/materials/"
# Texture family, repetitions per metre, base-colour multiplier, normal depth.
const FINISH := {
	"linen":["linen", 1.06, 1.09, 0.64],
	"awning":["linen", 0.92, 1.12, 0.57],
	"awning_teal":["linen", 0.92, 1.47, 0.57],
	"awning_wine":["linen", 0.92, 1.52, 0.57],
	"canvas":["linen", 0.89, 1.04, 0.58],
	"cloth_red":["linen", 1.39, 1.12, 0.61],
	"cloth_blue":["linen", 1.39, 1.18, 0.61],
	"cloth_teal":["linen", 1.39, 1.19, 0.61],
	"cloth_wine":["linen", 1.39, 1.16, 0.61],
	"parchment":["lime", 1.5, 1.12, 0.28],
	"herb":["sward", 1.12, 1.31, 0.39],
	"leaves":["sward", 0.94, 1.24, 0.56],
	"flower":["linen", 1.31, 0.94, 0.34],
	"lavender":["linen", 1.54, 1.12, 0.32],
	"thatch":["thatch", 0.56, 0.84, 0.83],
	"grass":["sward", 0.24, 0.94, 0.61],
	"hay":["thatch", 1.15, 0.98, 0.63],
	"soil":["loam", 0.39, 1.1, 0.65],
	"earth":["loam", 0.37, 1.22, 0.58],
	"ore":["forge", 0.66, 1.1, 0.84],
	"rope":["thatch", 1.42, 1.18, 0.61],
	"stone":["ashlar", 0.36, 0.81, 0.81],
	"stone_light":["ashlar", 0.40, 0.89, 0.75],
	"stone_rough":["ashlar", 0.32, 0.74, 0.96],
	"oak":["oak", 0.55, 0.78, 0.63],
	"plank":["oak", 0.66, 0.83, 0.66],
	"dark_oak":["oak", 0.51, 0.55, 0.74],
	"log":["oak", 0.49, 0.57, 0.84],
	"oak_light":["oak", 0.65, 0.9, 0.53],
	"shutter":["oak", 0.66, 0.96, 0.54],
	"plaster":["lime", 0.47, 0.86, 0.56],
	"iron":["forge", 1.14, 1.55, 0.45],
	"brass":["forge", 1.23, 1.08, 0.33],
	"shingle":["shakes", 0.35, 0.86, 0.9],
	"shingle_light":["shakes", 0.36, 0.93, 0.83],
	"clay_roof":["tile", 0.36, 0.84, 0.86],
	"slate_roof":["slate", 0.34, 0.68, 0.89]
}

# The first five levels use separate finishes. Keep the VI–XI meshes, their
# transitions and the world map on the old palette even in a mixed settlement.
const LEVELS := "res://assets/city/architecture-v2/levels/"
const LATE := "res://assets/city/architecture-v6/"
# Family, repetitions per metre, absolute tint (sRGB), normal depth, specular.
# The roof pieces already have real joints. A second set printed across their
# faces produces crossing seams and a moiré pattern when pulling the camera back.
const VILLAGE := {
	"fish_pond": ["loam", 0.33, Color.WHITE, 0.53, 0.46],
	"oak": ["oak", 0.43, Color(0.851, 0.786, 0.709), 0.66, 0.27],
	"oak_light": ["oak", 0.46, Color(1.06, 0.99, 0.89), 0.57, 0.25],
	"dark_oak": ["oak", 0.41, Color(0.642, 0.568, 0.525), 0.72, 0.26],
	"log": ["oak", 0.40, Color(0.87, 0.78, 0.69), 0.78, 0.24],
	"plank": ["settlement/boards", 0.42, Color(0.886, 0.791, 0.706), 0.79, 0.23],
	"civic_oak": ["settlement/boards", 0.42, Color(0.95, 0.815, 0.682), 0.74, 0.23],
	"civic_slate": ["settlement/cleft", 0.46, Color(0.384, 0.450, 0.521), 0.69, 0.29],
	"civic_stone": ["settlement/limestone", 0.35, Color(0.748, 0.723, 0.657), 0.65, 0.23],
	"cut_stone": ["settlement/limestone", 0.35, Color(0.844, 0.812, 0.749), 0.54, 0.25],
	"royal_blue": ["linen", 1.13, Color(0.20, 0.365, 0.60), 0.52, 0.20],
	"gilding": ["forge", 1.18, Color(1.092, 0.838, 0.358), 0.33, 0.31],
	"shingle": ["oak", 0.38, Color(0.734, 0.692, 0.629), 0.71, 0.29],
	"silvered": ["oak", 0.38, Color(0.617, 0.790, 1.042), 0.68, 0.29],
	"stone": ["settlement/limestone", 0.37, Color(0.72, 0.71, 0.67), 0.68, 0.26],
	"stone_light": ["settlement/limestone", 0.37, Color(0.81, 0.79, 0.75), 0.61, 0.26],
	"stone_rough": ["settlement/limestone", 0.36, Color(0.68, 0.66, 0.62), 0.89, 0.23],
	"gneiss": ["settlement/gneiss", 0.31, Color(0.71, 0.71, 0.70), 0.85, 0.23],
	"sand": ["loam", 0.27, Color(1.17, 1.17, 1.15), 0.78, 0.20],
	"path": ["loam", 0.35, Color(1.07, 1.10, 1.09), 0.64, 0.21],
	"slate_roof": ["settlement/cleft", 0.46, Color(0.370, 0.446, 0.554), 0.76, 0.34],
	"clay_roof": ["settlement/cleft", 0.46, Color(1.008, 0.519, 0.442), 0.74, 0.25],
	"thatch": ["settlement/reed", 0.48, Color(1.43, 1.285, 1.09), 0.82, 0.21],
	"hay": ["settlement/reed", 0.76, Color(1.03, 0.90, 0.76), 0.75, 0.26],
	"cloth_red": ["linen", 1.13, Color(0.56, 0.31, 0.23), 0.52, 0.21],
	"cloth_teal": ["linen", 1.13, Color(0.38, 0.45, 0.36), 0.52, 0.21],
	"cloth_blue": ["linen", 1.13, Color(0.14, 0.24, 0.39), 0.53, 0.22],
	"canvas": ["linen", 0.89, Color(0.73, 0.66, 0.56), 0.55, 0.21],
	"awning": ["linen", 0.92, Color(0.76, 0.69, 0.56), 0.52, 0.21],
	"awning_wine": ["linen", 0.92, Color(0.51, 0.24, 0.21), 0.52, 0.21],
	"awning_teal": ["linen", 0.92, Color(0.34, 0.43, 0.36), 0.52, 0.21],
	"brass": ["forge", 1.18, Color(0.91, 0.689, 0.347), 0.34, 0.38],
	"iron": ["forge", 1.18, Color(0.35, 0.35, 0.35), 0.48, 0.33]
}
# Individual finishes are scoped to the appointed level, including
# its outgoing V/VI transition mesh. All six reuse the same map sets.
const CIVIC_FINISHES := {
	"stone": "civic_stone", "stone_light": "cut_stone", "brass": "gilding",
	"plank": "civic_oak", "slate_roof": "civic_slate", "cloth_red": "royal_blue"
}
const SURFACE := preload("res://src/settlement_finish.gdshader")
const CONSTRUCTION := preload("res://src/settlement_construction.gdshader")
const GROUND := preload("res://src/settlement_verge.gdshader")
const GROUND_CONSTRUCTION := preload("res://src/settlement_verge_construction.gdshader")
# Road endpoints and half-widths in the unmodified V2 models' local
# coordinates, before placement or rotation. The same mesh and finish
# are used in the window, in town, and while dismantling level V.
const VERGES := {
	"SUP-03": [Vector4(0.0, 6.4, 0.0, -6.4), 1.75],
	"RES-02": [Vector4(-4.0, 6.8, -2.5, 2.5), 0.8],
	"RES-04": [Vector4(0.0, 6.4, 0.2, -0.2), 0.65],
	"ALT-05": [Vector4(-5.8, 6.6, -4.0, -1.2), 0.50],
}
const AMBIENT := preload("res://assets/city/surfaces/settlement/ambient.res")
static var village_materials := {}
static var lit_surfaces := {}
static var offsets: Dictionary = AMBIENT.get_meta(&"surfaces")

## Used by both the map and live preview. Bind one material per finish to the
## instance, never to the shared ArrayMesh. A raw .tres may already have been
## prepared for a higher tier, so the village tint is absolute, never cumulative.
static func prepare_surface(part: MeshInstance3D, index: int) -> void:
	var source := part.get_active_material(index) as BaseMaterial3D
	if source == null:
		return
	var path := part.mesh.resource_path
	# The V to VI transition has a separate set of dismantle times,
	# but is still the same V model until the last piece disappears.
	var leaving := path.begins_with(LATE + "transitions/") and path.ends_with("-5-to-6-from.res")
	if not (path.begins_with(LEVELS) or leaving) or not source.resource_path.begins_with(KIT):
		prepare(source, path.begins_with(LATE))
		return
	var key := source.resource_path.get_file().get_slice(".", 0)
	if path.get_file().left(8) in ["ECO-05-4", "ECO-05-5", "SUP-03-5"]:
		key = CIVIC_FINISHES.get(key, key)
	elif key == "shingle" and path.get_file().begins_with("ECO-05-1."):
		key = "silvered"
	# The quarry and mine reserve stone_rough for uncut outcrops.
	# Turret plinths and other stone_rough surfaces retain their masonry.
	elif key == "stone_rough" and path.get_file().left(7) in ["RES-02-", "RES-03-"]:
		key = "gneiss"
	elif key == "water" and path.get_file().begins_with("ALT-07-"):
		key = "fish_pond"
	if not village_materials.has(key):
		var m := source.duplicate(false) as BaseMaterial3D
		if VILLAGE.has(key):
			var spec: Array = VILLAGE[key]
			m.albedo_color = spec[2]
			m.metallic_specular = spec[4]
			bind_maps(m, spec)
			if key == "fish_pond":
				m.normal_texture = load("res://assets/river/ripple_normal.res")
			if spec[0] == "forge":
				m.metallic = 0.30 if key == "gilding" else 0.57
		elif not source.has_meta(&"weathered"):
			apply(m, key)
		# A VI+ instance can have set its sampler on the source before us.
		# The untextured V2 lamp and ember meshes have no UV1. Using that
		# anisotropic sampler makes their emission black on some Vulkan drivers.
		if m.albedo_texture == null and not m.uv1_triplanar:
			m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		village_materials[key] = m
	var base: BaseMaterial3D = village_materials[key]
	var name := path.get_file().get_basename().trim_suffix("-to-6-from")
	if base.albedo_texture != null and base.normal_enabled and base.ao_enabled and offsets.has(name):
		var span: PackedInt32Array = offsets[name]
		if index + 1 < span.size() and span[index + 1] - span[index] == part.mesh.surface_get_array_len(index):
			var at := span[index]
			if not lit_surfaces.has(at):
				var courses := key in ["shingle", "silvered", "slate_roof", "civic_slate", "clay_roof"]
				lit_surfaces[at] = lit_material(base, at, courses, false, ground_finish(name.left(6), key))
			part.set_surface_override_material(index, lit_surfaces[at])
			return
	part.set_surface_override_material(index, base)

# Only the sloped range backstop uses this material in place of leaf
# clusters. The loam polygons by the jetty and mine are rectangular plots.
static func ground_finish(type: String, key: String) -> Array:
	if key == "path":
		if type == "RES-03":
			return [Vector4(-6.6, -1.5, 6.4, 6.6), -1.0]
		return VERGES.get(type, [])
	if key == "fish_pond":
		return [preload("res://src/fishing_bank.gd").BASIN, -2.0]
	if key == "earth" and type == "ALT-07":
		return [Vector4(-5.64, -5.20, 0.2, 5.1), -1.0]
	if key == "leaves" and type == "MIL-02":
		return [Vector4.ZERO, 0.0]
	return []

## The preview and a finished lot share a surface. Rebuilding the lot uses
## the same colours and light but needs a private construction clock.
static func construction(surface: ShaderMaterial) -> ShaderMaterial:
	return lit_material(surface.get_meta(&"finish"), surface.get_shader_parameter("surface_offset"),
		surface.get_shader_parameter("courses") > 0.0, true, surface.get_meta(&"verge", []))

static func lit_material(base: BaseMaterial3D, at: int, roof: bool, building: bool, verge: Array) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	if verge.is_empty():
		mat.shader = CONSTRUCTION if building else SURFACE
	else:
		mat.shader = GROUND_CONSTRUCTION if building else GROUND
		mat.set_meta(&"verge", verge)
		mat.set_shader_parameter("boundary", verge[0])
		mat.set_shader_parameter("half_width", verge[1])
		mat.set_shader_parameter("weather", load(ROOT + "terrain.png"))
		var other := "loam" if verge[1] == 0.0 else "sward"
		mat.set_shader_parameter("shoulder", load(ROOT + other + "-albedo.png"))
	mat.set_meta(&"finish", base)
	mat.set_shader_parameter("grain", base.albedo_texture)
	mat.set_shader_parameter("bump", base.normal_texture)
	mat.set_shader_parameter("orm", base.ao_texture)
	mat.set_shader_parameter("ambient_map", AMBIENT)
	mat.set_shader_parameter("surface_offset", at)
	mat.set_shader_parameter("tint", base.albedo_color)
	mat.set_shader_parameter("courses", 1.0 if roof else 0.0)
	mat.set_shader_parameter("repeats", base.uv1_scale.x)
	mat.set_shader_parameter("relief", base.normal_scale)
	mat.set_shader_parameter("reflection", base.metallic_specular)
	mat.set_shader_parameter("metal", base.metallic)
	return mat

static func prepare(m: BaseMaterial3D, keep_late_sampler := false) -> void:
	if m.albedo_texture != null or m.uv1_triplanar or keep_late_sampler:
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	if m.resource_path.begins_with(KIT):
		apply(m, m.resource_path.get_file().get_basename())
	elif m.resource_name.begins_with("Architecture"):
		# The world map's miniature halls share the original numbered palette.
		var key := m.resource_name.to_lower().rstrip("0123456789")
		for suffix: String in ["dark_oak", "oak", "plaster", "stone", "slate", "iron", "brass"]:
			if key.ends_with("_" + suffix):
				apply(m, "slate_roof" if suffix == "slate" else suffix)
				break

static func apply(m: BaseMaterial3D, name: String) -> void:
	if not FINISH.has(name) or m.has_meta(&"weathered"):
		return
	m.set_meta(&"weathered", true)
	var spec: Array = FINISH[name]
	var tint: float = spec[2]
	if name in ["herb", "leaves"]:
		m.albedo_color = Color(0.86, 0.91, 0.67)
	m.albedo_color *= Color(tint, tint, tint)
	bind_maps(m, spec)

static func bind_maps(m: BaseMaterial3D, spec: Array) -> void:
	var path := ROOT + String(spec[0])
	var orm: Texture2D = load(path + "-orm.png")
	m.albedo_texture = load(path + "-albedo.png")
	m.normal_enabled = true
	m.normal_texture = load(path + "-normal.png")
	m.normal_scale = spec[3]
	m.ao_enabled = true
	m.ao_texture = orm
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.ao_light_affect = 0.35
	m.roughness_texture = orm
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.roughness = 1.0
	if spec[0] == "forge":
		m.metallic_texture = orm
		m.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
		m.metallic = 1.0
	m.uv1_triplanar = true
	m.uv1_scale = Vector3.ONE * float(spec[1])
	m.uv1_triplanar_sharpness = 6.0
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
