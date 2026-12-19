extends MultiMeshInstance3D
## The upper foliage of distant stands lost in the cloud layer. Only the
## fixed, public grove centres and dry ground are inputs. Neither actors nor
## tree IDs, quests, sight/exploration bits or a player's progress are read.
## One shadowless transparent batch. The fog texture clips both the foot of
## each stand and the ground on the camera ray through each crown.

const SHADER = preload("res://src/forest_rescue/world/forest_mist_crowns.gdshader")
const Cards = preload("res://src/forest_rescue/world/forest_impostors.gd")
const River = preload("res://src/river/river_shape.gd")
const SPECIES := ["tree:owner_evergreen:v1", "tree:owner_oak:v1", "tree:owner_leafy:v1"]
const LIMIT := 240
const INSIDE := 61.0
const OUTSIDE := 138.0
const SPACING := 18.0
const BANK := 4.0
var surface: ShaderMaterial


## Positions are in the same metres and orientation as the world forest.
## The small stands follow the major axis of each authored grove. A few
## taller firs reach past the rest of the foliage on the distant ridges.
static func stands(groves: Array) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3615731
	var result := []
	var occupied := {}
	# Reserve the first ring before filling in the high ridges. Otherwise
	# distant stands can exhaust the shared batch before a whole bank fits.
	var near_ring := []
	var far_ring := []
	for tree_group: Array in groves:
		var center := Vector2(tree_group[0], tree_group[1])
		var edge := maxf(absf(center.x), absf(center.y))
		if edge < INSIDE or edge > OUTSIDE or River.distance(center.x, center.y) < BANK:
			continue
		if edge <= 80.0:
			near_ring.append(tree_group)
		else:
			far_ring.append(tree_group)
	for tree_group: Array in near_ring + far_ring:
		var center := Vector2(tree_group[0], tree_group[1])
		var edge := maxf(absf(center.x), absf(center.y))
		var slot := Vector2i((center / SPACING).floor())
		var dense := false
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var nearby: Vector2 = occupied.get(slot + Vector2i(dx, dz), Vector2.INF)
				if center.distance_squared_to(nearby) < SPACING * SPACING:
					dense = true
		if dense:
			continue
		occupied[slot] = center
		var axis := Vector2.from_angle(deg_to_rad(float(tree_group[4])))
		var size := rng.randf_range(12.4, 15.8) + 1.8 * smoothstep(INSIDE, 104.0, edge)
		var firs := int(tree_group[5]) == 0 or (int(tree_group[5]) == 2 and rng.randf() < 0.62)
		var plants := rng.randi_range(2, 3) if firs else 2
		for i in plants:
			var q := center
			if i > 0:
				q += axis * (-1.0 if i == 2 else 1.0) * minf(float(tree_group[2]), rng.randf_range(4.1, 6.3))
				q += axis.orthogonal() * rng.randf_range(-1.9, 1.9)
				var radius := maxf(absf(q.x), absf(q.y))
				if radius < INSIDE or radius > OUTSIDE or River.distance(q.x, q.y) < BANK:
					continue
			var species := 0 if firs else 1
			if i > 0 and rng.randf() < 0.18:
				species = 2
			var height := size * (0.63 if species == 1 else 1.0)
			if i > 0:
				height *= rng.randf_range(0.69, 0.92)
			result.append([q, species, rng.randf() * TAU, height])
			if result.size() == LIMIT:
				return result
	return result


func configure(cards: Node, groves: Array, ground: Callable) -> bool:
	visible = false
	name = "MistCrowns"
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not cards.available or cards.material == null:
		return false
	var data := PackedFloat32Array()
	for tree: Array in stands(groves):
		var key: String = SPECIES[tree[1]]
		if not cards.has_impostor(key):
			continue
		var q: Vector2 = tree[0]
		var y: float = ground.call(q.x, q.y)
		if y < -0.1:
			continue
		var spread := Cards.fir_spread(q) if tree[1] == 0 else 1.0
		var card: Array = cards.instance_for(key, Vector3(q.x, y, q.y), tree[2], tree[3], spread)
		var b: Basis = card[0].basis
		var o: Vector3 = card[0].origin
		var root: Color = card[1]
		data.append_array(PackedFloat32Array([
			b.x.x, b.y.x, b.z.x, o.x, b.x.y, b.y.y, b.z.y, o.y, b.x.z, b.y.z, b.z.z, o.z,
			root.r, root.g, y, root.a]))
	if data.is_empty():
		return false
	surface = ShaderMaterial.new()
	surface.shader = SHADER
	surface.render_priority = 11   # just after the translucent fog shell
	surface.set_shader_parameter("atlas", cards.material.get_shader_parameter("atlas"))
	surface.set_shader_parameter("grid", cards.material.get_shader_parameter("grid"))
	material_override = surface
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = cards.quad
	multimesh.instance_count = data.size() >> 4
	multimesh.buffer = data
	return true
