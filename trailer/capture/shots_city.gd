extends Node
## Settlement shots: establishing view for the DRENOVAR sign, troops on the parade ground, the
## recruitment window's 3D soldier, the Army window. HUD off for views, on for the windows.
var d: Node
var game: Node
var dry := false

func _init(director: Node) -> void:
	d = director
	game = director.game
	dry = director.args.has("dry")

func rec(take: String, seconds: float, per_frame := Callable()) -> void:
	var n := int(round(seconds * d.FPS))
	if dry:
		if per_frame.is_valid():
			per_frame.call(0.0)
		await d.snapshot(take + "_a")
		for i in n:
			if per_frame.is_valid():
				per_frame.call(float(i) / n)
			await d.frames(1)
		await d.snapshot(take + "_c")
		return
	await d.rec_on(take)
	for i in n:
		if per_frame.is_valid():
			per_frame.call(float(i) / n)
		await d.frames(1)
	d.rec_off()

## The settlement's markers use the city's own building types (Town Hall = ECO-05, Barracks = MIL-01),
## the V6 panels the B-codes: either is accepted.
const CITY_TYPE := {"B01": "ECO-05", "B11": "MIL-01"}

func building_at(type: String) -> Vector3:
	for want in [type, CITY_TYPE.get(type, type)]:
		for m in game.stage.place_markers:
			var item: Variant = m.get("item")
			if item is Dictionary and str(item.get("type", "")) == want:
				return m.position
	d.log_line("no marker for %s; types: %s" % [type, str(game.stage.place_markers.map(func(m): return str(m.get("item", {}).get("type", "")) if m.get("item") is Dictionary else "-"))])
	return Vector3.INF

func to_city() -> void:
	if game.map_name != "city":
		var L = load("res://src/landscape.gd")
		L.launching = true
		game.show_scene("city")
		await d.until(func(): return game.map_name == "city" and not game.scene_loading and is_instance_valid(game.stage), 20000)
		L.launching = false
	if game.modal.visible:
		await d.key(KEY_ESCAPE)
	await d.frames(30)

## A3: the settlement from above, a slow push toward the Town Hall (behind the DRENOVAR sign).
func establish() -> void:
	await to_city()
	d.hud(false)
	var hall := building_at("B01")
	if hall == Vector3.INF:
		hall = game.stage.target
	# In this isometric view a +x/+z offset of the target moves the subject up the frame: the push
	# ends on the Town Hall itself, starting a little toward the gate (south-east) and wider.
	var from := hall + Vector3(3, 0, 3)
	var to := hall + Vector3(0.5, 0, 0.5)
	d.cam_set(from, 84.0)
	await d.frames(10)
	await rec("a3_settlement", 4.2, func(k: float) -> void:
		var e := k * k * (3.0 - 2.0 * k)
		game.stage.target = from.lerp(to, e)
		game.stage.zoom = lerpf(84.0, 62.0, e)
		game.stage.update_camera(0.0, true))

## D: the parade ground by the barracks — soldiers drilling, close and low.
func parade() -> void:
	await to_city()
	d.hud(false)
	var barracks := building_at("B11")
	if barracks == Vector3.INF:
		d.log_line("no barracks marker")
		return
	var a := barracks + Vector3(-6, 0, 4)
	var b := barracks + Vector3(2, 0, 9)
	d.cam_set(a, 26.0)
	await d.frames(10)
	await rec("d_parade", 4.0, func(k: float) -> void:
		var e := k * k * (3.0 - 2.0 * k)
		game.stage.target = a.lerp(b, e)
		game.stage.zoom = lerpf(26.0, 21.0, e)
		game.stage.update_camera(0.0, true))

## D: the recruitment window — the soldier on the training stage (the game's own showcase pose).
func recruit() -> void:
	await to_city()
	d.hud(true)
	game.v6_panels.recruit.open("B11", "ENG-02")
	await d.until(func(): return d.named("UnitStage") != null, 600)
	await d.frames(90)
	await d.park_mouse()
	await rec("d_recruit_swordsman", 3.2)
	game.v6_panels.recruit.open("B11", "ENG-01")
	await d.frames(60)
	await rec("d_recruit_spearman", 2.6)
	await d.key(KEY_ESCAPE)
	await d.frames(30)

## D: the Army window — the troops at home, by type.
func army() -> void:
	await to_city()
	d.hud(true)
	game.v6_panels.army()
	await d.until(func(): return d.named("ArmyBand") != null, 600)
	await d.frames(60)
	await d.park_mouse()
	await rec("d_army_window", 3.0)
	await d.key(KEY_ESCAPE)
	await d.frames(30)

# ------------------------------------------------------------------ city hunt: march out, fight at the walls

var army_full := {"ENG-01": 40, "ENG-02": 40, "ENG-03": 40, "ENG-04": 20, "ENG-06": 20}

func city_target(level: int) -> Dictionary:
	for e in game.state.get("encounters", []):
		if str(e.get("status", "")) == "alive" and int(e.get("level", 1)) == level:
			return e
	for e in game.state.get("encounters", []):
		if str(e.get("status", "")) == "alive":
			return e
	return {}

func city_army(target_id: String) -> Dictionary:
	for a in game.state.get("armies", []):
		if str(a.get("target", a.get("encounterId", ""))) == target_id and str(a.get("status", "")) != "returned":
			return a
	return {}

func point_of(p: Variant) -> Vector3:
	return game.stage.ground_point(game.stage.point(p)) if p is Dictionary else Vector3.INF

## The squad leaves through the gate (fixed camera on the road), then the fight at the walls.
func city_hunt() -> void:
	await to_city()
	game.camera_locked = true
	await d.realm_post("/test/army", {"units": army_full})
	await d.refresh_state()
	var target := city_target(2)
	if target.is_empty():
		d.log_line("no city hunt target")
		return
	var units := {}
	var left: int = game.march_limit()
	for id in ["ENG-01", "ENG-02", "ENG-03", "ENG-04", "ENG-06"]:
		var n := mini(int(army_full[id]), left)
		if n > 0:
			units[id] = n
			left -= n
	var order := {"kind": "deploy", "encounterId": str(target.id), "units": units,
		"requestId": Crypto.new().generate_random_bytes(16).hex_encode()}
	var ok: bool = await game.command(order, Callable())
	await d.refresh_state()
	var army := city_army(str(target.id))
	d.log_line("city hunt on %s L%d: %s, army %s" % [str(target.get("species", "")), int(target.get("level", 0)), str(ok), str(army.get("id", "-"))])
	if army.is_empty():
		d.log_line("armies: %s" % str(game.state.get("armies", [])).left(600))
		return
	var path: Array = army.get("path", [])
	var starts := float(army.get("startsAt", d.vms))
	var arrives := float(army.get("arrivesAt", d.vms))
	d.log_line("city march %d ms over %d points" % [int(arrives - starts), path.size()])
	# B2: a fixed frame on the road a third of the way out; the column passes through it.
	d.hud(false)
	var spot: Vector3 = point_of(path[mini(path.size() - 1, path.size() / 3)]) if not path.is_empty() else game.stage.target
	d.cam_set(spot, 24.0)
	var cv: Variant = game.stage.combat_view
	cv.previous_time = -INF
	# start when the shown column is ~1.2 s before the spot (shown clock = realm − delay)
	var travel := arrives - starts
	var reach := starts + travel * 0.33 - 1200.0 + float(cv.delay_ms)
	await d.jump_to(maxf(d.vms, reach))
	cv.previous_time = -INF
	await d.frames(12)
	await rec("b2_city_march", 4.5)
	# C: the fight at the walls, closer than the world map (soldiers are twice the size here).
	await d.jump_to(arrives - 3000.0)
	cv.previous_time = -INF
	var halt: Vector3 = point_of(path[-1]) if not path.is_empty() else spot
	var beast: Vector3 = point_of(target.get("position"))
	var center: Vector3 = halt.lerp(beast, 0.5) if beast != Vector3.INF else halt
	d.cam_set(center, 26.0)
	await d.until(func() -> bool: return cv.frame_time >= game.virtual_ms - cv.delay_ms - 60.0, 90)
	var lead: float = clampf(arrives - float(cv.frame_time) - 1200.0, 0.0, 8000.0)
	await d.frames(int(lead / d.FRAME_MS))
	await rec("c_fight_tenerys_city", 12.0, func(k: float) -> void:
		game.stage.target = center
		game.stage.zoom = lerpf(26.0, 17.0, smoothstep(0.0, 0.6, k))
		game.stage.update_camera(0.0, true))
	game.camera_locked = false
