extends SceneTree
## The original client data has three live Tenerys. They are still legitimate
## server hunt targets. None should wander, emit cues, or be tappable in town.
var total := 0
var errors := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	total += 1
	if not ok:
		push_error(what)
		errors += 1

func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var scene = load("res://src/landscape.gd").new()
	root.add_child(scene)
	var state: Dictionary = data.demo.duplicate(true)
	state.armies = []
	var original: Array = state.encounters.duplicate(true)
	check(original.size() == 3, "the regression needs all three original patrols")
	await scene.setup(data, state, "city", {})
	var clock := float(state.serverTime)
	for row in state.encounters:
		check(row.species == "tenerys" and row.status == "alive", "expected live Tenerys")
		scene.target = scene.ground_point(scene.point(row.position))
		scene.zoom = 42.0
		scene.update_camera(0, true)
		for sec in [0, 5, 10, 15, 20]:
			scene.present_creatures(state, clock + 1000.0 * sec, 1.0/30.0)
			await process_frame
			check(scene.creatures.get_child_count() == 0, "unexpected roaming model")
			check(scene.creature_markers.is_empty(), "unexpected idle tap target")
			check(scene.patrol_routes.is_empty(), "unexpected ambient movement")
		# Explicit hunt. One targeted creature, never the two bystanders.
		state.armies = [{"id":"hunters", "status":"outbound", "target":row.id}]
		scene.present_creatures(state, clock, 1.0/30.0)
		await process_frame
		check(scene.creatures.get_child_count() == 1 and scene.creatures.has_node(NodePath(row.id)), "missing hunt target")
		check(scene.creature_markers.size() == 1 and scene.creature_markers.front().id == row.id, "wrong hunt target")
		state.armies.clear()
		scene.present_creatures(state, clock + 1000, 1.0/30.0)
		await process_frame
		check(scene.creatures.get_child_count() == 0 and scene.creature_markers.is_empty(), "residual actor after returning")
		check(scene.patrol_routes.is_empty(), "residual path after returning")
		# A new projection can omit a finished hunt entirely.
		state.armies = [{"id":"hunters", "status":"outbound", "target":row.id}]
		scene.present_creatures(state, clock + 2000, 1.0/30.0)
		await process_frame
		check(scene.patrol_routes.has(row.id), "test hunt did not prime the route cache")
		scene.present_creatures({"encounters":[], "armies":[]}, clock + 3000, 1.0/30.0)
		await process_frame
		check(scene.patrol_routes.is_empty() and scene.creatures.get_child_count() == 0, "removed target survived a new projection")
		state.armies.clear()
	check(state.encounters == original, "encounter records changed")
	scene.queue_free()
	await process_frame
	await process_frame
	print("QA_NO_CITY_PATROLS checks=%d failures=%d" % [total, errors])
	quit(1 if errors else 0)
