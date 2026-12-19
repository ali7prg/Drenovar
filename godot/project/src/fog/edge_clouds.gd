extends Node3D
## Build 1035 «туман как в Viking Rise»: clouds at the edge of the known land for a settlement drawn WITHOUT
## the forest adventure layer (the server projects no adventure, or the forest_rescue_v1 rollback flag is
## off). Then the 1021 forest reaches ±129 m and bare ground lies beyond it, which the camera shows at its
## pan limits. A fixed bank hides the bare terrain even when zoomed out to 190 m:
## the same cloud deck as the forest layer's fog (ForestFog, forest_fog.gdshader) in its edge mode — no
## server cells, a fixed rounded square of clear land (ForestFog.set_target_sdf), no receivers, no dim.
##
## Cost: nothing at all on the normal path (landscape.gd loads this script only for a state without the
## adventure). Otherwise built once with the heavy parts on worker threads (noise, the shell, the height
## map from a cached 4 m grid of the 1021 ground); one shell, overdraw 1, uniform-only animation, fragments
## over the known land discarded. Freed as soon as a forest layer exists (it draws its own fog).

const TownGrade = preload("res://src/town_grade.gd")
const SCRIPT_PATH := "res://src/fog/edge_clouds.gd"
const FOG_PATH := "res://src/forest_rescue/world/forest_fog.gd"
const CLEAR_HALF := 124.0         # the known land: the 1021 forest reaches ±129 m (its last trees in the wisps)
const CORNER := 46.0              # its corners rounded (m): the woods thin out there
const GRID_STEP := 4.0            # cached ground heights (m), over ±GRID_HALF; clamped beyond
const GRID_HALF := 164.0
const GRACE := 4.0              # s without the adventure before building (a state with it may follow)

var stage: Node3D
var fog: Node3D
var building := false
var _timer := 0.0
var _grid: GroundGrid
var _grace := GRACE


## landscape.gd hook (present_city): starts the edge clouds once for this stage.
static func track(host: Node3D) -> void:
	if host == null or host.has_node("EdgeClouds"):
		return
	var node: Node3D = (load(SCRIPT_PATH) as GDScript).new()
	node.name = "EdgeClouds"
	node.stage = host
	host.add_child(node)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.5
	var world: Variant = stage.get("forest_world") if is_instance_valid(stage) else null
	if not is_instance_valid(stage) or (world is Node and is_instance_valid(world)):
		queue_free()
		return
	if fog == null and not building:
		var attach := String(stage.get("forest_attach_state"))
		var adventure: Variant = (stage.get("forest_last_state") as Dictionary).get("adventure")
		if attach == "attaching" or (adventure is Dictionary and not attach in ["off", "failed"]):
			_grace = GRACE        # the forest layer is coming: it draws its own fog
			return
		_grace -= 0.5
		if _grace <= 0.0:
			building = true
			_build(self, get_tree())
	elif fog != null:
		var still := _reduced_motion()
		if still != bool(fog.reduced_motion):
			fog.set_reduced_motion(still)


func _reduced_motion() -> bool:
	var node: Node = stage.get_parent()
	while node != null and not ("reduced_motion" in node and "forest_game" in node):
		node = node.get_parent()
	return node != null and bool(node.get("reduced_motion"))


## Signed distance (m, + inside) to the rounded square of known land.
static func clear_sdf(x: float, z: float) -> float:
	var q := Vector2(absf(x), absf(z)) - Vector2.ONE * (CLEAR_HALF - CORNER)
	var outside := Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - CORNER
	return -outside


## Only this job owns the sampled heights and prepared mesh data. The callable used
## on the worker is a static method bound to a snapshot, never a scene node.
class GroundGrid:
	const _n := int(GRID_HALF * 2.0 / GRID_STEP) + 1
	var _heights := PackedFloat32Array()
	var prepared := {}
	var task := -1

	# Each pending job can outlive its map. The final window exit wakes the
	# same waiter as a normal frame so that no suspended stack retains a grid.
	signal advanced(stopping: bool)

	func step() -> void:
		advanced.emit(false)

	func stop() -> void:
		advanced.emit(true)

	func finish() -> void:
		if task >= 0:
			WorkerThreadPool.wait_for_task_completion(task)
			task = -1

	func bake(sample: Callable, fog_script: GDScript) -> void:
		_heights.resize(_n * _n)
		for j in _n:
			for i in _n:
				_heights[j * _n + i] = float(sample.call(-GRID_HALF + i * GRID_STEP, -GRID_HALF + j * GRID_STEP))
		prepared = fog_script.make_prepared(ground)

	func ground(x: float, z: float) -> float:
		var fx := clampf((x + GRID_HALF) / GRID_STEP, 0.0, _n - 1.001)
		var fz := clampf((z + GRID_HALF) / GRID_STEP, 0.0, _n - 1.001)
		var i := int(fx)
		var j := int(fz)
		var u := fx - i
		var v := fz - j
		var a := lerpf(_heights[j * _n + i], _heights[j * _n + i + 1], u)
		var b := lerpf(_heights[(j + 1) * _n + i], _heights[(j + 1) * _n + i + 1], u)
		return lerpf(a, b, v)


## A stage may be retired during either wait. Keep the continuation independent
## of that node and always join a started worker, even when its result is obsolete.
static func _build(edge: Node3D, tree: SceneTree) -> void:
	var ForestFog: GDScript = load(FOG_PATH)
	var grid := GroundGrid.new()
	var exiting := tree.root.tree_exiting
	tree.process_frame.connect(grid.step)
	exiting.connect(grid.stop)
	ForestFog.prepare_noise_async()
	var stopping := false
	while not stopping and not ForestFog.noise_ready():
		stopping = await grid.advanced
	ForestFog._finish_noise_task()
	if not stopping and is_instance_valid(edge) and edge.is_inside_tree() and not edge.is_queued_for_deletion():
		var lots: Array = edge.stage.data.lots.duplicate(true)
		var raw := Callable(edge.stage.get_script(), "raw_height_for_lots").bind(lots)
		var sample := func(x: float, z: float) -> float:
			return TownGrade.project(x, z, raw.call(x, z))
		edge._grid = grid
		grid.task = WorkerThreadPool.add_task(grid.bake.bind(sample, ForestFog), true, "edge clouds")
		while not stopping and not WorkerThreadPool.is_task_completed(grid.task):
			stopping = await grid.advanced
		grid.finish()
	tree.process_frame.disconnect(grid.step)
	exiting.disconnect(grid.stop)
	if not stopping and is_instance_valid(edge) and edge.is_inside_tree() and not edge.is_queued_for_deletion():
		edge._install(ForestFog)


func _install(ForestFog: GDScript) -> void:
	if stage.get("forest_world") is Node and is_instance_valid(stage.get("forest_world")):
		queue_free()
		return
	fog = ForestFog.new()
	fog.name = "Fog"
	add_child(fog)
	var light: Vector3 = -stage.shadow_direction if stage.shadow_direction != Vector3.ZERO else ForestFog.MORNING_SUN
	fog.build(_grid.ground, light, _grid.prepared)
	_grid.prepared.clear()
	fog.set_dim(0.0)
	fog.set_reduced_motion(_reduced_motion())
	fog.set_target_sdf(clear_sdf)
	building = false
