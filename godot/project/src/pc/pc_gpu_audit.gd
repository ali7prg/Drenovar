extends RefCounted
## «--autoplay=gpu» (PC builds, QA and the owner's own computer): what each graphics setting costs THIS
## graphics card on the same frames — the settlement at three zooms and the world map — as the
## renderer's own GPU time per frame (RenderingServer.viewport_get_measured_render_time_gpu), with a
## picture of each setting at the middle zoom. Nothing is sent to the server and nothing in the
## settlement changes; the player's graphics level is put back at the end.
##   DRENOVAR.exe -- --autoplay=gpu --autoplay-out=C:\drenovar-gpu --autoplay-quit
## Report: <out>/autoplay-gpu.json (rows: view, setting, GPU ms median / p90, frame ms median),
## pictures <out>/NN-gpu-<setting>.png. On a computer with a graphics card a run takes a few minutes.

const PcGraphics = preload("res://src/pc/pc_graphics.gd")
var warm_frames := 45      # new pipelines (MSAA, shadow filters) compile in the first frames
var sample_frames := 90

var ap: Node        # pc_autoplay.gd
var ui: Node        # main.gd
var graphics: Node  # PcGraphics
var rows: Array = []
var original_level := ""
var views := ["city-40", "city-70", "city-110", "world"]

func _init(autoplay: Node) -> void:
	ap = autoplay
	ui = autoplay.ui
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay-gpu-frames="):   # <warm>,<samples> (a software rasterizer: a few)
			var parts := arg.trim_prefix("--autoplay-gpu-frames=").split(",")
			warm_frames = maxi(1, int(parts[0]))
			sample_frames = maxi(1, int(parts[1])) if parts.size() > 1 else sample_frames
		if arg.begins_with("--autoplay-gpu-views="):    # e.g. city-70,world
			views = Array(arg.trim_prefix("--autoplay-gpu-views=").split(","))

func run() -> void:
	graphics = ui.pc_profile.graphics if ui.pc_profile != null else null
	if not ap.check(graphics != null, "the PC graphics profile is on"):
		return
	original_level = graphics.level
	# «auto» must not step down while the levels are switched on purpose.
	graphics.governor_hold = true
	var rid: RID = ui.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	ap.report["gpu_device"] = {"adapter": RenderingServer.get_video_adapter_name(), "vendor": RenderingServer.get_video_adapter_vendor(),
		"type": ["other", "integrated", "discrete", "virtual", "cpu"][clampi(RenderingServer.get_video_adapter_type(), 0, 4)],
		"api": RenderingServer.get_video_adapter_api_version(), "driver": OS.get_video_adapter_driver_info(),
		"window": var_to_str(DisplayServer.window_get_size()), "render_size": var_to_str(ui.get_viewport().get_visible_rect().size),
		"refresh": DisplayServer.screen_get_refresh_rate(), "vsync": DisplayServer.window_get_vsync_mode(), "level_before": original_level}
	ap.note("gpu: %s" % JSON.stringify(ap.report.gpu_device))
	await quiet_scene()
	ap.report["gpu_rows"] = rows
	var stage: Node = ui.stage
	var hall: Dictionary = ap.marker_of(["building"], ["B01", "ECO-05"])
	var centre: Vector3 = hall.position if not hall.is_empty() else stage.target
	centre.y = 0.0
	for pose in [["city-40", 40.0], ["city-70", 70.0], ["city-110", 110.0]]:
		if not pose[0] in views:
			continue
		stage.target = centre
		stage.zoom = pose[1]
		stage.update_camera(0, true)
		await sweep(pose[0], pose[0] == "city-70")
	if "world" in views and ui.has_method("show_scene"):
		await ui.show_scene("world")
		await ap.until(func(): return ui.map_name == "world" and not ui.scene_loading, 600.0)
		await ap.frames(30)
		await sweep("world", true)
		await ui.show_scene("city")
		await ap.until(func(): return ui.map_name == "city" and not ui.scene_loading, 600.0)
	restore()
	ui.hud.visible = true
	ap.check(graphics.level == original_level, "the graphics level is back to «%s»" % original_level)
	ap.check(rows.size() >= 10 * views.size(), "%d settings measured (%d views)" % [rows.size(), views.size()])

## No window, no intro over the frames; the forest's world layer built (the frame the player sees).
## A clean install shows the intro and then the save window: the intro is skipped and the window put
## away for the measurement (nothing is created; the next launch shows it again).
func quiet_scene() -> void:
	await ap.until(func(): return str(ui.stage.get("forest_attach_state")) in ["attached", "off", "failed"], 900.0)
	var flow: Variant = ui.get("account_flow")
	if flow != null and bool(flow.get("first_launch")):
		await ap.until(func(): return (ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro)) or ui.modal.visible, 120.0)
	var intro: Variant = ui.story_flow.intro
	if intro != null and is_instance_valid(intro) and intro.has_method("skip"):
		intro.skip()
	await ap.frames(5)
	ui.modal_required = false
	ui.close_modal()
	ui.cover_city(false)
	await ap.frames(10)
	ui.hud.visible = false

func restore() -> void:
	PcGraphics.level = ""
	graphics.set_level(original_level)
	graphics.governor_hold = false
	graphics.reset_watch()
	var light := sun()
	if light != null:
		light.shadow_enabled = true
	var view: Viewport = ui.get_viewport()
	# The player's level decides the upscaler again («light» on a graphics card: FSR 1).
	view.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if PcGraphics.level == "light" and not PcGraphics.cpu_drawn else Viewport.SCALING_3D_MODE_BILINEAR
	ui.apply_frame_pacing()

func sun() -> DirectionalLight3D:
	if not is_instance_valid(ui.stage):
		return null
	for node in ui.stage.get_children():
		if node is DirectionalLight3D:
			return node
	return null

func level(value: String) -> void:
	PcGraphics.level = ""   # set_level applies only a change
	graphics.set_level(value)
	restore_extras()

func restore_extras() -> void:
	var light := sun()
	if light != null:
		light.shadow_enabled = true
	ui.get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	ui.apply_frame_pacing()
	if is_instance_valid(ui.stage):
		ui.stage.update_visible_batches()

func measure(view: String, setting: String, picture: bool) -> void:
	var rid: RID = ui.get_viewport().get_viewport_rid()
	await ap.frames(warm_frames)
	var gpu := PackedFloat32Array()
	var frame := PackedFloat32Array()
	var last := Time.get_ticks_usec()
	for i in sample_frames:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frame.append((now - last) / 1000.0)
		last = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	gpu.sort()
	frame.sort()
	var row := {"view": view, "setting": setting, "gpu_ms": snappedf(gpu[gpu.size() / 2], 0.01), "gpu_p90_ms": snappedf(gpu[int(gpu.size() * 0.9)], 0.01),
		"frame_ms": snappedf(frame[frame.size() / 2], 0.01),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)}
	rows.append(row)
	print("AUTOPLAY_GPU %s | %s | gpu %.2f ms (p90 %.2f) | frame %.2f ms | %d prims | %d draws" % [view, setting, row.gpu_ms, row.gpu_p90_ms, row.frame_ms, row.primitives, row.draw_calls])
	if picture:
		await ap.shot("gpu-%s-%s" % [view, setting.validate_filename().replace(" ", "-")])
	ap.save_report()

## Every preset, then one setting at a time from «high».
func sweep(view: String, pictures: bool) -> void:
	var v: Viewport = ui.get_viewport()
	for preset in ["high", "balanced", "light"]:
		level(preset)
		await measure(view, "preset " + preset, pictures)
	level("high")
	v.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	await measure(view, "high without SMAA", pictures)
	level("high")
	v.msaa_3d = Viewport.MSAA_2X
	await measure(view, "high with MSAA 2x", pictures)
	level("high")
	RenderingServer.directional_shadow_atlas_set_size(4096, true)
	await measure(view, "high with shadow atlas 4096", pictures)
	level("high")
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM)
	await measure(view, "high with shadow filter medium", pictures)
	level("high")
	var light := sun()
	if light != null:
		light.shadow_enabled = false
		await measure(view, "high without sun shadow", false)
	level("high")
	PcGraphics.ambient_occlusion = false
	for env in PcGraphics.tuned_environments:
		PcGraphics._tune(env)
	await measure(view, "high without SSAO", pictures)
	level("high")
	v.mesh_lod_threshold = 1.0
	await measure(view, "high with mesh LOD 1 px", pictures)
	level("high")
	v.anisotropic_filtering_level = Viewport.ANISOTROPY_8X
	await measure(view, "high with anisotropy 8x", false)
	level("high")
	v.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	v.scaling_3d_scale = 0.77
	await measure(view, "high, 3D at 77 % with FSR", pictures)
	level(original_level)
