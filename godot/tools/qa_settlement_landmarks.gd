extends SceneTree
## Godot 4.6.3. Component tests only. The game atlas, terrain bake, assets and
## level switching are used directly. An actual cage rig and roof controller run against a local stage.
## No camera, user save, server connection, discovery or boss spawn.
const Profile = preload("res://src/map_profile.gd")
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Masks = preload("res://src/forest_rescue/world/forest_masks.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Water = preload("res://src/forest_rescue/world/forest_water.gd")
const Landmarks = preload("res://src/forest_rescue/world/forest_landmarks.gd")
const Quarry = preload("res://src/forest_rescue/world/forest_quarry.gd")

const Rig = preload("res://src/forest_rescue/game/actor_rig.gd")
const Director = preload("res://src/forest_rescue/game/actor_director.gd")


class BakedGround extends Node3D:
	var props := Node3D.new()
	var camera_zoom := 185.0

	func props_root() -> Node3D:
		return props

	var terrain: RefCounted

	func height_at(x: float, z: float) -> float:
		return terrain.height_at(x, z)

class GameStub extends Node:
	var stage: Node


var errors := 0

func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok:
		errors += 1


func run() -> void:
	var initial := Profile.legacy
	for version: String in ["1036", "1035"]:
		check(Profile.configure(version), "profile " + version)
		await test_layout()
		await process_frame
	Profile.legacy = initial
	for _i in 6:
		await process_frame
	print("CAMPS_QA errors=", errors)
	quit(1 if errors else 0)


func test_layout() -> void:
	var atlas = Atlas.load_default()
	var atlas_hash := hash(atlas.raw)
	var masks := Masks.MaskSet.new(8.0)
	for mask in atlas.static_masks():
		masks.add(mask)
	var stage := BakedGround.new()
	root.add_child(stage)
	stage.add_child(stage.props)
	var lm := Landmarks.new()
	stage.add_child(lm)
	lm.plan(atlas, masks, Terrain.base_height)
	stage.terrain = Terrain.new(atlas)
	stage.terrain.extra_pads = lm.pads()
	stage.terrain.quarry_center = lm.quarry_center()
	stage.terrain.water_bodies = Water.bodies(atlas)
	stage.terrain.bake()
	lm.arena_clear_discs = [[Water.POND_CENTER, Water.POND_RADIUS + 4.5],
		[Water.FALLS_LIP + Water.FALLS_FACING * 2.0, 4.0]]
	var glades: Array = []
	for site in atlas.sites:
		glades.append([Vector2(site.center.x, site.center.z), site.radius])
	var center := lm.quarry_center()
	var mine := Vector2.INF
	for p in lm.placements:
		if p.id == "lf_env_quarry_mine":
			mine = Vector2(p.position.x, p.position.z)
	var site05: Dictionary = atlas.site_by_id.lf_site_05
	var glade := Vector2(site05.center.x, site05.center.z)
	var axis := ((mine - glade).normalized() * 0.6 + Vector2(-0.7071, -0.7071) * 0.4).normalized()
	var quarry := Quarry.new()
	stage.add_child(quarry)
	quarry.build(center, atan2(axis.y, axis.x), mine, glade, float(site05.radius), stage.terrain.ground_height,
		func(x, z): return atlas.nearest_route(x, z, false).get("distance", 99.0), glades)
	check(await lm.populate(), "landmarks populated")
	lm.finish_arena_load()
	check(lm.missing.is_empty(), "complete asset set " + str(lm.missing))
	check(lm.find_children("*", "CollisionObject3D", true, false).is_empty() and
		quarry.find_children("*", "CollisionObject3D", true, false).is_empty(), "no collision objects introduced")
	test_routes(atlas)
	test_roofs(stage,lm)
	test_track(lm,atlas,stage,quarry)
	for pair in [[185.0, 2], [24.0, 0], [68.0, 1], [185.0, 2]]:
		lm.update_view(atlas.arena_center, pair[0], Callable())
		lm.finish_arena_load()
		lm.finish_arena_load()
		var flags := 0
		var bad_boxes := 0
		for entry in lm.arena_cull:
			var part: MeshInstance3D = entry[0]
			if String(part.name).contains("banner") and part.visible:
				flags += 1
				if Vector2(atlas.arena_center.x, atlas.arena_center.z).distance_to(entry[1]) > 18.0:
					bad_boxes += 1
		var bones = lm.arena_node.find_child("FossilBones", true, false)
		check(pair[1] == lm.arena_shown_lod and flags == 4 and bad_boxes == 0 and bones != null and
			bones.mesh.get_surface_count() == 2, "zoom=%s arenaLOD=%s flags=%d bad_bounds=%d triangles=%d" %
			[pair[0], lm.arena_shown_lod, flags, bad_boxes, lm.arena_tris])
		if pair[1] == 2:
			test_ring(lm)
		test_shrubs(lm)
		test_paving(lm)
		for state in ["locked", "available", "active", "defeated"]:
			lm.apply_arena_state(state)
	count_cost(lm,quarry)
	test_camps(lm, atlas, stage)
	test_quarry(quarry, atlas, glades, lm)
	test_trees(lm)
	test_meshes(lm, quarry, atlas)
	var partial := func(x, _z, _r): return x <= atlas.arena_center.x
	lm.update_view(atlas.arena_center, 185.0, partial)
	check(lm.arena_cull.all(func(entry): return entry[0].visible == (not entry[3] and entry[1].x <= atlas.arena_center.x)),
		"partial visibility cuts through arena meshes")
	var west := func(x, _z, _r): return x < 0.0
	lm.update_view(Vector3.ZERO, 185.0, west)
	quarry.update_view(west)
	check(lm.items.all(func(item): return item.node.visible == (item.center.x < 0.0)) and not lm.arena_root.visible,
		"partial visibility follows per-placement callback")
	var covered := func(_x, _z, _r): return false
	lm.update_view(Vector3.ZERO, 185.0, covered)
	quarry.update_view(covered)
	check(lm.items.all(func(item): return not item.node.visible) and not lm.arena_root.visible and
		quarry.items.all(func(item): return not item.node.visible), "no visible landmark under full cover")
	lm.update_view(Vector3.ZERO, 185.0, Callable())
	quarry.update_view(Callable())
	check(lm.items.all(func(item): return item.node.visible) and lm.arena_root.visible and
		quarry.items.all(func(item): return item.node.visible), "all groups can reappear")
	check(lm.arena_cull.all(func(entry): return entry[0].visible == (not entry[3])),
		"removing fog callback restores every mesh except vegetation cleared for the waterfall")
	check(hash(atlas.raw) == atlas_hash, "atlas input preserved")
	lm.finish_arena_load()
	stage.free()
	await process_frame


func test_routes(atlas: RefCounted) -> void:
	var graph := {}
	for edge in atlas.routes:
		for dir in [[edge.from, edge.to], [edge.to, edge.from]]:
			if not graph.has(dir[0]):
				graph[dir[0]] = []
			graph[dir[0]].append(dir[1])
	var queue := ["lf_horse_origin"]
	var visited := {"lf_horse_origin": true}
	while not queue.is_empty():
		for next in graph[queue.pop_front()]:
			if not visited.has(next):
				visited[next] = true
				queue.append(next)
	check(atlas.sites.size() == 12 and atlas.sites.all(func(s): return visited.has(s.id)) and
		visited.has("lf_glade_el") and visited.has("lf_boss_arena"), "connected atlas graph paths=%d, sites=12, E-L, arena" % atlas.routes.size())
	check(graph.lf_bridge_west.has("lf_bridge_east") and graph.lf_bridge_east.has("lf_junction_ese") and
		graph.lf_junction_ese.has("lf_site_10"), "bidirectional bridge to site 10 via ESE")


func test_ring(lm: Node3D) -> void:
	var aperture := INF
	var radius := 0.0
	var count := 0
	for item in lm.items:
		if item.id == "lf_env_standing_stones":
			var ring = item.lods[item.lod].find_child("StoneCircle", true, false)
			if ring != null:
				var faces: PackedVector3Array = ring.mesh.get_faces()
				count = faces.size() / 180  # 60 triangles per chipped block
				for p in faces:
					var w: Vector3 = ring.global_transform * p
					radius = maxf(radius, Vector2(w.x, w.z).distance_to(item.center))
		if item.id == "lf_env_ruined_watchpost":
			var arch = item.lods[item.lod].find_child("Trilithon", true, false)
			if arch != null:
				for p in arch.mesh.get_faces():
					if p.y < 5.8:
						aperture = minf(aperture, absf(p.x))
	check(count == 10 and radius < 8.35 and aperture >= 1.9 and aperture < 3.0,
		"stones=%d radius_m=%.3f arch_open_m=%.3f" % [count, radius, aperture * 2.0])


func clearance(atlas: RefCounted, p: Vector2) -> Vector2:
	return Vector2(atlas.nearest_route(p.x, p.y, false).get("distance", 99.0),
		atlas._nearest_in(atlas._server_grid, p.x, p.y, false, true).get("distance", 99.0))


func test_camps(lm: Node3D, atlas: RefCounted, stage: Node3D) -> void:
	var camp_count := 0
	var awnings := 0
	var min_main := Vector2.INF
	var min_all := Vector2.INF
	var min_anchors := INF
	var max_gap := 0.0
	var pole_gap := -INF
	var feet := 0
	for idx in lm.placements.size():
		var p: Dictionary = lm.placements[idx]
		var item: Dictionary = lm.items[idx]
		if not p.kind in ["camp", "camp_piece"]:
			continue
		var d := clearance(atlas, item.center) - Vector2.ONE * float(p.footprint)
		min_all = min_all.min(d)
		var cover: MeshInstance3D = item.lods[item.lod].get_node_or_null("fly")
		if cover == null:
			cover = item.lods[item.lod].get_node_or_null("Canopy")
		if cover != null:
			awnings += 1
			var bases := PackedVector2Array()
			for v in cover.mesh.get_faces():
				if v.y > -Landmarks.FLY_POST_DEPTH + 0.04:
					continue
				var tip: Vector3 = cover.global_transform * v
				var point := Vector2(tip.x, tip.z)
				var known := false
				for base in bases:
					known = known or point.distance_to(base) < 0.3
				if not known:
					bases.append(point)
				var post_gap: float = tip.y - stage.height_at(tip.x,tip.z)
				pole_gap = maxf(pole_gap, post_gap)
				if post_gap > 0.0:
					print("POST ",p.site," ",tip," ",post_gap)
			feet += bases.size()
		if p.kind != "camp":
			continue
		camp_count += 1
		var bed = item.node.get_node("FireGlow/Hearth")
		var fire := Vector2(bed.global_position.x, bed.global_position.z)
		var gap := absf(bed.global_position.y - stage.height_at(fire.x, fire.y))
		max_gap = maxf(max_gap, gap)
		min_main = min_main.min(d)
		var site: Dictionary = atlas.site_by_id.get(p.site, {})
		var cage := Vector2.INF
		if not site.is_empty():
			var center := Vector2(site.center.x, site.center.z)
			cage = center + site.cage
			for anchor in [site.cage, site.guardian, site.artifact, site.approach]:
				min_anchors = minf(min_anchors, item.center.distance_to(center + anchor) - float(p.footprint))
		print("SITE ", p.site, " main=", item.center, " fire=", fire, " cage=", ("none" if cage == Vector2.INF else str(cage)), " margin=", d)
	check(feet == 54 and pole_gap < 0.0, "actual posts=%d max gap to ground m=%.4f" % [feet,pole_gap])
	check(camp_count == 13 and awnings == 13 and max_gap < 0.002,
		"camps=%d covers=%d max_hearth_height_error_m=%.6f" % [camp_count, awnings, max_gap])
	check(min_main.x > 1.6 and min_main.y > 1.6 and min_all.x > 1.3 and min_all.y > 1.3 and min_anchors > 1.3,
		"planned clearances visual/server m main=%s all=%s gameplay_anchors=%.3f" % [min_main, min_all, min_anchors])


func test_trees(lm: Node3D) -> void:
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/trees/owner_forest_plan.json"))
	var tree: Array = plan.resourceRemap["village-tree-993"]
	var protected_tree := Vector2(tree[0],tree[1])
	var all_trees := PackedVector2Array()
	for p in plan.trees + plan.resourceRemap.values() + plan.innerRemap.values():
		all_trees.append(Vector2(p[0],p[1]))
	for p in plan.resourceRemap.values():
		if p.size() >= 8:
			all_trees.append(Vector2(p[-2],p[-1]))
	var closest := INF
	var ids := ""
	var shelter := Vector2.INF
	var checks := 0
	for p in lm.placements:
		if not p.kind in ["camp","camp_piece"]:
			continue
		var q := Vector2(p.position.x,p.position.z)
		if p.site=="lf_site_04" and p.piece=="fly":
			shelter = q
		var r := 0.75 * (float(p.footprint) + (0.8 if p.kind=="camp_piece" else 1.5))
		for v in all_trees:
			var d := q.distance_to(v) - r
			if d < closest:
				closest=d
				ids=p.site + "/" + p.piece + " vs " + str(v)
			checks += 1
	check(all_trees.size() >= 2865 and closest>=0.0, "tree_plan=%d camp_pairs=%d min_clearance_m=%.4f %s" % [all_trees.size(),checks,closest,ids])
	check(protected_tree.is_equal_approx(Vector2(-34.68,74.22)) and shelter.is_finite() and protected_tree.distance_to(shelter)>=2.25,
		"village-tree-993=%s fly=%s distance_m=%.4f" % [protected_tree,shelter,protected_tree.distance_to(shelter)])


func test_shrubs(lm: Node3D) -> void:
	var plants: Array = lm.arena_node.find_children("shrub_rim_*", "MeshInstance3D", true, false)
	var closest := INF
	var water := INF
	var support := PackedFloat32Array()
	support.resize(plants.size())
	support.fill(0.30)
	for part: MeshInstance3D in lm.arena_node.find_children("*", "MeshInstance3D", true, false):
		var tag := String(part.name)
		if not (tag.begins_with("rock_") or tag.begins_with("fossil_wall") or tag=="FossilFoot"):
			continue
		var t: Transform3D = lm.arena_root.global_transform.affine_inverse() * part.global_transform
		var bounds := t * part.get_aabb()
		var rect := Rect2(Vector2(bounds.position.x,bounds.position.z),Vector2(bounds.size.x,bounds.size.z))
		var faces: PackedVector3Array = t * part.mesh.get_faces()
		for i in plants.size():
			var p: Vector3 = plants[i].position
			if not rect.has_point(Vector2(p.x,p.z)):
				continue
			for j in range(0,faces.size(),3):
				var hit = Geometry3D.ray_intersects_triangle(Vector3(p.x,28,p.z), Vector3.DOWN, faces[j], faces[j+1], faces[j+2])
				if hit != null:
					support[i] = maxf(support[i],hit.y)
	var max_gap := -INF
	for i in plants.size():
		var shrub: MeshInstance3D = plants[i]
		max_gap = maxf(max_gap,shrub.position.y - support[i])
		var p := shrub.position
		closest = minf(closest, Vector2(p.x,p.z).length())
		if not shrub.visible:
			continue
		var wp: Vector3 = shrub.global_transform * shrub.get_aabb().get_center()
		for disc in lm.arena_clear_discs:
			water = minf(water, Vector2(wp.x,wp.z).distance_to(disc[0]) - float(disc[1]))
	check(plants.size() == Landmarks.RIM_PLANTS.size() and closest >= 14.8 and water > 0.0 and max_gap < 0.0,
		"shrub_count=%d arena_radius_min_m=%.3f water_extra_m=%.3f max_root_gap_m=%.4f" % [plants.size(),closest,water,max_gap])


func test_quarry(quarry: Node3D, atlas: RefCounted, glades: Array, lm: Node3D) -> void:
	check(quarry.items.size() == 2, "terrace and crane present")
	for item in quarry.items:
		var min_glade := INF
		var min_path := Vector2.INF
		var unique := {}
		var mesh: Mesh = item.node.mesh
		for p in mesh.get_faces():
			var v: Vector3 = item.node.global_transform * p
			unique[Vector2(v.x, v.z)] = true
		for xz in unique:
			min_path = min_path.min(clearance(atlas, xz))
			for g in glades:
				min_glade = minf(min_glade, xz.distance_to(g[0]))
		check(min_glade >= 10.0 and min_path.x >= Quarry.TRAIL_KEEP and min_path.y >= Quarry.TRAIL_KEEP,
			"%s center=%s glades_m=%.3f courses_m=%s triangles=%d" % [item.node.name, item.center,
			min_glade, min_path, mesh.get_faces().size()/3])



		if item.node.name != "QuarryTerraces":
			continue
		var faces := mesh.get_faces()
		var closest := INF
		var target := ""
		var shelter := INF
		for p in lm.placements:
			if not p.kind in ["camp","camp_piece"]:
				continue
			var q := Vector2(p.position.x,p.position.z)
			if q.distance_to(item.center) > item.radius + 24.0:
				continue
			var distance := INF
			for i in range(0,faces.size(),3):
				var a := Vector2(faces[i].x,faces[i].z)
				var b := Vector2(faces[i+1].x,faces[i+1].z)
				var c := Vector2(faces[i+2].x,faces[i+2].z)
				if absf((c-a).cross(b-a)) > 0.000001 and Geometry2D.point_is_inside_triangle(q,a,b,c):
					distance = 0.0
					break
				distance=minf(distance,q.distance_to(Geometry2D.get_closest_point_to_segment(q,a,b)))
				distance=minf(distance,q.distance_to(Geometry2D.get_closest_point_to_segment(q,b,c)))
				distance=minf(distance,q.distance_to(Geometry2D.get_closest_point_to_segment(q,c,a)))
			if p.site=="lf_site_04" and p.piece=="fly":
				shelter = distance
			var margin := distance - float(p.footprint)
			if margin < closest:
				closest = margin
				target=p.site + "/" + p.piece
		check(closest >= 0.0 and is_finite(shelter) and shelter > 2.2,
			"terraces projected XZ triangle clearance to camp discs m=%.3f nearest=%s shelter04_wall_m=%.3f" % [closest,target,shelter])


func test_meshes(lm: Node3D, quarry: Node3D, atlas: RefCounted) -> void:
	var parts := lm.find_children("*", "MeshInstance3D", true, false)
	parts.append_array(quarry.find_children("*", "MeshInstance3D", true, false))
	var done := {}
	var winding_bad := {}
	var finite := true
	var tagged := ["CirclePavement","ArenaFlagstones","BuriedRibs","Trilithon","StoneCircle","FossilFoot","FossilBones","RimStakesLeft","RimStakesRight",
		"PortalAndCart","QuarryCrane","QuarryTerraces","Canopy","Hearth","fly","Tripod"]
	for part: MeshInstance3D in parts:
		if not String(part.name) in tagged or part.mesh == null or done.has(part.mesh):
			continue
		done[part.mesh] = true
		for surface in part.mesh.get_surface_count():
			var a := part.mesh.surface_get_arrays(surface)
			var points: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
			var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX] if a[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(points.size()))
			for i in range(0, indices.size(), 3):
				var id := indices[i]
				var normal := (points[indices[i+2]] - points[id]).cross(points[indices[i+1]] - points[id])
				finite = finite and normal.is_finite() and normals[id].is_finite()
				if normal.length_squared() <= 0.0000000000001 or normal.dot(normals[id]) < -0.00001:
					winding_bad[part.name] = 1 + winding_bad.get(part.name, 0)
	check(finite and winding_bad.is_empty(), "mesh_count=%d invalid_faces=%s" % [done.size(), winding_bad])
	var paths := Vector2.INF
	var close_sites := ["",""]
	var closest := INF
	var cage_distance := INF
	var cage_id := ""
	var poi_anchors := {}
	var poi_dist := {}
	var poi_nearest := {}
	var fixture: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/forest_rescue/game/fixtures/boss_unlocked.json"))
	for poi in fixture.adventure.pois:
		if poi.kind != "site":
			continue
		var targets: Dictionary = poi.targets
		var anchors: Array = targets.get("landmarks", []).duplicate()
		for name_id in ["plate_left","plate_right"]:
			if targets.has(name_id):
				anchors.append(targets[name_id])
		if poi.variation == "winch_sequence":
			# actor_director.device_spot() for the supplied 45 degree camera.
			var key := Vector2(targets.key.x,targets.key.z)
			var cage := Vector2(targets.cage.x,targets.cage.z)
			var screen := Vector2(1,-1).normalized()
			var du := (key - cage).dot(screen)
			if du < 0.0 and du > -4.6:
				key += screen * (-4.6 - du) - Vector2.ONE.normalized()
			anchors.append({"x":key.x,"z":key.y})
		var site: Dictionary = atlas.site_by_id[poi.id]
		if Vector2(targets.cage.x,targets.cage.z) != Vector2(site.center.x,site.center.z) + site.cage:
			check(false,"fixture cage diverges from atlas " + poi.id)
		if not anchors.is_empty():
			poi_anchors[poi.id] = anchors
			poi_dist[poi.id] = INF

	var most := ""
	for item in lm.items:
		if item.site.is_empty():
			continue
		var cells := {}
		for lod in [0,1,2]:
			lm._set_lod(item,lod)
			for part: MeshInstance3D in item.node.find_children("*", "MeshInstance3D", true, false):
				if not part.is_visible_in_tree() or not part.mesh is ArrayMesh:
					continue
				for p in part.mesh.get_faces():
					var w: Vector3 = part.global_transform * p
					cells[Vector2(w.x, w.z).snappedf(0.1)] = true
		var site: Dictionary = atlas.site_by_id.get(item.site,{})
		for cell in cells:
			var path := clearance(atlas, cell)
			for i in 2:
				if path[i] < paths[i]:
					close_sites[i] = item.site + ":" + item.id + " " + str(cell)
			paths = paths.min(path)
			for pt in poi_anchors.get(item.site,[]):
				var d: float = cell.distance_to(Vector2(pt.x,pt.z))
				if d < poi_dist[item.site]:
					poi_dist[item.site] = d
					poi_nearest[item.site] = item.id + " " + str(cell) + " target " + str(Vector2(pt.x,pt.z))
			if not site.is_empty():
				for anchor in [site.cage, site.approach, site.guardian, site.artifact]:
					var d := Vector2(site.center.x,site.center.z).distance_to(cell-anchor)
					if anchor == site.cage and d < cage_distance:
						cage_distance = minf(cage_distance, d)
						cage_id = item.site + ":" + item.id
					if d < closest:
						closest = d
						most = item.site + ":" + item.id
	print("NEAREST visual ",close_sites[0]," server ",close_sites[1])
	check(paths.x >= 1.6 and paths.y >= 1.6 and closest > 1.3 and cage_distance >= 2.4, "LOD0+1+2 sampled XZ path_m=%s nearest_anchor_m=%.3f at %s cage_min_m=%.3f at %s" % [paths,closest,most,cage_distance,cage_id])

	for site in poi_anchors:
		check(poi_dist[site] >= 1.3, "%s fixture subtarget_m=%.3f nearest=%s" % [site,poi_dist[site],poi_nearest[site]])


func test_roofs(stage: BakedGround, lm: Node3D) -> void:
	# A roof must not materialise a single undiscovered prop. Compare the
	# animated gate before and after the real roof controller changes zoom.
	check(stage.props.get_child_count() == 0, "no actor spawned by landmarks")
	var game := GameStub.new()
	game.stage = stage
	var director := Director.new()
	director.game = game
	for kind: String in ["wood","iron","root"]:
		var cage := Rig.new()
		var actor_id := "cage_lf_site_01"
		cage.setup(actor_id,"res://assets/forest_rescue/props/lf_cage_%s.glb"%kind)
		if kind == "root":
			cage.poll_load(true) # The actor was ready before entering the props branch.
		stage.props.add_child(cage)
		if not cage.is_ready():
			cage.poll_load(true)
		lm._watch_prop(cage)
		lm._watch_cage_roofs()
		var roof := cage.part("roof")
		var door := director.door_node(cage)
		var cap: MeshInstance3D = roof.get_node_or_null("CapRails") if roof else null
		check(cap != null and door != null and roof.find_children("CapRails","MeshInstance3D",true,false).size()==1 and
			cap.mesh.get_surface_count()==1 and cap.mesh.get_faces().size()/3==276 and
			cap.find_children("*","CollisionObject3D",true,false).is_empty(), "cage/%s one attached 276 triangle grille" % kind)
		if cap == null or door == null:
			cage.free()
			continue
		director.swing_door(cage,0.0)
		var start := door.transform
		var passed := true
		for lod in [0,2,1]:
			cage.set_lod(lod,true)
			cage.set_active(true)
			stage.camera_zoom = 185.0
			var state := {"captives":[{"state":"caged"}]}
			director.update_roof(cage,"lf_site_01",state,0.5)
			passed = passed and cap.is_visible_in_tree() and cap.transparency == 0.0
			stage.camera_zoom = 68.0
			director.update_roof(cage,"lf_site_01",state,0.24)
			passed = passed and is_equal_approx(cap.transparency,0.552) and cap.cast_shadow == 0
			director.update_roof(cage,"lf_site_01",state,0.5)
			passed = passed and not cap.is_visible_in_tree()
			director.update_roof(cage,"lf_site_01",{},0.5)
			passed = passed and cap.is_visible_in_tree() and cap.cast_shadow == 1
			cage.set_active(false)
			passed = passed and not cap.is_visible_in_tree() and start.is_equal_approx(door.transform)
		cage.set_active(true)
		director.swing_door(cage,1.0)
		passed = passed and not start.is_equal_approx(door.transform)
		director.swing_door(cage,0.0)
		check(passed and start.is_equal_approx(door.transform), "cage/%s all LODs hidden prop, roof fade, shadow and gate" % kind)
		cage.free()
	game.free()
	director.free()
	check(stage.props.get_child_count()==0,"detached actor leaves no roof")


func test_paving(lm: Node3D) -> void:
	var paving: MeshInstance3D = lm.arena_node.find_child("ArenaFlagstones",true,false)
	var ribs: MeshInstance3D = lm.arena_node.find_child("BuriedRibs",true,false)
	var high := -INF
	var low := INF
	var corridor := INF
	var inner := INF
	for v in paving.mesh.get_faces():
		if v.y > 0.30:
			low = minf(low,v.y)
			high = maxf(high,v.y)
	for v in ribs.mesh.get_faces():
		corridor = minf(corridor,absf(v.x))
		inner = minf(inner,Vector2(v.x,v.z).length())
	check(low>=0.319 and high<=0.343 and paving.mesh.get_surface_count()==1,
		"arena flagstones y=[%.4f,%.4f] walkable y=0.321" % [low,high])
	check(corridor>Landmarks.ARENA_ENTRANCE_HALF and inner>10.0 and ribs.mesh.get_surface_count()==1,
		"arena foreground ribs outside entry min_abs_x=%.3f radius=%.3f" % [corridor,inner])


func test_track(lm: Node3D, atlas: RefCounted, stage: BakedGround, quarry: Node3D) -> void:
	var index: int = lm.placements.find_custom(func(p):return p.id=="lf_env_quarry_mine")
	var p: Dictionary = lm.placements[index]
	var item: Dictionary = lm.items[index]
	var model: MeshInstance3D = item.lods[0].get_node("PortalAndCart")
	var fixed := true
	for node: Node3D in item.lods:
		fixed = fixed and node.get_node("PortalAndCart").mesh == model.mesh
		var shell := node.find_child("lf_env_quarry_mine_LOD*",true,false)
		fixed = fixed and shell != null and shell.mesh.get_surface_count()==1
	check(fixed and model.mesh.get_surface_count()==3, "portal and track shared across LODs, 3 surfaces + 1 shell, triangles=%d" % (model.mesh.get_faces().size()/3))
	var heights := Landmarks._track_levels(p,stage.height_at)
	var course := Vector2.INF
	var slope := 0.0
	var low := INF
	var high := -INF
	var extent := 0.0
	var free_tie := -INF
	var low_strut := -INF
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/trees/owner_forest_plan.json"))
	var trees := {}
	var near := INF
	var closest := ""
	for id in plan.resourceRemap:
		var t: Array = plan.resourceRemap[id]
		var tree := Vector2(t[0],t[1])
		if tree.distance_to(item.center) < 40.0:
			trees[id]=tree
	var rail_trees := INF
	var previous := Vector3.ZERO
	for i in Landmarks.RAIL_COUNT+1:
		var t := float(i)/Landmarks.RAIL_COUNT
		var at := Landmarks._track(t)+Vector3.UP*(heights[i].y+0.174)
		var q := model.global_transform*at
		for id in trees:
			rail_trees = minf(rail_trees,Vector2(q.x,q.z).distance_to(trees[id]))
		if i>0:
			var delta := q-previous
			extent += delta.length()
			slope = maxf(slope,absf(delta.y)/Vector2(delta.x,delta.z).length())
		previous=q
		for side: float in [-1.0,1.0]:
			var r := at+Landmarks._across(t)*Landmarks.GAUGE_HALF*side
			var pos := model.global_transform*r
			var gap := pos.y-stage.height_at(pos.x,pos.z)
			low = minf(low,gap)
			high = maxf(high,gap)
			var foot := heights[i].x if side<0.0 else heights[i].z
			var d := heights[i].y - foot
			if d>0.03 or i==Landmarks.RAIL_COUNT:
				var foot_y := at.y - d - 0.32
				# Locate an actual post foot in the timber surface.
				var samples := 0
				for v: Vector3 in model.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
					if absf(v.y-foot_y)<0.0005 and Vector2(v.x-r.x,v.z-r.z).length()<0.14:
						samples += 1
				if samples<3:
					check(false,"missing trestle station %d side %s" % [i,side])
				low_strut = maxf(low_strut,gap - (d+0.32)*p.scale)
			else:
				free_tie = maxf(free_tie,gap - 0.1985*p.scale)
	check(slope<=0.2902 and low>0.09 and high<1.49*p.scale and extent>=20.0,
		"rail length %.3f m grade<=%.4f height above terrain [%.3f,%.3f] m" % [extent,slope,low,high])
	check(low_strut<=0.0 and free_tie<0.02,"trestle and sleeper maximum gaps [%.3f,%.3f] m" % [low_strut,free_tie])
	var glade := INF
	var points := {}
	for part: MeshInstance3D in [model,quarry.items[0].node,quarry.items[1].node]:
		for loc in part.mesh.get_faces():
			var pos := part.global_transform*loc
			var q := Vector2(pos.x,pos.z)
			if points.has(q):
				continue
			points[q]=true
			if part==model:
				course=course.min(clearance(atlas,q))
				for g in atlas.sites:
					glade=minf(glade,q.distance_to(Vector2(g.center.x,g.center.z)))
			for key in trees:
				var d := q.distance_to(trees[key])
				if d<near:
					near=d
					closest=key+" "+String(part.name)
	check(course.x>=3.4 and course.y>=3.4 and glade>=10.0,
		"adit mouth, supports, rails and wagon route_m=%s nearest_site_m=%.3f" % [course,glade])
	check(rail_trees>3.20 and near>1.1, "resource plan nearest_track_axis_m=%.3f nearest_quarry_vertex_m=%.3f %s" % [rail_trees,near,closest])


func count_cost(lm: Node3D, quarry: Node3D) -> void:
	var counts := {}
	var total := 0
	var surfaces := 0
	for root_node: Node3D in [lm,quarry]:
		for part: MeshInstance3D in root_node.find_children("*","MeshInstance3D",true,false):
			if not part.is_visible_in_tree() or part.mesh == null:
				continue
			var tag := String(part.name)
			if tag in ["Trilithon","StoneCircle","CirclePavement","FossilFoot","FossilBones","BuriedRibs",
					"ArenaFlagstones","PortalAndCart","QuarryCrane","QuarryTerraces","Canopy","fly","Hearth","Tripod"]:
				if not counts.has(tag):
					counts[tag] = [0,0,0]
				var n := part.mesh.get_faces().size()/3
				counts[tag][0]+=1
				counts[tag][1]+=n
				counts[tag][2]+=part.mesh.get_surface_count()
				total+=n
				surfaces+=part.mesh.get_surface_count()
	print("VISIBLE_SUBSET ",counts," triangles=",total," surfaces=",surfaces)
