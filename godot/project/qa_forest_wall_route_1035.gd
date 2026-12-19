extends SceneTree
## Build 1035 «лошадь идёт сквозь забор» (the owner's PC video, Town Hall V, «Bring the people home:
## Charcoal Ring»): the squad walked the trail at the foot of the city wall and through it, and the home
## reception (server node (-8, -52)) lay on the wall / in the yard once the wall had grown. This QA plays
## the forest squad's walks against the real city wall of hall I–V layouts (main.tscn, fixture states
## through a stub transport, no network) and measures every pose the actor director gives:
##  A. walks, sampled every 0.25 m of the leading point (all slots: the captain, two soldiers, the mare,
##     the three rescued people of an escort): escort home from every site, out from home to every site,
##     the prologue step home → horse origin and back; rest poses at the reception and at the origin, the
##     mare's spot, the reception anchor (label / beacon / camera / taps). A pose fails when a body (person
##     0.35 m, the mare as three 0.4 m discs along her heading) reaches into the yard or the masonry
##     (wall ring + footing half-width, tower and gate-house footprints, the main gate scene); only the
##     rescued people may cross inside a gate opening. Timing: each walk still ends at the server's
##     arriveAt, its speed stays within 1.3× the server's;
##  B. live frames (--fixed-fps 30): the last 45 s of the Charcoal Ring escort, the arrival beat and the
##     people going home, the prologue step; every rig's real position each frame;
##  C. with -- --out=<dir> and a renderer: stills from the game camera (hall V approach, at the reception,
##     the south trail of the owner's video) and top-down overviews of the route vs the wall (hall III, V).
##   godot --headless --path godot/project --fixed-fps 30 -s qa_forest_wall_route_1035.gd [-- --quick]
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot/project --rendering-driver opengl3 \
##     --fixed-fps 30 -s qa_forest_wall_route_1035.gd -- --out=/abs/dir [--only=approach,overview]
## Run with DRENOVAR_LANGUAGE=ru or en: no caption is compared.
## Build 1035, solids (task #12): with -- --solids every sampled pose is also measured against the forest's solids
## (march_lanes.gd's city table: the forest layer's trees, rocks, fallen trunks and landmarks, the town's trees and
## building lots), a pose already inside the wall left to A.

const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const CityWalls = preload("res://src/city_walls.gd")
const PathMotion = preload("res://src/forest_rescue/game/path_motion.gd")
const FPS := 30.0
const HOME := "lf_home_reception"
const ORIGIN := "lf_horse_origin"
const PERSON := 0.35
const MARE := 0.4
const MARE_HALF := 1.1
const ESCORT_SPEED := 1.6
const SQUAD_SPEED := 2.4
const STEP_M := 0.25
## Every building on every plot (the wall bulges round each), a stone wall of the hall's level.
const FILL_TYPES := ["RES-01", "RES-04", "MIL-01", "ECO-04", "ECO-01", "MIL-02", "MIL-03", "RES-02", "RES-03",
	"RES-05", "ECO-03", "SUP-01", "SUP-02", "SUP-04", "SUP-05", "MIL-04", "MIL-05"]
const DISTRICTS := {"south": Vector2(0, 45), "north": Vector2(4, -50), "west": Vector2(-45, 12)}

class StubHost extends Node:
	var main: Node
	var busy := false
	var replies: Array = []
	func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
		return replies.pop_front() if not replies.is_empty() else {"error":"Сервер недоступен"}
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass

var game: Node
var forest: Node
var actors: Node
var clock := 0.0
var checks := 0
var failures: Array[String] = []
var out := ""
var only: PackedStringArray = []
var quick := false
var plans := ""
var towers: Array = []
var gate_boxes: Array = []
var gate_openings: Array = []
var wall_half := 0.5
var last_cause := ""
var totals := {"samples": 0, "hits": 0}
var early_stop := 0.0
var lines: Array[String] = []
var solids_mode := false
var forest_table = null
var forest_report := {}
var forest_totals := {"samples": 0, "hits": 0}
var last_forest := 0.0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=").split(",")
		elif arg == "--quick":
			quick = true
		elif arg.begins_with("--plans="):
			plans = arg.trim_prefix("--plans=")
		elif arg == "--solids":
			solids_mode = true
	call_deferred("run")


func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		printerr("QA_WALL_ROUTE FAIL: ", detail)


func note(text: String) -> void:
	print(text)
	lines.append(text)


func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))


func frames(count: int) -> void:
	for i in count:
		clock += 1000.0 / FPS
		forest.client.manual_clock_ms = clock
		await process_frame


# ------------------------------------------------------------------ scenario states
## The city of a hall level: "fixture" = the four starter buildings (no "walls and gate": a palisade),
## "all" = a building on every plot and "walls and gate" of the hall's level (stone from IV).
func city_for(base: Dictionary, hall: int, layout: String, district: String) -> Dictionary:
	var city: Dictionary = base.duplicate(true)
	var buildings: Array = []
	buildings.append({"id": "building-v1-0", "type": "ECO-05", "plotId": "v1-0", "level": hall})
	var data: Dictionary = game.data
	var cleared: Array = ["v1-0"]
	if layout == "fixture":
		for entry in [["v1-1", "RES-01"], ["v1-2", "RES-04"], ["v1-3", "MIL-01"]]:
			buildings.append({"id": "building-" + entry[0], "type": entry[1], "plotId": entry[0], "level": 1})
			cleared.append(entry[0])
	else:
		var n := 0
		for plot in data.plots:
			if plot.id == "v1-0":
				continue
			var type: String = "SUP-03" if plot.id == "v1-15" else FILL_TYPES[n % FILL_TYPES.size()]
			n += 1
			buildings.append({"id": "building-" + plot.id, "type": type, "plotId": plot.id, "level": hall if type == "SUP-03" else clampi(1 + n % 3, 1, hall)})
			cleared.append(plot.id)
	city.buildings = buildings
	city.kingdom.clearedPlots = cleared
	var spot: Variant = DISTRICTS.get(district)
	city.military.garrison = null if spot == null else {"id": "garrison-terrace", "x": spot.x, "z": spot.y, "halfWidth": 14, "halfDepth": 11,
		"elevation": float(game.stage.raw_city_height(spot.x, spot.y)) + 0.65}
	return city


## Server-style path (atlas server samples) from a node over the trail network to the horse origin, then
## the 3 m spur to the home reception (navgraph.mjs HOME_OFFSET_Z).
func server_path_home(from_id: String) -> Array:
	var atlas = forest.world.atlas
	var points: Array = []
	for leg in atlas.trail_legs(from_id, ORIGIN):
		var route: Dictionary = atlas.routes[leg[0]]
		var samples: PackedVector3Array = route.server_points.duplicate()
		if not leg[1]:
			samples.reverse()
		for p in samples:
			if points.is_empty() or Vector2(p.x - float(points.back().x), p.z - float(points.back().z)).length() > 0.05:
				points.append({"x": p.x, "y": 6.78, "z": p.z})
	var origin: Vector3 = atlas.horse_origin
	if points.is_empty():
		points.append({"x": origin.x, "y": origin.y, "z": origin.z})
	points.append({"x": -8.0, "y": origin.y, "z": -52.0})
	return points


static func path_length(path: Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += Vector2(float(path[i].x) - float(path[i - 1].x), float(path[i].z) - float(path[i - 1].z)).length()
	return total


func make_move(path: Array, depart: float, speed: float, target: String, kind: String) -> Dictionary:
	var length := path_length(path)
	return {"path": path, "departAt": depart, "arriveAt": depart + length / speed * 1000.0, "targetId": target,
		"speed": speed, "kind": kind, "length": length}


func site_poi(adv: Dictionary, site_id: String) -> Dictionary:
	for poi in adv.pois:
		if String(poi.get("id", "")) == site_id:
			return poi
	return {}


## state: "escort" (site → home, the people behind), "out" (home → site), "prologue" (home → origin),
## "to_home" (origin → home), "rest_home", "rest_origin". elapsed: seconds since the move departed.
func adventure_state(city: Dictionary, kind: String, site_id: String, elapsed: float) -> Dictionary:
	var base_name := "site01_escort_walking"
	var st: Dictionary = fixture(base_name)
	st.city = city
	var adv: Dictionary = st.adventure
	var now := float(adv.serverTime)
	var depart := now - elapsed * 1000.0
	adv.escort = null
	adv.squad.erase("move")
	adv.horse.erase("move")
	adv.squad.busy = null
	adv.horse.mood = "calm"
	var bits := PackedByteArray()
	bits.resize(392)
	bits.fill(255)
	adv.fog.visibleBase64 = Marshalls.raw_to_base64(bits)
	adv.fog.revision = 9000 + randi() % 999
	# Every site's POI (the escort fixture carries site 01 only): all people home, except the escorted ones.
	var all_pois: Array = []
	for poi in fixture("boss_unlocked").adventure.pois:
		if String(poi.get("kind", "")) == "site":
			poi.discovered = true
			poi.available = true
			poi.cagePose = "open"
			if poi.get("guardian") is Dictionary:
				poi.guardian.state = "defeated"
			for person in poi.get("captives", []):
				person.state = "home"
		all_pois.append(poi)
	adv.pois = all_pois
	match kind:
		"escort":
			var path := server_path_home(site_id)
			var move := make_move(path, depart, ESCORT_SPEED, HOME, "escort")
			var horse_move: Dictionary = move.duplicate(true)
			horse_move.arriveAt = float(move.arriveAt) - 1500.0
			adv.squad.move = move
			adv.squad.busy = "escort"
			adv.squad.node = site_id + ":cage"
			adv.horse.move = horse_move
			adv.horse.node = site_id + ":cage"
			var poi := site_poi(adv, site_id)
			var ids: Array = []
			for person in poi.get("captives", []):
				person.state = "escorted"
				ids.append(String(person.id))
			poi.cagePose = "open"
			poi.step = 4
			if poi.get("guardian") is Dictionary:
				poi.guardian.state = "defeated"
			adv.escort = {"siteId": site_id, "captiveIds": ids, "move": move.duplicate(true), "state": "walking",
				"departAt": move.departAt, "arriveAt": move.arriveAt, "arrivedAt": null}
		"out":
			var back := server_path_home(site_id)
			back.reverse()
			var move := make_move(back, depart, SQUAD_SPEED, site_id, "walk")
			var horse_move: Dictionary = move.duplicate(true)
			horse_move.arriveAt = float(move.arriveAt) - 1500.0
			adv.squad.move = move
			adv.squad.node = HOME
			adv.horse.move = horse_move
			adv.horse.node = HOME
		"prologue", "to_home":
			var a := {"x": -8.0, "y": 6.783, "z": -52.0}
			var b := {"x": -8.0, "y": 6.783, "z": -55.0}
			var move := make_move([a, b] if kind == "prologue" else [b, a], depart, 1.8, ORIGIN if kind == "prologue" else HOME, "walk")
			adv.squad.move = move
			adv.squad.node = HOME if kind == "prologue" else ORIGIN
			adv.horse.node = ORIGIN
		"rest_home":
			adv.squad.node = HOME
			adv.squad.position = {"x": -8.0, "y": 6.783, "z": -52.0}
			adv.horse.node = HOME
		"rest_origin":
			adv.squad.node = ORIGIN
			adv.squad.position = {"x": -8.0, "y": 6.783, "z": -55.0}
			adv.horse.node = ORIGIN
	return st


func apply(st: Dictionary) -> void:
	game.close_modal()
	actors.on_stage_changed()
	actors.first_state = true
	forest.client.adv = {}
	forest.client.primed = false
	clock = float(st.adventure.serverTime)
	forest.client.manual_clock_ms = clock
	game.showing_cached_state = true
	game.accept(st)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	await frames(3)
	read_masonry()


# ------------------------------------------------------------------ the wall as the QA sees it
## Tower / gate-house footprints (the wall's own batches), the main gate scene's boxes, gate openings.
func read_masonry() -> void:
	towers.clear()
	gate_boxes.clear()
	gate_openings.clear()
	var walls = game.stage.walls
	if not walls.visible or walls.radii.size() != CityWalls.SAMPLES:
		return
	wall_half = (float(CityWalls.style(walls.wall_level).thick) + 0.55) * 0.5
	var parts := {}
	walls.collect(parts)
	for xf: Transform3D in parts.get("tower_footing", {}).get("transforms", []):
		towers.append({"origin": Vector2(xf.origin.x, xf.origin.z), "ax": Vector2(xf.basis.x.x, xf.basis.x.z).normalized(),
			"az": Vector2(xf.basis.z.x, xf.basis.z.z).normalized(), "half": xf.basis.get_scale().x * 0.5})
	var gate_node: Variant = game.stage.get("gate_node")
	if gate_node is Node3D and is_instance_valid(gate_node):
		# The "walls and gate" scene (SUP-03-N.tscn, one mesh): its masonry above 1.2 m covers local
		# x ±6.5, z −2.3…1.8 (the ground plates reach ±6.4 in z); the arch passage is |x| < 1.2.
		var xf: Transform3D = (gate_node as Node3D).global_transform
		gate_boxes.append({"inv": xf.affine_inverse(), "scale": xf.basis.get_scale().x})
	for k in walls.gates.size():
		var g: int = walls.gates[k]
		var h: int = walls.gate_half(k)
		var left: Vector2 = walls.wall_point(g - h)
		var right: Vector2 = walls.wall_point(g + h)
		gate_openings.append({"mid": (left + right) * 0.5, "along": (right - left).normalized(), "half": left.distance_to(right) * 0.5,
			"out": walls.direction(g), "main": k == 0})


## Depth (m) a body disc of `radius` at p reaches into the yard or the masonry (0 = clear). Inside a gate
## opening the yard test is waived when allow_gate (the people going home); the gate towers still count.
func wall_depth(p: Vector3, radius: float, allow_gate := false) -> float:
	var walls = game.stage.walls
	if not walls.visible or walls.radii.size() != CityWalls.SAMPLES:
		return 0.0
	var q := Vector2(p.x, p.z)
	var worst := 0.0
	var depth: float = walls.radius_at(p.x, p.z) + wall_half + radius - q.distance_to(walls.center)
	if depth > 0.0 and not (allow_gate and in_gate_opening(q, radius)):
		worst = depth
	for t: Dictionary in towers:
		var d: Vector2 = q - t.origin
		var lx := absf(d.dot(t.ax))
		var lz := absf(d.dot(t.az))
		var reach: float = t.half + radius
		if lx < reach and lz < reach:
			worst = maxf(worst, minf(reach - lx, reach - lz))
	if worst > 0.0:
		last_cause = "wall ring" if depth >= worst else "tower"
	for box: Dictionary in gate_boxes:
		var local: Vector3 = (box.inv as Transform3D) * Vector3(p.x, 0.0, p.z)
		var r: float = radius / float(box.scale)
		var dx := 6.5 + r - absf(local.x)
		var dz := minf(local.z - (-2.3 - r), (1.8 + r) - local.z)
		if dx > 0.0 and dz > 0.0 and not (allow_gate and absf(local.x) < 1.2):
			var d := minf(dx, dz) * float(box.scale)
			if d > worst:
				worst = d
				last_cause = "main gate scene"
	return worst


func in_gate_opening(q: Vector2, radius: float) -> bool:
	for g: Dictionary in gate_openings:
		var d: Vector2 = q - g.mid
		if absf(d.dot(g.along)) <= float(g.half) - radius - 1.6 and d.dot(g.out) > -14.0 and d.dot(g.out) < 6.0:
			return true
	return false


## Worst depth of a pose: a person's disc, or the mare's three discs along her heading.
func pose_depth(p: Vector3, yaw: float, who: String, allow_gate := false, guarded := false) -> float:
	last_forest = forest_depth(p if guarded else forest_guarded(p, yaw, who), yaw, who)
	if who == "horse":
		var fwd := Vector3(sin(yaw), 0, cos(yaw)) * MARE_HALF
		return maxf(wall_depth(p, MARE), maxf(wall_depth(p + fwd, MARE), wall_depth(p - fwd, MARE)))
	return wall_depth(p, PERSON, allow_gate)


# ------------------------------------------------------------------ A. sampled walks
var report: Dictionary = {}

## The pose as the director places it (place() → wall_guard.keep_out: the forest's solids, build 1035 task #12).
func forest_guarded(p: Vector3, yaw: float, who: String) -> Vector3:
	var guard: Variant = actors.get("wall_guard") if forest_table != null else null
	if guard == null or not guard.has_method("forest_out"):
		return p
	return guard.forest_out(p, who == "horse", yaw)


## How deep a pose stands in the forest's solids (--solids): a person's disc, the mare's three.
func forest_depth(p: Vector3, yaw: float, who: String) -> float:
	if forest_table == null:
		return 0.0
	var discs: Array = [[Vector2(p.x, p.z), PERSON]]
	if who == "horse":
		var fwd := Vector2(sin(yaw), cos(yaw)) * MARE_HALF
		discs = [[Vector2(p.x, p.z), MARE], [Vector2(p.x, p.z) + fwd, MARE], [Vector2(p.x, p.z) - fwd, MARE]]
	var worst := 0.0
	for d: Array in discs:
		worst = maxf(worst, float(d[1]) - forest_table.clearance(d[0], float(d[1]) + 0.05))
	return worst


## The guard's own table (wall_guard.gd forest_refresh) built for this city before the poses are measured.
func guard_ready() -> void:
	var guard: Variant = actors.get("wall_guard")
	if guard == null or not guard.has_method("forest_refresh"):
		return
	for attempt in 600:
		guard.forest_refresh(game.stage)
		if guard.forest_ready:
			return
		await frames(1)


func tally_forest(label: String, who: String, wall: float, p: Vector3) -> void:
	if forest_table == null or wall > 0.02:
		return
	var key := label + "|" + who
	if not forest_report.has(key):
		forest_report[key] = {"samples": 0, "hits": 0, "worst": 0.0, "at": Vector3.ZERO}
	var entry: Dictionary = forest_report[key]
	entry.samples += 1
	forest_totals.samples += 1
	if last_forest > 0.02:
		entry.hits += 1
		forest_totals.hits += 1
		if last_forest > float(entry.worst):
			entry.worst = last_forest
			entry.at = p


func tally(label: String, who: String, depth: float, p: Vector3) -> void:
	if who != "route_dots":
		tally_forest(label, who, depth, p)
	var key := label + "|" + who
	if not report.has(key):
		report[key] = {"samples": 0, "hits": 0, "worst": 0.0, "at": Vector3.ZERO}
	var entry: Dictionary = report[key]
	entry.samples += 1
	totals.samples += 1
	if depth > 0.02:
		entry.hits += 1
		totals.hits += 1
		if depth > float(entry.worst):
			entry.worst = depth
			entry.at = p
			entry.cause = last_cause


func reset_walk_caches() -> void:
	actors.routes.clear()
	actors.walk_plans.clear()
	actors.walk_from = {}
	actors.motion.clear()
	actors.handoffs.clear()
	actors.predicted = {}


## Samples a server move of the squad / mare / escort the way update_squad / update_horse / update_captives
## pose them, every STEP_M of the presentation route's leading point, to 2 s past arriveAt.
func sample_walk(label: String, with_people: bool) -> Dictionary:
	reset_walk_caches()
	var squad: Dictionary = forest.client.squad()
	var move: Dictionary = squad.move
	var horse: Dictionary = forest.client.adv.horse
	var horse_move: Variant = horse.get("move")
	var walk: Dictionary = forest.client.escort() if with_people else {}
	var depart := float(move.departAt)
	var arrive := float(move.arriveAt)
	var progress: Dictionary = actors.move_progress(move, depart)
	var route: Dictionary = progress.route
	var seconds := (arrive - depart) / 1000.0
	var speed := float(route.total) / maxf(seconds, 0.01)
	var server_speed := float(move.length) / maxf(seconds, 0.01)
	var step := STEP_M / maxf(speed, 0.1) * 1000.0
	var people: Array = forest.client.poi(String(walk.get("siteId", ""))).get("captives", []) if with_people else []
	var t := depart
	var stopped_at := INF
	var count: int = actors.squad_member_count()
	while t <= arrive + 2000.0:
		for index in count:
			var pose: Dictionary = actors.squad_pose(index, t)
			if index == 0 and stopped_at == INF and not bool(pose.get("moving", false)) and t > depart + 500.0:
				stopped_at = t
			tally(label, "squad_%d" % index, pose_depth(pose.position, float(pose.get("yaw", 0.0)), "squad"), pose.position)
		if horse_move is Dictionary:
			var hp: Dictionary = actors.move_progress(horse_move, t)
			var target_id := String(horse_move.get("targetId", ""))
			var hw: Dictionary = actors.walk_pose("horse", String(hp.key), hp.route, float(hp.distance), float(hp.speed), bool(hp.arrived), actors.horse_rest_for(target_id))
			tally(label, "horse", pose_depth(hw.position, float(hw.yaw), "horse"), hw.position)
		if with_people and walk.get("move") is Dictionary:
			for index in people.size():
				var sample: Dictionary = actors.move_sample(walk.move, t, 1.7 + 1.5 * index)
				if float(sample.behind) < 0.0:
					continue
				var tangent: Vector3 = sample.tangent
				var side := Vector3(tangent.z, 0, -tangent.x)
				var p: Vector3 = sample.position + side * [0.5, -0.5, 0.0][index % 3]
				tally(label, "people", pose_depth(p, 0.0, "people"), p)
		t += step
	# The golden route dots follow this same route (update_ribbon): its centre line every 0.5 m.
	var along := 0.0
	while along <= float(route.total):
		var c: Vector3 = PathMotion.sample(route, along).position
		tally(label, "route_dots", wall_depth(c, 0.3), c)
		along += 0.5
	# The walk ends exactly on the server's arrival.
	var at_arrival := PathMotion.travelled(move, route, arrive)
	check(absf(at_arrival - float(route.total)) < 0.01, "%s: the walk ends at arriveAt" % label)
	var settled: Dictionary = actors.squad_pose(0, arrive)
	check(not bool(settled.get("moving", false)), "%s: the captain stands at arriveAt" % label)
	# …and not long before it (a route that overshot its end and turned back stopped him early).
	check(arrive - stopped_at <= 2500.0 or seconds < 4.0, "%s: the captain stops %.1f s before arriveAt" % [label, (arrive - stopped_at) / 1000.0])
	early_stop = maxf(early_stop, (arrive - stopped_at) / 1000.0 if seconds >= 4.0 else 0.0)
	return {"route": route, "speed": speed, "server_speed": server_speed}


func sample_rest(label: String, node: String) -> void:
	reset_walk_caches()
	for index in actors.squad_member_count():
		var pose: Dictionary = actors.squad_rest_pose(index, node)
		tally(label, "squad_%d" % index, pose_depth(pose.position, float(pose.get("yaw", 0.0)), "squad"), pose.position)
	var horse := actors.horse_rest_for(node) as Vector3
	tally(label, "horse", pose_depth(horse, 0.0, "horse"), horse)
	var anchor: Vector3 = forest.target_position(node)
	tally(label, "anchor", wall_depth(anchor, 1.2), anchor)
	if node == HOME:
		# The base arrival spots (run_arrival) and the supply pile, where the director has no own hook.
		var guard: Variant = actors.get("wall_guard")
		for index in 3:
			var spot := anchor + Vector3(-1.3 + 1.3 * index, 0, 1.6)
			if guard != null:
				spot = guard.arrival_spot(anchor, index)
			tally(label, "people_home", wall_depth(spot, PERSON), spot)
		var pile := anchor + Vector3(-3.4, 0, 0.6) if guard == null else guard.supplies_spot(anchor) as Vector3
		tally(label, "supplies", wall_depth(pile, 0.9), pile)
		# The preview dots of the next walk (update_preview: the trail from here to a site, bent like the walks).
		for site_id in ["lf_site_01", "lf_site_06"]:
			var trail: Variant = forest.world.trail_path(HOME, site_id)
			if trail is PackedVector3Array and trail.size() >= 2:
				var line: Array = Array(trail)
				if guard != null:
					line = guard.route(line, guard.moved_anchors())
				var preview_route := PathMotion.build(line)
				var d := 0.0
				while d <= float(preview_route.total):
					var c: Vector3 = PathMotion.sample(preview_route, d).position
					tally(label, "preview_dots", wall_depth(c, 0.3), c)
					d += 0.5
	var spots: Dictionary = actors.horse_origin_spots()
	if not spots.is_empty():
		tally(label, "origin_spot_horse", pose_depth(spots.horse, 0.0, "horse"), spots.horse)
		tally(label, "origin_spot_squad", wall_depth(spots.squad, PERSON), spots.squad)


func flush(config: String) -> void:
	var keys := report.keys()
	keys.sort()
	var bad := 0
	var samples := 0
	for key in keys:
		var e: Dictionary = report[key]
		samples += int(e.samples)
		if int(e.hits) > 0:
			bad += int(e.hits)
			note("  HIT %s: %d / %d samples inside, worst %.2f m at (%.1f, %.1f) (%s)" % [key, e.hits, e.samples, e.worst, e.at.x, e.at.z, e.get("cause", "")])
	note("CONFIG %s: %d samples, %d inside the wall" % [config, samples, bad])
	check(bad == 0, "%s: %d sampled poses inside the wall / masonry" % [config, bad])
	report.clear()
	if forest_table != null:
		var fkeys := forest_report.keys()
		fkeys.sort()
		var fbad := 0
		var fsamples := 0
		for key in fkeys:
			var e: Dictionary = forest_report[key]
			fsamples += int(e.samples)
			if int(e.hits) > 0:
				fbad += int(e.hits)
				note("  FOREST HIT %s: %d / %d samples in a tree / rock, worst %.2f m at (%.1f, %.1f) — %s" % [key, e.hits, e.samples, e.worst, e.at.x, e.at.z,
					load("res://qa_solids_1035.gd").nearest_solid(forest_table, Vector2(e.at.x, e.at.z))])
		note("FOREST %s: %d samples, %d in a tree, rock or building" % [config, fsamples, fbad])
		check(fbad == 0, "%s: %d sampled poses in the forest's solids" % [config, fbad])
		forest_report.clear()


func run_config(hall: int, layout: String, district: String, sites: Array) -> void:
	var base_city: Dictionary = fixture("site01_escort_walking").city
	var city := city_for(base_city, hall, layout, district)
	var config := "hall%d_%s_%s" % [hall, layout, district]
	var started := Time.get_ticks_msec()
	var worst_ratio := 0.0
	if solids_mode:
		await apply(adventure_state(city, "escort", sites[0], 1.0))
		forest_table = load("res://src/field_march/field_solids.gd").new()
		forest_table.with_marks = false  # the sites' landmarks are the squad's destinations
		load("res://src/march_lanes.gd").slice_override = 200000
		await forest_table.prepare(game.stage)
		await guard_ready()
	for site_id in sites:
		await apply(adventure_state(city, "escort", site_id, 1.0))
		var result := sample_walk("escort_" + site_id.trim_prefix("lf_site_"), true)
		worst_ratio = maxf(worst_ratio, float(result.speed) / float(result.server_speed))
		await apply(adventure_state(city, "out", site_id, 1.0))
		result = sample_walk("out_" + site_id.trim_prefix("lf_site_"), false)
		worst_ratio = maxf(worst_ratio, float(result.speed) / float(result.server_speed))
	var fastest := 0.0
	for kind in ["prologue", "to_home"]:
		await apply(adventure_state(city, kind, "", 0.2))
		var result := sample_walk(kind, false)
		fastest = maxf(fastest, float(result.speed))
	note("CONFIG %s: the 3 m spur home ↔ horse origin drawn at %.2f m/s (server 1.8)" % [config, fastest])
	check(fastest <= 3.6, "%s: the spur walk is drawn at %.2f m/s (> the squad's run, 3.6)" % [config, fastest])
	await apply(adventure_state(city, "rest_home", "", 0.0))
	sample_rest("rest_home", HOME)
	await apply(adventure_state(city, "rest_origin", "", 0.0))
	sample_rest("rest_origin", ORIGIN)
	check_ribbon(config)
	var home_at: Vector3 = forest.target_position(HOME)
	var origin_at: Vector3 = forest.target_position(ORIGIN)
	var guard: Variant = actors.get("wall_guard")
	var seen := "" if guard == null or not guard.active else " (camera sees %d%% / %d%%, open ground %s / %s)" % [
		roundi(100.0 * (1.0 - guard.hidden(home_at))), roundi(100.0 * (1.0 - guard.hidden(origin_at))),
		guard.known(Vector2(home_at.x, home_at.z)), guard.known(Vector2(origin_at.x, origin_at.z))]
	note("CONFIG %s: reception (%.1f, %.1f), mare's spot (%.1f, %.1f)%s" % [config, home_at.x, home_at.z, origin_at.x, origin_at.z, seen])
	if guard != null and guard.active:
		note("CONFIG %s: guard tables %.1f ms, last anchor search %.1f ms" % [config, guard.build_usec / 1000.0, guard.anchor_usec / 1000.0])
		if OS.get_environment("QA_SIGHT_DEBUG") == "1":
			var base := Vector2(home_at.x, home_at.z)
			for step in range(1, 56):
				var dist := step * 0.5
				var q: Vector2 = base + guard.CAMERA_DIR * dist
				var band: float = absf(q.distance_to(guard.center) - guard.ring(guard.line_r, q.x, q.y))
				if band <= guard.half_width + 0.4:
					note("  sight %.1f m: wall band %.2f, ground %.2f vs spot %.2f, ray feet %.2f, wall top %.2f" % [dist, band,
						float(game.stage.walls.height_at.call(q.x, q.y)), home_at.y, home_at.y + 0.4 + dist * guard.CAMERA_RISE,
						float(game.stage.walls.height_at.call(q.x, q.y)) + guard.wall_height])
	var walls = game.stage.walls
	note("CONFIG %s: wall %s level %d, gates %s, speed ratio max %.3f, earliest stop %.1f s before arrival (%.1f s)" % [config,
		"shown" if walls.visible else "hidden", walls.wall_level, str(Array(walls.gates)), worst_ratio, early_stop, (Time.get_ticks_msec() - started) / 1000.0])
	early_stop = 0.0
	check(worst_ratio <= 1.3, "%s: a walk is drawn %.2f× faster than the server's (≤ 1.3)" % [config, worst_ratio])
	flush(config)


## The drawn dirt ribbon (ForestWorld DirtPaths, the same bend as the routes): its 2.7 m band clear of the
## masonry, on dry ground. Base code has no bend: the atlas trail itself is measured.
func check_ribbon(config: String) -> void:
	var world = forest.world
	var guard: Variant = world.get("wall_guard")
	if guard != null:
		guard.refresh(game.stage)
	var hits := 0
	var wet := 0
	var worst := 0.0
	var at := Vector3.ZERO
	var count := 0
	for route in world.atlas.routes:
		for p: Vector3 in route.points:
			if maxf(absf(p.x), absf(p.z)) < 56.0 and route.from != ORIGIN and route.to != ORIGIN:
				continue
			var q: Vector3 = guard.bend(p) if guard != null else p
			count += 1
			var depth := wall_depth(q, 1.35)
			if depth > 0.02:
				hits += 1
				if depth > worst:
					worst = depth
					at = q
			if q != p and float(game.stage.sample_city(q.x, q.z)) < -0.25:
				wet += 1
				if wet == 1:
					note("  wet bend: %s (%.1f, %.1f) → (%.1f, %.1f)" % [route.id, p.x, p.z, q.x, q.z])
	note("RIBBON %s: %d trail points, %d within 1.35 m of the wall%s, %d moved onto water" % [config, count, hits,
		(" (worst %.2f m at (%.1f, %.1f))" % [worst, at.x, at.z]) if hits > 0 else "", wet])
	check(hits == 0, "%s: the drawn trail runs into the wall at %d points" % [config, hits])
	check(wet == 0, "%s: the bent trail runs into the river at %d points" % [config, wet])


# ------------------------------------------------------------------ B. live frames
func rig_ids() -> Array:
	var ids: Array = []
	for id in actors.rigs:
		var id_s := String(id)
		if id_s == "horse" or id_s.begins_with("squad_") or id_s.begins_with("lf_captive_"):
			ids.append(id_s)
	return ids


func live_check(label: String, seconds: float, people_may_enter := false) -> Dictionary:
	var forest_hits := 0
	var forest_worst := 0.0
	var forest_at := ""
	var hits := 0
	var samples := 0
	var worst := 0.0
	var worst_at := ""
	var max_step := 0.0
	var step_at := ""
	var last := {}
	var trace := OS.get_environment("QA_TRACE") == "1"
	for f in int(seconds * FPS):
		await frames(1)
		if trace and f % 60 == 0:
			var parts: PackedStringArray = []
			for id in rig_ids():
				var r = actors.rigs[id]
				var st: Dictionary = actors.motion.get(id, {})
				if id.begins_with("lf_captive_") and not st.is_empty():
					parts.append("%s(%.1f,%.1f)%s%s" % [id.right(1), st.position.x, st.position.z, "v" if r.visible else "h", "x" if actors.exiting.has(id) else ""])
			note("TRACE %s t=%.0fs %s" % [label, f / FPS, " ".join(parts)])
		for id in rig_ids():
			var rig = actors.rigs[id]
			if not is_instance_valid(rig) or not rig.visible:
				last.erase(id)   # (hidden: out of the camera's live range; its next step is no jump)
				continue
			var state: Dictionary = actors.motion.get(id, {})
			if state.is_empty():
				continue
			var p: Vector3 = state.position
			var who := "horse" if id == "horse" else ("people" if id.begins_with("lf_captive_") else "squad")
			var depth := pose_depth(p, float(state.get("yaw", 0.0)), who, people_may_enter and who == "people", true)
			samples += 1
			if forest_table != null and depth <= 0.02 and last_forest > 0.02:
				forest_hits += 1
				if last_forest > forest_worst:
					forest_worst = last_forest
					forest_at = "%s at (%.1f, %.1f): %s" % [id, p.x, p.z, load("res://qa_solids_1035.gd").nearest_solid(forest_table, Vector2(p.x, p.z))]
			if last.has(id):
				var step := Vector2(p.x - last[id].x, p.z - last[id].z).length()
				if step > max_step:
					max_step = step
					step_at = "%s frame %d (%.1f, %.1f) → (%.1f, %.1f)" % [id, f, last[id].x, last[id].z, p.x, p.z]
			last[id] = p
			if depth > 0.02:
				hits += 1
				if depth > worst:
					worst = depth
					worst_at = "%s at (%.1f, %.1f)" % [id, p.x, p.z]
	note("LIVE %s: %d rig-frames, %d inside the wall%s, max step %.2f m/frame (%s)" % [label, samples, hits,
		(" (worst %.2f m: %s)" % [worst, worst_at]) if hits > 0 else "", max_step, step_at])
	check(hits == 0, "%s: %d rig-frames inside the wall (worst %.2f m %s)" % [label, hits, worst, worst_at])
	if forest_table != null:
		note("LIVE_FOREST %s: %d rig-frames in a tree, rock or building%s" % [label, forest_hits, (" (worst %.2f m: %s)" % [forest_worst, forest_at]) if forest_hits > 0 else ""])
		check(forest_hits == 0, "%s: %d rig-frames in the forest's solids" % [label, forest_hits])
	return {"hits": hits, "samples": samples}


func preload_rigs() -> void:
	for attempt in 60:
		var loading := false
		for id in actors.rigs:
			var rig = actors.rigs[id]
			if is_instance_valid(rig) and rig.load_state == "loading":
				rig.poll_load(true)
				loading = loading or rig.load_state == "loading"
		await frames(1)
		if not loading:
			break


func run_live(hall: int, layout: String, district: String) -> void:
	var city := city_for(fixture("site01_escort_walking").city, hall, layout, district)
	var label := "hall%d_%s_%s" % [hall, layout, district]
	# The Charcoal Ring escort: the last 45 s of the walk, the arrival, the people going home.
	var st := adventure_state(city, "escort", "lf_site_06", 1.0)
	var arrive := float(st.adventure.squad.move.arriveAt)
	await apply(st)
	if solids_mode:
		forest_table = load("res://src/field_march/field_solids.gd").new()
		forest_table.with_marks = false
		await forest_table.prepare(game.stage)
		await guard_ready()
	clock = arrive - 45000.0
	forest.client.manual_clock_ms = clock
	await preload_rigs()
	game.stage.target = forest.target_position(HOME)
	# (the clock jumped: the walkers catch up with their poses first)
	await frames(90)
	await live_check("escort_06_last42s_" + label, 41.0)
	var home := home_state(st)
	game.accept(home)
	await live_check("arrival_06_" + label, 26.0, true)
	await apply(adventure_state(city, "prologue", "", 0.0))
	await preload_rigs()
	await live_check("prologue_" + label, 5.0)


## The state the server sends once the escort is home (escort state home, squad / mare at the reception).
func home_state(st: Dictionary) -> Dictionary:
	var home: Dictionary = st.duplicate(true)
	var adv: Dictionary = home.adventure
	var arrive := float(adv.squad.move.arriveAt)
	adv.serverTime = arrive + 200.0
	adv.revision = int(adv.revision) + 1
	adv.squad.erase("move")
	adv.squad.busy = null
	adv.squad.node = HOME
	adv.squad.position = {"x": -8.0, "y": 6.783, "z": -52.0}
	adv.horse.erase("move")
	adv.horse.node = HOME
	adv.escort.state = "home"
	adv.escort.arrivedAt = arrive
	adv.escort.erase("move")
	for person in site_poi(adv, String(adv.escort.siteId)).get("captives", []):
		person.state = "home"
	return home


# ------------------------------------------------------------------ C. stills
func wanted(name: String) -> bool:
	if only.is_empty():
		return true
	for item in only:
		if name.begins_with(item):
			return true
	return false


func look(target: Vector3, zoom: float) -> void:
	game.stage.target = target
	game.stage.zoom = zoom
	game.stage.update_camera(0, true)


## Catch-up frames without the 3D pass (a software-rendered 1080p frame takes seconds), then two drawn.
func settle(count: int) -> void:
	root.disable_3d = true
	await frames(count)
	root.disable_3d = false
	await frames(2)
	root.disable_3d = true


func shoot(name: String) -> void:
	root.disable_3d = false
	await process_frame
	# The offline fixture's «No connection» pill is not part of the scene.
	for key in ["connection_badge", "link_hint"]:
		var badge: Variant = game.get(key)
		if badge is CanvasItem and is_instance_valid(badge):
			(badge as CanvasItem).visible = false
	await RenderingServer.frame_post_draw
	var path := out.path_join(name + ".png")
	root.get_texture().get_image().save_png(path)
	root.disable_3d = true
	note("SHOT " + path)


var debug_lines: MeshInstance3D

func draw_lines(polylines: Array) -> void:
	if is_instance_valid(debug_lines):
		debug_lines.queue_free()
	var mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.no_depth_test = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.render_priority = 10
	for entry in polylines:
		var points: Array = entry[0]
		var color: Color = entry[1]
		var width: float = entry[2]
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, material)
		for i in range(1, points.size()):
			var a: Vector3 = points[i - 1]
			var b: Vector3 = points[i]
			var dir := Vector3(b.x - a.x, 0, b.z - a.z)
			if dir.length() < 0.001:
				continue
			var side := Vector3(-dir.z, 0, dir.x).normalized() * width * 0.5
			var ya := float(game.stage.sample_city(a.x, a.z)) + 9.0
			var yb := float(game.stage.sample_city(b.x, b.z)) + 9.0
			for v in [Vector3(a.x, ya, a.z) - side, Vector3(a.x, ya, a.z) + side, Vector3(b.x, yb, b.z) + side,
					Vector3(a.x, ya, a.z) - side, Vector3(b.x, yb, b.z) + side, Vector3(b.x, yb, b.z) - side]:
				mesh.surface_set_color(color)
				mesh.surface_add_vertex(v)
		mesh.surface_end()
	debug_lines = MeshInstance3D.new()
	debug_lines.mesh = mesh
	debug_lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	game.stage.add_child(debug_lines)


func overview(name: String, hall: int, layout: String, district: String) -> void:
	var city := city_for(fixture("site01_escort_walking").city, hall, layout, district)
	var st := adventure_state(city, "escort", "lf_site_06", 1.0)
	await apply(st)
	reset_walk_caches()
	var move: Dictionary = forest.client.squad().move
	var progress: Dictionary = actors.move_progress(move, float(move.departAt))
	var route: Array = Array((progress.route as Dictionary).points)
	var server: Array = []
	for p in move.path:
		server.append(Vector3(float(p.x), 0, float(p.z)))
	var home: Vector3 = forest.target_position(HOME)
	dump_plan(name, route, server, home, forest.target_position(ORIGIN))
	var ring: Array = []
	var marks: Array = [[server, Color(1, 0.15, 0.1), 0.6], [route, Color(1, 0.9, 0.1), 1.0]]
	for k in 24:
		var a := TAU * k / 24.0
		ring.append(home + Vector3(cos(a), 0, sin(a)) * 2.2)
	marks.append([ring, Color(0.1, 1, 1), 0.8])
	draw_lines(marks)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 175.0
	game.stage.add_child(camera)
	camera.position = Vector3(-5, 220, 2)
	camera.look_at(Vector3(-5, 0, 0), Vector3.FORWARD)
	camera.rotation_degrees = Vector3(-90, 0, 0)
	camera.current = true
	var layers: Array = []
	for layer: CanvasLayer in game.find_children("*", "CanvasLayer", true, false):
		if layer.visible:
			layers.append(layer)
			layer.visible = false
	await settle(4)
	await shoot(name)
	for layer: CanvasLayer in layers:
		layer.visible = true
	camera.current = false
	game.stage.camera.current = true
	camera.queue_free()
	debug_lines.queue_free()


## Plan data of an overview for plotting: the wall line, gates, towers, the guard line (when present), the
## server path, the walked route, the drawn trails near the town, the reception and the mare's spot.
func dump_plan(name: String, route: Array, server: Array, home: Vector3, origin: Vector3) -> void:
	var walls = game.stage.walls
	var data := {"ring": [], "guard": [], "gates": [], "towers": [], "route": [], "server": [], "trails": [],
		"home": [home.x, home.z], "origin": [origin.x, origin.z], "hall": walls.hall_level}
	if walls.visible:
		for i in CityWalls.SAMPLES:
			var w: Vector2 = walls.wall_point(i)
			data.ring.append([w.x, w.y])
		for k in walls.gates.size():
			var seg: Array = []
			for j in range(-walls.gate_half(k), walls.gate_half(k) + 1):
				var w: Vector2 = walls.wall_point(walls.gates[k] + j)
				seg.append([w.x, w.y])
			data.gates.append(seg)
	for t: Dictionary in towers:
		data.towers.append([t.origin.x, t.origin.y, t.half])
	var guard: Variant = actors.get("wall_guard")
	if guard != null and guard.active:
		for i in guard.RES:
			var a: float = i * guard.STEP
			var r: float = guard.route_r[i]
			data.guard.append([guard.center.x + cos(a) * r, guard.center.y + sin(a) * r])
	for p: Vector3 in route:
		data.route.append([p.x, p.z])
	for p: Vector3 in server:
		data.server.append([p.x, p.z])
	var world_guard: Variant = forest.world.get("wall_guard")
	for trail in forest.world.atlas.routes:
		var line: Array = []
		for p: Vector3 in trail.points:
			var q: Vector3 = world_guard.bend(p) if world_guard != null else p
			if maxf(absf(q.x), absf(q.z)) < 85.0:
				line.append([q.x, q.z])
		if line.size() > 1:
			data.trails.append(line)
	var f := FileAccess.open(out.path_join(name + ".json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(data))
	f.close()


func shots() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var city := city_for(fixture("site01_escort_walking").city, 5, "all", "south")
	if wanted("south"):
		# The owner's video: the Charcoal Ring escort along the south wall, ~2:50 before home.
		var st := adventure_state(city, "escort", "lf_site_06", 1.0)
		var arrive := float(st.adventure.squad.move.arriveAt)
		await apply(st)
		for remaining in [175.0, 168.0, 160.0]:
			clock = arrive - (remaining + 2.0) * 1000.0
			forest.client.manual_clock_ms = clock
			await preload_rigs()
			await settle(60)
			look(actors.squad_focus(), 40.0)
			await frames(2)
			await shoot("south_trail_%d" % int(remaining))
	if wanted("approach") or wanted("reception") or wanted("home"):
		var st := adventure_state(city, "escort", "lf_site_06", 1.0)
		var arrive := float(st.adventure.squad.move.arriveAt)
		await apply(st)
		for remaining in [30.0, 14.0, 5.0]:
			clock = arrive - (remaining + 2.0) * 1000.0
			forest.client.manual_clock_ms = clock
			await preload_rigs()
			await settle(60)
			look(actors.squad_focus().lerp(forest.target_position(HOME), 0.5), 40.0)
			await frames(2)
			await shoot("approach_%d" % int(remaining))
		clock = arrive - 1000.0
		forest.client.manual_clock_ms = clock
		await settle(30)
		game.accept(home_state(st))
		var at := 0.0
		for after in [3.0, 12.0, 24.0, 34.0, 40.0]:
			await settle(int(FPS * (after - at)))
			at = after
			# First the reception, then the people on their way home (their mean position).
			var focus: Vector3 = forest.target_position(HOME)
			var people: Array = []
			for id in rig_ids():
				if id.begins_with("lf_captive_") and actors.rigs[id].visible:
					people.append(actors.motion.get(id, {}).get("position", focus))
			if after > 5.0 and not people.is_empty():
				focus = Vector3.ZERO
				for p: Vector3 in people:
					focus += p / people.size()
			look(focus, 34.0 if after <= 5.0 else 42.0)
			await frames(2)
			await shoot("reception_%ds" % int(after))
	if wanted("default"):
		# Regression look: a small wall (hall III, the starter buildings): reception and mare's spot as before.
		var small := city_for(fixture("site01_escort_walking").city, 3, "fixture", "none")
		await apply(adventure_state(small, "rest_home", "", 0.0))
		await preload_rigs()
		await settle(45)
		look(forest.target_position(HOME), 30.0)
		await frames(2)
		await shoot("default_hall3_rest_home")
	if wanted("overview"):
		await overview("overview_hall5_all_south", 5, "all", "south")
		await overview("overview_hall3_all_none", 3, "all", "none")
		await overview("overview_hall5_all_north", 5, "all", "north")


# ------------------------------------------------------------------ run
func run() -> void:
	root.size = Vector2i(1920, 1080)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.get("scene_loading") or not is_instance_valid(game.get("stage")):
		await process_frame
	forest = await game.ensure_forest_game()
	check(await forest.ensure_world(900000), "world layer attached")
	# Frames are drawn only for the stills (a software-rendered 1080p frame takes seconds).
	root.disable_3d = not out.is_empty()
	actors = forest.actors
	var stub := StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	await process_frame
	note("QA_WALL_ROUTE guard: %s" % ("present" if actors.get("wall_guard") != null else "absent (base code)"))
	# The director warms its pipelines once per session (a coroutine creating rigs): let it finish first.
	await apply(adventure_state(city_for(fixture("site01_escort_walking").city, 3, "fixture", "none"), "rest_home", "", 0.0))
	for i in 900:
		var warming := false
		for id in actors.rigs:
			warming = warming or String(id).begins_with("__warm")
		if not warming and i > 10:
			break
		await frames(1)
	if not out.is_empty():
		await shots()
		await finish()
		return
	if not plans.is_empty():
		# Plan data only (headless): the walked route of the Charcoal Ring escort vs the wall, for plotting.
		out = plans
		DirAccess.make_dir_recursive_absolute(out)
		for c in [[5, "all", "south"], [3, "all", "none"], [5, "all", "north"], [5, "fixture", "south"], [3, "fixture", "none"]]:
			var city := city_for(fixture("site01_escort_walking").city, c[0], c[1], c[2])
			await apply(adventure_state(city, "escort", "lf_site_06", 1.0))
			reset_walk_caches()
			var move: Dictionary = forest.client.squad().move
			var progress: Dictionary = actors.move_progress(move, float(move.departAt))
			var server: Array = []
			for p in move.path:
				server.append(Vector3(float(p.x), 0, float(p.z)))
			dump_plan("plan_hall%d_%s_%s" % c, Array((progress.route as Dictionary).points), server,
				forest.target_position(HOME), forest.target_position(ORIGIN))
		await finish()
		return
	var all_sites: Array = []
	for n in range(1, 13):
		all_sites.append("lf_site_%02d" % n)
	var few := ["lf_site_01", "lf_site_06", "lf_site_12"]
	var configs: Array = [[5, "all", "south", all_sites], [5, "all", "north", few], [5, "fixture", "south", few],
		[4, "all", "west", few], [3, "all", "none", all_sites], [3, "fixture", "none", few], [2, "all", "south", few],
		[2, "fixture", "none", ["lf_site_01"]], [1, "fixture", "none", ["lf_site_01"]], [1, "all", "south", ["lf_site_06"]]]
	if quick:
		configs = [[5, "all", "south", few], [3, "fixture", "none", ["lf_site_01"]]]
	for c in configs:
		await run_config(c[0], c[1], c[2], c[3])
	await run_live(5, "all", "south")
	if not quick:
		await run_live(3, "fixture", "none")
	if solids_mode and not quick:
		# build 1035 solids, round 7 (R7.3): the live frames at every hall
		await run_live(4, "all", "west")
		await run_live(2, "all", "south")
		await run_live(1, "fixture", "none")
	await finish()


func finish() -> void:
	note("QA_WALL_ROUTE samples %d, inside %d; checks %d, failures %d" % [totals.samples, totals.hits, checks, failures.size()])
	for failure in failures:
		note("  FAIL " + failure)
	await preload("res://qa_scene_shutdown.gd").release(self, game)
	quit(1 if not failures.is_empty() else 0)
