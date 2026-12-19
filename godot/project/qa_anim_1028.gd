extends SceneTree
## Build 1028: the forest animation defects of the 1027 animation QA (№1, №2, №3, №8, №9, №13), replayed
## in the real game scene (main.tscn, forest layer) from the CONTRACT fixtures with the adventure clock
## stepped by hand, frame by frame, and measured: which clip the actor shows and at which clip time on
## the server's event, where its model stands, how far it moves per frame, whether its feet work.
##
## Run (checks; --fixed-fps makes the frame delta equal to the clock step):
##   godot --headless --path godot/project --fixed-fps 30 -s qa_anim_1028.gd -- [--only=boss,tenerys,exit,route]
##     [--report=/abs/report.json]
## Run (frames for the eye, under Xvfb):
##   xvfb-run -a -s "-screen 0 1366x630x24" godot --path godot/project --rendering-driver vulkan \
##     --fixed-fps 30 -s qa_anim_1028.gd -- --only=tenerys --shots=/abs/dir [--every=3]
##
## №1 boss: on the server's lane_charge / tail_sweep hits that follow a phase change the boss shows that
##    attack's clip in its active window (charge: the body is out along the lane); stagger and phase_roar
##    still play, outside every committed wind-up … settled recovery.
## №2 guardian: the pounce plays from wind-up to landing, its contact frame on the server's hit, paws off
##    the ground before it; claw strikes hit on their contact frame; hit reactions and the death play.
## №3 squad after the fight: with the result 0.65 s late nobody moves; a defeat is walked to the guard
##    line (speed-matched jog), at once or 0.65 s late.
## №8/№9/№13 the walk guardian → cage: mare and captain apart, nobody jogs on the spot, one stop at the door.
## №12 story intro (replayed as «Watch the intro» does): the pack wolf is first seen outside the frame, runs
##    into the shot from its border and stands at its mark before its line; no actor appears inside the frame.

const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const FPS := 30.0

class StubHost extends Node:
	var main: Node
	var busy := false
	var replies: Array = []
	var requests: Array = []
	func request(path: String, payload: Variant = null, key := "") -> Dictionary:
		requests.append({"path":path, "body":payload, "key":key})
		if replies.is_empty():
			return {"error":"offline"}
		return replies.pop_front()
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass

var game: Node
var forest: Node
var stub: StubHost
var checks := 0
var failures: Array[String] = []
var report := {}
var shots := ""
var every := 3
var only := ""
var frame_no := 0
var shot_prefix := ""

func _initialize() -> void:
	call_deferred("run")

func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		print("  FAIL ", detail)
	else:
		print("  ok   ", detail)

func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))

func look(target: Vector3, zoom: float) -> void:
	game.stage.target = target
	game.stage.zoom = zoom
	game.stage.update_camera(0, true)

func fresh(state: Dictionary, clock_ms: float) -> void:
	game.showing_cached_state = true
	forest.actors.on_stage_changed()
	forest.actors.first_state = true
	forest.client.adv = {}
	forest.client.primed = false
	forest.client.manual_clock_ms = clock_ms
	game.accept(state)
	quiet()
	await process_frame

func quiet() -> void:
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()

## Frames until every listed rig is loaded and shown (the clock stands still).
func ready_rigs(ids: Array) -> bool:
	for attempt in 2400:
		var all := true
		for id in ids:
			var actor: Node3D = forest.actors.rigs.get(id)
			if actor == null or not is_instance_valid(actor) or not actor.is_ready() or not actor.visible:
				all = false
		if all:
			return true
		await process_frame
	return false

func bone_world(actor: Node3D, bone: String) -> Vector3:
	var skeletons: Array = actor.find_children("*", "Skeleton3D", true, false)
	for skeleton: Skeleton3D in skeletons:
		var index := skeleton.find_bone(bone)
		if index >= 0:
			return skeleton.global_transform * skeleton.get_bone_global_pose(index).origin
	return Vector3.INF

func clip_of(actor: Node3D) -> String:
	if actor.player == null:
		return ""
	var name := String(actor.player.current_animation if actor.player.is_playing() else actor.player.assigned_animation)
	return name.get_slice("/", name.get_slice_count("/") - 1)

func clip_time(actor: Node3D) -> float:
	return float(actor.player.current_animation_position) if actor.player != null and not String(actor.player.assigned_animation).is_empty() else -1.0

func snap(tag: String, t: float) -> void:
	if shots.is_empty() or frame_no % every != 0:
		return
	var image := root.get_texture().get_image()
	image.save_png(shots.path_join("%s_%06.3f.png" % [tag, t]))

## Steps the adventure clock from `from_s` to `to_s` (battle / move seconds after `origin_ms`); after each
## frame `sampler.call(t)` sees the scene as processed at t.
func play(origin_ms: float, from_s: float, to_s: float, sampler: Callable, tag := "") -> void:
	var count := int(round((to_s - from_s) * FPS))
	forest.client.manual_clock_ms = origin_ms + from_s * 1000.0
	for i in count + 1:
		await process_frame
		var t := from_s + float(i) / FPS
		frame_no = i
		sampler.call(t)
		if not tag.is_empty():
			snap(tag, t)
		forest.client.manual_clock_ms = origin_ms + (from_s + float(i + 1) / FPS) * 1000.0

func row_at(trace: Array, t: float) -> Dictionary:
	var best := {}
	for row: Dictionary in trace:
		if best.is_empty() or absf(float(row.t) - t) < absf(float(best.t) - t):
			best = row
	return best

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--shots="):
			shots = argument.trim_prefix("--shots=")
			DirAccess.make_dir_recursive_absolute(shots)
		if argument.begins_with("--every="):
			every = maxi(1, int(argument.trim_prefix("--every=")))
		if argument.begins_with("--only="):
			only = argument.trim_prefix("--only=")
	var report_path := ""
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--report="):
			report_path = argument.trim_prefix("--report=")
	root.size = Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage):
		await process_frame
	for i in 30:
		await process_frame
	forest = await game.ensure_forest_game()
	await forest.ensure_world()
	stub = StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	for scenario in ["boss", "tenerys", "exit", "route", "trail", "wolf"]:
		if only.is_empty() or scenario in only.split(","):
			print("QA_ANIM_1028 scenario ", scenario)
			await call("scenario_" + scenario)
	print("QA_ANIM_1028 checks=", checks, " failures=", failures.size())
	for failure in failures:
		print("  FAIL ", failure)
	if not report_path.is_empty():
		report.checks = checks
		report.failures = failures
		FileAccess.open(report_path, FileAccess.WRITE).store_string(JSON.stringify(report, "  "))
	# Finish the last scene and its audio before leaving the tree. The
	# synthetic host must remain available until the game has retired.
	await preload("res://qa_scene_shutdown.gd").release(self, game)
	stub.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

# ------------------------------------------------------------------ №1 boss
## {attack, commit, active_to}: the wind-up that must read (the last 0.75 s of the telegraph) and the active
## window of a scheduled attack, from the authored timing (campaign.json boss.attacks).
func attack_window(entry: Dictionary) -> Dictionary:
	var attack := String(entry.attack)
	var spec: Dictionary = forest.actors.telegraphs.timing(attack)
	var telegraph := float(spec.get("telegraphSeconds", 2.4))
	var active := float(spec.get("activeSeconds", 0.45))
	if attack == "stomp_waves":
		active = float(spec.get("waveStartIntervalSeconds", 0.9)) * (int(spec.get("waveCount", 2)) - 1) + float(spec.get("waveActiveSeconds", 0.4))
	return {"attack":attack, "commit":float(entry.start) + telegraph - 0.75, "active_to":float(entry.start) + telegraph + active}

func scenario_boss() -> void:
	var state := fixture("boss_battle_35")
	var fight: Dictionary = state.adventure.battle
	var started := float(fight.startedAt)
	await fresh(state, started)
	look(forest.actors.boss_fight_frame(), 32.0)
	check(await ready_rigs(["boss"]), "boss rig loaded and on screen")
	var boss: Node3D = forest.actors.rigs.boss
	var trace: Array = []
	var home := Vector3.INF
	var sampler := func(t: float) -> void:
		var pelvis := bone_world(boss, "pelvis")
		var tail := bone_world(boss, "tail_10")
		var yaw: float = boss.rotation.y
		var forward := Vector3(sin(yaw), 0, cos(yaw))
		var right := Vector3(forward.z, 0, -forward.x)
		trace.append({"t":t, "clip":clip_of(boss), "at":clip_time(boss), "forward":(pelvis - boss.global_position).dot(forward),
			"tail_side":(tail - boss.global_position).dot(right), "tail_back":-(tail - boss.global_position).dot(forward)})
	await play(started, 0.0, 26.2, sampler, "boss")
	var rest_forward := float(row_at(trace, 0.1).forward)
	report.boss = trace
	# The server's damaging hits.
	var hits := {}
	for event in fight.timeline:
		if String(event.get("actor", "")) == "boss" and String(event.get("type", "")) == "hit":
			hits[float(event.t)] = String(event.attack)
	for at in hits:
		var row := row_at(trace, float(at))
		var attack: String = hits[at]
		var start := -1.0
		for entry in forest.actors.telegraphs.schedule:
			if String(entry.attack) == attack and float(entry.start) <= float(at) and float(at) - float(entry.start) < 8.0:
				start = float(entry.start)
		check(String(row.clip) == "lf_boss_" + attack and absf(float(row.at) - (float(at) - start)) < 0.08,
			"server hit %.2f s (%s): the boss shows %s at clip time %.2f (schedule local %.2f)" % [at, attack, row.clip, row.at, float(at) - start])
	var charge := row_at(trace, 7.6)
	check(float(charge.forward) - rest_forward > 1.5, "lane_charge hit 7.60 s: the body is %.2f m out along the lane" % (float(charge.forward) - rest_forward))
	# Every committed wind-up … active window shows its attack, frame by frame.
	var stolen := 0
	var windows: Array = []
	for entry in forest.actors.telegraphs.schedule:
		windows.append(attack_window(entry))
	for row: Dictionary in trace:
		for w: Dictionary in windows:
			if float(row.t) >= float(w.commit) + 0.3 and float(row.t) <= float(w.active_to) and String(row.clip) != "lf_boss_" + String(w.attack) and float(row.t) < 26.3:
				stolen += 1
	check(stolen == 0, "frames of a committed wind-up or active window that show another clip: %d" % stolen)
	# The phase reaction still plays: a stagger and a roar after each phase change.
	for phase_at in [5.3, 15.8]:
		var stagger := 0
		var roar := 0
		var roar_overlap := 0
		for row: Dictionary in trace:
			if float(row.t) < phase_at or float(row.t) > phase_at + 10.0:
				continue
			if String(row.clip) == "lf_boss_stagger":
				stagger += 1
			if String(row.clip) == "lf_boss_phase_roar":
				roar += 1
				for w: Dictionary in windows:
					if float(row.t) >= float(w.commit) + 0.3 and float(row.t) <= float(w.active_to):
						roar_overlap += 1
		check(float(stagger) / FPS >= 0.5, "phase change %.1f s: stagger shown %.2f s" % [phase_at, float(stagger) / FPS])
		check(float(roar) / FPS >= 1.6 and roar_overlap == 0, "phase change %.1f s: phase roar shown %.2f s, %d frames inside an attack" % [phase_at, float(roar) / FPS, roar_overlap])
	# The tail: its sweep on the hit that follows the phase change equals the ordinary one.
	# (the tail tip covers ~0.5 m per frame in the sweep: the sweeps are compared by their extent)
	var extents: Array = []
	for active_from in [17.4, 22.85]:
		var low := INF
		var high := -INF
		for row: Dictionary in trace:
			if float(row.t) >= active_from - 0.2 and float(row.t) <= active_from + 0.85:
				low = minf(low, float(row.tail_side))
				high = maxf(high, float(row.tail_side))
		extents.append(high - low)
	check(float(extents[0]) > 3.0 and absf(float(extents[0]) - float(extents[1])) < 0.6,
		"tail sweep after the phase change spans %.2f m sideways, the ordinary one %.2f m" % [extents[0], extents[1]])

# ------------------------------------------------------------------ №2 guardian
func scenario_tenerys() -> void:
	var state := fixture("site01_battle_active")
	var fight: Dictionary = state.adventure.battle
	var started := float(fight.startedAt)
	await fresh(state, started - 500.0)
	look(forest.actors.battle_focus(fight), 22.0)
	check(await ready_rigs(["guardian_lf_site_01", "squad_0", "squad_1", "squad_2"]), "guardian and squad rigs loaded and on screen")
	var beast: Node3D = forest.actors.rigs["guardian_lf_site_01"]
	var home: Vector3 = forest.site_anchor("lf_site_01").guardian
	var toward: Vector3 = (forest.actors.battle_focus(fight) - home).normalized()
	var trace: Array = []
	var sampler := func(t: float) -> void:
		var paw_l := bone_world(beast, "Foot_Front_L")
		var paw_r := bone_world(beast, "Foot_Front_R")
		var ground: float = forest.ground(beast.global_position.x, beast.global_position.z).y
		var head := bone_world(beast, "Head") - bone_world(beast, "Pelvis")
		trace.append({"t":t, "clip":clip_of(beast).get_slice("__", 1), "at":clip_time(beast), "forward":(beast.global_position - home).dot(toward),
			"paws":minf(paw_l.y, paw_r.y) - ground, "x":beast.global_position.x, "z":beast.global_position.z,
			"facing":rad_to_deg(Vector3(head.x, 0, head.z).normalized().angle_to(toward)),
			"muzzle":(bone_world(beast, "Head") - forest.actors.motion.get("squad_0", {}).get("position", home)).dot(toward)})
	await play(started, -0.3, 7.6, sampler, "tenerys")
	report.tenerys = trace
	var standing := float(row_at(trace, -0.1).paws)
	# Pounce: wind-up at hit − 1.067 s, one clip to its end.
	var contact := 3.2
	var begins := contact - 1.0667
	var cut := 0
	var airborne := 0.0
	for row: Dictionary in trace:
		if float(row.t) > begins + 0.07 and float(row.t) < begins + 1.6 - 0.04:
			if String(row.clip) != "attack_pounce":
				cut += 1
			airborne = maxf(airborne, float(row.paws) - standing)
	check(cut == 0, "pounce: frames between wind-up %.2f s and landing %.2f s that show another clip: %d" % [begins, begins + 1.6, cut])
	var at_contact := row_at(trace, contact)
	check(String(at_contact.clip) == "attack_pounce" and absf(float(at_contact.at) - 1.0667) < 0.06, "pounce: on the server hit 3.20 s the clip is %s at %.3f s (contact 1.067 s)" % [at_contact.clip, at_contact.at])
	check(airborne > 0.25, "pounce: the front paws leave the ground by %.2f m before the hit" % airborne)
	check(float(at_contact.forward) > 0.8, "pounce: the creature is %.2f m towards the squad on the hit" % float(at_contact.forward))
	# It faces the squad it fights (until 1027: flank first, head 90° away), and its muzzle stays out of the line at rest.
	var skew := 0.0
	for row: Dictionary in trace:
		if float(row.t) < 5.2:
			skew = maxf(skew, float(row.facing))
	check(skew < 25.0, "the creature's head points at the squad through the fight (largest angle off %.0f°)" % skew)
	var resting := row_at(trace, -0.1)
	check(float(resting.muzzle) < -2.4, "before the fight its head is %.2f m short of the captain's guard line" % -float(resting.muzzle))
	var before_next := row_at(trace, 4.5)
	check(absf(float(before_next.forward)) < 0.3, "pounce: back on its spot before the next strike (%.2f m off at 4.50 s)" % float(before_next.forward))
	# Claw strikes on their contact frame (0.433 s).
	for hit_at in [1.4, 5.0]:
		var row := row_at(trace, hit_at)
		check(String(row.clip) == "attack_claw" and absf(float(row.at) - 0.4333) < 0.06, "claw: on the server hit %.2f s the clip is %s at %.3f s (contact 0.433 s)" % [hit_at, row.clip, row.at])
	# Hit reactions and the death.
	for struck_at in [0.8, 3.8]:
		var row := row_at(trace, struck_at + 0.15)
		check(String(row.clip) == "hit", "struck %.2f s: the reaction shows (%s)" % [struck_at, row.clip])
	var dying := row_at(trace, 5.3 + 1.0)
	var dead := row_at(trace, 7.5)
	check(String(dying.clip) == "death" and absf(float(dying.at) - 1.0) < 0.1 and String(dead.clip) == "death", "death: plays from the server event (%s at %.2f s after 1.0 s)" % [dying.clip, dying.at])
	# No teleport of the creature: at most its strike speed per frame.
	var worst := 0.0
	for i in range(1, trace.size()):
		worst = maxf(worst, Vector2(float(trace[i].x) - float(trace[i - 1].x), float(trace[i].z) - float(trace[i - 1].z)).length() * FPS)
	check(worst < 9.0, "creature speed never above a leap's (max %.2f m/s)" % worst)

# ------------------------------------------------------------------ №3 squad after the fight
func squad_sampler(trace: Array) -> Callable:
	return func(t: float) -> void:
		var row := {"t":t}
		for index in 3:
			var actor: Node3D = forest.actors.rigs.get("squad_%d" % index)
			if actor == null:
				continue
			row["p%d" % index] = [actor.global_position.x, actor.global_position.z]
			row["clip%d" % index] = clip_of(actor)
			row["rate%d" % index] = float(actor.player.speed_scale) if actor.player != null else 0.0
			row["yaw%d" % index] = actor.rotation.y
		var horse: Node3D = forest.actors.rigs.get("horse")
		if horse != null:
			row.horse = [horse.global_position.x, horse.global_position.z]
			row.horse_clip = clip_of(horse)
			row.horse_rate = float(horse.player.speed_scale) if horse.player != null else 0.0
		trace.append(row)

const MOVING_CLIPS := ["lf_soldier_walk", "lf_soldier_jog"]

## {travel m, top m/s, sliding s (moving > 0.6 m/s without a walk / jog clip), treadmill s (walk / jog
## clip while standing still), jerk (largest speed step between frames, m/s), stops (times he comes to
## rest after being under way)} of one soldier.
func motion_stats(trace: Array, index: int, from_t := -INF, to_t := INF) -> Dictionary:
	var travel := 0.0
	var top := 0.0
	var sliding := 0
	var treadmill := 0
	var jerk := 0.0
	var before := -1.0
	var stops := 0
	var going := false
	for i in range(1, trace.size()):
		var a: Dictionary = trace[i - 1]
		var b: Dictionary = trace[i]
		if float(b.t) < from_t or float(b.t) > to_t or not a.has("p%d" % index) or not b.has("p%d" % index):
			continue
		var step := Vector2(float(b["p%d" % index][0]) - float(a["p%d" % index][0]), float(b["p%d" % index][1]) - float(a["p%d" % index][1])).length()
		var speed := step * FPS
		travel += step
		top = maxf(top, speed)
		var walking: bool = String(b["clip%d" % index]) in MOVING_CLIPS
		if speed > 0.6 and not walking:
			sliding += 1
		if speed < 0.12 and walking:
			treadmill += 1
		if before >= 0.0:
			jerk = maxf(jerk, absf(speed - before))
		before = speed
		# A stop: he was under way (> 0.6 m/s) and comes to rest (< 0.1 m/s).
		if speed > 0.6:
			going = true
		elif speed < 0.1 and going:
			going = false
			stops += 1
	return {"travel":travel, "top":top, "sliding":float(sliding) / FPS, "treadmill":float(treadmill) / FPS, "jerk":jerk, "stops":stops}

func scenario_exit() -> void:
	var active := fixture("site01_battle_active")
	var fight: Dictionary = active.adventure.battle
	var started := float(fight.startedAt)
	var ends := (float(fight.endsAt) - started) / 1000.0
	var runs := {}
	for outcome in ["victory", "retreat", "retreat_freed"]:
		for delay in [0.0, 0.65]:
			var name := "%s_%s" % [outcome, "late" if delay > 0.0 else "at_once"]
			await fresh(active.duplicate(true), started + (ends - 2.0) * 1000.0)
			look(forest.actors.battle_focus(fight), 22.0)
			check(await ready_rigs(["squad_0", "squad_1", "squad_2"]), name + ": squad rigs loaded and on screen")
			var trace: Array = []
			var sampler := squad_sampler(trace)
			await play(started, ends - 2.0, ends + delay - 1.0 / FPS, sampler, "exit_" + name)
			var result := fixture("site01_battle_victory")
			if outcome != "victory":
				# A lost fight: the result with the squad still bound to it, or already free at the node.
				result = active.duplicate(true)
				if outcome == "retreat_freed":
					result.adventure.squad.busy = null
				result.adventure.battle.outcome = "retreat"
				result.adventure.battle.active = false
				result.adventure.battle.timeline = (result.adventure.battle.timeline as Array).filter(func(e): return String(e.get("type", "")) != "death" and float(e.get("t", 0.0)) < 5.2)
				result.adventure.revision = int(result.adventure.revision) + 1
			result.adventure.serverTime = started + (ends + delay) * 1000.0
			game.accept(result)
			quiet()
			await play(started, ends + delay, ends + delay + 4.0, sampler, "exit_" + name)
			runs[name] = trace
			for index in 3:
				var waiting := motion_stats(trace, index, ends + 1.5 / FPS, ends + delay)
				var after := motion_stats(trace, index, ends + delay, ends + delay + 4.0)
				if delay > 0.0:
					check(float(waiting.travel) < 0.25 and float(waiting.top) < 1.0, "%s soldier %d: holds his ground while the result is on its way (%.2f m, top %.2f m/s)" % [name, index, waiting.travel, waiting.top])
				if outcome == "victory":
					check(float(after.travel) < 0.25, "%s soldier %d: stays by the fallen creature (%.2f m)" % [name, index, after.travel])
				else:
					check(float(after.travel) > 2.0 and float(after.top) < 3.4 and float(after.sliding) < 0.12 and float(after.jerk) < 1.6 and int(after.stops) == 1,
						"%s soldier %d: walks %.2f m to the guard line (top %.2f m/s, %.2f s sliding, speed step %.2f m/s)" % [name, index, after.travel, after.top, after.sliding, after.jerk])
	report.exit = runs

# ------------------------------------------------------------------ №8 №9 №13 guardian → cage
func scenario_route() -> void:
	var from_state := fixture("site01_battle_victory")
	var arrived := fixture("site01_battle_victory")
	var anchor: Dictionary = forest.site_anchor("lf_site_01")
	var t0 := float(from_state.adventure.serverTime) + 20000.0
	var seconds := 2.084
	var runs := {}
	for mode in ["at_once", "late", "pressed"]:
		var delay := 0.35 if mode == "late" else 0.0
		var name: String = mode
		var standing := from_state.duplicate(true)
		standing.adventure.battle = null
		standing.adventure.serverTime = t0 - 3000.0
		await fresh(standing, t0 - 3000.0)
		look(anchor.get("cage", anchor.center), 22.0)
		check(await ready_rigs(["squad_0", "squad_1", "squad_2", "horse", "cage_lf_site_01"]), name + ": squad, mare and cage loaded and on screen")
		var trace: Array = []
		var sampler := squad_sampler(trace)
		await play(t0, -2.0, -1.0 / FPS, sampler)
		var guardian_at: Dictionary = standing.adventure.squad.position
		var targets: Dictionary = {}
		for poi in standing.adventure.pois:
			if String(poi.id) == "lf_site_01":
				targets = poi.targets
		var cage_at: Dictionary = targets.cage
		var move := {"path":[{"x":guardian_at.x, "y":guardian_at.y, "z":guardian_at.z}, {"x":cage_at.x, "y":cage_at.y, "z":cage_at.z}],
			"departAt":t0, "arriveAt":t0 + seconds * 1000.0, "targetId":"lf_site_01:cage", "speed":2.4, "kind":"walk", "length":5.0}
		var arrive_s := seconds
		var moving := standing.duplicate(true)
		moving.adventure.revision = int(moving.adventure.revision) + 1
		moving.adventure.serverTime = t0
		moving.adventure.squad.move = move
		moving.adventure.horse.move = move.duplicate(true)
		if mode == "pressed":
			# The player's press: the optimistic start, the server's walk 0.25 s later (departing then).
			forest.actors.predict("move", {"targetId":"lf_site_01:cage"})
			await play(t0, 0.0, 0.25 - 1.0 / FPS, sampler, "route_" + name)
			move.departAt = t0 + 250.0
			move.arriveAt = t0 + 250.0 + seconds * 1000.0
			moving.adventure.squad.move = move
			moving.adventure.horse.move = move.duplicate(true)
			moving.adventure.serverTime = t0 + 250.0
			game.accept(moving)
			quiet()
			forest.actors.settle_prediction(true)
			arrive_s = 0.25 + seconds
			await play(t0, 0.25, arrive_s + delay - 1.0 / FPS, sampler, "route_" + name)
		else:
			game.accept(moving)
			quiet()
			await play(t0, 0.0, arrive_s + delay - 1.0 / FPS, sampler, "route_" + name)
		var there := standing.duplicate(true)
		there.adventure.revision = int(moving.adventure.revision) + 1
		there.adventure.serverTime = t0 + (arrive_s + delay) * 1000.0
		there.adventure.squad.node = "lf_site_01:cage"
		there.adventure.squad.position = cage_at
		there.adventure.squad.move = null
		there.adventure.horse.node = "lf_site_01:cage"
		there.adventure.horse.position = cage_at
		there.adventure.horse.move = null
		game.accept(there)
		quiet()
		await play(t0, arrive_s + delay, arrive_s + delay + 3.5, sampler, "route_" + name)
		runs[name] = trace
		# №8: mare and captain keep apart from the first step to the stop.
		var closest := INF
		var closest_at := 0.0
		for row: Dictionary in trace:
			if float(row.t) < 0.0 or not row.has("horse"):
				continue
			var gap := Vector2(float(row.horse[0]) - float(row.p0[0]), float(row.horse[1]) - float(row.p0[1])).length()
			if gap < closest:
				closest = gap
				closest_at = float(row.t)
		check(closest > 1.2, "%s №8: mare and captain never closer than %.2f m (at %.2f s)" % [name, closest, closest_at])
		for index in 3:
			# №9: nobody works his legs on the spot, nobody slides.
			var walk := motion_stats(trace, index, 0.0, arrive_s + delay + 3.5)
			check(float(walk.treadmill) < 0.12 and float(walk.sliding) < 0.15, "%s №9 soldier %d: %.2f s of a walk cycle on the spot, %.2f s of sliding" % [name, index, walk.treadmill, walk.sliding])
			# №13: one stop — he comes to rest once, at his own spot by the door.
			check(int(walk.stops) == 1 and float(walk.top) < 3.9, "%s №13 soldier %d: %d stop(s) on the way of %.2f m (top %.2f m/s)" % [name, index, walk.stops, walk.travel, walk.top])
			check(float(walk.jerk) < 1.6, "%s soldier %d: largest speed step between frames %.2f m/s" % [name, index, walk.jerk])
	report.route = runs

# ------------------------------------------------------------------ №8 №9 on a long trail
## The same walkers on the trail from the forest's edge to the first glade (the drawn, meandering trail).
func scenario_trail() -> void:
	var base := fixture("site01_arrived")
	var t0 := float(base.adventure.serverTime) + 60000.0
	var origin: Vector3 = forest.target_position("lf_horse_origin")
	var glade: Vector3 = forest.target_position("lf_site_01")
	var standing := base.duplicate(true)
	standing.adventure.serverTime = t0 - 3000.0
	standing.adventure.squad.node = "lf_horse_origin"
	standing.adventure.squad.position = {"x":origin.x, "y":origin.y, "z":origin.z}
	standing.adventure.horse.node = "lf_horse_origin"
	standing.adventure.horse.position = {"x":origin.x, "y":origin.y, "z":origin.z}
	await fresh(standing, t0 - 3000.0)
	look(origin, 30.0)
	check(await ready_rigs(["squad_0", "squad_1", "squad_2", "horse"]), "trail: squad and mare loaded and on screen")
	var trace: Array = []
	var inner := squad_sampler(trace)
	var sampler := func(t: float) -> void:
		inner.call(t)
		var leader: Node3D = forest.actors.rigs.get("squad_0")
		if leader != null:
			look(leader.global_position, 30.0)
	await play(t0, -1.0, -1.0 / FPS, sampler)
	var length := Vector2(glade.x - origin.x, glade.z - origin.z).length()
	var seconds := length / 2.4
	var move := {"path":[{"x":origin.x, "y":origin.y, "z":origin.z}, {"x":glade.x, "y":glade.y, "z":glade.z}],
		"departAt":t0, "arriveAt":t0 + seconds * 1000.0, "targetId":"lf_site_01", "speed":2.4, "kind":"walk", "length":length}
	var moving := standing.duplicate(true)
	moving.adventure.revision = int(moving.adventure.revision) + 1
	moving.adventure.serverTime = t0
	moving.adventure.squad.move = move
	moving.adventure.horse.move = move.duplicate(true)
	game.accept(moving)
	quiet()
	await play(t0, 0.0, seconds + 0.3 - 1.0 / FPS, sampler, "trail")
	var there := base.duplicate(true)
	there.adventure.revision = int(moving.adventure.revision) + 1
	there.adventure.serverTime = t0 + (seconds + 0.3) * 1000.0
	game.accept(there)
	quiet()
	await play(t0, seconds + 0.3, seconds + 4.0, sampler, "trail")
	report.trail = trace
	var closest := INF
	var closest_at := 0.0
	var hidden := 0
	for row: Dictionary in trace:
		if float(row.t) < 0.0 or not row.has("horse") or not row.has("p0"):
			hidden += 1
			continue
		for index in 3:
			var gap := Vector2(float(row.horse[0]) - float(row["p%d" % index][0]), float(row.horse[1]) - float(row["p%d" % index][1])).length()
			if gap < closest:
				closest = gap
				closest_at = float(row.t)
	check(closest > 1.2, "trail №8: the mare never closer than %.2f m to a soldier (at %.2f s of %.1f s)" % [closest, closest_at, seconds])
	for index in 3:
		var walk := motion_stats(trace, index, 0.0, seconds + 4.0)
		check(float(walk.treadmill) < 0.12 and float(walk.sliding) < 0.15 and int(walk.stops) == 1,
			"trail №9 soldier %d: %.1f m, %.2f s of a walk cycle on the spot, %.2f s of sliding, %d stop(s), top %.2f m/s" % [index, walk.travel, walk.treadmill, walk.sliding, walk.stops, walk.top])
		check(float(walk.jerk) < 1.6, "trail soldier %d: largest speed step between frames %.2f m/s" % [index, walk.jerk])

# ------------------------------------------------------------------ №12 the pack wolf's entrance
func scenario_wolf() -> void:
	game.showing_cached_state = true
	game.story_flow.play_intro(true)
	var intro: Node = game.story_flow.intro
	check(intro != null and is_instance_valid(intro), "wolf: the intro replay starts")
	if intro == null or not is_instance_valid(intro):
		return
	var trace: Array = []
	var size := Vector2(root.size)
	while is_instance_valid(intro) and intro.running and intro.t < 38.4:
		await process_frame
		if not is_instance_valid(intro) or intro.t < 32.0:
			continue
		var camera: Camera3D = intro.stage.camera
		var row := {"t":float(intro.t)}
		for id in ["wolf", "tenerys"]:
			var actor: Node3D = intro.cast[id]
			var chest := actor.global_position + Vector3.UP * 0.8
			var screen := camera.unproject_position(chest)
			var framed: bool = camera.is_position_in_frustum(chest) and Rect2(Vector2.ZERO, size).has_point(screen)
			var nose := bone_world(actor, "Head") - bone_world(actor, "Pelvis")
			row[id] = {"shown":actor.visible, "framed":actor.visible and framed, "x":actor.global_position.x, "z":actor.global_position.z, "hx":nose.x, "hz":nose.z,
				"sx":screen.x / size.x, "sy":screen.y / size.y, "yaw":actor.rotation.y, "clip":clip_of(actor).get_slice("__", 1)}
		trace.append(row)
		frame_no = int(round(float(intro.t) * FPS))
		snap("wolf", float(intro.t))
	report.wolf = trace
	if is_instance_valid(intro) and intro.running:
		intro.skip()
	for id in ["wolf", "tenerys"]:
		var first_shown := {}
		var first_framed := {}
		var before := {}
		var jump := 0.0
		for row: Dictionary in trace:
			var entry: Dictionary = row[id]
			if bool(entry.shown):
				if first_shown.is_empty():
					first_shown = row
				elif not before.is_empty() and bool(before.shown):
					jump = maxf(jump, Vector2(float(entry.x) - float(before.x), float(entry.z) - float(before.z)).length())
				if bool(entry.framed) and first_framed.is_empty():
					first_framed = row
			before = entry
		check(not first_shown.is_empty() and not bool(first_shown[id].framed), "%s: where it is switched on (%.2f s) it is outside the frame" % [id, float(first_shown.get("t", -1.0))])
		if not first_framed.is_empty():
			var e: Dictionary = first_framed[id]
			var edge := minf(minf(float(e.sx), 1.0 - float(e.sx)), minf(float(e.sy), 1.0 - float(e.sy)))
			check(edge < 0.12, "%s: it comes into the shot at the frame's border (%.2f s, %.0f %% of the frame in from it)" % [id, float(first_framed.t), edge * 100.0])
		check(jump < 0.5, "%s: it moves into place, no jump (largest step between frames %.2f m)" % [id, jump])
	var mark := Vector2(-79.4, -13.0)
	var at_line := row_at(trace, 36.3)
	var wolf_then: Dictionary = at_line.wolf
	check(Vector2(float(wolf_then.x), float(wolf_then.z)).distance_to(mark) < 0.3 and bool(wolf_then.framed) and absf(angle_difference(float(wolf_then.yaw), deg_to_rad(150.0))) < 0.3,
		"wolf: at its line (36.3 s) it stands at its mark before the door, in the frame, facing the trail (%.2f m off, yaw %.0f°)" % [Vector2(float(wolf_then.x), float(wolf_then.z)).distance_to(mark), rad_to_deg(float(wolf_then.yaw))])
	var running := 0
	var on_spot := 0
	var sideways := 0
	for i in range(1, trace.size()):
		var a: Dictionary = trace[i - 1].wolf
		var b: Dictionary = trace[i].wolf
		if not bool(a.shown) or not bool(b.shown) or float(trace[i].t) > 37.7:
			continue
		var speed := Vector2(float(b.x) - float(a.x), float(b.z) - float(a.z)).length() * FPS
		if speed > 1.0:
			running += 1
			var way := Vector2(float(b.x) - float(a.x), float(b.z) - float(a.z)).normalized()
			if absf(way.angle_to(Vector2(float(b.hx), float(b.hz)).normalized())) > deg_to_rad(30.0):
				sideways += 1
		elif String(b.clip) in ["run", "walk", "stalk"]:
			on_spot += 1
	check(running > 60 and on_spot <= 3, "wolf: %.1f s of running in, %d frames of a gait cycle on the spot" % [float(running) / FPS, on_spot])
	check(sideways <= 4, "wolf: it runs head first (%d of %d running frames with the head more than 30° off its way)" % [sideways, running])
