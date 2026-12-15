extends SceneTree
## Generate both local input files with qa_tenerys_cases.mjs. Run in a fresh
## profile with DRENOVAR_RIVER_CASES set to their directory. No network.
## godot --headless --main-pack DRENOVAR.pck -s /absolute/path/to/qa_tenerys.gd
## Acceleration changes the clock of the harness only, not the game.

const Profile = preload("res://src/map_profile.gd")
const Shape = preload("res://src/river/river_shape.gd")
const CombatV010 = preload("res://combat_v010/runtime/combat_v010_presenter.gd")
const Clock = preload("res://src/combat_presentation.gd")
var folder := OS.get_environment("DRENOVAR_RIVER_CASES")
var build := ""
var failed := 0
var count := 0
var expected := 0
var total_beast := 0
var wet_beast := 0
var total_units := 0
var wet_units := 0
var frame_ms := 25.0

func _initialize() -> void:
	call_deferred("run")

func test_case(stage, data: Dictionary, row: Dictionary) -> void:
	var state: Dictionary = data.demo.duplicate(true)
	state.city = row.city
	state.encounters = row.targets
	state.armies = []
	stage.present(state)
	while not stage.town_plan_tasks.is_empty(): await process_frame
	var enc: Dictionary = row.enc
	var army: Dictionary = row.army
	var key: String = row.name
	var at: Vector3 = stage.point(enc.position)
	# The wall adapter must not silently turn a ferry into a footpath.
	var reverse_path: Array = army.path.duplicate(true)
	reverse_path.reverse()
	for trip in [army.path, reverse_path]:
		var plain = stage.route_for(trip, false)
		if plain.ferry.has(1) and not stage.route_for(trip, true).ferry.has(1):
			failed += 1
			push_error("Missing crossing for " + key)
	var start := float(army.battleAt)
	var needed := 0
	for n in army.units.values(): needed += int(n)
	var pounces := 0
	for e in army.presentation.events:
		if e.kind == "pounce": pounces += 1
	Clock.stretch(army, {})
	var ends := float(army.battleEndsAt)
	var attack_ms := 0.0
	state.encounters = [enc]
	stage.engage_sync = true
	stage.target = at
	stage.zoom = 30.0
	stage.update_camera(0, true)
	var warm := Time.get_ticks_msec()
	var actor0: Node3D
	var shown0: Dictionary = army.duplicate(true)
	shown0.status = "outbound"
	state.armies = [shown0]
	while Time.get_ticks_msec() - warm < 5000:
		stage.present_armies(state, start - 3500.0)
		actor0 = stage.actors.get_node_or_null(str(army.id))
		if actor0 != null and actor0.get_child_count() >= needed: break
		await process_frame
	while stage.lane_busy: await process_frame
	var rootmin := Vector3(0,INF,0)
	var centerwet := 0
	var active := 0
	var peak := 0.0
	var feetmin := INF
	var feetwet := 0
	var unitwet := 0
	var unitmin := Vector3(0,INF,0)
	var unitseen := 0
	var unitbelow := 0
	var boat := 0
	var unitfirst := ""
	var subfirst := ""
	var units_seen := {}
	var t := start - 2500.0
	while t < ends:
		var shown: Dictionary = army.duplicate(true)
		shown.status = "outbound" if t < start else "fighting"
		enc.status = "alive" if t < start else "fighting"
		state.armies = [shown]
		stage.present_armies(state,t)
		stage.present_creatures(state,t,frame_ms/1000.0)
		var beast = stage.creatures.get_node_or_null(str(enc.id))
		if beast != null and t >= start and beast.visible:
			var p: Vector3 = beast.global_position
			active += 1
			if p.y < rootmin.y: rootmin = p
			if p.y < Shape.WATER_LEVEL: centerwet += 1
			if str(beast.get_meta("clip", "")) == "Attack": attack_ms += frame_ms
			peak = maxf(peak, Vector2(p.x-at.x,p.z-at.z).length())
			var body: Vector2 = stage.creature_body(enc)
			var yaw: float = beast.rotation.y - stage.CREATURE_YAW
			for k in 16:
				var ofs := Vector3(body.y*cos(k*TAU/16.),0,body.x*sin(k*TAU/16.)).rotated(Vector3.UP,yaw)
				var q = stage.ground_point(p+ofs)
				feetmin = minf(feetmin,q.y)
				if q.y < Shape.WATER_LEVEL: feetwet += 1
			var units = stage.actors.get_node_or_null(str(army.id))
			if units != null:
				var ferry = units.get_node_or_null("Ferry")
				for unit in units.get_children():
					if not unit is Node3D or not unit.visible or unit.name==&"Ferry": continue
					var u: Vector3 = unit.global_position
					var q = stage.ground_point(u)
					unitseen += 1
					units_seen[str(unit.name)] = true
					if q.y < unitmin.y: unitmin = q
					if u.y < Shape.WATER_LEVEL:
						unitbelow += 1
						if subfirst.is_empty(): subfirst = " sub=%s@%d=%s ground=%.2f"%[unit.name, int(t-start),str(u),q.y]
					if q.y < Shape.WATER_LEVEL:
						if ferry and ferry.visible and absf(u.y-stage.FERRY_DECK) < 0.01:
							boat += 1
						else:
							unitwet += 1
							if unitfirst.is_empty(): unitfirst = " first=%s@%d=%s ground=%.2f"%[unit.name, int(t-start),str(u), q.y]
		t += frame_ms
	var good := active > 0 and units_seen.size() == needed and unitwet == 0 and unitbelow == 0 and centerwet == 0 and feetwet == 0
	if not good: failed += 1
	count += 1
	total_beast += active
	wet_beast += centerwet
	total_units += unitseen
	wet_units += unitwet
	print(build, " ", key, " ", "PASS" if good else "FAIL", " at=", at, " pounce=", pounces, " attack_ms=", attack_ms, " min=", rootmin, " wet=", centerwet, "/", active, " reach=%.2f"%peak, " ellipse=",feetwet,"(%.2f)"%feetmin," soldiers=",units_seen.size(),"/",needed," wet=",unitwet,"/",unitseen," submerged=",unitbelow," raft=",boat," low=",unitmin,unitfirst,subfirst)
	while stage.lane_busy: await process_frame
	for cache in stage.army_routes.values():
		var solver = cache.get("engage",{}).get("slot_solver")
		if solver: solver.release()
	stage.army_routes.clear()
	await process_frame

func run() -> void:
	root.size = Vector2i(1366,630)
	var stage_script = load("res://src/landscape.gd")
	var filter := OS.get_environment("DRENOVAR_RIVER_FILTER")
	if OS.get_environment("DRENOVAR_RIVER_STEP") in ["25","50","100"]: frame_ms=float(OS.get_environment("DRENOVAR_RIVER_STEP"))
	for key in ["1035","1036"]:
		build = key
		if not OS.get_environment("DRENOVAR_RIVER_PROFILE").is_empty() and OS.get_environment("DRENOVAR_RIVER_PROFILE") != build: continue
		Profile.configure(build)
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
		var input := folder.path_join("river-" + build + ".json")
		if not folder.is_absolute_path() or not FileAccess.file_exists(input):
			push_error("Missing synthetic cases for " + build)
			quit(2)
			return
		var cases: Array = JSON.parse_string(FileAccess.get_file_as_string(input))
		if cases.size() != 11:
			push_error("Incomplete synthetic case set")
			quit(2)
			return
		var stage = stage_script.new()
		root.add_child(stage)
		stage.engage_sync=true
		stage.lanes.slice_override = 1000000
		var original:Dictionary=data.demo.duplicate(true)
		original.armies=[]
		await stage.setup(data,original,"city",{})
		CombatV010.set_enabled(true)
		while not stage.attach_townsfolk(): await process_frame
		if OS.get_environment("DRENOVAR_RIVER_FOREST")=="1": await stage.attach_forest_world()
		for row in cases:
			if filter.is_empty() or filter in str(row.name):
				expected+=1
				await test_case(stage,data,row)
		stage.queue_free()
		await process_frame
		await process_frame
	print("RIVER_QA count=",count," expected=",expected," failed=",failed," beast wet=",wet_beast,"/",total_beast," soldier wet=",wet_units,"/",total_units)
	quit(0 if failed==0 and count==expected and count>0 else 1)
