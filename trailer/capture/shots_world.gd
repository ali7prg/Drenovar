extends Node
## World-map shots: the player's decision (creature → squad → march), the march out and the hunts
## (Velkor, Rootbreaker, Stonefang, Tenerys) framed by a scripted camera. Every take is played: the
## clicks go through the window's input path and the realm (production V6 rules) resolves the fight.
const T := {"assemble": "Assemble a squad", "all": "All available"}
var d: Node
var game: Node
var dry := false
var army_full := {"ENG-01": 40, "ENG-02": 40, "ENG-03": 40, "ENG-04": 20, "ENG-06": 20}

func _init(director: Node) -> void:
	d = director
	game = director.game
	dry = director.args.has("dry")

# ------------------------------------------------------------------ helpers

func rec(take: String, seconds: float, per_frame := Callable()) -> void:
	## Records `seconds` of game time (or, dry, snapshots at 0 / middle / end).
	var n := int(round(seconds * d.FPS))
	if dry:
		await d.snapshot(take + "_a")
		await d.frames(n / 2)
		await d.snapshot(take + "_b")
		await d.frames(n - n / 2)
		await d.snapshot(take + "_c")
		return
	await d.rec_on(take)
	for i in n:
		if per_frame.is_valid():
			per_frame.call(float(i) / n)
		await d.frames(1)
	d.rec_off()

func open_world() -> void:
	if game.map_name == "world":
		return
	if game.modal.visible:
		await d.key(KEY_ESCAPE)
	# Built in the launch screen's large slices (Landscape.launching): a CPU frame costs seconds here.
	var L = load("res://src/landscape.gd")
	L.launching = true
	game.show_scene("world")
	await d.until(func(): return game.map_name == "world" and not game.scene_loading and is_instance_valid(game.stage), 20000)
	L.launching = false
	await d.frames(30)
	d.log_line("world map open")

func target_of(species: String) -> Dictionary:
	var engaged := {}
	for a in game.state.world.get("armies", []):
		engaged[str(a.get("target", ""))] = true
	for e in game.v6_panels.world_view.nearest_first(game.state.world.encounters):
		if engaged.has(str(e.id)):
			continue
		var sp := str(e.get("species", e.get("spec", {}).get("id", "")))
		if sp == species and e.get("status") == "alive" and game.hall_level() >= int(e.get("spec", {}).get("requiredHall", 1)):
			return e
	return {}

func creature_point(target: Dictionary) -> Vector3:
	return game.stage.ground_point(game.stage.point(target.position))

func marker_screen(id: String) -> Vector2:
	for m in game.stage.creature_markers:
		if m.id == id:
			return game.stage.camera.unproject_position(m.position)
	return Vector2(-1, -1)

func army_for(target_id: String) -> Dictionary:
	for a in game.state.world.get("armies", []):
		if a.get("target") == target_id and str(a.get("status", "")) != "returned":
			return a
	return {}

func reset_army() -> void:
	await d.realm_post("/test/army", {"units": army_full})
	await d.refresh_state()

## The hunt order the way a player gives it: creature on the map → hunt window → «Assemble a squad»
## → «All available» → «Send the squad». Recorded when `take` is set (HUD on).
func order_hunt(target: Dictionary, take := "", zoom := 70.0) -> bool:
	var at := creature_point(target)
	d.hud(true)   # the game's windows live on the HUD layer
	d.cam_set(at + Vector3(0, 0, 10), zoom)
	await d.frames(10)
	if not take.is_empty():
		d.hud(true)
		if dry:
			await d.snapshot(take + "_start")
		else:
			await d.rec_on(take)
		await d.frames(10)
	var screen := marker_screen(str(target.id))
	if screen.x >= 0:
		await d.click(screen, 10)
	if not await d.until(func(): return game.modal.visible, 45):
		game.inspect_encounter(target)
		await d.until(func(): return game.modal.visible, 60)
	await d.frames(14)
	if dry and not take.is_empty():
		await d.snapshot(take + "_window")
	await d.click_text(T.assemble, 90)
	if not await d.until(func(): return d.named("MarchSend") != null, 120):
		d.log_line("no MarchSend; modal %s «%s»" % [str(game.modal.visible), game.modal_title.text])
		return false
	await d.frames(10)
	await d.click_text(T.all, 90)
	await d.until(func(): return d.named("MarchSend") != null and not (d.named("MarchSend") as BaseButton).disabled, 120)
	await d.frames(14)
	if dry and not take.is_empty():
		await d.snapshot(take + "_squad")
	await d.click_control(d.named("MarchSend"), 10)
	# The answer («Action complete») ends the take; the march itself is read from a fresh state.
	await d.until(func(): return not game.busy, 150)
	await d.frames(20)
	if not take.is_empty() and not dry:
		d.rec_off()
	await d.refresh_state()
	var ok: bool = await d.until(func(): return not army_for(str(target.id)).is_empty(), 90)
	d.log_line("hunt ordered on %s %s: %s" % [str(target.get("species", "")), str(target.id), str(ok)])
	return ok

## Un-filmed orders: the same command the window's «Send the squad» sends (main.gd command()),
## in one frame instead of a hundred drawn ones.
func quick_order(target: Dictionary) -> bool:
	var units := {}
	var left: int = game.march_limit()
	for id in ["ENG-01", "ENG-02", "ENG-03", "ENG-04", "ENG-06"]:
		var have := int(game.state.get("healthy", {}).get(id, army_full.get(id, 0)))
		var n := mini(have, left)
		if n > 0:
			units[id] = n
			left -= n
	var order := {"kind": "worldMarch", "encounterId": str(target.id), "units": units,
		"requestId": Crypto.new().generate_random_bytes(16).hex_encode(), "worldKind": game.world_kind(target)}
	var ok: bool = await game.command(order, Callable())
	await d.refresh_state()
	d.log_line("quick order on %s: %s, units %s" % [str(target.id), str(ok), str(units)])
	return ok and not army_for(str(target.id)).is_empty()

## Where the fight is drawn: the squad halts at the end of its path, beside the beast; the frame is
## centred between that point and the beast's current place (from the latest state).
func fight_center(target: Dictionary, army: Dictionary) -> Vector3:
	var beast := creature_point(target)
	for e in game.state.world.encounters:
		if e.id == target.id:
			beast = creature_point(e)
	var path: Variant = army.get("path")
	if path is Array and not path.is_empty() and path[-1] is Dictionary:
		var halt: Vector3 = game.stage.ground_point(game.stage.point(path[-1]))
		return halt.lerp(beast, 0.5)
	return beast

# ------------------------------------------------------------------ shots

## B1 + B2: the decision and the march out (Velkor), then the Velkor fight (C).
func hunt_velkor() -> void:
	await hunt("velkor", "b1_order_velkor", true)

## The Velkor march already sent in session s1 (its order take is b1_order_velkor): march + fight.
func march_velkor() -> void:
	await hunt("velkor", "", true)

func velkor() -> void:
	await hunt("velkor", "", true)

func hunt_kornelom() -> void:
	await hunt("kornelom", "", false)

func hunt_kamneklyk() -> void:
	await hunt("kamneklyk", "", false)

func hunt_tenerys() -> void:
	await hunt("tenerys", "", false)

func hunt(species: String, order_take: String, march_take: bool) -> void:
	await open_world()
	game.camera_locked = true
	var target := {}
	for a in game.state.world.get("armies", []):
		if str(a.get("worldKind", "")) == species and str(a.get("status", "")) == "outbound":
			for e in game.state.world.encounters:
				if e.id == a.get("target"):
					target = e
	if target.is_empty():
		await reset_army()
		target = target_of(species)
	if target.is_empty():
		d.log_line("no %s to hunt" % species)
		return
	if not army_for(str(target.id)).is_empty():
		d.log_line("%s: a march on %s is already under way; filming it" % [species, str(target.id)])
	elif order_take.is_empty():
		if not await quick_order(target):
			return
	else:
		if not await order_hunt(target, order_take):
			return
	if game.modal.visible:
		await d.key(KEY_ESCAPE)
	d.hud(false)
	var army := army_for(str(target.id))
	var arrives := float(army.get("arrivesAt", 0))
	var starts := float(army.get("startsAt", d.vms))
	d.log_line("%s: march %d ms, arrives at %d (now %d)" % [species, int(arrives - starts), int(arrives), int(d.vms)])
	if march_take:
		# B2: the squad leaves; the camera rides along behind it, high and wide.
		game.camera_locked = false
		game.followed_army = str(army.id)
		game.stage.zoom = 50.0
		await d.frames(45)
		await rec("b2_march_" + species, 3.0)
		game.followed_army = ""
		game.camera_locked = true
	# Skip the walk: both clocks jump ahead. After a jump the game's shown clock starts up to 4 s
	# behind and catches up at 1.6x (combat_presentation.gd) — never recorded: the take starts only
	# once the shown clock runs at its normal distance again, ~1.5 s before the squad reaches the beast.
	if game.modal.visible:
		await d.key(KEY_ESCAPE)
	await d.jump_to(arrives - 6600.0)
	# The shown clock restarts at the new time, as when the map is opened afresh (combat_presentation.gd
	# frame(): previous_time = -INF), instead of a 1.6x catch-up over ~200 drawn set-up frames.
	game.stage.combat_view.previous_time = -INF
	var center := fight_center(target, army)
	var yaw0: float = game.stage.world_yaw + deg_to_rad(float(d.args.get("yaw_" + species, "0")))
	d.cam_set(center, 44.0, yaw0)
	var cv: Variant = game.stage.combat_view
	var caught := func() -> bool: return cv.frame_time >= game.virtual_ms - cv.delay_ms - 60.0
	await d.until(caught, 120)
	d.log_line("%s: shown clock caught up at vms %d (delay %d ms), arrival shown in %d ms" % [species, int(d.vms),
		int(cv.delay_ms), int(arrives - cv.frame_time)])
	var lead: float = clampf(arrives - float(cv.frame_time) - 1500.0, 0.0, 9000.0)
	if lead > 0.0:
		await d.frames(int(lead / d.FRAME_MS))
	center = fight_center(target, army_for(str(target.id)))
	for m in game.stage.creature_markers:
		if m.id == str(target.id):
			center = m.position - Vector3.UP * 2.5 - Vector3(0, 0, 1).rotated(Vector3.UP, yaw0) * 2.6
	d.cam_set(center, 30.0, yaw0)
	d.log_line("%s: fight framed at %s" % [species, str(center)])
	# C: one continuous take of the whole fight: wide → push in → slow orbit → hold.
	# The frame is anchored where the beast stands when the take starts (its map marker then matches
	# the drawn creature; during the fight the marker follows the patrol data, not the drawing). The
	# camera orbits that point, aimed a little beyond it so the tall body sits mid-frame.
	var anchor := center + Vector3(0, 0, 1).rotated(Vector3.UP, yaw0) * 2.6
	var path := func(k: float) -> void:
		var z := lerpf(30.0, 19.0, smoothstep(0.0, 0.6, k))
		var y := yaw0 + deg_to_rad(24.0) * smoothstep(0.1, 1.0, k)
		game.followed_army = ""
		game.stage.target = anchor - Vector3(0, 0, 1).rotated(Vector3.UP, y) * 2.6
		game.stage.zoom = z
		game.stage.world_yaw = y
		game.stage.update_camera(0.0, true)
	await rec("c_fight_" + species, float(d.args.get("fight_s", "12")), path)
	await d.frames(60)
	d.log_line("%s: after fight, reports %d" % [species, game.state.get("reports", []).size()])

## C only: a fresh hunt, ordered with the game's own command (unfilmed), then the fight.
func fight_velkor() -> void:
	await hunt("velkor", "", false)

func fight_kornelom() -> void:
	await hunt("kornelom", "", false)

func fight_kamneklyk() -> void:
	await hunt("kamneklyk", "", false)
