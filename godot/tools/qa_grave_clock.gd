extends SceneTree
## Check the actual shipped report, including a worst case where the window is
## suspended longer than the whole fight. This never opens a network session.
func _initialize() -> void:
	var driver = load("res://grave/replay.gd")
	var score = load("res://grave/score.gd").new()
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/forest_rescue/game/grave_replay.json"))
	score.setup(data.adventure.battle)
	var stops: Array = driver.playback_stops(score.events)
	var checks := 0
	for delay: float in [1./144., 1./60., 1./20., .17, 1.6, 4.9, 90.]:
		var t := 0.
		var poses := {}
		var frames := 0
		var shown := {}
		var result := false
		while t <= score.duration + 1.65:
			var sample: Dictionary = score.at(t)
			result = result or t >= score.duration
			poses[sample.state] = true
			if not sample.hit.is_empty() and t - sample.hit.t <= .13:
				shown[sample.hit.t] = true
			var following: float = driver.advance_playback(t,delay,stops)
			if following <= t or (delay <= .1 and not is_equal_approx(following,t+delay)):
				printerr("Invalid viewer time at ",t)
				quit(2)
				return
			t = following
			frames += 1
		if shown.size() != score.hits.size() or not poses.has_all(["Double Pierce", "Ultimate 1", "Ultimate 2", "Death"]) or not result:
			printerr("Missing contact or pose ",delay," ",poses," ",shown)
			quit(3)
			return
		checks += 1
		print("GRAVE_CLOCK dt=",delay," frames=",frames," hits=",shown.size())
	print("GRAVE_CLOCK_PASS ",checks)
	quit()
