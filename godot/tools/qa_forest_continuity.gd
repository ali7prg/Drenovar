extends "qa_settlement_views.gd"
## Hold the plot IDs, other building tiers, view, felling history and
## explored cells constant. Inspect all forest instances before fog/LOD
## culling, including trees outside the current camera.
const Canopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
var checks := 0
var failures := 0
var per_tier := false
var source_ids := {}

func verify(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures <= 12:
			push_error(message)

func fixture(level: int) -> Dictionary:
	return city_fixture(level,not per_tier)

func snapshot() -> Dictionary:
	var trees := {}
	for cell in world.canopy.cell_buffers.values():
		for kind in cell:
			var spec: Dictionary = world.canopy.meshes[kind]
			if spec.kind != Canopy.KIND_TREE:
				continue
			var buf: PackedFloat32Array = cell[kind]
			for j in range(0,buf.size(),Canopy.STRIDE):
				var xz := Vector2(buf[j+3],buf[j+11])
				verify(not trees.has(xz),"overlapping trunks %s" % xz)
				trees[xz] = [spec.key,buf.slice(j,j+Canopy.STRIDE)]
	var resources := {}
	for item in stage.selectable_trees:
		var xz := Vector2(item.p[0],item.p[2])
		if world._built_felled.has(item.id):
			verify(not trees.has(xz),"felled tree restored at %s" % xz)
		else:
			verify(trees.has(xz),"missing standing tree %s" % item.id)
			resources[item.id] = [xz,item.owner_look]
	var markers := []
	for m in world.landmarks.placements:
		markers.append([m.id,m.position,m.yaw])
	var water := [world.atlas.bridge_deck_rect(),world.water.falls_top,Water.FALLS_FOOT]
	for row in range(-150,112):
		var x: float = preload("res://src/river/river_shape.gd").center(row)
		for dx in [-9.,0.,9.]:
			water.append(world.terrain.ground_height(x+dx,row))
	return {"trees":trees,"resources":resources,"markers":markers,"water":water,
		"felled":world._built_felled.duplicate(),"bits":world.displayed_bits.duplicate()}

func compare(before: Dictionary, now: Dictionary, level: int) -> Dictionary:
	var lost := []
	var added := []
	var changed := []
	for pos in before.trees:
		if not now.trees.has(pos):
			lost.append(pos)
		elif now.trees[pos] != before.trees[pos]:
			changed.append(pos)
	for pos in now.trees:
		if not before.trees.has(pos):
			added.append(pos)
	for id in now.resources:
		if before.resources.has(id):
			verify(before.resources[id] == now.resources[id],"resource moved or changed appearance %s" % id)
	verify(before.markers == now.markers,"landmark moved")
	verify(before.water == now.water,"river, falls or deck moved")
	verify(before.felled == now.felled,"felling history changed")
	if not per_tier:
		verify(before.bits == now.bits,"an upgrade changed explored cells")
	var ctx := Yard.context(game.state.city,game.data)
	var outside := 0
	var remapped := 0
	var bent := 0
	for p in lost + added:
		if not Yard.in_yard(ctx.city,ctx.plan,ctx.level,p):
			var tree: Dictionary = source_ids.get(p,{})
			if not tree.is_empty() and Yard.in_yard_drawn(tree,ctx):
				remapped += 1
				continue
			if world._on_bent_trail(p) or world._decor_blocked_by_wall(p):
				bent += 1
				continue
			print("UNEXPECTED ",p," ",tree.get("id","-"))
			outside += 1
	verify(outside == 0 and added.is_empty(),"unexplained tree changes")
	verify(lost.is_empty() == (level != Yard.FROM_HALL),"unexpected change of meadow band")
	verify(changed.is_empty(),"standing tree changed transform or species")
	var delta := {"tier":level,"trees":now.trees.size(),"harvest_records":now.felled.size(),
		"resource_trees":now.resources.size(),"landmarks":now.markers.size(),
		"explored":Fog.count_bits(now.bits),"removed":lost.size(),"added":added.size(),
		"modified":changed.size(),"remapped":remapped,"trail":bent,"unexplained":outside,"unchanged":now.trees.size()-added.size()-changed.size()}
	print("CONTINUITY ",delta)
	return delta.merged({"removed_at":lost,"added_at":added,"changed_at":changed})

func verify_noise() -> void:
	# On the first visit the trails and falls are installed before the
	# clouds. They must use the same field as a hot return to town.
	var field := Fog.detail_texture()
	verify(field != null and field.get_size() == Vector2(256, 256), "forest surface noise")
	verify(world.paths.material_override.get_shader_parameter("noise_tex") == field, "trail field")
	verify(world.fog.materials[0].get_shader_parameter("noise_tex") == field, "fog field")
	for name in ["Water_pond", "Waterfall0", "WaterfallOutlet"]:
		var surface := world.water.get_node_or_null(name) as MeshInstance3D
		verify(surface != null and surface.material_override.get_shader_parameter("noise_tex") == field,
			"water field " + name)

func exercise() -> void:
	root.disable_3d = true
	RenderingServer.render_loop_enabled = false
	for tree in game.data.woods:
		source_ids[Yard.drawn_spot(tree)] = tree
	for all_buildings in [false,true]:
		per_tier = all_buildings
		var previous := {}
		var rows := []
		for level in range(1,6):
			prepare(level)
			overview(5)
			await frames(24)
			await settle_projection()
			await settle_models()
			verify_noise()
			var now := snapshot()
			verify(now.trees.size()>500 and now.markers.size()>12,"incomplete projection")
			verify(stage.walls.hall_level == level,"wrong hall tier")
			if not all_buildings:
				verify(now.bits == Fog.default_town_bits(),"unexpected visibility in hall-only projection")
			rows.append(compare(now if previous.is_empty() else previous,now,level))
			previous = now
		save_json("all_tiers" if all_buildings else "hall_only",rows)
	print("QA_FOREST_CONTINUITY checks=%d failures=%d" % [checks,failures])
	result_code = 1 if failures else 0
