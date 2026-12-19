extends RefCounted
## Unit shapes for the instanced I–V ramparts. Baked once in memory, shared by
## all segments and mapped in metres by the same triplanar surfaces as the gate.
## Local X runs along the wall, Z towards the yard, Y up.
static var shapes := {}

var positions := PackedVector3Array()
var normals := PackedVector3Array()
var colours := PackedColorArray()
var indices := PackedInt32Array()

# The source vertices run counterclockwise viewed from outside. Emit Godot's
# clockwise winding and split at the crisp edges of boards and laps.
func face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, shade := Color.WHITE) -> void:
	var start := positions.size()
	var n := (b - a).cross(c - a).normalized()
	for v: Vector3 in [a, b, c, d]:
		positions.append(v)
		normals.append(n)
		colours.append(shade)
	indices.append_array(PackedInt32Array([start, start + 2, start + 1]))
	if d != c:
		indices.append_array(PackedInt32Array([start, start + 3, start + 2]))

# The second index list drops subpixel lips and grooves on the overview.
# Let Godot's normal mesh LOD threshold select it, including mobile and previews.
func finish(lod_start := 0, error := 0.0) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colours
	var lods := {}
	arrays[Mesh.ARRAY_INDEX] = indices if lod_start == 0 else indices.slice(0, lod_start)
	if lod_start > 0:
		lods[error] = indices.slice(lod_start)
	var result := ArrayMesh.new()
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	positions = PackedVector3Array()
	normals = PackedVector3Array()
	colours = PackedColorArray()
	indices = PackedInt32Array()
	return result

# Keep the same unit AABB as the route box. A narrow earth ridge continues
# along the rail fence, widening into trampled pads beneath the braced posts.
func bank(pad: bool) -> ArrayMesh:
	if pad:
		return fence_pad()
	# Ground rises at the post and dips between uprights. The rails are
	# attached to the posts, leaving daylight below the lowest rail.
	var last := []
	var profile := [
		Vector2(-0.50, 0.477), Vector2(-0.443, 0.50), Vector2(-0.31, 0.408),
		Vector2(-0.04, 0.375), Vector2(0.21, 0.39), Vector2(0.5, 0.477)
	]
	for p: Vector2 in profile:
		var top := p.y
		var edge := 0.29
		var points := [
			Vector3(p.x, -0.5, 0.5), Vector3(p.x, edge, 0.5),
			Vector3(p.x, top, 0.09), Vector3(p.x, top, -0.09),
			Vector3(p.x, edge, -0.5), Vector3(p.x, -0.5, -0.5)
		]
		if last.is_empty():
			face(points[5], points[0], points[1], points[4])
			face(points[4], points[1], points[2], points[3])
		else:
			for i in 5:
				face(last[i], points[i], points[i + 1], last[i + 1])
		last = points
	face(last[0], last[5], last[4], last[1])
	face(last[1], last[4], last[3], last[2])
	return finish()

# A soft berm, widening at each pair of braced posts. The level cap
# spans the two lower logs. The old unit extent still controls paths.
func fence_pad() -> ArrayMesh:
	var loop := [
		Vector2(-0.33, 0.48), Vector2(0.04, 0.50), Vector2(0.32, 0.47),
		Vector2(0.47, 0.33), Vector2(0.5, -0.12), Vector2(0.48, -0.33),
		Vector2(0.35, -0.46), Vector2(0.07, -0.50), Vector2(-0.36, -0.47),
		Vector2(-0.49, -0.31), Vector2(-0.5, 0.06), Vector2(-0.46, 0.34)
	]
	var centre := Vector3.UP * 0.5
	for i in loop.size():
		var p: Vector2 = loop[i]
		var q: Vector2 = loop[(i + 1) % loop.size()]
		var a := Vector3(p.x, -0.5, p.y)
		var b := Vector3(q.x, -0.5, q.y)
		var l := Vector3(p.x, 0.218 + 0.022 * (i % 3), p.y)
		var r := Vector3(q.x, 0.218 + 0.022 * ((i + 1) % 3), q.y)
		var u := Vector3(p.x * 0.815, 0.5, p.y * 0.825)
		var v := Vector3(q.x * 0.815, 0.5, q.y * 0.825)
		face(a, b, r, l)
		face(l, r, v, u)
		face(u, v, centre, centre)
	return finish()

# The bottom of each footing is buried. Use the same unit bounds the
# navigation code reads from BoxMesh, and shade the joint at ground level
# without a transparent overlay or coplanar geometry.
func plinth() -> ArrayMesh:
	var a := Vector3(-0.5, -0.5, 0.5)
	for side in 4:
		var b := Vector3(a.z, a.y, -a.x)
		var join := Color(0.17, 0.19, 0.13)
		face(a, b, b + Vector3.UP, a + Vector3.UP, join)
		colours[-1] = Color(0.73, 0.71, 0.62)
		colours[-2] = colours[-1]
		a = b
	var u := a + Vector3.UP
	face(u, u + Vector3.RIGHT, u + Vector3(1, 0, -1), u + Vector3.FORWARD, Color(0.67, 0.64, 0.59))
	return finish()

# The secondary gates stay open. The arch springs above the cart clearance.
# The voussoirs wrap into the soffit, with an unbroken barrel between faces.
func postern() -> ArrayMesh:
	const BLOCKS := 11
	var stone := Color.WHITE
	for i in BLOCKS:
		var a := PI * i / BLOCKS
		var b := PI * (i + 1) / BLOCKS
		var u := Vector3(-0.42 * cos(a), 0.62 * sin(a) - 0.5, 0.0)
		var v := Vector3(-0.42 * cos(b), 0.62 * sin(b) - 0.5, 0.0)
		var l := Vector3(-0.5 * cos(a), 0.81 * sin(a) - 0.5, 0.0)
		var r := Vector3(-0.5 * cos(b), 0.81 * sin(b) - 0.5, 0.0)
		var top_l := Vector3(l.x, 0.5, 0.0)
		var top_r := Vector3(r.x, 0.5, 0.0)
		var z := Vector3.BACK * 0.5
		var key := i == (BLOCKS >> 1)
		var shade := 0.84 + 0.15 * fposmod(i * 0.63, 1.0)
		var rim := Color(shade, shade * 0.98, shade * 0.92) if not key else stone
		var face_z := z * 1.07
		var fill := Color(0.68, 0.67, 0.64)
		face(l + z, r + z, top_r + z, top_l + z, fill)
		face(r - z, l - z, top_l - z, top_r - z, fill)
		face(u + face_z, v + face_z, r + face_z, l + face_z, rim)
		face(v - face_z, u - face_z, l - face_z, r - face_z, rim)
		face(l + face_z, r + face_z, r + z, l + z, rim)
		face(r - face_z, l - face_z, l - z, r - z, rim)
		face(u - face_z, v - face_z, v + face_z, u + face_z, Color(0.55, 0.51, 0.46))
	return finish()

# A battered base catches natural light at the foot of the wall. Wall bays
# meet along X at full length, while towers have dressed, bevelled corners.
# The foot remains narrower than the route box at all levels.
func masonry(tower: bool) -> ArrayMesh:
	var rim := PackedVector2Array([
		Vector2(-0.45, 0.5), Vector2(0.45, 0.5),
		Vector2(0.5, 0.45), Vector2(0.5, -0.45),
		Vector2(0.45, -0.5), Vector2(-0.45, -0.5),
		Vector2(-0.5, -0.45), Vector2(-0.5, 0.45)
	]) if tower else PackedVector2Array([
		Vector2(-0.5, 0.5), Vector2(0.5, 0.5),
		Vector2(0.5, -0.5), Vector2(-0.5, -0.5)
	])
	var batter := Vector3(1.07, 0, 1.07) if tower else Vector3(1.0, 0, 1.18)
	var toe := Color(0.29, 0.28, 0.20)
	var under_eave := Color(0.72, 0.67, 0.60)
	for side in rim.size():
		var a := rim[side]
		var b := rim[(side + 1) % rim.size()]
		var u := Vector3(a.x, -0.34, a.y)
		var v := Vector3(b.x, -0.34, b.y)
		var edge := Color(0.94, 0.93, 0.91) if tower and side % 2 == 1 else Color.WHITE
		face(u * batter + Vector3.DOWN * 0.5, v * batter + Vector3.DOWN * 0.5, v, u, toe)
		# MultiMesh stretches a unit wall vertically. Keep its sloped
		# foot on the same triplanar projection as the upright courses.
		var normal := normals[-1]
		normal.y *= 0.19 if tower else 0.08
		normal = normal.normalized()
		for corner in 4:
			normals[-1 - corner] = normal
		colours[-1] = edge
		colours[-2] = edge
		face(u, v, v + Vector3.UP * 0.84, u + Vector3.UP * 0.84, edge)
		colours[-1] = under_eave
		colours[-2] = under_eave
	# The tower deck closes the keep. The curtain may end under a gate wing.
	if not tower:
		face(Vector3(-0.5, 0.5, 0.5), Vector3(0.5, 0.5, 0.5), Vector3(0.5, 0.5, -0.5), Vector3(-0.5, 0.5, -0.5))
	return finish()

# The cut ends are in shade and the next course covers the upper edge.
# Splitting rows here lets the joints follow a bend or a hip; a world-space
# grid would turn diagonally across half the roof slopes.
func shingles(l: Vector3, r: Vector3, u: Vector3, v: Vector3, lip: Vector3, count: int, row: int, on_gallery := false) -> void:
	var line := Color(0.265, 0.215, 0.179)
	for i in count:
		var start := float(i) / count
		var end := float(i + 1) / count
		var a := l.lerp(r, start)
		var b := l.lerp(r, end)
		var c := u.lerp(v, end)
		var d := u.lerp(v, start)
		var light := fposmod(i * 0.4247 + row * 0.7261 + sin((row + 2) * (i + 7) * 3.4701), 1.0)
		var tone := 0.69 + 0.38 * light
		var tint := Color(tone, tone * (1.0 + 0.024 * light), tone * (1.0 + 0.078 * light))
		if on_gallery:
			tint *= Color(0.828, 0.842, 0.89)
		var rise := lip * (0.90 + light * 0.25)
		face(a, b, b + rise, a + rise, line)
		var bevel := a.lerp(b, 0.086)
		var back := d.lerp(c, 0.086)
		face(a + rise, bevel + rise, back, d, Color(0.34, 0.27, 0.22))
		face(bevel + rise, b + rise, c, back, tint)
		# Contact under the next course.
		colours[-1] = tint * Color(0.56, 0.53, 0.50)
		colours[-2] = colours[-1]

# Shingles overlap in eight horizontal courses. The lower rows flatten
# slightly over the projecting eaves. A long ridge unifies both gate piers.
func hip_roof(long: bool) -> ArrayMesh:
	var split := 0
	for rows: int in [8, 3]:
		var a := Vector3(-0.5, 0.0, 0.5)
		for side in 4:
			var b := Vector3(a.z, 0.0, -a.x)
			for j in rows:
				var lo := float(j) / rows
				var hi := float(j + 1) / rows
				var l := rafter(a, lo, long)
				var r := rafter(b, lo, long)
				var u := rafter(a, hi, long)
				var v := rafter(b, hi, long)
				var lip := Vector3.UP * (0.042 if j == 0 else 0.024)
				if rows == 8:
					var density := 32.0 if long and side % 2 == 0 else 14.0
					shingles(l, r, u, v, lip, maxi(1, roundi(l.distance_to(r) * density)), j + side * 8)
				else:
					face(l, r, r + lip, l + lip, Color(0.43, 0.33, 0.27))
					face(l + lip, r + lip, v, u, Color(0.77, 0.74, 0.71))
				# Both returns of a timber hip cap sit on the roof planes.
				# Run all the way to the eave and finish under the finial.
				var west := Vector3(0, 0, -0.04 * signf(a.z))
				var east := Vector3(-signf(a.x) * (0.018 if long else 0.04), 0, 0)
				if side % 2 == 1:
					var tmp := east
					east = west
					west = tmp
				var heel := l + Vector3.UP * 0.068
				var crown := u + Vector3.UP * 0.068
				face(heel, l + east, u + east, crown, Color(1.12, 1.04, 0.83))
				face(l + west, heel, crown, u + west, Color(0.93, 0.84, 0.66))
			a = b
		face(Vector3(-0.5, 0, -0.5), Vector3(0.5, 0, -0.5), Vector3(0.5, 0, 0.5), Vector3(-0.5, 0, 0.5), Color(0.38, 0.29, 0.21))
		if rows == 8:
			split = indices.size()
	return finish(split, 0.042)

func rafter(foot: Vector3, t: float, long: bool) -> Vector3:
	var ridge_x := 0.302 * signf(foot.x) if long else 0.0
	return Vector3(lerpf(foot.x, ridge_x, t), t * (0.74 + 0.26 * t), foot.z * (1.0 - t))

# A dark iron socket with a chased brass bead and acorn-shaped cap.
func finial() -> ArrayMesh:
	var profile := [Vector2(0.26, -0.14), Vector2(0.18, 0.18), Vector2(0.078, 0.23), Vector2(0.078, 0.48), Vector2(0.145, 0.54), Vector2(0.17, 0.64), Vector2(0.13, 0.75), Vector2(0.07, 0.8), Vector2(0.0, 1.0)]
	var bronze := Color(0.92, 0.51, 0.135)
	var iron := Color(0.11, 0.074, 0.048)
	for side in 8:
		var a := Vector3.RIGHT.rotated(Vector3.UP, side * PI * 0.25)
		var b := Vector3.RIGHT.rotated(Vector3.UP, (side + 1) * PI * 0.25)
		for i in profile.size() - 1:
			var u: Vector2 = profile[i]
			var v: Vector2 = profile[i + 1]
			face(a * u.x + Vector3.UP * u.y, b * u.x + Vector3.UP * u.y,
				b * v.x + Vector3.UP * v.y, a * v.x + Vector3.UP * v.y, iron if i == 0 or i == 2 else bronze)
	return finish()

# One shingled bay of a lean-to above the covered walk. X end faces are
# buried in the adjacent bays or the tower that terminates the run.
func shed_roof() -> ArrayMesh:
	for row in 6:
		var a := Vector3(-0.5, 0.16, float(row) / 6.0 - 0.5)
		var b := a + Vector3.BACK / 6.0
		shingles(a + Vector3.RIGHT, a, b + Vector3.RIGHT, b, Vector3.UP * 0.28, 6 + row % 2, row, true)
		if row == 0:
			var lower := a + Vector3.DOWN * 0.66
			face(lower, a, a + Vector3.RIGHT, lower + Vector3.RIGHT, Color(0.42, 0.31, 0.24))
	var far := Vector3(-0.5, -0.5, 0.5)
	var near := far + Vector3.FORWARD
	face(near, near + Vector3.RIGHT, far + Vector3.RIGHT, far, Color(0.47, 0.37, 0.3))
	face(far + Vector3.DOWN * 2.0, far + Vector3(1, -2.0, 0), far + Vector3(1, 0.66, 0), far + Vector3.UP * 0.66, Color(0.63, 0.55, 0.43))
	var lod := indices.size()
	indices.append_array(indices.slice(lod - 12))
	var l := near + Vector3.UP
	var r := far + Vector3.UP * 0.66
	face(near, l, l + Vector3.RIGHT, near + Vector3.RIGHT, Color(0.65, 0.54, 0.42))
	face(l, r, r + Vector3.RIGHT, l + Vector3.RIGHT, Color(0.77, 0.74, 0.71))
	return finish(lod, 0.052)

# Plank walls and tower sides have alternating depths and tints. Both faces
# run continuously from sill to wall walk, even on sloping panels.
func boards(sides: int, count: int) -> ArrayMesh:
	var turn := Basis.IDENTITY
	for side in sides:
		for i in count:
			var groove := 0.04 if sides == 2 else 0.014
			var d := 0.5 if i % 2 == 0 else 0.5 - groove
			var lower_left := turn * Vector3(float(i) / count - 0.5, -0.5, d)
			var b := lower_left + turn.x / count
			var shade := 0.76 + 0.22 * fposmod(i * 0.632, 1.0)
			face(lower_left, b, b + Vector3.UP, lower_left + Vector3.UP, Color(shade, shade, shade))
			var lip := turn.z * (groove if i % 2 == 0 else -groove)
			face(b, b - lip, b - lip + Vector3.UP, b + Vector3.UP, Color(0.53, 0.47, 0.4))
			if sides == 2 and side == 0:
				var back := turn.z * (1.0 - groove)
				face(lower_left + Vector3.UP, b + Vector3.UP, b + Vector3.UP - back, lower_left + Vector3.UP - back)
		if sides == 2:
			var edge := turn * Vector3(0.5, -0.5, 0.5)
			var back := edge - turn.z
			face(edge, back, back + Vector3.UP, edge + Vector3.UP, Color(0.72, 0.69, 0.64))
		turn = turn.rotated(Vector3.UP, TAU / sides)
	var lod := indices.size()
	var a := Vector3(-0.5, -0.5, 0.5)
	for side in 4:
		var b := Vector3(a.z, a.y, -a.x)
		face(a, b, b + Vector3.UP, a + Vector3.UP, Color(0.84, 0.84, 0.84))
		a = b
	if sides == 2:
		var u := a + Vector3.UP
		face(u, u + Vector3.RIGHT, u + Vector3(1, 0, -1), u + Vector3.FORWARD)
	return finish(lod, 0.052)

# Folded, pointed blue cloth with a gold border and a cross. The colours are
# woven into a single mesh, so no coplanar trim flickers in the distance.
func pennon() -> ArrayMesh:
	var xs := [-0.5, -0.45, -0.32, -0.24, -0.12, -0.06, 0.0, 0.06, 0.12, 0.24, 0.32, 0.45, 0.5]
	var ys := [0.0, -0.04, -0.14, -0.21, -0.28, -0.32, -0.4, -0.44, -0.56, -0.63, -0.79, -0.83]
	var blue := Color(0.019, 0.073, 0.195)
	var gold := Color(0.6, 0.355, 0.10)
	# Each fold is straight along a vertical strip until the taper at -0.56.
	# Merge runs of the same colour there, preserving every heraldic edge.
	for i in xs.size() - 1:
		var start := 0
		var last := gold
		for j in ys.size() - 1:
			var hem := j == 0 or j == 10 or i == 0 or i == 11
			var stem := (i in [5, 6] and j >= 2 and j <= 8) or (j in [2, 8] and i in [4, 7])
			var arms := (j == 5 and i >= 2 and i <= 9) or (j in [4, 6] and i in [2, 9])
			var tint := gold if hem or stem or arms else blue
			if tint != last or j == 8:
				face(fold(xs[i], ys[start]), fold(xs[i], ys[j]), fold(xs[i + 1], ys[j]), fold(xs[i + 1], ys[start]), last)
				last = tint
				start = j
		face(fold(xs[i], ys[start]), fold(xs[i], ys[-1]), fold(xs[i + 1], ys[-1]), fold(xs[i + 1], ys[start]), last)
	return finish()

func fold(x: float, y: float) -> Vector3:
	return Vector3(x, y - maxf(0.0, -y - 0.56) * (1.0 - absf(x * 2.0)) * 0.65, 0.037 * cos(17.0 * x) * -y)

func library() -> Dictionary:
	if shapes.is_empty():
		shapes = {
			"bank": bank(false),
			"pad": bank(true),
			"plinth": plinth(),
			"postern": postern(),
			"curtain": masonry(false),
			"keep": masonry(true),
			"hip": hip_roof(false),
			"gate_hip": hip_roof(true),
			"finial": finial(),
			"shed": shed_roof(),
			"boards": boards(2, 6),
			"boarding": boards(4, 10),
			"pennon": pennon()
		}
	return shapes
