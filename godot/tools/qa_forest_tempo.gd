extends SceneTree
## Compare the authoritative travel clock and actual presentation on a fixed flat lane.
const Director = preload("res://src/forest_rescue/game/actor_director.gd")
const Rig = preload("res://src/forest_rescue/game/actor_rig.gd")
const Motion = preload("res://src/forest_rescue/game/path_motion.gd")
var checks := 0
var failures := 0

func verify(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	var director := Director.new()
	var actor := Rig.new()
	var lane := Motion.build([Vector3.ZERO, Vector3(116.257, 0, 0)])
	verify(Director.preview_pace("move", {}, 2.4) == 2.4, "legacy preview")
	verify(Director.preview_pace("escort_start", {"travelSpeed":8.4}, 2.4) == 2.4, "no mounted escort")
	verify(Director.preview_pace("move", {"travelSpeed":8.4}, 2.4) == 8.4, "mounted preview")
	verify(Director.mounted_cap(12.0, 3.6, false) == 3.6, "unchanged ordinary walking")
	verify(absf(Director.mare_pace(116.257, 8.4, 429.0) - 116.257 / 13.412) < 0.002, "horse lead")
	verify(absf(Director.mare_pace(8.4, 8.4, 429.0) - 10.5) < 0.002, "short walk lead limit")
	var worst := 0.0
	for rate in [6.3, 8.4, 14.7]:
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
	print("FOREST_TEMPO checks=%d failures=%d max_follow_ms=%.2f" % [checks, failures, worst * 1000.0])
	actor.free()
	director.free()
	quit(1 if failures else 0)
