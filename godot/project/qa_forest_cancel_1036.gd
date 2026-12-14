extends SceneTree
## Cancel before the first data handoff. A suspended callback used to retain
## the atlas + masks (~10.5 MiB) each time a cold scene was removed.

const Forest = preload("res://src/forest_rescue/world/forest_world.gd")
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")

class Stage extends Node3D:
	var data := {}

var checks := 0
var failures: Array[String] = []
var cancelled := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("QA_FAIL ", label)

func _initialize() -> void:
	call_deferred("run")

func start(world: Node3D, stage: Stage) -> void:
	if not await world.setup(stage, []):
		cancelled += 1

func run() -> void:
	var samples := []
	for i in 6:
		var stage := Stage.new()
		root.add_child(stage)
		var world := Forest.new()
		stage.add_child(world)
		var ref: WeakRef = weakref(world)
		start(world, stage)
		check(world.setup_stage == "data" and world._tasks.size() == 1, "suspended on data")
		if i % 2:
			stage.queue_free()
			await process_frame
		else:
			stage.free()
		for frame in 4:
			await process_frame
		check(ref.get_ref() == null and cancelled == i + 1, "caller sees cancellation once")
		check(not Forest._cache.has("atlas"), "cancelled data did not enter the cache")
		check(Fog._noise_task == -2 and Fog._noise_image != null, "noise collected for reuse")
		samples.append(OS.get_static_memory_usage())
	# Exclude initial shared noise and allocator warmup. One retained atlas alone
	# is over ten times this budget. The CI editor binary provides memory counters.
	check(samples[1] > 0 and samples.back() - samples[1] < 1024 * 1024, "no retained data set")
	print("QA_FOREST_CANCEL ", JSON.stringify({"checks":checks, "failures":failures, "bytes":samples}))
	quit(0 if failures.is_empty() else 1)
