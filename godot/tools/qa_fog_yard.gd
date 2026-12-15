extends SceneTree
## Offline. Run gd --headless --path godot/project -s ../tools/qa_fog_yard.gd
## Flat-ground screen-ray probes, no account, imported art or world server required.
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Walls = preload("res://src/city_walls.gd")
const Yard = preload("res://src/trees/yard_rule.gd")
const DISTRICTS := [null, Vector2(0, 45), Vector2(4, -50), Vector2(-45, 12)]
const CAMERA := Vector3(75, 83, 75)
var failed := 0
var checks := 0

func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		push_error(detail)


func make_fog() -> Fog:
	var fog := Fog.new()
	root.add_child(fog)
	fog.state_texture = ImageTexture.create_from_image(fog.state_image)
	var mat := ShaderMaterial.new()
	mat.shader = Fog.SHADER
	fog.materials.append(mat)
	return fog


func plan(wall: Walls, level: int, spot: Variant) -> void:
	var plots := []
	for i in (4 if spot == null else Yard.VILLAGE_PLOTS.size()):
		if i in [16, 32, 35]:
			continue
		var pair: Array = Yard.VILLAGE_PLOTS[i]
		plots.append([Vector2(pair[0], pair[1]), Walls.BUILDING_CLEARANCE])
	var district: Variant = null
	if spot is Vector2:
		district = {"x": spot.x, "z": spot.y, "halfWidth": 14, "halfDepth": 11}
	wall.plan(Vector2(-5, -5), level, level, level > 1, plots, district,
		func(_x, _z): return 1.0)


# Interpolate the B channel as the vertex shader does, then interpolate the
# actual 4 m triangle as in forest_fog_receiver.gdshaderinc.
func corner(data: PackedByteArray, p: Vector2) -> float:
	var i := int((p.x - Fog.GRID_ORIGIN) / Fog.CELL)
	var j := int((p.y - Fog.GRID_ORIGIN) / Fog.CELL)
	var k := (j * Fog.GRID + i) * 4 + 2
	if fposmod(p.x, Fog.CELL) > 0.0:
		return maxf(Fog.LOW_DECK, data[k] * Fog.HEIGHT_RANGE / 255.0)
	var step := Fog.GRID * 4
	var sum := data[k] + data[k - 4] + data[k - step] + data[k - step - 4]
	return maxf(Fog.LOW_DECK, sum * Fog.HEIGHT_RANGE / (4.0 * 255.0))


func deck(data: PackedByteArray, p: Vector2, split := true) -> float:
	var g := p / Fog.CELL
	var f := g - g.floor()
	var a := g.floor() * Fog.CELL
	var mid := a + Vector2.ONE * (Fog.CELL * 0.5)
	if split and maxf(absf(mid.x), absf(mid.y)) < Fog.YARD_MESH_LIMIT:
		var k := f.x + f.y - 1.0
		var l := f.x - f.y
		var v1 := a if k < 0.0 else a + Vector2.ONE * Fog.CELL
		var v2 := a + (Vector2.DOWN if l < 0.0 else Vector2.RIGHT) * Fog.CELL
		return corner(data, mid) * (1.0 - absf(k) - absf(l)) + corner(data, v1) * absf(k) + corner(data, v2) * absf(l)
	var h10 := corner(data, a + Vector2.RIGHT * Fog.CELL)
	var h01 := corner(data, a + Vector2.DOWN * Fog.CELL)
	if f.x + f.y < 1:
		return corner(data, a) * (1.0 - f.x - f.y) + f.x * h10 + f.y * h01
	return corner(data, a + Vector2.ONE * Fog.CELL) * (f.x + f.y - 1.0) + (1.0 - f.x) * h01 + (1.0 - f.y) * h10


func run() -> void:
	var ground := func(x: float, z: float) -> float: return 1.0 + 0.03 * x + 0.4 * sin(0.15 * z)
	var prepared := Fog._prepare_surface(ground)
	var shell := Fog.make_shell_arrays(ground)
	var vertices: PackedVector3Array = shell[Mesh.ARRAY_VERTEX]
	check(vertices == prepared.shell[Mesh.ARRAY_VERTEX], "reusing floor samples preserves every vertex")
	check(shell[Mesh.ARRAY_INDEX] == prepared.shell[Mesh.ARRAY_INDEX], "same triangle order after cache")
	var has_mid := false
	for v in vertices:
		if v.x == -62 and v.z == -30:
			has_mid = true
	check(has_mid, "wall slope must not be bridged by a 4 m diagonal")
	var fog := make_fog()
	var bits := Fog.default_town_bits()
	fog.set_target(bits, bits, false)
	var before := fog.state_image.get_data()
	check(Fog.count_bits(bits) == 784, "permanent 28 × 28 square")
	check(fog.materials[0].get_shader_parameter("town_half") == 56.0, "shell received town limit")
	var wet_before := 0
	var wet_after := 0
	for z in range(-112, 113):
		for x in range(-112, 113):
			var p := Vector2(x, z) * 0.5
			if Fog.edge_cover(fog.sdf_at(p.x, p.y), 1.0) > 0.0:
				wet_before += 1
			if fog.coverage_range(p.x, p.y).z > 0.0:
				wet_after += 1
	print("TOWN 50625 probes, maximum wind, before=%d after=%d" % [wet_before, wet_after])
	check(wet_before > 0 and wet_after == 0, "no town ground under white wisps")
	var outside := 0
	var changed := 0
	for r in Fog.ROWS:
		for c in Fog.COLUMNS:
			if Fog.bit(bits, c, r):
				continue
			var p := Vector2.ONE * Fog.ORIGIN + (Vector2(c, r) + Vector2.ONE * 0.5) * Fog.CELL
			outside += 1
			if abs(fog.coverage_range(p.x, p.y).x - Fog.edge_cover(fog.sdf_at(p.x, p.y), 0.0)) > 0.00001:
				changed += 1
	check(outside == 2352 and changed == 0, "unknown cell centre density unchanged")
	var wall := Walls.new()
	var radial := 0
	var exterior := 0
	var beyond_square := 0
	var durations := []
	for level in range(1, 6):
		for spot in DISTRICTS:
			plan(wall, level, spot)
			var start := Time.get_ticks_usec()
			fog.set_yard(wall)
			durations.append(Time.get_ticks_usec() - start)
			var data := fog.state_image.get_data()
			var bad := 0
			for k in range(0, data.size(), 4):
				if data[k] != before[k] or data[k + 1] != before[k + 1]:
					bad += 1
			check(bad == 0 and fog.target_bits == bits, "wall plan must preserve both SDF channels")
			var leaks := 0
			var changed_outside := 0
			var encoded := Fog._encode_yard(wall.radii).get_data()
			var error := 0.0
			for j in (Walls.SAMPLES * 4):
				var a := j * TAU / (Walls.SAMPLES * 4.0)
				var ray := Vector2.from_angle(a)
				var p: Vector2 = wall.center + ray * 60.0
				var radius: float = wall.radius_at(p.x, p.y)
				var idx := floori(j / 4.0) * 2
				var decoded := lerpf(encoded[idx] + encoded[idx + 1] / 255.0,
					encoded[idx + 2] + encoded[idx + 3] / 255.0, (j % 4) / 4.0)
				error = maxf(error, absf(radius - decoded))
				if not wall.visible:
					continue
				for inset in [0.0, 0.25, 1.0, 3.0, 6.0]:
					var pos: Vector2 = wall.center + ray * (radius - inset)
					radial += 1
					if maxf(absf(pos.x), absf(pos.y)) > Fog.TOWN_HALF:
						beyond_square += 1
					if fog.coverage_range(pos.x, pos.y).z > 0.0:
						leaks += 1
			for row in Fog.ROWS:
				for col in Fog.COLUMNS:
					if Fog.bit(bits, col, row):
						continue
					var q := Vector2.ONE * Fog.ORIGIN + (Vector2(col, row) + Vector2.ONE * 0.5) * Fog.CELL
					if wall.visible and wall.inside(q.x, q.y, -1.75):
						continue
					exterior += 1
					if absf(fog.coverage_range(q.x, q.y).x - Fog.edge_cover(fog.sdf_at(q.x, q.y), 0.0)) > 0.00001:
						changed_outside += 1
			check(error < 0.0022, "cyclic RG radius error %f" % error)
			check(leaks == 0 and changed_outside == 0, "yard coverage leaks=%d exterior changes=%d" % [leaks, changed_outside])
			var was := 0
			var now := 0
			var total := 0
			var samples := PackedVector2Array()
			for i in Walls.SAMPLES:
				samples.append(wall.wall_point(i))
			for i in (4 if spot == null else Yard.VILLAGE_PLOTS.size()):
				if i in [16, 32, 35]:
					continue
				var pair: Array = Yard.VILLAGE_PLOTS[i]
				for x in [-5, 0, 5]:
					for z in [-5, 0, 5]:
						samples.append(Vector2(pair[0] + x, pair[1] + z))
			for p in samples:
				# The orthographic city camera keeps its direction at every zoom.
				# Also probe a full turn of ray directions at the same inclination.
				for angle in 8:
					var ray := Vector2(CAMERA.x, CAMERA.z).rotated(angle * TAU / 8.0) / CAMERA.y
					for h in [0.6, 2.0, 4.5, 8.0]:
						total += 1
						var land: Vector2 = p - ray * h
						if deck(before, p, false) > h and Fog.edge_cover(fog.sdf_at(land.x, land.y), 1.0) > 0.0:
							was += 1
						if deck(data, p) > h and fog.coverage_range(land.x, land.y).z > 0.0:
							now += 1
			print("WALL hall=%d district=%s probes=%d before=%d after=%d" % [level, str(spot), total, was, now])
			check(now == 0, "wall veiled at hall %d, district %s" % [level, str(spot)])
	print("PERIMETER ground=%d beyond_square=%d exterior=%d" % [radial, beyond_square, exterior])
	check(beyond_square > 0 and exterior > 0, "expanded city reaches the fog")
	durations.sort()
	print("REPLAN CPU usec median=%d worst=%d" % [durations[durations.size() / 2], durations.back()])
	var partial := bits.duplicate()
	var hole := 28 * Fog.COLUMNS + 14
	partial[hole >> 3] &= ~(1 << (hole & 7))
	fog.set_target(partial, bits, false)
	check(fog.coverage_range(-54, 2).x > 0.35, "incomplete town fails closed")
	var other := bits.duplicate()
	Fog.stamp_disc(other, Vector2(-80, 14), 10)
	fog.set_target(other, bits, true)
	fog.set_target(bits, bits, true)
	plan(wall, 5, DISTRICTS[1])
	fog.set_yard(wall)
	var stop := Time.get_ticks_msec() + 5000
	while not fog._jobs.is_empty() and Time.get_ticks_msec() < stop:
		await process_frame
	check(not fog.target_pending() and fog.target_bits == bits and fog._jobs.is_empty(), "latest async target wins")
	check(fog.coverage_range(-54, 2).z == 0.0, "protection reinstated")
	var gate := wall.wall_point(wall.gates[0])
	check(deck(fog.state_image.get_data(), gate) < 0.6, "replan persists after async target")
	fog.set_target(other, bits, true)
	root.remove_child(fog)
	check(fog._jobs.is_empty() and not process_frame.is_connected(fog._collect_targets), "no worker or callback after detach")
	fog.free()
	print("QA_FOG_YARD %d/%d, failed=%d" % [checks - failed, checks, failed])
	quit(0 if failed == 0 else 1)
