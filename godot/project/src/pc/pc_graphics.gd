extends Node
const Lang = preload("res://src/i18n/loc.gd")
## The PC graphics profile of DRENOVAR (Windows, macOS, Linux builds of 1032).
##
## The phone build draws with the Mobile renderer, 2x MSAA, 4x anisotropy, a 2048 shadow atlas
## with hard shadow edges, and tight detail radii for trees, forest props and creatures (an
## iPhone 12 budget). On a computer the same scenes, models and textures are drawn with the
## Forward+ renderer (project setting override for the "drenovar_pc" feature) and this profile:
##
##   «high»            4x MSAA + SMAA, 16x anisotropic filtering,
##                     8192 shadow atlas, Soft High directional filtering (16 PCF samples), finer mesh LOD,
##                     ambient occlusion, wider full-detail radii for trees, forest and creatures;
##   «balanced»        for integrated graphics: 2x MSAA + FXAA, 8x anisotropy, 4096 soft-low shadows,
##                     no ambient occlusion, detail radii between the phone's and «high»;
##   «light»           a computer drawing without a graphics card (a software rasterizer: Mesa
##                     llvmpipe / lavapipe, Microsoft Basic Render Driver, SwiftShader), chosen by
##                     itself when the player has not picked a level: no MSAA or SMAA, 4x anisotropy,
##                     a 2048 atlas with hard shadow edges, coarser mesh LOD, the phone's detail radii,
##                     and the 3D drawn at LIGHT_3D_SCALE of the window (the HUD stays sharp): a
##                     processor's frame time grows with the pixels it shades.
##                     QA 1032-pc3: on the Microsoft Basic Render Driver the settlement took 97 s to
##                     open and frames 47 s each with «high»; the launch screen now says so first.
##
## Build 1034: «auto» is the choice of a new install (and of every install that never picked a level).
## Players on an ordinary laptop (integrated graphics, a 2.5K screen at 120-165 Hz) found «high» the
## default and the game stuttering until they turned it off in «Smoothness on this device»; most never
## find that switch. «auto» starts at «balanced» (a software rasterizer: «light») and watches the
## frames in the settlement and on the map: two slow 6-second windows in a row (median frame over
## 25 ms, or one frame in ten over 40 ms, with the frame cap at 45 fps or more) step it down to
## «light» with a short notice; the level found is remembered for this computer. It never steps up by
## itself (no see-saw); «Высокое» stays one tap away in the settings for a strong graphics card.
## On a graphics card «light» draws the 3D at 80 % of the window with AMD FSR 1 upscaling (sharp);
## on a software rasterizer at 60 % (bilinear: FSR would cost the processor more than it saves).
##
## «high» and «balanced» never lower the resolution, the texture size or the model detail of the phone build.
## Other scripts read the static fields (Landscape, ForestCanopy, CreatureVisuals); on the phone
## they keep their defaults (1.0) and nothing changes.

const SETTINGS_PATH := "user://pc_display.cfg"
const LEVELS := ["high", "balanced", "light"]
## What the player picks in the settings: «auto» or a fixed level.
const CHOICES := ["auto", "high", "balanced", "light"]
const LIGHT_3D_SCALE := 0.6
const LIGHT_GPU_3D_SCALE := 0.8
## The frame watch of «auto».
const WATCH_WINDOW_S := 6.0
const WATCH_SETTLE_S := 8.0
const SLOW_MEDIAN_MS := 25.0
const SLOW_SPIKE_MS := 40.0
const SLOW_SPIKE_SHARE := 0.1
const LOADING_FRAME_MS := 250.0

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
# Retired maps release their Environments even when the PC switches scenes often.
# The GPU audit also uses this list, so expose only the still-live resources.
static var _environment_refs: Array[WeakRef] = []
static var tuned_environments: Array[Environment]:
	get:
		var live: Array[Environment] = []
		for i in range(_environment_refs.size() - 1, -1, -1):
			var env := _environment_refs[i].get_ref() as Environment
			if env == null:
				_environment_refs.remove_at(i)
			else:
				live.append(env)
		return live
## The level was chosen for a software rasterizer (the player picked none).
static var software := false
## No graphics card draws the game (a software rasterizer), known once the window exists.
static var cpu_drawn := false
## The player's choice: «auto» (the level follows the frames) or a fixed level.
static var choice := "auto"
## QA measurements (pc_gpu_audit) hold the frame watch while they switch levels on purpose.
var governor_hold := false
var watch_frames: PackedFloat32Array = PackedFloat32Array()
var watch_time := 0.0
var settle_time := WATCH_SETTLE_S
var slow_windows := 0
var last_map := ""
## Steps «auto» took this session (QA reads them).
var auto_steps: Array = []

## True when no graphics card draws the game: every frame is rasterized by the processor.
static func software_rasterizer() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	if RenderingServer.get_video_adapter_type() == RenderingDevice.DEVICE_TYPE_CPU:
		return true
	var adapter := RenderingServer.get_video_adapter_name().to_lower()
	for mark in ["llvmpipe", "lavapipe", "softpipe", "swiftshader", "microsoft basic render"]:
		if adapter.contains(mark):
			return true
	return false

var ui: Node

func _init(host: Node) -> void:
	ui = host
	name = "PcGraphics"

func _ready() -> void:
	set_process(false)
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
	cpu_drawn = software_rasterizer()
	var saved := ConfigFile.new()
	saved.load(SETTINGS_PATH)
	# 1033 and earlier saved a «level» only when the player touched the switch; 1034 saves the
	# «choice». An install without either is «auto».
	var chosen := str(saved.get_value("graphics", "choice", saved.get_value("graphics", "level", "auto")))
	choice = chosen if chosen in CHOICES else "auto"
	if choice == "auto":
		var found := str(saved.get_value("graphics", "auto_level", ""))
		level = found if found in LEVELS else ("light" if cpu_drawn else "balanced")
		software = cpu_drawn
	else:
		level = choice
	var forced := OS.get_environment("DRENOVAR_PC_GRAPHICS")
	if forced in LEVELS:
		level = forced
		choice = forced
	apply()
	get_tree().node_added.connect(_on_node_added)
	set_process(choice == "auto")

## The level drawn now, without touching the player's saved choice (QA measurements switch levels
## this way and put the old one back).
func set_level(value: String) -> void:
	if value not in LEVELS or value == level:
		return
	level = value
	apply()

## The player's pick in «Smoothness on this device»: «auto» or a fixed level, saved on this computer.
func set_choice(value: String) -> void:
	if value not in CHOICES:
		return
	choice = value
	var saved := ConfigFile.new()
	saved.load(SETTINGS_PATH)
	saved.set_value("graphics", "choice", choice)
	if saved.has_section_key("graphics", "level"):
		saved.erase_section_key("graphics", "level")
	saved.save(SETTINGS_PATH)
	var wanted := choice
	if choice == "auto":
		var found := str(saved.get_value("graphics", "auto_level", ""))
		wanted = found if found in LEVELS else ("light" if cpu_drawn else "balanced")
	software = choice == "auto" and cpu_drawn
	reset_watch()
	set_process(choice == "auto")
	if wanted != level:
		level = wanted
		apply()

# ------------------------------------------------------------------ the frame watch of «auto»

func reset_watch() -> void:
	watch_frames.clear()
	watch_time = 0.0
	settle_time = WATCH_SETTLE_S
	slow_windows = 0

## Frames count only where the player plays: the settlement or the map, the game in front, no
## loading, the launch done, no 30 fps cap of the battery saver.
func watching() -> bool:
	if ui == null or governor_hold or choice != "auto" or level == "light":
		return false
	if not bool(ui.get("launch_done")) or bool(ui.get("scene_loading")) or bool(ui.get("power_saving")):
		return false
	if String(ui.get("map_name")) not in ["city", "world"]:
		return false
	if Engine.max_fps > 0 and Engine.max_fps < 45:
		return false
	var window := get_window()
	return window.mode != Window.MODE_MINIMIZED and window.has_focus()

func _process(delta: float) -> void:
	var map := String(ui.get("map_name")) if ui != null else ""
	if map != last_map:
		last_map = map
		reset_watch()
	if not watching():
		settle_time = maxf(settle_time, 2.0)
		return
	if settle_time > 0.0:
		settle_time -= delta
		return
	var ms := delta * 1000.0
	if ms < LOADING_FRAME_MS:
		watch_frames.append(ms)
	watch_time += delta
	if watch_time < WATCH_WINDOW_S:
		return
	var slow := window_slow(watch_frames)
	watch_frames.clear()
	watch_time = 0.0
	slow_windows = slow_windows + 1 if slow else 0
	if slow_windows >= 2:
		step_down()

## A 6-second window is slow when its median frame is over 25 ms (under 40 fps) or one frame in ten
## is over 40 ms (the stutter the players saw).
static func window_slow(frames: PackedFloat32Array) -> bool:
	if frames.size() < 20:
		return frames.size() > 0
	var sorted := frames.duplicate()
	sorted.sort()
	var median := sorted[sorted.size() / 2]
	var spikes := 0
	for ms in sorted:
		if ms > SLOW_SPIKE_MS:
			spikes += 1
	return median > SLOW_MEDIAN_MS or float(spikes) / sorted.size() > SLOW_SPIKE_SHARE

func step_down() -> void:
	var next := "light" if level in ["high", "balanced"] else ""
	if next.is_empty():
		return
	auto_steps.append([level, next])
	level = next
	var saved := ConfigFile.new()
	saved.load(SETTINGS_PATH)
	saved.set_value("graphics", "auto_level", level)
	saved.save(SETTINGS_PATH)
	apply()
	reset_watch()
	if ui != null and ui.get("message") != null:
		ui.message.text = Lang.t("Графика сама переключилась на лёгкий режим, чтобы игра шла плавно. Изменить: Меню → Плавность на устройстве.")

func apply() -> void:
	var high := level == "high"
	var light := level == "light"
	var root := get_viewport()
	root.msaa_3d = Viewport.MSAA_4X if high else (Viewport.MSAA_DISABLED if light else Viewport.MSAA_2X)
	# Fine slate, timber grain and leaves still alias within a triangle.
	# Filter the 3D colour pass before HUD composition at the town zoom.
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA if high else (
		Viewport.SCREEN_SPACE_AA_DISABLED if light else Viewport.SCREEN_SPACE_AA_FXAA)
	root.anisotropic_filtering_level = anisotropy()
	root.mesh_lod_threshold = lod_threshold()
	root.use_debanding = not light
	# «light» on a graphics card: 80 % with FSR 1 (sharp); on a software rasterizer 60 % bilinear.
	root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if light and not cpu_drawn else Viewport.SCALING_3D_MODE_BILINEAR
	RenderingServer.directional_shadow_atlas_set_size(8192 if high else (2048 if light else 4096), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_HIGH if high else
		(RenderingServer.SHADOW_QUALITY_HARD if light else RenderingServer.SHADOW_QUALITY_SOFT_LOW))
	RenderingServer.positional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM if high else
		(RenderingServer.SHADOW_QUALITY_HARD if light else RenderingServer.SHADOW_QUALITY_SOFT_LOW))
	if ui != null and ui.has_method("apply_frame_pacing"):
		ui.apply_frame_pacing()
	else:
		root.scaling_3d_scale = scale_3d()
	detail_reach = 2.0 if high else (1.0 if light else 1.4)
	forest_lod_bias = 0.6 if high else (1.0 if light else 0.8)
	creature_lod_scale = 1.8 if high else (1.0 if light else 1.3)
	ambient_occlusion = high
	for env in tuned_environments:
		_tune(env)
	# Existing portraits and model previews do not send node_added again.
	for view in root.find_children("*", "SubViewport", true, false):
		_on_node_added(view)
	if ui != null:
		# A stationary camera skips culling unless its cached pose is invalid.
		# Let each map rebuild once on its next update, including a cached map.
		for scene in ui.scene_cache.values():
			if is_instance_valid(scene):
				scene.last_cull_target = Vector3.INF
				scene.camera_dirty = true

static func anisotropy() -> Viewport.AnisotropicFiltering:
	return Viewport.ANISOTROPY_16X if level == "high" else (Viewport.ANISOTROPY_4X if level == "light" else Viewport.ANISOTROPY_8X)

## The share of the window's resolution the 3D is drawn at (main.gd apply_frame_pacing combines it with
## the battery saver's).
static func scale_3d() -> float:
	if not active or level != "light":
		return 1.0
	return LIGHT_3D_SCALE if cpu_drawn else LIGHT_GPU_3D_SCALE

static func lod_threshold() -> float:
	return 0.5 if level == "high" else (1.5 if level == "light" else 0.8)

## Landscape.setup() hands every scene's Environment here (no-op on the phone).
static func tune_environment(env: Environment) -> void:
	if not active or env == null:
		return
	if not tuned_environments.has(env):
		_environment_refs.append(weakref(env))
	_tune(env)

static func _tune(env: Environment) -> void:
	# Contact shadows where walls, troops and trees meet the ground (Forward+ only; the phone's
	# Mobile renderer has no SSAO). Kept short and light so the painted look stays.
	env.ssao_enabled = ambient_occlusion
	env.ssao_radius = 1.1
	env.ssao_intensity = 1.1
	env.ssao_power = 1.3
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.0
	env.ssao_ao_channel_affect = 0.0

## Preview viewports (recruitment stage, building stage, portraits) get the same filtering.
func _on_node_added(node: Node) -> void:
	if node is SubViewport:
		var view := node as SubViewport
		view.anisotropic_filtering_level = anisotropy()
		view.mesh_lod_threshold = lod_threshold()
