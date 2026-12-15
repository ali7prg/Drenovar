extends RefCounted
## qa_river_1035.gd checks (headless). `qa` is the running SceneTree script (check(), note(), game, world,
## server, hall(), frames()). See the header of qa_river_1035.gd for the list.

const TownGrade = preload("res://src/town_grade.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const RiverBanks = preload("res://src/river/river_banks.gd")
const RiverBridge = preload("res://src/river/river_bridge.gd")

var qa
var report := {}


func run(script) -> void:
	qa = script
	qa.check(not qa.server.is_empty(), "tests/river_1035/server_river.json loaded")
	if qa.server.is_empty():
		return
	geometry()
	woods_parity()
	await placement(5, "all")
	await placement(3, "fixture")
	await placement(1, "fixture")
	bridge()
	await landings()
	routes()
	await walls()
	water()
	qa.report.river = report


# A. the client river equals the server's
func geometry() -> void:
	var worst := {"center": 0.0, "width": 0.0, "reach": 0.0, "wet": 0.0, "ground": 0.0}
	for s: Dictionary in qa.server.samples:
		var z := float(s.z)
		worst.center = maxf(worst.center, absf(RiverShape.center(z) - float(s.center)))
		worst.width = maxf(worst.width, absf(RiverShape.half_width(z) - float(s.width)))
		worst.reach = maxf(worst.reach, absf(RiverShape.reach(z) - float(s.reach)))
		worst.wet = maxf(worst.wet, absf(RiverShape.wet_edge(z, -1.0) - float(s.wetWest)))
		worst.wet = maxf(worst.wet, absf(RiverShape.wet_edge(z, 1.0) - float(s.wetEast)))
	var plantable_diff := 0
	for g: Array in qa.server.ground:
		var x := float(g[0])
		var z := float(g[1])
		worst.ground = maxf(worst.ground, absf(RiverShape.surface(x, z) - float(g[2])))
		if RiverShape.plantable(x, z) != (int(g[3]) == 1):
			plantable_diff += 1
	# landscape.gd's own ground (single-precision knolls) and the forest's analytic ground
	# The apron reaches beyond the old 60 m cutoff. Compare the source
	# height and the visible height independently at every original point.
	var stage_worst := 0.0
	var grade_worst := 0.0
	var shore_worst := 0.0
	for g: Array in qa.server.ground:
		var x := float(g[0])
		var z := float(g[1])
		if absf(x) < 60.0 and absf(z) < 60.0:
			continue   # building pads level the town's ground
		var natural: float = qa.game.stage.raw_height_for_lots(x, z, qa.game.data.lots)
		var visible: float = qa.game.stage.raw_city_height(x, z)
		stage_worst = maxf(stage_worst, absf(natural - float(g[2])))
		grade_worst = maxf(grade_worst, absf(visible - TownGrade.project(x, z, float(g[2]))))
		if RiverShape.town_bank(z) - x <= 5.6:
			shore_worst = maxf(shore_worst, absf(visible - float(g[2])))
	report.geometry = {"worst": worst, "plantableDifferences": plantable_diff, "stageGroundWorst": stage_worst, "visibleWorst": grade_worst, "shoreWorst": shore_worst, "samples": qa.server.samples.size(), "ground": qa.server.ground.size()}
	qa.note("RIVER geometry " + JSON.stringify(report.geometry))
	qa.check(worst.center < 1e-6 and worst.width < 1e-6 and worst.reach < 1e-6, "river centre/width/reach equal the server's")
	qa.check(worst.wet < 1e-3, "wet edges equal the server's (%.5f)" % worst.wet)
	qa.check(worst.ground < 2e-6, "ground equals the server's (%.7f; the samples are rounded to 1e-6)" % worst.ground)
	qa.check(plantable_diff == 0, "plantable equals the server's (%d differences)" % plantable_diff)
	qa.check(stage_worst < 1e-4, "ungraded landscape follows server (%.6f)" % stage_worst)
	qa.check(grade_worst < 1e-4, "visible ground follows settlement grade (%.6f)" % grade_worst)
	qa.check(shore_worst < 1e-4, "channel and far bank unchanged (%.6f)" % shore_worst)


# B. the client draws exactly the server's resource trees
func woods_parity() -> void:
	var client := {}
	for tree in qa.game.data.woods:
		client[String(tree.id)] = true
	var server := {}
	for id in qa.server.plantableTrees:
		server[String(id)] = true
	var only_client := client.keys().filter(func(id): return not server.has(id))
	var only_server := server.keys().filter(func(id): return not client.has(id))
	report.woods = {"client": client.size(), "server": server.size(), "onlyClient": only_client.slice(0, 10), "onlyServer": only_server.slice(0, 10)}
	qa.note("RIVER woods " + JSON.stringify(report.woods))
	qa.check(only_client.is_empty() and only_server.is_empty(), "drawn resource trees = the server's plantable woods")


## Whether a point is in the water or on the bank strip of the widened reach (the v92 river is unchanged).
func wet(x: float, z: float, margin: float) -> bool:
	return RiverShape.distance(x, z) < margin


func placement(level: int, layout: String) -> void:
	await qa.hall(level, layout)
	await qa.frames(8)
	var label := "hall %d %s" % [level, layout]
	var stage = qa.game.stage
	var bad: Array = []
	var trees := 0
	var inside := 0
	# trees of the forest layer (canopy: every cell, every tree mesh) and their impostors
	var canopy = qa.world.canopy if qa.world != null else null
	if canopy != null:
		for cell in canopy.cell_buffers:
			var buffers: Dictionary = canopy.cell_buffers[cell]
			for mi in buffers:
				if int(mi) >= canopy.meshes.size():
					continue
				var kind := int(canopy.meshes[mi].kind)
				var buffer: PackedFloat32Array = buffers[mi]
				for n in buffer.size() / 16:
					var x := buffer[n * 16 + 3]
					var z := buffer[n * 16 + 11]
					if kind == 0:
						trees += 1
						var widened := RiverShape.reach(z) > 0.0 and x > RiverShape.center_92(z)
						if (widened and wet(x, z, 1.5)) or RiverShape.surface(x, z) < RiverShape.WATER_LEVEL + 0.05:
							bad.append("tree %.1f,%.1f" % [x, z])
						if stage.walls.visible and stage.walls.inside(x, z, 1.0):
							inside += 1
					elif kind != 2 and wet(x, z, -0.6) and RiverShape.reach(z) > 0.0 and x > RiverShape.center_92(z):
						bad.append("understory %d at %.1f,%.1f" % [kind, x, z])
	# plots and buildings
	for plot in qa.game.data.plots:
		if String(plot.id) in qa.WET_PLOTS:
			continue
		for dx in [-6.0, 0.0, 6.0]:
			for dz in [-6.0, 0.0, 6.0]:
				if not RiverShape.plantable(float(plot.x) + dx, float(plot.z) + dz):
					bad.append("plot %s" % plot.id)
	for lot: Dictionary in stage.town_plan.lots:
		var r: Rect2 = lot.rect
		for c in [r.position, r.end, Vector2(r.position.x, r.end.y), Vector2(r.end.x, r.position.y)]:
			if RiverShape.surface(c.x, c.y) < RiverShape.WATER_LEVEL:
				bad.append("lot %s corner %.1f,%.1f ground %.2f" % [lot.id, c.x, c.y, RiverShape.surface(c.x, c.y)])
	# POIs and trails of the forest adventure (the bridge deck carries its trail over the water)
	var atlas = qa.world.atlas if qa.world != null else null
	if atlas != null:
		var deck: Rect2 = atlas.bridge_deck_rect()
		for site: Dictionary in atlas.sites:
			if atlas.river_bank_distance(site.center.x, site.center.z) < site.radius:
				bad.append("site %s" % site.id)
		for route: Dictionary in atlas.routes:
			for p: Vector3 in route.points:
				if deck.grow(1.0).has_point(Vector2(p.x, p.z)):
					continue
				if atlas.river_bank_distance(p.x, p.z) < 0.5:
					bad.append("trail %s at %.1f,%.1f" % [route.id, p.x, p.z])
					break
	var key := "%d_%s" % [level, layout]
	report["placement_" + key] = {"trees": trees, "bad": bad.slice(0, 12), "badCount": bad.size(), "treesInsideWall": inside}
	qa.note("RIVER placement %s: %d forest trees, %d bad, %d trees inside the wall" % [label, trees, bad.size(), inside])
	qa.check(trees > 500, label + ": the forest layer's trees are there")
	qa.check(bad.is_empty(), label + ": nothing stands in the water: " + str(bad.slice(0, 6)))
	qa.check(inside == 0, label + ": no tree inside the wall (%d)" % inside)


# C. the bridge deck spans the wet channel
func bridge() -> void:
	var atlas = qa.world.atlas
	var deck: Rect2 = atlas.bridge_deck_rect()
	var spans := []
	for z in [deck.position.y, deck.position.y + deck.size.y * 0.5, deck.end.y]:
		var a := RiverShape.wet_edge(z, -1.0)
		var b := RiverShape.wet_edge(z, 1.0)
		var at: Vector3 = atlas.river_at(z)
		spans.append([snappedf(a, 0.01), snappedf(b, 0.01), snappedf(at.y, 0.01), snappedf(at.z, 0.01)])
		qa.check(deck.position.x < minf(a, at.y) - 2.0 and deck.end.x > maxf(b, at.z) + 2.0, "the bridge deck spans the water at z %.1f" % z)
	var built: Array = qa.world.find_children("TimberBridge", "MeshInstance3D", true, false)
	qa.check(built.size() == 1, "one timber bridge")
	report.bridge = {"deck": [deck.position.x, deck.end.x], "wet": spans}


# C2. the raft landing stages stand at the server's raft landings; the town one shows only clear of the wall
func landings() -> void:
	var pair: Array = RiverBanks.landings()
	var legs := {}
	for key in qa.server.cities:
		for r: Dictionary in qa.server.cities[key].routes:
			var path: Array = r.get("path", [])
			for i in range(1, path.size()):
				if absf(float(path[i].z) - float(path[i - 1].z)) < 0.01 and absf(float(path[i].x) - float(path[i - 1].x)) > 2.0:
					legs["%s,%s>%s,%s" % [path[i - 1].x, path[i - 1].z, path[i].x, path[i].z]] = [Vector2(float(path[i - 1].x), float(path[i - 1].z)), Vector2(float(path[i].x), float(path[i].z))]
	qa.check(pair.size() == 2, "both raft landings found")
	for leg: Array in legs.values():
		var a: Vector2 = leg[0]
		var b: Vector2 = leg[1]
		var town := a if a.x < b.x else b
		var far := b if a.x < b.x else a
		qa.check(pair.size() == 2 and town == pair[0] and far == pair[1], "the landing stages stand at the server's raft legs (%s / %s)" % [str(leg), str(pair)])
	var stages: Array = RiverBanks.landing_stages()
	for st: Dictionary in stages:
		var land: Vector2 = st.land
		qa.check(RiverShape.plantable(land.x, land.y), "%s starts on walkable ground" % st.name)
		qa.check(RiverShape.surface(float(st.head), land.y) < RiverShape.WATER_LEVEL - 0.3, "%s reaches the water" % st.name)
	var info := {"pair": [str(pair[0]), str(pair[1])] if pair.size() == 2 else [], "legs": legs.keys(),
		"stages": stages.map(func(st): return {"name": st.name, "top": snappedf(float(st.top), 0.01), "foot": snappedf(float(st.foot), 0.01), "head": snappedf(float(st.head), 0.01)})}
	# the town stage at halls I, III, V: shown iff it is WALL_GAP outside the wall line
	var shown := {}
	for level in [1, 3, 5]:
		await qa.hall(level, "fixture" if level < 5 else "all")
		await qa.frames(4)
		var node: Variant = qa.game.stage.get_node_or_null("RiverBanks/RiverLandingTown")
		var w = qa.game.stage.walls
		var gap := INF
		if node != null and w.visible:
			for q: Vector2 in (node as Node).get_meta("points", PackedVector2Array()):
				gap = minf(gap, q.distance_to(w.center) - w.radius_at(q.x, q.y))
		var visible: bool = node != null and (node as Node3D).visible
		shown[str(level)] = [visible, snappedf(gap, 0.1)]
		qa.check(node != null and visible == (gap >= RiverBanks.WALL_GAP), "hall %d: the town stage shows iff clear of the wall (shown %s, gap %.1f m)" % [level, str(visible), gap])
	info.town_shown = shown
	report.landings = info
	qa.note("RIVER landings " + JSON.stringify(info))


# D. city routes: water only on a raft leg; Tenerys II across the river, by raft
func routes() -> void:
	var stage = qa.game.stage
	var summary := {}
	for key in qa.server.cities:
		var city: Dictionary = qa.server.cities[key]
		var spawns: Array = city.spawns
		var far: Dictionary = spawns[1]
		qa.check(float(far.x) > RiverShape.center(float(far.z)) and RiverShape.plantable(float(far.x), float(far.z)), key + ": Tenerys II lairs across the river, on dry ground")
		for r: Dictionary in city.routes:
			qa.check(not r.has("error"), key + ": route to Tenerys %d" % int(r.level))
			if r.has("error"):
				continue
			var path: Array = r.path
			var legs := 0
			for i in range(1, path.size()):
				var a := Vector2(float(path[i - 1].x), float(path[i - 1].z))
				var b := Vector2(float(path[i].x), float(path[i].z))
				if absf(a.y - b.y) < 0.01 and absf(a.x - b.x) > 2.0:
					legs += 1
					continue
				var n := maxi(1, ceili(a.distance_to(b) / 0.5))
				for k in range(1, n):
					var q := a.lerp(b, float(k) / n)
					if RiverShape.surface(q.x, q.y) < RiverShape.WATER_LEVEL:
						qa.check(false, "%s: Tenerys %d route walks on water at %.1f,%.1f" % [key, int(r.level), q.x, q.y])
						break
			qa.check((legs > 0) == bool(r.ferry), key + ": raft legs as the server says")
			if int(r.level) == 2:
				qa.check(legs > 0, key + ": Tenerys II is reached by raft")
				# the client draws that leg as a raft over the water
				var route: Dictionary = stage.route_for(path)
				qa.check((route.ferry as PackedByteArray).count(1) == legs, key + ": the client marks the raft leg")
		summary[key] = {"tenerys2": far, "routes": city.routes.map(func(r): return [r.get("length", -1), r.get("ferry", false)])}
	report.routes = summary


# E. the wall never stands in water; the ground tiles follow the server's ground
func walls() -> void:
	for c in [[3, "fixture"], [5, "all"]]:
		await qa.hall(c[0], c[1])
		await qa.frames(4)
		var w = qa.game.stage.walls
		var wet_points := 0
		for i in w.SAMPLES:
			var p: Vector2 = w.wall_point(i)
			if float(qa.game.stage.sample_city(p.x, p.y)) < -0.25:
				wet_points += 1
				qa.note("RIVER wall point %d at %.1f,%.1f ground %.2f radius %.1f required %.1f footprint %.1f" % [i, p.x, p.y,
					float(qa.game.stage.sample_city(p.x, p.y)), w.radii[i], w.required[i], w.footprint[i]])
		qa.check(w.visible, "hall %d: the wall stands" % c[0])
		qa.check(wet_points == 0, "hall %d: the wall never stands in the water (%d points)" % [c[0], wet_points])
	var tiles := 0
	var worst := 0.0
	for part in qa.game.stage.city_ground_meshes:
		var tile: MeshInstance3D = part
		var mesh: Mesh = tile.mesh.get_meta("drenovar_pad_source") if tile.mesh.has_meta("drenovar_pad_source") else tile.mesh
		var arrays: Array = mesh.surface_get_arrays(0)
		var xf: Transform3D = tile.global_transform
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			var w := xf * v
			if RiverShape.reach(w.z) > 0.0 and w.x > RiverShape.center_92(w.z) and RiverShape.distance(w.x, w.z) < 0.0 and maxf(absf(w.x), absf(w.z)) < 56.0:
				tiles += 1
				worst = maxf(worst, absf(w.y - RiverShape.surface(w.x, w.z)))
	report.tiles = {"channelVertices": tiles, "worst": worst}
	qa.check(tiles > 100 and worst < 0.01, "the ground tiles are carved to the new channel (%d vertices, %.4f m)" % [tiles, worst])


# F. one draw call for the river, its budget; no old strip
func water() -> void:
	var stage = qa.game.stage
	var river: Array = stage.find_children("River1035", "MeshInstance3D", false, false)
	qa.check(river.size() == 1, "one river water mesh")
	if river.is_empty():
		return
	var mesh: Mesh = (river[0] as MeshInstance3D).mesh
	var verts: int = (mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	qa.check(mesh.get_surface_count() == 1, "the river is one surface (one draw call)")
	qa.check(verts < 12000, "river mesh budget (%d vertices)" % verts)
	var old := 0
	for child in stage.get_children():
		if child is MeshInstance3D and child.material_override is ShaderMaterial:
			var shader: Shader = (child.material_override as ShaderMaterial).shader
			if shader != null and shader.resource_path in ["res://src/water.gdshader", "res://src/forest_rescue/world/forest_river.gdshader"]:
				old += 1
	qa.check(old == 0, "no old water strip")
	var meta: Variant = stage.get_meta("river_1035_ms") if stage.has_meta("river_1035_ms") else {}
	report.water = {"vertices": verts, "triangles": mesh.surface_get_array_index_len(0) / 3, "setup": meta}
	qa.note("RIVER water " + JSON.stringify(report.water))
