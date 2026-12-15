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

static func prepare(m: BaseMaterial3D) -> void:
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
	var path := ROOT + String(spec[0])
	var orm: Texture2D = load(path + "-orm.png")
	m.albedo_texture = load(path + "-albedo.png")
	var tint: float = spec[2]
	if name in ["herb", "leaves"]:
		m.albedo_color = Color(0.86, 0.91, 0.67)
	m.albedo_color *= Color(tint, tint, tint)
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
