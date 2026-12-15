extends SceneTree
## Run after importing the project with Godot 4.6.3.
const Intro = preload("res://src/story/story_intro.gd")

class Ground extends Node3D:
	func ground_point(pos: Vector3) -> Vector3:
		return pos

func _initialize() -> void:
	test.call_deferred()

var failures := 0

# Export templates compile out assert(), including any calls inside it.
func check(ok: bool) -> void:
	if not ok:
		failures += 1
		push_error("Civilian portrait check failed")

func test() -> void:
	var intro := Intro.new()
	root.add_child(intro)
	intro.stage = Ground.new()
	root.add_child(intro.stage)
	intro.root = intro.stage
	var people := {"danko":"quarry_worker", "lada":"courier", "tim":"ferryman", "sava":"miller",
		"ostap":"cooper", "vesna":"herbalist", "mitya":"courier", "worker":"quarry_worker"}
	for id: String in people:
		var scale := 0.7 if id == "mitya" else 1.0
		var actor := intro.human(id, people[id], scale)
		check(actor.player != null)
		for level in [0, 1, 2]:
			actor.set_lod(level, true)
			var mesh: MeshInstance3D = actor.lods[level][0]
			check(mesh.visible)
			if level == 2:
				continue
			var portrait := mesh.get_active_material(1) as ShaderMaterial
			check(portrait.get_shader_parameter("portrait"))
			check(portrait.get_shader_parameter("albedo_texture") is Texture2D)
			check((portrait.get_shader_parameter("albedo_uv2") == true) == (id in ["mitya", "worker"]))
		actor.set_lod(0)
		for move in ["lf_civilian_follow", "lf_civilian_follow_tired", "lf_civilian_exit", "lf_story_run"]:
			check_gait(actor, move)
		for clip in ["lf_story_run", "lf_story_sit_down", "lf_civilian_follow_tired"]:
			check(actor.play([clip], 0.0, true))
			actor.player.advance(0.21)
		intro.walk(id, [Vector2(0, 1.2), Vector2(1.2, 1.2)], 1.2, ["lf_civilian_follow"])
		check(is_equal_approx(actor.player.speed_scale, 1.2 / (actor.ground_speed("lf_civilian_follow", 1.2) * scale)))
		for step in 121:
			intro.update_walkers(1.0 / 60.0)
			actor.player.advance(1.0 / 60.0)
			if step == 58:
				check(actor.rotation.y > 0.0)
		check(actor.position.is_equal_approx(Vector3(1.2, 0, 1.2)))
		check(not intro.walkers.has(id))
	if failures > 0:
		quit(1)
		return
	print("PASS: eight faces, three detail levels, story clips, scaled gait, corner and arrival")
	quit()
func point(skeleton: Skeleton3D, bone: String) -> Vector3:
	return skeleton.get_bone_global_pose(skeleton.find_bone(bone)).origin

func check_gait(actor: Node3D, clip: String) -> void:
	var sk: Skeleton3D = actor.model.find_children("*", "Skeleton3D", true, false)[0]
	var player: AnimationPlayer = actor.player
	check(actor.play([clip], 0.0, true))
	var running := clip == "lf_story_run"
	var period := 1.12 if clip == "lf_civilian_exit" else player.current_animation_length
	var feet := [[], []]
	var max_wrist := 0.0
	var min_knee := 180.0
	var max_knee := 0.0
	var min_elbow := 180.0
	var max_elbow := 0.0
	for frame in 80:
		player.seek(period * frame / 80.0, true)
		for index in 2:
			var side: String = ["Left", "Right"][index]
			var leg := point(sk, side + "UpperLeg")
			var knee := point(sk, side + "LowerLeg")
			var ankle := point(sk, side + "Foot")
			var shoulder := point(sk, side + "UpperArm")
			var elbow := point(sk, side + "LowerArm")
			var wrist := point(sk, side + "Hand")
			var finger := point(sk, side + "Middle1")
			feet[index].append(ankle)
			var bend := rad_to_deg((knee-leg).signed_angle_to(ankle-knee, Vector3.RIGHT))
			var flex := rad_to_deg((elbow-shoulder).signed_angle_to(wrist-elbow, Vector3.LEFT))
			var carpal := rad_to_deg((wrist-elbow).angle_to(finger-wrist))
			max_wrist = maxf(max_wrist, carpal)
			min_knee = minf(min_knee, bend)
			max_knee = maxf(max_knee, bend)
			min_elbow = minf(min_elbow, flex)
			max_elbow = maxf(max_elbow, flex)
	var asymmetry := 0.0
	var slip := 0.0
	for frame in 80:
		var opposite: Vector3 = feet[1][(frame+40)%80]
		opposite.x *= -1.0
		asymmetry = maxf(asymmetry, opposite.distance_to(feet[0][frame]))
		if not running and frame >= 10 and frame <= 33:
			var dz: float = feet[0][frame].z - feet[0][10].z
			slip = maxf(slip, absf(dz + actor.ground_speed(clip, 0.0) * period * (frame-10) / 80.0))
	print(actor.actor_id, " ", clip, " knee %.1f..%.1f elbow %.1f..%.1f wrist %.1f mirror %.1f mm" % [min_knee,max_knee,min_elbow,max_elbow,max_wrist,1000*asymmetry], "" if running else " slip %.1f mm" % (1000*slip))

	# Signed angles distinguish a straightening limb from an inverted joint.
	check(min_knee > 2.0 and max_knee < (130.0 if running else 85.0))
	check(min_elbow > 2.0 and max_elbow < (115.0 if running else 50.0))
	check(max_wrist < 22.0)
	check(asymmetry < 0.008)
	if not running:
		check(slip < 0.004)
