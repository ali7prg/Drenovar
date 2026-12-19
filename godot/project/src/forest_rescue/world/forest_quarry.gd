extends Node3D
## Terraced limestone ledges around the southwest quarry with a tall timber
## crane and a jib over the pit. Shared cut edges and a tileable stone surface.
## Client visuals only:
## the terraces stay off every trail, every glade (build 1026: the ledges ran through the cage and the
## fight of «Шёпот елей», 4 m from its centre) and the mine mouth; hidden under unexplored fog like every
## forest visual (update_view).

const ForestKit = preload("res://src/forest_rescue/world/forest_kit.gd")
## Continuous timber and hoist surfaces, tiled on the beams.
const STONE := "res://assets/city/premium/surfaces07/stone"
const OAK := "res://assets/city/premium/surfaces07/oak"

const TRAIL_KEEP := 3.4          # m: no ledge within this of a trail centre line
## Survey axes shared with the mine GLB and its two rails. The mouth is
## offset on its existing pad; the atlas and the walking mark stay fixed.
const ADIT_YAW_DEG := 49.6
const ADIT_OFFSET := Vector2(-4.95, 5.30)
const CRANE_OFFSET := Vector2(-2.10, -3.25)
const LIGHT_MIX := 0.42
## Build 1026: a glade keeps its clearing plus this margin free of ledges (the squad, the guardian and
## the fight ring stand round the cage), the crane keeps a little more.
const GLADE_KEEP := 3.0
const CRANE_GLADE_KEEP := 6.0

var items: Array = []            # [{node, center: Vector2, radius}]


## Keep the same survey and API as ForestWorld. The cuts now follow the adit yaw.
## route_dist: Callable(x, z) -> distance to the nearest trail centre line.
## glades: [[Vector2 centre, float clearing radius], ...] of every place (kept free of ledges and the crane).
func build(center: Vector2, _axis: float, mine: Vector2, glade: Vector2, glade_r: float, height_fn: Callable,
		route_dist: Callable, glades: Array = []) -> void:
	var keep: Array = glades.duplicate()
	keep.append([glade, glade_r])
	var h0: float = height_fn.call(center.x, center.y)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var forward := Vector2(sin(deg_to_rad(ADIT_YAW_DEG)),cos(deg_to_rad(ADIT_YAW_DEG)))
	var right := Vector2(forward.y,-forward.x)
	var base_y := float(height_fn.call(mine.x,mine.y))
	_working_face(st, mine, right, forward, base_y, height_fn, route_dist, keep)
	st.generate_tangents()
	st.index()
	var mesh := st.commit()
	mesh.surface_set_material(0, bedrock({"limestone": 0.54, "albedo_sat": 0.53,
		"limestone_base_y": h0, "ao_floor": 0.24}))
	var node := MeshInstance3D.new()
	node.name = "QuarryTerraces"
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(node)
	var radius := 0.0
	for v: Vector3 in mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]:
		radius = maxf(radius, center.distance_to(Vector2(v.x,v.z)))
	items.append({"node": node, "center": center, "radius": radius})
	_build_crane(mine, right, forward, base_y, route_dist, keep)
	print("ForestQuarry: ", items.size(), " items (terraces + crane) radius=", snappedf(radius, 0.1))


## Bench limits in metres, in the same coordinate frame as the rails.
## [left, right, back, front, top above mine]. The last group follows
## local ground instead, down the incline. Steps leave pockets for the
## existing trunks. The foot of the innermost cut meets the trestle.
const CUT_ROWS := [
	[-11.5,3.6,-8.5,-5.8,6.4], [-12.4,5.9,-5.8,-3.0,4.46],
	[-12.6,6.6,-3.0,-0.3,4.30], [-12.6,6.2,-0.3,2.2,4.88],
	[-12.5,-7.8,2.2,5.0,5.90], [-13.1,-8.7,5.0,8.0,4.68],
	[-12.2,-8.9,8.0,10.7,2.8], [-12.2,-9.2,10.7,13.2,1.54],
	[-1.9,6.2,2.2,4.8,3.76], [-1.7,6.2,4.8,7.4,2.67],
	[-0.7,6.6,7.4,9.9,1.36],
	[-11.1,-0.5,-11.3,-8.5,7.72], [-9.5,-2.8,-13.2,-11.3,6.14],
	[-16.9,-12.6,-4.7,-1.9,6.1], [-17.1,-12.6,-1.9,1.4,6.95],
	[-17.0,-12.6,1.4,4.9,7.83], [-17.16,-13.1,4.9,8.0,6.87],
	[-17.35,-12.2,8.0,11.5,5.79], [-15.9,-12.2,11.5,14.1,4.19],
	[-14.2,-10.6,14.1,15.9,3.35]
]
const LOWER_ROWS := [
	[7.6,16.9,10.6,12.5,1.94],[12.6,16.9,12.5,13.6,0.95],
	[10.6,15.3,18.8,20.0,0.77],[7.2,14.4,8.6,10.6,2.7],
	[6.4,10.7,6.4,8.7,3.68],[3.3,7.6,10.3,11.8,1.07],
	[-9.5,-7.9,9.2,11.7,1.1],[0.04,3.61,10.2,11.0,0.68],
	[-10.9,-8.6,12.2,13.1,0.61],[-15.6,-14.1,14.1,15.0,0.79],
	[-12.4,-9.86,15.9,16.75,0.56],[4.6,7.1,11.81,12.58,0.58],
	[8.4,10.55,12.59,13.32,0.78], [-1.9,-0.63,8.53,9.35,0.86]
]


func _working_face(st: SurfaceTool, mine: Vector2, right: Vector2, forward: Vector2, base_y: float,
		height_fn: Callable, route_dist: Callable, keep: Array) -> void:
	var courses := CUT_ROWS + LOWER_ROWS
	for row in courses.size():
		var lower := row >= CUT_ROWS.size()
		var cut: Array = courses[row]
		var narrow: bool = cut[3]-cut[2] < 0.99
		var pitch := 0.82 if narrow else (1.64 if lower else 2.82)
		var columns := maxi(1,roundi((cut[1]-cut[0]) / pitch))
		for col in columns:
			var phase := 2.37*row + 1.64*col
			var left := lerpf(cut[0],cut[1],float(col)/columns) + 0.034
			var end := lerpf(cut[0],cut[1],float(col+1)/columns) - 0.034
			var back: float = cut[2]+0.024
			var front: float = cut[3] + 0.14*sin(phase)-0.05
			var q := mine + right*(left+end)*0.5 + forward*(back+front)*0.5
			var w := (end-left)*0.5
			var d := (front-back)*0.5
			var radius := Vector2(w,d).length()
			if float(route_dist.call(q.x,q.y)) < TRAIL_KEEP + radius:
				continue
			var clear := true
			for spot in keep:
				clear = clear and q.distance_to(spot[0]) >= float(spot[1])+GLADE_KEEP+radius
			if not clear:
				continue
			var ground := float(height_fn.call(q.x,q.y))
			var y: float = (ground if lower else base_y) + cut[4] + 0.24*cos(phase)
			if row < 3 and absf((left+end)*0.5 - CRANE_OFFSET.x) < 4.85:
				y = base_y + 3.40
			var bottom := minf(ground-0.44,y-0.6)
			for u: float in [-w,w]:
				for v: float in [-d,d]:
					var corner := q + right*u + forward*v
					bottom = minf(bottom, float(height_fn.call(corner.x,corner.y))-0.3)
			var yaw := (0.17 if narrow else 0.034) * sin(phase*1.7)
			_block(st,q,right.rotated(yaw)*w,forward.rotated(yaw)*d,bottom,y,phase)


## Eight-sided stone with a recessed toe, a chipped top and a shadowed
## edge at the saw cut. All of the blocks share the terrace draw call.
func _block(st: SurfaceTool, center: Vector2, right: Vector2, forward: Vector2, bottom: float, top: float, phase: float) -> void:
	var ring := [Vector2(-0.82,-1),Vector2(0.87,-1),Vector2(1,-0.86),Vector2(1,0.83),
		Vector2(0.8,1),Vector2(-0.85,1),Vector2(-1,0.80),Vector2(-1,-0.83)]
	var face: Array[Vector3] = []
	var lip: Array[Vector3] = []
	for i in 8:
		var a: Vector2 = right*ring[i].x + forward*ring[i].y
		var p := center + a
		var q := center + a*(0.84+0.055*sin(phase+1.75*i))
		face.append(Vector3(p.x,top-0.20-0.065*cos(i*2.92+phase),p.y))
		lip.append(Vector3(q.x,top+0.052*sin(i*1.32+phase),q.y))
	var face_uv := stone_patch(phase)
	var half := right.abs() + forward.abs()
	var box := AABB(Vector3(center.x, bottom, center.y), Vector3(half.x * 2.0, top - bottom, half.y * 2.0))
	var light := 0.84+0.15*sin(phase*2.16)
	for i in 8:
		var j := (i+1)%8
		var a := face[i]
		var b := face[j]
		var n := Vector3(b.z-a.z,0,a.x-b.x).normalized()
		_quad(st,Vector3(a.x,bottom,a.z),a,b,Vector3(b.x,bottom,b.z),n,0.85*light,box,face_uv)
		_quad(st,a,lip[i],lip[j],b,(n+Vector3.UP).normalized(),light,box,face_uv)
	for j in [1,3,5]:
		_quad(st,lip[0],lip[j],lip[j+1],lip[j+2],Vector3.UP,light,box,face_uv)


static func _surface(base: StandardMaterial3D, path: String) -> void:
	base.albedo_texture = load(path + "-albedo.jpg")
	base.normal_texture = load(path + "-normal.png")
	base.roughness_texture = load(path + "-roughness.png")


## The forest limestone atlas includes large unused and stretched regions.
## Use the painted fractures at these pixel coordinates on the 1024 px
## sheet, with separate moss on the exposed tops of natural outcrops.
# ForestFlags stages this script off the main thread before the canyon.
# Decode the three shared maps there, before the terraces are assembled.
const ROCK_ATLAS := ForestKit.KIT_DIR + "lf_rock_limestone"
const JOINTS := [
	Rect2(274, 195, 169, 197), Rect2(137, 301, 158, 184),
	Rect2(485, 449, 147, 158), Rect2(202, 231, 169, 200),
]
const MOSS := Rect2(320, 346, 175, 126)


static func bedrock(grade: Dictionary) -> Material:
	var base := StandardMaterial3D.new()
	base.resource_name = "lf_rock_bedrock"
	base.albedo_texture = preload(ROCK_ATLAS + "_c.jpg")
	base.normal_texture = preload(ROCK_ATLAS + "_n.png")
	base.normal_scale = 1.15
	base.roughness_texture = preload(ROCK_ATLAS + "_r.png")
	var material := ForestKit.painted_material(base, true, LIGHT_MIX, false, false)
	return ForestKit.shaded_copy(material, grade)


static func stone_patch(phase: float, moss := false) -> Rect2:
	var cut := absi(roundi(phase * 9.07)) % JOINTS.size()
	var patch: Rect2 = MOSS if moss else JOINTS[cut]
	var span := patch.size * (0.86 + 0.055 * sin(phase * 2.7))
	if cos(phase * 3.71) < 0.0:
		span.x = -span.x
	return Rect2((patch.get_center() - 0.5 * span) / 1024.0, span / 1024.0)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3,
		ao: float, box: AABB, patch: Rect2) -> void:
	var verts: Array[Vector3] = [a, b, c, a, c, d]
	if (c - a).cross(b - a).dot(n) < 0.0:
		verts.reverse()
	for v: Vector3 in verts:
		var local := (v - box.position) / box.size
		st.set_normal(n)
		st.set_color(Color(1, 1, 1, ao * lerpf(0.47, 1.0, local.y)))
		var uv := Vector2(local.x, local.z)
		if absf(n.y) < 0.65:
			uv = Vector2(local.x if absf(n.z) > absf(n.x) else local.z, 0.5 - local.y)
		st.set_uv(patch.position + (uv + Vector2(0.5, 0.5)) * patch.size)
		st.add_vertex(v)


## Timber crane on the working bench. The lifting line hangs above its
## loading bay, on the mine side of the trail.
const CRANE_SCALE := 1.52


func _build_crane(mine: Vector2, right: Vector2, forward: Vector2, h0: float, route_dist: Callable, keep: Array) -> void:
	var spot := mine + right*CRANE_OFFSET.x + forward*CRANE_OFFSET.y
	var to_pit := (right*0.58 + forward*0.82).normalized()
	var tip := spot + to_pit*(6.70*CRANE_SCALE)
	for g in keep:
		if spot.distance_to(g[0]) < float(g[1])+CRANE_GLADE_KEEP+2.0*CRANE_SCALE or tip.distance_to(g[0]) < float(g[1])+GLADE_KEEP+1.5:
			return
	if float(route_dist.call(spot.x,spot.y)) < TRAIL_KEEP+4.7 or float(route_dist.call(tip.x,tip.y)) < TRAIL_KEEP+1.7:
		return
	var st := SurfaceTool.new()
	var rig := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	rig.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Local +Z looks into the pit. The paired legs reach below the ledge,
	# with a braced working platform under the jib's pivot.
	for side: float in [-1.0, 1.0]:
		_beam(st, Vector3(side * 1.22, -1.08, -0.36), Vector3(side * 0.23, 8.35, 0.0), 0.32)
		_beam(st, Vector3(side, -0.85, -2.06), Vector3(side * 0.89, 3.66, -2.06), 0.27)
		_beam(st, Vector3(side, 0.38, -2.06), Vector3(side * 0.89, 3.58, -0.29), 0.2)
		_beam(st, Vector3(side, 0.46, -0.36), Vector3(side * 0.89, 3.5, -2.06), 0.18)
		_beam(st, Vector3(side * 0.94, 3.31, -2.42), Vector3(side * 0.94, 3.31, 0.9), 0.28)
		_beam(st, Vector3(side * 0.88, 3.45, -2.17), Vector3(side * 0.22, 8.17, -0.06), 0.2)
		_beam(st, Vector3(side * 0.86, 3.82, -0.16), Vector3(side * 0.22, 7.89, 6.43), 0.28)
		_beam(rig, Vector3(side * 0.3, 8.26, 0), Vector3(side * 0.25, 7.91, 6.34), 0.067)
	for i in 9:
		var z := -2.27 + 0.37 * i
		_beam(st, Vector3(-1.31, 3.51, z), Vector3(1.31, 3.51, z), 0.34, 0.14)
	for y: float in [0.6, 2.28, 3.92, 5.71, 8.29]:
		var w := 1.3 - 0.1 * y
		_beam(st, Vector3(-w, y, 0.04 * y - 0.35), Vector3(w, y, 0.04 * y - 0.35), 0.26)
	_beam(st, Vector3(-0.97, 3.96, -0.18), Vector3(0.56, 5.7, -0.1), 0.17)
	_beam(st, Vector3(0.56, 5.7, -0.1), Vector3(-0.28, 8.29, 0.0), 0.17)
	_beam(st, Vector3(-0.72, 5.72, 2.7), Vector3(0.72, 5.72, 2.7), 0.16)
	# The hoisting line runs from the drum over both sheaves. Its two
	# slings pass under the stone so the load never hangs from empty space.
	_drum(st, rig, Vector3(0, 2.26, -0.56), 0.83, 0.34)
	_drum(st, rig, Vector3(0, 8.28, 0.0), 0.3, 0.26)
	_drum(st, rig, Vector3(0, 7.91, 6.43), 0.26, 0.27)
	_beam(rig, Vector3(0.0, 2.27, -0.94), Vector3(0.0, 8.32, -0.27), 0.078)
	_beam(rig, Vector3(0.0, 8.55, 0.0), Vector3(0.0, 8.18, 6.45), 0.078)
	_beam(rig, Vector3(0.0, 7.94, 6.70), Vector3(0.0, 4.43, 6.70), 0.079)
	for side: float in [-1.0, 1.0]:
		for corner: float in [-1.0, 1.0]:
			var top := Vector3(0.43 * corner, 3.86, 6.70 + 0.46 * side)
			_beam(rig, Vector3(0.0, 4.46, 6.70), top, 0.063)
			_beam(rig, top, top - Vector3.UP * 0.94, 0.063)
		_beam(rig, Vector3(0.43 * side, 2.92, 6.24), Vector3(0.43 * side, 2.92, 7.16), 0.064)
	st.generate_tangents()
	st.index()
	var wood := st.commit()
	var base := StandardMaterial3D.new()
	base.resource_name = "lf_proc_crane_wood"
	_surface(base, OAK)
	base.albedo_color = Color(0.94, 0.89, 0.86)
	wood.surface_set_material(0, ForestKit.painted_material(base, false, LIGHT_MIX, false, false))
	rig.generate_tangents()
	rig.index()
	rig.commit(wood)
	var rope := StandardMaterial3D.new()
	rope.resource_name = "lf_proc_crane_rope"
	rope.albedo_color = Color(0.49, 0.37, 0.21)
	wood.surface_set_material(1, ForestKit.painted_material(rope, false, LIGHT_MIX, false, false))
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	_beam(st2, Vector3(-0.68, 3.39, 6.70), Vector3(0.68, 3.39, 6.70), 0.89)
	st2.generate_tangents()
	st2.commit(wood)
	var stone := StandardMaterial3D.new()
	stone.resource_name = "lf_rock_crane_block"
	_surface(stone, STONE)
	var stone_mat := ForestKit.painted_material(stone, false, LIGHT_MIX, false, false)
	wood.surface_set_material(2, ForestKit.shaded_copy(stone_mat, {"limestone": 0.9, "limestone_base_y": h0}))
	var node := MeshInstance3D.new()
	node.name = "QuarryCrane"
	node.mesh = wood
	node.position = Vector3(spot.x, h0+3.25, spot.y)
	node.rotation.y = atan2(to_pit.x, to_pit.y)
	node.scale = Vector3.ONE * CRANE_SCALE
	add_child(node)
	items.append({"node": node, "center": spot, "radius": 8.0 * CRANE_SCALE})


func _drum(wood: SurfaceTool, rig: SurfaceTool, at: Vector3, half: float, radius: float) -> void:
	_beam(wood, at - Vector3.RIGHT * (half + 0.13), at + Vector3.RIGHT * (half + 0.13), 0.21)
	for i in 10:
		var a := Vector3(0, cos(TAU * i / 10.0), sin(TAU * i / 10.0)) * radius
		var b := Vector3(0, cos(TAU * (i+1) / 10.0), sin(TAU * (i+1) / 10.0)) * radius
		_beam(rig, at + a - Vector3.RIGHT * half, at + a + Vector3.RIGHT * half, radius * 0.67)
		for side: float in [-1.0, 1.0]:
			var o := at + Vector3.RIGHT * half * side
			_beam(wood, o + a * 1.35, o + b * 1.35, 0.088)
			if i % 2 == 0:
				_beam(wood, o, o + a * 1.33, 0.09)


func _beam(st: SurfaceTool, a: Vector3, b: Vector3, w: float, h := 0.0) -> void:
	var axis := b - a
	var f := axis.normalized()
	var up := Vector3.UP if absf(f.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var r := f.cross(up).normalized() * w * 0.5
	var u := r.cross(f).normalized() * (w if h == 0.0 else h) * 0.5
	var corners: Array[Vector3] = [-r - u, r - u, r + u, -r + u]
	for i in 4:
		var c0: Vector3 = corners[i]
		var c1: Vector3 = corners[(i + 1) % 4]
		var n := (c0 + c1).normalized()
		var length := axis.length()
		var span := c1.distance_to(c0)
		var quad: Array[Vector3] = [a + c0, a + c1, b + c1, a + c0, b + c1, b + c0]
		var uvs: Array[Vector2] = [Vector2(0, 0), Vector2(span, 0), Vector2(span, length), Vector2(0, 0), Vector2(span, length), Vector2(0, length)]
		for j in 6:
			st.set_normal(n)
			st.set_uv(uvs[j] / 1.6)
			st.add_vertex(quad[j])
	for end in [[a, -f], [b, f]]:
		var o: Vector3 = end[0]
		var nn: Vector3 = end[1]
		var cap: Array[Vector3] = [o + corners[0], o + corners[1], o + corners[2], o + corners[0], o + corners[2], o + corners[3]]
		if nn.dot(f) < 0.0:
			cap.reverse()
		for v: Vector3 in cap:
			st.set_normal(nn)
			st.set_uv(Vector2((v - o).dot(r.normalized()), (v - o).dot(u.normalized())) / 1.6)
			st.add_vertex(v)


func update_view(visible_fn: Callable) -> void:
	for item in items:
		item.node.visible = visible_fn.call(item.center.x, item.center.y, item.radius) if visible_fn.is_valid() else true
