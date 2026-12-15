extends RefCounted
## Build 1035 «широкая река»: the city ground tiles (assets/city-ground/*.glb, baked with the v92 river)
## follow the server's river-1035 ground. Once, when the tiles are loaded (before the building pads and the
## forest layer read them):
##  * every vertex beyond the v92 river centre inside the widened reach moves to the new ground
##    (river_shape.gd surface(); the town side and the river outside the reach are untouched);
##  * both banks get the bank band: earth on the bank slope, a dark wet band just above the water and,
##    on the low far bank of the upper reach, a sandy beach (vertex colour × and the earth weight UV2.x);
##    the far bank's rise from that beach to the plateau is earthy too (no pale stone on the new slope).
##  * grade the settlement in the same pass, before forest tiles are read.
## Tiles beyond the river and town apron retain their original meshes.

const TownGrade = preload("res://src/town_grade.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const BAND := 8.0                 # m (x) from the bank line that the bank band can reach
const WET := Color(0.6, 0.57, 0.52)
const SAND := Color(0.98, 0.9, 0.74)


## Rewrites the tiles in place. Returns {tiles, moved, banded, ms}.
static func carve(tiles: Array) -> Dictionary:
	var started := Time.get_ticks_usec()
	var stats := {"tiles": 0, "moved": 0, "banded": 0}
	for part: Variant in tiles:
		if not is_instance_valid(part) or (part as MeshInstance3D).mesh == null:
			continue
		var tile: MeshInstance3D = part
		var xf: Transform3D = tile.global_transform if tile.is_inside_tree() else tile.transform
		var box: AABB = xf * tile.mesh.get_aabb()
		if not touches(box) and not TownGrade.BOUNDS.intersects(Rect2(box.position.x, box.position.z, box.size.x, box.size.z)):
			continue
		var rebuilt := carve_mesh(tile.mesh, xf, stats)
		if rebuilt != null:
			tile.mesh = rebuilt
			stats.tiles += 1
	stats.ms = snappedf((Time.get_ticks_usec() - started) / 1000.0, 0.1)
	return stats


## Whether the river (its bank band, or the widened reach) can touch this box.
static func touches(box: AABB) -> bool:
	var z := box.position.z
	while z <= box.end.z + 0.01:
		var lo := RiverShape.town_bank(z) - BAND
		var hi := RiverShape.center(z) + RiverShape.half_width(z) + 31.0
		if box.end.x >= lo and box.position.x <= hi:
			return true
		z += 4.0
	return false


static func carve_mesh(source: Mesh, xf: Transform3D, stats: Dictionary) -> ArrayMesh:
	var inverse := xf.affine_inverse()
	var out := ArrayMesh.new()
	var changed := false
	for surface in source.get_surface_count():
		var arrays: Array = source.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2] if arrays[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		if colors.is_empty():
			colors.resize(vertices.size())
			colors.fill(Color(1, 1, 1, 1))
		if uv2.is_empty():
			uv2.resize(vertices.size())
			uv2.fill(Vector2.ZERO)
		for k in vertices.size():
			var w := xf * vertices[k]
			var d := RiverShape.distance(w.x, w.z)
			var moved := false
			if RiverShape.reach(w.z) > 0.0 and w.x > RiverShape.center_92(w.z):
				var dy := RiverShape.surface(w.x, w.z) - RiverShape.surface_92(w.x, w.z)
				if absf(dy) > 0.0005:
					w.y += dy
					vertices[k] = inverse * w
					moved = true
					stats.moved += 1
					if not normals.is_empty():
						var e := 0.7
						var gx := (RiverShape.surface(w.x + e, w.z) - RiverShape.surface(w.x - e, w.z)) / (2.0 * e)
						var gz := (RiverShape.surface(w.x, w.z + e) - RiverShape.surface(w.x, w.z - e)) / (2.0 * e)
						normals[k] = (inverse.basis * Vector3(-gx, 1.0, -gz)).normalized()
			var weight := TownGrade.weight(w.x, w.z)
			if weight > 0.0:
				var natural := w.y
				w.y = lerpf(natural, TownGrade.LEVEL, weight)
				vertices[k] = inverse * w
				moved = true
				if not normals.is_empty():
					var n := Vector3.UP
					if weight < 1.0:
						# Gradient of the blended surface. Sampling the same field
						# on adjoining tiles keeps their shared normals continuous.
						const E := 0.7
						var gx := (TownGrade.surface(w.x + E, w.z) - TownGrade.surface(w.x - E, w.z)) / (2.0 * E)
						var gz := (TownGrade.surface(w.x, w.z + E) - TownGrade.surface(w.x, w.z - E)) / (2.0 * E)
						n = Vector3(-gx, 1.0, -gz).normalized()
					normals[k] = (inverse.basis * n).normalized()
			# the far bank's rise from the flood plain to the plateau: an earthy bank, not pale grass/stone
			var rise := RiverShape.bank_rise(w.x, w.z)
			if rise > 0.0 and d > BAND:
				uv2[k] = Vector2(maxf(uv2[k].x, rise * 0.8), uv2[k].y * (1.0 - 0.6 * rise))
				stats.banded += 1
				changed = true
				continue
			if d > BAND or d < -6.0:
				changed = changed or moved
				continue
			# the bank band (both banks): earth on the slope, wet and dark just above the water, sand on
			# the low far bank of the upper reach
			var above := w.y - RiverShape.WATER_LEVEL
			var far := w.x > RiverShape.center(w.z)
			var beach := RiverShape.plain_weight(w.z) if far else 0.0
			var earth := 1.0 - RiverShape.sm(2.6, 6.5, d)
			var wet := (1.0 - RiverShape.sm(0.12, 1.35, above)) * (1.0 - beach * 0.7)
			var c := colors[k]
			var tint := Color(1, 1, 1).lerp(WET, wet).lerp(SAND, beach * (1.0 - RiverShape.sm(3.5, 7.5, d)))
			colors[k] = Color(c.r * tint.r, c.g * tint.g, c.b * tint.b, c.a)
			uv2[k] = Vector2(maxf(maxf(uv2[k].x, earth * 0.92), rise * 0.8), uv2[k].y * (1.0 - 0.6 * rise))
			stats.banded += 1
			changed = true
		arrays[Mesh.ARRAY_VERTEX] = vertices
		if not normals.is_empty():
			arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV2] = uv2
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var material := source.surface_get_material(surface)
		if material != null:
			out.surface_set_material(surface, material)
	return out if changed else null
