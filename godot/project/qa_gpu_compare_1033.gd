extends SceneTree
## QA only: the same frame of the settlement drawn with different values of one GPU setting, saved
## as PNG with the renderer's GPU time, to tell which settings change the picture and what they cost.
##   xvfb-run godot --path . --rendering-driver vulkan --resolution 1920x1080 -s qa_gpu_compare_1033.gd -- --out=<dir>

var game: Node
var out := "user://gpu-compare"

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	DirAccess.make_dir_recursive_absolute(out)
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

func capture(label: String) -> void:
	var rid := root.get_viewport_rid()
	await frames(4)
	var gpu := 0.0
	var cpu := 0.0
	for i in 6:
		await RenderingServer.frame_post_draw
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		cpu += RenderingServer.viewport_get_measured_render_time_cpu(rid)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.save_png(out.path_join(label + ".png"))
	print("GPU_COMPARE %s gpu_ms=%.2f cpu_ms=%.2f" % [label, gpu / 6.0, cpu / 6.0])

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	await until(func(): return game.launch_done and is_instance_valid(game.stage) and not game.scene_loading, 1200.0)
	print("GPU_COMPARE launched")
	# The first launch's intro and choice stand over the city: away for the comparison.
	await until(func(): return game.story_flow.intro != null or game.modal.visible, 300.0)
	if game.story_flow.intro != null and is_instance_valid(game.story_flow.intro):
		game.story_flow.intro.skip()
	await frames(5)
	game.close_modal()
	game.hud.visible = false
	var stage: Node = game.stage
	stage.target = Vector3(5, 0, -4)
	stage.zoom = 70.0
	await frames(30)
	RenderingServer.directional_shadow_atlas_set_size(8192, true)
	await capture("shadow-8192")
	RenderingServer.directional_shadow_atlas_set_size(4096, true)
	await capture("shadow-4096")
	RenderingServer.directional_shadow_atlas_set_size(8192, true)
	await capture("shadow-8192-again")
	var view := root
	view.msaa_3d = Viewport.MSAA_2X
	await capture("msaa-2x")
	view.msaa_3d = Viewport.MSAA_4X
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	await capture("no-smaa")
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	await capture("baseline-again")
	quit(0)
