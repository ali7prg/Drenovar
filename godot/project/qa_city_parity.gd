extends SceneTree

# Proves that the incremental city presentation (0.6.0) renders exactly what the
# full-rebuild implementation from 0.5.9 renders, for a sequence of authoritative
# state changes, while rebuilding vegetation only when it actually changes.
# Build 52 (town plan) intentionally changes the town ground: yards and straight
# streets replace the 0.5.9 roads, felled trees leave no stump, the scattered level
# props (city-details overlays) are replaced by the yard dressing and the town is
# cleared of undergrowth. Buildings, workers, markers and plots are still compared
# with 0.5.9; the ground, vegetation and parade are compared with a fresh full
# build of the current code (the incremental update must equal a rebuild).

const WorldReference = preload("res://tests/world_reference.gd")

var failures: Array[String] = []
var checks := 0

func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		push_error(detail)

func _initialize() -> void:
	call_deferred("run")

func material_key(material: Material) -> String:
	if material == null:
		return "-"
	# 1023: the scenery atlas material is a ShaderMaterial (src/scenery.gdshader) with the same
	# atlas, vertex colour, cut-out and lighting as the 0.5.9 StandardMaterial3D; it keys as that.
	if material is ShaderMaterial and material.shader != null and material.shader.resource_path == "res://src/scenery.gdshader":
		var atlas: Variant = material.get_shader_parameter("atlas")
		return "StandardMaterial3D:" + (atlas.resource_path if atlas is Texture2D else "")
	if material is BaseMaterial3D and material.albedo_texture != null:
		return material.get_class() + ":" + material.albedo_texture.resource_path
	if material is ShaderMaterial:
		return "shader:" + material.shader.resource_path
	return material.get_class()

func batch_rows(stage: Node3D, raw := false) -> Array:
	var rows: Array = []
	for batch in stage.render_batches:
		if not is_instance_valid(batch.node):
			continue
		var node: MultiMeshInstance3D = batch.node
		var mesh: Mesh = node.multimesh.mesh
		# Imported meshes are shared resources; generated quads are compared by shape.
		var mesh_key := "%s#%d" % [mesh.resource_path, mesh.get_instance_id()] if not mesh.resource_path.is_empty() or not mesh is PrimitiveMesh \
			else "%s:%s" % [mesh.get_class(), str(mesh.get_aabb())]
		# 0.6.0 forest trees (assets/*/forest60) intentionally keep their own foliage material
		# instead of the shared scenery atlas; everything else must match 0.5.9 exactly.
		var material := "forest60" if str(mesh.resource_path).contains("/forest60/") else material_key(node.material_override)
		var head := "%s|%s|%s|%s|%s" % [mesh_key, material, str(batch.total),
			JSON.stringify(batch.layer), str(node.cast_shadow)]
		if raw:
			var used: PackedFloat32Array = node.multimesh.buffer.slice(0, int(batch.visible) * 12) if node.visible else PackedFloat32Array()
			rows.append(head + "|" + str(node.visible) + "|" + str(hash(used)))
			continue
		var instances: Array = []
		if node.visible:
			var buffer: PackedFloat32Array = node.multimesh.buffer
			for i in int(batch.visible):
				var values: Array = []
				for j in 12:
					values.append(snappedf(buffer[i * 12 + j], 0.0001))
				instances.append(str(values))
		instances.sort()
		rows.append(head + "|" + str(node.visible) + "|" + str(instances.hash()))
	rows.sort()
	return rows

func node_rows(parent: Node3D) -> Array:
	var rows: Array = []
	for child: Node3D in parent.get_children():
		var overrides: Array = []
		for mesh: MeshInstance3D in child.find_children("*", "MeshInstance3D", true, false):
			overrides.append(material_key(mesh.material_override))
		# Since build 1026 a building stands on its levelled pad (landscape.gd update_building_pads), not
		# on the 0.5.9 slope: X/Z are compared with 0.5.9; the height with a full rebuild (ground_snapshot).
		var at := child.transform.origin
		rows.append("%s|%s|%s|%s" % [child.scene_file_path, var_to_str(Vector2(at.x, at.z)), str(child.transform.basis.get_scale().snappedf(0.0001)), str(overrides)])
	rows.sort()
	return rows

## flat: X/Z only (city markers stand on the 1026 pads; their height is compared with a rebuild).
func marker_rows(markers: Array, flat := false) -> Array:
	var rows: Array = markers.map(func(m): return "%s|%s|%s" % [m.get("id", ""), m.kind,
		var_to_str(Vector2(m.position.x, m.position.z)) if flat else var_to_str(m.position)])
	rows.sort()
	return rows

# Construction scaffolding is drawn by CityWorks since build 30 (timber frame
# with the rising building), so the 0.5.9 scaffold model is left out of the
# comparison; every other building node must still match.
func without_scaffold(rows: Array) -> Array:
	return rows.filter(func(row): return not String(row).contains("scaffold") and not String(row).contains("/city-details/"))

# Since the city wall (build 36) only plots inside the yard are offered; the 0.5.9
# plots are compared within the same yard.
func yard_plots(plots: Array, yard) -> Array:
	return plots.filter(func(m): return str(m.item.id).begins_with("site-") or yard.inside(m.position.x, m.position.z, 6.0))

# Levels reworked from the architectural references (architecture-v2, game.json
# "levelModels") intentionally replace the 0.5.9 model at their plot; both the new
# scene and the old model standing at that spot are left out, every other building
# node must still match.
var reworked_spots := {}

func without_reworked(rows: Array) -> Array:
	return rows.filter(func(row):
		var parts := String(row).split("|")
		return parts.size() < 2 or not reworked_spots.has(parts[1]))

func note_reworked(stage: Node3D) -> void:
	reworked_spots.clear()
	for child: Node3D in stage.buildings.get_children():
		if child.scene_file_path.contains("/architecture-v2/"):
			var at := child.transform.origin
			reworked_spots[var_to_str(Vector2(at.x, at.z))] = Vector2(at.x, at.z)

# Build 54: a reworked level places its own worker (worker_offset of the level scene),
# so workers on plots of reworked buildings are not compared with 0.5.9.
func workers_of_original(stage: Node3D) -> Array:
	var spots := reworked_spots.values()
	var rows: Array = []
	for child: Node3D in stage.workers.get_children():
		var near := false
		for spot: Vector2 in spots:
			if Vector2(child.position.x, child.position.z).distance_to(spot) < 7.5:
				near = true
				break
		if not near:
			rows.append("%s|%s" % [child.scene_file_path, var_to_str(child.transform.origin)])
	rows.sort()
	return rows

func snapshot(stage: Node3D, yard) -> Dictionary:
	return {"buildings": without_reworked(without_scaffold(node_rows(stage.buildings))), "workers": workers_of_original(stage),
		"markers": marker_rows(stage.place_markers, true), "plots": marker_rows(yard_plots(stage.empty_plots, yard), true)}

func town_rows(stage: Node3D) -> Array:
	var rows: Array = []
	for node in stage.town.get_children():
		if node is MeshInstance3D and node.mesh != null:
			rows.append("%s|%d|%s" % [node.name, node.mesh.get_faces().size(), str(hash(node.mesh.get_faces()))])
	rows.sort()
	return rows

func ground_snapshot(stage: Node3D) -> Dictionary:
	return {"buildings": node_rows(stage.buildings), "workers": node_rows(stage.workers),
		"batches": batch_rows(stage), "trees": stage.selectable_trees.map(func(t): return t.id),
		"tree_heights": stage.eligible_trees.map(func(t): return [t.tree.id, t.tree.p[1], t.p.y, t.transform.origin.y]),
		"building_heights": stage.buildings.get_children().map(func(n): return snappedf(n.transform.origin.y, 0.0001)),
		"marker_heights": stage.place_markers.map(func(m): return snappedf(m.position.y, 0.0001)),
		"standing": stage.standing_tree_cells.size(), "parade": stage.parade_slots.map(func(s): return var_to_str(s.position)),
		"streets": var_to_str(stage.city_streets), "town": town_rows(stage),
		"mask": str(hash(stage.town_plan.mask.get_data())) if stage.town_plan.mask != null else ""}

## The first row only one side has (0.5.9 → current), for the failure message.
func first_difference(a: Array, b: Array) -> String:
	for row in a:
		if not row in b:
			return "0.5.9 only: " + str(row).left(220) + " | current only: " + str(b.filter(func(r): return not r in a).slice(0, 1)).left(220)
	return "current only: " + str(b.filter(func(r): return not r in a).slice(0, 1)).left(220)

func compare(label: String, before: Node3D, after: Node3D, fresh: Node3D) -> void:
	for zoom in [32.0, 70.0, 110.0]:
		for stage in [before, after, fresh]:
			stage.target = Vector3(4, 0, -6)
			stage.zoom = zoom
			stage.update_camera(0, true)
			stage.update_visible_batches()
		note_reworked(after)
		var a := snapshot(before, after.walls)
		var b := snapshot(after, after.walls)
		for key in a:
			check(a[key] == b[key], "%s zoom=%d: %s differs from 0.5.9 (%s)" % [label, zoom, key, first_difference(a[key], b[key])])
		var c := ground_snapshot(after)
		var d := ground_snapshot(fresh)
		for key in c:
			check(c[key] == d[key], "%s zoom=%d: %s differs from a full rebuild" % [label, zoom, key])

func rebuilt(data: Dictionary, state: Dictionary) -> Node3D:
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, state.duplicate(true), "city", {})
	return stage

func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var original = load("res://tests/reference059/landscape.gd")
	var candidate = load("res://src/landscape.gd")
	var before = original.new()
	var after = candidate.new()
	root.add_child(before)
	root.add_child(after)
	var state: Dictionary = data.demo.duplicate(true)
	await before.setup(data, state, "city", {})
	await after.setup(data, state, "city", {})
	var fresh: Node3D = await rebuilt(data, state)
	compare("initial", before, after, fresh)
	fresh.free()
	var steps: Array = []
	# 1. Building upgrade: no vegetation change.
	steps.append(func(s): s.city.buildings[1].level = 2)
	# 2. Construction order on a free plot: the scaffold appears and its plot is cleared of
	#    trees (a V6 order has no clearing step; build 1024).
	steps.append(func(s): s.city.kingdom.order = {"kind": "build", "plotId": "v1-5", "type": "RES-02"})
	# 3. Trees felled.
	steps.append(func(s): s.city.progress.felled = [data.woods[3].id, data.woods[40].id, data.woods[400].id])
	# 4. New building placed and plot cleared (vegetation exclusions change).
	steps.append(func(s):
		s.city.kingdom.order = null
		s.city.kingdom.clearedPlots.append("v1-5")
		s.city.buildings.append({"id": "building-v1-5", "type": "RES-02", "plotId": "v1-5", "level": 1}))
	# 5. A grove cleared.
	steps.append(func(s): s.city.progress.cleared = [data.clearings[0].id])
	# 6. Troops trained: parade only.
	steps.append(func(s): s.city.military.owned = {"ENG-01": 6, "ENG-03": 4})
	# 7. Unrelated state echo (poll with identical city).
	steps.append(func(s): s.serverTime = float(s.serverTime) + 800.0)
	var rebuilds_before: int = after.vegetation_rebuilds
	var ground_before: int = after.ground_rebuilds
	var index := 0
	var vegetation_steps: Array = []
	for step: Callable in steps:
		index += 1
		state = state.duplicate(true)
		step.call(state)
		var counted: int = after.vegetation_rebuilds
		before.present(state)
		after.present(state)
		if after.vegetation_rebuilds != counted:
			vegetation_steps.append(index)
		fresh = await rebuilt(data, state)
		compare("step %d" % index, before, after, fresh)
		fresh.free()
	check(vegetation_steps == [2, 3, 4, 5], "Vegetation rebuilt on unexpected steps: " + str(vegetation_steps))
	check(after.ground_rebuilds - ground_before == 3, "Ground cover rebuilt %d times, expected 3 (site + plot + grove)" % (after.ground_rebuilds - ground_before))
	var vegetation_total: int = after.vegetation_rebuilds - rebuilds_before
	before.free()
	after.free()
	await process_frame
	# World map: identical batches at several poses after the time-sliced build.
	var world_before = original.new()
	var world_after = candidate.new()
	root.add_child(world_before)
	root.add_child(world_after)
	await WorldReference.setup(world_before, data)
	await world_after.setup(data, data.demo, "world", {})
	check(world_before.render_batches.size() == world_after.render_batches.size(), "World batch count differs from 0.5.9")
	for pose in [[Vector3.ZERO, 60.0, 0.0], [Vector3(40, 0, -30), 100.0, 0.7], [Vector3(-60, 0, 50), 260.0, 2.1], [Vector3(10, 0, 10), 45.0, -1.2]]:
		world_after.target = pose[0]
		world_after.zoom = pose[1]
		world_after.world_yaw = pose[2]
		world_after.update_camera(0, true)
		WorldReference.cull_at(world_before, world_after)
		check(batch_rows(world_before, true) == batch_rows(world_after, true), "World batches differ from 0.5.9 at zoom %d" % int(pose[1]))
		check(marker_rows(world_before.place_markers) == marker_rows(world_after.place_markers), "World markers differ")
		check(marker_rows(world_before.empty_plots) == marker_rows(world_after.empty_plots), "World plots differ")
	print("QA_CITY_PARITY steps=", steps.size(), " vegetation_rebuilds=", vegetation_total,
		" checks=", checks, " failures=", failures.size())
	quit(0 if failures.is_empty() else 1)
