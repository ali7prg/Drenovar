extends "qa_settlement_views.gd"
## Exercises the actual forest, including the server's solid exclusions,
## swaps of the active town, chunk culling and reduced motion.
const Fringe = preload("res://src/forest_rescue/world/forest_verges.gd")
const Canopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const Solids = preload("res://src/field_march/field_rules.gd")
var checked := 0
var failures := 0

func verify(ok: bool, label: String, spot := Vector2.ZERO) -> void:
	checked += 1
	if not ok:
		failures += 1
		if failures <= 12:
			push_error("%s at %s" % [label,spot])

func inspect_lods() -> void:
	verify(Fringe.material in world.fog.receivers, "flowers have no fog receiver")
	verify(Fringe.lods.size() == 3 and Fringe.counts.size() == 3,"expected all LODs")
	var previous := 99999
	for i in Fringe.lods.size():
		var mesh: ArrayMesh = Fringe.lods[i]
		var arrays := mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		verify(mesh.surface_get_material(0) == Fringe.material,"repeated draw material")
		verify(vertices.size() == Fringe.counts[i] * 3 and Fringe.counts[i] < previous,"invalid detail budget")
		previous = Fringe.counts[i]
		for j in range(0,vertices.size(),3):
			var a := vertices[j]
			var b := vertices[j+1]
			var c := vertices[j+2]
			verify(a.is_finite() and b.is_finite() and c.is_finite() and (a-b).cross(c-b).length() > 1.0e-6,"bad meadow triangle")
			verify(normals[j].is_finite() and normals[j].y >= -0.001 and absf(normals[j].length()-1) < 0.02,"invalid petal normal")
			verify(c.y <= 0.66 and Vector2(c.x,c.z).length() <= 0.99,"mesh exceeds cull bounds")
	world.set_reduced_motion(true)
	verify(not Fringe.material.get_shader_parameter("wind_on"),"wind still enabled")
	world.set_reduced_motion(false)
	verify(Fringe.material.get_shader_parameter("wind_on"),"wind did not return")
	# A 4 m hash with only the closest cells misses the far edge of
	# a radius >4 m. This case straddles two cell boundaries.
	var curve := {Vector2i(2,0):PackedVector2Array([Vector2(8.08,0.5)])}
	verify(world._near_trail(curve,Vector2(3.95,0.5),4.2),"wide trail missed the next cell")
	verify(not world._near_trail(curve,Vector2(3.95,0.5),4.1),"trail mask too broad")

# Each chipped ledge shares an existing server rock disc. Look at the real
# MultiMesh buffers after a rebuild, including variants whose original pivot
# is not at their centre. Counting the ledges alone misses an identity basis.
func inspect_outcrops() -> void:
	var lod_id: int = world._under_mesh(world.Rules.UNDERSTORY.find("rock"), 1)[0]
	var extent: Vector2 = Fringe.stone_extent(world.canopy.meshes[lod_id].lods)
	var anchors := {}
	for group in ["understory", "innerUnderstory"]:
		for item in world.layout.get(group, []):
			var p := Vector2(item[0],item[1])
			var radius: float = world._rock_radius(p)
			if radius >= 1.51 and maxf(absf(p.x), absf(p.y)) <= 132.0:
				anchors[p] = radius
	var found := 0
	var outside := 0
	var scale_errors := 0
	var max_ratio := 0.0
	for cell in world.canopy.cell_buffers.values():
		var buf: PackedFloat32Array = cell.get(lod_id, PackedFloat32Array())
		for offset in range(0, buf.size(), Canopy.STRIDE):
			var place := Vector2(buf[offset+3], buf[offset+11])
			if place in anchors:
				continue
			for anchor: Vector2 in anchors:
				var radius: float = anchors[anchor]
				var dist := place.distance_to(anchor)
				var phase := fposmod(anchor.dot(Vector2(0.243, 0.617)), 1.0)
				# Only these two offsets belong to chipped secondary rocks.
				var front := absf(dist - radius * (0.495 - 0.065 * phase)) < 0.0001
				var back := radius > 1.99 and absf(dist - radius * 0.595) < 0.0001
				if not front and not back:
					continue
				var width := Vector2(buf[offset],buf[offset+8]).length() * extent.x
				var rise := absf(buf[offset+5]) * extent.y
				var ratio := (width + dist) / radius
				var high := radius * (0.87 + 0.32 * phase if front else 0.62 + 0.19 * phase)
				if ratio > 1.0:
					outside += 1
				if absf(ratio - 0.985) > 0.0001 or absf(rise - high) > 0.0001:
					scale_errors += 1
				found += 1
				max_ratio = maxf(max_ratio, ratio)
				break
	print("OUTCROPS total=",found," outside=",outside," scale=",scale_errors," max_radius=",max_ratio)
	verify(found == world._slab_count, "missing or duplicated outcrop")
	verify(outside == 0, "outcrop extends beyond the solid")
	verify(scale_errors == 0, "outcrop lost its placement scale")

func inspect_stage(level: int) -> void:
	inspect_outcrops()
	var patches: PackedVector2Array = world._verge_points.duplicate()
	var inner := 0
	var n := 0
	for p in patches:
		verify(world._can_grow(p),"patch in a reserve",p)
		verify(not world._near_trail(world._gate_grid,p,2.55),"gate trail overlap",p)
		verify(not world._on_bent_trail(p,2.5),"bent trail overlap",p)
		verify(not stage.on_street(p,2.1),"street overlap",p)
		verify(not stage.walls.blocks(p.x,p.y),"wall overlap",p)
		if maxf(absf(p.x),absf(p.y)) < 54.0:
			inner += 1
	var idx: int = world._verge_flower
	var foliage: Dictionary = world.canopy.meshes[idx]
	verify(foliage.key == Fringe.MESH and foliage.kind == Canopy.KIND_SHRUB,"wrong canopy category")
	for k in world.canopy.cell_buffers:
		var buf: PackedFloat32Array = world.canopy.cell_buffers[k].get(idx,PackedFloat32Array())
		for j in range(0,buf.size(),Canopy.STRIDE):
			n += 1
			var p := Vector2(buf[j+3],buf[j+11])
			verify(p in patches,"flower missing from placement list",p)
			verify(absf(buf[j+7] - world.height_at(p.x,p.y)) < 0.002,"flower root detached",p)
	verify(inner > 0, "city vegetation incorrectly rejected by whole-region terrain reservation")
	verify(world.build_parts.verge_patches == patches.size() and n > 0 and n <= patches.size(),"invalid flower batch")
	verify(world._slab_count > 0 and world._cluster_count > 0,"outcrop/understory batches absent")
	var snapshot: Dictionary = Solids.forest_data().duplicate(true)
	for point in [Vector3.ZERO,Atlas.BRIDGE_CENTER,Vector3(25,0,-65),Vector3(-5,0,-5)]:
		pose(point,40.0)
	overview(level)
	verify(patches == world._verge_points,"camera moved the ground cover")
	verify(Solids.forest_data() == snapshot,"camera changed field solid data")
	print("VERGES level=",level," all=",patches.size()," flowers=",n," city=",inner," slabs=",world._slab_count," shrubs=",world._cluster_count)

func exercise() -> void:
	inspect_lods()
	var first := PackedVector2Array()
	for i in [1,5,4,0,-1,1]:
		prepare(i)
		overview(i)
		await settle_projection()
		inspect_stage(i)
		if i == 1:
			if first.is_empty():
				first = world._verge_points.duplicate()
			else:
				verify(world._verge_points == first,"cover changed on reload")
	print("QA_SETTLEMENT_VERGES checks=%d failures=%d" % [checked,failures])
	result_code = 1 if failures else 0
