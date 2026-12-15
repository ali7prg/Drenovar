extends SceneTree

# Offline. Run with Godot --headless --path godot/project --script <absolute path to this file>.
# Append -- --stress for another 120 irregular settlement perimeters.
# Run with a renderer and -- --capture=<absolute directory> for views of the actual B18 scenes.
const Walls = preload("res://src/city_walls.gd")
const SCALES := [1.9, 2.0, 2.0, 2.1, 2.2]
const SUPPORTS := ["footing", "curtain_planks", "curtain_boards", "curtain_stone_wall", "rails", "gallery_boards"]
var errors: Array[String] = []
var max_gap := 0.0
var max_step := 0.0
var seams := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	if not ok:
		errors.append(label)

func flat(_x: float, _z: float) -> float:
	return 0.0

func hill(x: float, z: float) -> float:
	return 1.25 + x * 0.048 - z * 0.028

func gate_scale(level: int) -> float:
	return 1.0 if level >= 6 else float(SCALES[level - 1])

func setup(hall: int, level: int, pressure: bool) -> Walls:
	var wall := Walls.new()
	wall.custom_main_gate = true
	wall.main_gate_span = 5.9 * gate_scale(level)
	var lots := [[Vector2(30, 14), 12.0], [Vector2(16, 27), 12.0]] if pressure else []
	wall.plan(Vector2(-5, -5), hall, level, true, lots, null, hill if pressure else flat)
	return wall

func verify(wall: Walls, label: String) -> void:
	var parts := {}
	var before := [wall.main_gate, wall.main_gate_outward, wall.gates.duplicate(), wall.main_gate_half, wall.radii.duplicate(), wall.gate_roads.duplicate(true)]
	wall.collect(parts)
	check(before == [wall.main_gate, wall.main_gate_outward, wall.gates, wall.main_gate_half, wall.radii, wall.gate_roads], label + " route changed")
	var level := wall.wall_level
	var scale := gate_scale(level)
	var out := wall.main_gate_outward
	var tangent := Vector3(-out.z, 0, out.x)
	# The authored walls run 5.6 units out from the centre. Level V ends in a 2 m wide
	# tower at x = 5.15, with its last masonry course just beyond local x = 6.1.
	var end := (6.05 if level == 5 else 5.6) * scale
	var top := float(Walls.style(level).footing)
	if level <= 3:
		top = (0.44 if level <= 2 else 0.50) * scale
	var index := 0
	var joined := 0
	for i in wall.SAMPLES:
		if wall.is_gate_segment(i):
			continue
		var foot: Transform3D = parts.footing.transforms[index]
		index += 1
		for side in [-1, 1]:
			var wing := posmod(wall.gates[0] + side * wall.main_gate_half, wall.SAMPLES)
			if (i if side > 0 else (i + 1) % wall.SAMPLES) != wing:
				continue
			var edge := foot.origin - (foot.basis.x * 0.5 - foot.basis.x.normalized() * 0.125) * float(side)
			var delta := edge + foot.basis.y * 0.5 - wall.main_gate
			var gap := Vector2(delta.dot(tangent) - side * end, delta.dot(out)).length()
			var step := absf(delta.y - top)
			max_gap = maxf(max_gap, gap)
			max_step = maxf(max_step, step)
			check(gap < 0.002 and step < 0.002, "%s side %d anchor error %.3f m / level %.3f m" % [label, side, gap, step])
			check(foot.basis.x.dot(tangent) > 0.0, label + " returned across the wing")
			joined += 1
	check(joined == 2, label + " missing wing")
	if level <= 5 and wall.height_at == hill:
		check(parts.footing.transforms.size() > index, label + " missing support below wing on slope")
	seams += joined
	for key: String in SUPPORTS:
		for xf: Transform3D in parts.get(key, {}).get("transforms", []):
			check(xf.is_finite() and absf(xf.basis.determinant()) > 0.000001, label + " invalid " + key)
			var offset := xf.origin - wall.main_gate
			var half_w := (absf(xf.basis.x.dot(tangent)) + absf(xf.basis.z.dot(tangent))) * 0.5
			var half_d := (absf(xf.basis.x.dot(out)) + absf(xf.basis.z.dot(out))) * 0.5
			check(absf(offset.dot(out)) - half_d > 2.3 * scale or absf(offset.dot(tangent)) - half_w >= 1.3 * scale,
				label + " blocked vehicle lane " + key)

func verify_irregular_perimeters() -> void:
	# Buildings push the boundary out, lairs pull it in. This seed includes a
	# tower on a bulge with both arms of the ring behind the gate wings.
	var rng := RandomNumberGenerator.new()
	rng.seed = 1036
	for trial in 120:
		var level := rng.randi_range(1, 5)
		var hall := rng.randi_range(2, 5)
		var wall := Walls.new()
		wall.custom_main_gate = true
		wall.main_gate_span = 5.9 * gate_scale(level)
		var lots := []
		var animals := []
		for j in 16:
			lots.append([Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(10, 41) + Vector2(-5, 0), 12.0])
		for j in 8:
			animals.append(Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(33, 60) + Vector2(-5, 0))
		wall.plan(Vector2(-5, -5), hall, level, true, lots, null, hill if trial % 2 == 0 else flat, animals)
		verify(wall, "trial %d hall %d style %d" % [trial, hall, level])

func capture_shot(wall: Walls, directory: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	wall.build(world)
	var family := 6 if wall.wall_level >= 6 else 2
	var scene := load("res://assets/city/architecture-v%d/levels/SUP-03-%d.tscn" % [family, wall.wall_level]) as PackedScene
	var gate := scene.instantiate() as Node3D
	var out := wall.main_gate_outward
	gate.transform = Transform3D(Basis(Vector3.UP, atan2(out.x, out.z)).scaled(Vector3.ONE * gate_scale(wall.wall_level)), wall.main_gate)
	world.add_child(gate)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(200, 200)
	ground.mesh = plane
	ground.material_override = wall.flat(Color("929657"))
	world.add_child(ground)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-54, -18, 0)
	sun.shadow_enabled = true
	sun.light_energy = 1.3
	world.add_child(sun)
	var camera := Camera3D.new()
	var env := Environment.new()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.52
	camera.environment = env
	world.add_child(camera)
	var focus := wall.main_gate + Vector3.UP * 3.3
	camera.set_orthogonal(24.0, 0.1, 120.0)
	camera.look_at_from_position(focus + out * 35.0 + Vector3.UP * 24.0, focus, Vector3.UP)
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(directory.path_join("gate-%d.png" % wall.wall_level)) == OK, "capture")
	world.free()

func run() -> void:
	var output := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture="):
			output = arg.trim_prefix("--capture=")
	var empty := Walls.new()
	empty.plan(Vector2(-5, -5), 1, 0, false, [], null, flat)
	var parts := {}
	empty.collect(parts)
	check(parts.is_empty(), "no early palisade")
	for hall in range(1, 6):
		for level in range(1, 6):
			for pressure in [false, true]:
				verify(setup(hall, level, pressure), "hall %d style %d pressure %s" % [hall, level, pressure])
	for level in range(6, 12):
		for pressure in [false, true]:
			verify(setup(level, level, pressure), "V6 style %d pressure %s" % [level, pressure])
	if "--stress" in OS.get_cmdline_user_args():
		verify_irregular_perimeters()
	if not output.is_empty() and DisplayServer.get_name() != "headless":
		DirAccess.make_dir_recursive_absolute(output)
		for level in [1, 2, 3, 4, 5, 6, 11]:
			await capture_shot(setup(maxi(2, level), level, false), output)
	for failure in errors.slice(0, 6):
		printerr(failure)
	print(JSON.stringify({"seams": seams, "max_anchor_error_m": max_gap, "max_top_step_m": max_step, "failures": errors.size()}))
	quit(0 if errors.is_empty() else 1)
