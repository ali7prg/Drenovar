extends RefCounted
## Build 1035, beasts visible in fights (task #13). The owner (2026-12-13): «животные Тенерис, они стоят там между
## деревьями, и их не видно, когда идет драка». In Viking Rise the beast stands on open ground and the whole fight is
## in plain view.
##
## A glade round every city beast's lair: RADIUS metres round its lair line — its home and its whole patrol, where a
## hunt meets it (the server freezes the beast where it stood when the hunt was sent) — has no tree, log, rock or
## understory of any layer: the forest layer (forest_world.gd: resource trees by their planned spot, the plan's
## trees, the understory with its rocks and fallen trunks, stumps), the 1021 forest (landscape.gd: its trees, its
## understory and meadow rocks), and the solids (field_rules.gd, march_lanes.gd) — the same rule as the server's
## (drenovar-server v6 beast-glades.mjs, solids.mjs citySolids), like the meadow band. Lairs move (gate-lairs.mjs,
## river-1035.mjs, a new town hall level): the rule follows the encounters of the state the device draws, the server
## the encounters it stores — the same records. Resource trees stay in the game data; a tree in a glade is not drawn,
## offered for felling or solid while the glade is there.
##
## RADIUS: the crowd of the largest hunt (24 figures, riders on its outer rings) round Tenerys III reaches 8.0–8.8 m
## from the beast (engage_plan `clear`), plus a crown overhanging it (an evergreen's ≈ 2.5 m, ≈ 3 m with the trunk's
## margin). Trees beyond it that still stand between the camera and the fight are drawn faded while it is on
## (beast_fight_fade.gd).

const RADIUS := 12.0

## The lair lines of the city now drawn: Array of PackedVector2Array (home first, then the patrol).
static var lines: Array = []
static var key := ""
## Off only for QA comparisons (qa_beasts_visible_1035.gd --no-glades): no glade, no fade for the fight.
static var enabled := true


## The lair lines of these encounters (city beasts): [home ?? position, ...patrol] — the server's field.mjs lairs().
static func lines_of(encounters: Array) -> Array:
	var out: Array = []
	for e in encounters:
		if not (e is Dictionary) or str(e.get("map", "city")) != "city":
			continue
		var line := PackedVector2Array()
		var home: Variant = e.get("home")
		if not (home is Dictionary):
			home = e.get("position")
		if home is Dictionary:
			line.append(Vector2(float(home.get("x", 0.0)), float(home.get("z", 0.0))))
		var patrol: Variant = e.get("patrol")
		if patrol is Array:
			for q in patrol:
				if q is Dictionary:
					line.append(Vector2(float(q.get("x", 0.0)), float(q.get("z", 0.0))))
		if not line.is_empty():
			out.append(line)
	return out


static func signature_of(glades: Array) -> String:
	var parts := PackedStringArray()
	for line: PackedVector2Array in glades:
		var row := PackedStringArray()
		for q in line:
			row.append("%.2f,%.2f" % [q.x, q.y])
		parts.append(";".join(row))
	parts.sort()
	return "|".join(parts)


## Takes the lairs of the state the city draws (landscape.gd present_city hook). True when they changed.
static func take(state: Dictionary) -> bool:
	var next := lines_of(state.get("encounters", [])) if enabled else []
	var next_key := signature_of(next)
	if next_key == key:
		return false
	lines = next
	key = next_key
	return true


## p lies in a glade (within RADIUS + margin of a lair line; margin up to GRID_MARGIN).
static func covers(p: Vector2, margin := 0.0, glades: Array = lines) -> bool:
	if glades.is_empty():
		return false
	var candidates: Variant = _grid_for(glades).get(Vector2i(floori(p.x / GRID), floori(p.y / GRID)))
	if candidates == null:
		return false
	var reach := RADIUS + margin
	var reach2 := reach * reach
	for index: int in candidates:
		var line: PackedVector2Array = glades[index]
		if line.size() == 1:
			if p.distance_squared_to(line[0]) < reach2:
				return true
			continue
		for i in range(1, line.size()):
			var a := line[i - 1]
			var b := line[i]
			var near := a if a.distance_squared_to(b) < 0.000001 else Geometry2D.get_closest_point_to_segment(p, a, b)
			if p.distance_squared_to(near) < reach2:
				return true
	return false


## The lines that can cover each GRID cell (their box grown by RADIUS + GRID_MARGIN), made once per set of lines:
## an item far from every lair is one dictionary lookup (the forest build tests thousands).
const GRID := 8.0
const GRID_MARGIN := 4.0
static var _grid: Dictionary = {}
static var _grid_of: Array = []


static func _grid_for(glades: Array) -> Dictionary:
	if is_same(glades, _grid_of):
		return _grid
	_grid_of = glades
	_grid = {}
	for index in glades.size():
		var line: PackedVector2Array = glades[index]
		if line.is_empty():
			continue
		var lo := line[0]
		var hi := line[0]
		for q in line:
			lo = lo.min(q)
			hi = hi.max(q)
		var grow := Vector2.ONE * (RADIUS + GRID_MARGIN)
		lo -= grow
		hi += grow
		for cz in range(floori(lo.y / GRID), floori(hi.y / GRID) + 1):
			for cx in range(floori(lo.x / GRID), floori(hi.x / GRID) + 1):
				var cell := Vector2i(cx, cz)
				if not _grid.has(cell):
					_grid[cell] = PackedInt32Array()
				var list: PackedInt32Array = _grid[cell]
				list.append(index)
				_grid[cell] = list
	return _grid


## The world map (task #13): a glade round every creature site (the server's world62.mjs worldCreatureSites, both ends of
## its patrol), the shared table's `glades` [[ax, az, bx, bz, r], …] (godot/tools/world-solids-1035.mjs, which leaves
## the same items out of the solids): no tree, no solid thing (rocks, the mountain models, logs, stumps, fences, ruins)
## and no bush of `glade_kinds` there (landscape.gd build_world_scenery hook).
static var _world_glades: Array = []
static var _world_kinds: Dictionary = {}
static var _world_from: Dictionary = {}
static var _world_grid: Dictionary = {}


static func world_covers(item: Dictionary, spec: Dictionary, table: Dictionary) -> bool:
	if not enabled:
		return false
	if not is_same(table, _world_from):
		_world_from = table
		_world_glades = table.get("glades", [])
		_world_kinds = {}
		for k in table.get("glade_kinds", []):
			_world_kinds[String(k)] = true
		_world_grid = {}
		for index in _world_glades.size():
			var g: Array = _world_glades[index]
			var r := float(g[4])
			for cz in range(floori((minf(float(g[1]), float(g[3])) - r) / GRID), floori((maxf(float(g[1]), float(g[3])) + r) / GRID) + 1):
				for cx in range(floori((minf(float(g[0]), float(g[2])) - r) / GRID), floori((maxf(float(g[0]), float(g[2])) + r) / GRID) + 1):
					var cell := Vector2i(cx, cz)
					if not _world_grid.has(cell):
						_world_grid[cell] = PackedInt32Array()
					var list: PackedInt32Array = _world_grid[cell]
					list.append(index)
					_world_grid[cell] = list
	if not (bool(spec.get("tree", false)) or _world_kinds.has(String(item.get("id", "")))):
		return false
	var p := Vector2(float(item.x), float(item.z))
	var candidates: Variant = _world_grid.get(Vector2i(floori(p.x / GRID), floori(p.y / GRID)))
	if candidates == null:
		return false
	for index: int in candidates:
		var g: Array = _world_glades[index]
		var a := Vector2(float(g[0]), float(g[1]))
		var b := Vector2(float(g[2]), float(g[3]))
		var near := a if a.distance_squared_to(b) < 0.000001 else Geometry2D.get_closest_point_to_segment(p, a, b)
		if p.distance_to(near) < float(g[4]):
			return true
	return false


## Round 10 (task #13 review): the known land round the lairs — drenovar-server v6 lair-room.mjs lairFogCells. From
## Town Hall III the town fills the guaranteed known square ([-56, 56]², the adventure's first explored cells) and
## its wall stands 0–8 m from the clouds: no lair beyond it had its fight 6 m inside them (the army queued into the
## fog). The fog cells (forest_fog.gd layout: 4 m from -112, 56 × 56, bit row * 56 + column) whose centre lies within
## FOG_R of a city beast's lair line are clear: the forest layer shows them (forest_world.gd apply_adventure) and
## the field march counts them as seen (field_rules.gd set_lairs), as the server does (field.mjs fieldSeenBytes).
## Computed from the encounter records in double precision, step for step as the server does: the same cells.
## FOG_R: a soldier stands ≤ 9 m from the beast and ≥ 6 m inside the clear land; the cloud's alpha over a figure is
## the coverage where its view ray lands (≤ 2.6 m beyond a soldier's head, toward −X −Z).
const FOG_R := 20.0
const FOG_MIN := -112.0
const FOG_CELL := 4.0
const FOG_SIDE := 56
const FOG_BYTES := 392


## The fog bits (FOG_BYTES, forest_fog.gd order) clear round these encounters' lairs; empty when there is none.
## (Kept for the last lairs seen: the forest layer and the field march ask on every state, the lairs rarely move.)
static var _fog_key := ""
static var _fog_bits := PackedByteArray()


static func fog_bits_of(encounters: Array) -> PackedByteArray:
	if not enabled:
		return PackedByteArray()
	var parts := PackedStringArray()
	for e in encounters:
		if e is Dictionary:
			parts.append("%s;%s;%s;%s" % [e.get("map", "city"), e.get("home"), e.get("position") if not (e.get("home") is Dictionary) else "", e.get("patrol")])
	var key := "|".join(parts)
	if key != _fog_key:
		_fog_bits = _fog_bits_of(encounters)
		_fog_key = key
	return _fog_bits.duplicate()


static func _fog_bits_of(encounters: Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	var any := false
	for e in encounters:
		if not (e is Dictionary) or str(e.get("map", "city")) != "city":
			continue
		var xs := PackedFloat64Array()
		var zs := PackedFloat64Array()
		var home: Variant = e.get("home")
		if not (home is Dictionary):
			home = e.get("position")
		var points: Array = [home]
		var patrol: Variant = e.get("patrol")
		if patrol is Array:
			points.append_array(patrol)
		for q: Variant in points:
			if q is Dictionary and q.get("x") != null and q.get("z") != null:
				xs.append(float(q.x))
				zs.append(float(q.z))
		if xs.is_empty():
			continue
		if not any:
			bytes.resize(FOG_BYTES)
			any = true
		var lo_x := xs[0]
		var hi_x := xs[0]
		var lo_z := zs[0]
		var hi_z := zs[0]
		for i in xs.size():
			lo_x = minf(lo_x, xs[i])
			hi_x = maxf(hi_x, xs[i])
			lo_z = minf(lo_z, zs[i])
			hi_z = maxf(hi_z, zs[i])
		var c0 := maxi(0, floori((lo_x - FOG_R - FOG_MIN) / FOG_CELL))
		var c1 := mini(FOG_SIDE - 1, floori((hi_x + FOG_R - FOG_MIN) / FOG_CELL))
		var r0 := maxi(0, floori((lo_z - FOG_R - FOG_MIN) / FOG_CELL))
		var r1 := mini(FOG_SIDE - 1, floori((hi_z + FOG_R - FOG_MIN) / FOG_CELL))
		for r in range(r0, r1 + 1):
			for c in range(c0, c1 + 1):
				var x := FOG_MIN + c * FOG_CELL + FOG_CELL / 2.0
				var z := FOG_MIN + r * FOG_CELL + FOG_CELL / 2.0
				var d := INF
				if xs.size() == 1:
					d = sqrt((x - xs[0]) * (x - xs[0]) + (z - zs[0]) * (z - zs[0]))
				for i in range(1, xs.size()):
					var ax := xs[i - 1]
					var az := zs[i - 1]
					var dx := xs[i] - ax
					var dz := zs[i] - az
					var l := dx * dx + dz * dz
					var t := clampf(((x - ax) * dx + (z - az) * dz) / l, 0.0, 1.0) if l > 0.0 else 0.0
					var ex := x - ax - dx * t
					var ez := z - az - dz * t
					d = minf(d, sqrt(ex * ex + ez * ez))
				if d < FOG_R:
					var bit := r * FOG_SIDE + c
					bytes[bit >> 3] |= 1 << (bit & 7)
	return bytes


## ORs the lair fog bits into a fog bitset of the same layout (in place).
static func add_fog(bits: PackedByteArray, lair_bits: PackedByteArray) -> void:
	if lair_bits.size() != FOG_BYTES or bits.size() != FOG_BYTES:
		return
	for i in FOG_BYTES:
		bits[i] = bits[i] | lair_bits[i]
