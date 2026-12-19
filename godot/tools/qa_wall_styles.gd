extends SceneTree

## Offline companion to qa_city_walls.gd and qa_gate_fit.gd.
## godot --headless --path godot/project -s "$PWD/godot/tools/qa_wall_styles.gd"
const Walls = preload("res://src/city_walls.gd")
const Sections = preload("res://src/wall_sections.gd")
const Watch = preload("res://src/wall_watch.gd")
const GATE_SCALE := [1.9, 2.0, 2.0, 2.1, 2.2]
const SOLIDS := ["footing", "tower_footing", "tower_base_stone"]
var errors := 0
var checks := 0
var parent := Node3D.new()

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		printerr("FAIL ", label)

func flat(_x: float, _z: float) -> float:
	return 0.0

func check_shapes() -> void:
	var sections := Sections.new().library()
	for key: String in sections:
		var faces: PackedVector3Array = sections[key].get_faces()
		check(not faces.is_empty(), key + " empty")
		if key == "bank":
			# The top of the berm must dip in the gap between the posts.
			var middle := -INF
			for v in faces:
				if absf(v.x) < 0.2:
					middle = maxf(middle, v.y)
			check(middle > 0.33 and middle < 0.42, "clearance beneath lower rail")
		if key == "pad":
			var corners := 0
			for v in faces:
				if absf(v.x) > 0.47 and absf(v.z) > 0.47:
					corners += 1
			check(corners == 0, "square earth block at braced posts")
		for i in range(0, faces.size(), 3):
			var n := (faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i])
			check(n.is_finite() and n.length_squared() > 1e-12, key + " degenerate face")

func check_joinery(wall: Walls, parts: Dictionary, tag: String) -> void:
	if wall.wall_level == 1:
		check(not parts.has("stake_tips") and not parts.has("tower_roofs"), tag + " expected split rails")
		check(not parts.has("tower_deck"), tag + " duplicate SUP-04 platform")
		for post: Transform3D in parts.curtain_planks.transforms:
			var high := (post.origin + post.basis.y * 0.5).y
			var near_gate := Watch.flat(post.origin - wall.main_gate).length() < wall.main_gate_span + 14.0
			check(high <= (4.33 if near_gate else 2.75), tag + " oversized post")
		return
	var main: Array = parts.get("tower_roofs", {}).get("transforms", [])
	var long: Array = parts.get("gate_roof", {}).get("transforms", [])
	check(long.size() == wall.gates.size() - 1, tag + " duplicate postern roof")
	check(main.size() > 0 and main.size() < wall.tower_count, tag + " failed to space the covered walks")
	var roofs := long + main
	for i in roofs.size():
		var roof: Transform3D = roofs[i]
		var across := roof.basis.x.length()
		var along := roof.basis.z.length()
		var radius := Vector2(across, along).length() * 0.5
		check(roof.basis.determinant() > 0.0, tag + " reversed roof")
		check(roof.origin.distance_to(wall.main_gate) > wall.main_gate_span + radius, tag + " tower overlaps main portal")
		for j in i:
			var second: Transform3D = roofs[j]
			var r := Vector2(second.basis.x.length(), second.basis.z.length()).length() * 0.5
			var distance := Watch.flat(roof.origin - second.origin).length()
			check(distance > radius + r + 2.5, tag + " adjacent roof silhouettes")
		for j in 4:
			var support: Transform3D = parts.tower_lintels.transforms[i * 4 + j]
			var overlap := (support.origin + support.basis.y * 0.5).y - roof.origin.y
			check(overlap >= 0.0 and overlap < 0.1, tag + " roof detached from lintel")
	if wall.wall_level != 2:
		return
	# The two terminal rails must not be left hanging at the B18 wings.
	for side in [-1, 1]:
		var i := posmod(wall.gates[0] + side * wall.main_gate_half + mini(side, 0), wall.SAMPLES)
		var index := 0
		for j in i:
			if not wall.is_gate_segment(j):
				index += 1
		var rail: Transform3D = parts.walkway_rail.transforms[index]
		var end: Vector3 = rail.origin - side * rail.basis.x * 0.5
		var seated := false
		for post: Transform3D in parts.posts_heavy.transforms:
			if (post.origin + post.basis.y * 0.5).distance_to(end) < 0.4:
				seated = true
				break
		check(seated, tag + " unsupported rail at gate")

func check_gallery(wall: Walls, parts: Dictionary, tag: String) -> void:
	if wall.wall_level not in [4, 5]:
		return
	var stone := []
	for i in wall.SAMPLES:
		stone.append(wall.ground(wall.wall_point(i)))
	var st: Dictionary = wall.style(wall.wall_level)
	wall.fit_main_gate(stone, wall.wall_level, st.footing, st.height)
	var deck := wall.wall_walk(stone)
	var first := {}
	var roofs: Array = parts.gallery_roof.transforms
	var before := 0.0
	var after := 0.0
	for i in wall.SAMPLES:
		var j := posmod(i - 1, wall.SAMPLES)
		var k := (i + 1) % wall.SAMPLES
		check(deck[i].distance_to(stone[i]) <= 0.431 and deck[i].y == stone[i].y, tag + " unsupported gallery")
		if wall.is_gate_segment(j) or wall.is_gate_segment(i):
			check(deck[i] == stone[i], tag + " wall walk moved off the gate")
		else:
			before += wall.gallery_corner(stone[i] - stone[j], stone[k] - stone[i]) ** 2
			after += wall.gallery_corner(deck[i] - deck[j], deck[k] - deck[i]) ** 2
		if not wall.is_gate_segment(i):
			first[i] = roofs[first.size()]
	check(after < before, tag + " no improvement in roof bends")
	check(first.size() == roofs.size(), tag + " extra gallery roof")
	# Test both drip edges. Adjacent panels need to overlap at the
	# exterior corner too, especially on the sharp bends by the river.
	for i: int in first:
		var j := (i + 1) % wall.SAMPLES
		if not first.has(j):
			continue
		var a: Transform3D = first[i]
		var b: Transform3D = first[j]
		var axis := (a.basis.x.normalized() + b.basis.x.normalized()).normalized()
		for side: float in [-0.5, 0.5]:
			var end := a * Vector3(0.5, 0, side)
			var start := b * Vector3(-0.5, 0, side)
			check((end - start).dot(axis) >= -0.002, tag + " roof gap near " + str(j))

func check_style(wall: Walls, hall: int, level: int) -> void:
	var tag := "hall=%d defence=%d" % [hall, level]
	wall.custom_main_gate = true
	wall.main_gate_span = 5.9 * GATE_SCALE[level - 1]
	wall.plan(Vector2(-5, -5), hall, level, true, [], null, flat)
	var parts := {}
	wall.collect(parts)
	var features := [
		["curtain_planks", "rails", "braces", "spare_logs"],
		["stake_tips", "walkway", "walkway_rail", "tower_roofs"],
		["curtain_boards", "parapet_timber", "tower_base_stone"],
		["curtain_stone_wall", "gallery_boards", "tower_room", "gallery_roof"],
		["curtain_stone_wall", "merlons", "tower_merlons", "gallery_roof"]
	]
	for key: String in features[level - 1]:
		check(parts.has(key), tag + " missing " + key)
	for key: String in ["curtain_boards", "gallery_boards", "curtain_stone_wall"]:
		for panel: Transform3D in parts.get(key, {}).get("transforms", []):
			check(panel.basis.determinant() > 0.0, tag + " reversed panel at B18")
	check_joinery(wall, parts, tag)
	check_gallery(wall, parts, tag)
	# Exercise the production rebuild path on the same instance across grades.
	wall.build(parent)
	var count := wall.node.get_child_count()
	check(count <= 24, tag + " wall draws no longer batched")
	for key: String in SOLIDS:
		if not parts.has(key):
			continue
		var batch := wall.node.get_node_or_null(key) as MultiMeshInstance3D
		check(batch != null, tag + " missing obstacle batch " + key)
		if batch == null:
			continue
		var mesh := batch.multimesh
		check(mesh.mesh.get_aabb() == AABB(-Vector3.ONE * 0.5, Vector3.ONE), tag + " changed obstacle bounds")
		check(mesh.instance_count == parts[key].transforms.size(), tag + " obstacle count")
		# The dummy render server returns identity for every GPU transform.
		if DisplayServer.get_name() != "headless":
			for i in mesh.instance_count:
				check(mesh.get_instance_transform(i).is_equal_approx(parts[key].transforms[i]), tag + " shifted obstacle")
	print("CHECK ", tag, " bases=", wall.tower_count, " watch=", parts.get("tower_roofs",{}).get("transforms",[]).size(), " batches=", count)

func run() -> void:
	root.add_child(parent)
	check_shapes()
	var wall := Walls.new()
	for level in range(1, 6):
		check_style(wall, level, level)
		if level != 5:
			check_style(wall, 5, level)
	wall.plan(Vector2(-5, -5), 1, 1, false, [], null, flat)
	wall.build(parent)
	check(wall.node == null and wall.tower_count == 0, "hidden wall persisted after changing city")
	print("WALL_STYLES checks=", checks, " failures=", errors)
	quit(int(errors != 0))
