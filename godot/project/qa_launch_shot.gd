extends SceneTree
## Build 1026: still of the launch screen (the DRENOVAR emblem without its square background,
## large over the keep). At the phone's 2532×1170 (layout 1366×630).
##   xvfb-run -a -s "-screen 0 2532x1170x24" godot --path godot/project --rendering-driver vulkan \
##     -s qa_launch_shot.gd -- --out=/abs/file.png

const LaunchScreen = preload("res://src/launch_screen.gd")

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	root.size = Vector2i(2532, 1170)
	root.content_scale_size = Vector2i(1366, 630)
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	var screen := LaunchScreen.new()
	root.add_child(screen)
	screen.show_step("Готовим поселение…", 52)
	for i in 50:
		await process_frame
	var crest: Control = screen.panel.find_child("Crest", true, false)
	print("CREST rect ", crest.get_global_rect() if crest != null else Rect2())
	if not out.is_empty() and DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out)
		print("SHOT ", out)
	quit(0)
