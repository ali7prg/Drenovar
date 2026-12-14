extends RefCounted
## Build 1035 «войско не видно внутри базы»: every march drawn on the city map (a field army, a hunt, the
## way home) is never seen inside the town wall. Each soldier is hidden while he is inside the wall line
## (stage.walls, the line the palisade stands on). Coming out he fades in over FADE_SECONDS from the moment
## he is beyond the line; going home he fades out over the last FADE_SECONDS of his column's walk to the
## point where its route meets the line. Both also follow how far he stands from the line (EDGE_M), so a
## column leaving the gate at a slant never pops: the column comes out rank by rank and melts back the same
## way. Round 4 (R4.1): a field army never comes through the gate; the whole block fades in at once over
## FADE_SECONDS at its gate's field point outside the wall, fades out there at the end of the way home, and
## is hidden on the unseen leg across the town (army.hidden) (_block_alpha).
## Runs once a frame right after present_armies, on the soldiers it has just placed; also drops the
## dust puffs of hidden feet and keeps the march arrows outside the wall. With less motion: a cut at the line.

const FieldBlock = preload("res://src/field_march/field_block.gd")
const FADE_SECONDS := 0.6
const RAMP_MIN := 1.2
const RAMP_MAX := 5.5
## Units' meshes (GeometryInstance3D) are listed once per soldier.
const MESHES := &"fm_meshes"
const ALPHA := &"fm_alpha"
## Server ms a soldier came out of the wall line (time of his fade-in), and whether he was inside last frame.
const OUT_AT := &"fm_out_at"
const WAS_IN := &"fm_was_in"
## Metres beyond the line over which a walking soldier reaches full sight, whatever the angle of his way.
const EDGE_M := 0.9
## Keep a gate transfer smooth even when a slow frame skips part of the ramp.
const TRANSFER_STEP := 0.25

var stage: Node3D
var reduced_motion := false
## Per army id: [route source, PackedFloat32Array of the route's wall crossings] (_crossings).
var route_cuts := {}
## QA: soldiers drawn inside the wall line this frame (must stay 0) and soldiers mid-fade.
var shown_inside := 0
var fading := 0
## Some soldier is hidden or fading (restore() then has work to do).
var touched := false


func _init(owner_stage: Node3D) -> void:
	stage = owner_stage


func active() -> bool:
	var w = stage.walls
	return stage.map_name == "city" and w.visible and w.radii.size() == w.SAMPLES


## Signed metres beyond the drawn wall line (negative inside the town).
func offset(p: Vector3) -> float:
	var w = stage.walls
	return Vector2(p.x, p.z).distance_to(w.center) - w.radius_at(p.x, p.z)


## After present_armies: fade the soldiers at the wall, clip the arrows, drop hidden dust.
## `rows`: the drawn armies (frame state), `server_ms`: the frame's clock.
## A soldier inside the wall line is never drawn. Beyond it his alpha follows how far along his column's
## route he has walked past the crossing (out) or how far he still has to it (in), so the fade takes
## FADE_SECONDS at the column's pace whatever the angle at which the route meets the wall.
func apply(rows: Array, server_ms: float) -> void:
	shown_inside = 0
	fading = 0
	if not active():
		_reset_all()
		return
	var speeds := {}
	for army: Dictionary in rows:
		var returning: bool = army.get("status") == "returning"
		if not (returning or army.get("status") == "outbound"):
			continue
		var start := float(army.get("returnStartsAt", 0.0) if returning else army.get("startsAt", 0.0))
		var end := float(army.get("returnsAt", 0.0) if returning else army.get("arrivesAt", 0.0))
		var cache: Dictionary = stage.army_routes.get(str(army.get("id", "")), {})
		var distances: PackedFloat32Array = cache.get("distances", PackedFloat32Array())
		if end > start and distances.size() > 1:
			speeds[str(army.id)] = distances[-1] / ((end - start) / 1000.0)
	var fade_ms := FADE_SECONDS * 1000.0
	# Round 4 (R4.1): a field army never walks into the town: the block fades in as one at the gate's field
	# point it sets off from, out at the one it comes home to, and out and in again round a leg it walks
	# unseen across the town (army.hidden, metres of its path).
	var blocks := {}
	var transfers := {}
	for army: Dictionary in rows:
		if army.get("field", false) and army.get("status") in ["outbound", "returning"]:
			blocks[str(army.id)] = _block_alpha(army, server_ms, float(speeds.get(str(army.id), 5.0)))
			if army.get("hidden") is Array:
				transfers[str(army.id)] = true
	for actor: Node in stage.actors.get_children():
		if not (actor is Node3D) or not (actor as Node3D).visible:
			continue
		var id := String(actor.name)
		if transfers.has(id) and float(blocks[id]) == 0.0:
			# The hidden leg can cross buildings. Discard those collision
			# corrections before the formation emerges at the other gate.
			FieldBlock.clear_carry(actor)
		# Only a column on its way fades (a fight or an army standing in the field keeps the plain rule).
		var walking := speeds.has(id) and not reduced_motion
		var ramp := clampf(float(speeds.get(id, 5.0)) * FADE_SECONDS, RAMP_MIN, RAMP_MAX)
		var cache: Dictionary = stage.army_routes.get(id, {})
		var cuts := _crossings(id, cache) if walking else PackedFloat32Array()
		var anchor := -1.0
		if not cuts.is_empty():
			anchor = _project(cache, (actor as Node3D).position, -INF, INF)
		for unit: Node in actor.get_children():
			if not (unit is Node3D) or unit.name == &"Ferry":
				continue
			var body := unit as Node3D
			var p := body.global_position
			var d := offset(p)
			var alpha := 1.0
			if blocks.has(id):
				alpha = float(blocks[id]) if d > 0.0 else 0.0
				# Never delay a cut at the hidden segment or the wall itself.
				if not reduced_motion and transfers.has(id) and alpha > 0.0 and d > EDGE_M:
					alpha = move_toward(float(body.get_meta(ALPHA, alpha)), alpha, TRANSFER_STEP)
				body.remove_meta(OUT_AT)
				body.set_meta(WAS_IN, d <= 0.0)
			elif d <= 0.0:
				alpha = 0.0
				body.set_meta(WAS_IN, true)
				body.remove_meta(OUT_AT)
			else:
				if body.get_meta(WAS_IN, false):
					body.set_meta(WAS_IN, false)
					body.set_meta(OUT_AT, server_ms)
				elif walking and not body.has_meta(WAS_IN) and not cuts.is_empty():
					# Build 1035 solids, round 8: a soldier first drawn just past the gate (his model made a few frames
					# late) fades in from that frame instead of popping in whole.
					body.set_meta(WAS_IN, false)
					var past := _project(cache, p, anchor - 60.0, anchor + 28.0)
					for k in range(0, cuts.size(), 2):
						if cuts[k + 1] > 0.0 and past - cuts[k] >= 0.0 and past - cuts[k] < 2.0 * ramp:
							body.set_meta(OUT_AT, server_ms)
							break
				if walking:
					# Near a crossing only (an army walking along the outside of the wall stays solid).
					var near_line := false
					if body.has_meta(OUT_AT):
						near_line = true
						var t := clampf((server_ms - float(body.get_meta(OUT_AT))) / fade_ms, 0.0, 1.0)
						alpha = minf(alpha, t * t * (3.0 - 2.0 * t))
						if t >= 1.0:
							body.remove_meta(OUT_AT)
							near_line = false
					if not cuts.is_empty():
						# On the way in: the last metres before the route meets the line.
						var along_route := _project(cache, p, anchor - 60.0, anchor + 28.0)  # (a field block turned about walks ahead of its anchor)
						for k in range(0, cuts.size(), 2):
							if cuts[k + 1] > 0.0:
								continue
							var left := cuts[k] - along_route
							if left < ramp and left > -2.0 * ramp:
								near_line = true
								var u := clampf(left / ramp, 0.0, 1.0)
								alpha = minf(alpha, u * u * (3.0 - 2.0 * u))
					if near_line:
						var edge := clampf(d / EDGE_M, 0.0, 1.0)
						alpha = minf(alpha, edge * edge * (3.0 - 2.0 * edge))
			_set_alpha(body, alpha)
			if alpha > 0.0 and d <= 0.0:
				shown_inside += 1
			if alpha > 0.0 and alpha < 1.0:
				fading += 1
	_clip_lines(rows)
	_drop_hidden_dust()


## A recall during a concealed gate transfer retraces only the unseen segment.
## v6/field.mjs marks that entire return, including a zero-length one, as hidden.
static func _hidden_return(army: Dictionary) -> bool:
	var hidden: Variant = army.get("hidden")
	return army.get("status") == "returning" and hidden is Array and hidden.size() == 2 and float(hidden[0]) == 0.0


## A field army's alpha now (the whole block alike): fading in for FADE_SECONDS from the start of a walk out of
## the town (its path starts at its home point, a gate's field point), out over the last FADE_SECONDS of a walk
## home, out before and in after its unseen leg; with less motion a cut.
func _block_alpha(army: Dictionary, server_ms: float, speed: float) -> float:
	var fade_ms := FADE_SECONDS * 1000.0
	var alpha := 1.0
	if army.get("status") == "returning":
		if _hidden_return(army):
			return 0.0
		alpha = clampf((float(army.get("returnsAt", 0.0)) - server_ms) / fade_ms, 0.0, 1.0)
	else:
		var start := float(army.get("startsAt", 0.0))
		var path: Array = army.get("path", [])
		var home: Variant = army.get("homePoint")
		if not path.is_empty() and home is Dictionary and Vector2(float(path[0].x) - float(home.x), float(path[0].z) - float(home.z)).length() < 0.05:
			alpha = clampf((server_ms - start) / fade_ms, 0.0, 1.0)
		var hidden: Variant = army.get("hidden")
		if hidden is Array and hidden.size() == 2:
			var total := 0.0
			for i in range(1, path.size()):
				total += Vector2(float(path[i].x) - float(path[i - 1].x), float(path[i].z) - float(path[i - 1].z)).length()
			var f := clampf((server_ms - start) / maxf(1.0, float(army.get("arrivesAt", start + 1.0)) - start), 0.0, 1.0)
			var travel := f * total
			var ramp := maxf(0.5, speed * FADE_SECONDS)
			var m0 := float(hidden[0])
			var m1 := float(hidden[1])
			var unseen := 0.0 if travel >= m0 and travel <= m1 else clampf((m0 - travel) / ramp if travel < m0 else (travel - m1) / ramp, 0.0, 1.0)
			alpha = minf(alpha, unseen)
	if reduced_motion:
		return 1.0 if alpha >= 0.5 else 0.0
	return alpha * alpha * (3.0 - 2.0 * alpha)


## Where a route crosses the wall line: [metres, +1 going out / -1 going in, ...], kept per route. A crossing
## counts once the route is CROSS_HYSTERESIS metres past the line (a route walking along the outside of the
## wall, the line rounded a little differently by the server, is not taken in and out at every step).
const CROSS_HYSTERESIS := 0.35
func _crossings(id: String, cache: Dictionary) -> PackedFloat32Array:
	if cache.is_empty() or not cache.has("points"):
		return PackedFloat32Array()
	var known: Array = route_cuts.get(id, [])
	if not known.is_empty() and is_same(known[0], cache.get("source")):
		return known[1]
	var cuts := PackedFloat32Array()
	var points: PackedVector3Array = cache.points
	var distances: PackedFloat32Array = cache.distances
	if points.size() > 1:
		var was := offset(points[0]) > 0.0
		var line_at := 0.0
		for i in range(1, points.size()):
			var a := points[i - 1]
			var b := points[i]
			var steps := maxi(1, ceili(Vector2(b.x - a.x, b.z - a.z).length() * 2.0))
			for k in range(1, steps + 1):
				var d := offset(a.lerp(b, float(k) / steps))
				var at := lerpf(distances[i - 1], distances[i], float(k) / steps)
				if (d > 0.0) == was:
					line_at = 0.0
				elif line_at <= 0.0:
					line_at = at
				if was and d < -CROSS_HYSTERESIS:
					cuts.append(line_at if line_at > 0.0 else at)
					cuts.append(-1.0)
					was = false
					line_at = 0.0
				elif not was and d > CROSS_HYSTERESIS:
					cuts.append(line_at if line_at > 0.0 else at)
					cuts.append(1.0)
					was = true
					line_at = 0.0
	route_cuts[id] = [cache.get("source"), cuts]
	if route_cuts.size() > 24:
		for key in route_cuts.keys():
			if not stage.army_routes.has(key):
				route_cuts.erase(key)
	return cuts


## Metres along the route of the point nearest to `p` (searched between `lo` and `hi` metres).
func _project(cache: Dictionary, p: Vector3, lo: float, hi: float) -> float:
	var points: PackedVector3Array = cache.points
	var distances: PackedFloat32Array = cache.distances
	var best := 0.0
	var best_gap := INF
	var q := Vector2(p.x, p.z)
	for i in range(1, points.size()):
		if distances[i] < lo or distances[i - 1] > hi:
			continue
		var a := Vector2(points[i - 1].x, points[i - 1].z)
		var b := Vector2(points[i].x, points[i].z)
		var ab := b - a
		var t := clampf((q - a).dot(ab) / maxf(ab.length_squared(), 0.000001), 0.0, 1.0)
		var gap := q.distance_squared_to(a + ab * t)
		if gap < best_gap:
			best_gap = gap
			best = lerpf(distances[i - 1], distances[i], t)
	return best


func _set_alpha(unit: Node3D, alpha: float) -> void:
	var was := float(unit.get_meta(ALPHA, 1.0))
	var visible := alpha > 0.002
	if unit.visible != visible:
		unit.visible = visible
	if not visible:
		unit.set_meta(ALPHA, 0.0)
		touched = true
		return
	if absf(was - alpha) < 0.004 and not (alpha == 1.0 and was != 1.0):
		return
	unit.set_meta(ALPHA, alpha)
	if alpha < 1.0:
		touched = true
	if not unit.has_meta(MESHES):
		var list: Array = []
		for mesh in unit.find_children("*", "GeometryInstance3D", true, false):
			if mesh is MeshInstance3D:
				list.append(mesh)
		unit.set_meta(MESHES, list)
	var clear := 0.0 if alpha >= 0.999 else 1.0 - alpha
	for mesh: GeometryInstance3D in unit.get_meta(MESHES):
		if is_instance_valid(mesh):
			mesh.transparency = clear


## Every soldier shown as before (the layer turned off).
func restore() -> void:
	_reset_all()


func _reset_all() -> void:
	if not touched:
		return
	touched = false
	for actor: Node in stage.actors.get_children():
		for unit: Node in actor.get_children():
			if unit is Node3D and float(unit.get_meta(ALPHA, 1.0)) < 1.0:
				(unit as Node3D).visible = true
				_set_alpha(unit, 1.0)


## The march arrows run only over the part of a route outside the wall (the army is not seen inside): from
## where the army is, or from where the route next comes out of the wall, to where it next goes in.
func _clip_lines(rows: Array) -> void:
	for army: Dictionary in rows:
		var id := str(army.get("id", ""))
		var line := stage.march_lines.get_node_or_null(NodePath(id)) as MeshInstance3D
		if line == null or not line.visible:
			continue
		if _hidden_return(army):
			line.visible = false
			continue
		var cache: Dictionary = stage.army_routes.get(id, {})
		var material := line.material_override as ShaderMaterial
		if cache.is_empty() or material == null:
			continue
		var cuts := _crossings(id, cache)
		if cuts.is_empty():
			if offset(cache.points[0]) <= 0.0:
				line.visible = false
			continue
		var from_m := float(material.get_shader_parameter("from_m"))
		var to_m := float(material.get_shader_parameter("to_m"))
		# Outside at from_m? The state flips at each crossing passed.
		var outside := cuts[1] < 0.0
		var k := 0
		while k < cuts.size() and cuts[k] <= from_m:
			outside = cuts[k + 1] > 0.0
			k += 2
		if not outside:
			if k >= cuts.size():
				line.visible = false
				continue
			from_m = cuts[k]
			k += 2
		if k < cuts.size():
			to_m = minf(to_m, cuts[k])
		material.set_shader_parameter("from_m", from_m)
		material.set_shader_parameter("to_m", to_m)
		line.visible = to_m - from_m > 1.0


## Metres along the route where it first comes out of the wall (0 when it starts outside).
func _leave_at(cache: Dictionary) -> float:
	var cuts := _crossings("_probe", cache)
	route_cuts.erase("_probe")
	for k in range(0, cuts.size(), 2):
		if cuts[k + 1] > 0.0:
			return cuts[k]
	var distances: PackedFloat32Array = cache.distances
	return 0.0 if offset(cache.points[0]) > 0.0 else distances[-1]


## Metres along the route where it first goes inside the wall (the route's end when it never does).
func _enter_at(cache: Dictionary) -> float:
	var cuts := _crossings("_probe", cache)
	route_cuts.erase("_probe")
	for k in range(0, cuts.size(), 2):
		if cuts[k + 1] < 0.0:
			return cuts[k]
	var distances: PackedFloat32Array = cache.distances
	return distances[-1] if not distances.is_empty() else 0.0


func _drop_hidden_dust() -> void:
	var puffs: Array = stage.foot_contacts.puffs
	for i in range(puffs.size() - 1, -1, -1):
		if offset(puffs[i].position) <= 0.0:
			puffs.remove_at(i)
