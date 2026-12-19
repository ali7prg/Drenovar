extends "res://src/forest_rescue/world/forest_canopy.gd"
## Decoration of the distant ridges. No resource IDs, targets, collision
## shapes, reveal bits, actor logic or changes to the authored forest plan.
## Construct off the scene tree, then attach once beside the playable batches.

const Cards := preload("res://src/forest_rescue/world/forest_impostors.gd")
const Horizon := preload("res://src/forest_rescue/world/forest_horizon.gd")
const River := preload("res://src/river/river_shape.gd")
const INNER := 140.0
const GAP := 4.0
const BANK := 14.0
const SEED := 142093
var _views: Array[Dictionary] = []


func configure(source: Node3D, mesh_ids: Array) -> void:
	name = "DistantGroves"
	visible = false
	chunk_class = {"edge": "far"}
	impostors = source.impostors
	shadow_trees = source.shadow_trees
	for id in mesh_ids:
		var spec: Dictionary = source.meshes[id]
		register_mesh(spec.key, spec.lods, spec.tris, spec.kind, spec.radius, spec.height)
		if int(spec.kind) == KIND_TREE:
			_views.append(impostors.cell_info(spec.key) if impostors != null else {})


## Called only while detached. The kit resources are already registered. Use
## just their numeric dimensions and the copied atlas metadata on this worker.
func generate() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var stands := FastNoiseLite.new()
	stands.seed = SEED
	stands.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	stands.frequency = 0.032
	stands.fractal_octaves = 2
	var span := int(EXTENT / GAP)
	for j in range(-span, span):
		for i in range(-span, span):
			if maxf(absf(i + 0.5), absf(j + 0.5)) * GAP < INNER:
				continue
			var x := (i + rng.randf_range(0.13, 0.87)) * GAP
			var z := (j + rng.randf_range(0.13, 0.87)) * GAP
			if River.distance(x, z) <= BANK:
				continue
			var density := stands.get_noise_2d(x, z)
			if rng.randf() > 0.58 + 0.54 * density:
				if density < 0.0 and rng.randf() < 0.024:
					_rocks(Vector2(x, z), rng)
				continue
			var conifers := stands.get_noise_2d(x + 430.0, z - 90.0)
			var broadleaf := rng.randf() > 0.67 + conifers * 0.55
			var kind := (1 if rng.randf() < 0.45 else 2) if broadleaf else 0
			var size := rng.randf_range(6.8, 14.2)
			# Three stands of mature firs above the west oak shelf. Keep
			# the same planted slots and the same random stream elsewhere.
			if x < -INNER and x > -164.0 and z > -37.0 and z < 55.0:
				var weight := ridge_weight(Vector2(x, z))
				if weight > 0.18:
					kind = 0
					size = lerpf(size, 8.35 + 0.58 * size, weight)
			size *= 0.66 if kind == 1 else (0.87 if kind == 2 else 1.0)
			var spread := Cards.fir_spread(Vector2(x, z)) if kind == 0 else 1.0
			var yaw := (rng.randi() % Cards.YAWS) * TAU / Cards.YAWS
			var p := Vector3(x, Horizon.height(x, z) - 0.09, z)
			add_instance(kind, Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(spread, 1.0, spread) * size), p))
			if not _views[kind].is_empty():
				var card := Cards.card_transform(_views[kind], p, yaw, size, spread)
				add_impostor(card[0], card[1])


static func ridge_weight(p: Vector2) -> float:
	var d := minf(p.distance_squared_to(Vector2(-144.0, -18.0)), p.distance_squared_to(Vector2(-147.0, 7.0)))
	d = minf(d, p.distance_squared_to(Vector2(-144.0, 40.0)))
	return 1.0 - smoothstep(10.0, 136.0, d)


func _rocks(center: Vector2, rng: RandomNumberGenerator) -> void:
	var direction := Vector2.from_angle(rng.randf() * TAU)
	var rock_scale := rng.randf_range(0.52, 0.98)
	for i in 3:
		var q: Vector2 = center + direction * (rock_scale * [0.0, 3.9, -3.5][i])
		if maxf(absf(q.x), absf(q.y)) >= EXTENT or maxf(absf(q.x), absf(q.y)) < INNER or River.distance(q.x, q.y) <= BANK:
			continue
		var size := rock_scale if i == 0 else rock_scale * rng.randf_range(0.32, 0.63)
		var rotation_scale := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1, rng.randf_range(0.78, 1.23), 1) * size)
		add_instance(_views.size(), Transform3D(rotation_scale, Vector3(q.x, Horizon.height(q.x, q.y) - 0.19, q.y)))


## The outer layer never participates in the regular city/felling rebuild.
## Share its plain buffers across scene reloads, but each scene owns its GPU nodes.
func buffers_for_reuse() -> Dictionary:
	return {"chunks": cell_chunks, "low": cell_low, "high": cell_high, "meshes": cell_buffers, "cards": cell_impostor}


func use_buffers(buffers: Dictionary) -> void:
	cell_chunks = buffers.chunks
	cell_low = buffers.low
	cell_high = buffers.high
	cell_buffers = buffers.meshes
	cell_impostor = buffers.cards
