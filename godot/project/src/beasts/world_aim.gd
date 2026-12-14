extends RefCounted
## Build 1035, beasts visible in fights (task #13): the world camera aims at the land of a fight. It aimed at the
## plane y = 1 wherever it looked: a Kamneklyk on its hill (the server puts them 9–20 m up, world62.mjs) fought 19 m
## above the point the camera looked at, and at the fight's framing (main.gd: zoom 36) the beast was out of the
## picture altogether.
##
## Round 9 aimed at the land under the target everywhere (its mean over a 12 m span). The review (round 10) asked to
## prove the pan smooth, and it was not: the aim rose and fell with every hill — up to 2.19 m of height per metre of
## pan, 0.99 m at the 95th percentile, 16.8 % of the map steeper than 0.5 m/m; a fast drag (1500 px/s) moved the
## picture by up to 42 px in one frame, and at the clamp limits the raised camera showed more of the void past the
## terrain's edge (qa_beasts_visible_1035.gd --aim).
##
## Now the camera aims at the plane y = 1 as it always did, except round a fight of a world creature (a hunt fighting,
## or arriving within ARRIVING_MS): within NEAR metres of it the aim is the fight's land (the same 12 m mean), and it
## fades back to the plane over FADE metres, no steeper than MAX_SLOPE metres of aim per metre of pan; a fight that
## starts or ends eases its lift in or out over EASE_MS (landscape.gd keeps posing the camera meanwhile, `easing`).
## Near the camera's clamp limits (landscape.gd shift_camera_target: ±147 × ±118) the lift is at most MAX_SLOPE times
## the target's distance from them: at the limits the camera aims as before and shows no more of the void past the
## terrain's edge (a min of two slopes ≤ MAX_SLOPE is no steeper). The drag anchors on the same plane (landscape.gd ground_at), so the land under
## the finger still follows it.
## Kept per fight from the armies the stage presents (`take`, landscape.gd present_armies): the same server records.
##
## Round 11: a floor under the aim. With no fight on, the camera at the plane sank into the hills (Kamneklyk I's at
## zoom 36: the eye among the trees on its crest, oversized clumps filling the frame; at zoom 15 inside the land on
## 120 of 180 drag frames). The aim now rises only as far as the eye and the near view (FRUSTUM_NEAR metres along the
## frustum's middle and corners) need to stay EYE_CLEAR above the land and the tops of the scenery standing on it
## (trees, rocks, the hill and peak models): `floor_grid` holds that envelope on the world map's own height grid
## (241 × 193, 1.25 m), built once per stage and slope-limited (FLOOR_SLOPE per chamfer metre, a two-pass distance
## transform) so the floor too changes by at most about MAX_SLOPE metres per metre of pan. It follows the camera's zoom
## and yaw (the eye's place); the fight's lift stays on top (the higher of the two).

const SPAN := 6.0
const OFFSETS := [Vector2(0, 0), Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
	Vector2(0.7071, 0.7071), Vector2(-0.7071, 0.7071), Vector2(0.7071, -0.7071), Vector2(-0.7071, -0.7071)]
const NEAR := 10.0            # m round a fight: the camera aims at its land
const MAX_SLOPE := 0.4        # m of aim per m of pan at the steepest (smoothstep: 1.5 × its mean slope)
const MIN_FADE := 20.0        # m: the shortest fade back to the plane
const EASE_MS := 1200.0       # a fight's lift eases in (it starts) and out (it ends)
const ARRIVING_MS := 4000.0   # a hunt this close to its arrival is framed already (main.gd focus_fight)
const CLAMP := Vector2(147.0, 118.0)  # the camera target's limits (landscape.gd shift_camera_target)
const FLOOR_SLOPE := 0.36     # m per chamfer metre (octagonal ≤ 8 % over Euclidean; bilinear across a cell's diagonal)
const EYE_CLEAR := 1.2        # m between the eye (and the near view) and the land or a tree's or rock's top
const FRUSTUM_NEAR := 3.0     # m of the view in front of the eye kept clear too
const TILT := 0.88            # landscape.gd WORLD_CAMERA_TILT
const GRID_W := 241
const GRID_H := 193
const GRID_STEP := 1.25
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
static var floor_on := true      # (QA comparisons only: off measures round 10's aim)
static var floor_grid := PackedFloat32Array()
static var _floor_of := 0
static var _model_boxes := {}

const BeastGlades = preload("res://src/beasts/beast_glades.gd")

## key (army id @ its fight's place) -> {x, z, lift (m above the plane), since, gone (presentation ms; INF: on)}
static var fights: Dictionary = {}
static var clock := 0.0


## The mean of the land over a 12 m span round p (never below the old plane).
static func land(stage: Node3D, p: Vector3) -> float:
	var sum := 0.0
	for o: Vector2 in OFFSETS:
		sum += float(stage.terrain_y(Vector3(p.x + o.x * SPAN, 0.0, p.z + o.y * SPAN)))
	return maxf(1.0, sum / OFFSETS.size())


## Follows the world map's hunts of creatures in this state (landscape.gd present_armies, every frame presented).
static func take(stage: Node3D, state: Dictionary, server_ms: float) -> void:
	if not BeastGlades.enabled:
		fights.clear()
		return
	if server_ms < clock - 1000.0 or server_ms > clock + 60000.0:
		# the presentation clock jumped (a new session, a resync): no easing across it
		for key in fights.keys():
			if fights[key].gone != INF:
				fights.erase(key)
			else:
				fights[key].since = server_ms - EASE_MS
	clock = server_ms
	var world: Variant = state.get("world")
	var seen := {}
	for army: Variant in (world.get("armies", []) if world is Dictionary else []):
		if not (army is Dictionary) or army.get("field", false):
			continue
		# Field orders carry a JSON null. Stringifying it gives a nonempty value.
		var kind: Variant = army.get("worldKind")
		if not (kind is String) or kind in ["", "pvp", "field"]:
			continue
		var status := str(army.get("status", ""))
		if not (status == "fighting" or status == "outbound" and float(army.get("arrivesAt", INF)) - server_ms <= ARRIVING_MS):
			continue
		var path: Variant = army.get("path")
		if not (path is Array) or (path as Array).is_empty() or not ((path as Array).back() is Dictionary):
			continue
		var end: Dictionary = (path as Array).back()
		var key := "%s@%d,%d" % [str(army.get("id", "")), roundi(float(end.get("x", 0.0))), roundi(float(end.get("z", 0.0)))]
		seen[key] = true
		if not fights.has(key):
			var at := Vector3(float(end.get("x", 0.0)), 0.0, float(end.get("z", 0.0)))
			fights[key] = {"x": at.x, "z": at.z, "lift": land(stage, at) - 1.0, "since": server_ms, "gone": INF}
		elif fights[key].gone != INF:
			# back again before it faded: ease in from where it stands
			var f: Dictionary = fights[key]
			var amp := _amp(f)
			f.gone = INF
			f.since = server_ms - EASE_MS * _inverse_ease(amp)
	for key in fights.keys():
		var f: Dictionary = fights[key]
		if not seen.has(key) and f.gone == INF:
			f.gone = server_ms
		elif f.gone != INF and server_ms >= f.gone + EASE_MS:
			fights.erase(key)


## The height the world camera aims at over the target's (x, z): the fights' lift or the floor, the higher.
static func height(stage: Node3D, target: Vector3, zoom := -1.0, settled := false) -> float:
	if not BeastGlades.enabled:
		return 1.0  # (QA comparisons only: as before)
	return maxf(lifted(target, settled), floor_aim(stage, target, zoom) if floor_on else 1.0)


## The plane y = 1 and the fights' lift (round 10).
static func lifted(target: Vector3, settled := false) -> float:
	var best := 0.0
	for f: Dictionary in fights.values():
		var lift: float = f.lift
		if lift <= 0.0:
			continue
		var fade := maxf(MIN_FADE, 1.5 * lift / MAX_SLOPE)
		var d := sqrt((target.x - f.x) * (target.x - f.x) + (target.z - f.z) * (target.z - f.z))
		var amp := 1.0 if settled and f.gone == INF else _amp(f)   # (settled: as it will stand once eased in)
		best = maxf(best, lift * amp * (1.0 - smoothstep(NEAR, NEAR + fade, d)))
	var edge := maxf(0.0, minf(CLAMP.x - absf(target.x), CLAMP.y - absf(target.z)))
	return 1.0 + minf(best, MAX_SLOPE * edge)


## A massif on the uphill side of a fight can be between the beast and an otherwise clear camera.
## Probe the rise beyond the crowd towards the eye. Let the view pivot over a steep ridge, keeping
## the battle centred and the same distance away. At very close zoom, the safety floor itself
## can leave the fight below the screen. Compensate only for that excess above the battle.
## Blend with the lift clock, through a full turn and continuously while panning and zooming.
const RIDGE_TILT := 1.27  # clear the near flank of a rock ridge as well as the summit
const CLOSE_TILT := 1.30
const RIDGE_FADE := 75.0
static func tilt(stage: Node3D, target: Vector3, at_zoom := -1.0, settled := false) -> float:
	if not BeastGlades.enabled or fights.is_empty():
		return TILT
	var zoom: float = stage.camera_zoom if at_zoom <= 0.0 else at_zoom
	var yaw := float(stage.world_yaw if settled else stage.camera_yaw)
	var toward_eye := Vector3(sin(yaw), 0.0, cos(yaw))
	var offset := toward_eye * (cos(TILT) * zoom)
	var use_floor := floor_on and _floor_of == stage.get_instance_id()
	var amount := 0.0
	for f: Dictionary in fights.values():
		var p := Vector3(f.x, 0.0, f.z)
		var distance := Vector2(target.x - p.x, target.z - p.z).length()
		if distance >= RIDGE_FADE:
			continue
		var base := float(stage.terrain_y(p))
		var rise := maxf((float(stage.terrain_y(p + toward_eye * 15.0)) - base) / 15.0,
			(float(stage.terrain_y(p + toward_eye * 21.0)) - base) / 21.0)
		var pivot := (RIDGE_TILT - TILT) * smoothstep(0.35, 0.76, rise)
		# A short, steep riverbank can hide the lower body even when the distant land is flat.
		var bank := (float(stage.terrain_y(p + toward_eye * 2.0)) - base) / 2.0
		pivot = maxf(pivot, (RIDGE_TILT - TILT) * smoothstep(0.85, 1.35, bank))
		if use_floor:
			var floor_y := floor_at(p.x + offset.x, p.z + offset.z) + FRUSTUM_NEAR - sin(TILT) * zoom
			pivot = maxf(pivot, (CLOSE_TILT - TILT) * smoothstep(0.15, 0.80, (floor_y - base) / zoom))
		var amp := 1.0 if settled and f.gone == INF else _amp(f)
		amount = maxf(amount, pivot * amp * (1.0 - smoothstep(NEAR, RIDGE_FADE, distance)))
	return TILT + amount


## Use the *original* eye for the floor. Pivoting up gains at least cot((TILT + CLOSE_TILT) / 2) m
## per horizontal metre (> MAX_SLOPE), so this bound remains conservative and the height's
## slope and the land under the finger do not depend on the pitch blend.
static func floor_aim(stage: Node3D, target: Vector3, at_zoom := -1.0) -> float:
	if floor_grid.size() != GRID_W * GRID_H or _floor_of != stage.get_instance_id():
		if not build_floor(stage):
			return 1.0
	var zoom: float = stage.camera_zoom if at_zoom <= 0.0 else at_zoom
	var dir := Vector3(0.0, sin(TILT), cos(TILT)).rotated(Vector3.UP, float(stage.camera_yaw))
	var eye := dir * zoom   # from the aim point
	var need := floor_at(target.x + eye.x, target.z + eye.z) - eye.y
	# the near view: along the middle and the four corners of the frustum, FRUSTUM_NEAR from the eye
	var forward := -dir
	var side := forward.cross(Vector3.UP).normalized()
	var up := side.cross(forward).normalized()
	var camera: Camera3D = stage.camera
	var half_v := tan(deg_to_rad(camera.fov) * 0.5)
	var size: Vector2 = stage.get_viewport().get_visible_rect().size
	var half_h := half_v * size.x / maxf(1.0, size.y)
	for c: Vector2 in [Vector2.ZERO, Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
		var ray := (forward + side * c.x * half_h + up * c.y * half_v).normalized()
		for f in [0.5, 1.0]:
			var p: Vector3 = eye + ray * FRUSTUM_NEAR * float(f)
			need = maxf(need, floor_at(target.x + p.x, target.z + p.z) - p.y)
	return maxf(1.0, need)


## The floor envelope at (x, z), bilinear on the grid (clamped at its edge).
static func floor_at(x: float, z: float) -> float:
	var fx := clampf((x + 150.0) / GRID_STEP, 0.0, GRID_W - 1.001)
	var fz := clampf((z + 120.0) / GRID_STEP, 0.0, GRID_H - 1.001)
	var i := int(fx)
	var j := int(fz)
	var u := fx - i
	var v := fz - j
	var k := j * GRID_W + i
	var a := lerpf(floor_grid[k], floor_grid[k + 1], u)
	var b := lerpf(floor_grid[k + GRID_W], floor_grid[k + GRID_W + 1], u)
	return lerpf(a, b, v)


## Builds `floor_grid` for this stage's world map: the land (world_heights), every tree's top (OwnerTrees.WORLD_TREES
## heights × scale, a crown of 0.3 of it) and every solid model's (its mesh box × scale; grass, flowers and other
## details left out), EYE_CLEAR above, then slope-limited (a cone of FLOOR_SLOPE under every point).
static func prepare_floor(stage: Node3D) -> void:
	# Keep the grid private until both passes have finished. A world prewarm
	# may yield to the active settlement for several frames.
	var heights: PackedFloat32Array = stage.world_heights
	if not BeastGlades.enabled or not floor_on or heights.size() != GRID_W * GRID_H:
		return
	var g := heights.duplicate()
	var items: Array = stage.data.get("environment", [])
	var specs: Dictionary = stage.data.get("environmentModels", {})
	var started := Time.get_ticks_usec()
	for first in range(0, items.size(), 128):
		_raise_obstacles(g, specs, items, first, mini(first + 128, items.size()))
		started = await stage.setup_slice(started)
	_add_clearance(g)
	for first in range(0, GRID_H, 16):
		_forward(g, first, mini(first + 16, GRID_H))
		started = await stage.setup_slice(started)
	for first in range(GRID_H - 1, -1, -16):
		_backward(g, first, maxi(first - 16, -1))
		started = await stage.setup_slice(started)
	floor_grid = g
	_floor_of = stage.get_instance_id()


# Synchronous fallback for callers outside landscape.setup, e.g. another stage
# has since replaced the cached grid. Same order and bounds as the sliced pass.
static func build_floor(stage: Node3D) -> bool:
	var heights: PackedFloat32Array = stage.world_heights
	if heights.size() != GRID_W * GRID_H:
		return false
	var g := heights.duplicate()
	var items: Array = stage.data.get("environment", [])
	_raise_obstacles(g, stage.data.get("environmentModels", {}), items, 0, items.size())
	_add_clearance(g)
	_forward(g, 0, GRID_H)
	_backward(g, GRID_H - 1, -1)
	floor_grid = g
	_floor_of = stage.get_instance_id()
	return true


static func _raise_obstacles(g: PackedFloat32Array, specs: Dictionary, items: Array, first: int, stop: int) -> void:
	for index in range(first, stop):
		var item: Dictionary = items[index]
		var id := String(item.get("id", ""))
		var spec: Dictionary = specs.get(id, {})
		if spec.is_empty() or (spec.get("detail", false) and not spec.get("tree", false)):
			continue
		var scale := float(item.get("scale", 1.0))
		var top := 0.0
		var reach := 0.0
		if OwnerTrees.WORLD_TREES.has(id):
			top = float(OwnerTrees.WORLD_TREES[id][1]) * scale
			reach = 0.3 * top + 0.4
		else:
			var box := _model_box(String(spec.get("near", "")), id)
			top = box.end.y * scale
			reach = maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z))) * scale
		var y := float(item.get("y", 0.0)) + top
		var cx := float(item.x)
		var cz := float(item.z)
		for j in range(maxi(0, floori((cz - reach + 120.0) / GRID_STEP)), mini(GRID_H - 1, ceili((cz + reach + 120.0) / GRID_STEP)) + 1):
			for i in range(maxi(0, floori((cx - reach + 150.0) / GRID_STEP)), mini(GRID_W - 1, ceili((cx + reach + 150.0) / GRID_STEP)) + 1):
				var dx := -150.0 + i * GRID_STEP - cx
				var dz := -120.0 + j * GRID_STEP - cz
				if dx * dx + dz * dz <= (reach + GRID_STEP) * (reach + GRID_STEP):
					var k := j * GRID_W + i
					g[k] = maxf(g[k], y)


static func _add_clearance(g: PackedFloat32Array) -> void:
	for k in g.size():
		g[k] += EYE_CLEAR


# Two passes of a max-plus chamfer transform: g(p) ≥ g(q) − FLOOR_SLOPE · d(p, q).
static func _forward(g: PackedFloat32Array, first: int, stop: int) -> void:
	var a := FLOOR_SLOPE * GRID_STEP
	var b := a * 1.41421356
	for j in range(first, stop):
		for i in GRID_W:
			var k := j * GRID_W + i
			var v := g[k]
			if i > 0: v = maxf(v, g[k - 1] - a)
			if j > 0:
				v = maxf(v, g[k - GRID_W] - a)
				if i > 0: v = maxf(v, g[k - GRID_W - 1] - b)
				if i < GRID_W - 1: v = maxf(v, g[k - GRID_W + 1] - b)
			g[k] = v


static func _backward(g: PackedFloat32Array, first: int, stop: int) -> void:
	var a := FLOOR_SLOPE * GRID_STEP
	var b := a * 1.41421356
	for j in range(first, stop, -1):
		for i in range(GRID_W - 1, -1, -1):
			var k := j * GRID_W + i
			var v := g[k]
			if i < GRID_W - 1: v = maxf(v, g[k + 1] - a)
			if j < GRID_H - 1:
				v = maxf(v, g[k + GRID_W] - a)
				if i < GRID_W - 1: v = maxf(v, g[k + GRID_W + 1] - b)
				if i > 0: v = maxf(v, g[k + GRID_W - 1] - b)
			g[k] = v


static func _model_box(path: String, id: String) -> AABB:
	if _model_boxes.has(id):
		return _model_boxes[id]
	var box := AABB()
	var scene: Variant = load(path) if not path.is_empty() else null
	if scene is PackedScene:
		var node: Node = (scene as PackedScene).instantiate()
		var first := true
		for m: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
			if m.mesh == null:
				continue
			var part := m.transform * m.mesh.get_aabb()
			box = part if first else box.merge(part)
			first = false
		node.free()
	_model_boxes[id] = box
	return box


## Clouds now cover the world boundary at every zoom. Keep the subject centred:
## the former inward shift could put a ridge back between the camera and the fight.
## At close zoom check the actual formation too. On a slope the slot solver can place
## reserves twice as far out as the nominal ring. Ease out only as far as needed to
## include them. Called once by main.gd focus_fight, never during manual navigation.
const FRAME_RING := 6.0
const FRAME_MARGIN := 0.12
const FRAME_MAX := 48.0
static func framing(stage: Node3D, fight: Vector3, zoom: float) -> Dictionary:
	var frame := {"offset": Vector3.ZERO, "zoom": zoom}
	if not BeastGlades.enabled or zoom >= FRAME_MAX:
		return frame
	var camera: Camera3D = stage.camera
	var size: Vector2 = stage.get_viewport().get_visible_rect().size
	var tan_v := tan(deg_to_rad(camera.fov) * 0.5) * (1.0 - FRAME_MARGIN)
	var tan_h := tan_v * size.x / maxf(1.0, size.y)
	var feet := Vector3(fight.x, float(stage.terrain_y(fight)), fight.z)
	var crowd: Array[Vector3] = [feet + Vector3.UP * 2.6]
	for k in 8:
		var q := feet + Vector3(cos(k * PI / 4.0), 0.0, sin(k * PI / 4.0)) * FRAME_RING
		q.y = float(stage.terrain_y(q))
		crowd.append(q)
	for route: Dictionary in stage.army_routes.values():
		var plan: Dictionary = route.get("engage", {})
		var at: Vector3 = plan.get("beast", Vector3.INF)
		if at.distance_squared_to(feet) < 9.0:
			crowd.append_array(plan.places.values())
	var z := zoom
	while z < FRAME_MAX:
		var pitch := tilt(stage, fight, z, true)
		var dir := Vector3(0.0, sin(pitch), cos(pitch)).rotated(Vector3.UP, float(stage.world_yaw))
		var right := Vector3.UP.cross(dir).normalized()
		var up := dir.cross(right)
		var eye := Vector3(fight.x, height(stage, fight, z, true), fight.z) + dir * z
		var fits := true
		for q: Vector3 in crowd:
			var v := q - eye
			var depth := -v.dot(dir)
			if depth <= 0.1 or absf(v.dot(right)) > depth * tan_h or absf(v.dot(up)) > depth * tan_v:
				fits = false
				break
		if fits:
			break
		z = minf(z + 1.0, FRAME_MAX)
	frame.zoom = z
	return frame


## True while a fight's lift is easing in or out: the camera pose follows it frame by frame.
static func easing() -> bool:
	for f: Dictionary in fights.values():
		if f.lift > 0.0 and (clock < f.since + EASE_MS or f.gone != INF):
			return true
	return false


static func _amp(f: Dictionary) -> float:
	var on := smoothstep(f.since, f.since + EASE_MS, clock)
	return on if f.gone == INF else on * (1.0 - smoothstep(f.gone, f.gone + EASE_MS, clock))


## t in [0, 1] with smoothstep(0, 1, t) = a (bisection).
static func _inverse_ease(a: float) -> float:
	var lo := 0.0
	var hi := 1.0
	for i in 20:
		var m := (lo + hi) * 0.5
		if smoothstep(0.0, 1.0, m) < a:
			lo = m
		else:
			hi = m
	return (lo + hi) * 0.5


## Solve a gesture against the first piece of terrain hit by the cursor. The
## world camera is perspective, so the old aim plane is correct only on flat
## land at the aim height. Keep that plane as the fallback outside the map.
static func anchor_at(stage: Node3D, screen: Vector2) -> Vector3:
	if not BeastGlades.enabled:
		return stage.ground_at(screen)
	var camera: Camera3D = stage.camera
	var o := camera.project_ray_origin(screen)
	var d := camera.project_ray_normal(screen)
	if d.y >= -0.001:
		return stage.ground_at(screen)
	# Start at the top of the terrain bounds for distant views.
	var top: float = stage.terrain_bounds.end.y
	var t := maxf(0.0, (top - o.y) / d.y)
	var a := o + d * t
	while t < 3000.0:
		var q := o + d * t
		if q.y < -10.0:
			break
		if absf(q.x) <= 150.0 and absf(q.z) <= 120.0 and q.y <= float(stage.terrain_y(q)):
			var b := q
			for i in 17:
				var m := (a + b) * 0.5
				if m.y <= float(stage.terrain_y(m)):
					b = m
				else:
					a = m
			return b
		a = q
		t += 0.5
	return stage.ground_at(screen)


## The height and, near a steep fight, pitch depend on the new target. Solve
## for the target at the requested zoom without temporarily moving the camera
## or scheduling extra visibility updates in the input handler.
static func gesture_target(stage: Node3D, anchor: Vector3, screen: Vector2, zoom: float) -> Vector3:
	var camera: Camera3D = stage.camera
	var local_ray := camera.global_basis.inverse() * camera.project_ray_normal(screen)
	var yaw := Basis(Vector3.UP, float(stage.camera_yaw))
	var guess: Vector3 = stage.camera_target
	for i in 24:
		var basis := yaw * Basis(Vector3.RIGHT, -tilt(stage, guess, zoom))
		var ray := basis * local_ray
		if ray.y >= -0.001:
			break
		var offset := basis.z * zoom
		var distance := (anchor.y - height(stage, guess, zoom) - offset.y) / ray.y
		if distance <= 0.0:
			break
		var next := anchor - ray * distance - offset
		next.y = guess.y
		next.x = clampf(next.x, -CLAMP.x, CLAMP.x)
		next.z = clampf(next.z, -CLAMP.y, CLAMP.y)
		if next.distance_squared_to(guess) < 0.0000000004:
			return next
		guess = next if i < 3 else guess.lerp(next, 0.65)
	return guess
