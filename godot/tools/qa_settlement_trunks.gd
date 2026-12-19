extends SceneTree
## Check every canopy LOD with the carved in-game terrain, field discs and a ray grid over the bend.
## Use -- --legacy in a fresh process for map 1035.
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Kit = preload("res://src/forest_rescue/world/forest_kit.gd")
const Masks = preload("res://src/forest_rescue/world/forest_masks.gd")
const Landmarks = preload("res://src/forest_rescue/world/forest_landmarks.gd")
const Water = preload("res://src/forest_rescue/world/forest_water.gd")
const World=preload("res://src/forest_rescue/world/forest_world.gd")
const Field := "res://data/field_march/field_forest.json"
const Layout := "res://data/forest_rescue/world/forest_layout_v2.json"
const Origin := Vector3(136,83,59)
const Cam := Vector3(.556871,.616271,.556871)
const Right := Vector3(.707107,0,-.707107)
const Up := Vector3(-.435769,.787535,-.435769)
const Rays := [[864,496],[859,489],[867,478],[870,512],[889,498],[895,490],[898,496]]
var errors := 0
var checks := 0

func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		if errors < 12: push_error(why)

func ray_hits(mesh: Mesh, pose: Transform3D) -> Vector2i:
	# Deliberately omit every boulder. None may be needed to hide a shard.
	var tm := TriangleMesh.new()
	check(tm.create_from_faces(pose * mesh.get_faces()), "cannot create trunk BVH")
	var hits := Vector2i.ZERO
	for xy in Rays:
		if hits_waterline(tm,xy[0],xy[1]): hits.x += 1
	for y in range(459,529):
		for x in range(842,918):
			if hits_waterline(tm,x,y): hits.y += 1
	return hits

func hits_waterline(tm: TriangleMesh, x: int, y: int) -> bool:
	var from := Origin + (Right*(x+.5-576.) - Up*(y+.5-384.)) * (34./768.)
	var hit := tm.intersect_segment(from,from-Cam*180.)
	return not hit.is_empty() and hit.position.y > Atlas.WATER_LEVEL

# The two equal dry discs share a perpendicular bisector. Split each projected
# triangle there. Each resulting polygon belongs to one convex disc iff its
# vertices and every cut edge end are covered by the union.
func mask_clearance(mesh: Mesh, xf: Transform3D, disks: Array) -> float:
	check(disks.size()==4 and disks[0][2]==disks[1][2],"unexpected field discs")
	var a:=Vector2(disks[0][0],disks[0][1])
	var b:=Vector2(disks[1][0],disks[1][1])
	var r:float=disks[0][2]
	var mid:=(a+b)*.5
	var normal:=(b-a).normalized()
	var clearance:=INF
	var faces:PackedVector3Array=xf*mesh.get_faces()
	for j in range(0,faces.size(),3):
		for k in 3:
			var va:=faces[j+k]
			var vb:=faces[j+(k+1)%3]
			var p:=Vector2(va.x,va.z)
			var q:=Vector2(vb.x,vb.z)
			clearance=minf(clearance,r-minf(p.distance_to(a),p.distance_to(b)))
			var d0:float=(p-mid).dot(normal)
			var d1:float=(q-mid).dot(normal)
			if d0*d1<0.:
				clearance=minf(clearance,r-p.lerp(q,d0/(d0-d1)).distance_to(a))
	return clearance

func _initialize() -> void:
	call_deferred("probe")

func probe() -> void:
	preload("res://src/map_profile.gd").configure("1035" if OS.get_cmdline_user_args().has("--legacy") else "1036")
	var a = Atlas.load_default()
	var t = Terrain.new(a)
	var m = Masks.MaskSet.new(8.0)
	for mask in a.static_masks():
		m.add(mask)
	var lm = Landmarks.new()
	lm.plan(a,m,func(x:float,z:float)->float:return Terrain.base_height(x,z))
	t.extra_pads = lm.pads()
	t.quarry_center = lm.quarry_center()
	t.water_bodies = Water.bodies(a)
	var data = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var nodes := []
	var tiles := []
	for path in data.cityGround:
		var tile = load(path).instantiate()
		for part in tile.find_children("*","MeshInstance3D",true,false):
			tiles.append(part)
		nodes.append(tile)
	print("river carved=",preload("res://src/river/river_ground.gd").carve(tiles))
	tiles=tiles.map(func(node):return node.mesh.surface_get_arrays(0))
	for node in nodes:node.free()
	t.read_tiles(tiles)
	t.bake()
	var w = World.new()
	w.add_child(w._actors)
	w.add_child(w._props)
	w.terrain=t
	w.kit=Kit.new(data,null)
	w.canopy=World.ForestCanopy.new()
	w.add_child(w.canopy)
	var legacy:bool=preload("res://src/map_profile.gd").legacy
	var entries:=0
	var anchored:=0
	var lod_count:=0
	var unchanged:=0
	var unchanged_verts:=0
	var shortened:=[]
	var worst_gap:=-INF
	var lowest_top:=INF
	var clearance:=INF
	var ground_min:=INF
	var mask_bytes:=FileAccess.get_file_as_bytes(Field)
	var layout_bytes:=FileAccess.get_file_as_bytes(Layout)
	var field=JSON.parse_string(mask_bytes.get_string_from_utf8())
	var layout=JSON.parse_string(layout_bytes.get_string_from_utf8())
	for row in layout.understory+layout.innerUnderstory:
		if int(row[2])!=4:continue
		var xz:=Vector2(row[0],row[1])
		var at:=Vector3(xz.x,w.height_at(xz.x,xz.y),xz.y)
		var b:=Basis(Vector3.UP,deg_to_rad(float(row[4]))).scaled(Vector3.ONE*float(row[5]))
		var index:int=w._under_mesh(4,int(row[3]))[0]
		var spec:Dictionary=w.canopy.meshes[index]
		var disks:=[]
		for disk in field.trunks:
			if absf(disk[3]-row[0])<.001 and absf(disk[4]-row[1])<.001:disks.append(disk.slice(0,3))
		if disks.size()==4:anchored+=1
		var pose:=Transform3D(b,at)
		# Exact previous two-support pose. Dry logs must retain all 12 floats.
		var old:=pose
		var span:=.8*float(spec.radius)
		var dv:=b.x*span
		var left:float=w.height_at(at.x-dv.x,at.z-dv.z)
		var right:float=w.height_at(at.x+dv.x,at.z+dv.z)
		old.basis.x.y=(right-left)/(2.*span)
		old.origin.y=minf(at.y,(left+right)*.5)-.13*b.y.length()
		var expected:bool=not legacy and xz==Vector2(77.34,-23.50)
		check(expected==((left<Atlas.WATER_LEVEL)!=(right<Atlas.WATER_LEVEL)),"unexpected flooded log "+str(xz))
		w.canopy.clear_instances()
		w._add_fallen_trunk(index,pose)
		check(w.canopy.cell_buffers.size()==1,"log split across batches")
		var cell:int=w.canopy.cell_buffers.keys()[0]
		check(cell==World.ForestCanopy.cell_of(xz.x,xz.y),"culling cell changed")
		var vbuf:PackedFloat32Array=w.canopy.cell_buffers[cell][index]
		check(vbuf.size()==16 and w.canopy.cell_buffers[cell].size()==1,"log draw count")
		var xf:=Transform3D(
			Vector3(vbuf[0],vbuf[4],vbuf[8]),Vector3(vbuf[1],vbuf[5],vbuf[9]),
			Vector3(vbuf[2],vbuf[6],vbuf[10]),Vector3(vbuf[3],vbuf[7],vbuf[11]))
		entries+=1
		if xf==old:unchanged+=1
		else:shortened.append(xz)
		check(expected==(xf!=old),"unwanted pose change "+str(xz))
		check(xf.basis.determinant()>0.0,"degenerate pose")
		if xz==Vector2(77.34,-23.50):
			print("profile=",1035 if legacy else 1036," input=",at," left=",left," right=",right," old=",old," new=",xf)
		var lo:Vector3=w.canopy.cell_low[cell]
		var hi:Vector3=w.canopy.cell_high[cell]
		var cull_box:=AABB(lo,hi-lo).grow(.0001)
		for li in spec.lods.size():
			var mesh:Mesh=spec.lods[li]
			var ends:=Vector2(INF,INF)
			var top:=Vector3(-INF,-INF,-INF)
			lod_count+=1
			for surface in mesh.get_surface_count():
				var arrays:=mesh.surface_get_arrays(surface)
				var used:={}
				if arrays[Mesh.ARRAY_INDEX]==null:
					for i in arrays[Mesh.ARRAY_VERTEX].size():used[i]=true
				else:
					for i in arrays[Mesh.ARRAY_INDEX]:used[i]=true
				for i in used:
					var local:Vector3=arrays[Mesh.ARRAY_VERTEX][i]
					var point:Vector3=xf*local
					check(cull_box.has_point(point),"outside cull bounds")
					var h:float=t.ground_height(point.x,point.z)
					if not expected:
						check(point==old*local,"dry vertex moved")
						unchanged_verts+=1
					else:
						ground_min=minf(ground_min,h)
						check(h>Atlas.WATER_LEVEL,"vertex projects over river")
					var gap:=point.y-h
					if absf(local.x)>.62*spec.radius:
						var side:=int(local.x>0)
						ends[side]=minf(ends[side],gap)
						top[side]=maxf(top[side],gap)
					elif absf(local.x)<.32*float(spec.radius):top.z=maxf(top.z,gap)
			worst_gap=maxf(worst_gap,maxf(ends.x,ends.y))
			lowest_top=minf(lowest_top,minf(top.x,minf(top.y,top.z)))
			check(maxf(ends.x,ends.y)<0.0,"unsupported end at "+str(xz))
			check(minf(top.x,minf(top.y,top.z))>.2,"buried end/centre at "+str(xz))
			if expected:
				var margin:=mask_clearance(mesh,xf,disks)
				clearance=minf(clearance,margin)
				check(margin>0.,"outside dry field discs")
				var oldhits:=ray_hits(mesh,old)
				var newhits:=ray_hits(mesh,xf)
				check(oldhits.x==7 and oldhits.y>0,"missing original splinters")
				check(newhits==Vector2i.ZERO,"visible fragments in water")
				print("LOD=",li," ends=",ends," exposed=",top," minimum disc margin=",margin," ray hits [7 probes, 5320 pixels] ",oldhits," -> ",newhits)
	check(entries==42 and anchored==38 and lod_count==126,"trunk layout changed")
	check(unchanged==(42 if legacy else 41),"wrong dry pose count")
	check(FileAccess.get_file_as_bytes(Field)==mask_bytes and FileAccess.get_file_as_bytes(Layout)==layout_bytes,"masks changed")
	print("Count=",entries," same transforms=",unchanged," exact same vertices=",unchanged_verts," shortened=",shortened," field anchors=",anchored," variants=",lod_count)
	print("Maximum endpoint gap=",worst_gap," lowest exposed crest=",lowest_top," dry mask margin=",clearance," lowest shore under vertices=",ground_min)
	print("QA_SETTLEMENT_TRUNKS checks=",checks," errors=",errors)
	lm.free()
	w.free()
	if root.has_node("Sound"):root.get_node("Sound").finish_loading()
	for i in 10:await process_frame
	quit(int(errors>0))
