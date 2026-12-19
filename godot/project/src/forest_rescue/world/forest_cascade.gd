extends RefCounted
## The crown of the spring and both impact zones. All geometry is built once.
## The spillway follows the first row of each sheet so that the lip remains
## attached at every zoom even when the large background rock switches LOD.
const Banks = preload("res://src/river/river_banks.gd")
const SPRAY = preload("res://src/forest_rescue/world/forest_spray.gdshader")
const ROWS := 7


## Add the approach from the cleft behind the lip, sharing the lip vertices.
## A negative V is the travel time before passing the lip, in fall times.
static func feed(vertices: PackedVector3Array, uvs: PackedVector2Array, colors: PackedColorArray,
		indices: PackedInt32Array, cols: int, center: Vector2, facing: Vector2, top: float) -> void:
	var start := vertices.size()
	var across := Vector2(-facing.y, facing.x)
	for j in range(1, ROWS + 1):
		var s := float(j) / ROWS
		var curve := smoothstep(0.0, 1.0, s)
		for i in cols + 1:
			var p := vertices[i]
			var d := Vector2(p.x, p.z) - center
			var x := d.dot(across) * (1.0 - 0.67 * curve) + 0.12 * sin(PI * s)
			var z := lerpf(d.dot(facing), -2.12, s)
			var y := lerpf(p.y, top + 0.39, curve) + 0.03 * sin(s * PI) * sin(x * 6.0 + 1.3)
			var at := center + across * x + facing * z
			vertices.append(Vector3(at.x, y, at.y))
			uvs.append(Vector2(uvs[i].x, -s * 0.87))
			colors.append(colors[i])
		var row := start + (j - 1) * (cols + 1)
		var prev := 0 if j == 1 else row - cols - 1
		for i in cols:
			var a := row + i
			var b := prev + i
			indices.append_array(PackedInt32Array([a, a + 1, b, a + 1, b + 1, b]))


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outside: Vector3, tint: Color) -> void:
	var n := (c - a).cross(b - a)
	if n.length_squared() < 0.0000001:
		return
	if n.dot(outside) < 0.0:
		var swap := b
		b = c
		c = swap
		n = -n
	n = n.normalized()
	var side := n.cross(Vector3.UP).normalized() if absf(n.y) < 0.78 else Vector3.RIGHT
	var up := Vector3.UP if absf(n.y) < 0.78 else Vector3.BACK
	for p: Vector3 in [a,b,c]:
		st.set_normal(n)
		st.set_color(tint)
		st.set_uv(Vector2(p.dot(side), p.dot(up)) / 3.8)
		st.add_vertex(p)


static func _course(st: SurfaceTool, row_a: PackedVector3Array, row_b: PackedVector3Array,
		outside: Vector3, tint: Color) -> void:
	for i in row_a.size() - 1:
		_tri(st, row_a[i], row_a[i + 1], row_b[i], outside, tint)
		_tri(st, row_b[i], row_a[i + 1], row_b[i + 1], outside, tint)


## The water rides a continuous, tilted stone bed. Its front breaks back into
## the cliff behind the falling sheet. Cross ribs and seams are in metres.
static func _sill(st: SurfaceTool, sheet: MeshInstance3D, facing: Vector2, bottom: float) -> void:
	var arrays := sheet.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var width := 0
	while width < uv.size() and is_zero_approx(uv[width].y):
		width += 1
	var forward := Vector3(facing.x, 0.0, facing.y)
	var side := Vector3(-forward.z, 0.0, forward.x)
	var deck: Array[PackedVector3Array] = []
	for j in ROWS + 1:
		var row := PackedVector3Array()
		var k := 0 if j == 0 else vertices.size() - width * (ROWS + 1 - j)
		for i in width:
			var p := vertices[k+i] - Vector3.UP * 0.092 - forward * 0.084
			row.append(p + side * (float(i) / (width - 1) - 0.5) * 0.29)
		if j > 0:
			_course(st, deck.back(), row, Vector3.UP, Color(0.35,0.42,0.40))
		deck.append(row)
	var ledge: PackedVector3Array = deck[0]
	var last := ledge
	var corners := [PackedVector3Array(),PackedVector3Array()]
	for step in 6:
		var row := PackedVector3Array()
		for i in width:
			var p := ledge[i]
			var chip := 0.1 * sin(p.x * 3.7 + step) + 0.035 * cos(p.z * 4.7)
			var cut := [0.045, -0.04, -0.35, -0.26, -0.6, -0.33][step] as float
			var t := [0.036, 0.17, 0.32, 0.35, 0.61, 1.0][step] as float
			p += forward * (cut + chip * 0.62)
			p.y = lerpf(p.y, bottom - 1.4, t) + chip
			row.append(p)
		var shade := 0.35 if step == 2 or step == 5 else (0.57 if step == 0 else 0.45)
		_course(st, last, row, forward, Color(shade * 0.88,shade * 0.94,shade))
		corners[0].append(row[0])
		corners[1].append(row[-1])
		last = row
	for end in 2:
		var idx := 0 if end == 0 else -1
		var normal := -side if end == 0 else side
		var prev := PackedVector3Array()
		for row: PackedVector3Array in deck:
			prev.append(row[idx])
		for corner: Vector3 in corners[end]:
			var next := PackedVector3Array()
			for j in ROWS + 1:
				next.append(corner + deck[j][idx] - ledge[idx])
			_course(st, prev, next, normal, Color(0.53,0.54,0.47))
			prev = next


static func _stones(st: SurfaceTool, center: Vector2, facing: Vector2, base: float,
		top: float, rocks: Array) -> void:
	var across := Vector2(-facing.y, facing.x)
	# Across, along, crest offset, x and z radii, rotation and stone variant.
	for spec: Array in rocks:
		var p := center + across * float(spec[0]) + facing * float(spec[1])
		var height := top + float(spec[2]) - base
		var scale := Vector3(float(spec[3]), height, float(spec[4]))
		var xf := Transform3D(Basis(Vector3.UP, float(spec[5])) * Basis.from_scale(scale), Vector3(p.x, base, p.y))
		st.append_from(Banks.granite_mesh(int(spec[6])), 0, xf)


static func shelf(owner: Node3D, items: Array, center: Vector2, facing: Vector2, count: int,
		top: float, bottom: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in count:
		_sill(st, owner.get_node("Waterfall%d" % i), facing, bottom)
	st.index()
	st.generate_tangents()
	# The main pillars are embedded below the level of the pool.
	_stones(st, center, facing, bottom - 1.75, top, [
		[-2.46,-1.16,0.40,1.09,0.94,0.47,2], [2.97,-1.28,-0.19,0.95,1.18,0.15,1],
		[-1.03,-0.93,0.34,0.44,0.89,0.18,1], [1.31,-0.65,-0.10,0.36,0.78,0.28,2],
		[2.37,-1.82,0.21,0.97,0.98,0.43,0], [-2.98,-0.79,-1.35,0.76,0.84,0.15,0]])
	# Short, broken seams frame the source and divide the streams at the lip.
	_stones(st, center, facing, top - 1.46, top, [
		[1.36,0.04,0.31,0.34,0.48,2.75,2], [1.22,0.18,-0.04,0.21,0.26,0.12,0],
		[-1.39,-0.08,0.38,0.44,0.49,-0.75,0], [-1.49,0.13,0.07,0.38,0.33,1.84,1],
		[-2.27,0.13,-0.04,0.53,0.44,1.78,1], [2.79,0.08,-0.26,0.63,0.78,1.11,2],
		[2.01,-1.39,1.18,0.92,0.86,0.94,0], [2.35,-0.72,0.27,0.42,0.81,2.32,2],
		[-1.76,-1.7,0.96,0.88,0.73,-1.26,1], [-1.09,-1.31,0.69,0.54,0.74,1.17,0]])
	var mesh := st.commit()
	mesh.surface_set_material(0, Banks.granite_material())
	var ledge := MeshInstance3D.new()
	ledge.name = "WaterfallLedge"
	ledge.mesh = mesh
	owner.add_child(ledge)
	items.append({"node": ledge, "center": center, "radius": 4.2})


## A single instanced set per plunge point. The vertex shader evaluates the
## flight, so no transforms, timers or particle nodes are updated on the CPU.
static func spray(owner: Node3D, items: Array, p: Vector2, level: float, lower: bool) -> void:
	var mobile := RenderingServer.get_current_rendering_method() == "mobile"
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = QuadMesh.new()
	mm.instance_count = (32 if lower else 48) if mobile else (72 if lower else 96)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3617 if lower else 3533
	var along := Vector3(-0.9524,0,0.3048) if lower else Vector3(-0.7071,0,0.7071)
	var front := Vector3(along.z,0,-along.x)
	for i in mm.instance_count:
		var offset := along * rng.randf_range(-1.82,1.82) + front * rng.randf_range(0.11,0.6)
		mm.set_instance_transform(i,Transform3D(Basis.IDENTITY,offset))
		mm.set_instance_custom_data(i,Color(rng.randf(),rng.randf(),rng.randf(),rng.randf()))
	mm.custom_aabb = AABB(Vector3(-4.8,-0.25,-4.8), Vector3(9.6,2.65,9.6))
	var node := MultiMeshInstance3D.new()
	node.name = "TailDroplets" if lower else "PoolDroplets"
	node.multimesh = mm
	node.position = Vector3(p.x,level,p.y)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = SPRAY
	mat.render_priority = 4
	node.material_override = mat
	owner.add_child(node)
	items.append({"node": node, "center": p, "radius": 4.6})
