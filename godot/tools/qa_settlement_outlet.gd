extends SceneTree
## Waterfall outlet regression. Reads the imported ground tile indices, river
## earthworks, terrain and actual bank rocks, using the normal city camera.
## godot --headless --path godot/project --script ../tools/qa_settlement_outlet.gd
## Optical test with Vulkan on the same project, using the given game shaders
## --fixed-fps 8 --resolution 320x320 --script ../tools/qa_settlement_outlet.gd -- --visual --profiles=1036
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Terrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const Pools = preload("res://src/forest_rescue/world/forest_water.gd")
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Profile = preload("res://src/map_profile.gd")
const Ground = preload("res://src/river/river_ground.gd")
const Water = preload("res://src/river/river_water.gd")
const RiverLevel = preload("res://src/river/river_shape.gd")
const Banks = preload("res://src/river/river_banks.gd")
const CAM := Vector3(.556871,.616271,.556871)
const RIGHT := Vector3(.707107,0,-.707107)
const UP := Vector3(-.435769,.787535,-.435769)
const COLS := 13
const ROWS := 17
const HEIGHT := 1024.
const TARGET := Vector3(23,4,-64.3)

class World extends Node3D:
	var stage: Node3D

# Minimal stage interface used by the ordinary bank installer.
class BankStage extends Node3D:
	var walls: Node
	var data := {"cityDetails":{"mossy_rocks":"res://assets/city-details/mossy_rocks.glb"}}
	var scenery_material: Material
	var props := []
	func surfaces(): return {}
	func batch(_a, _b, _c, _d, _e): pass
	func batch_model(_a, _b, transforms, _d, _e): props = transforms

var failed := 0
var checks := 0
var options := {}
var rocks := []
var terrain:RefCounted
var atlas:RefCounted
var source
var world:World
var pool:Node3D
var stage:Node3D
var rock_scene:Node3D
var river:MeshInstance3D
var rock_mesh:Mesh
var tiles := []

func _initialize():
	for a in OS.get_cmdline_user_args():
		var parts:=a.trim_prefix("--").split("=",true,1)
		options[parts[0]]=parts[1] if parts.size()==2 else true
	call_deferred("run")


func test(ok:bool, note:String):
	print("OK " if ok else ("PASS12 " if options.has("before") else "FAIL "),note)
	checks+=1
	if not ok and not options.has("before"): failed+=1


func build(version:String):
	Profile.configure(version)
	print("PROFILE ",version)
	atlas=Atlas.load_default()
	terrain=Terrain.new(atlas)
	terrain.water_bodies=source.bodies(atlas)
	var tilelist := []
	for i in 8:
		for j in 8:
			var tile=load("res://assets/city-ground/%d-%d.glb"%[i*31,j*31]).instantiate()
			tiles.append(tile)
			tilelist.append_array(tile.find_children("*","MeshInstance3D",true,false))
	Ground.carve(tilelist)
	terrain.read_tiles(tilelist.map(func(it):return it.mesh))
	terrain.bake()
	stage=Node3D.new()
	root.add_child(stage)
	world=World.new()
	stage.add_child(world)
	world.stage=stage
	pool=source.new()
	world.add_child(pool)
	river=Water.build(stage)
	var noise:=ImageTexture.create_from_image(Fog.make_noise_image(256)) if options.has("visual") else Water.noise_texture()
	pool.build(atlas,terrain.ground_height,noise)
	if options.has("before"):pool.get_node("Water_pond").material_override.shader=load(options.before+"shader")
	pool.update_view(func(_x,_z,_r):return true)
	if pool.has_node("WaterfallLedge"):add_rock(pool.get_node("WaterfallLedge").mesh,Transform3D.IDENTITY)
	rock_scene=load("res://assets/forest_rescue/forest/lf_env_moss_rock.glb").instantiate()
	rock_mesh=rock_scene.find_child("lf_env_moss_rock_v1_LOD0",true,false).mesh
	for q in source.outcrop_rocks():
		var origin:=Vector3(q[0],terrain.height_at(q[0],q[1])-.2,q[1])
		var xf:=Transform3D(Basis(Vector3.UP,q[2]).scaled(q[3]),origin)
		add_rock(rock_mesh,xf)
	for item in pool.items:
		if not item.has("stones"):
			continue
		for xf:Transform3D in item.stones:
			if Vector2(xf.origin.x,xf.origin.z).distance_to(Vector2(20.,-62.))<10.0:
				add_rock(item.node.multimesh.mesh,xf)


func add_rock(m:Mesh,xf:Transform3D):
	var faces:=xf*m.get_faces()
	var bounds:=xf*m.get_aabb()
	rocks.append({"faces":faces,"bounds":bounds,"mesh":m,"xf":xf})


func project(p:Vector3)->Vector2:
	return Vector2(p.dot(RIGHT),-p.dot(UP))


func occlusion(p:Vector3)->String:
	for j in range(1,44):
		var q:=p+CAM*(j*.34)
		if q.y<terrain.ground_height(q.x,q.z):
			return "terrain"
	for rock in rocks:
		var b:AABB=rock.bounds
		if b.intersects_ray(p,CAM)==null:continue
		var f:PackedVector3Array=rock.faces
		for j in range(0,f.size(),3):
			if Geometry3D.ray_intersects_triangle(p,CAM,f[j],f[j+1],f[j+2])!=null:
				return "rock%s"%str(rock.xf.origin)
	return ""


func check_outlet():
	var mesh:Mesh=pool.get_node("WaterfallOutlet").mesh
	var arrays:=mesh.surface_get_arrays(0)
	var v:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	var uv:PackedVector2Array=arrays[Mesh.ARRAY_TEX_UV]
	var ix:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
	var pond:Dictionary=terrain.water_bodies[1]
	var wet0:=0
	var wet1:=0
	var blocked:=0
	var hidden:=0
	var buried:=0
	var width:=INF
	var open_width:=INF
	var low:=INF
	var low_core:=INF
	var guard:=INF
	var guard_server:=INF
	var reverse:=0
	var signs:=[0,0]
	var minimum_width_at:=0
	for k in range(0,ix.size(),3):
		var p:=v[ix[k]]
		var edge1:=v[ix[k+1]]-p
		var edge2:=v[ix[k+2]]-p
		var det:=project(edge1).cross(project(edge2))
		signs[int(det<0)]+=1
		for a in 5:
			for b in 5-a:
				var q:=p+edge1*float(a)*.25+edge2*float(b)*.25
				var margin:float=q.y-terrain.ground_height(q.x,q.z)
				low=minf(low,margin)
				if margin<0:
					if options.has("verbose") and buried<8:
						print("buried q=",q," margin=",margin," uv=",uv[ix[k]]," offset +x/+z=",terrain.ground_height(q.x+.1,q.z)-q.y,"/",terrain.ground_height(q.x,q.z+.1)-q.y)
					buried+=1
	for j in ROWS:
		var w:=project(v[j*COLS+COLS-1]-v[j*COLS])
		var flow:=project(v[mini(j+1,ROWS-1)*COLS+6]-v[maxi(j-1,0)*COLS+6]).normalized()
		var orth:=absf(w.cross(flow))
		var ok:=0
		var detail:=""
		for i in COLS:
			var h:=j*COLS+i
			var p:=v[h]
			var g:float=terrain.ground_height(p.x,p.z)
			var cause:=occlusion(p)
			if cause!="":hidden+=1
			if i>=1 and i<=11:
				low_core=minf(low_core,p.y-g)
				if cause=="":ok+=1
				if i>=4 and i<=8 and j>0 and j<16 and cause!="":
					blocked+=1
					detail+=str(i)+cause
			if j==0 and g<pond.level and Terrain.shore_distance(pond,p.x,p.z)<=0:wet0+=1
			if j==16 and g<atlas.WATER_LEVEL:wet1+=1
			if j>4 and p.y>=v[h-COLS].y:reverse+=1
			guard=minf(guard,atlas.nearest_route(p.x,p.z).get("distance",INF))
			guard_server=minf(guard_server,atlas._nearest_in(atlas._server_grid,p.x,p.z,false,true).get("distance",INF))
		if j>0 and j<16:
			width=minf(width,orth)
			if orth*ok/12.<open_width:
				open_width=orth*ok/12.
				minimum_width_at=j
		if options.has("verbose"):
			var middle:=v[j*COLS+6]
			print("%2d  %s  width=%.2f  visible=%d/11  clearance=%.3f  %s"%[j,middle,orth,ok,middle.y-terrain.ground_height(middle.x,middle.z),detail])
	print("camera occluded vertices=",hidden," of ",v.size()," blocked core=",blocked," screen signs=",signs)
	print("ground penetrations=",buried," of ",ix.size()/3*15," min clearance=",low," core=",low_core)
	test(v.size()==221 and mesh.get_surface_count()==1 and ix.size()==1152,"outlet topology 221 vertices, 384 triangles, one surface")
	test(blocked==0 and mini(signs[0],signs[1])==0,"camera core visible, no screen folds")
	test(open_width>1.35,"min projected open width %.3f m (%.1f px at 34 m, %.1f px at 185 m), row %d"%[open_width,open_width*HEIGHT/34.,open_width*HEIGHT/185.,minimum_width_at])
	test(buried==0 and low>0.0,"all 5760 surface samples above terrain, minimum %.4f m"%low)
	test(wet0==13 and wet1==13,"submerged terrain at start=%d/13 and foot=%d/13"%[wet0,wet1])
	test(reverse==0 and absf(v[6].y-pond.level)<.04 and absf(v[214].y-atlas.WATER_LEVEL)<.10,
		"drop %.4f m, head delta=%.3f m, foot delta=%.3f m"%[v[6].y-v[214].y,v[6].y-pond.level,v[214].y-atlas.WATER_LEVEL])
	test(guard>2.5 and guard_server>2.5,"visual route clearance %.3f m, server %.3f m"%[guard,guard_server])
	var crest := roundi((ROWS - 1) * Pools.OUTLET_ROLL) * COLS + COLS / 2
	var step := absf(v[crest].y - float(pond.level))
	var rise := project(v[COLS / 2] - v[crest]).y
	test(step < 0.015 and rise < 0.55,
		"crest level delta %.5f m, projected rise %.1f px at height 832 and zoom 27" % [step, rise * 832.0 / 27.0])
	var max_tail:=Vector2(v[214].x,v[214].z).distance_to(Pools.TAIL)
	test(max_tail<.001,"centre of lower impact %.5f m from TAIL"%max_tail)


# Terrain and water are piecewise linear height fields. Their signed
# distance may attain its minimum at either vertex set or an edge crossing.
# Both diagonal families include all actual tile edges in the grid.
func exact_clearance(v:PackedVector3Array,ix:PackedInt32Array)->float:
	var low:=INF
	var step:=Terrain.GRID_STEP
	var origin:=Vector2.ONE*Terrain.GRID_MIN
	var axes:=[Vector2.RIGHT,Vector2.DOWN,Vector2.ONE,Vector2(1.,-1.)]
	var grid:=PackedVector2Array()
	for p in v:
		var c:float=p.y-terrain.ground_height(p.x,p.z)
		low=minf(low,c)
		grid.append((Vector2(p.x,p.z)-origin)/step)
	for k in range(0,ix.size(),3):
		var lo:=grid[ix[k]]
		var hi:=lo
		for j in 3:
			var a:=ix[k+j]
			var b:=ix[k+(j+1)%3]
			lo=lo.min(grid[a])
			hi=hi.max(grid[a])
			for axis:Vector2 in axes:
				var u:=grid[a].dot(axis)
				var w:=grid[b].dot(axis)
				for n in range(floori(minf(u,w))+1,ceili(maxf(u,w))):
					var p:=v[a].lerp(v[b],(n-u)/(w-u))
					low=minf(low,p.y-terrain.ground_height(p.x,p.z))
		var a:=ix[k]
		var b:=ix[k+1]
		var c:=ix[k+2]
		var e1:=grid[b]-grid[a]
		var e2:=grid[c]-grid[a]
		var det:=e1.cross(e2)
		if absf(det)<.00000001:continue
		for x in range(ceili(lo.x),floori(hi.x)+1):
			for z in range(ceili(lo.y),floori(hi.y)+1):
				var d:=Vector2(x,z)-grid[a]
				var u:=d.cross(e2)/det
				var w:=e1.cross(d)/det
				if minf(u,w)<0 or u+w>1:continue
				var p:=v[a]+(v[b]-v[a])*u+(v[c]-v[a])*w
				low=minf(low,p.y-terrain.ground_height(p.x,p.z))
	return low


# Keep the displacement in sync with forest_waterfall.gdshader.
# The local search grid is empty in deep water. Check all route segments,
# including the original points used by the server before any bending.
func route_margin(q: Vector2) -> float:
	var best := INF
	for route: Dictionary in atlas.routes:
		for points: PackedVector3Array in [route.points, route.server_points]:
			for i in range(1, points.size()):
				var a := Vector2(points[i - 1].x, points[i - 1].z)
				var b := Vector2(points[i].x, points[i].z)
				best = minf(best, q.distance_to(Geometry2D.get_closest_point_to_segment(q, a, b)))
	return best


func check_granite_anchors() -> void:
	var city := BankStage.new()
	city.walls = city
	city.visible = false
	root.add_child(city)
	var liquid := Water.build(city)
	var setup := Banks.build(city)
	var props: Array = liquid.get_meta("bank_rocks", [])
	var original := props.duplicate()
	var before := Banks.cliff_layout(atlas, terrain.ground_height)
	var result := {}
	Banks.prepare_cliffs(atlas, terrain.ground_height, props, result)
	test(props == original and result.rocks.slice(0, props.size()) == original, "unmodified town wake anchors")
	test(props.size() > 20 and props.size() == setup.rocks and result.reaches.size() == before.size(),
		"%d city rocks in %d existing cliff batches" % [props.size(), result.reaches.size()])
	var added := []
	for i in before.size():
		added.append_array(result.reaches[i].slice(before[i].size()))
	if Profile.legacy:
		test(added.is_empty() and city.props == original, "1035 city GLB poses unchanged")
	else:
		test(city.props.is_empty() and added.size() == props.size(), "one granite crown per original town cluster")
		var margin := INF
		var offset := 0.
		var matched := 0
		for xf: Transform3D in added:
			var p := xf.origin
			var xz := Vector2(p.x, p.z)
			margin = minf(margin, terrain.ground_height(p.x, p.z) - p.y)
			for source_xf: Transform3D in original:
				var a := source_xf.origin
				if Vector2(a.x, a.z) == xz:
					offset = maxf(offset, absf(p.y + xf.basis.y.length() - a.y - source_xf.basis.y.length() * 1.243))
					matched += 1
					break
		test(matched == props.size() and margin > .54 and offset < .001,
			"granite matches=%d embedment=%.3f m max crown delta=%.6f m" % [matched, margin, offset])
	city.free()


func check_scree() -> void:
	var batches := [[], [], []]
	Banks._bridge_scree(atlas, terrain.ground_height, batches)
	var deck: Rect2 = atlas.bridge_deck_rect()
	var embedded := INF
	var trail := INF
	var clearance := INF
	var counts := [0, 0, 0]
	var foot := INF
	var crown := -INF
	for i in batches.size():
		var mesh := Banks.granite_mesh(i)
		var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		for xf: Transform3D in batches[i]:
			var point := Vector2(xf.origin.x, xf.origin.z)
			var radius := maxf(xf.basis.x.length(), xf.basis.z.length()) * 1.16
			trail = minf(trail, route_margin(point) - radius)
			embedded = minf(embedded, terrain.ground_height(point.x, point.y) - xf.origin.y)
			var top := -INF
			var bottom := INF
			for v in vertices:
				var p := xf * v
				var xz := Vector2(p.x, p.z)
				var dxz := xz - xz.clamp(deck.position, deck.end)
				clearance = minf(clearance, dxz.length())
				top = maxf(top, p.y)
				bottom = minf(bottom, p.y)
			foot = minf(foot, RiverLevel.WATER_LEVEL - bottom)
			crown = maxf(crown, top)
			if top > RiverLevel.WATER_LEVEL:
				var group := 0 if point.y < deck.position.y else (1 if point.x < deck.get_center().x else 2)
				counts[group] += 1
	test(counts[0] >= 2 and counts[1] >= 6 and counts[2] >= 6, "exposed crossing stone groups " + str(counts))
	test(clearance > 0.9 and trail > 2.0, "crossing rock margin deck %.2f m route %.2f m" % [clearance, trail])
	test(embedded > .25 and foot > .44 and crown < Atlas.BRIDGE_CENTER.y,
		"crossing rocks embedment %.2f m immersion %.2f m max y %.2f m" % [embedded,foot,crown])


func check_bends() -> void:
	var ramp := Banks.landing_stages()
	for upper in [true, false]:
		var variants := [[], [], []]
		Banks._far_bend(atlas, terrain.ground_height, variants, upper)
		var count := 0
		var bank_clearance := INF
		var trail_clearance := INF
		var submerged := INF
		var gap := INF
		for variant in variants.size():
			for xf: Transform3D in variants[variant]:
				var p := Vector2(xf.origin.x, xf.origin.z)
				var radius := 1.16 * maxf(xf.basis.x.length(), xf.basis.z.length())
				gap = minf(gap, terrain.ground_height(p.x, p.y) - xf.origin.y)
				trail_clearance = minf(trail_clearance, route_margin(p) - radius)
				for entry: Dictionary in ramp:
					for point: Vector2 in Banks.stage_points(entry):
						bank_clearance = minf(bank_clearance, p.distance_to(point) - radius)
				if not ramp.is_empty():
					var foot := Geometry2D.get_closest_point_to_segment(p, ramp[0].land, ramp[1].land)
					submerged = minf(submerged, p.distance_to(foot) - radius)
				count += 1
		if Profile.legacy:
			test(count == 0, "narrow map has no new bend blocks")
			continue
		var label := "upper cut" if upper else "outer bend"
		test(count >= (5 if upper else 9) and gap > .25, "%s %d stones embedment %.3f m" % [label, count, gap])
		test(bank_clearance > 3.0 and submerged > 4.3 and trail_clearance > 2.,
			"%s min. ramp %.2f m ferry %.2f m trails %.2f m" % [label, bank_clearance, submerged, trail_clearance])


# The riffle is decorative geometry, a few metres below the confluence.
# Measure the actual triangles and the same RG8 field sampled by the shader.
func check_riffle() -> void:
	var variants := [[], [], []]
	Banks._riffle(atlas, terrain.ground_height, variants)
	var blocks := []
	var margin := INF
	var bank := INF
	var bed := INF
	var low := INF
	var high := -INF
	var emerged := 0
	var channel := INF
	var upstream := 0.
	var downstream := 0.
	for variant in variants.size():
		if variants[variant].is_empty():
			continue
		var mesh := Banks.granite_mesh(variant)
		for block: Transform3D in variants[variant]:
			var p := block.origin
			var xz := Vector2(p.x, p.z)
			var radius := maxf(block.basis.x.length(), block.basis.z.length()) * 1.16
			bank = minf(bank, -Banks.RiverShape.distance(p.x, p.z))
			bed = minf(bed, terrain.ground_height(p.x, p.z) - p.y)
			margin = minf(margin, route_margin(xz) - radius)
			var crown := -INF
			for vertex: Vector3 in block * mesh.get_faces():
				low = minf(low, vertex.y)
				crown = maxf(crown, vertex.y)
				channel = minf(channel, absf(vertex.x - Banks.RiverShape.center(vertex.z)))
			high = maxf(high, crown)
			if crown > Atlas.WATER_LEVEL:
				emerged += 1
			blocks.append(block)
			# Test one footprint at a time so neighbouring tails do not
			# hide a reversed current or a misregistered whitecap.
			var field := Water.wake_image([block])
			var pixel := (xz - Water.WAKE_ORIGIN) * Water.TEXELS_PER_M
			var flow := Vector2(Banks.RiverShape.center(p.z + 2.) - Banks.RiverShape.center(p.z - 2.), 4.).normalized()
			test(field.get_pixelv(Vector2i(pixel)).g > .75, "contact under stone %d" % blocks.size())
			for y in range(int(pixel.y) - 22, int(pixel.y) + 23):
				for x in range(int(pixel.x) - 22, int(pixel.x) + 23):
					var along := flow.dot(Vector2(x + .5, y + .5) - pixel) / Water.TEXELS_PER_M
					if along > 1.4:
						downstream += field.get_pixel(x, y).r
					elif along < -1.4:
						upstream += field.get_pixel(x, y).r
	if Profile.legacy:
		test(blocks.is_empty(), "no riffle in the narrow 1035 channel")
		return
	test(blocks.size() == 14 and emerged >= 8, "riffle blocks %d with %d exposed crowns" % [blocks.size(), emerged])
	test(low < Atlas.WATER_LEVEL - 1. and high > Atlas.WATER_LEVEL + .3 and high < Atlas.WATER_LEVEL + .97,
		"stone bounds relative to still water %.3f .. %.3f m" % [low - Atlas.WATER_LEVEL, high - Atlas.WATER_LEVEL])
	test(bed > .25 and bank >= 2.2, "minimum embedment %.3f and shoreline distance %.3f m" % [bed, bank])
	test(margin >= 1.85 and channel > .90, "path clearance %.2f and open central channel %.2f m each side" % [margin, channel])
	test(downstream > 3. * upstream and downstream > 20., "foam beyond 1.4 m upstream %.2f downstream %.2f" % [upstream, downstream])


func flutter_offset(u: float, t: float, seconds: float, seed: float, time: float) -> Vector3:
	var travel := t * seconds - time
	var loose := smoothstep(0.1, 0.63, t) * (1.0 - smoothstep(0.83, 1.0, t))
	var gust := sin(7.5 * travel + seed * 24.0 + 3.5 * u)
	var flutter := sin(16.0 * travel + seed * 2.0 + 8.5 * u)
	return loose * Vector3(0.06 * gust, 0.0, 0.035 * flutter + 0.029 * gust)


func motion():
	# CPU mirror of the pass13 flutter. Sample every triangular face and
	# check that no crest or impact vertex drifts off the receiving water.
	var sheet:=pool.get_node("WaterfallOutlet") as MeshInstance3D
	var arrays:=sheet.mesh.surface_get_arrays(0)
	var v:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	var uv:PackedVector2Array=arrays[Mesh.ARRAY_TEX_UV]
	var ix:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
	var w:=v.duplicate()
	var seconds:=sqrt(2.*float(sheet.material_override.get_shader_parameter("height_m"))/9.81)
	var seed:=float(sheet.material_override.get_shader_parameter("seed"))
	var min_det:=INF
	var min_gap:=INF
	var exact:=exact_clearance(v,ix)
	var max_touch:=0.
	var max_flutter:=0.
	var n:=0
	for frame in 24:
		var time:=.11*frame
		for i in v.size():
			var flight:=(uv[i].y-Pools.OUTLET_ROLL)/(1.-Pools.OUTLET_ROLL)
			var t:=maxf(0.,flight)
			var delta := flutter_offset(uv[i].x, t, seconds, seed, time)
			w[i]=v[i]+delta
			max_flutter=maxf(max_flutter,delta.length())
			if t<=.01 or t>=.999:max_touch=maxf(max_touch,delta.length())
		exact=minf(exact,exact_clearance(w,ix))
		for k in range(0,ix.size(),3):
			var p:=w[ix[k]]
			var a:=w[ix[k+1]]-p
			var b:=w[ix[k+2]]-p
			min_det=minf(min_det,project(a).cross(project(b)))
			for j in 5:
				for h in 5-j:
					var q:=p+a*(.25*j)+b*(.25*h)
					min_gap=minf(min_gap,q.y-terrain.ground_height(q.x,q.z))
					n+=1
	test(exact>=0.,"triangle edge crossings and vertex sets, 24 phases + rest, minimum %.5f m"%exact)
	test(min_gap>0.0,"flutter terrain clearance %.4f m over %d samples, 24 phases"%[min_gap,n])
	test(min_det>0.0,"flutter signed projected area x2 min=%.5f"%min_det)
	test(max_touch<0.0001 and max_flutter>.02,"flutter crest and contact drift %.4f m airborne max %.4f m"%[max_touch,max_flutter])


# Cast directly against all triangles of the ledge, including the pillars,
# the six stones on the rim and the four rocks behind the source.
func upper_clearance():
	var ledge := pool.get_node("WaterfallLedge") as MeshInstance3D
	var faces := ledge.mesh.get_faces()
	var stone := TriangleMesh.new()
	test(stone.create_from_faces(faces), "upper ledge triangle count %d" % (faces.size() / 3))
	for i in Pools.FALLS_STREAMS.size():
		var stream := pool.get_node("Waterfall%d" % i) as MeshInstance3D
		var arrays := stream.mesh.surface_get_arrays(0)
		var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		var width := 0
		while width < uv.size() and is_zero_approx(uv[width].y):
			width += 1
		if width < 3 or v.size() % width != 0:
			test(false, "upper %d invalid grid" % i)
			continue
		var blocked := 0
		var hits := 0
		var narrowest := width
		var visible := 0
		var rows := 0
		var probes := 0
		for base in range(0, v.size(), width):
			if uv[base].y < 0.0:
				continue
			rows += 1
			var open := 0
			for j in range(1, width - 1):
				var p := v[base + j]
				var clear := stone.intersect_segment(p + CAM * 0.002, p + CAM * 12.0).is_empty()
				probes += 1
				if clear:
					open += 1
					visible += 1
			narrowest = mini(narrowest, open)
		var seconds := sqrt(2.0 * float(stream.material_override.get_shader_parameter("height_m")) / 9.81)
		var seed := float(stream.material_override.get_shader_parameter("seed"))
		for frame in 24:
			var prev := Vector3.ZERO
			for row in rows:
				var k := row * width + width / 2
				var p := v[k] + flutter_offset(uv[k].x, uv[k].y, seconds, seed, 0.11 * frame)
				if not stone.intersect_segment(p + CAM * 0.002, p + CAM * 12.0).is_empty():
					blocked += 1
				if row > 0 and not stone.intersect_segment(prev, p).is_empty():
					hits += 1
				prev = p
		test(rows == ROWS and hits == 0 and blocked == 0 and narrowest > 0,
			"upper %d rows=%d visible=%d/%d min open=%d centre in 24 phases occluded=%d intersected=%d" %
			[i, rows, visible, probes, narrowest, blocked, hits])


func visibility():
	var falls:=pool.get_node("WaterfallOutlet")
	for item in pool.items:
		if item.node!=falls:continue
		var extent:=float(item.radius)+3.
		var min_cell:=Fog.cell_of(item.center.x-extent,item.center.y-extent)
		var max_cell:=Fog.cell_of(item.center.x+extent,item.center.y+extent)
		test(min_cell==Vector2i(31,10) and max_cell==Vector2i(34,14),"area_displayed grid preserved %s to %s"%[min_cell,max_cell])
	var h:=[]
	for i in 3:
		h.append(hash(pool.get_node("Waterfall%d"%i).mesh.surface_get_arrays(0)))
	print("upper curtain array hashes ",h)
	pool.update_view(func(_x,_z,_r):return false)
	var tracked:=["Water_pond","WaterfallOutlet","WaterfallTailSpray","TailDroplets","PoolDroplets","WaterfallLedge"]
	var hidden:bool=river.material_override.get_shader_parameter("impact").w==0.
	for key in tracked:
		if pool.has_node(key) and pool.get_node(key).visible:hidden=false
	pool.update_view(func(_x,_z,_r):return true)
	var shown:bool=river.material_override.get_shader_parameter("impact").w==1.
	for key in tracked:
		if pool.has_node(key) and not pool.get_node(key).visible:shown=false
	test(hidden and shown,"fog hides and restores pond, outlet, spray and river impact together")
	if options.has("visual") and pool.has_node("TailDroplets") and not options.has("before"):
		var spray:=pool.get_node("TailDroplets") as MultiMeshInstance3D
		var v:PackedVector3Array=falls.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var max_distance:=0.0
		for i in spray.multimesh.instance_count:
			var p:=spray.position+spray.multimesh.get_instance_transform(i).origin
			var closest:=Geometry3D.get_closest_point_to_segment(p,v[v.size()-COLS],v[-1])
			max_distance=maxf(max_distance,p.distance_to(closest))
		test(max_distance>.35 and max_distance<.68 and spray.multimesh.instance_count>0,"all %d droplet origins within %.3f m of the lower edge"%[spray.multimesh.instance_count,max_distance])


func layout():
	var data:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://data/forest_rescue/world/forest_layout_v2.json"))
	var idx:int=data.understoryKinds.find("reed")
	var check:=[]
	for layer in ["understory","innerUnderstory"]:
		for it in data[layer]:
			var p:=Vector2(it[0],it[1])
			if int(it[2])==idx and Pools.in_outlet_spray(p):
				check.append(p)
	test(check.size()==3 and check.has(Vector2(16.94,-61.93)) and check.has(Vector2(18.24,-60.42)) and check.has(Vector2(18.82,-59.41)),"candidate reeds filtered by spray "+str(check))


func optical_probe():
	# Render only the stock water materials over rebuilt local tiles.
	# Sample in viewport memory. No external files or replacement shaders.
	var camera:=Camera3D.new()
	var env:=Environment.new()
	var sun:=DirectionalLight3D.new()
	root.content_scale_size=Vector2i.ZERO
	stage.add_child(camera)
	stage.add_child(sun)
	camera.current=true
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.environment=env
	var fp:=RenderingServer.get_current_rendering_method()=="forward_plus"
	env.background_mode=Environment.BG_COLOR
	env.background_color=Color.BLACK
	env.tonemap_mode=Environment.TONE_MAPPER_FILMIC
	env.adjustment_enabled=true
	env.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	sun.rotation_degrees=Vector3(-43,-65,0)
	sun.light_color=Color("#ffe7bf")
	sun.light_specular=.62
	env.ambient_light_color=Color("#cddff6")
	env.tonemap_exposure=.77 if fp else .735
	sun.light_energy=1.75 if fp else 1.16
	env.ambient_light_energy=.55 if fp else .70
	env.adjustment_contrast=1.055 if fp else 1.12
	env.adjustment_saturation=.87 if fp else 1.
	env.adjustment_brightness=1. if fp else .93
	Water.set_forest(river, Vector4(76.982,18.0,27.0,4.0), Vector4(97.2,32.4,18.5,1.0), Vector4(10.0/18.5,0.8,0.6,0.0))
	var region:=AABB(Vector3(8.,-6.,-73.),Vector3(26.,40.,26.))
	var rebuilt:=0
	for tile in tiles:
		for m in tile.find_children("*","MeshInstance3D",true,false):
			if not region.intersects(m.mesh.get_aabb()):continue
			var part:=MeshInstance3D.new()
			part.mesh=terrain.rebuild_tile(m.mesh)
			stage.add_child(part)
			rebuilt+=1
	for r in rocks:
		if r.mesh!=rock_mesh:continue
		var part:=MeshInstance3D.new()
		part.mesh=r.mesh
		part.transform=r.xf
		stage.add_child(part)
	print("optical probe ",RenderingServer.get_current_rendering_method()," ",root.size," tiles=",rebuilt)
	var target:=TARGET+(RIGHT*(-93.)+UP*42.)*(34./HEIGHT)
	camera.position=target+CAM*100.
	camera.look_at(target,Vector3.UP)
	var sheet:=pool.get_node("WaterfallOutlet") as MeshInstance3D
	var sheet_mesh_id:=sheet.mesh.get_instance_id()
	var p:PackedVector3Array=sheet.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var samples:={"pool":[],"crest":[],"drop":[],"foot":[]}
	for j in range(1,16):
		for i in range(4,9):
			var key:="crest" if j<=4 else ("drop" if j<13 else "foot")
			samples[key].append(p[j*COLS+i])
	for j in 4:
		for i in range(-3,4):
			var pos:=Pools.OUTLET_HEAD+Vector2(.25*j+.2,-.5-.21*j)+Vector2(.055,.157)*i
			samples.pool.append(Vector3(pos.x,terrain.water_bodies[1].level,pos.y))
	for zoom in [34.,185.]:
		camera.size=zoom*root.size.y/HEIGHT
		for k in 2:await process_frame
		await RenderingServer.frame_post_draw
		var im0:=root.get_texture().get_image()
		for k in 3:await process_frame
		await RenderingServer.frame_post_draw
		var im1:=root.get_texture().get_image()
		for key in samples:
			var total:=0.
			var variation:=0.
			var changed:=0
			var n:int=samples[key].size()
			for q in samples[key]:
				var xy:=Vector2i(camera.unproject_position(q))
				var l0:=im0.get_pixelv(xy).get_luminance()
				var l1:=im1.get_pixelv(xy).get_luminance()
				var delta:=absf(l1-l0)*255.0
				variation+=delta
				total+=l0*255.
				if delta>=1.0:changed+=1
			test(changed>n/5 and variation/n>0.6 and total/n>6.0,"z=%d %s Y=%.2f mean |dY|=%.2f changed= %d/%d"%[zoom,key,total/n,variation/n,changed,n])
	test(sheet.mesh.get_instance_id()==sheet_mesh_id,"no CPU mesh replacement between frames")


func clear_stage():
	rocks.clear()
	rock_scene.free()
	stage.free()
	for tile in tiles:tile.free()
	tiles.clear()


func run():
	source=load(options.before) if options.has("before") else Pools
	for profile in str(options.get("profiles","1036,1035")).split(","):
		build(profile)
		check_outlet()
		if not options.has("before"):
			check_granite_anchors()
			check_scree()
			check_bends()
			check_riffle()
			motion()
			upper_clearance()
		visibility()
		layout()
		if options.has("visual"):await optical_probe()
		clear_stage()
	print("WATER5_QA checks=",checks," failed=",failed)
	quit(1 if failed else 0)
