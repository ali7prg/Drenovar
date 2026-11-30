extends Node
## The PC graphics profile of DRENOVAR (Windows, macOS, Linux builds of 1032).
##
## The phone build draws with the Mobile renderer, 2x MSAA, 4x anisotropy, a 2048 shadow atlas
## with hard shadow edges, and tight detail radii for trees, forest props and creatures (an
## iPhone 12 budget). On a computer the same scenes, models and textures are drawn with the
## Forward+ renderer (project setting override for the "drenovar_pc" feature) and this profile:
##
##   «high» (default)  4x MSAA + SMAA on alpha-tested foliage, 16x anisotropic filtering,
##                     8192 shadow atlas with soft (PCF 13 taps) edges, finer mesh LOD,
##                     ambient occlusion, wider full-detail radii for trees, forest and creatures;
##   «balanced»        for integrated graphics: 2x MSAA, 8x anisotropy, 4096 soft-low shadows,
##                     no ambient occlusion, detail radii between the phone's and «high».
##
## Nothing here lowers the resolution, the texture size or the model detail of the phone build.
## Other scripts read the static fields (Landscape, ForestCanopy, CreatureVisuals); on the phone
## they keep their defaults (1.0) and nothing changes.

const SETTINGS_PATH := "user://pc_display.cfg"
const LEVELS := ["high", "balanced"]

## True once a PC build applied the profile (never on the phone).
static var active := false
static var level := "high"
## City trees and buildings: radius scale of the full-detail ring around the camera focus.
static var detail_reach := 1.0
## Forest kit (trees, undergrowth, rocks): multiplies the zoom the LOD choice sees (lower = finer).
static var forest_lod_bias := 1.0
## Creatures (Velkor, Rootbreaker, Stonefang, Tenerys): LOD1 -> LOD2 switch distance scale.
static var creature_lod_scale := 1.0
## Ambient occlusion and the environment's extra PC passes.
static var ambient_occlusion := false
static var tuned_environments: Array = []

var ui: Node

func _init(host: Node) -> void:
	ui = host
	name = "PcGraphics"

func _ready() -> void:
	# QA comparisons only: DRENOVAR_PC_GRAPHICS=phone draws the PC window with the phone's
	# graphics settings (the "before" image of the profile).
	if OS.get_environment("DRENOVAR_PC_GRAPHICS") == "phone":
		var root := get_viewport()
		root.msaa_3d = Viewport.MSAA_2X
		root.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		root.anisotropic_filtering_level = Viewport.ANISOTROPY_4X
		root.mesh_lod_threshold = 1.0
		RenderingServer.directional_shadow_atlas_set_size(2048, true)
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
		RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
		return
	active = true
	var saved := ConfigFile.new()
	if saved.load(SETTINGS_PATH) == OK:
		var chosen := str(saved.get_value("graphics", "level", "high"))
		level = chosen if chosen in LEVELS else "high"
	var forced := OS.get_environment("DRENOVAR_PC_GRAPHICS")
	if forced in LEVELS:
		level = forced
	apply()
	get_tree().node_added.connect(_on_node_added)

func set_level(value: String) -> void:
	if value not in LEVELS or value == level:
		return
	level = value
	var saved := ConfigFile.new()
	saved.load(SETTINGS_PATH)
	saved.set_value("graphics", "level", level)
	saved.save(SETTINGS_PATH)
	apply()

func apply() -> void:
	var high := level == "high"
	var root := get_viewport()
	root.msaa_3d = Viewport.MSAA_4X if high else Viewport.MSAA_2X
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA if high else Viewport.SCREEN_SPACE_AA_DISABLED
	root.anisotropic_filtering_level = Viewport.ANISOTROPY_16X if high else Viewport.ANISOTROPY_8X
	root.mesh_lod_threshold = 0.5 if high else 0.8
	root.use_debanding = true
	RenderingServer.directional_shadow_atlas_set_size(8192 if high else 4096, true)
	RenderingServer.directional_soft_shadow_filter_set_quality(
		RenderingServer.SHADOW_QUALITY_SOFT_HIGH if high else RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	RenderingServer.positional_soft_shadow_filter_set_quality(
		RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM if high else RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	detail_reach = 2.0 if high else 1.4
	forest_lod_bias = 0.6 if high else 0.8
	creature_lod_scale = 1.8 if high else 1.3
	ambient_occlusion = high
	for env: Environment in tuned_environments.duplicate():
		if env == null:
			tuned_environments.erase(env)
		else:
			_tune(env)
	if ui != null and is_instance_valid(ui.get("stage")):
		ui.stage.camera_dirty = true

## Landscape.setup() hands every scene's Environment here (no-op on the phone).
static func tune_environment(env: Environment) -> void:
	if not active or env == null:
		return
	if not tuned_environments.has(env):
		tuned_environments.append(env)
	_tune(env)

static func _tune(env: Environment) -> void:
	# Contact shadows where walls, troops and trees meet the ground (Forward+ only; the phone's
	# Mobile renderer has no SSAO). Kept short and light so the painted look stays.
	env.ssao_enabled = ambient_occlusion
	env.ssao_radius = 1.4
	env.ssao_intensity = 1.6
	env.ssao_power = 1.5
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.0
	env.ssao_ao_channel_affect = 0.0

## Preview viewports (recruitment stage, building stage, portraits) get the same filtering.
func _on_node_added(node: Node) -> void:
	if node is SubViewport:
		var view := node as SubViewport
		view.anisotropic_filtering_level = Viewport.ANISOTROPY_16X if level == "high" else Viewport.ANISOTROPY_8X
		view.mesh_lod_threshold = 0.5 if level == "high" else 0.8
