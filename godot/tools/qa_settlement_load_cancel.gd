extends SceneTree
## Close while the actor, landmark and arena loaders each own a GLB. Re-enter
## immediately with the reverse teardown order. No map bake or rendering.
## timeout 120s nice -n 10 godot --headless --verbose --path godot/project -s godot/tools/qa_settlement_load_cancel.gd

const Game = preload("res://src/forest_rescue/game/forest_game.gd")
const Rig = preload("res://src/forest_rescue/game/actor_rig.gd")
const World = preload("res://src/forest_rescue/world/forest_world.gd")
const Landmarks = preload("res://src/forest_rescue/world/forest_landmarks.gd")
const Kit = preload("res://src/forest_rescue/world/forest_kit.gd")
const Rules = preload("res://src/forest_rescue/world/forest_layout_rules.gd")
const ACTORS := ["res://assets/forest_rescue/humans/lf_squad_scout.glb",
	"res://assets/forest_rescue/humans/lf_squad_captain.glb"]

var checks := 0
var failures := 0
var cancelled := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", message)

func start_landmarks(marks: Landmarks, world: World) -> void:
	if not await marks.populate(world._setup_frame):
		cancelled += 1

func verify_closed(path: String) -> void:
	if path.is_empty():
		return
	var status := ResourceLoader.load_threaded_get_status(path)
	check(status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "unclaimed " + path)
	if status != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		# Keep the second entry independent even on a failing build.
		ResourceLoader.load_threaded_get(path)

func interrupt(index: int) -> void:
	var game := Game.new()
	var world := World.new()
	var marks := Landmarks.new()
	game.process_mode = Node.PROCESS_MODE_DISABLED
	world.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(game)
	root.add_child(world)
	# Mirror the parenting part of World.setup without its terrain bake.
	world.add_child(world._actors)
	world.add_child(world._props)
	world.landmarks = marks
	world.add_child(marks)
	marks.placements = [{"id": "lf_env_bridge27m"}]
	start_landmarks(marks, world)
	check(Landmarks._bones_mesh != null, "rib arches missing from first loading slice")
	check(Landmarks._proc_meshes.has("FossilFoot") == (index > 0), "arena meshes must use different slices")
	marks._request_arena_lod(2 - index)
	var arena := marks.arena_loading
	var actor: String = ACTORS[index]
	Rig.fetch(actor)
	# A fast worker can complete before inspection. Record the actual states
	# and assert ownership, independent of load speed.
	var pending := [ResourceLoader.load_threaded_get_status(actor),
		ResourceLoader.load_threaded_get_status(arena), ResourceLoader.load_threaded_get_status(Landmarks.STANDARD)]
	check(Rig.loading.has(actor), "actor request missing")
	check(not arena.is_empty(), "arena request missing")
	check(world._setup_waiting, "landmark setup did not yield")
	if index == 0:
		game.free()
		world.free()
	else:
		world.free()
		game.free()
	check(cancelled == index + 1, "landmark cancellation did not resume")
	check(Rig.loading.is_empty(), "actor still tracked")
	for path in [actor, arena, Landmarks.STANDARD]:
		verify_closed(path)
	print("LOAD_CANCEL entry=", index + 1, " actor/arena/landmark before close=", pending)

## The regular view can change two LODs during a single zoom out. Tear
## down the whole branch in the same frame, or detach and reuse it before
## another frame. In particular there must be no request left to join in
## PREDELETE after deleting an ancestor starts destroying materials.
func zoom_exit() -> void:
	var in_flight := 0
	for i in 12:
		var branch := Node3D.new()
		var marks := Landmarks.new()
		branch.process_mode = Node.PROCESS_MODE_DISABLED
		root.add_child(branch)
		branch.add_child(marks)
		marks._request_arena_lod(2 - i % 3)
		var path := marks.arena_loading
		check(not path.is_empty(), "arena zoom request skipped")
		marks._request_arena_lod((3 - i % 3) % 3)
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			in_flight += 1
		if i % 2 == 0:
			root.remove_child(branch)
			check(marks.arena_loading.is_empty() and marks.arena_wanted_lod < 0, "detached arena still waiting")
			verify_closed(path)
			root.add_child(branch)
			marks._request_arena_lod((3 - i % 3) % 3)
			path = marks.arena_loading
			check(not path.is_empty(), "re-entry skipped the next LOD")
		branch.queue_free()
		await process_frame
		verify_closed(path)
	print("ARENA_ZOOM_EXIT loops=12 in_progress=", in_flight)

func interrupt_rocks() -> void:
	var kit := Kit.new({}, null)
	var id: String = Rules.UNDERSTORY_KIT.rock[0]
	var paths := kit._kit_files(id)
	check(not paths.is_empty(), "missing outcrop")
	# The worker may already have completed before the first poll.
	var stop := func() -> bool: return false
	var complete := await kit.prepare_understory("rock", id, stop)
	check(Kit._cache.has("under:rock") == complete, "partially cached outcrop")
	for path in paths:
		verify_closed(path)
	check(await kit.prepare_understory("rock", id, resume_rocks), "outcrop retry")
	for path in paths:
		verify_closed(path)
	var entry := kit.understory_asset("rock", id)
	check(entry.kit and not entry.variants.is_empty(), "outcrop lost after retry")
	if entry.kit and not entry.variants.is_empty():
		test_offsets(kit, entry.variants[0].lods[2])


func test_offsets(kit, mesh: Mesh) -> void:
	var src := mesh.surface_get_arrays(0)
	# Same display offsets as the GLB, then a rotated, mirrored non-uniform scale.
	for basis: Basis in [Basis.IDENTITY, Basis(Vector3.UP, 0.73).scaled(Vector3(-1.2, 0.8, 1.4))]:
		var pose := Transform3D(basis, Vector3(0.00021, -0.00043, 0.00013))
		var copy: Mesh = kit._wind_mesh(mesh, pose)
		var dst := copy.surface_get_arrays(0)
		var normals := basis.inverse().transposed()
		var error := Vector3.ZERO
		var signs := true
		var vertices: PackedVector3Array = src[Mesh.ARRAY_VERTEX]
		var tangents: PackedFloat32Array = src[Mesh.ARRAY_TANGENT]
		var result: PackedFloat32Array = dst[Mesh.ARRAY_TANGENT]
		check(not vertices.is_empty() and tangents.size() == vertices.size() * 4, "mesh attributes")
		for i in vertices.size():
			var pos: Vector3 = dst[Mesh.ARRAY_VERTEX][i]
			var normal: Vector3 = dst[Mesh.ARRAY_NORMAL][i]
			error.x = maxf(error.x, pos.distance_to(pose * vertices[i]))
			error.y = maxf(error.y, normal.distance_to((normals * src[Mesh.ARRAY_NORMAL][i]).normalized()))
			var j: int = 4 * i
			var t := Vector3(tangents[j], tangents[j + 1], tangents[j + 2])
			var u := Vector3(result[j], result[j + 1], result[j + 2])
			error.z = maxf(error.z, u.distance_to((basis * t).normalized()))
			signs = signs and result[j + 3] == tangents[j + 3] * signf(basis.determinant())
		print("OUTCROP_VERTICES count=", vertices.size(), " max_error=", error, " handedness=", signs)
		check(error.x < 0.00001 and error.y < 0.0004 and error.z < 0.0004 and signs, "transformed outcrop")


func resume_rocks() -> bool:
	await process_frame
	return true


func run() -> void:
	root.disable_3d = true
	var orphan_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	interrupt(0)
	interrupt(1)
	await zoom_exit()
	await interrupt_rocks()
	await process_frame
	check(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) <= orphan_before, "orphan node")
	print("QA_SETTLEMENT_LOAD_CANCEL checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
