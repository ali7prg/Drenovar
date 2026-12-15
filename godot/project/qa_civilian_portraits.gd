extends SceneTree
## Run after importing the project with Godot 4.6.3.
const Intro = preload("res://src/story/story_intro.gd")

class Ground extends Node3D:
	func ground_point(pos: Vector3) -> Vector3:
		return pos

func _initialize() -> void:
	test.call_deferred()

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
		assert(actor.player != null)
		for level in [0, 1, 2]:
			actor.set_lod(level, true)
			var mesh: MeshInstance3D = actor.lods[level][0]
			assert(mesh.visible)
			if level == 2:
				continue
			var portrait := mesh.get_active_material(1) as ShaderMaterial
			assert(portrait.get_shader_parameter("portrait"))
			assert(portrait.get_shader_parameter("albedo_texture") is Texture2D)
			assert((portrait.get_shader_parameter("albedo_uv2") == true) == (id in ["mitya", "worker"]))
		actor.set_lod(0)
		for clip in ["lf_story_run", "lf_story_sit_down", "lf_civilian_follow_tired"]:
			assert(actor.play([clip], 0.0, true))
			actor.player.advance(0.21)
		intro.walk(id, [Vector2(0, 1.2), Vector2(1.2, 1.2)], 1.2, ["lf_civilian_follow"])
		assert(is_equal_approx(actor.player.speed_scale, 1.2 / (actor.ground_speed("lf_civilian_follow", 1.2) * scale)))
		for step in 121:
			intro.update_walkers(1.0 / 60.0)
			actor.player.advance(1.0 / 60.0)
			if step == 58:
				assert(actor.rotation.y > 0.0)
		assert(actor.position.is_equal_approx(Vector3(1.2, 0, 1.2)))
		assert(not intro.walkers.has(id))
	print("PASS: eight faces, three detail levels, story clips, scaled gait, corner and arrival")
	quit()
