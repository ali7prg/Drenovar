extends SceneTree
## Records the story intro as the player sees it (QA, not shipped): boots the real game against a
## server (local V6 fixture with the story module), lets story_flow start the intro for the new
## settlement by itself, keeps recording a few seconds of the hand-off (quest flag on the town hall
## view) and quits. Run with Movie Maker for a frame-exact video with sound:
##   xvfb-run -s "-screen 0 2532x1170x24" godot --path . --rendering-driver vulkan --rendering-method mobile \
##     --resolution 2532x1170 --fixed-fps 30 --write-movie /abs/intro.avi -s qa_story_record.gd -- \
##     --server=http://127.0.0.1:8800 --marks=/abs/marks.txt
## marks.txt gets the drawn-frame numbers of the intro start/end (to trim the loading frames).
## Resumable (a container that restarts during a three-hour software render):
##   --frames-dir=/abs/dir   no Movie Maker: from the intro's t = 0 every frame is saved as
##                           dir/f_00000.jpg, ...; frames already on disk are not drawn again (the
##                           render loop is off while the timeline runs through them), so a run
##                           after a restart continues where the last one stopped.
##   --no-render             with Movie Maker, the sound pass: nothing is drawn from t = 0, the .avi keeps the
##                           frame-exact audio for the frames of the --frames-dir pass.

var game: Node
var marks_path := ""
var marks: PackedStringArray = []
var tail_frames := 150
var frames_dir := ""
var no_render := false
var frame_index := 0

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--marks="):
			marks_path = arg.trim_prefix("--marks=")
		elif arg.begins_with("--tail="):
			tail_frames = int(arg.trim_prefix("--tail="))
		elif arg.begins_with("--frames-dir="):
			frames_dir = arg.trim_prefix("--frames-dir=")
		elif arg == "--no-render":
			no_render = true
	call_deferred("run")

func mark(text: String) -> void:
	var line := "%s frame=%d" % [text, Engine.get_frames_drawn()]
	print("RECORD ", line)
	marks.append(line)
	if not marks_path.is_empty():
		var file := FileAccess.open(marks_path, FileAccess.WRITE)
		file.store_string("\n".join(marks) + "\n")

## One frame of the recording: drawn and saved, or (already on disk) run through undrawn.
func next_frame() -> void:
	if frames_dir.is_empty():
		await process_frame
		return
	var path := frames_dir.path_join("f_%05d.jpg" % frame_index)
	frame_index += 1
	if FileAccess.file_exists(path):
		RenderingServer.render_loop_enabled = false
		await process_frame
		return
	RenderingServer.render_loop_enabled = true
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	image.save_jpg(path + ".part", 0.92)
	DirAccess.rename_absolute(path + ".part", path)

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 1800000
	while Time.get_ticks_msec() < deadline:
		var flow: Node = game.get("story_flow")
		if flow != null and flow.intro != null and is_instance_valid(flow.intro):
			break
		await process_frame
	var intro: Node = game.story_flow.intro if game.get("story_flow") != null else null
	if intro == null or not is_instance_valid(intro):
		mark("NO_INTRO")
		quit(1)
		return
	mark("intro_begin")
	while is_instance_valid(intro) and intro.t < 0.0:
		await process_frame
	mark("intro_t0")
	# (not before: the world's loading draws its impostors)
	if no_render:
		RenderingServer.render_loop_enabled = false
	# (a lambda captures locals by value, so the end is read off the intro itself)
	while is_instance_valid(intro) and intro.running:
		await next_frame()
	mark("intro_end")
	for i in tail_frames:
		await next_frame()
	mark("tail_end flag=%s title=%s" % [str(game.story_flow.flag.visible), game.story_flow.flag_title.text])
	quit(0)
