extends SceneTree
# Real recruitment stage, TouchScroll forwarding and the active combat presenter.
# godot --headless --path godot/project -s qa_english_v4.gd
const Stage = preload("res://src/unit_stage.gd")
const Touch = preload("res://src/touch_scroll.gd")
const Combat = preload("res://combat_v010/runtime/combat_v010_presenter.gd")
const UNITS := ["ENG-01","ENG-02","ENG-03","ENG-04","ENG-06"]
const BONES := [67,67,69,67,91]
const TITLES := ["Spearman","Swordsman","English Longbowman","Crossbowman","Knight"]
# 1036.13 recruitment poses, in skeleton space at t=0. One landmark per limb.
const MARKS := ["wrist.L", "wrist.R", "foot.L", "foot.R"]
const OPENING_POSE := {
	"ENG-01": [Vector3(0.32969, 0.94661, 0.18474), Vector3(-0.41060, 1.21966, 0.11193), Vector3(0.26598, 0.07585, 0.12143), Vector3(-0.22755, 0.08313, 0.08139)],
	"ENG-02": [Vector3(0.28642, 0.97042, -0.01198), Vector3(-0.31657, 1.00811, 0.00686), Vector3(0.22235, 0.08856, -0.03083), Vector3(-0.20351, 0.08856, -0.03083)],
	"ENG-03": [Vector3(0.69276, 1.45650, -0.02398), Vector3(-0.10792, 1.44594, 0.16267), Vector3(0.32426, 0.09499, -0.11966), Vector3(-0.30316, 0.09077, 0.12131)],
	"ENG-04": [Vector3(0.37850, 1.00990, 0.04867), Vector3(0.00646, 1.09772, 0.22756), Vector3(0.12185, 0.08599, -0.10314), Vector3(-0.19503, 0.08599, 0.07982)],
	"ENG-06": [Vector3(0.27751, 1.72900, 0.42274), Vector3(-0.28367, 1.85900, 0.06872), Vector3(0.26022, 0.96200, 0.32269), Vector3(-0.42654, 0.96200, -0.07381)],
}
var failures := 0
var checks := 0
var shots := ""

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			shots = arg.trim_prefix("--shots=")
			DirAccess.make_dir_recursive_absolute(shots)
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		push_error(what)
		failures += 1

func rotate(stage: Stage, touch: Touch) -> void:
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = true
	var start := stage.spin
	stage._gui_input(mouse)
	var move := InputEventMouseMotion.new()
	move.relative = Vector2(104,0)
	stage._gui_input(move)
	mouse.pressed = false
	stage._gui_input(mouse)
	check(stage.spin > start and not stage.dragging, stage.unit_id + " mouse drag")
	var turned := stage.spin
	var finger := InputEventScreenTouch.new()
	finger.index = 2
	finger.position = stage.get_global_rect().get_center()
	finger.pressed = true
	touch._input(finger)
	var slide := InputEventScreenDrag.new()
	slide.index = finger.index
	slide.position = finger.position - Vector2(104,0)
	touch._input(slide)
	finger.pressed = false
	finger.position = slide.position
	touch._input(finger)
	check(stage.spin < turned and is_equal_approx(stage.spin, start) and not stage.dragging, stage.unit_id + " touch drag")
	stage.spin_velocity = 0.0

func field_check(id: String, path: String, bones: int) -> void:
	var actor: Node3D = load(path).instantiate()
	root.add_child(actor)
	Combat.ready_now("troop", id)
	var installed := Combat.install(actor, "troop", id)
	check(installed, id + " combat library")
	if installed:
		var info := Combat.info(actor)
		var player: AnimationPlayer = info.player
		var skel: Skeleton3D = actor.find_children("*", "Skeleton3D", true, false)[0]
		check(skel.get_bone_count() == bones, id + " field rig")
		var window := Combat.attack_window(actor, 0.0)
		check(Combat.strike_window(id, info.ranged).distance_to(window) < 1.0 and window.y > 0.0, id + " timing")
		var clips := ["idle","walk","run","attack_a","attack_b","hit","death"]
		if id == "ENG-06": clips.append("trot")
		if id == "ENG-04": clips.append("reload")
		if id in ["ENG-01", "ENG-02"]: clips.append("block")
		for key in clips:
			var name := Combat.animation_name(info, key)
			check(player.has_animation(name), id + " missing " + name)
			if not player.has_animation(name):
				continue
			var clip := player.get_animation(name)
			var valid := true
			for i in clip.get_track_count():
				var path_to_bone := clip.track_get_path(i)
				if path_to_bone.get_subname_count() > 0:
					valid = valid and skel.find_bone(path_to_bone.get_subname(0)) >= 0
			check(valid, id + " binding " + name)
			player.play(name, 0.0)
			for k in 17:
				player.seek(clip.length * float(k) / 16.0, true)
				for b in bones:
					var pose := skel.get_bone_global_pose(b)
					valid = valid and pose.is_finite()
			check(valid, id + " pose " + name)
			if id == "ENG-03" and key.begins_with("attack"):
				var prop := skel.find_bone("nocked_arrow")
				player.seek(info.release_ms * 0.001 - 0.04, true)
				var before := skel.get_bone_pose_scale(prop).x
				player.seek(info.release_ms * 0.001 + 0.04, true)
				check(before > 0.99 and skel.get_bone_pose_scale(prop).x < 0.01, id + " event sync")
		Combat.release(actor)
	actor.free()

func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	Combat.set_enabled(true)
	var panel := Control.new()
	panel.size = Vector2(640,660)
	root.add_child(panel)
	var touch := Touch.new()
	touch.size = panel.size
	panel.add_child(touch)
	touch.press_root = panel
	touch.set_modal_active(true)
	var stage := Stage.new()
	stage.position = Vector2(54,18)
	stage.size = Vector2(532,608)
	stage.setup(data, UNITS[0], 1, TITLES[0])
	panel.add_child(stage)
	stage.attach_backdrop(panel)
	stage.build_world()
	for idx in UNITS.size():
		var id: String = UNITS[idx]
		var previous := stage.model
		if idx > 0:
			stage.show_unit(id, [1,3,2,3,5][idx], TITLES[idx])
		var limit := Time.get_ticks_msec() + 30000
		while (stage.model == null or stage.model == previous) and Time.get_ticks_msec() < limit:
			await process_frame
		if not is_instance_valid(stage.model) or stage.model == previous:
			check(false, id + " stage timeout")
			break
		var player: AnimationPlayer = stage.model.find_children("*", "AnimationPlayer", true, false)[0]
		var skel: Skeleton3D = stage.model.find_children("*", "Skeleton3D", true, false)[0]
		check(stage.model.scene_file_path == data.unitModels[id].preview, id + " wrong scene")
		check(skel.get_bone_count() == BONES[idx], id + " showcase rig")
		check(player.current_animation == "Recruit_Showcase" and player.get_animation("Recruit_Showcase").loop_mode == Animation.LOOP_LINEAR, id + " stance")
		check(not Stage.portrait(id) == null and not Stage.portrait(id,true) == null, id + " portraits")
		check(absf(stage.model.rotation.y) < 0.0001, id + " unexpected yaw on preview")
		player.seek(0.0, true)
		for n in MARKS.size():
			var bone := skel.find_bone(MARKS[n])
			var expected: Vector3 = OPENING_POSE[id][n]
			check(bone >= 0 and skel.get_bone_global_pose(bone).origin.distance_to(expected) < 0.003,
				id + " changed opening pose " + MARKS[n])
		rotate(stage,touch)
		if not shots.is_empty() and DisplayServer.get_name() != "headless":
			stage.set_process(false)
			for angle in [0,90,180,270]:
				stage.turntable.rotation.y = deg_to_rad(angle)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				var image := stage.viewport.get_texture().get_image()
				image.save_png(shots.path_join("%s_%03d.png" % [id,angle]))
			stage.set_process(true)
		field_check(id, data.unitModels[id].field, BONES[idx])
		print("ENGLISH_V4 ",id," ",skel.get_bone_count()," bones ",player.current_animation)
		await process_frame
	touch.set_modal_active(false)
	panel.queue_free()
	await process_frame
	print("QA_ENGLISH_V4 checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
