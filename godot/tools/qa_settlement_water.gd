extends SceneTree
## Standalone geometry checks. Godot 4.6.3.
## godot --headless --path godot/project --script ../tools/qa_settlement_water.gd
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Pools = preload("res://src/forest_rescue/world/forest_water.gd")
const Profile = preload("res://src/map_profile.gd")
const Water = preload("res://src/river/river_water.gd")
const Shape = preload("res://src/river/river_shape.gd")
const Banks = preload("res://src/river/river_banks.gd")
const Bridge = preload("res://src/river/river_bridge.gd")
const World = preload("res://src/forest_rescue/world/forest_world.gd")

var failed := 0
var checks := 0

func _initialize():
	call_deferred("run")


func check(ok: bool, message: String):
	checks += 1
	if not ok:
		failed += 1
		push_error(message)
	else:
		print("OK ", message)


func run():
	var original := Profile.legacy
	for version in ["1036", "1035"]:
		check(Profile.configure(version), "profile " + version)
		var atlas = Atlas.load_default()
		var terrain := Terrain.new(atlas)
		terrain.water_bodies = Pools.bodies(atlas)
		terrain.bake()
		var stage := Node3D.new()
		root.add_child(stage)
		var water := Water.build(stage)
		var bridge := Bridge.build(Vector3(Atlas.BRIDGE_CENTER.x, 0, Atlas.BRIDGE_CENTER.z), StandardMaterial3D.new())
		stage.add_child(bridge)
		test_water(water)
		test_shore_worker(water, atlas, terrain)
		for diagonal in [0,1]:
			terrain.diag.fill(diagonal)
			print("grid_diagonal=", diagonal)
			test_rocks(water, atlas, terrain)
			test_deck(bridge, atlas, terrain)
			test_falls(stage, atlas, terrain)
		stage.free()
	Profile.legacy = original
	print("WATER_QA checks=", checks, " failed=", failed)
	quit(1 if failed else 0)


func test_shore_worker(water: MeshInstance3D, atlas: RefCounted, terrain: RefCounted) -> void:
	var town := []
	Banks._shoals(town)
	var reference := {}
	Banks.prepare_cliffs(atlas, terrain.ground_height, town, reference)
	var world := World.new()
	world.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(world)
	world.add_child(world._actors)
	world.add_child(world._props)
	var threaded := {}
	var task := WorkerThreadPool.add_task(Banks.prepare_cliffs.bind(
		atlas, terrain.ground_height, town.duplicate(), threaded), false, "QA shore cancellation")
	world._tasks.append(task)
	# Simulate a map change before the uploads. _exit_tree must join the
	# river job even if the rest of setup has not reached its next tick.
	world.free()
	check(threaded.has("wake"), "interrupted shore joined before world teardown")
	if not threaded.has("wake"):
		return
	check(threaded.reaches == reference.reaches and threaded.rocks == reference.rocks,
		"same transforms and ordering in all nine river batches")
	check(threaded.wake.get_data() == reference.wake.get_data(), "identical foam mask including mipmaps")
	Water.set_rocks(water, threaded.rocks, threaded.wake)
	var tex: Texture2D = water.material_override.get_shader_parameter("wake_tex")
	check(tex.get_image().get_data() == reference.wake.get_data(), "worker wake survives texture upload")
	# The old cache used the number of stones, which is not sufficient
	# when moving rocks without changing their count.
	var rock := Transform3D(Basis.IDENTITY, Vector3(4.0, Shape.WATER_LEVEL - 0.45, -29.0))
	Water.set_rocks(water, [rock])
	tex = water.material_override.get_shader_parameter("wake_tex")
	rock.origin.z += 9.0
	Water.set_rocks(water, [rock])
	var shifted: Texture2D = water.material_override.get_shader_parameter("wake_tex")
	check(shifted.get_image().get_data() != tex.get_image().get_data(), "wake follows a moved stone")


func test_water(water: MeshInstance3D):
	var a := water.mesh.surface_get_arrays(0)
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
	var depth: PackedVector2Array = a[Mesh.ARRAY_TEX_UV2]
	var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var edge := 0
	var max_error := 0.0
	var reversed := 0
	for i in v.size():
		if absf(depth[i].x) < 0.0001:
			var x := Shape.wet_edge_fine(v[i].z, signf(v[i].x - Shape.center(v[i].z)))
			max_error = maxf(max_error, absf(v[i].x - x))
			edge += 1
	for k in range(0, indices.size(), 3):
		var p := uv[indices[k]]
		if (uv[indices[k+1]] - p).cross(uv[indices[k+2]] - p) <= 0.0:
			reversed += 1
	check(water.mesh.get_surface_count() == 1 and v.size() < 12000, "river one surface vertices=%d" % v.size())
	check(edge == 2 * Water.rows().size() and max_error < 0.0001, "wet edges=%d max_error_m=%.8f" % [edge, max_error])
	check(reversed == 0, "stream UV reversed=%d triangles=%d" % [reversed, indices.size()/3])
	var rows := Water.rows()
	var z := -336.0
	var missing := 0
	var step := 0.0
	while z <= 336.0:
		if not rows.has(z):
			missing += 1
		z += 1.5 if absf(z) < 140.0 else 6.0
	for i in range(1, rows.size()):
		if rows[i] > -245.0 and rows[i-1] < 245.0:
			step = maxf(step, rows[i] - rows[i-1])
	check(missing == 0 and step <= 2.0, "old rows missing=%d max extended step_m=%.1f" % [missing,step])


func test_rocks(water: MeshInstance3D, atlas: RefCounted, terrain: RefCounted):
	var rocks := []
	Banks._shoals(rocks)
	var trail := INF
	var bottom := INF
	var water_cover := INF
	var ferry := INF
	for t: Transform3D in rocks:
		var p := t.origin
		var radius := 1.6 * t.basis.x.length()
		ferry = minf(ferry, absf(p.z - Banks.LANDING_Z) - radius)
		var d: float = atlas.nearest_route(p.x, p.z, false).get("distance", 1e6)
		trail = minf(trail, d - radius)
		water_cover = minf(water_cover, Shape.WATER_LEVEL - Shape.surface(p.x, p.z))
		bottom = minf(bottom, terrain.ground_height(p.x, p.z) - p.y)
	check(bottom >= 0.0 and water_cover > 0.0, "new stones=%d embed_m=%.3f min_depth_m=%.3f" % [rocks.size(),bottom, water_cover])
	check(trail > 2.0 and ferry > 4.5, "min_clearance_m trail=%.3f ferry=%.3f" % [trail, ferry])
	Water.set_rocks(water, rocks)
	var wake: Image = water.material_override.get_shader_parameter("wake_tex").get_image()
	check(wake.has_mipmaps() and wake.get_used_rect().has_area(), "wake mask mipmaps")
	var used := 0
	for byte in wake.get_data():
		if byte: used += 1
	check(used > 2000, "wake mask bytes with signal=%d" % used)


func test_deck(node: MeshInstance3D, atlas: RefCounted, terrain: RefCounted):
	var a := node.mesh.surface_get_arrays(0)
	var v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var n: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
	var t: PackedFloat32Array = a[Mesh.ARRAY_TANGENT]
	var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
	var blocked := 0
	var inverted := 0
	var boards := 0
	for p: Vector3 in v:
		if absf(p.z) < Atlas.BRIDGE_WIDTH * 0.5 and p.y > Atlas.BRIDGE_DECK_Y + 0.001:
			blocked += 1
	for i in range(0, idx.size(), 3):
		var p := v[idx[i]]
		var normal := (v[idx[i+2]] - p).cross(v[idx[i+1]] - p).normalized()
		if n[idx[i]].dot(normal) < 0.995:
			inverted += 1
		if normal.y > 0.999 and absf(p.y - Atlas.BRIDGE_DECK_Y) < 0.001:
			boards += 1
	check(node.mesh.get_surface_count() == 1 and t.size() == 4 * v.size(), "bridge one surface vertices=%d triangles=%d" % [v.size(),idx.size()/3])
	check(blocked == 0 and inverted == 0 and boards == 166, "deck flat_top_triangles=%d blocked=%d inverted=%d" % [boards, blocked, inverted])
	var seam := 0.0
	var gap := 0.0
	for side in [-1.0, 1.0]:
		var x: float = Atlas.BRIDGE_CENTER.x + side * Bridge.HALF_LENGTH
		for i in 41:
			var z := Atlas.BRIDGE_CENTER.z - 2.0 + i * 0.1
			seam = maxf(seam, absf(Atlas.BRIDGE_DECK_Y - terrain.height_at(x, z)))
			gap = maxf(gap, Atlas.BRIDGE_DECK_Y - terrain.ground_height(x,z))
	check(seam < 0.025 and gap < 0.50, "both abutments samples=82 max_walking_step_m=%.4f sill_reach_m=%.4f" % [seam, gap])
	var wet := 0
	var samples := 0
	var deck: Rect2 = atlas.bridge_deck_rect()
	for route in atlas.routes:
		if route.bridge:
			for p in route.server_points:
				samples += 1
				if Shape.surface(p.x,p.z) < Shape.WATER_LEVEL and not deck.has_point(Vector2(p.x,p.z)):
					wet += 1
	check(wet == 0 and samples >= 55, "server bridge samples=%d submerged outside deck=%d" % [samples,wet])


func test_falls(stage: Node3D, atlas: RefCounted, terrain: RefCounted):
	var pool := Pools.new()
	stage.add_child(pool)
	pool.build(atlas, terrain.height_at, Water.noise_texture())
	var bad := 0
	var radius := 0.0
	var margin := INF
	var surface_gap := INF
	var body: Dictionary
	for b: Dictionary in terrain.water_bodies:
		if b.kind == "pond":
			body = b
	for i in Pools.FALLS_STREAMS.size():
		var stream := pool.get_node("Waterfall%d" % i) as MeshInstance3D
		var a := stream.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = a[Mesh.ARRAY_TEX_UV]
		var top := vertices[0].y
		var foot := float(body.level) + 0.02
		var feeder := 0
		var feed_ends := 0
		for j in vertices.size():
			if uv[j].y < 0.0:
				feeder += 1
				var q := Vector2(vertices[j].x, vertices[j].z) - Pools.FALLS_LIP
				if not vertices[j].is_finite() or vertices[j].y < top - 0.006:
					bad += 1
				if uv[j].y < -0.86 and q.dot(Pools.FALLS_FACING) < -2.1:
					feed_ends += 1
				continue
			if absf(vertices[j].y - lerpf(top, foot, uv[j].y * uv[j].y)) > 0.001:
				bad += 1
			if uv[j].y > 0.999:
				var xz := Vector2(vertices[j].x, vertices[j].z)
				radius = maxf(radius, xz.distance_to(Pools.POND_CENTER))
				margin = minf(margin, -Terrain.shore_distance(body, xz.x, xz.y))
				surface_gap = minf(surface_gap, float(body.level) - terrain.ground_height(xz.x,xz.y))
				if absf((xz - Pools.FALLS_FOOT).dot(Pools.FALLS_FACING)) > 0.002:
					bad += 1
		check(feeder == 9 * Pools.Cascade.ROWS and feed_ends == 9,
			"upstream section %d vertices=%d anchored=%d" % [i, feeder, feed_ends])
	check(bad == 0 and radius < Pools.POND_RADIUS, "fall vertices off trajectory=%d max_radius_m=%.4f" % [bad, radius])
	check(margin > 0 and surface_gap >= 0, "all 27 splash points inside pond min_margin_m=%.4f min_depth_m=%.4f" % [margin,surface_gap])
	var ledge := pool.get_node("WaterfallLedge") as MeshInstance3D
	var stone := TriangleMesh.new()
	var faces := ledge.mesh.get_faces()
	check(stone.create_from_faces(faces) and ledge.mesh.get_surface_count() == 1, "stone ledge, one surface")
	var gaps := 0
	var count := 0
	var failed_faces := 0
	for i in range(0,faces.size(),3):
		if not faces[i].is_finite() or (faces[i+1] - faces[i]).cross(faces[i+2] - faces[i]).length_squared() < 0.0000000001:
			failed_faces += 1
	check(failed_faces == 0, "degenerate waterfall ledge triangles=%d" % failed_faces)
	for i in Pools.FALLS_STREAMS.size():
		var a: Array = pool.get_node("Waterfall%d" % i).mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
		for j in verts.size():
			var uv: Vector2 = a[Mesh.ARRAY_TEX_UV][j]
			if uv.y > 0 or uv.y < -0.86 or uv.x < 0.08 or uv.x > 0.92:
				continue
			count += 1
			var p := verts[j] - Vector3(Pools.FALLS_FACING.x,0,Pools.FALLS_FACING.y) * 0.12
			if stone.intersect_segment(p + Vector3.UP * 0.022,p - Vector3.UP * 0.22).is_empty():
				gaps += 1
	check(count >= 140 and gaps == 0, "water support gaps=%d/%d" % [gaps,count])
	for id in ["PoolDroplets","TailDroplets"]:
		var spray := pool.get_node(id) as MultiMeshInstance3D
		var mm := spray.multimesh
		var quota := 80 if id == "TailDroplets" else 100
		check(mm.instance_count > 20 and mm.instance_count <= quota and mm.use_custom_data and not spray.is_processing(),
			"instanced ballistic spray %s instances=%d" % [id,mm.instance_count])
		var outside := 0
		for i in mm.instance_count:
			var seed := mm.get_instance_custom_data(i)
			var speed := 1.85 + 3.35 * seed.g * seed.g
			var flight := 2.0 * speed / 9.81
			var angle := seed.b * TAU
			var v := Vector3(cos(angle) * (1.13+seed.a),speed,sin(angle) * (1.13+seed.a))
			for k in 15:
				var t := flight * k / 14.0
				var p := mm.get_instance_transform(i).origin + t * (v - Vector3.UP * (4.905*t))
				if not mm.custom_aabb.has_point(p) or p.y < -0.001 or (k == 14 and p.y > 0.001):
					outside += 1
		check(outside == 0,"spray outside bounds=%d" % outside)
	pool.update_view(func(_x,_z,_r): return false)
	var leak := 0
	for item in pool.items:
		if item.node.visible: leak += 1
	check(leak == 0, "pool and spray fog leaks=%d" % leak)
	pool.free()
