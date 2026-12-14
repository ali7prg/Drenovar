extends SceneTree
## Build 1028: the field animation defects of the 1027 animation QA (№4, №5, №6, №7), replayed on the real
## city and world scenes (src/landscape.gd) from the combat lab's offline fixtures (assets/combat-lab) with
## the server clock stepped by hand, and measured.
##   godot --headless --path godot/project -s qa_anim_1028_field.gd -- [--only=cold,bow,muster,turn,models]
##     [--report=/abs/report.json] [--shots=/abs/dir (under Xvfb) --every=3]
##
## №5 cold: a process that has never loaded a crossbowman is shown the R04 fight 2.3 s in: all five ENG-04
##    stand on the field in that first frame (run first: it needs the cold caches).
## №4 bow: both attack variants of ENG-03 — the string is drawn and the arrow nocked before the release
##    event, straight and empty from it on; in the R03 fight the string of every archer whose arrow is in
##    flight is straight (first volley and the following ones).
## №6 muster: five soldiers of each type from the column's creation to past its start — nobody moves while
##    waiting, nobody stands in a neighbour, the closing-up into the lane is walked after the start.
## №10 №11 models: no thigh or toe weight on the spearman's shins (both LODs); the crossbowman's left
##    wrist on its modelled grip through Idle and at the start and end of Attack, Reload and Hit.
## №7 turn: the world patrols of Velkor, Kamneklyk and Kornelom over three turn-abouts — the body
##    turns only while the authored turn clip plays, at the clip's rate, and a standing foot stays put.

const CombatV010 = preload("res://combat_v010/runtime/combat_v010_presenter.gd")
const CreatureVisuals = preload("res://src/creature_visuals.gd")
const FPS := 30.0

var data: Dictionary
var lab: Node
var stage: Node3D
var cases := {}
var checks := 0
var failures: Array[String] = []
var report := {}
var shots := ""
var every := 3
var frame_no := 0
var view: Dictionary = {}
var next_packet := -INF
var packet_state: Dictionary = {}

func _initialize() -> void:
	call_deferred("run")

func check(value: bool, detail: String) -> void:
	checks += 1
	print("  ok   " if value else "  FAIL ", detail)
	if not value:
		failures.append(detail)

func snap(tag: String, t: float) -> void:
	if shots.is_empty() or frame_no % every != 0:
		return
	root.get_texture().get_image().save_png(shots.path_join("%s_%07.3f.png" % [tag, t]))

func run() -> void:
	var only := ""
	var report_path := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--only="):
			only = argument.trim_prefix("--only=")
		if argument.begins_with("--report="):
			report_path = argument.trim_prefix("--report=")
		if argument.begins_with("--shots="):
			shots = argument.trim_prefix("--shots=")
			DirAccess.make_dir_recursive_absolute(shots)
		if argument.begins_with("--every="):
			every = maxi(1, int(argument.trim_prefix("--every=")))
	root.size = Vector2i(1366, 630)
	lab = load("res://src/combat_lab.gd").new()    # for its fixture packets only (never enters the tree)
	data = lab.load_game_data()
	for file in ["cases", "regressions"]:
		for c in JSON.parse_string(FileAccess.get_file_as_string("res://assets/combat-lab/%s.json" % file)):
			cases[String(c.name)] = c
	for scenario in ["cold", "bow", "muster", "turn", "models"]:
		if only.is_empty() or scenario in only.split(","):
			print("QA_ANIM_1028_FIELD scenario ", scenario)
			await call("scenario_" + scenario)
	print("QA_ANIM_1028_FIELD checks=", checks, " failures=", failures.size())
	for failure in failures:
		print("  FAIL ", failure)
	if not report_path.is_empty():
		report.checks = checks
		report.failures = failures
		FileAccess.open(report_path, FileAccess.WRITE).store_string(JSON.stringify(report, "  "))
	lab.free()
	quit(0 if failures.is_empty() else 1)

# ------------------------------------------------------------------ the stage, as the lab builds it
func stage_for(map: String, state: Dictionary) -> void:
	if stage != null and is_instance_valid(stage) and stage.map_name == map:
		return
	if stage != null and is_instance_valid(stage):
		stage.queue_free()
		await process_frame
	stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, state, map, {})

func look(at: Vector3, zoom: float) -> void:
	stage.target = at
	stage.zoom = zoom
	stage.update_camera(0, true)

func begin_case(c: Dictionary) -> void:
	var initial: Dictionary = c.snapshots[0].state
	await stage_for(String(c.map), initial)
	var rows: Array = initial.world.encounters if c.map == "world" else initial.encounters
	var target: Dictionary = rows.filter(func(e): return e.id == c.target)[0]
	look(stage.ground_point(stage.point(target.position)) + Vector3(-3, 2, -3), 23.0 if c.map == "city" else 42.0)
	stage.combat_view = load("res://src/combat_presentation.gd").new()
	next_packet = -INF

## One frame of the case's fight at `elapsed` ms of its battle (a server packet every 800 ms, as the lab polls).
func battle_frame(c: Dictionary, elapsed: float) -> void:
	var army: Dictionary = c.snapshots[0].state.armies[0] if c.map == "city" else c.snapshots[0].state.world.armies[0]
	if elapsed >= next_packet:
		packet_state = lab.packet(c, elapsed)
		next_packet = elapsed + 800.0
	view = stage.combat_view.frame(packet_state, float(army.battleAt) + elapsed, c.map)
	stage.present_armies(view.state, view.time)
	stage.present_creatures(view.state, view.time, 1.0 / FPS)

func soldiers(army_id: String, unit_id: String) -> Array:
	var actor := stage.actors.get_node_or_null(NodePath(army_id)) as Node3D
	var found: Array = []
	if actor != null:
		for unit in actor.get_children():
			if String(unit.name).begins_with(unit_id + "_") and (unit as Node3D).visible:
				found.append(unit)
	return found

func skeleton_of(node: Node) -> Skeleton3D:
	var found: Array = node.find_children("*", "Skeleton3D", true, false)
	return found[0] if not found.is_empty() else null

func bone_world(node: Node, bone: String) -> Vector3:
	var skeleton := skeleton_of(node)
	if skeleton == null:
		return Vector3.INF
	var index := skeleton.find_bone(bone)
	return skeleton.global_transform * skeleton.get_bone_global_pose(index).origin if index >= 0 else Vector3.INF

# ------------------------------------------------------------------ №5 cold start into a fight
func scenario_cold() -> void:
	var c: Dictionary = cases.R04
	await begin_case(c)
	var army: Dictionary = c.snapshots[0].state.armies[0]
	var model_path := String(data.unitModels["ENG-04"].field)
	check(not stage.models.has(model_path) and not CombatV010._libraries.has(CombatV010.library_path("troop", "ENG-04")),
		"cold: this process has loaded neither the ENG-04 model nor its combat library")
	# The fight is first shown 2.3 s in — where the 1027 recording has −494 over an empty field.
	battle_frame(c, 2300.0)
	var there := soldiers(String(army.id), "ENG-04").size()
	check(there == 5, "cold: %d of 5 crossbowmen stand on the field in the first frame of the fight (2.3 s)" % there)
	await process_frame
	var driven := 0
	for unit in soldiers(String(army.id), "ENG-04"):
		if CombatV010.owns(unit):
			driven += 1
	check(driven == 5, "cold: %d of 5 are on the combat library (not left on legacy clips)" % driven)
	# The same fight shown from its start in a warm process, and the server's events as recorded.
	await begin_case(c)
	var first := INF
	var elapsed := -1000.0
	while elapsed <= 12000.0:
		battle_frame(c, elapsed)
		await process_frame
		if first == INF and soldiers(String(army.id), "ENG-04").size() == 5:
			first = elapsed
		elapsed += 1000.0 / FPS
	check(first <= -900.0, "warm repeat: all five there %.2f s before the battle" % (-first / 1000.0))
	var shown: Array = stage.army_battle_events((view.state.armies as Array)[0]) if not (view.state.armies as Array).is_empty() else []
	var order_ok := shown.size() == (c.events as Array).size()
	for i in mini(shown.size(), (c.events as Array).size()):
		var row: Array = stage.event_row(shown[i])
		if absf(float(row[0]) - float(c.events[i].at)) > 0.5 or String(row[1]) != String(c.events[i].kind):
			order_ok = false
	check(order_ok, "the fight's events as recorded: %d of %d, same order" % [shown.size(), (c.events as Array).size()])

# ------------------------------------------------------------------ №4 the archer's release
func scenario_bow() -> void:
	CombatV010.ready_now("troop", "ENG-03")
	var model: Node3D = load(String(data.unitModels["ENG-03"].field)).instantiate()
	root.add_child(model)
	model.position = Vector3(0, -200, 0)
	check(CombatV010.install(model, "troop", "ENG-03"), "bow: combat library on a fresh ENG-03")
	var info: Dictionary = CombatV010.info(model)
	var player: AnimationPlayer = info.player
	var skeleton := skeleton_of(model)
	var string_bone := skeleton.find_bone("bowstring")
	var arrow_bone := skeleton.find_bone("nocked_arrow")
	check(string_bone >= 0 and arrow_bone >= 0, "bow: the model has the string and nocked-arrow joints")
	var release := float(info.release_ms) / 1000.0
	player.play(CombatV010.animation_name(info, &"idle"))
	player.seek(0.0, true)
	var straight := skeleton.get_bone_pose_position(string_bone)
	var curves := {}
	for clip in [&"attack_a", &"attack_b"]:
		var name := CombatV010.animation_name(info, clip)
		var length := player.get_animation(name).length
		player.play(name)
		var rows: Array = []
		var t := 0.0
		while t <= length + 0.0001:
			player.seek(t, true)
			skeleton.force_update_all_bone_transforms()
			rows.append({"t":t, "draw":skeleton.get_bone_pose_position(string_bone).distance_to(straight), "arrow":skeleton.get_bone_pose_scale(arrow_bone).x > 0.5,
				"hand":bone_world(model, "wrist.R").distance_to(bone_world(model, "head"))})
			t += 1.0 / 60.0
		curves[String(clip)] = rows
		var full := 0.0
		var held := 0
		var early := 0.0
		var late := 0.0
		var arrow_late := 0
		var arrow_drawn := true
		for row: Dictionary in rows:
			full = maxf(full, float(row.draw))
		for row: Dictionary in rows:
			if float(row.t) < release - 0.001 and float(row.draw) > full * 0.9:
				held += 1
				arrow_drawn = arrow_drawn and bool(row.arrow)
			if float(row.t) < 0.2:
				early = maxf(early, float(row.draw))
			if float(row.t) >= release + 0.05:
				late = maxf(late, float(row.draw))
				if bool(row.arrow):
					arrow_late += 1
		check(full > 0.45 and float(held) / 60.0 >= 0.2 and arrow_drawn, "%s: drawn %.2f m and held %.2f s before the release at %.2f s, arrow on the string" % [clip, full, float(held) / 60.0, release])
		check(early < 0.03, "%s: the string is straight in the stance before the draw (%.3f m)" % [clip, early])
		check(late < 0.02 and arrow_late == 0, "%s: from 0.05 s after the release the string is straight (%.3f m) and no arrow is on it (%d frames)" % [clip, late, arrow_late])
		var before := rows[int(round((release - 0.03) * 60.0))] as Dictionary
		var after := rows[int(round((release + 0.05) * 60.0))] as Dictionary
		check(float(before.draw) > full * 0.9 and float(after.draw) < 0.02, "%s: loosed on the event — %.2f m at −0.03 s, %.3f m at +0.05 s" % [clip, before.draw, after.draw])
	report.bow = curves
	model.queue_free()
	# In the fight (R03, five longbowmen): whenever an arrow is in flight its archer's string is straight.
	var c: Dictionary = cases.R03
	await begin_case(c)
	var army: Dictionary = c.snapshots[0].state.armies[0]
	var flights := {}
	var drawn_in_flight := 0
	var nocked_in_flight := 0
	var flight_frames := 0
	var drawn_before := {}
	var elapsed := -1000.0
	var end := float(army.battleEndsAt) - float(army.battleAt)
	while elapsed <= end:
		battle_frame(c, elapsed)
		await process_frame
		frame_no = int(round((elapsed + 1000.0) / (1000.0 / FPS)))
		snap("bow", elapsed / 1000.0)
		for unit in soldiers(String(army.id), "ENG-03"):
			var unit_skeleton := skeleton_of(unit)
			var draw := unit_skeleton.get_bone_pose_position(string_bone).distance_to(straight)
			var nocked := unit_skeleton.get_bone_pose_scale(arrow_bone).x > 0.5
			var shaft := unit.get_node_or_null("Arrow") as MeshInstance3D
			var key := "%s@%s" % [unit.name, str(shaft.get_meta("event_id", "")) if shaft != null else ""]
			if shaft != null and shaft.visible:
				flight_frames += 1
				if not flights.has(key):
					flights[key] = elapsed
				# (the frame of the release itself may still show the string leaving the fingers)
				if elapsed - float(flights[key]) >= 60.0:
					if draw > 0.03:
						drawn_in_flight += 1
					if nocked:
						nocked_in_flight += 1
			elif draw > 0.4:
				drawn_before[unit.name] = int(drawn_before.get(unit.name, 0)) + 1
		elapsed += 1000.0 / FPS
	check(flights.size() >= 8, "R03: %d arrows seen in flight (first volley and the following ones)" % flights.size())
	check(drawn_in_flight == 0 and nocked_in_flight == 0, "R03: frames with an arrow in flight and its archer's string still drawn: %d, with a second arrow on the string: %d (of %d flight frames)" % [drawn_in_flight, nocked_in_flight, flight_frames])
	check(drawn_before.size() == 5, "R03: %d of 5 archers are seen at full draw before their shots" % drawn_before.size())

# ------------------------------------------------------------------ №6 the muster before a march
const MUSTER_CASES := {"ENG-01":"R01", "ENG-02":"R02", "ENG-03":"R03", "ENG-04":"R04", "ENG-06":"R06"}

func scenario_muster() -> void:
	var runs := {}
	for unit_id in MUSTER_CASES:
		var c: Dictionary = cases[MUSTER_CASES[unit_id]]
		var state: Dictionary = (c.snapshots[0].state as Dictionary).duplicate(true)
		await stage_for("city", state)
		var army: Dictionary = state.armies[0]
		army.status = "outbound"
		army.erase("battle")
		army.id = "muster-" + unit_id
		for encounter in state.encounters:
			if encounter.id == army.target:
				encounter.status = "alive"
		var start := float(army.startsAt)
		var created := float(army.get("createdAt", start - 1400.0))
		var first: Vector3 = stage.ground_point(stage.point(army.path[0]))
		look(first + Vector3(-1, 1, -1), 16.0)
		var trace: Array = []
		var lane_at := INF
		var ms := created
		var mounted: bool = unit_id == "ENG-06"
		var feet: Array = ["FrontLHoof", "FrontRHoof", "HindLHoof", "HindRHoof"] if mounted else ["foot.L", "foot.R"]
		# (the models load in the background, a frame's budget at a time: the clock of the column starts
		# once they are in memory, so the run measures the muster and not this machine's disk)
		var warm := 0
		while soldiers(String(army.id), unit_id).size() < 5 and warm < 600:
			state.serverTime = created
			stage.present_armies(state, created)
			await process_frame
			warm += 1
		while ms <= start + 4000.0:
			state.serverTime = ms
			stage.present_armies(state, ms)
			stage.present_creatures(state, ms, 1.0 / FPS)
			await process_frame
			frame_no = int(round((ms - created) / (1000.0 / FPS)))
			snap("muster_" + unit_id, (ms - created) / 1000.0)
			var cache: Dictionary = stage.army_routes.get(army.id, {})
			if lane_at == INF and cache.has("lane"):
				lane_at = ms - created
			var row := {"t":(ms - start) / 1000.0, "units":{}}
			for unit in soldiers(String(army.id), unit_id):
				var entry := {"p":[unit.global_position.x, unit.global_position.z], "clip":String(unit.get_meta("clip", "")), "yaw":unit.rotation.y, "feet":[]}
				for bone in feet:
					var foot := bone_world(unit, bone)
					entry.feet.append([foot.x, foot.y, foot.z])
				row.units[String(unit.name)] = entry
			trace.append(row)
			ms += 1000.0 / FPS
		runs[unit_id] = trace
		# While it waits: every soldier where it was first put, feet on their marks, nobody in a neighbour.
		var first_at := {}
		var first_feet := {}
		var all_from := INF
		var wait_move := 0.0
		var wait_feet := 0.0
		var wait_turn := 0.0
		var closest := INF
		# The five in these fixtures fill a front rank of five on foot or four on horseback.
		var left := "%s_0" % unit_id
		var right := "%s_%d" % [unit_id, 3 if mounted else 4]
		var open_width := 0.0
		var widest := 0.0
		var walk_step := 0.0
		var walk_jerk := 0.0
		var slid := 0
		var stood := 0
		var before := {}
		for row: Dictionary in trace:
			var names: Array = (row.units as Dictionary).keys()
			if names.size() == 5 and all_from == INF:
				all_from = float(row.t)
			if row.units.has(left) and row.units.has(right):
				var a: Array = row.units[left].p
				var b: Array = row.units[right].p
				var width := Vector2(a[0], a[1]).distance_to(Vector2(b[0], b[1]))
				if float(row.t) < 0.0:
					open_width = width
				else:
					widest = maxf(widest, width)
			for name in names:
				var entry: Dictionary = row.units[name]
				var p := Vector2(float(entry.p[0]), float(entry.p[1]))
				if float(row.t) < 0.0:
					if not first_at.has(name):
						first_at[name] = [p, float(entry.yaw)]
						first_feet[name] = entry.feet
					wait_move = maxf(wait_move, p.distance_to(first_at[name][0]))
					wait_turn = maxf(wait_turn, absf(angle_difference(float(entry.yaw), float(first_at[name][1]))))
					for i in (entry.feet as Array).size():
						var a := Vector2(float(entry.feet[i][0]), float(entry.feet[i][2]))
						var b := Vector2(float(first_feet[name][i][0]), float(first_feet[name][i][2]))
						wait_feet = maxf(wait_feet, a.distance_to(b))
					for other in names:
						if other != name:
							closest = minf(closest, p.distance_to(Vector2(float(row.units[other].p[0]), float(row.units[other].p[1]))))
				elif before.has(name):
					var step: float = p.distance_to(before[name][0])
					walk_step = maxf(walk_step, step * FPS)
					# (the first frame sets off at the march's speed, as the server's clock has it)
					if float(row.t) > 0.05:
						walk_jerk = maxf(walk_jerk, absf(step * FPS - float(before[name][1])))
					if step * FPS > 0.8 and String(entry.clip) == "idle":
						slid += 1
					if step * FPS < 0.1 and float(row.t) > 0.5 and String(entry.clip) != "idle":
						stood += 1
				before[name] = [p, p.distance_to(before[name][0]) * FPS if before.has(name) else 0.0]
		var body: float = 0.45 * float(stage.unit_k) * (2.0 if mounted else 1.0)
		var route: Dictionary = stage.army_routes.get(army.id, {})
		var column_speed: float = float(route.distances[-1]) / maxf(0.001, (float(army.arrivesAt) - start) / 1000.0)
		check(all_from < -0.8, "%s: all five stand at the muster %.2f s before the start (lane put in place %.2f s after the column appeared)" % [unit_id, -all_from, lane_at / 1000.0])
		check(lane_at < start - created, "%s: the lane was planned while the column waited (the 1027 jump's moment)" % unit_id)
		check(wait_move < 0.02 and wait_turn < 0.02, "%s: while waiting nobody is moved (%.3f m) or turned (%.3f rad)" % [unit_id, wait_move, wait_turn])
		check(wait_feet < 0.08, "%s: while waiting the %s stay on their marks (largest travel %.3f m)" % [unit_id, "hooves" if mounted else "feet", wait_feet])
		check(closest > body * 1.6, "%s: nobody stands in a neighbour while waiting (closest %.2f m)" % [unit_id, closest])
		check(widest > 0.0 and widest <= open_width + 0.02, "%s: front rank stays within its open width (%.2f m, widest %.2f m)" % [unit_id, open_width, widest])
		check(walk_step < column_speed * 1.9 and walk_jerk < column_speed * 0.45, "%s: after the start the closing-up is walked — column %.1f m/s, fastest soldier %.2f m/s, largest speed step %.2f m/s" % [unit_id, column_speed, walk_step, walk_jerk])
		check(slid == 0 and stood == 0, "%s: frames moving in the Idle stance: %d, striding on the spot: %d" % [unit_id, slid, stood])
	report.muster = runs

# ------------------------------------------------------------------ №7 the patrol's turn-about
const PATROLS := {"velkor":Vector2(-0.35, -60.13), "kamneklyk":Vector2(102.5, 20.0), "kornelom":Vector2(70.0, -70.0)}
const FEET := {"kornelom":["Root_FL_02", "Root_L_02", "Root_BL_02", "Root_B_02", "Root_BR_02", "Root_R_02", "Root_FR_02"]}
const PAWS := ["Foot_Front_L", "Foot_Front_R", "Foot_Hind_L", "Foot_Hind_R"]
## Build 1030 QA: the bones that carry the contact (toes for the paws, the root ends for Kornelom)
const CONTACTS := {"kornelom":["Root_FL_02", "Root_L_02", "Root_BL_02", "Root_B_02", "Root_BR_02", "Root_R_02", "Root_FR_02"]}
const TOES := ["Toe_Front_L", "Toe_Front_R", "Toe_Hind_L", "Toe_Hind_R"]

func scenario_turn() -> void:
	var base: Dictionary = (cases.S14.snapshots[0].state as Dictionary).duplicate(true)
	base.world.armies = []
	var template: Dictionary = base.world.encounters[0]
	var rows: Array = []
	for species in PATROLS:
		var at: Vector2 = PATROLS[species]
		var encounter: Dictionary = template.duplicate(true)
		encounter.id = "%s-1" % species
		encounter.species = species
		encounter.level = 1
		encounter.status = "alive"
		encounter.position = {"x":at.x, "z":at.y}
		encounter.patrol = [{"x":at.x, "z":at.y}, {"x":at.x + 2.4, "z":at.y}]
		rows.append(encounter)
	base.world.encounters = rows
	await stage_for("world", base)
	var runs := {}
	for encounter: Dictionary in rows:
		var species := String(encounter.species)
		var home: Vector3 = stage.ground_point(stage.point(encounter.position))
		# The game camera keeps its height over the plain: a creature up in the hills needs a wider view.
		for zoom in [30.0, 45.0, 60.0, 80.0]:
			look(home + Vector3(1.2, 0, 0), zoom)
			stage.present_creatures(base, 1.0e9, 1.0 / FPS)
			if stage.sphere_in_view(home + Vector3.UP * 1.5, 1.0):
				break
		var step_s := CreatureVisuals.turn_step_s(species)
		var rest_ms := maxf(4000.0, step_s * 4000.0 + 600.0)
		var cycle := 2.0 * (rest_ms + 4000.0)
		var trace: Array = []
		var feet: Array = FEET.get(species, PAWS)
		var ms := 1.0e9 - fposmod(1.0e9, cycle)    # a cycle's start
		var until := ms + cycle * 1.5 + 200.0     # three turn-abouts: A, B, A
		var k := 0
		while ms <= until:
			base.serverTime = ms
			stage.present_armies(base, ms)
			stage.present_creatures(base, ms, 1.0 / FPS)
			await process_frame
			frame_no = k
			snap("turn_" + species, float(k) / FPS)
			var actor := stage.creatures.get_node_or_null(NodePath(String(encounter.id))) as Node3D
			if actor != null:
				var info: Dictionary = CombatV010.info(actor)
				var row := {"t":float(k) / FPS, "yaw":actor.rotation.y, "p":[actor.position.x, actor.position.z], "clip":String(info.get("clip", "")), "feet":[], "toes":[]}
				for bone in feet:
					var foot := bone_world(actor, bone)
					row.feet.append([foot.x, foot.y, foot.z])
				for bone in CONTACTS.get(species, TOES):
					var toe := bone_world(actor, bone)
					row.toes.append([toe.x, toe.y, toe.z])
				trace.append(row)
			ms += 1000.0 / FPS
			k += 1
		runs[species] = trace
		check(trace.size() > 100, "%s: on the world map, on screen (%d frames)" % [species, trace.size()])
		if trace.size() < 100:
			print("  (", species, ": model listed ", data.creatureModels.has(species), ", v2 ", CreatureVisuals.active(species), ", in view now ", stage.sphere_in_view(home + Vector3.UP * 1.5, 4.0),
				", camera at ", stage.camera.global_position, " zoom ", stage.camera_zoom, ", markers ", stage.creature_markers.map(func(m): return m.id), ")")
			continue
		# Yaw: only with the turn clip, at the clip's rate; the three turn-abouts are complete.
		var turned := 0.0
		var off_clip := 0.0
		var fastest := 0.0
		var turn_frames := 0
		var slide := 0.0
		var lifted := 0
		var low: Array = []
		for i in feet.size():
			var floor_y := INF
			for row: Dictionary in trace:
				floor_y = minf(floor_y, float(row.feet[i][1]))
			low.append(floor_y)
		var scale: float = (stage.creatures.get_node(NodePath(String(encounter.id))) as Node3D).scale.x
		for i in range(1, trace.size()):
			var a: Dictionary = trace[i - 1]
			var b: Dictionary = trace[i]
			var d := absf(angle_difference(float(a.yaw), float(b.yaw)))
			var standing := Vector2(float(b.p[0]) - float(a.p[0]), float(b.p[1]) - float(a.p[1])).length() * FPS < 0.05
			if String(b.clip) == "turn_left":
				turned += d
				turn_frames += 1
				fastest = maxf(fastest, d * FPS)
				# A foot on the ground (within 2 cm × scale of its lowest) does not travel.
				for f in feet.size():
					if float(a.feet[f][1]) < float(low[f]) + 0.02 * scale and float(b.feet[f][1]) < float(low[f]) + 0.02 * scale:
						slide += Vector2(float(b.feet[f][0]) - float(a.feet[f][0]), float(b.feet[f][2]) - float(a.feet[f][2])).length()
					else:
						lifted += 1
			elif standing:
				off_clip += d
		# (the clip's own yaw curve: its steepest frame)
		var rate := 0.0
		var samples := int(round(step_s * 30.0))
		for i in samples:
			rate = maxf(rate, (CreatureVisuals.turn_yaw(species, "turn_left", float(i + 1) / 30.0) - CreatureVisuals.turn_yaw(species, "turn_left", float(i) / 30.0)) * 30.0)
		check(absf(turned - 3.0 * PI) < 0.12, "%s: three turn-abouts, %.1f° turned with the turn clip (%.1f s of it)" % [species, rad_to_deg(turned), float(turn_frames) / FPS])
		check(off_clip < 0.05, "%s: yaw turned while standing without the turn clip: %.2f°" % [species, rad_to_deg(off_clip)])
		check(fastest <= rate * 1.08, "%s: fastest turn %.0f°/s (the clip's own: %.0f°/s; 1027: over 1100°/s)" % [species, rad_to_deg(fastest), rad_to_deg(rate)])
		# 1027 for comparison: a foot 1.2 m off the centre swept π × 1.2 ≈ 3.8 m per turn-about on the ground.
		var per_turn := slide / float(feet.size()) / 3.0
		check(per_turn < 0.45 and lifted > 0, "%s: a standing foot travels %.2f m per turn-about on average (feet lifted in %d foot-frames)" % [species, per_turn, lifted])
		# Build 1030 QA: the measure above calls a foot standing when its bone is near the lowest height it
		# reaches over the whole trace, the walk over the hills included — Dragor's feet were never counted
		# (0 of 2016 foot-frames), Velkor's once. Here a support (its contact bone: toe, root end) stands while
		# it is within 1 cm × scale of its own planted height above the LOCAL ground under it (a paw settling
		# the last centimetres of its landing is not standing yet); each support's coverage is counted and
		# an empty one fails («опора не измерена»); a standing support travels in the world at most
		# 3 cm × scale over one stance.
		var rel: Array = []
		for row: Dictionary in trace:
			var hs: Array = []
			for f in CONTACTS.get(species, TOES).size():
				var under: Vector3 = stage.ground_point(Vector3(float(row.toes[f][0]), 0.0, float(row.toes[f][2])))
				hs.append(float(row.toes[f][1]) - under.y)
			rel.append(hs)
		var contacts: Array = CONTACTS.get(species, TOES)
		for f in contacts.size():
			var planted := INF
			for i in trace.size():
				if String(trace[i].clip) == "turn_left":
					planted = minf(planted, float(rel[i][f]))
			var covered := 0
			var worst := 0.0
			var run_start := -1
			for i in trace.size():
				if String(trace[i].clip) == "turn_left" and float(rel[i][f]) < planted + 0.01 * scale:
					covered += 1
					if run_start < 0:
						run_start = i
					var a0: Array = trace[run_start].toes[f]
					var b0: Array = trace[i].toes[f]
					worst = maxf(worst, Vector2(float(b0[0]) - float(a0[0]), float(b0[2]) - float(a0[2])).length())
				else:
					run_start = -1
			check(covered > 0, "%s %s: support measured in %d turn frames%s" % [species, contacts[f], covered, "" if covered > 0 else " — опора не измерена"])
			if covered > 0:
				check(worst <= 0.03 * scale + 0.005, "%s %s: a standing support travels %.3f m in the world over one stance (limit %.3f; %d frames measured)" % [species, contacts[f], worst, 0.03 * scale + 0.005, covered])
		# The walk starts on the new heading.
		var walking := 0
		var skewed := 0
		for i in range(1, trace.size()):
			var a: Dictionary = trace[i - 1]
			var b: Dictionary = trace[i]
			var move := Vector2(float(b.p[0]) - float(a.p[0]), float(b.p[1]) - float(a.p[1]))
			if move.length() * FPS > 0.2:
				walking += 1
				var along := atan2(move.x, move.y)
				if absf(angle_difference(along, float(b.yaw) - float(stage.CREATURE_YAW))) > 0.2 or String(b.clip) != "walk":
					skewed += 1
		check(walking > 200 and skewed <= walking / 20, "%s: walks facing the way it goes (%d of %d walking frames off heading or off the walk clip)" % [species, skewed, walking])
	report.turn = runs

# ------------------------------------------------------------------ №10 №11 the warriors' models
## Bind-pose world position of every bone of the mesh's skin, by bone name.
func bind_points(mesh: MeshInstance3D, skeleton: Skeleton3D) -> Dictionary:
	var out := {}
	var skin := mesh.skin
	for i in skin.get_bind_count():
		var bone := skin.get_bind_bone(i)
		var name := skeleton.get_bone_name(bone) if bone >= 0 else String(skin.get_bind_name(i))
		out[name] = skin.get_bind_pose(i).affine_inverse()
	return out

func scenario_models() -> void:
	# №10: the spearman's lower legs carry no thigh weight below the knee blend and no toe weight above the ankle.
	for lod in ["lod1", "lod2"]:
		var model: Node3D = load("res://assets/army/troops06/ENG-01-%s.gltf" % lod).instantiate()
		root.add_child(model)
		var skeleton := skeleton_of(model)
		var body: MeshInstance3D = null
		for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			if body == null or mesh.mesh.surface_get_array_len(0) > body.mesh.surface_get_array_len(0):
				body = mesh
		var binds := bind_points(body, skeleton)
		var arrays := body.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var per := bones.size() / vertices.size()
		for side in ["L", "R"]:
			var knee: Vector3 = (binds["lowerleg01." + side] as Transform3D).origin
			var ankle: Vector3 = (binds["foot." + side] as Transform3D).origin
			var axis := (ankle - knee).normalized()
			var length := knee.distance_to(ankle)
			var thigh := [skeleton.find_bone("upperleg01." + side), skeleton.find_bone("upperleg02." + side)]
			var toe := skeleton.find_bone("toe1-1." + side)
			var shin := [skeleton.find_bone("lowerleg01." + side), skeleton.find_bone("lowerleg02." + side), skeleton.find_bone("foot." + side)]
			var thigh_low := 0.0
			var toe_high := 0.0
			var counted := 0
			for v in vertices.size():
				var rel := vertices[v] - knee
				var t := rel.dot(axis) / length
				if t < 0.45 or t > 0.85 or (rel - axis * rel.dot(axis)).length() > 0.14:
					continue
				counted += 1
				for c in per:
					var w := weights[v * per + c]
					if bones[v * per + c] in thigh:
						thigh_low += w
					if bones[v * per + c] == toe:
						toe_high += w
			check(counted > 100 and thigh_low < 0.01 and toe_high < 0.01, "ENG-01 %s %s shin: %d vertices of the lower shin carry %.2f thigh weight and %.2f toe weight (1027 right shin: 130 and 60)" % [lod, side, counted, thigh_low, toe_high])
		model.queue_free()
	# №11: the crossbowman's off hand on its grip.
	for lod in ["lod1", "lod2"]:
		var model: Node3D = load("res://assets/army/troops06/ENG-04-%s.gltf" % lod).instantiate()
		root.add_child(model)
		var skeleton := skeleton_of(model)
		var player: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
		var body: MeshInstance3D = null
		for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
			if mesh.skin != null and (body == null or mesh.mesh.surface_get_array_len(0) > body.mesh.surface_get_array_len(0)):
				body = mesh
		var binds := bind_points(body, skeleton)
		var grip: Transform3D = (binds["wrist.R"] as Transform3D).affine_inverse() * (binds["wrist.L"] as Transform3D)
		var left := skeleton.find_bone("wrist.L")
		var right := skeleton.find_bone("wrist.R")
		var off := func(clip: String, t: float) -> float:
			player.play(clip)
			player.seek(t, true)
			skeleton.force_update_all_bone_transforms()
			return skeleton.get_bone_global_pose(left).origin.distance_to((skeleton.get_bone_global_pose(right) * grip).origin)
		var idle_worst := 0.0
		var t := 0.0
		while t <= player.get_animation("Idle").length:
			idle_worst = maxf(idle_worst, off.call("Idle", t))
			t += 1.0 / 30.0
		check(idle_worst < 0.01, "ENG-04 %s Idle: the left wrist is on its grip of the stock for the whole stance (farthest %.1f cm; 1027: 27 cm)" % [lod, idle_worst * 100.0])
		for clip in ["Attack", "Crossbow_Reload", "Hit"]:
			var length := player.get_animation(clip).length
			var first: float = off.call(clip, 0.0)
			var last: float = off.call(clip, length)
			check(first < 0.01 and last < 0.01, "ENG-04 %s %s: starts and ends in the two-handed stance (%.1f / %.1f cm off the grip)" % [lod, clip, first * 100.0, last * 100.0])
		var aim: float = off.call("Attack", 0.5)
		check(aim < 0.01, "ENG-04 %s Attack: the aim keeps the hand on the stock (%.1f cm)" % [lod, aim * 100.0])
		model.queue_free()
