extends SceneTree
## Compare the authoritative travel clock and actual presentation on a fixed flat lane.
const Director = preload("res://src/forest_rescue/game/actor_director.gd")
const Rig = preload("res://src/forest_rescue/game/actor_rig.gd")
const Adventure = preload("res://src/forest_rescue/game/adventure_client.gd")
const Motion = preload("res://src/forest_rescue/game/path_motion.gd")
var checks := 0
var failures := 0

func verify(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	call_deferred("verify_tempo")

func verify_tempo() -> void:
	var Field = load("res://src/field_march/field_march.gd")
	var director := Director.new()
	var actor := Rig.new()
	var lane := Motion.build([Vector3.ZERO, Vector3(116.257, 0, 0)])
	verify(Director.preview_pace("move", {}, 2.4) == 2.4, "legacy preview")
	verify(Director.preview_pace("escort_start", {"travelSpeed":8.4}, 2.4) == 2.4, "legacy escort preview")
	verify(Director.preview_pace("move", {"travelSpeed":8.4}, 2.4) == 8.4, "mounted preview")
	verify(Director.mounted_cap(12.0, 3.6, false) == 3.6, "unchanged ordinary walking")
	verify(absf(Director.mare_pace(116.257, 8.4, 429.0) - 116.257 / 13.412) < 0.002, "horse lead")
	verify(absf(Director.mare_pace(8.4, 8.4, 429.0) - 10.5) < 0.002, "short walk lead limit")
	verify(Director.preview_pace("escort_start", {"travelSpeed":8.4, "escortSpeed":5.6}, 2.4) == 5.6, "mounted return")
	var host := Node.new()
	var client := Adventure.new(host, null)
	client.received_server_ms = 100000.0
	client.received_ticks = Time.get_ticks_msec()
	var before := client.server_now()
	client.received_server_ms -= 4400.0
	client.clock_ticks -= 100
	var after := client.server_now()
	verify(after >= before + 90.0 and after < before + 140.0, "four-second late forest poll")
	client.reset_profile()
	verify(client.server_now() < before, "a new profile gets its own clock")
	host.free()
	var live := 100000.0
	var minimum := 100.0
	for i in 500:
		var previous := live
		live = Field.march_time(live, 100000.0 + 16.0 * i - (3200 if i in [21, 22, 59] else 0), 16)
		minimum = minf(minimum, live - previous)
	verify(minimum > 14.0, "late field packets cannot reverse a march")
	var order := {"departAt":1000, "targetId":"lf_home_reception", "arriveAt":21761}
	var mare := order.duplicate()
	mare.arriveAt -= 429
	verify(Director.leg_id(order) == Director.leg_id(mare), "shared starting formation")
	for delay in [400, 1400, 3100]:
		director.handoffs[Director.leg_id(order)] = {"lead_ms":delay, "start":1100, "span":maxf(2500.0, delay * 3.0)}
		for move in [order, mare]:
			var previous := Motion.travelled(move, lane, 1100 + delay)
			var backwards := false
			for tick in range(1100, 21801, 16):
				var shown := director.displayed_distance(move, lane, tick)
				backwards = backwards or shown < previous
				previous = shown
			verify(not backwards and is_equal_approx(previous, float(lane.total)), "monotone prediction to arrival")
	var worst := 0.0
	for rate in [5.6, 6.3, 8.4, 14.7]:
		for who in ["squad_0", "horse"]:
			var speed: float = rate if who != "horse" else Director.mare_pace(float(lane.total), rate, 429.0)
			var duration := roundi(float(lane.total) * 1000.0 / speed)
			var move := {"departAt":0, "arriveAt":duration, "speed":speed}
			verify(absf(Motion.speed(move, lane) - speed) < 0.002, "projection speed " + str(rate))
			for fps in [30, 60, 120]:
				var dt := 1.0 / float(fps)
				var cap := Director.mounted_cap(speed, 4.4 if who == "horse" else 3.6, true)
				var teleported := false
				director.place(who, actor, Vector3.ZERO, 0, dt, true, true)
				for frame in range(1, 1 + ceili(duration / 1000.0 / dt)):
					var x := Motion.travelled(move, lane, dt * frame * 1000.0)
					var prev := actor.position.x
					director.place(who, actor, Vector3(x, 0, 0), 0, dt, false, true, cap)
					teleported = teleported or actor.position.x < prev or actor.position.x - prev > cap * dt + 0.001
					worst = maxf(worst, (x - actor.position.x) / speed)
				verify(not teleported, "bounded steps " + who)
				verify(float(lane.total) - actor.position.x < 0.60, "arrival " + who)
	verify(worst < 0.12, "mounted lag over 120 ms")
	# A late stage change after destruction of the mobile scene must be safe
	# even if a freed entry precedes other actors in the registry.
	var old_horse := Rig.new()
	var other := Rig.new()
	director.rigs["horse"] = old_horse
	director.rigs["squad_0"] = other
	director.handoffs["horse"] = {}
	old_horse.free()
	director.on_stage_changed()
	verify(director.rigs.is_empty() and director.motion.is_empty() and director.handoffs.is_empty(), "discard old forest on mobile map change")
	verify(other.is_queued_for_deletion(), "a stale actor cannot prevent cleanup of its companions")
	director.on_stage_changed()
	verify(director.rigs.is_empty(), "repeated detach")
	print("FOREST_TEMPO checks=%d failures=%d max_follow_ms=%.2f" % [checks, failures, worst * 1000.0])
	actor.free()
	director.free()
	quit(1 if failures else 0)
