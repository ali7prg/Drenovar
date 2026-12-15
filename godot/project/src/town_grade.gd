extends RefCounted
## One permanent grade for all town plots. A wall, an upgrade or a relocated
## garrison must never lift a road or an actor. Coordinates stay in server XZ.
## The east edge follows the near bank. Neither the channel nor its far side
## is part of the settlement, even on the narrow legacy river.
const Shape = preload("res://src/river/river_shape.gd")
const LEVEL := 3.8
const RUN := 20.0
const BOUNDS := Rect2(-82.0, -73.0, 152.0, 150.0)


# The furthest dry corner of any triangle intersecting the water is
# 5.548 m from the surveyed bank. Keep the entire triangle untouched.
static func bank_weight(x: float, z: float) -> float:
	return smoothstep(5.6, 8.0, Shape.town_bank(z) - x) if x > z + 41.0 else 1.0


static func weight(x: float, z: float) -> float:
	if x <= -82.0 or x >= 70.0 or z <= -73.0 or z >= 77.0:
		return 0.0
	# A lower bound for centre_92 - width_92 - 8 avoids evaluating the
	# meanders on every street and foliage sample west of the river.
	var bank := 1.0
	if x > z + 41.0:
		bank = bank_weight(x, z)
		if bank <= 0.0:
			return 0.0
	# Rounded corners let the outer trails rise gradually to the glades.
	var dx := maxf(0.0, absf(x + 6.0) - 42.0)
	var dz := maxf(0.0, absf(z - 2.0) - 41.0)
	var d2 := dx * dx + dz * dz
	if d2 <= 196.0:
		return bank
	var outer := 1.0 - smoothstep(14.0, 14.0 + RUN, sqrt(d2))
	# Neighbouring forest glades keep their authored landing planes.
	if x < -60.0:
		if absf(z + 14.0) < 12.0:
			outer *= smoothstep(7.5, 12.0, Vector2(x + 80.0, z + 14.0).length())
		elif absf(z - 40.0) < 12.0:
			outer *= smoothstep(7.5, 12.0, Vector2(x + 86.0, z - 40.0).length())
		elif z > 62.0:
			outer *= smoothstep(7.5, 12.0, Vector2(x + 72.0, z - 74.0).length())
	if z > 75.0 and absf(x + 40.0) < 12.0:
		outer *= smoothstep(7.5, 12.0, Vector2(x + 40.0, z - 87.0).length())
	return bank * outer


static func project(x: float, z: float, y: float) -> float:
	return lerpf(y, LEVEL, weight(x, z))


static func surface(x: float, z: float) -> float:
	return project(x, z, Shape.surface(x, z))


const PAD_SOURCE := "drenovar_pad_source"
const TOE := 3.7
const TOP := 4.05


static func source_of(mesh: Mesh) -> Mesh:
	return mesh.get_meta(PAD_SOURCE) if mesh.has_meta(PAD_SOURCE) else mesh


static func pad_weight(x: float, z: float) -> float:
	return smoothstep(TOE, TOP, Shape.town_bank(z) - x) if x > z + 44.0 else 1.0


# A dry building corner can share a coarse triangle with the river. Add two
# edges to the final city tile so that levelling the corner never drags the
# waterline uphill. Clip once per shared edge, preserving the original grid
# indices, UV sets, tangents, colours and surface winding.
static func support_edges(arrays: Array, xf: Transform3D, area: Rect2) -> void:
	if area.end.x < area.position.y + 44.0 or arrays[Mesh.ARRAY_INDEX] == null:
		return
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var dist := PackedFloat32Array()
	dist.resize(vertices.size())
	var near := false
	for i in vertices.size():
		var p := xf * vertices[i]
		dist[i] = Shape.town_bank(p.z) - p.x
		if dist[i] >= TOE - 5.0 and dist[i] <= TOP + 5.0 and area.has_point(Vector2(p.x, p.z)):
			near = true
	if not near:
		return
	var margin := area.grow(2.5)
	for cut: float in [TOE, TOP]:
		var result := PackedInt32Array()
		var shared := {}
		for k in range(0, indices.size(), 3):
			var a := indices[k]
			var b := indices[k + 1]
			var c := indices[k + 2]
			var p := xf * vertices[a]
			if not margin.has_point(Vector2(p.x, p.z)) or minf(dist[a], minf(dist[b], dist[c])) >= cut or maxf(dist[a], maxf(dist[b], dist[c])) <= cut:
				result.append(a)
				result.append(b)
				result.append(c)
				continue
			var left := PackedInt32Array()
			var right := PackedInt32Array()
			for i in 3:
				var u := indices[k + i]
				var v := indices[k + (i + 1) % 3]
				if dist[u] <= cut:
					left.append(u)
				if dist[u] >= cut:
					right.append(u)
				if (dist[u] - cut) * (dist[v] - cut) < 0.0:
					var key := Vector2i(mini(u, v), maxi(u, v))
					if not shared.has(key):
						shared[key] = dist.size()
						var t := (cut - dist[u]) / (dist[v] - dist[u])
						# At the curved bank one linear step is only an estimate.
						for iteration in 3:
							var q := xf * vertices[u].lerp(vertices[v], t)
							t = clampf(t + (cut - (Shape.town_bank(q.z) - q.x)) / (dist[v] - dist[u]), 0.0, 1.0)
						_append_cut(arrays, u, v, t)
						dist.append(cut)
					left.append(shared[key])
					right.append(shared[key])
			for polygon in [left, right]:
				for j in range(1, polygon.size() - 1):
					result.append(polygon[0])
					result.append(polygon[j])
					result.append(polygon[j + 1])
		indices = result
	arrays[Mesh.ARRAY_INDEX] = indices


static func _append_cut(arrays: Array, u: int, v: int, t: float) -> void:
	for channel in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
		var values: Variant = arrays[channel]
		if values != null:
			values.append(values[u].lerp(values[v], t))
	if arrays[Mesh.ARRAY_TANGENT] != null:
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		for j in 4:
			tangents.append(lerpf(tangents[4 * u + j], tangents[4 * v + j], t))
