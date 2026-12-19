extends RefCounted

# Town plan (build 52): every building stands on its own yard and every yard is
# reached by straight streets, wherever the player put the buildings.
#
#  - A yard is the building's ground footprint (largest of its five levels, so the yard
#    never jumps on an upgrade) with a margin and a forecourt in front (+z, the side every
#    model faces). Yards that would overlap are split halfway; split edges get no kerb.
#  - Streets are axis-aligned. The avenue runs from the town square in front of the town
#    hall to the main gate, gate streets join the other gates, and every yard is joined
#    by a lane to the nearest point of the network (nearest yard first). Each link is
#    the cheapest of a few L and Z shapes along the gaps between plot rows/columns;
#    shapes that cross another yard, the troop ground, water or the wall are penalised.
#  - The result is painted into a mask the town ground draws (R earth, G paving, B yard),
#    so crossings and corners merge without seams.
# Visual only: the server's plots, routes and rules are unchanged.

const CELL := 0.25
const HALF := 64.0
const SIZE := 512
const COARSE := 2.0
const COARSE_SIZE := 64
const SIDE := 0.8
const FRONT := 2.4
const LANE := 1.8
const STREET := 2.6
const AVENUE := 3.2
const DOOR_GAP := 2.8
# Build 59: types whose level scene lays its own ground from level III (the market's
# round square with its fence and gate). Their yard stays green: no rectangular paving,
# kerb or gate posts of the town around the drawn square.
const OWN_SQUARE := {"ECO-03": 3}

static func own_square(lot: Dictionary) -> bool:
	return int(lot.level) >= int(OWN_SQUARE.get(str(lot.get("type", "")), 99))
const BODY_COST := 120.0
const YARD_COST := 6.0

var lots: Array = []
var segments: Array = []
var plaza := Rect2()
var mask: Image
var road_wear := PackedByteArray()
var coarse := PackedByteArray()
var x_corridors: Array = []
var z_corridors: Array = []
var blocked: Array = []
var ground_ok := Callable()
var attach: Array = []
var layout_key := ""
var grids := {}
var link_grid := {}
var link_half := 0.9
var link_own := -1
var link_body := PackedInt32Array()
var link_yard := PackedInt32Array()
var footprints := PackedInt32Array()
var ground_cells := PackedByteArray()
var sample_bound := INF

# Inside the rectangle shrunk by `margin` (false when nothing is left of it).
static func inside(r: Rect2, margin: float, p: Vector2) -> bool:
	return p.x > r.position.x + margin and p.x < r.end.x - margin and p.y > r.position.y + margin and p.y < r.end.y - margin

static func level_of(table: Dictionary, type: String, level: int) -> Array:
	var levels: Variant = table.get(type)
	if not levels is Dictionary:
		return [-4.0, -4.0, 4.0, 4.0, 6.0]
	var entry: Variant = levels.get(str(clampi(level, 1, 5)))
	return entry if entry is Array else [-4.0, -4.0, 4.0, 4.0, 6.0]

static func union_of(table: Dictionary, type: String) -> Array:
	var u := level_of(table, type, 1).duplicate()
	for level in range(2, 6):
		var b := level_of(table, type, level)
		u = [minf(u[0], b[0]), minf(u[1], b[1]), maxf(u[2], b[2]), maxf(u[3], b[3]), maxf(u[4], b[4])]
	return u

# Streets run in the gaps between plot rows and columns.
static func corridors(values: Array) -> Array:
	var sorted := values.duplicate()
	sorted.sort()
	var out: Array = []
	for i in range(1, sorted.size()):
		if float(sorted[i]) - float(sorted[i - 1]) > 6.0:
			out.append((float(sorted[i]) + float(sorted[i - 1])) * 0.5)
	return out

# buildings: [{id, type, level, x, z, hall}] already on their plots (no wall gate).
# gates: [[inner: Vector2, outer: Vector2], ...], main gate first (may be empty).
# all_plots: every plot position (Vector2), for the corridors.
## Streets depend only on where buildings stand: an upgrade only restyles the yards.
static func key_for(buildings: Array, table: Dictionary, gates: Array, all_plots: Array, obstacles: Array) -> String:
	# The largest footprint drives all five levels. Do not reuse a street
	# crossing an expanded building after a change to the model catalogue.
	var extents := {}
	for b: Dictionary in buildings:
		if not extents.has(b.type):
			extents[b.type] = union_of(table, b.type).slice(0, 4)
	return JSON.stringify([buildings.map(func(b): return [b.id, b.type, b.x, b.z, b.get("hall", false)]),
		gates.map(func(g): return [g[0].x, g[0].y, g[1].x, g[1].y]), obstacles.map(func(r: Rect2): return [r.position.x, r.position.y, r.size.x, r.size.y]),
		all_plots.map(func(p: Vector2): return [p.x, p.y]), extents])

## True when plan() would lay the streets out anew (not a restyle of the same layout, not the
## plan kept on the device): the slow path (0.3-0.4 s on a desktop for a large town).
func needs_layout(buildings: Array, table: Dictionary, gates: Array, all_plots: Array, obstacles: Array) -> bool:
	var key := key_for(buildings, table, gates, all_plots, obstacles)
	if key == layout_key and lots.size() == buildings.size():
		return false
	return _read_cached(key, buildings.size()).is_empty()

func plan(buildings: Array, table: Dictionary, gates: Array, all_plots: Array, obstacles: Array, ok: Callable) -> void:
	var key := key_for(buildings, table, gates, all_plots, obstacles)
	if key == layout_key and lots.size() == buildings.size():
		for i in buildings.size():
			var b: Dictionary = buildings[i]
			var now := level_of(table, b.type, int(b.level))
			lots[i].level = int(b.level)
			lots[i].body = Rect2(lots[i].at.x + now[0], lots[i].at.y + now[1], now[2] - now[0], now[3] - now[1])
		paint()
		return
	layout_key = key
	road_wear.clear()
	grids.clear()
	footprints.clear()
	ground_cells.resize((GRID_SIZE >> 1) * (GRID_SIZE >> 1))
	ground_cells.fill(0)
	lots.clear()
	segments.clear()
	attach.clear()
	plaza = Rect2()
	blocked = obstacles
	ground_ok = ok
	x_corridors = corridors(all_plots.map(func(p: Vector2): return p.x))
	z_corridors = corridors(all_plots.map(func(p: Vector2): return p.y))
	if load_cached(key, buildings.size()):
		for i in buildings.size():
			var b: Dictionary = buildings[i]
			var now := level_of(table, b.type, int(b.level))
			lots[i].level = int(b.level)
			lots[i].body = Rect2(lots[i].at.x + now[0], lots[i].at.y + now[1], now[2] - now[0], now[3] - now[1])
		paint()
		return
	for b: Dictionary in buildings:
		var u := union_of(table, b.type)
		var now := level_of(table, b.type, int(b.level))
		var at := Vector2(float(b.x), float(b.z))
		var rect := Rect2(at.x + u[0] - SIDE, at.y + u[1] - SIDE, u[2] - u[0] + SIDE * 2.0, u[3] - u[1] + SIDE + FRONT)
		lots.append({"id": b.id, "type": b.type, "level": int(b.level), "at": at, "rect": rect,
			"body": Rect2(at.x + now[0], at.y + now[1], now[2] - now[0], now[3] - now[1]),
			"reach": Rect2(at.x + u[0], at.y + u[1], u[2] - u[0], u[3] - u[1]),
			"hall": b.get("hall", false), "door_x": at.x + (u[0] + u[2]) * 0.5,
			"open": [true, true, true, true]})
	split_lots()
	var root := Vector2.ZERO
	var hall: Dictionary = {}
	for lot: Dictionary in lots:
		if lot.hall:
			hall = lot
	if not hall.is_empty():
		var r: Rect2 = hall.rect
		var front: float = hall.body.end.y
		plaza = Rect2(r.position.x, front - 0.3, r.size.x, maxf(1.5, r.end.y - front + 0.3))
		# The square stops at the buildings around it (the cut that keeps most of it).
		for lot: Dictionary in lots:
			if lot == hall or not lot.reach.intersects(plaza):
				continue
			var cut: Rect2 = lot.reach.intersection(plaza)
			var options: Array = [
				Rect2(plaza.position, Vector2(plaza.size.x, maxf(0.0, cut.position.y - plaza.position.y))),
				Rect2(Vector2(plaza.position.x, cut.end.y), Vector2(plaza.size.x, maxf(0.0, plaza.end.y - cut.end.y))),
				Rect2(plaza.position, Vector2(maxf(0.0, cut.position.x - plaza.position.x), plaza.size.y)),
				Rect2(Vector2(cut.end.x, plaza.position.y), Vector2(maxf(0.0, plaza.end.x - cut.end.x), plaza.size.y)),
			]
			options.sort_custom(func(x: Rect2, y: Rect2): return x.get_area() > y.get_area())
			plaza = options[0]
		root = Vector2(hall.door_x, r.end.y)
		if plaza.size.x > 1.0 and plaza.size.y > 0.6:
			for edge in plaza_edges():
				attach.append(edge)
		else:
			# A building stands right in front of the hall: the town is joined at the
			# first open side of the hall's yard.
			plaza = Rect2()
			var grid := grid_for(LANE * 0.5)
			var own := lots.find(hall) + 1
			for exit: Vector2 in [root, Vector2(r.position.x, r.end.y - 0.6), Vector2(r.end.x, r.end.y - 0.6), Vector2(float(hall.door_x), r.position.y)]:
				if body_at(grid, exit) in [0, own]:
					root = exit
					break
			attach.append([root, root])
	elif not lots.is_empty():
		root = door_of(lots[0])
	# Gate roads, then the avenue and the gate streets.
	for i in gates.size():
		segments.append({"a": gates[i][0], "b": gates[i][1], "w": AVENUE if i == 0 else STREET, "paved": true, "gate": true})
	# A gate road is joined at its inner end only (never along the road outside the wall).
	if not gates.is_empty() and (not hall.is_empty() or not lots.is_empty()):
		if attach.is_empty():
			attach.append([root, root])
		link_to_network(gates[0][0], AVENUE, true, null)
		attach.append([gates[0][0], gates[0][0]])
		for i in range(1, gates.size()):
			link_to_network(gates[i][0], STREET, true, null)
			attach.append([gates[i][0], gates[i][0]])
	# Lanes: the nearest unconnected yard first.
	var waiting: Array = lots.filter(func(lot): return not lot.hall)
	if hall.is_empty() and not lots.is_empty() and gates.is_empty():
		waiting.erase(lots[0])
		attach.append([root, root + Vector2(0, 0.01)])
	while not waiting.is_empty():
		var best: Dictionary = waiting[0]
		var best_d := INF
		for lot: Dictionary in waiting:
			var d := door_of(lot).distance_to(nearest_on_network(door_of(lot)))
			if d < best_d:
				best_d = d
				best = lot
		waiting.erase(best)
		link_lot(best)
	paint()
	save_cached(key)

# Laying out the streets above takes 0.3-0.4 s on a desktop for a town of 16
# buildings at level V (about a second on the phone, in one frame of the launch,
# under the launch screen). Its result depends only on the layout key, which does not
# change between launches while no building is built or moved: the last plan is kept
# on the device and the next launch only paints it (build 1021).
const CACHE_PATH := "user://town-plan.json"
# Only the derived street layout is invalidated, never the player's settlement.
const CACHE_VERSION := "town-plan-10"

# All in-flight plans share this file. Serialize and parse off the lock.
# A same-directory rename also leaves the previous plan intact if a write
# is interrupted. A missing, obsolete or damaged cache is a normal miss.
static var _cache_mutex := Mutex.new()

static func _read_cached(key: String, count: int) -> Dictionary:
	var text := ""
	_cache_mutex.lock()
	var file := FileAccess.open(CACHE_PATH, FileAccess.READ)
	if file != null:
		text = file.get_as_text()
		file.close()
	_cache_mutex.unlock()
	var json := JSON.new()
	if text.is_empty() or json.parse(text) != OK or not json.data is Dictionary:
		return {}
	var saved: Dictionary = json.data
	if saved.get("version") != CACHE_VERSION or saved.get("key") != key:
		return {}
	if not saved.get("lots") is Array or saved.lots.size() != count or not saved.get("segments") is Array \
			or not saved.get("attach") is Array or not saved.get("plaza") is Dictionary:
		return {}
	return saved

func save_cached(key: String) -> void:
	var text := JSON.stringify({"version": CACHE_VERSION, "key": key, "lots": pack(lots), "segments": pack(segments),
		"attach": pack(attach), "plaza": pack(plaza)}, "", false, true)
	var path := ProjectSettings.globalize_path(CACHE_PATH)
	var temp := path + ".%d.tmp" % OS.get_process_id()
	_cache_mutex.lock()
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file != null:
		var written := file.store_string(text)
		file.close()
		if not written or DirAccess.rename_absolute(temp, path) != OK:
			DirAccess.remove_absolute(temp)
	_cache_mutex.unlock()

func load_cached(key: String, count: int) -> bool:
	var saved := _read_cached(key, count)
	if saved.is_empty():
		return false
	var restored: Variant = unpack(saved.get("lots", []))
	if not restored is Array or restored.size() != count:
		return false
	lots = restored
	segments = unpack(saved.get("segments", []))
	attach = unpack(saved.get("attach", []))
	plaza = unpack(saved.get("plaza", {"r2": [0, 0, 0, 0]}))
	return true

static func pack(v: Variant) -> Variant:
	if v is Vector2:
		return {"v2": [v.x, v.y]}
	if v is Rect2:
		return {"r2": [v.position.x, v.position.y, v.size.x, v.size.y]}
	if v is Array:
		return v.map(func(item): return pack(item))
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = pack(v[k])
		return out
	return v

static func unpack(v: Variant) -> Variant:
	if v is Dictionary:
		if v.size() == 1 and v.has("v2"):
			return Vector2(float(v.v2[0]), float(v.v2[1]))
		if v.size() == 1 and v.has("r2"):
			return Rect2(float(v.r2[0]), float(v.r2[1]), float(v.r2[2]), float(v.r2[3]))
		var out := {}
		for k in v:
			out[k] = unpack(v[k])
		if out.has("level"):
			out.level = int(out.level)
		return out
	if v is Array:
		return v.map(func(item): return unpack(item))
	return v

func door_of(lot: Dictionary) -> Vector2:
	return Vector2(float(lot.door_x), lot.rect.end.y)

func plaza_edges() -> Array:
	var p := plaza
	return [[p.position, Vector2(p.end.x, p.position.y)], [Vector2(p.position.x, p.end.y), p.end],
		[p.position, Vector2(p.position.x, p.end.y)], [Vector2(p.end.x, p.position.y), p.end]]

# Split overlapping yards halfway along the axis of the smaller overlap.
func split_lots() -> void:
	for i in lots.size():
		for j in range(i + 1, lots.size()):
			var a: Rect2 = lots[i].rect
			var b: Rect2 = lots[j].rect
			if not a.intersects(b):
				continue
			var cut := a.intersection(b)
			if cut.size.x <= cut.size.y:
				var mid := cut.position.x + cut.size.x * 0.5
				var left: int = i if a.get_center().x <= b.get_center().x else j
				var right: int = j if left == i else i
				var l: Rect2 = lots[left].rect
				var r: Rect2 = lots[right].rect
				lots[left].rect = Rect2(l.position, Vector2(mid - l.position.x, l.size.y))
				lots[right].rect = Rect2(Vector2(mid, r.position.y), Vector2(r.end.x - mid, r.size.y))
				lots[left].open[1] = false
				lots[right].open[0] = false
			else:
				var mid := cut.position.y + cut.size.y * 0.5
				var top: int = i if a.get_center().y <= b.get_center().y else j
				var bottom: int = j if top == i else i
				var t: Rect2 = lots[top].rect
				var o: Rect2 = lots[bottom].rect
				lots[top].rect = Rect2(t.position, Vector2(t.size.x, mid - t.position.y))
				lots[bottom].rect = Rect2(Vector2(o.position.x, mid), Vector2(o.size.x, o.end.y - mid))
				lots[top].open[3] = false
				lots[bottom].open[2] = false
	for lot: Dictionary in lots:
		for obstacle: Rect2 in blocked:
			if lot.rect.intersects(obstacle):
				var r: Rect2 = lot.rect
				var cut := r.intersection(obstacle)
				if cut.size.x <= cut.size.y:
					if obstacle.get_center().x > r.get_center().x:
						lot.rect = Rect2(r.position, Vector2(cut.position.x - r.position.x, r.size.y))
						lot.open[1] = false
					else:
						lot.rect = Rect2(Vector2(cut.end.x, r.position.y), Vector2(r.end.x - cut.end.x, r.size.y))
						lot.open[0] = false
				elif obstacle.get_center().y > r.get_center().y:
					lot.rect = Rect2(r.position, Vector2(r.size.x, cut.position.y - r.position.y))
					lot.open[3] = false
				else:
					lot.rect = Rect2(Vector2(r.position.x, cut.end.y), Vector2(r.size.x, r.end.y - cut.end.y))
					lot.open[2] = false

func nearest_on_network(p: Vector2) -> Vector2:
	var best := p
	var best_d := INF
	for s: Dictionary in segments:
		if s.gate:
			continue
		var q := Geometry2D.get_closest_point_to_segment(p, s.a, s.b)
		var d := p.distance_squared_to(q)
		if d < best_d:
			best_d = d
			best = q
	for edge: Array in attach:
		var q := Geometry2D.get_closest_point_to_segment(p, edge[0], edge[1])
		var d := p.distance_squared_to(q)
		if d < best_d:
			best_d = d
			best = q
	return best

func network_targets(from: Vector2) -> Array:
	# The nearest point of each of the three nearest streets.
	var targets: Array = []
	for s: Dictionary in segments:
		if s.gate:
			continue
		var q := Geometry2D.get_closest_point_to_segment(from, s.a, s.b)
		targets.append([from.distance_squared_to(q), q])
	for edge: Array in attach:
		var q := Geometry2D.get_closest_point_to_segment(from, edge[0], edge[1])
		targets.append([from.distance_squared_to(q), q])
		# A neighbouring building can cover the closest corner of the plaza.
		# The gate avenue can still reach the opposite side without crossing
		# the hall. Include both ends before ranking unique approaches.
		if edge[0] != edge[1]:
			for endpoint: Vector2 in edge:
				targets.append([from.distance_squared_to(endpoint), endpoint])
	# Joints too: a street end is often the open way in.
	for s: Dictionary in segments:
		if not s.gate:
			targets.append([from.distance_squared_to(s.a), s.a])
	targets.sort_custom(func(x, y): return x[0] < y[0])
	return targets.map(func(t): return t[1])

# A yard is left by its front door; when a neighbour stands right in front of it, by a
# side or the back (costed higher, so the front is used whenever it is open).
func link_lot(lot: Dictionary) -> void:
	var r: Rect2 = lot.rect
	var exits := [[door_of(lot), 0.0], [Vector2(r.position.x, r.end.y - 0.6), 6.0],
		[Vector2(r.end.x, r.end.y - 0.6), 6.0], [Vector2(float(lot.door_x), r.position.y), 12.0]]
	# An exit that opens right onto another building is no way out (unless all do).
	var grid := grid_for(LANE * 0.5)
	var open_exits := exits.filter(func(e): return body_at(grid, e[0]) in [0, lots.find(lot) + 1])
	if open_exits.is_empty():
		open_exits = exits
	var pairs: Array = []
	for exit: Array in open_exits:
		for target: Vector2 in network_targets(exit[0]):
			pairs.append([exit[0], target, float(exit[1])])
	var best := cheapest(pairs, LANE, lots.find(lot))
	lot.exit = best[0][0] if not best.is_empty() else door_of(lot)
	if not best.is_empty():
		add_shape(best[0], LANE, true)

func link_to_network(from: Vector2, width: float, paved: bool, _own: Variant) -> void:
	if segments.is_empty() and attach.is_empty():
		return
	var pairs: Array = network_targets(from).map(func(t): return [from, t, 0.0])
	var best := cheapest(pairs, width, -1)
	if not best.is_empty():
		if width == AVENUE and best[1] and plaza.has_area():
			var alt := _square_detour(from, best[0])
			if not alt.is_empty():
				add_shape(alt.slice(0, 2), AVENUE, true)
				add_shape(alt.slice(1), LANE, true)
				return
		add_shape(best[0], width, paved)

# A square hemmed in on three sides can have a foot passage between
# actual faces where the largest yard rectangles overlap. Only if the
# normal street search still crosses a building, try the measured cells.
# Use the union over levels to keep the connection fixed on upgrade.
func _square_detour(start: Vector2, direct: Array) -> Array:
	const SOLIDS := "res://assets/city/town_solids.json"
	if not FileAccess.file_exists(SOLIDS):
		return []
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string(SOLIDS))
	if not source is Dictionary or source.get("cell") != CELL or not source.get("types") is Dictionary:
		return []
	var entrance := Vector2i((start / CELL).round())
	var goal := Vector2i((Vector2(plaza.get_center().x, plaza.end.y - CELL) / CELL).round())
	# The extra space on either side is enough to pass a full plot.
	var box := Rect2i(entrance.min(goal), (goal - entrance).abs() + Vector2i.ONE).grow(64)
	var grid := AStarGrid2D.new()
	grid.region = box.intersection(Rect2i(-(SIZE >> 1), -(SIZE >> 1), SIZE + 1, SIZE + 1))
	if not grid.region.has_point(entrance) or not grid.region.has_point(goal):
		return []
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	grid.update()
	var runs: Array[Rect2i] = []
	for lot: Dictionary in lots:
		if not source.types.has(lot.type):
			return []
		# Prefer the existing open lanes. Small weights near a yard
		# discourage hugging a fence when there is room to step out.
		var yard: Rect2 = lot.reach.grow(LANE * 0.63)
		grid.fill_weight_scale_region(Rect2i(Vector2i((yard.position / CELL).floor()), Vector2i((yard.size / CELL).ceil())), 2.5)
		if not mark_lot(grid, runs, source.types[lot.type], lot.at):
			return []
	for rect: Rect2 in blocked:
		rect = rect.grow(LANE * 0.5)
		grid.fill_solid_region(Rect2i(Vector2i((rect.position / CELL).floor()), Vector2i((rect.size / CELL).ceil()) + Vector2i.ONE))
	# Paving blends at the shoulder of a yard. Only reroute a street
	# when a whole lane length of its centre is inside a building.
	var obstruction := 0.0
	var covered_distance := 0.0
	for i in range(1, direct.size()):
		var a: Vector2 = direct[i - 1]
		var b: Vector2 = direct[i]
		var length := a.distance_to(b)
		var steps := maxi(1, ceili(length * 2.0 / CELL))
		for j in steps:
			var cell := Vector2i((a.lerp(b, (j + 0.5) / steps) / CELL).floor())
			if grid.region.has_point(cell) and grid.is_point_solid(cell):
				covered_distance += length / steps
				obstruction = maxf(obstruction, covered_distance)
			else:
				covered_distance = 0.0
	if obstruction < LANE:
		return []
	# Route along cell edges. An occupied square excludes all four
	# of its corners, reserving one free cell either side of a walker.
	for run: Rect2i in runs:
		grid.fill_solid_region(Rect2i(run.position, run.size + Vector2i.ONE))
	if grid.is_point_solid(entrance) or grid.is_point_solid(goal):
		return []
	var cells := grid.get_id_path(entrance, goal)
	var path := _avenue_bends(grid, cells)
	if path.size() < 2:
		return []
	# Preserve the unrounded anchor and the first right angle.
	path[0] = start
	if cells[0].x == roundi(path[1].x / CELL):
		path[1].x = start.x
	else:
		path[1].y = start.y
	return path

# Remove the cell-sized stairs a Manhattan path can produce beside a
# slanted fence. Do not introduce a shortcut across a separate plot.
func _avenue_bends(grid: AStarGrid2D, cells: Array[Vector2i]) -> Array:
	var corners: Array[Vector2i] = []
	for i in cells.size():
		var p := Vector2(cells[i]) * CELL
		if ground_ok.is_valid() and not ground_ok.call(p.x, p.y):
			return []
		if i == 0 or i == cells.size() - 1 or cells[i] - cells[i - 1] != cells[i + 1] - cells[i]:
			corners.append(cells[i])
	if corners.size() < 2:
		return []
	var x := 0
	var out := [Vector2(corners[0]) * CELL]
	while x + 1 < corners.size():
		var a := corners[x]
		var candidate := x + 1
		var bend := a
		for j in range(corners.size() - 1, x + 1, -1):
			var b := corners[j]
			for c: Vector2i in [Vector2i(a.x, b.y), Vector2i(b.x, a.y)]:
				if _open_lane(grid, a, c) and _open_lane(grid, c, b):
					candidate = j
					bend = c
					break
			if candidate == j:
				break
		if bend != a and bend != corners[candidate]:
			out.append(Vector2(bend) * CELL)
		out.append(Vector2(corners[candidate]) * CELL)
		x = candidate
	# Drop shared bends and eliminate backtracking along one row.
	var merged: Array = []
	for p: Vector2 in out:
		if merged.size() >= 2 and (p - merged[-1]).cross(merged[-1] - merged[-2]) == 0:
			merged.pop_back()
		if merged.is_empty() or p != merged[-1]:
			merged.append(p)
	return merged if merged.size() > 1 else []

func _open_lane(grid: AStarGrid2D, a: Vector2i, b: Vector2i) -> bool:
	var d := (b - a).sign()
	while a != b:
		a += d
		if grid.is_point_solid(a):
			return false
		var p := Vector2(a) * CELL
		if ground_ok.is_valid() and not ground_ok.call(p.x, p.y):
			return false
	return true

# As in Townsfolk.solid_at, paving at foot height can be walked.
# On sloping ground also exclude the low parts of the foundation.
func mark_lot(grid: AStarGrid2D, runs: Array[Rect2i], levels: Dictionary, at: Vector2) -> bool:
	const Grade = preload("res://src/town_grade.gd")
	var flat := true
	for corner in 4:
		var p := at + Vector2(10 if corner & 1 else -10, 10 if corner & 2 else -10)
		if Grade.weight(p.x, p.y) < 1.0:
			flat = false
			break
	for entry: Dictionary in levels.values():
		if not _stamp_solid(grid, runs, entry, at):
			return false
		if not flat and entry.has("base") and not _stamp_solid(grid, runs, entry.base, at):
			return false
	return true

func _stamp_solid(grid: AStarGrid2D, runs: Array[Rect2i], footprint: Dictionary, at: Vector2) -> bool:
	var bits := Marshalls.base64_to_raw(footprint.bits)
	var width := int(footprint.w)
	var height := int(footprint.h)
	if bits.size() * 8 < width * height:
		return false
	var origin := Vector2i((at / CELL).round()) + Vector2i(footprint.x0, footprint.z0)
	for row in height:
		var run := -1
		for col in range(width + 1):
			var k := row * width + col
			if col < width and bits[k >> 3] & (1 << (k & 7)):
				if run < 0:
					run = col
			elif run >= 0:
				var rect := Rect2i(origin + Vector2i(run, row), Vector2i(col - run, 1))
				grid.fill_solid_region(rect)
				runs.append(rect)
				run = -1
	return true

func link(a: Vector2, b: Vector2, width: float, paved: bool, _own: Variant = null) -> void:
	if a.distance_to(b) < 0.05:
		return
	var best := cheapest([[a, b, 0.0]], width, -1)
	if not best.is_empty():
		add_shape(best[0], width, paved)

func add_shape(shape: Array, width: float, paved: bool) -> void:
	for i in range(shape.size() - 1):
		if shape[i].distance_to(shape[i + 1]) > 0.05:
			segments.append({"a": shape[i], "b": shape[i + 1], "w": width, "paved": paved, "gate": false})

# The cheapest shape over [from, to, extra cost] pairs: L and Z shapes first; only when
# they all cross a yard or a building, shapes that go round it (for the nearest pairs).
func cheapest(pairs: Array, width: float, own: int) -> Array:
	pairs.sort_custom(func(x, y): return absf(x[1].x - x[0].x) + absf(x[1].y - x[0].y) + x[2] < absf(y[1].x - y[0].x) + absf(y[1].y - y[0].y) + y[2])
	# Several street ends can coincide. Do not let duplicates crowd the
	# only accessible entrance out of the six nearest choices.
	var seen := {}
	var candidates := []
	for pair: Array in pairs:
		var key := Vector4(pair[0].x, pair[0].y, pair[1].x, pair[1].y)
		if not seen.has(key):
			seen[key] = true
			candidates.append(pair)
			if candidates.size() == 6:
				break
	pairs = candidates
	link_half = width * 0.5
	link_own = own
	link_grid = grid_for(link_half)
	link_body = link_grid.body
	link_yard = link_grid.yard
	var best: Array = []
	var best_cost := INF
	var best_clean := INF
	var blockers: Array = []
	for detour in [false, true]:
		if detour and (best.is_empty() or best_cost - best_clean < 0.5):
			break
		if detour:
			blockers = lots_hit(best[0])
		# Round a building: every pair; round a yard edge: the three nearest.
		for pair: Array in (pairs if not detour or best_cost - best_clean >= BODY_COST * 0.5 else pairs.slice(0, 3)):
			var a: Vector2 = pair[0]
			var b: Vector2 = pair[1]
			if absf(b.x - a.x) + absf(b.y - a.y) + pair[2] >= best_cost:
				continue
			# Shortest first: once a shape is no shorter than the best cost, none after it wins.
			var ranked: Array = shapes_for(a, b, detour, blockers).map(func(sh): return [clean_cost(sh), sh])
			ranked.sort_custom(func(x, y): return x[0] < y[0])
			ranked = ranked.slice(0, 160 if detour else 32)
			for entry: Array in ranked:
				if float(entry[0]) + pair[2] >= best_cost:
					break
				var shape: Array = entry[1]
				sample_bound = best_cost - pair[2]
				var found := shape_cost(shape)
				if found[0] + pair[2] < best_cost:
					best_cost = found[0] + pair[2]
					best_clean = found[1] + pair[2]
					best = [shape, best_cost - best_clean >= BODY_COST * 0.5]
	return best

# The lots a shape crosses (body or yard, not where it may cross).
func lots_hit(shape: Array) -> Array:
	var hit := {}
	for i in range(shape.size() - 1):
		var p: Vector2 = shape[i]
		var q: Vector2 = shape[i + 1]
		var steps := maxi(1, ceili(p.distance_to(q) / 0.5))
		for k in range(steps + 1):
			var at := p.lerp(q, float(k) / steps)
			var cx := int(floor((at.x + HALF) / GRID))
			var cz := int(floor((at.y + HALF) / GRID))
			if cx < 0 or cz < 0 or cx >= GRID_SIZE or cz >= GRID_SIZE:
				continue
			for lot: int in [link_body[cz * GRID_SIZE + cx], link_yard[cz * GRID_SIZE + cx]]:
				if lot > 0 and not exempt(lot, at, shape[0]):
					hit[lot - 1] = true
	return hit.keys()

func shapes_for(a: Vector2, b: Vector2, detour: bool, blockers: Array = []) -> Array:
	if a.distance_to(b) < 0.05:
		return [[a, b]]
	var half := link_half
	var rows: Array = z_corridors.duplicate()
	var cols: Array = x_corridors.duplicate()
	rows.append(a.y + half + 0.4)
	var span := Rect2(a, Vector2.ZERO).expand(b).grow(8.0)
	for lot: Dictionary in lots:
		var r: Rect2 = lot.rect
		if span.intersects(r):
			rows.append_array([r.position.y - half - 0.05, r.end.y + half + 0.05])
			cols.append_array([r.position.x - half - 0.05, r.end.x + half + 0.05])
	rows = dedupe(rows)
	cols = dedupe(cols)
	var shapes: Array = []
	if not detour:
		shapes.append([a, Vector2(a.x, b.y), b])
		shapes.append([a, Vector2(b.x, a.y), b])
		for m in rows:
			shapes.append([a, Vector2(a.x, m), Vector2(b.x, m), b])
		for n in cols:
			shapes.append([a, Vector2(n, a.y), Vector2(n, b.y), b])
		return shapes
	# Round a building: out, along, past it and in, along the edges of what was in the way.
	var round_rows: Array = rows.filter(func(m): return m >= span.position.y and m <= span.end.y)
	var round_cols: Array = cols.filter(func(n): return n >= span.position.x and n <= span.end.x)
	for i: int in blockers:
		for r: Rect2 in [lots[i].rect, lots[i].reach]:
			round_rows.append_array([r.position.y - half - 0.05, r.end.y + half + 0.05])
			round_cols.append_array([r.position.x - half - 0.05, r.end.x + half + 0.05])
	for m in dedupe(round_rows):
		for n in dedupe(round_cols):
			shapes.append([a, Vector2(a.x, m), Vector2(n, m), Vector2(n, b.y), b])
			shapes.append([a, Vector2(n, a.y), Vector2(n, m), Vector2(b.x, m), b])
	return shapes

static func dedupe(values: Array) -> Array:
	var seen := {}
	var out: Array = []
	for v in values:
		var key := roundi(float(v) * 10.0)
		if not seen.has(key):
			seen[key] = true
			out.append(v)
	return out

func clean_cost(shape: Array) -> float:
	var cost := 0.0
	for i in range(shape.size() - 1):
		var d: float = absf(shape[i].x - shape[i + 1].x) + absf(shape[i].y - shape[i + 1].y)
		if d >= 0.05:
			cost += d + 3.0
	return cost

# [cost, cost without penalties]; INF once over sample_bound.
func shape_cost(shape: Array) -> Array:
	var length := 0.0
	var turns := 0
	for i in range(shape.size() - 1):
		var d: float = shape[i].distance_to(shape[i + 1])
		if d < 0.05:
			continue
		length += d
		turns += 1
	var clean := length + turns * 3.0
	var cost := clean
	if cost >= sample_bound:
		return [INF, INF]
	var start: Vector2 = shape[0]
	for i in range(shape.size() - 1):
		var p: Vector2 = shape[i]
		var q: Vector2 = shape[i + 1]
		var d := p.distance_to(q)
		if d < 0.05:
			continue
		var steps := maxi(1, ceili(d / 0.7))
		for k in range(steps + 1):
			cost += penalty_at(p.lerp(q, float(k) / steps), start) * d / steps
			if cost >= sample_bound:
				return [INF, INF]
	return [cost, clean]

# Body and yard of every lot, grown by a street half width, as 0.5 m cells holding the
# lot index + 1 (-1 where several bodies meet or the troop ground is). Built once per
# plan and width.
const GRID := 0.5
const GRID_SIZE := 256

func grid_for(half: float) -> Dictionary:
	var key := snappedf(half, 0.01)
	if grids.has(key):
		return grids[key]
	# A narrow gap can put both routes inside the paved clearance. Preserve
	# the distinction between an encroaching verge and a centre line through
	# a building, even when two padded areas overlap in the body grid.
	if footprints.is_empty():
		footprints.resize(GRID_SIZE * GRID_SIZE)
		for i in lots.size():
			raster(footprints, lots[i].reach, i + 1)
	var body := PackedInt32Array()
	var yard := PackedInt32Array()
	body.resize(GRID_SIZE * GRID_SIZE)
	yard.resize(GRID_SIZE * GRID_SIZE)
	for i in lots.size():
		raster(body, lots[i].reach.grow(half - 0.1), i + 1)
		raster(yard, lots[i].rect.grow(half - 0.35), i + 1)
	for obstacle: Rect2 in blocked:
		raster(body, obstacle.grow(half), -1)
	grids[key] = {"body": body, "yard": yard}
	return grids[key]

func raster(cells: PackedInt32Array, r: Rect2, value: int) -> void:
	var x0 := clampi(ceili((r.position.x + HALF) / GRID - 0.5), 0, GRID_SIZE)
	var x1 := clampi(floori((r.end.x + HALF) / GRID - 0.5), -1, GRID_SIZE - 1)
	var z0 := clampi(ceili((r.position.y + HALF) / GRID - 0.5), 0, GRID_SIZE)
	var z1 := clampi(floori((r.end.y + HALF) / GRID - 0.5), -1, GRID_SIZE - 1)
	for z in range(z0, z1 + 1):
		for x in range(x0, x1 + 1):
			var i := z * GRID_SIZE + x
			cells[i] = value if cells[i] == 0 or cells[i] == value else -1

func body_at(grid: Dictionary, p: Vector2) -> int:
	var cx := int(floor((p.x + HALF) / GRID))
	var cz := int(floor((p.y + HALF) / GRID))
	if cx < 0 or cz < 0 or cx >= GRID_SIZE or cz >= GRID_SIZE:
		return 0
	return grid.body[cz * GRID_SIZE + cx]

func penalty_at(p: Vector2, start: Vector2) -> float:
	var cx := int(floor((p.x + HALF) / GRID))
	var cz := int(floor((p.y + HALF) / GRID))
	if cx < 0 or cz < 0 or cx >= GRID_SIZE or cz >= GRID_SIZE:
		return BODY_COST
	var i := cz * GRID_SIZE + cx
	var total := 0.0
	var lot := link_body[i]
	if lot != 0 and not exempt(lot, p, start):
		total += BODY_COST
		if footprints[i] != 0 and not exempt(footprints[i], p, start):
			total += BODY_COST * 10.0
	lot = link_yard[i]
	if lot != 0 and not exempt(lot, p, start):
		total += YARD_COST
	if ground_ok.is_valid():
		# Dry ground inside the wall, cached in 1 m cells (0 unknown, 1 good, 2 bad).
		var g := (cz >> 1) * (GRID_SIZE >> 1) + (cx >> 1)
		if ground_cells[g] == 0:
			ground_cells[g] = 1 if ground_ok.call((cx >> 1) - HALF + 0.5, (cz >> 1) - HALF + 0.5) else 2
		if ground_cells[g] == 2:
			total += BODY_COST
	return total

# The lane may leave its own yard through the front; streets cross the town square.
func exempt(lot: int, p: Vector2, start: Vector2) -> bool:
	if lot - 1 == link_own and p.distance_to(start) < link_half + 0.6:
		return true
	return lot > 0 and lots[lot - 1].hall and inside(plaza, 0.2, p)

# --------------------------------------------------------------- mask

func pixel(v: float) -> int:
	return clampi(int(floor((v + HALF) / CELL)), 0, SIZE)

func fill(rect: Rect2, color: Color) -> void:
	var x0 := pixel(rect.position.x)
	var y0 := pixel(rect.position.y)
	var x1 := pixel(rect.end.x)
	var y1 := pixel(rect.end.y)
	if x1 <= x0 or y1 <= y0:
		return
	mask.fill_rect(Rect2i(x0, y0, x1 - x0, y1 - y0), color)
	mark(rect)

func mark(rect: Rect2) -> void:
	var g := rect.grow(1.0)
	for cz in range(clampi(int(floor((g.position.y + HALF) / COARSE)), 0, COARSE_SIZE - 1), clampi(int(floor((g.end.y + HALF) / COARSE)), 0, COARSE_SIZE - 1) + 1):
		for cx in range(clampi(int(floor((g.position.x + HALF) / COARSE)), 0, COARSE_SIZE - 1), clampi(int(floor((g.end.x + HALF) / COARSE)), 0, COARSE_SIZE - 1) + 1):
			coarse[cz * COARSE_SIZE + cx] = 1

func street_rect(s: Dictionary) -> Rect2:
	var a: Vector2 = s.a
	var b: Vector2 = s.b
	var h: float = float(s.w) * 0.5
	return Rect2(minf(a.x, b.x) - h, minf(a.y, b.y) - h, absf(a.x - b.x) + h * 2.0, absf(a.y - b.y) + h * 2.0)

func paint() -> void:
	mask = Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	mask.fill(Color(0, 0, 0, 0))
	coarse.resize(COARSE_SIZE * COARSE_SIZE)
	coarse.fill(0)
	# Yards: earth; fully paved at level V and for the town square.
	for lot: Dictionary in lots:
		var paved: bool = lot.hall or int(lot.level) >= 5
		if own_square(lot):
			# yard flag only: grass shows round the drawn square, nothing grows on it
			fill(lot.rect, Color(0, 0, 1, 1))
			continue
		fill(lot.rect, Color(0, 1, 1, 1) if paved else Color(1, 0, 1, 1))
	# Paved forecourts from level III: from the building to the yard front, door wide.
	for lot: Dictionary in lots:
		if int(lot.level) >= 3 and not lot.hall:
			var front: float = lot.body.end.y - 0.2
			var apron := Rect2(float(lot.door_x) - DOOR_GAP * 0.5, front, DOOR_GAP, lot.rect.end.y - front + 0.1)
			fill(apron, Color(0, 1, 1, 1))
	if plaza.has_area():
		fill(plaza, Color(0, 1, 1, 1))
	# Every street is paved: lanes, gate streets and the avenue.
	for s: Dictionary in segments:
		if not s.gate:
			fill_keep(street_rect(s), Color(0, 1, 0, 1))
	for s: Dictionary in segments:
		if s.gate:
			var a: Vector2 = s.a
			var b: Vector2 = s.b
			var steps := maxi(1, ceili(a.distance_to(b) / 0.25))
			var h: float = float(s.w) * 0.5
			for k in range(steps + 1):
				var p := a.lerp(b, float(k) / steps)
				fill_keep(Rect2(p.x - h * 0.75, p.y - h * 0.75, h * 1.5, h * 1.5), Color(0, 1, 0, 1))

# Fills without lowering what is there: paving wins over earth, a yard keeps its flag.
func fill_keep(rect: Rect2, color: Color) -> void:
	var x0 := pixel(rect.position.x)
	var y0 := pixel(rect.position.y)
	var x1 := pixel(rect.end.x)
	var y1 := pixel(rect.end.y)
	if x1 <= x0 or y1 <= y0:
		return
	if color.g > 0.5:
		# Paving: overwrite earth, keep the yard flag where there is one.
		var region := mask.get_region(Rect2i(x0, y0, x1 - x0, y1 - y0))
		var paved := Image.create(x1 - x0, y1 - y0, false, Image.FORMAT_RGBA8)
		paved.fill(Color(0, 1, 0, 1))
		mask.blit_rect(paved, Rect2i(0, 0, x1 - x0, y1 - y0), Vector2i(x0, y0))
		# Restore yard flags (B) inside the region.
		var flags := region.get_data()
		var data := mask.get_region(Rect2i(x0, y0, x1 - x0, y1 - y0)).get_data()
		for i in range(2, data.size(), 4):
			data[i] = flags[i]
		mask.blit_rect(Image.create_from_data(x1 - x0, y1 - y0, false, Image.FORMAT_RGBA8, data), Rect2i(0, 0, x1 - x0, y1 - y0), Vector2i(x0, y0))
	else:
		# Earth: only where nothing is drawn yet.
		var data := mask.get_region(Rect2i(x0, y0, x1 - x0, y1 - y0)).get_data()
		for i in range(0, data.size(), 4):
			if data[i + 3] == 0:
				data[i] = 255
				data[i + 3] = 255
		mask.blit_rect(Image.create_from_data(x1 - x0, y1 - y0, false, Image.FORMAT_RGBA8, data), Rect2i(0, 0, x1 - x0, y1 - y0), Vector2i(x0, y0))
	mark(rect)

# Visual traffic is a separate field. The binary mask, 8 cm surface and exact centrelines
# must stay identical for walkers, combat slots and upgrades from a saved town.
# R cartways, G foot traffic, B ash and iron, A pale chips and stone dust.
func surface_wear() -> Image:
	if road_wear.is_empty():
		road_wear.resize(SIZE * SIZE * 4)
		var cut := 0.0
		for i in segments.size():
			var street: Dictionary = segments[i]
			var half_width := float(street.w) * 0.5
			var radius := half_width + 0.86
			var a: Vector2 = street.a.move_toward(street.b, cut)
			var b: Vector2 = street.b
			cut = 0.0
			# Consecutive legs of the same L or Z: round just the wheel
			# tracks, never the navigable corner or an intersecting lane.
			if i + 1 < segments.size() and not street.gate:
				var next: Dictionary = segments[i + 1]
				if b == next.a and street.w == next.w:
					cut = minf(half_width * 1.88, 0.46 * minf(street.a.distance_to(b), b.distance_to(next.b)))
					if cut > 0.17:
						b = b.move_toward(a, cut)
						bend_track(road_wear, b, street.b, next.a.move_toward(next.b, cut), radius, 0)
					else:
						cut = 0.0
			# Drift with the terrain over a few cart lengths. Ease to the exact
			# connection points. Keep the wheel centres inside the reserved strip.
			var length := a.distance_to(b)
			# The main entrance takes two cart widths. Flare the worn
			# shoulders at the jambs without moving the walking corridor.
			if i == 0 and street.gate:
				var axis := (b - a).normalized()
				var centre := a + axis * minf(7.0, length * 0.5)
				trace(road_wear, centre - axis, centre + axis * 1.9, 5.6, 0)
			var side := (b - a).normalized().orthogonal()
			var steps := maxi(1, ceili(length / 2.35))
			var previous := a
			for k in range(1, steps + 1):
				var t := float(k) / steps
				var p := a.lerp(b, t)
				if k < steps:
					var sweep := 0.74 * sin(p.x * 0.32 - p.y * 0.39) + 0.26 * sin(p.x * 0.61 + p.y * 0.46)
					var end_weight := smoothstep(0.0, 3.1, length * minf(t, 1.0 - t))
					p += side * sweep * end_weight * half_width * (0.23 if street.gate else 0.65)
				trace(road_wear, previous, p, radius, 0, false, k > 1)
				previous = p
	var data := road_wear.duplicate()
	for lot: Dictionary in lots:
		trace_yard(data, lot)
	return Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, data)

# Slow changes of use at 50 cm per sample. R is a yard's work area,
# G distinguishes the gate roads and avenue from the smaller lanes.
func surface_use() -> Image:
	var data := PackedByteArray()
	data.resize((SIZE >> 1) * (SIZE >> 1) * 2)
	for street: Dictionary in segments:
		if float(street.w) >= STREET:
			trace(data, street.a, street.b, float(street.w) * 0.5 + 2.75, 1, true)
	for lot: Dictionary in lots:
		if own_square(lot):
			continue
		var body: Rect2 = lot.body
		var gate := door_of(lot)
		var width := clampf(body.size.x * 0.36, 2.4, 5.6)
		# A swathe across the working front and a fan towards the entrance.
		# Eaves and outbuildings change size at each upgrade.
		var front := Vector2(body.get_center().x, minf(gate.y - 1.7, body.end.y - 0.65))
		var crossbar := Vector2(width * 0.71, 0.64 * sin(front.x + front.y))
		trace(data, front - crossbar, front + crossbar, width * 1.04, 0, true)
		trace(data, front, front.lerp(gate, 0.70), width * 0.84, 0, true)
		# Some workshops open onto the side of a raised floor. Soften its
		# edge where logs are stacked, ore is loaded or arrows collected.
		var at: Vector2 = lot.at
		match str(lot.type):
			"RES-01":
				trace(data, at + Vector2(2.9, -4.0), at + Vector2(1.8, 2.0), 3.55, 0, true)
			"RES-02", "RES-03":
				trace(data, at + Vector2(5.9, -1.8), at + Vector2(6.3, 5.8), 2.25, 0, true)
			"RES-04", "RES-05", "ALT-02", "ALT-06", "ALT-08":
				var sill := body.get_center() + Vector2(0.0, 0.64)
				trace(data, sill - crossbar, sill + crossbar, width, 0, true)
			"MIL-02":
				trace(data, at + Vector2(-2.46, -1.42), at + Vector2(3.57, -1.29), 2.84, 0, true)
	return Image.create_from_data(SIZE >> 1, SIZE >> 1, false, Image.FORMAT_RG8, data)

# Local X,Z of the low step, ramp foot or open gate of each V2 model.
# Several yards have a separate entrance for carts alongside the porch.
static func approaches(lot: Dictionary) -> Array:
	var level := int(lot.level)
	match str(lot.type):
		"ECO-01":
			var stair := Vector2(-1.6, 2.07)
			return [stair] if level == 1 else [stair, Vector2(1.95 if level <= 3 else 1.45, 6.7)]
		"ECO-02":
			var stair := Vector2(-1.2, 2.15)
			return [stair] if level <= 3 else [stair, Vector2(3.3, 2.5)]
		"ECO-03": return [Vector2(0, 1.0 if level == 1 else (2.7 if level == 2 else 7.1))]
		"ECO-04": return [Vector2(-1.8, 1.65)]
		"ECO-05": return [Vector2(0, 1.60 if level == 1 else 2.65)]
		"RES-01":
			var shed := Vector2(-3.4, 1.28)
			return [shed] if level <= 2 else [shed, Vector2(1.3, 5.96)]
		"RES-02", "RES-03": return [Vector2(0, 6.4)]
		"RES-04": return [Vector2(0, 6.4), Vector2(1, 0.42)]
		"RES-05": return [Vector2(0, 0.16)]
		"MIL-01": return [Vector2(-3.8, 0.05), Vector2(0.32, 6.4)]
		"MIL-02": return [Vector2(-4.8, 2.55), Vector2(0, 6.4)]
		"MIL-03":
			var stable := Vector2(-3.17, -0.5)
			return [stable] if level <= 3 else [stable, Vector2(-0.3, 3)]
		"MIL-04": return [Vector2(-2.8, 1.06), Vector2(-0.11, 0.8)]
		"MIL-05": return [Vector2(-3.4, 2.19 if level <= 2 else 2.88), Vector2(0.4, 6.2)]
		"SUP-01": return [Vector2(0, 3.7 if level < 3 else 4.3)]
		"SUP-02":
			var stair := Vector2(-3, 2.04)
			return [stair] if level < 5 else [stair, Vector2(4.2, 6.6)]
		"SUP-04": return [Vector2(-0.09, 3.87 if level < 5 else 4.47)]
		"SUP-05": return [Vector2(0, 1.5 if level < 5 else 2.55)]
		"ALT-02": return [Vector2(0.91, 1.9) if level == 1 else Vector2(-2.8, 2.15)]
		"ALT-05": return [Vector2(-5.52, 6.65)]
		"ALT-06": return [Vector2(-1.6, 2.8)]
		"ALT-07": return [Vector2(-3.1, 1.6)]
		"ALT-08": return [Vector2(0, 5.2)]
		"ALT-09": return [Vector2(1.8, 1.9) if level < 3 else Vector2(-3.5, 2)]
		"ALT-10": return [Vector2(0, 1.25)]
	return [Vector2(float(lot.door_x) - lot.at.x, lot.body.end.y - lot.at.y)]

func trace_yard(data: PackedByteArray, lot: Dictionary) -> void:
	var r: Rect2 = lot.rect
	var gate := door_of(lot)
	var exit: Vector2 = lot.get("exit", gate)
	var gather := gate - Vector2(0, 1.48)
	var radius := 1.94 if lot.hall else 1.20
	for local: Vector2 in approaches(lot):
		var stair: Vector2 = lot.at + local
		stair = stair.clamp(r.position, r.end)
		# Leave the threshold along its normal before turning across the yard.
		# Military yards have a drill ground in the middle, so turn after it.
		var run := maxf(0.0, gather.y - stair.y)
		var straight := 0.84 if str(lot.type).begins_with("MIL-") else 0.42
		var turn := stair + Vector2(0, run * straight)
		if absf(stair.x - gather.x) > 0.7 and run > 0.6:
			var lead := stair.lerp(turn, 0.66)
			trace(data, stair, lead, radius, 1)
			bend_track(data, lead, turn, gather, radius, 1)
		else:
			trace(data, stair, gather, radius, 1)
	trace(data, gather, gate, radius, 1)
	if exit != gate:
		if exit.y <= r.position.y + 0.01:
			# Back exit: skirt the building on the wider side.
			var x := r.position.x + 0.45 if lot.body.position.x - r.position.x > r.end.x - lot.body.end.x else r.end.x - 0.45
			var corner := Vector2(x, gather.y)
			var far := Vector2(x, exit.y + 0.52)
			var bend := minf(1.2, minf(gather.distance_to(corner), 0.4 * corner.distance_to(far)))
			var approach := corner.move_toward(gather, bend)
			trace(data, gather, approach, radius, 1)
			bend_track(data, approach, corner, corner.move_toward(far, bend), radius, 1)
			trace(data, corner.move_toward(far, bend), far.move_toward(corner, bend), radius, 1)
			bend_track(data, far.move_toward(corner, bend), far, exit, radius, 1)
		else:
			# Approach a side exit across the open forecourt.
			var corner := Vector2(lerpf(gather.x, exit.x, 0.58), gate.y - 0.18)
			bend_track(data, gather, corner, exit, radius, 1)
	# Low, broken fans of waste centred on the working floor, not the entire plot.
	match str(lot.type):
		"ALT-10", "MIL-04", "RES-03":
			trace(data, lot.at + Vector2(-1.2, 1.4), lot.at + Vector2(0.65, 2.25), 2.45, 2)
		"ALT-09", "RES-02", "ALT-02", "RES-01", "SUP-02":
			trace(data, lot.at + Vector2(-2.5, 2.9), lot.at + Vector2(1.55, 3.6), 2.2, 3)

func bend_track(data: PackedByteArray, a: Vector2, corner: Vector2, b: Vector2, radius: float, channel: int) -> void:
	var previous := a
	for k in range(1, 6):
		var t := k / 5.0
		var p := a.lerp(corner, t).lerp(corner.lerp(b, t), t)
		trace(data, previous, p, radius, channel, false, k > 1)
		previous = p

# Centreline distance survives interpolation at any zoom. Take the union at
# crossings, so the next street never paints a square end across the first.
func trace(data: PackedByteArray, a: Vector2, b: Vector2, radius: float, channel: int, broad := false, joined := false) -> void:
	# On a joined stroke the previous segment has filled the starting
	# disk. Only the perpendicular cut and the round far end are needed.
	var direction := (b - a).normalized()
	var cap := direction.orthogonal().abs() * radius if joined else Vector2.ONE * radius
	var lo := (a - cap).min(b - Vector2.ONE * radius)
	var hi := (a + cap).max(b + Vector2.ONE * radius)
	var lod := 1 if broad else 0
	var step := CELL * (1 << lod)
	var stride := 2 if broad else 4
	var size := SIZE >> lod
	var x0 := pixel(lo.x) >> lod
	var x1 := mini(size, (pixel(hi.x) >> lod) + 1)
	var length := a.distance_to(b)
	for y in range(pixel(lo.y) >> lod, mini(size, (pixel(hi.y) >> lod) + 1)):
		var p := Vector2((x0 + 0.5) * step - HALF, (y + 0.5) * step - HALF) - a
		var idx := (y * size + x0) * stride + channel
		for x in range(x0, x1):
			var d := (p - direction * clampf(p.dot(direction), 0.0, length)).length()
			if d < radius:
				data[idx] = maxi(data[idx], int(255.0 * (1.0 - d / radius)))
			p.x += step
			idx += stride

func covered(x: float, z: float) -> bool:
	if mask == null:
		return false
	var px := pixel(x)
	var py := pixel(z)
	if px >= SIZE or py >= SIZE or px <= 0 or py <= 0:
		return false
	return mask.get_pixel(px, py).a > 0.5

func coarse_cell(cx: int, cz: int) -> bool:
	return coarse[cz * COARSE_SIZE + cx] == 1

# Every street as [a, b, half width] for the vegetation tests.
func street_lines() -> Array:
	var out: Array = []
	for s: Dictionary in segments:
		out.append([s.a, s.b, float(s.w) * 0.5])
	return out
