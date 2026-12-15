extends Node
## Offline V6 battle recording. This is the same stage, renderer, actor director,
## camera and result flow that consume a live report. No account is opened.
const DATA := "res://data/forest_rescue/game/"
const STILLS := [0.7,2.65,3.66,4.98,6.72,8.53,8.87,9.59,13.71,17.42,21.33,22.10,22.52,29.72,32.67,33.24,33.52,34.41,40.2,43.56,45.94,47.82,49.34]
const RATE := 20.0
var busy := false
var frame_times := []
var frames := 0
var poses := {}
var max_error := 0.
var peak_objects := 0
var peak_draws := 0
var peak_memory := 0.
var peak_vram := 0.
var output := ""
var capture := false
var still := false
var fast := false
var rendered := false
var samples := []

# Only the offline viewer can slow its playhead. A live fight, the fixed-rate
# camera and the server timestamps are never adjusted by this clock.
static func playback_stops(timeline: Array) -> Array:
	var stops := STILLS.duplicate()
	for event: Dictionary in timeline:
		if event.actor != "boss" or event.type != "hit":
			continue
		var contact := float(event.t) + .04
		var nearby := false
		for stamp: float in STILLS:
			if stamp >= event.t and stamp <= event.t + .13:
				nearby = true
				break
		if not nearby:
			stops.append(contact)
	stops.sort()
	return stops

static func advance_playback(previous: float, seconds: float, stops: Array) -> float:
	var step := maxf(seconds, 0.)
	var goal := previous + step
	if step <= .1:
		return goal
	# On a slow device or after restoring the window, land on the next
	# important pose instead of skipping an entire attack or the result.
	var next_index := stops.bsearch(previous, false)
	return minf(goal, stops[next_index]) if next_index < stops.size() else goal

func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
	return {"error":"Offline replay"}

func accept(_response: Dictionary) -> void:
	pass

func poll_account_state() -> void:
	pass

func fail(reason: String) -> void:
	printerr("GRAVE_FAIL ",reason)
	get_tree().quit(3)

func run(game: Node) -> void:
	var flags := OS.get_cmdline_user_args()
	capture = "--grave-capture" in flags
	still = "--grave-stills" in flags
	fast = "--grave-check" in flags
	rendered = DisplayServer.get_name() != "headless"
	if capture or still:
		output = OS.get_environment("DRENOVAR_GRAVE_OUTPUT")
		if output.is_empty():
			output = ProjectSettings.globalize_path("user://grave")
		DirAccess.make_dir_recursive_absolute(output)
	var forest: Node = game.forest_game
	if forest == null:
		fail("forest not loaded")
		return
	var state: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA+"fixtures/boss_battle_10.json"))
	var record: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DATA+"grave_replay.json"))
	var start := float(record.adventure.battle.startedAt)
	var duration := (float(record.adventure.battle.endsAt)-start)*.001
	state.adventure = record.adventure
	state.serverTime = start
	state.reports = []
	game.close_modal()
	forest.client.host = self
	forest.actors.on_stage_changed()
	forest.actors.first_state = true
	forest.actors.boss_framed_for = ""
	forest.client.adv = {}
	forest.client.primed = false
	forest.client.manual_clock_ms = start
	game.showing_cached_state = true
	game.accept(state)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	# Keep the render thread pumping through the async import and fog upload.
	# Disabling the loop here can starve ResourceLoader on the Windows driver.
	print("GRAVE loading arena")
	if not await forest.ensure_world(240000):
		RenderingServer.render_loop_enabled=true
		fail("arena timeout, attach="+str(game.stage.forest_attach_state)+" world="+str(forest.world))
		return
	var deadline := Time.get_ticks_msec()+180000
	var warmed := 0
	while warmed < 12 and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
		var waiting := false
		for id in forest.actors.rigs.keys():
			var rig: Node = forest.actors.rigs.get(id)
			if is_instance_valid(rig) and rig.load_state == "loading" and not str(id).begins_with("__warm"):
				rig.poll_load(true)
				waiting = true
		if forest.world.landmarks != null and forest.world.landmarks.has_method("finish_arena_load"):
			forest.world.landmarks.finish_arena_load()
		if not waiting and forest.actors.grave_body!=null:
			warmed += 1
	get_viewport().disable_3d=false
	if rendered:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
	if forest.actors.grave_body==null or warmed<12:
		fail("boss unavailable "+str(forest.actors.rigs.keys()))
		return
	game.stage.update_camera(.05,true)
	forest.hud.hide_banner()
	print("GRAVE ready ",RenderingServer.get_video_adapter_name()," ",get_viewport().size," ",duration)
	var viewport_id := get_viewport().get_viewport_rid()
	var cpu_ms := []
	var gpu_ms := []
	if rendered:
		RenderingServer.viewport_set_measure_render_time(viewport_id,true)
	# Each native QA machine advances the entire timeline. On software GPUs,
	# only read back its assigned contiguous interval, with 1 s of overlap for warmup.
	var window := OS.get_environment("DRENOVAR_GRAVE_SLICE")
	var slice := int(window) if capture and window in ["0","1","2","3"] else -1
	var start_frame := 0 if slice<0 else slice*250
	var stop_frame := 20000 if slice<0 or slice==3 else start_frame+250
	var stops := playback_stops(record.adventure.battle.timeline)
	var previous_tick := Time.get_ticks_usec()
	var settled := false
	var verdict := false
	var t := 0.
	var n := 0
	var marks := []
	while true:
		if still:
			if n>=STILLS.size():break
			t=STILLS[n]
		elif fast or capture:
			t=n/RATE
		else:
			var tick := Time.get_ticks_usec()
			t = advance_playback(t, (tick - previous_tick)*.000001, stops)
			previous_tick = tick
		if t>duration+1.65:break
		var save_frame := n>=start_frame and n<stop_frame
		var draw_frame := rendered and n>=start_frame-20 and n<stop_frame
		if slice>=0 and rendered and RenderingServer.render_loop_enabled!=draw_frame:
			RenderingServer.render_loop_enabled=draw_frame
		var before := Time.get_ticks_usec()
		forest.client.manual_clock_ms=start+t*1000.
		if t>=duration and not settled:
			settled=true
			state.adventure=record.result
			state.serverTime=record.result.serverTime
			forest.on_state(state)
		await get_tree().process_frame
		if still:
			await get_tree().process_frame
			game.stage.update_camera(.05,true)
		if draw_frame:
			await RenderingServer.frame_post_draw
		if settled and game.modal.visible:
			verdict=true
		var usec := Time.get_ticks_usec()-before
		if save_frame:
			frame_times.append(usec)
		if draw_frame and save_frame:
			cpu_ms.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport_id))
			gpu_ms.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport_id))
		var body: RefCounted=forest.actors.grave_body
		poses[body.state]=true
		if not forest.actors.grave_frame.is_empty():
			var current: Dictionary=forest.actors.grave_frame
			if current.flinch>.2:poses["Hit Reaction"]=true
			if save_frame and not current.hit.is_empty() and t-current.hit.t<1./RATE:
				marks.append({"frame":n,"attack":current.hit.attack,"wave":current.hit.wave,"hit":current.hit.t})
		max_error=maxf(max_error,body.foot_error)
		peak_draws=maxi(peak_draws,int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)))
		peak_objects=maxi(peak_objects,int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)))
		peak_memory=maxf(peak_memory,Performance.get_monitor(Performance.MEMORY_STATIC))
		peak_vram=maxf(peak_vram,Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED))
		if save_frame and (n%20==0 or still):
			print("GRAVE frame ",n," t=",snappedf(t,.01)," ",body.state," ",body.foot_error," ms=",usec*.001)
			samples.append([t,body.state,body.foot_error,usec])
		if save_frame and draw_frame and (capture or still):
			var image := get_viewport().get_texture().get_image()
			if image.save_jpg(output.path_join("%05d.jpg"%n),.93)!=OK:
				fail("could not save frame")
				return
		n+=1
	RenderingServer.render_loop_enabled=true
	frames=n
	var cues: Array=[]
	for cue: Dictionary in forest.actors.grave_score.cues:
		cues.append([cue.t,cue.key,-8. if cue.key in ["step","cut","rumble"] else -2.8])
	var stats := {"cues":cues,"hits":marks,"slice":slice,"first_frame":start_frame,"saved":frame_times.size(),"cpu_render_ms":cpu_ms,"gpu_render_ms":gpu_ms,"frames":n,"timer_usec":frame_times,"samples":samples,"mode":"stills" if still else ("fixed" if capture or fast else "realtime"),"fps_clock":RATE,"peak_draws":peak_draws,"peak_primitives":peak_objects,"peak_static":peak_memory,"peak_video":peak_vram,"max_ik_error":max_error,"states":poses,"cpu":OS.get_processor_name(),"system":OS.get_name(),"renderer":RenderingServer.get_video_adapter_name(),"size":str(get_viewport().size),"settled":settled,"verdict":verdict}
	if not output.is_empty():
		var file := FileAccess.open(output.path_join("stats.json"),FileAccess.WRITE)
		file.store_string(JSON.stringify(stats))
		file.close()
	if not settled or not verdict or not poses.has("Death") or not poses.has("Ultimate 1") or not poses.has("Ultimate 2"):
		fail(str(poses))
		return
	print("GRAVE_PASS ",frames," ",poses)
	if fast or capture or still:
		await get_tree().process_frame
		get_tree().quit()
