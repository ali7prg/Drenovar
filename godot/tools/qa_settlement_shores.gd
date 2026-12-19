extends SceneTree
## Headless regression checks for the third river pass.
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Pools = preload("res://src/forest_rescue/world/forest_water.gd")
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Water = preload("res://src/river/river_water.gd")
const Profile = preload("res://src/map_profile.gd")
const Shape = preload("res://src/river/river_shape.gd")
const Banks = preload("res://src/river/river_banks.gd")
const Bridge = preload("res://src/river/river_bridge.gd")
class Parent extends Node3D:
	var stage: Node3D
	var fog: Node3D
	# A permissive broad phase deliberately exposes whole reaches.
	# The fog grid must still remove individual hidden cliffs.
	func area_displayed(_x: float, _z: float, _radius: float) -> bool:
		return true

var failed := 0
var checks := 0
var local_shapes := []
func _initialize():
	call_deferred("run")


func test(ok: bool, label: String):
	print("OK " if ok else "FAIL ", label)
	checks += 1
	if not ok:
		failed += 1


func test_granite():
	var materials := {}
	var largest_radius := 0.0
	var min_area := INF
	var min_dot := INF
	var faces := 0
	for v in 3:
		var mesh := Banks.granite_mesh(v)
		materials[mesh.surface_get_material(0)] = true
		var arrays := mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var hull := PackedVector2Array()
		for pt in vertices:
			var xz := Vector2(pt.x,pt.z)
			largest_radius = maxf(largest_radius,xz.length())
			hull.append(xz)
		local_shapes.append(Geometry2D.convex_hull(hull))
		for j in range(0,indices.size(),3):
			var i := indices[j]
			var a := vertices[indices[j+1]]-vertices[i]
			var b := vertices[indices[j+2]]-vertices[i]
			var n := b.cross(a)
			min_area = minf(min_area,n.length()*0.5)
			min_dot = minf(min_dot,n.normalized().dot(normals[i]))
			faces += 1
	test(local_shapes.size()==3 and materials.size()==1 and faces<=300,"granite variants=3 shared_materials=%d triangles=%d"%( [materials.size(), faces] ))
	test(largest_radius<=1.16,"support bound=1.16 radius_max=%.4f"%largest_radius)
	test(min_area>0.00001 and min_dot>0,"granite faces minimum area=%.6f normal_dot=%.4f"%[min_area,min_dot])


func test_bridge():
	var oak := ShaderMaterial.new()
	oak.resource_name = "lf_proc_bridge_oak"
	var s := Shader.new()
	s.code = "shader_type spatial; uniform float ao_floor; uniform float albedo_gain; uniform float albedo_sat; uniform vec4 albedo_color : source_color;"
	oak.shader = s
	var node := Bridge.build(Atlas.BRIDGE_CENTER,oak)
	var m := node.mesh.surface_get_material(0) as ShaderMaterial
	var gain: float = m.get_shader_parameter("albedo_gain")
	var sat: float = m.get_shader_parameter("albedo_sat")
	test(m==oak and gain>1.0 and sat<1.0,"oak shared receiver, gain=%.2f saturation=%.2f"%[gain,sat])
	node.free()


func test_fog(pool: Node3D, world: Parent, bits: PackedByteArray, is_open: bool, label: String):
	# Use ForestFog's own distance transform, interpolation and open-valley range.
	var fog := world.fog
	fog.sdf_grid = Fog.signed_distance(bits)
	fog._set_valley(is_open)
	var tick := Time.get_ticks_usec()
	pool.update_view(world.area_displayed)
	var refresh := Time.get_ticks_usec()-tick
	var total := 0
	var visible := 0
	var mismatch := 0
	var hidden_batches := 0
	var batches := 0
	for item in pool.items:
		if item.has("rock_face") and item.node.visible != (fog.sdf_at(item.center.x,item.center.y) >= item.radius):
			mismatch += 1
		if not item.has("stones"):
			continue
		batches += 1
		var expected := 0
		for stone: Transform3D in item.stones:
			var p := stone.origin
			if fog.sdf_at(p.x,p.z)>=0.0:
				expected += 1
		var n: int = item.node.multimesh.visible_instance_count
		total += item.stones.size()
		visible += n
		if n!=expected or item.node.visible!=(n>0):
			mismatch += 1
		if n==0:
			hidden_batches += 1
	tick = Time.get_ticks_usec()
	for i in 50:
		pool.update_view(world.area_displayed)
	var pan := (Time.get_ticks_usec()-tick)/50.0
	var ok := mismatch==0 and batches==10
	if label=="closed":
		ok = ok and visible==0
	elif label=="valley":
		ok = ok and visible==total
	else:
		ok = ok and visible>0 and visible<total
	test(ok and is_same(pool._bank_grid,fog.sdf_grid),"fog=%s visible=%d/%d hidden_batches=%d/%d mismatches=%d refresh_us=%d repeat_us=%.1f"%[label,visible,total,hidden_batches,batches,mismatch,refresh,pan])


func test_cut(pool: Node3D, t: RefCounted, atlas: RefCounted):
	var face := pool.get_node_or_null("GraniteAboveLanding") as MeshInstance3D
	if Profile.legacy:
		test(face==null, "ferry face absent on original narrow channel")
		return
	test(face!=null,"granite face over the widened floodplain")
	if face==null:
		return
	var arrays := face.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var wet_clear := INF
	var walkway := INF
	var server := INF
	var jetty := INF
	var dry := INF
	var intrusion := -INF
	var max_low_slope := -INF
	var up := INF
	for i in vertices.size():
		var p := vertices[i]
		var floor_y := float(t.ground_height(p.x,p.z))
		var rise := float(t.ground_height(p.x,p.z-0.34))-float(t.ground_height(p.x,p.z+0.34))
		walkway = minf(walkway,atlas.nearest_route(p.x,p.z).get("distance",INF))
		server = minf(server,atlas._nearest_in(atlas._server_grid,p.x,p.z,false,true).get("distance",INF))
		jetty = minf(jetty,absf(p.z-Banks.LANDING_Z)-Banks.STAGE_WIDTH*0.5)
		dry = minf(dry,floor_y-Shape.WATER_LEVEL)
		wet_clear = minf(wet_clear,p.y-Shape.WATER_LEVEL)
		intrusion = maxf(intrusion,p.y-floor_y)
		if rise<0.45:
			max_low_slope = maxf(max_low_slope,p.y-floor_y)
		up = minf(up,normals[i].y)
	test(wet_clear>0 and dry>0 and jetty>0.7,"dry face water gap=%.3f m ground=%.3f m jetty margin=%.3f m"%[wet_clear,dry,jetty])
	test(walkway>1.8 and server>1.8,"face routes visual=%.3f m server=%.3f m"%[walkway,server])
	test(max_low_slope<0.01 and intrusion<0.85 and up>0.0,"face max relief=%.3f m gentle ground delta=%.3f min normal.y=%.3f"%[intrusion,max_low_slope,up])


func test_channel(pool: Node3D):
	# Conservative XZ projections of whole boulders, including submerged bases.
	# Treat each convex hull as an opaque obstacle and scan every 25 cm.
	var spans := {}
	var upper := 0
	var wall := 0
	var outlet := 0
	var low := 0
	var deep := 0
	for item in pool.items:
		if not item.has("stones") or item.node.name=="BankGranite20":
			continue
		var mesh: Mesh = item.node.multimesh.mesh
		var shape: PackedVector2Array = local_shapes[0 if mesh==Banks.granite_mesh(0) else (1 if mesh==Banks.granite_mesh(1) else 2)]
		for xf: Transform3D in item.stones:
			var p := xf.origin
			if p.z < -68: upper+=1
			if p.z > -48 and p.z < 14 and p.x < Shape.center(p.z): wall+=1
			if p.z > -65 and p.z < -58 and p.x > 15 and p.x < 27: outlet+=1
			if p.z > 23 and p.z < 48: low+=1
			var transformed := PackedVector2Array()
			var min_z := INF
			var max_z := -INF
			for v in shape:
				var q := xf * Vector3(v.x,0,v.y)
				transformed.append(Vector2(q.x,q.z))
				min_z = minf(min_z,q.z)
				max_z = maxf(max_z,q.z)
			for j in range(ceili(min_z*4),floori(max_z*4)+1):
				var z := j*0.25
				var left := INF
				var right := -INF
				for k in transformed.size()-1:
					var a := transformed[k]
					var b := transformed[k+1]
					if (a.y<z)==(b.y<z):
						continue
					var x := lerpf(a.x,b.x,(z-a.y)/(b.y-a.y))
					left = minf(left,x)
					right = maxf(right,x)
				if left<=right:
					if not spans.has(j):
						spans[j]=[]
					spans[j].append(Vector2(left,right))
	var narrow := INF
	var row := -1000.0
	var max_intrusion := 0.0
	var samples := 0
	for j in range(-585,389):
		var z := j*0.25
		var a := Shape.wet_edge_fine(z,-1.0)
		var b := Shape.wet_edge_fine(z,1.0)
		var x := a
		var clear := 0.0
		var pieces: Array = spans.get(j,[])
		pieces.sort()
		for interval: Vector2 in pieces:
			if interval.x>b or interval.y<a:
				continue
			clear = maxf(clear,interval.x-x)
			x = maxf(x,interval.y)
		clear = maxf(clear,b-x)
		if clear<narrow:
			narrow = clear
			row = z
		if z > -48.0 and z < 10.0:
			max_intrusion = maxf(max_intrusion,b-a-clear)
			if b-a-clear>3.0:
				deep += 1
		samples+=1
	test(narrow>1.4,"open river XZ widest free interval, minimum=%.2f m at z=%.2f rows=%d"%[narrow,row,samples])
	test(upper>60 and wall>15 and outlet>=6 and low>12,"distribution upper=%d wall=%d cascade=%d lake=%d"%[upper,wall,outlet,low])
	test(deep>3,"narrows beside town, rows with >3m rock projection=%d max=%.2f"%[deep,max_intrusion])


func run():
	test_granite()
	test_bridge()
	for profile in ["1036","1035"]:
		print("PROFILE ",profile)
		Profile.configure(profile)
		var atlas = Atlas.load_default()
		var t := Terrain.new(atlas)
		t.water_bodies = Pools.bodies(atlas)
		t.bake()
		var stage := Node3D.new()
		root.add_child(stage)
		var world := Parent.new()
		world.stage = stage
		stage.add_child(world)
		var river := Water.build(stage)
		var pool := Pools.new()
		world.add_child(pool)
		var noise := Water.noise_texture()
		var tick := Time.get_ticks_usec()
		pool.build(atlas,t.ground_height,noise)
		print("pool_ms=", (Time.get_ticks_usec()-tick)/1000.0)
		test_channel(pool)
		test_cut(pool,t,atlas)
		var fog := Fog.new()
		world.fog = fog
		var closed := PackedByteArray()
		closed.resize(Fog.BYTES)
		test_fog(pool,world,closed,false,"closed")
		test_fog(pool,world,Fog.default_town_bits(),false,"town")
		var part := Fog.default_town_bits()
		for j in range(6,12):
			for i in range(23,37):
				Fog.set_bit(part,i,j)
		test_fog(pool,world,part,false,"upper")
		var valley := closed.duplicate()
		valley.fill(255)
		test_fog(pool,world,valley,true,"valley")
		test_fog(pool,world,Fog.default_town_bits(),false,"return")
		world.fog = null
		fog.free()
		stage.free()
	print("WATER3_QA checks=",checks," failed=",failed)
	quit(1 if failed else 0)
