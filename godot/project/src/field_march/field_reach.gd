extends RefCounted
## Build 1035 field march, round 5 (R5.1 «Сюда нет пути» before «Марш»): where a field army can walk, decided on
## the device exactly as the server decides it (drenovar-server v6/field-reach.mjs, wall-route.mjs reachOut /
## reachMove), from the same data, so the device knows before it offers «Марш» (or turns a dragged pin green)
## whether the server will find a way there, and the server finds one exactly then.
##
## The field lattice: 1 m cells over ±BOUND (229 x 229). A cell's clearance is the least of the static wet layer
## (water, cliffs, the field's edge: data/field_march/field_wet.json, the server's own file), the building plots
## and every disc of the field (field_rules.gd: live trees where they are drawn, the forest layer's trees, rocks,
## fallen trunks and landmarks), measured at the cell's centre and kept as a 32-bit float like the server's.
## For one route width (`need`: the narrow block's half width and a margin, field_block.gd) and one state of the
## land seen:
##  · an open cell keeps need + half a cell, lies `clear` beyond the wall line and is seen; open cells make
##    parts (8 neighbours);
##  · an end of a route (a gate's field point, a spot, the army itself) has its own cells: from its cell
##    through the cells within ENDS metres that are not in a solid, are seen and `clear` beyond the wall line
##    (or, by an end nearer the wall, no nearer than it less half a metre within clear - oe + 2 metres of it);
##    they touch the parts next to them;
##  · a new march reaches a spot when the spot's own cells reach a gate field point's own cells (through a part
##    both touch, or directly); a move goes round the outside the same way between the army and the spot, or
##    across the town between two different gates.
## A map costs a few hundred milliseconds of GDScript: field_march.gd builds it on a worker thread (build()
## touches nothing but its own arrays and the static wet layer) once per city state, fog, wall and route width,
## and keeps a few.

const N := 229
const BOUND := 114.0
const GRID := 1.0
const ENDS := 3.0
const WALL_SAMPLES := 144
const PLOT_HALF := 5.0
## The fog cells (fog.mjs FOG_SPEC): 4 m from -112, 56 x 56.
const FOG_MIN := -112.0
const FOG_CELL := 4.0
const FOG_SIDE := 56
const WET := "res://data/field_march/field_wet.json"

static var wet := PackedFloat32Array()

## Inputs (set before build()).
var key := ""
var need := 0.0
var clear := 5.0
var wall_cx := 0.0
var wall_cz := 0.0
var wall_radii := PackedFloat64Array()
var fog := PackedByteArray()
var plots := PackedFloat64Array()   # x, z pairs
var discs := PackedFloat64Array()   # x, z, r triples
## Outputs.
var dist := PackedFloat32Array()
var offs := PackedFloat64Array()
var seen := PackedByteArray()
var open := PackedByteArray()
var label := PackedInt32Array()
var parts := 0
var ready := false
var build_ms := 0.0


## The static wet layer (main thread, once): the server's bytes, each WET_STEP (0.05 m) a step, as 32-bit floats.
static func load_wet() -> bool:
	if not wet.is_empty():
		return true
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(WET)) if FileAccess.file_exists(WET) else null
	if not parsed is Dictionary or int(parsed.get("n", 0)) != N:
		return false
	var raw := Marshalls.base64_to_raw(str(parsed.data))
	if raw.size() != N * N:
		return false
	var step := float(parsed.get("step", 0.05))
	var out := PackedFloat32Array()
	out.resize(N * N)
	for i in N * N:
		out[i] = raw[i] * step
	wet = out
	return true


static func cell_x(i: int) -> float:
	return -BOUND + i * GRID


## The cell of a point (JS Math.round of (x + BOUND) / GRID; -1 off the lattice).
static func cell_of(x: float, z: float) -> int:
	var ix := int(floor((x + BOUND) / GRID + 0.5))
	var iz := int(floor((z + BOUND) / GRID + 0.5))
	if ix < 0 or iz < 0 or ix >= N or iz >= N:
		return -1
	return iz * N + ix


## The server's round(): Math.round(v * 100) / 100 (halves up).
static func round2(v: float) -> float:
	return floor(v * 100.0 + 0.5) / 100.0


## wall-route.mjs wallOffset with this plan (metres beyond the wall line; INF without a wall).
func wall_off(x: float, z: float) -> float:
	if wall_radii.size() != WALL_SAMPLES:
		return INF
	var angle := atan2(z - wall_cz, x - wall_cx)
	var f := fmod(fmod(angle, TAU) + TAU, TAU) / TAU * WALL_SAMPLES
	var i := int(floor(f)) % WALL_SAMPLES
	var r: float = wall_radii[i] + (wall_radii[(i + 1) % WALL_SAMPLES] - wall_radii[i]) * (f - floor(f))
	var dx := x - wall_cx
	var dz := z - wall_cz
	return sqrt(dx * dx + dz * dz) - r


func seen_at(x: float, z: float) -> bool:
	var c := int(floor((x - FOG_MIN) / FOG_CELL))
	var r := int(floor((z - FOG_MIN) / FOG_CELL))
	if c < 0 or r < 0 or c >= FOG_SIDE or r >= FOG_SIDE:
		return false
	var i := r * FOG_SIDE + c
	return fog.size() > (i >> 3) and (fog[i >> 3] & (1 << (i & 7))) != 0


## v6/field-reach.mjs seenDisc. A route keeps its column inside the seen
## cells, including an unseen corner between the cardinal directions.
static func seen_disc(bits: PackedByteArray, x: float, z: float, radius: float) -> bool:
	var x0 := floori((x - radius - FOG_MIN) / FOG_CELL)
	var x1 := floori((x + radius - FOG_MIN) / FOG_CELL)
	var z0 := floori((z - radius - FOG_MIN) / FOG_CELL)
	var z1 := floori((z + radius - FOG_MIN) / FOG_CELL)
	for j in range(z0, z1 + 1):
		var top := FOG_MIN + j * FOG_CELL
		var dz := maxf(maxf(top - z, 0.0), z - top - FOG_CELL)
		for i in range(x0, x1 + 1):
			var left := FOG_MIN + i * FOG_CELL
			var dx := maxf(maxf(left - x, 0.0), x - left - FOG_CELL)
			if dx * dx + dz * dz > radius * radius:
				continue
			var index := j * FOG_SIDE + i
			if i < 0 or i >= FOG_SIDE or j < 0 or j >= FOG_SIDE or (index >> 3) >= bits.size() or (bits[index >> 3] & (1 << (index & 7))) == 0:
				return false
	return true


## The map (any thread): clearances, offsets, seen cells, open cells and their parts.
func build() -> void:
	var started := Time.get_ticks_usec()
	dist = wet.duplicate()
	var margin := need + GRID * 0.5
	var reach := margin + 1.0
	# building plots: a 5 m square round each (solids.mjs lattice stamp)
	for k in range(0, plots.size(), 2):
		var qx := plots[k]
		var qz := plots[k + 1]
		_stamp(qx - PLOT_HALF - reach, qx + PLOT_HALF + reach, qz - PLOT_HALF - reach, qz + PLOT_HALF + reach, qx, qz, -1.0)
	for k in range(0, discs.size(), 3):
		var tx := discs[k]
		var tz := discs[k + 1]
		var tr := discs[k + 2]
		_stamp(tx - tr - reach, tx + tr + reach, tz - tr - reach, tz + tr + reach, tx, tz, tr)
	offs.resize(N * N)
	seen.resize(N * N)
	open.resize(N * N)
	# Half a diagonal cell covers every point between two open cells.
	var fog_radius := need + GRID * sqrt(0.5)
	for iz in N:
		var z := cell_x(iz)
		for ix in N:
			var x := cell_x(ix)
			var i := iz * N + ix
			offs[i] = wall_off(x, z)
			seen[i] = 1 if seen_at(x, z) and seen_disc(fog, x, z, fog_radius) else 0
			open[i] = 1 if dist[i] >= margin and offs[i] >= clear and seen[i] == 1 else 0
	label.resize(N * N)
	label.fill(0)
	var queue := PackedInt32Array()
	queue.resize(N * N)
	parts = 0
	for i in N * N:
		if open[i] == 0 or label[i] != 0:
			continue
		parts += 1
		var head := 0
		var tail := 0
		queue[tail] = i
		tail += 1
		label[i] = parts
		while head < tail:
			var c := queue[head]
			head += 1
			var cx := c % N
			var cz := c / N
			for dz in range(-1, 2):
				var z := cz + dz
				if z < 0 or z >= N:
					continue
				for dx in range(-1, 2):
					var x := cx + dx
					if (dx == 0 and dz == 0) or x < 0 or x >= N:
						continue
					var j := z * N + x
					if open[j] == 1 and label[j] == 0:
						label[j] = parts
						queue[tail] = j
						tail += 1
	build_ms = (Time.get_ticks_usec() - started) / 1000.0
	ready = true


## One plot (r < 0: its square) or disc stamped on the cells of a box: the least clearance kept (32-bit).
func _stamp(x0: float, x1: float, z0: float, z1: float, qx: float, qz: float, r: float) -> void:
	var ix0 := maxi(0, int(floor((x0 + BOUND) / GRID + 0.5)))
	var ix1 := mini(N - 1, int(floor((x1 + BOUND) / GRID + 0.5)))
	var iz0 := maxi(0, int(floor((z0 + BOUND) / GRID + 0.5)))
	var iz1 := mini(N - 1, int(floor((z1 + BOUND) / GRID + 0.5)))
	for iz in range(iz0, iz1 + 1):
		var z := cell_x(iz)
		for ix in range(ix0, ix1 + 1):
			var x := cell_x(ix)
			var d: float
			if r < 0.0:
				var ax := maxf(0.0, absf(x - qx) - PLOT_HALF)
				var az := maxf(0.0, absf(z - qz) - PLOT_HALF)
				d = sqrt(ax * ax + az * az)
			else:
				var dx := x - qx
				var dz := z - qz
				d = sqrt(dx * dx + dz * dz) - r
			var i := iz * N + ix
			if d < dist[i]:
				dist[i] = maxf(0.0, d)


## An end's own cells (field-reach.mjs endZone): {cells: PackedInt32Array, set: {cell: true}, touched: {part: true}}.
func zone(x: float, z: float) -> Dictionary:
	var out := {"cells": PackedInt32Array(), "set": {}, "touched": {}}
	var start := cell_of(x, z)
	if start < 0 or not seen_disc(fog, x, z, need + 0.1):
		return out
	var oe := wall_off(x, z)
	var inside := {}
	var sx := start % N
	var sz := start / N
	var k := ceili(ENDS / GRID) + 1
	for iz in range(maxi(0, sz - k), mini(N - 1, sz + k) + 1):
		for ix in range(maxi(0, sx - k), mini(N - 1, sx + k) + 1):
			var i := iz * N + ix
			var dx := cell_x(ix) - x
			var dz := cell_x(iz) - z
			var d := sqrt(dx * dx + dz * dz)
			if d <= ENDS and dist[i] > 0.0 and seen[i] == 1 and (offs[i] >= clear or offs[i] >= oe - 0.5 and d <= clear - oe + 2.0):
				inside[i] = true
	var queue: Array[int] = [start]
	out.set[start] = true
	var head := 0
	while head < queue.size():
		var c: int = queue[head]
		head += 1
		out.cells.append(c)
		if label[c] != 0:
			out.touched[label[c]] = true
		var cx := c % N
		var cz := c / N
		for dz2 in range(-1, 2):
			var zz := cz + dz2
			if zz < 0 or zz >= N:
				continue
			for dx2 in range(-1, 2):
				var xx := cx + dx2
				if (dx2 == 0 and dz2 == 0) or xx < 0 or xx >= N:
					continue
				var j := zz * N + xx
				if label[j] != 0:
					out.touched[label[j]] = true
				if inside.has(j) and not out.set.has(j):
					out.set[j] = true
					queue.append(j)
	return out


## Two ends' own cells reach each other (field-reach.mjs zonesReach).
static func zones_reach(a: Dictionary, b: Dictionary) -> bool:
	for part in a.touched:
		if b.touched.has(part):
			return true
	for c: int in a.cells:
		var cx := c % N
		var cz := c / N
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var x := cx + dx
				var z := cz + dz
				if x >= 0 and z >= 0 and x < N and z < N and b.set.has(z * N + x):
					return true
	return false


## wall-route.mjs reachOut: a new march from any of these exits ([{gate, x, z, beasts}]) reaches (x, z).
func reach_out(x: float, z: float, exits: Array) -> bool:
	if wall_radii.size() != WALL_SAMPLES:
		return true
	var end := zone(x, z)
	for e: Dictionary in exits:
		if zones_reach(end, zone(float(e.x), float(e.z))):
			return true
	return false


## wall-route.mjs reachMove: an army at (ax, az) walks to (bx, bz) round the outside, or across the town
## between two different gates.
func reach_move(ax: float, az: float, bx: float, bz: float, exits: Array) -> bool:
	# The target passed the spot and fog checks. In a town without a wall
	# the server plans the route on the full terrain grid, as for reach_out.
	# An old army can be outside the visible cells when its owner reconnects.
	if wall_radii.size() != WALL_SAMPLES:
		return true
	var a := zone(ax, az)
	var b := zone(bx, bz)
	if zones_reach(a, b):
		return true
	var ins: Array = []
	var outs: Array = []
	for e: Dictionary in exits:
		var ez := zone(float(e.x), float(e.z))
		if zones_reach(a, ez):
			ins.append(int(e.gate))
		if zones_reach(b, ez):
			outs.append(int(e.gate))
	for g1: int in ins:
		for g2: int in outs:
			if g1 != g2:
				return true
	return false
