extends SceneTree
## godot --headless --path godot/project --script ../tools/qa_forest_canopy.gd
## Exercise a crown straddling an atlas seam, partial fog, a fade and felling
## without making a save or relying on a particular town layout.

const Canopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const Cards = preload("res://src/forest_rescue/world/forest_impostors.gd")
const Occluders = preload("res://src/forest_rescue/world/forest_occluders.gd")
const Groves = preload("res://src/forest_rescue/world/forest_outer_groves.gd")
const World = preload("res://src/forest_rescue/world/forest_world.gd")
const Mist = preload("res://src/forest_rescue/world/forest_mist_crowns.gd")
const Graphics = preload("res://src/pc/pc_graphics.gd")
# UV start along y and width along x. Same as forest_mist_crowns.gdshader.
const MIST_CROP := [Vector2(0.19, 0.62), Vector2(0.17, 0.93), Vector2(0.04, 0.47)]
var errors: Array[String] = []


class ProbeStage extends Node3D:
	var camera_target := Vector3(-1.0, 0.0, 3.9)
	var camera_zoom := 123.0
	var camera := Camera3D.new()
	var selectable_trees := []


func _initialize() -> void:
	# Standalone QA bypasses the client handshake that selects the map.
	World.MapProfile.configure("1035" if OS.get_cmdline_user_args().has("--qa-map-1035") else "1036")
	print("QA_FOREST_MAP legacy=", World.MapProfile.legacy)
	call_deferred("verify")


func check(ok: bool, message: String) -> void:
	if not ok:
		errors.append(message)
		push_error(message)


func verify() -> void:
	var forest := Canopy.new()
	root.add_child(forest)
	var cards := Cards.new()
	forest.add_child(cards)
	cards.available = true
	cards.quad = cards._make_quad()
	forest.impostors = cards
	var mesh := BoxMesh.new()
	var tree := forest.register_mesh("tree:owner_oak:v1", [mesh, mesh, mesh], [12, 12, 12], Canopy.KIND_TREE, 1.0, 1.0)
	var base := Vector2(55.96, 6.5)
	var neighbour := Vector2(50.0, 7.5)
	var cell := Canopy.cell_of(base.x, base.y)
	var chunk := forest.chunk_for_cell(cell)
	forest.chunk_class[chunk] = "full"
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 185
	var target := Vector3(49.0, 0.0, 7.0)
	camera.position = target + Vector3(75, 83, 75)
	camera.look_at(target)
	for spot: Vector2 in [base, neighbour]:
		var root_pos := Vector3(spot.x, 0, spot.y)
		forest.add_instance(tree, Transform3D(Basis.IDENTITY, root_pos))
		forest.add_impostor(Transform3D(Basis.IDENTITY, root_pos + Vector3(0.8, 3.5, 0.1)), Color(spot.x, spot.y, 1.0, 4.0))
	var keep := func(_x: float, _z: float) -> bool: return true
	var key := func(_cell: int) -> int: return 7
	var mixed := func(_cell: int) -> int: return 0
	var whole := func(_cell: int) -> int: return 1
	forest.set_cull(keep, mixed, key)
	forest.update_view(camera, target, 185.0)
	check(forest.cell_impostor.size() == 1 and forest.last_stats.instances == 2, "straddling crown must stay in its trunk's batch")
	var uploads := forest.uploads
	forest.update_view(camera, target, 185.0)
	check(forest.uploads == uploads, "stationary camera must not stream unchanged cells")
	forest.set_cull(keep, whole, key)
	forest.set_instance_hidden(cell, tree, base, true)
	forest.set_cull(keep, mixed, key)
	var buffer: PackedFloat32Array = forest._impostor_buffer(cell)
	check(buffer.size() == 2 * Canopy.STRIDE and buffer[14] == 0.0, "a cached fog slice may not restore a visible card under a fade")
	check(forest.visible_buffers(cell)[tree][12] == 1.0, "a cached fog slice may not restore the solid tree under a fade")
	var fades := Occluders.new(null, forest)
	forest.add_child(fades)
	var copy := MeshInstance3D.new()
	var shadow := MeshInstance3D.new()
	fades.add_child(copy)
	fades.add_child(shadow)
	fades.faded["oak"] = {"cell": cell, "mesh": tree, "origin": base, "node": copy, "shadow": shadow}
	check(forest.remove_tree_at(neighbour) == 1, "fell just the neighbouring tree")
	fades.clear()
	buffer = forest._impostor_buffer(cell)
	check(buffer.size() == Canopy.STRIDE and buffer[14] == 1.0, "the other card must survive felling and release of its fade")
	check(forest.visible_buffers(cell).has(tree) and forest.visible_buffers(cell)[tree][12] == 0.0, "the remaining trunk must be restored")
	var saved_bias: float = Graphics.forest_lod_bias
	for bias: float in [0.6, 0.8, 1.0]:
		Graphics.forest_lod_bias = bias
		check(is_equal_approx(forest.lod_bias, bias), "an existing canopy must follow the active graphics preset")
		for cls in ["full", "proxy", "far"]:
			for kind: int in [Canopy.KIND_ROCK, Canopy.KIND_SHRUB]:
				check(forest.lod_for(kind, cls, 185, 90) == 2, "%s keeps the far silhouette at bias %.1f" % [cls, bias])
		for zoom: float in [185, 68, 48, 24, 48, 68, 185]:
			forest.update_view(camera, target, zoom)
			check(forest.last_stats.instances == 1, "each zoom must draw the remaining tree exactly once")
	forest.update_view(camera, target, 49.0)
	forest.update_view(camera, target, 47.8)
	check(forest.tree_lod_at(cell) == 2, "minor zoom reversal must not swap the crown twice")
	forest.update_view(camera, target, 44.0)
	check(forest.tree_lod_at(cell) == 1, "a proper approach must promote the crown")
	Graphics.forest_lod_bias = saved_bias
	forest.remove_tree_at(base)
	check(forest.cell_impostor.is_empty() and forest._impostor_buffer(cell).is_empty(), "felling must clear every card including the seam")
	verify_groves(forest, mesh, tree)
	verify_clearing()
	verify_kit()
	await verify_mist(cards)
	verify_approach()
	forest.free()
	camera.free()
	for frame in 3:
		await process_frame
	print("QA_FOREST_CANOPY errors=", errors.size())
	quit(0 if errors.is_empty() else 1)


func verify_groves(source: Node3D, mesh: Mesh, oak: int) -> void:
	var fir: int = source.register_mesh("tree:owner_evergreen:v1", [mesh, mesh, mesh], [12, 12, 12], Canopy.KIND_TREE, 1.0, 1.0)
	var leafy: int = source.register_mesh("tree:owner_leafy:v1", [mesh, mesh, mesh], [12, 12, 12], Canopy.KIND_TREE, 1.0, 1.0)
	var rock: int = source.register_mesh("under:rock:v1", [mesh, mesh, mesh], [12, 12, 12], Canopy.KIND_ROCK, 5.0, 5.7)
	var layer := Groves.new()
	layer.configure(source, [fir, oak, leafy, rock])
	var started := Time.get_ticks_usec()
	layer.generate()
	var elapsed := (Time.get_ticks_usec() - started) / 1000.0
	var out_of_bounds := 0
	var worst_error := 0.0
	var sides := [0, 0, 0, 0]
	var ridge_firs := [0, 0, 0]
	for key in layer.cell_buffers:
		for index in layer.cell_buffers[key]:
			var buffer: PackedFloat32Array = layer.cell_buffers[key][index]
			for i in range(0, buffer.size(), Canopy.STRIDE):
				var x := buffer[i + 3]
				var z := buffer[i + 11]
				var edge := maxf(absf(x), absf(z))
				if edge < Groves.INNER or edge > Canopy.EXTENT or Groves.River.distance(x, z) <= Groves.BANK:
					out_of_bounds += 1
				var sink := 0.19 if layer.meshes[index].kind == Canopy.KIND_ROCK else 0.09
				worst_error = maxf(worst_error, absf(Groves.Horizon.height(x, z) - sink - buffer[i + 7]))
				if layer.meshes[index].kind == Canopy.KIND_TREE and Groves.ridge_weight(Vector2(x, z)) > 0.65:
					check(layer.meshes[index].key == "tree:owner_evergreen:v1" and buffer[i + 5] > 10.1,
						"a high fir must break the low line of oaks on the west ridge")
					ridge_firs[0 if z < -6.0 else (1 if z < 23.0 else 2)] += 1
				if edge > 208.0:
					var side := (0 if x < 0 else 1) if absf(x) > absf(z) else (2 if z < 0 else 3)
					sides[side] += 1
	check(out_of_bounds == 0, "ridge planting must avoid the playable area and the distant river")
	check(worst_error < 0.003, "ridge roots must follow the same triangles as the distant ground")
	check(sides.min() > 0, "all four sides need trees beyond 208 m")
	check(ridge_firs.min() > 0, "keep the three groups of mature firs west of the authored forest")
	check(layer.instance_count() <= 4450, "the ridge must reuse the planted slots")
	check(not layer.visible and layer.nodes.is_empty(), "an unexplored ridge has no visible batches")
	print("QA_FOREST_RIDGE instances=", layer.instance_count(), " cells=", layer.cell_buffers.size(),
		" root_error_m=", worst_error, " outside=", out_of_bounds, " edges=", sides,
		" west_firs=", ridge_firs, " generation_ms=", elapsed)
	layer.free()


func verify_clearing() -> void:
	var body := {"center": Vector2(9, 4), "radius": 2.0, "seed": 0.7, "noise": 0.0, "level": 1.2}
	var low := World._low_decor([[0, 0], [9, 4], [21, 10]], [[Vector2.ZERO, 4.0]], [body])
	check(low.size() == 2 and low.has(Vector2.ZERO) and low.get(Vector2(9, 4)) == 1.2,
		"only scenery in a landmark or marsh keeps a short trunk")


func verify_kit() -> void:
	var world := World.new()
	world.add_child(world._actors)
	world.add_child(world._props)
	world.kit = World.ForestKit.new({}, null)
	world.canopy = Canopy.new()
	world.add_child(world.canopy)
	for key in [["rock", 1], ["quarry_rock", 1], ["quarry_rock", 2]]:
		var entry := world._under_mesh(World.Rules.UNDERSTORY.find(key[0]), key[1])
		var spec: Dictionary = world.canopy.meshes[entry[0]]
		check(spec.lods.size() == 4 and spec.tris[3] < spec.tris[2], "overview mesh for " + spec.key)
		if spec.lods.size() != 4:
			continue
		var source: Mesh = spec.lods[2]
		var far: Mesh = spec.lods[3]
		var old := source.surface_get_arrays(0)
		var proxy := far.surface_get_arrays(0)
		check(far.surface_get_material(0) == source.surface_get_material(0) and old[Mesh.ARRAY_TEX_UV] == proxy[Mesh.ARRAY_TEX_UV],
			"rock projection preserves the atlas of " + spec.key)
		var verts: PackedVector3Array = proxy[Mesh.ARRAY_VERTEX]
		var orig: PackedVector3Array = old[Mesh.ARRAY_VERTEX]
		var ids: PackedInt32Array = proxy[Mesh.ARRAY_INDEX]
		for i in range(0, ids.size(), 3):
			var a := ids[i]
			var b := ids[i + 1]
			var c := ids[i + 2]
			var before := (orig[b] - orig[a]).cross(orig[c] - orig[a])
			var after := (verts[b] - verts[a]).cross(verts[c] - verts[a])
			check(before.dot(after) > 0.0, "rock face collapsed or reversed on " + spec.key)
		print("QA_FOREST_ROCK ", spec.key, " triangles=", spec.tris)
	for kind in ["bramble", "fern", "reed", "grass"]:
		world._under_mesh(World.Rules.UNDERSTORY.find(kind), 1)
	var count := 0
	for reduced in [true, false]:
		world.set_reduced_motion(reduced)
		for material: ShaderMaterial in World.ForestKit.fog_receivers:
			if material.shader == World.UNDER_SURFACE:
				count += 1
				check(material.get_shader_parameter("wind_on") == not reduced, "wind must follow reduced motion")
	check(count > 0, "animated understory must use a live material")
	world.free()


func verify_atlas_trim(metadata: Dictionary) -> void:
	# Read the authored alpha channel before any device-specific compression.
	var atlas := Image.new()
	var bytes := FileAccess.get_file_as_bytes(Cards.SHIPPED_PNG)
	if atlas.load_png_from_buffer(bytes) != OK or atlas.is_empty():
		check(false, "the mist silhouette test needs the original RGBA atlas")
		return
	var side := int(metadata.cellPixels)
	for species in Mist.SPECIES.size():
		var crop: Vector2 = MIST_CROP[species]
		var margin := 0.5 * (1.0 - crop.y) * side
		var first := int(metadata.cells[Mist.SPECIES[species]].first)
		check(first == species * Cards.YAWS, "species order for atlas frame %d" % species)
		for yaw in Cards.YAWS:
			var cell := first + yaw
			var start := Vector2i(cell % int(metadata.grid), cell / int(metadata.grid)) * side
			var view := atlas.get_region(Rect2i(start, Vector2i(side, side)))
			var used := view.get_used_rect()
			check(used.has_area() and used.position.y >= crop.x * side + 12.0
				and used.position.x >= margin + 12.0 and used.end.x <= side - margin - 12.0
				and used.end.y <= side * 0.925 - 12.0,
				"leave a transparent filtering margin around the crown and trunk of view %d" % cell)


func verify_mist(cards: Node) -> void:
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(World.OWNER_PLAN))
	var metadata: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Cards.SHIPPED_JSON))
	verify_atlas_trim(metadata)
	var bits: PackedByteArray = World.ForestFog.default_town_bits()
	var groups: Array = plan.groves
	var seeded := Mist.stands(groups)
	check(seeded == Mist.stands(groups.duplicate(true)), "mist stands depend only on authored grove centres")
	var has_atlas: bool = await cards._load_shipped(metadata.signature, {}, Callable())
	check(has_atlas and Cards._atlas != null, "the mist must reuse the shipped tree atlas")
	# Exercise the runtime material setup. Only this authored atlas has
	# verified margins. Caches and ad-hoc bakes must retain their full UVs.
	var prepared: bool = await cards.bake([], Vector3.ZERO, null)
	check(prepared and cards.available and cards.material != null and cards.quad != null,
		"the shipped atlas must produce a renderable tree card")
	if not cards.available or cards.material == null:
		return
	check(cards.material.get_shader_parameter("trim_cards") == true,
		"the shipped atlas must skip the verified transparent borders")
	var fallback := Cards.new()
	var source: String = Cards.source
	Cards.source = "cache"
	await fallback.bake([], Vector3.ZERO, null)
	Cards.source = source
	check(fallback.material != null and fallback.material.get_shader_parameter("trim_cards") == false,
		"runtime bakes must preserve the original tree coverage")
	fallback.free()
	var layer := Mist.new()
	var ground := func(_x: float, _z: float) -> float: return 0.25
	var ok := layer.configure(cards, groups, ground)
	check(ok, "the player needs sparse crowns in dense fog")
	if not ok:
		layer.free()
		return
	var n := layer.multimesh.instance_count
	check(n <= 240 and n == seeded.size(), "at most 480 fog triangles in one batch")
	check(layer.multimesh.mesh == cards.quad and layer.surface.get_shader_parameter("atlas") == Cards._atlas,
		"no additional texture or geometry asset for mist crowns")
	check(not layer.visible and layer.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "unbound mist must not draw or cast a shadow")
	check(layer.get_child_count() == 0 and layer.get_groups().is_empty(), "no actor, target or collision nodes under the fog")
	var sides := [0, 0, 0, 0]
	var outside := 0
	var seen := 0
	var tall := 0
	var broad := 0
	var frame := Rect2(-92.25, -61.5, 184.5, 123.0)
	var area := 0.0
	var basis := Cards.camera_basis()
	var gpu: PackedFloat32Array = layer.multimesh.buffer
	for i in n:
		var offset := i * Canopy.STRIDE
		var p := Vector2(gpu[offset + 12], gpu[offset + 13])
		var tile := World.ForestFog.cell_of(p.x, p.y)
		if (tile.x >= 0 and World.ForestFog.bit(bits, tile.x, tile.y)) or Mist.River.distance(p.x, p.y) < 4.0:
			outside += 1
		check(p.is_equal_approx(seeded[i][0]), "mist remains rooted at its grove")
		var h := float(seeded[i][3])
		var species := int(seeded[i][1])
		var width := Vector3(gpu[offset], gpu[offset + 4], gpu[offset + 8]).length()
		var span := Vector3(gpu[offset + 1], gpu[offset + 5], gpu[offset + 9]).length()
		var spread := Cards.fir_spread(p) if species == 0 else 1.0
		check(is_equal_approx(width, span * spread), "mist must use the same projected aspect as the shipped views")
		# Conservative raster bound for the fixed orthographic camera on a
		# flat test surface, before transparent texels and fog masks discard.
		var center := Vector3(gpu[offset + 3], gpu[offset + 7], gpu[offset + 11]) - Vector3(-1.0, 0.0, 3.9)
		var mid := Vector2(center.dot(basis.x), center.dot(basis.y))
		var crop: Vector2 = MIST_CROP[species]
		var w := width * crop.y
		var foot := 0.24 * h
		var top := span * (0.5 - crop.x)
		var bounds := Rect2(mid - Vector2(0.5 * w, foot), Vector2(w, top + foot))
		area += frame.intersection(bounds).get_area()
		var delta := Vector3(p.x, 0.85 * h, p.y) - Vector3(-1.0, 0.0, 3.9)
		var screen := Vector2(delta.dot(basis.x), delta.dot(basis.y))
		if frame.has_point(screen):
			sides[(1 if screen.x > 0.0 else 0) + (2 if screen.y > 0.0 else 0)] += 1
			seen += 1
			if species == 0 and h >= 12.0:
				tall += 1
			elif species == 1 and h >= 7.5:
				broad += 1
	check(outside == 0, "no atmospheric stand belongs to the open settlement or river")
	check(sides.min() >= 4 and tall >= 8 and broad >= 8, "all sides need groups of tall firs and spreading crowns")
	check(area < 0.42 * frame.get_area(), "cap potential fog foliage overdraw on the first camera")
	var world := World.new()
	world.set_process(false)
	world.add_child(world._actors)
	world.add_child(world._props)
	world.stage = ProbeStage.new()
	world.add_child(world.stage)
	world.stage.add_child(world.stage.camera)
	world.fog = World.ForestFog.new()
	world.add_child(world.fog)
	world.canopy = Canopy.new()
	world.add_child(world.canopy)
	world.displayed_bits = bits.duplicate()
	world.projection_bits = bits.duplicate()
	world.fog.target_bits = bits.duplicate()
	world.fog.confirm_valley(bits, false)
	world.mist_crowns = layer
	world.canopy.add_child(layer)
	root.add_child(world)
	world.stage.camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	world.stage.camera.size = world.stage.camera_zoom
	world.stage.camera.position = world.stage.camera_target + Cards.CAMERA_OFFSET
	world.stage.camera.look_at(world.stage.camera_target)
	world.on_camera_changed()
	check(layer.visible and world.last_cull.tris_est == 2 * n and world.last_cull.batches == 1,
		"charted town draws one shadowless batch in the surrounding bank")
	check(world.stage.selectable_trees.is_empty() and world._actors.get_child_count() == 0 and world._props.get_child_count() == 0,
		"no resource or objective is exposed")
	check(world.displayed_bits == bits and world.projection_bits == bits and world.fog.target_bits == bits,
		"atmospheric foliage never edits displayed, server or target fog state")
	world.fog._set_valley(true)
	world.on_camera_changed()
	check(not layer.visible and world.last_cull.tris_est == 0 and world.last_cull.batches == 0,
		"fully explored valley must spend no calls, vertices or pixels on mist foliage")
	world.fog._set_valley(false)
	world.on_camera_changed()
	check(layer.visible and layer.multimesh.buffer == gpu and world.last_cull.batches == 1,
		"returning to a partial map must restore the original single batch")
	check(world.displayed_bits == bits and world.projection_bits == bits and world.fog.target_bits == bits,
		"switching the scenic layer must leave every exploration bit intact")
	print("QA_FOREST_MIST instances=", n, " triangles=", 2 * n, " batches=1 visible_roots=", seen,
		" quadrants=", sides, " in_town_or_water=", outside, " tall_firs=", tall, " broad=", broad,
		" quad_area_per_frame=", area / frame.get_area())
	world.free()


func verify_approach() -> void:
	var world := World.new()
	world.add_child(world._actors)
	world.add_child(world._props)
	world._sight_grid[Vector2i(15, 12)] = PackedVector2Array([Vector2(61.0, 50.0)])
	var low := world._approach_height(Vector2(66, 55), World.Rules.OWNER_EVERGREEN, 10.5)
	var far := world._approach_height(Vector2(32, 89), World.Rules.OWNER_EVERGREEN, 10.5)
	check(low < 7.0 and low >= 3.2 and far == 10.5, "only the crown across the approach is shorter")
	world.city_state = {"kingdom": {}}
	world.resource_look["tree"] = [1, 10.5, World.Rules.OWNER_EVERGREEN]
	for level in [1, 2, 3]:
		var tree := {"id": "tree", "level": level}
		check(world._scenic_timber(tree) == (level == 3), "size and selection of harvestable timber are untouched")
	var p := Vector2(-136.0, 18.0)
	world.visual_pos["tree"] = p
	world.resource_look["tree"] = [1, 6.5, World.Rules.OWNER_OAK]
	for level in [1, 2, 3]:
		var tree := {"id": "tree", "level": level, "village": true, "p": [p.x, 0.0, p.y]}
		var look: Array = world._resource_owner_look(tree)
		var changed: bool = level == 3 and not World.MapProfile.legacy
		check(look[0] == World.Rules.OWNER_OAK and (not is_equal_approx(look[1], 6.5)) == changed,
			"only non-fellable western timber may change height on the remapped forest")
		check(look[1] >= 5.2 and look[1] <= 7.8, "keep the authored silhouette within 20 percent")
		tree.village = false
		check(world._resource_owner_look(tree)[1] == 6.5, "no height override for trees shared with the old city")
	world.visual_pos["tree"] = Vector2(-112.0, 18.0)
	var border := {"id": "tree", "level": 3, "village": true, "p": [-112.0, 0.0, 18.0]}
	check(world._resource_owner_look(border)[1] == 6.5, "the entire playable square keeps its original canopy")
	world.free()
