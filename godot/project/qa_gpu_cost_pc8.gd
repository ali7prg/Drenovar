extends SceneTree
## QA only (1033 pc8): what each PC graphics setting costs the renderer on the same frames — the
## settlement at three zooms and the world map — measured as the renderer's GPU time per frame
## (RenderingServer.viewport_get_measured_render_time_gpu). Absolute numbers depend on the device (on
## a software rasterizer they are seconds); the ratios between settings tell what to cut first.
##   DRENOVAR_PC=1 xvfb-run godot --path . --rendering-driver vulkan --rendering-method forward_plus \
##     --resolution 1280x720 -s qa_gpu_cost_pc8.gd -- --server=http://127.0.0.1:8801 --out=<json>
## (the V6 fixture godot/tools/qa-v6-1022-server.mjs with DRENOVAR_QA_ADVENTURE=1: settlement and forest).

const PcGraphics = preload("res://src/pc/pc_graphics.gd")
var game: Node
var out := "user://gpu-cost.json"
var rows: Array = []
var samples := 5

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		if arg.begins_with("--samples="):
			samples = int(arg.trim_prefix("--samples="))
	call_deferred("run")

func until(condition: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true

func frames(n: int) -> void:
	for i in n:
		await process_frame

## The renderer's GPU and CPU time per frame on the current view and settings (mean of `samples`).
func measure(view: String, config: String) -> Dictionary:
	var rid := root.get_viewport_rid()
	await frames(3)
	var gpu := PackedFloat32Array()
	var cpu := PackedFloat32Array()
	for i in samples:
		await RenderingServer.frame_post_draw
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu())
	gpu.sort()
	var row := {"view": view, "config": config, "gpu_ms": snappedf(gpu[gpu.size() / 2], 0.01), "cpu_ms": snappedf(cpu[cpu.size() / 2], 0.01),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)}
	rows.append(row)
	print("GPU_COST %-10s %-28s gpu %8.2f ms  cpu %7.2f ms  prims %d  draws %d" % [view, config, row.gpu_ms, row.cpu_ms, row.primitives, row.draw_calls])
	return row

func level(value: String) -> void:
	var graphics: Node = game.pc_profile.get("graphics") if game.pc_profile != null else null
	if graphics == null:
		graphics = root.find_child("PcGraphics", true, false)
	PcGraphics.level = "" # force apply
	graphics.call("set_level", value)
	game.stage.camera_dirty = true

func sun() -> DirectionalLight3D:
	for node in game.stage.get_children():
		if node is DirectionalLight3D:
			return node
	return null

## Every setting on its own, from «high».
func sweep(view: String) -> void:
	var v := root
	for preset in ["high", "balanced", "light"]:
		level(preset)
		await measure(view, "preset " + preset)
	level("high")
	PcGraphics.ambient_occlusion = false
	for env in PcGraphics.tuned_environments:
		PcGraphics._tune(env)
	await measure(view, "high, no SSAO")
	level("high")
	v.msaa_3d = Viewport.MSAA_2X
	await measure(view, "high, MSAA 2x")
	v.msaa_3d = Viewport.MSAA_DISABLED
	await measure(view, "high, no MSAA (SMAA)")
	v.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	await measure(view, "high, no MSAA, FXAA")
	v.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	await measure(view, "high, no MSAA, no SMAA")
	level("high")
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	await measure(view, "high, shadow filter soft-low")
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_HARD)
	await measure(view, "high, shadow filter hard")
	level("high")
	RenderingServer.directional_shadow_atlas_set_size(4096, true)
	await measure(view, "high, shadow atlas 4096")
	level("high")
	var light := sun()
	if light != null:
		light.shadow_enabled = false
		await measure(view, "high, no sun shadow")
		light.shadow_enabled = true
	level("high")
	for scale in [0.77, 0.67, 0.5]:
		v.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
		v.scaling_3d_scale = scale
		await measure(view, "high, FSR1 %.2f" % scale)
	v.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	v.scaling_3d_scale = 1.0
	level("high")
	PcGraphics.detail_reach = 1.0
	PcGraphics.forest_lod_bias = 1.0
	game.stage.update_visible_batches()
	await measure(view, "high, detail reach 1.0")
	level("high")
	game.stage.update_visible_batches()

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	await until(func(): return game.launch_done and is_instance_valid(game.stage) and not game.scene_loading, 1200.0)
	await until(func(): return str(game.stage.get("forest_attach_state")) == "attached", 600.0)
	await frames(10)
	game.close_modal()
	game.hud.visible = false
	print("GPU_COST adapter=", RenderingServer.get_video_adapter_name(), " type=", RenderingServer.get_video_adapter_type(), " size=", root.size)
	for pose in [["city 40", 40.0], ["city 70", 70.0], ["city 110", 110.0]]:
		game.stage.target = Vector3(5, 0, -4)
		game.stage.zoom = pose[1]
		await frames(20)
		await sweep(pose[0])
	game.show_scene("world")
	await until(func(): return game.map_name == "world" and not game.scene_loading, 600.0)
	await frames(30)
	await sweep("world")
	var file := FileAccess.open(out, FileAccess.WRITE)
	file.store_string(JSON.stringify({"adapter": RenderingServer.get_video_adapter_name(), "size": var_to_str(root.size), "rows": rows}, " "))
	quit(0)
