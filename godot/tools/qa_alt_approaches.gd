extends SceneTree
## Sweep a worker from the street to each ALT threshold on the baked city meshes.
## godot --headless --path godot/project -s /absolute/path/qa_alt_approaches.gd

const ALT_TYPES := ["ALT-02", "ALT-05", "ALT-06", "ALT-07", "ALT-08", "ALT-09", "ALT-10"]
const SPACING := 0.08
const RADIUS := 0.28
const HEIGHT := 1.55
const STEP := 0.12

var failures := 0
var samples := 0
var checked := 0

func _initialize() -> void:
	call_deferred("run")

# The last point is just in front of the first step. Plot-local metres, +Z forward.
func approach(type: String, level: int) -> PackedVector2Array:
	match type:
		"ALT-02":
			return PackedVector2Array([Vector2(0.91, 1.9) if level == 1 else Vector2(-2.8, 2.15)])
		"ALT-05":
			return PackedVector2Array([Vector2(-5.52, 6.65), Vector2(-5.55, -0.86), Vector2(-4.415, -1.235) if level == 5 else Vector2(-4, -1.1)])
		"ALT-06":
			return PackedVector2Array([Vector2(-1.6, 2.8)])
		"ALT-07":
			return PackedVector2Array([Vector2(-3.1, 1.6)])
		"ALT-08":
			var x := 0.653 if level == 2 else (-0.86 if level >= 4 else 0.0)
			var points := PackedVector2Array([Vector2(x, 5.4), Vector2(x, 4.38), Vector2(0.653 if level == 2 else 0.0, 4.04), Vector2(0.653 if level == 2 else 0.0, 2.7), Vector2(0, 1.2)])
			if level <= 2:
				points.append(Vector2(2.8, 0.3))
			else:
				points.append(Vector2(-1.8, 1.2))
				points.append(Vector2(-1.8, 0.9))
			return points
		"ALT-09":
			return PackedVector2Array([Vector2(1.8, 1.9) if level <= 2 else Vector2(-3.5, 2.0)])
		"ALT-10":
			return PackedVector2Array([Vector2(0, 1.25)])
	return PackedVector2Array()

func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	for type: String in ALT_TYPES:
		for level in range(1, 6):
			var row: Dictionary = data.get("levelModels", {}).get(type, {}).get(str(level), {})
			var path: String = row.get("path", "")
			if not ResourceLoader.exists(path):
				failures += 1
				push_error("Missing %s level %d" % [type, level])
				continue
			await check_scene(type, level, path)
	print("QA_ALT_APPROACHES scenes=%d samples=%d failures=%d" % [checked, samples, failures])
	quit(0 if checked == ALT_TYPES.size() * 5 and failures == 0 else 1)

func check_scene(type: String, level: int, path: String) -> void:
	var packed := load(path) as PackedScene
	if packed == null:
		failures += 1
		push_error("Cannot open " + path)
		return
	var model := packed.instantiate() as Node3D
	root.add_child(model)
	var faces := PackedVector3Array()
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if part.mesh != null:
			faces.append_array(part.global_transform * part.mesh.get_faces())
	var worker: Vector3 = model.get_meta("worker_offset", Vector3.INF)
	model.free()
	var route := approach(type, level)
	if not worker.is_finite() or faces.is_empty() or route.is_empty():
		failures += 1
		push_error("Missing worker, geometry or route for " + path)
		return
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var concave := ConcavePolygonShape3D.new()
	concave.backface_collision = true
	concave.set_faces(faces)
	shape.shape = concave
	body.add_child(shape)
	root.add_child(body)
	await physics_frame
	await physics_frame
	var space := body.get_world_3d().direct_space_state
	var capsule := CapsuleShape3D.new()
	capsule.radius = RADIUS
	capsule.height = HEIGHT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	var positions := PackedVector3Array([worker])
	var start := Vector2(route[0].x, 7.3)
	for end in route:
		var n := maxi(1, ceili(start.distance_to(end) / SPACING))
		for i in n + 1:
			var p := start.lerp(end, float(i) / n)
			positions.append(Vector3(p.x, 0, p.y))
		start = end
	var blocked := 0
	for p in positions:
		query.transform = Transform3D(Basis.IDENTITY, p + Vector3.UP * (STEP + HEIGHT * 0.5))
		var hit := space.get_rest_info(query)
		if not hit.is_empty():
			if blocked == 0:
				push_error("%s obstruction at %s, contact %s" % [path, p, hit.point])
			blocked += 1
	samples += positions.size()
	checked += 1
	if blocked > 0:
		failures += 1
	print("ALT_APPROACH %s-%d samples=%d blocked=%d" % [type, level, positions.size(), blocked])
	body.free()
	await physics_frame
