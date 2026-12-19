extends SceneTree
## Run from repo root after importing godot/project, with an empty, temporary profile.
## XDG_DATA_HOME="$(mktemp -d)" godot --headless --path godot/project --fixed-fps 30 \
##   -s ../tools/qa_settlement_route.gd -- --out=/tmp/settlement-route
##
## Add --film for a continuous 20 fps gate round trip at 4x or --film=bridge
## for a 2x clip of the recorded adventure. Use --fixed-fps 20 for capture.
## --dry-run skips all rendering. --stills=24,112,209,335,435 draws selected
## frames only. --moves=/absolute/path/settlement-route.json overrides the
## recorded projection location when running an external script with a PCK.
##
## Two different contracts. A recorded adventure projection follows the unmodified
## client atlas from home and back. The SUP-03 spur belongs only to the visual
## map. A second, offline column checks the passage there with the same soldier
## rigs, motion, gates and ground. No gameplay command or server reply is faked.
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Flags = preload("res://src/forest_rescue/world/forest_flags.gd")
const Atlas = preload("res://src/forest_rescue/world/forest_atlas.gd")
const Trail = preload("res://src/forest_rescue/world/gate_trail.gd")
const Motion = preload("res://src/forest_rescue/game/path_motion.gd")
const Cache = preload("res://src/session_store.gd")
const Solids = preload("res://src/field_march/field_solids.gd")
const HOME := "lf_home_reception"
const ORIGIN := "lf_horse_origin"
const SITE := "lf_site_10"
const HZ := 30
const DT := 1.0 / HZ
const WALK := 2.4
const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const SOURCE := "qa-offline"
const SEED := 103625
const Plots := {
	0:"ECO-05", 17:"ALT-06", 2:"SUP-05", 16:"SUP-02", 9:"RES-01", 5:"ECO-03",
	6:"ECO-02", 15:"ECO-01", 8:"ALT-02", 25:"RES-02", 26:"ECO-04", 18:"ALT-05",
	12:"MIL-01", 21:"SUP-04", 14:"MIL-04", 7:"MIL-03", 4:"RES-05",
	33:"RES-03", 10:"RES-04", 19:"SUP-01", 20:"ALT-08", 11:"MIL-02",
	23:"ALT-07", 24:"ALT-10", 29:"SUP-03", 30:"MIL-05", 31:"ALT-09"
}
var cache_owner := "device." + "0".repeat(64)
var game
var stage
var forest
var actors
var world
var atlas
var solids := Solids.new()
var out := "user://route"
var checks := 0
var failures := {}
var report := {}
var traces := {}
var film := ""
var dry_run := false
var selected_frames := PackedInt32Array()
var moves_file := ""

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=").replace("\\","/")
		elif arg == "--film":
			film = "gate"
		elif arg.begins_with("--film="):
			film = arg.trim_prefix("--film=")
		elif arg == "--dry-run":
			dry_run = true
		elif arg.begins_with("--stills="):
			for n in arg.trim_prefix("--stills=").split(","):
				if not n.is_valid_int() or n.to_int() < 0 or selected_frames.has(n.to_int()):
					printerr("Invalid or repeated frame number in ",arg)
					quit(2)
					return
				selected_frames.append(n.to_int())
		elif arg.begins_with("--moves="):
			moves_file = arg.trim_prefix("--moves=").replace("\\","/")
	call_deferred("run")

func verify(ok: bool, key: String, detail: Variant = "") -> bool:
	checks += 1
	if not ok:
		if not failures.has(key):
			failures[key] = {"count":0,"first":str(detail)}
			print("FAIL ",key," ",detail)
		failures[key].count += 1
	return ok

func frames(n: int) -> void:
	for i in n:
		await process_frame

func save(name: String, data: Dictionary) -> void:
	var file := FileAccess.open(out.path_join(name + ".json"), FileAccess.WRITE)
	if file == null:
		verify(false,"write " + name,FileAccess.get_open_error())
		return
	file.store_string(JSON.stringify(data, "" if name == "trajectory" else "  "))
	file.close()

func fixture(full: bool) -> Dictionary:
	var state: Dictionary = game.data.demo.duplicate(true)
	var recorded: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(
		FIXTURES + ("boss_unlocked" if full else "horse_joined") + ".json"))
	state.adventure = recorded.adventure
	state.serverTime = state.adventure.serverTime
	state.encounters = []
	var city: Dictionary = state.city
	city.buildings = []
	city.kingdom.clearedPlots = []
	city.kingdom.guide.entered = true
	city.kingdom.guide.skipped = true
	for i: int in Plots:
		# A move changes plotId, not the building's identity. Check both moved
		# pieces after reloading, including their actual world coordinates.
		var at: int = i if full else {17:2, 2:17}.get(i,i)
		var plot := "v1-%d" % at
		var tier := 5 if full else (4 if i == 0 else 1 + (i * 7) % 5)
		city.buildings.append({"id":"building-v1-%d"%i,"plotId":plot,"level":tier,"type":Plots[i]})
		city.kingdom.clearedPlots.append(plot)
	state.adventure.access.hallLevel = city.buildings[0].level
	if full:
		var bits := Fog.default_town_bits()
		bits.fill(255)
		state.adventure.fog.visibleBase64 = Marshalls.raw_to_base64(bits)
	return state

func project(state: Dictionary, reset: bool, cached: Dictionary = {}) -> void:
	if reset:
		actors.on_stage_changed()
		actors.first_state = true
		forest.client.adv = {}
		forest.client.primed = false
	forest.client.manual_clock_ms = float(state.adventure.serverTime)
	if cached.is_empty():
		game.showing_cached_state = true
		game.accept(state)
	else:
		game.show_cached_state(cached)
		# The previous walk must disappear immediately, even before an
		# animation tick or the next network poll could obscure a failure.
		verify(world.displayed_bits == Fog.decode_base64(state.adventure.fog.visibleBase64),
			"previous walk visible at restore", Fog.count_bits(world.displayed_bits))
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	if not film.is_empty():
		# Closing a modal can re-enable the city's viewport before it is ready.
		root.disable_3d = true
	forest.track_stage()
	forest.sync_world()
	world.fog.finish_now()
	actors.tick(DT)
	await frames(3)

func placement(state: Dictionary) -> Dictionary:
	var found := {}
	for item: Dictionary in stage.place_markers:
		if item.kind == "building":
			found[item.id] = item
	var placed := {}
	for b: Dictionary in state.city.buildings:
		if not verify(found.has(b.id), "missing building", b.id):
			continue
		var drawn: Dictionary = found[b.id]
		verify(drawn.item.type == b.type and int(drawn.item.level) == int(b.level)
			and drawn.item.plotId == b.plotId, "building mismatch", b)
		if b.type != "SUP-03":
			var pos := xz(drawn.position)
			var matches := false
			for plot: Dictionary in game.data.plots:
				if plot.id == b.plotId:
					matches = pos.distance_to(Vector2(plot.x,plot.z)) < 0.001
					break
			verify(matches, "plot position", b)
			placed[b.id] = [b.type,int(b.level),b.plotId,pos.x,pos.y]
		else:
			verify(xz(drawn.position).distance_to(xz(stage.walls.main_gate)) < 0.01,"gate marker")
			placed[b.id] = [b.type,int(b.level),b.plotId,drawn.position.x,drawn.position.z]
	verify(placed.size() == 27,"27 placements",placed.size())
	return placed

func mixed_snapshot(state: Dictionary) -> Dictionary:
	var adv: Dictionary = forest.client.adv
	var bits := Fog.decode_base64(adv.fog.visibleBase64)
	verify(game.state.city.kingdom.clearedPlots == state.city.kingdom.clearedPlots, "plot unlocks changed")
	verify(adv.fog.visibleBase64 == state.adventure.fog.visibleBase64 and adv.fog.revision == state.adventure.fog.revision, "projection mutated")
	var count := Fog.count_bits(bits)
	verify(count > 0 and count < Fog.BYTES * 8, "partial projection",count)
	verify(world.displayed_bits == bits and not world.fog.valley_confirmed and not world.fog.valley_open(), "partial fog restored",Fog.count_bits(world.displayed_bits))
	verify(world.fog_cleared_at(atlas.horse_origin.x,atlas.horse_origin.z), "known horse origin")
	for site: Dictionary in atlas.sites:
		var p: Vector3 = site.center
		if not Fog.bit(bits, Fog.cell_of(p.x,p.z).x, Fog.cell_of(p.x,p.z).y):
			verify(not world.fog_cleared_at(p.x,p.z),"unknown site exposed",site.id)
			verify(forest.client.poi(site.id).is_empty(),"unexpected site POI",site.id)
			for id in ["guardian_" + site.id,"cage_" + site.id]:
				verify(not actors.rigs.has(id) or not actors.rigs[id].is_visible_in_tree(),"unexplored actor visible",id)
	verify(not world.fog_cleared_at(Atlas.BRIDGE_CENTER.x,Atlas.BRIDGE_CENTER.z),"unexplored bridge exposed")
	return {"placements":placement(state), "explored_cells":count, "fog":adv.fog.visibleBase64,
		"revision":int(adv.fog.revision),"unlocked":adv.access.unlocked, "intro":adv.intro.status,
		"guide":game.state.city.kingdom.guide.duplicate(true),"node":adv.squad.node,"walls":stage.walls.visible,
		"campaign":int(adv.campaign.revision),"boss":adv.boss.state,"exploration_locked":adv.fog.explorationLocked}

static func xz(p: Vector3) -> Vector2:
	return Vector2(p.x,p.z)

func prepare_world() -> void:
	var warm_started := Time.get_ticks_msec()
	while Time.get_ticks_msec()-warm_started < 90000:
		if actors.pipelines_warmed:
			break
		await process_frame
	verify(actors.pipelines_warmed,"pipeline warm-up")
	for i in 600:
		actors.wall_guard.forest_refresh(stage)
		if actors.wall_guard.forest_ready:
			break
		await process_frame
	verify(actors.wall_guard.forest_ready,"wall guard")
	solids.with_marks = false # No field-only keep-out disc covering an entire adventure site.
	await solids.prepare(stage)
	verify(not solids.aborted and not solids.cells.is_empty(),"collision tables")

func run() -> void:
	# A disposable profile keeps the real cache and all account data untouched.
	for path in [Cache.STATE_PATH,Cache.SESSION_PATH,Cache.KEY_PATH,Cache.STATE_PATH+".tmp"]:
		if FileAccess.file_exists(path):
			printerr("Use an empty, disposable XDG_DATA_HOME")
			quit(2)
			return
	if not film.is_empty():
		if not film in ["gate","bridge"] or (not dry_run and DisplayServer.get_name() == "headless"):
			printerr("Use --film or --film=bridge. Headless capture requires --dry-run")
			quit(2)
			return
		RenderingServer.render_loop_enabled = false
	if DirAccess.make_dir_recursive_absolute(out) != OK:
		printerr("Cannot create output directory ",out)
		quit(2)
		return
	seed(SEED)
	Flags.set_eager(true)
	root.disable_3d = true
	root.size = FILM_SIZE if not film.is_empty() else Vector2i(1536,1024)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	if not film.is_empty() and game.pc_profile != null:
		game.pc_profile.fullscreen = false
		root.mode = Window.MODE_WINDOWED
	var start := Time.get_ticks_msec()
	while game.scene_loading or not is_instance_valid(game.stage) or not game.launch_done:
		root.disable_3d = true
		await process_frame
		if Time.get_ticks_msec()-start > 1200000:
			printerr("Scene launch timeout")
			quit(2)
			return
	stage = game.stage
	forest = await game.ensure_forest_game()
	if not verify(await forest.ensure_world(900000), "world attached"):
		quit(2)
		return
	world = forest.world
	actors = forest.actors
	atlas = world.atlas
	game.set_process(false)
	forest.set_process(false)
	print("ROUTE world ready ",Time.get_ticks_msec()-start," ms")
	if not film.is_empty():
		await film_route()
		return
	var mixed := fixture(false)
	await project(mixed.duplicate(true),true)
	await prepare_world()
	var before := mixed_snapshot(mixed)
	verify(Cache.save_state(cache_owner,mixed,0,SOURCE)==OK,"save encrypted state")
	verify(Cache.read_state(cache_owner,SOURCE+"-other").is_empty(),"cache source isolation")
	print("ROUTE mixed ",before.explored_cells)
	var full := fixture(true)
	await project(full.duplicate(true),true)
	await prepare_world()
	report.level_v = placement(full)
	verify(world.fog.valley_open() and world.fog.valley_confirmed, "full map")
	print("ROUTE V ",stage.walls.main_gate," ",stage.gate_node," ",stage.walls.gate_roads[0])
	await routes(full)
	var loaded := Cache.read_state(cache_owner,SOURCE)
	if verify(loaded.has("state"),"load encrypted state"):
		verify(Fog.count_bits(world.lead_bits) > 0,"prior walk stamped a local fog lead")
		await project(loaded.state,true,loaded)
		var after := mixed_snapshot(loaded.state)
		verify(after == before,"mixed save changed on reload")
		report.mixed = after
		check_clock_jitter(loaded.state.adventure)
	for label in ["adventure_out","adventure_back","gate_out","gate_back"]:
		verify(traces.has(label) and traces[label].frames.size() > HZ, "missing traversal", label)
	verify(report.has("lead") and report.has("mixed"),"reload completed")
	report.failures = failures
	report.checks = checks
	save("trajectory",traces)
	save("route",report)
	print("ROUTE checks ",checks," failures ",failures.size()," in ",Time.get_ticks_msec()-start," ms")
	await release_scene()
	quit(0 if failures.is_empty() else 1)

# Use the same body discs and 2 cm numerical tolerance as qa_forest_wall_route_1035.
const PERSON := 0.35
const MARE := 0.4
const MARE_HALF := 1.1
var deck: Rect2
var gate_half_width := 0.0
var gate_arch: TriangleMesh
var current := ""
var stats: Dictionary
var previous := {}
var idle_frames := {}
var moves: Dictionary

func disc(p: Vector2, radius: float, who: String) -> void:
	var free := float(solids.clearance(p,2.0)) - radius
	if free < stats.min_solid_gap:
		stats.min_solid_gap = free
		stats.nearest = [who,p.x,p.y]
	verify(free >= -0.02,current+" obstacle "+who,p)
	# river_bridge.gd handrails and end posts (27 cm caps). Test their
	# actual ends as well as the span. The east trail turns north here.
	var across := absf(p.y-deck.get_center().y)
	var along := maxf(0.0,absf(p.x-deck.get_center().x)-deck.size.x*0.5)
	if along < 2.0 and across < 6.0:
		var spare := Vector2(along,across-deck.size.y*0.5-0.145).length() - radius - 0.14
		stats.min_rail_gap = minf(stats.min_rail_gap, spare)
		verify(spare >= -0.02,current+" railing "+who,p)
	if not deck.has_point(p):
		verify(atlas.river_bank_distance(p.x,p.y) >= radius and world.terrain.ground_height(p.x,p.y) > Atlas.WATER_LEVEL, current+" water "+who,p)
	else:
		verify(world.height_at(p.x,p.y) >= Atlas.BRIDGE_DECK_Y-0.001,current+" missing floor "+who,p)

func begin(label: String) -> void:
	current = label
	stats = {"min_solid_gap":2.0,"min_rail_gap":2.0,"max_slope_deg":0.0,"samples":0}
	report[label] = stats
	previous = {}
	idle_frames = {}

func survey(label: String, line: PackedVector3Array) -> void:
	begin(label)
	if not verify(line.size() > 1,label+" connected"):
		return
	var length := 0.0
	var last: Vector3 = world.ground_point(line[0].x,line[0].z)
	for i in range(1,line.size()):
		var a := line[i-1]
		var b := line[i]
		var span := xz(a).distance_to(xz(b))
		length += span
		var n := maxi(5,ceili(span/0.2))
		for j in range(1,n+1):
			var q := xz(a.lerp(b,float(j)/n))
			var p: Vector3 = world.ground_point(q.x,q.y)
			var slope := rad_to_deg(atan(absf(p.y-last.y)/maxf(0.01,xz(last).distance_to(q))))
			stats.max_slope_deg = maxf(stats.max_slope_deg,slope)
			verify(slope < 25.0,label+" slope",p)
			disc(q,PERSON,"centre")
			last = p
			stats.samples += 1
	stats.length = length

func gate_line() -> PackedVector3Array:
	var road: Array = stage.walls.gate_roads[0]
	var join: PackedVector3Array = Trail.points(stage,atlas,world.terrain)
	var trail: PackedVector3Array = world.trail_path(Trail.FORK,SITE)
	if not verify(join.size() > 1 and trail.size() > 1,"southeastern trail exists"):
		return []
	verify(xz(join[0]).distance_to(road[1]) < 0.01,"spur begins on gate road")
	verify(xz(join[-1]).distance_to(xz(trail[0])) < 0.01,"spur reaches fork")
	verify(xz(trail[-1]).distance_to(xz(world.site_anchor(SITE).center)) < 0.01,"trail reaches camp")
	var path := PackedVector3Array([world.ground_point(road[0].x,road[0].y),stage.walls.main_gate])
	path.append_array(join)
	path.append_array(trail.slice(1))
	return path

func load_rigs(ids: Array) -> bool:
	for id: String in ids:
		if not verify(actors.rigs.has(id),"actor created",id):
			return false
		var actor = actors.rigs[id]
		for i in 90:
			if actor.load_state != "loading":
				break
			actor.poll_load(true)
			await process_frame
		if not verify(actor.is_ready(),"actor model",id):
			return false
		verify(not actor.using_fallback and is_instance_valid(actor.player),"authored animated rig",id)
	return true

func follow(p: Vector3) -> void:
	stage.target = p
	stage.zoom = 40
	stage.update_camera(0,true)

# The original SUP-03 gate is permanently open. Test the authored cart
# lane and every rig at the crossing against the rendered arch itself.
func passage_ready() -> bool:
	var gate: Node3D = stage.gate_node
	if not verify(is_instance_valid(gate) and gate.is_visible_in_tree(), "visible SUP-03 gate"):
		return false
	var arch := gate.get_node_or_null("Architecture") as MeshInstance3D
	if not verify(arch != null and arch.mesh != null, "original gate surface"):
		return false
	gate_arch = arch.mesh.generate_triangle_mesh()
	for lane: Dictionary in gate.get_meta("lanes", []):
		if lane.kind == "cart":
			gate_half_width = 0.5 * float(lane.width) * gate.global_basis.x.length()
			return verify(gate_arch != null and gate_half_width >= 1.3, "authored cart passage")
	return verify(false, "missing cart metadata on SUP-03")

func record(ids: Array, frame: int) -> void:
	var row := [snappedf(DT*frame,0.0001),snappedf(gate_half_width * 2.0, 0.0001)]
	var leader: Vector3 = actors.rigs[ids[0]].global_position
	for id: String in ids:
		var rig = actors.rigs[id]
		var p: Vector3 = rig.global_position
		var yaw := float(rig.rotation.y)
		var q := xz(p)
		var horse := id == "horse"
		verify(rig.is_visible_in_tree(),current+" hidden "+id,p)
		verify(p.is_finite() and is_finite(yaw),current+" finite "+id)
		var diff := absf(p.y - float(world.height_at(p.x,p.z)))
		stats.max_vertical_gap = maxf(stats.max_vertical_gap,diff)
		verify(diff < 0.25,current+" footing "+id,p)
		var mast := Vector2(sin(yaw),cos(yaw)) * MARE_HALF
		disc(q,MARE if horse else PERSON,id)
		if horse:
			disc(q+mast,MARE,id)
			disc(q-mast,MARE,id)
			if deck.grow(6.0).has_point(q):
				for i in 3:
					var soldier := xz(actors.rigs[ids[i]].global_position)
					var gap := soldier.distance_to(Geometry2D.get_closest_point_to_segment(soldier,q-mast,q+mast)) - PERSON - MARE
					stats.min_formation_gap = minf(stats.min_formation_gap,gap)
					verify(gap >= -0.02,current+" passing room "+ids[i],p)
		if absf(p.x - Atlas.BRIDGE_CENTER.x) <= 0.12 and absf(p.z-Atlas.BRIDGE_CENTER.z) < 5.0:
			stats.bridge[id] = frame
			verify(is_instance_valid(rig.player) and rig.player.is_playing(),current+" animated "+id,p)
			verify(absf(p.y - Atlas.BRIDGE_DECK_Y) < 0.04,current+" deck height "+id,p)
		var local: Vector3 = stage.gate_node.to_local(p)
		if absf(local.z) < 0.18 and absf(local.x) < 2.3:
			stats.gate[id] = frame
			var scale_x: float = stage.gate_node.global_basis.x.length()
			var radius := MARE if horse else PERSON
			verify(absf(local.x) * scale_x + radius <= gate_half_width, current + " outside gate lane " + id, local)
			for side: float in [-1.0, 0.0, 1.0]:
				var foot := Vector3(local.x + side * radius / scale_x, 0.17, local.z)
				var body := Vector3(0, (2.1 if horse else 1.9) / scale_x, 0)
				verify(gate_arch.intersect_segment(foot, foot + body).is_empty(), current + " arch obstruction " + id, foot)
		if previous.has(id):
			var dist := xz(previous[id]).distance_to(q)
			var pace := dist * HZ
			stats.max_pace = maxf(stats.max_pace,pace)
			verify(pace < (actors.HORSE_RUN_SPEED if horse else actors.SQUAD_RUN_SPEED) + 0.02,current+" jump "+id,p)
			if frame > HZ and frame < int(stats.moving_frames) - 3*HZ:
				idle_frames[id] = int(idle_frames.get(id,0))+1 if dist < 0.003 else 0
				stats.max_still_frames = maxi(stats.max_still_frames,idle_frames[id])
				verify(idle_frames[id] < HZ,current+" stalled "+id,p)
			if id == ids[0]:
				stats.walked += dist
		previous[id] = p
		row.append([snappedf(p.x,0.001),snappedf(p.y,0.001),snappedf(p.z,0.001),snappedf(yaw,0.0001)])
		stats.samples += 1
	traces[current].frames.append(row)
	if frame % HZ == 0 and (film.is_empty() or film == "bridge" and not clip_tick(frame)):
		follow(leader)

# Offline geometry probe. The ordinary adventure rejects a start in the yard.
# The three additional actors use the normal movement controller and rigs with
# the gate permission used for walkers entering the settlement.
func gate_step(route: Dictionary, ids: Array, frame: int, returning: bool) -> void:
	var d := minf(WALK * DT * frame,route.total)
	for i in ids.size():
		var id: String = ids[i]
		var slot: Vector2 = actors.WALK_SLOTS["squad_%d"%i]
		var lateral := -slot.x if returning else slot.x
		var at := d - slot.y
		var to: Vector3 = actors.lane_point(route,at,lateral)
		var yaw := Motion.yaw_of(Motion.sample(route,at).tangent)
		to = actors.wall_guard.keep_out(to,false,true)
		var rig = actors.rigs[id]
		var speed: float = actors.place(id,rig,to,yaw,DT,false,false,actors.SQUAD_RUN_SPEED)
		rig.locomote(speed,actors.SOLDIER_CLIPS)
		actors.show_actor(rig,rig.position)

func march(state: Dictionary, line: Array, gate: bool, returning: bool) -> void:
	var target := HOME if returning else SITE
	if not gate:
		line = moves[target].squad.path
	elif returning:
		line.reverse()
	var route := Motion.build(line)
	var ids := ["qa_gate_0","qa_gate_1","qa_gate_2"] if gate else ["squad_0","squad_1","squad_2","horse"]
	var label := ("gate" if gate else "adventure") + ("_back" if returning else "_out")
	begin(label)
	stats.merge({"max_vertical_gap":0.0,"max_pace":0.0,"walked":0.0,"gate":{},"bridge":{},"path":route.total})
	traces[label] = {"actors":ids,"frames":[]}
	if gate:
		for i in ids.size():
			var paths: Array = actors.squad_model_paths(i)
			actors.rig(ids[i],paths[0],paths[1])
	else:
		var adv: Dictionary = state.adventure
		adv.serverTime = moves[target].squad.departAt
		state.serverTime = adv.serverTime
		for key in ["squad","horse"]:
			adv[key].node = SITE if returning else HOME
			adv[key].position = line[0].duplicate()
			adv[key].move = moves[target][key].duplicate()
			adv[key].move.path = line
		stats.server_length = adv.squad.move.length
		stats.min_formation_gap = 10.0
		verify(adv.squad.move.targetId == target and adv.squad.move.speed == WALK, "projected walk", target)
		verify(xz(route.points[-1]).distance_to(xz(forest.target_position(target))) < 0.01 or target == HOME, "client destination", target)
		await project(state.duplicate(true),false)
	if not await load_rigs(ids):
		return
	if not film.is_empty():
		for id in ids:
			actors.rigs[id].player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	if film.is_empty() or not returning:
		follow(route.points[0] if gate else actors.rigs[ids[0]].position)
	var seconds := float(route.total)/WALK if gate else float(moves[target].squad.arriveAt - moves[target].squad.departAt)/1000.0
	stats.moving_frames = ceili(seconds*HZ)
	stats.max_still_frames = 0
	var duration := ceili(seconds*HZ) + 4*HZ
	for frame in range(duration+1):
		if gate:
			gate_step(route,ids,frame,returning)
		else:
			forest.client.manual_clock_ms = float(state.adventure.serverTime) + DT*1000.0*frame
			# Use the regular movement handlers in each simulation substep.
			# The rest of the client (HUD, distant sites, VFX) ticks once per second.
			if frame % HZ == 0:
				actors.tick(DT)
			else:
				actors.markers.clear()
				actors.update_horse(forest.client.manual_clock_ms,DT)
				actors.update_squad(forest.client.manual_clock_ms,DT)
		if not film.is_empty():
			for id in ids:
				actors.rigs[id].player.advance(DT)
			if clip_tick(frame):
				if film_tick % film_stride == 0:
					await capture_step(ids,frame,returning)
				film_tick += 1
			elif frame % HZ == 0:
				await process_frame
		record(ids,frame)
		if film.is_empty() and frame % HZ == 0:
			await process_frame
	verify(stats.bridge.size() == ids.size(),label+" every actor crossed bridge",stats.bridge)
	verify(stats.gate.size() == (ids.size() if gate else 0),label+" expected portal",stats.gate)
	if gate:
		for id in ids:
			if stats.gate.has(id) and stats.bridge.has(id):
				verify((stats.gate[id] > stats.bridge[id]) == returning, label+" crossed in order",id)
	verify(stats.walked > 0.9 * float(route.total),label+" walked length",stats.walked)
	var end: Vector3 = route.points[-1] if gate else actors.squad_rest_pose(0,target).position
	var finish := xz(actors.rigs[ids[0]].global_position)
	stats.end_error = xz(end).distance_to(finish)
	verify(stats.end_error < 0.3,label+" arrived",finish)
	print("ROUTE ",label," ",stats)

func routes(full: Dictionary) -> void:
	deck = atlas.bridge_deck_rect()
	if not passage_ready():
		return
	var spans: Array = world.find_children("TimberBridge","MeshInstance3D",true,false)
	if verify(spans.size() == 1, "bridge exists"):
		var geometry: AABB = spans[0].global_transform * spans[0].get_aabb()
		verify(geometry.size.x >= deck.size.x and geometry.size.z >= deck.size.y, "bridge mesh covers deck",geometry)
		verify(geometry.has_point(Atlas.BRIDGE_CENTER),"bridge mesh position",geometry)
		report.bridge = {"centre":[deck.get_center().x,Atlas.BRIDGE_DECK_Y,deck.get_center().y],
			"length":deck.size.x,"width":deck.size.y,"mesh_aabb":str(geometry)}
	verify(deck.size == Vector2(27,4),"bridge dimensions",deck)
	verify(world.atlas_node_of(HOME) == ORIGIN and world.atlas_node_of("SUP-03").is_empty(),"forest graph origin")
	if not read_moves():
		return
	verify(atlas.sites.size() == 12, "12 camps")
	verify(moves.glades.size() == 51, "all camp branches")
	for id: String in moves.glades:
		var way := PackedVector3Array()
		for p: Array in moves.glades[id]:
			way.append(world.ground_point(p[0],p[1]))
		survey(id,way)
	for site: Dictionary in atlas.sites:
		var legs: Array = atlas.trail_legs(ORIGIN,site.id)
		if not verify(not legs.is_empty() and not atlas.trail_legs(site.id,ORIGIN).is_empty(),"camp graph",site.id):
			continue
		var last: Array = legs[-1]
		var points: PackedVector3Array = world.route_points(atlas.routes[last[0]].id)
		if not last[1]:
			points.reverse()
		var anchor: Dictionary = world.site_anchor(site.id)
		verify(xz(points[-1]).distance_to(xz(anchor.center)) < 0.01, "camp trail endpoint",site.id)
		survey(site.id,points)
		# escapeApproachOffset orients the guardian and horse. It is not a
		# path in navgraph. Check its position and verify that the server
		# places the actual cage and guardian at the visible glade anchors.
		disc(xz(anchor.approach),PERSON,"approach")
		for spoke in ["guardian","cage"]:
			var pair: Array = moves.glades[site.id+">"+spoke]
			verify(xz(anchor.center).distance_to(Vector2(pair[0][0],pair[0][1]))<0.01, "camp origin",site.id)
			verify(xz(anchor[spoke]).distance_to(Vector2(pair[1][0],pair[1][1]))<0.01, "camp anchor",site.id)
	var line := gate_line()
	survey("gate_spur_and_trail",line)
	var reverse := line.duplicate()
	reverse.reverse()
	survey("return_trail_and_spur",reverse)
	print("ROUTE survey ",report.gate_spur_and_trail)
	for back in [false,true]:
		await march(full,[],false,back)
	if not line.is_empty():
		for back in [false,true]:
			await march(full,Array(line),true,back)

func check_clock_jitter(original: Dictionary) -> void:
	# A short network reordering during the same walk must not make an
	# approaching party vanish. Exercise the live lead-before-checkpoint code.
	var walking: Dictionary = original.duplicate(true)
	for role in ["squad","horse"]:
		walking[role].node = HOME
		walking[role].move = moves[SITE][role].duplicate()
		walking[role].move.path = moves[SITE].squad.path
	var now := float(walking.squad.move.departAt) + 20000.0
	walking.serverTime = now
	forest.client.manual_clock_ms = now
	world.apply_adventure(walking)
	world._update_lead()
	var displayed: PackedByteArray = world.displayed_bits.duplicate()
	var count := Fog.count_bits(displayed)
	verify(count > Fog.count_bits(world.projection_bits), "walk has visible lead",count)
	for delay in [1,50,1000]:
		var late: Dictionary = walking.duplicate(true)
		late.serverTime = now - delay
		world.apply_adventure(late)
		verify(world.displayed_bits == displayed, "same walk jitter",delay)
		world.apply_adventure(walking)
		world._update_lead()
	# An actual checkpoint may absorb some lead cells. The rest remain lit.
	var bits: PackedByteArray = world.projection_bits.duplicate()
	for i in bits.size():
		if bits[i] != displayed[i]:
			bits[i] = displayed[i]
			break
	var checkpoint: Dictionary = walking.duplicate(true)
	checkpoint.fog.visibleBase64 = Marshalls.raw_to_base64(bits)
	checkpoint.fog.revision += 1
	checkpoint.serverTime = now - 50
	world.apply_adventure(checkpoint)
	verify(world.displayed_bits == displayed,"confirmed checkpoint keeps lead")
	report.lead = {"predicted_cells":count,"checkpoint_cells":Fog.count_bits(bits)}
	var prior := walking.duplicate(true)
	prior.fog.revision = checkpoint.fog.revision
	prior.serverTime = now
	prior.squad.move = null
	prior.horse.move = null
	world.apply_adventure(prior)
	verify(world.displayed_bits == Fog.decode_base64(prior.fog.visibleBase64),"lost confirmed cells reset lead")
	world.apply_adventure(checkpoint)
	world._update_lead()
	# An actual previous save must clear the transient lead immediately.
	forest.client.manual_clock_ms = original.serverTime
	world.apply_adventure(original)
	verify(world.displayed_bits == Fog.decode_base64(original.fog.visibleBase64),"stale projection reset")

# The script lives outside res:// in an exported game. Keep the projection
# beside the external tool or supply the filesystem path explicitly.
func read_moves() -> bool:
	if moves_file.is_empty():
		moves_file = get_script().resource_path.get_base_dir().path_join("fixtures/settlement-route.json")
	if not FileAccess.file_exists(moves_file):
		return verify(false,"missing projection, use --moves",moves_file)
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(moves_file))
	if not (parsed is Dictionary and parsed.has(SITE) and parsed.has(HOME) and parsed.has("glades")):
		return verify(false,"invalid projection",moves_file)
	moves = parsed
	return true

# Film uses the very same march, with deterministic AnimationPlayer substeps.
# The normal gate run needs no external move data. The optional bridge clip
# follows the projected outbound journey before and after the recorded window.
const FILM_SIZE := Vector2i(1152,768)
const FILM_HZ := 20
const CLIP_START := 149 * HZ
const CLIP_END := 179 * HZ
var film_stride := 6
var film_tick := 0
var camera_route: Dictionary
var bridge_at := 0.0
var film_rows := []
var saved_frames := PackedInt32Array()
var last_aim := Vector3.INF
var max_pan := 0.0

func clip_tick(frame: int) -> bool:
	return film == "gate" or frame >= CLIP_START and frame < CLIP_END

func settle_film() -> bool:
	var start := Time.get_ticks_msec()
	var stable := 0
	while stable < 4:
		await process_frame
		var settled: bool = stage.town_plan_tasks.is_empty() and not world._holding_view and world._built_ok \
			and world._built_felled.size() == game.state.city.progress.felled.size() \
			and stage.get_node_or_null("ForestReplaced") == null and world.fog._jobs.is_empty()
		stable = stable+1 if settled else 0
		if Time.get_ticks_msec()-start > 180000:
			return verify(false,"scene preparation timeout")
	stage.refresh_camera_visibility(true)
	return true

func film_route() -> void:
	root.size = FILM_SIZE
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	forest.entered_session = true
	var full := fixture(true)
	await project(full.duplicate(true),true)
	print("FILM waiting for terrain and town ",Time.get_ticks_msec())
	if not await settle_film():
		quit(2)
		return
	print("FILM preparing collision tables ",Time.get_ticks_msec())
	await prepare_world()
	report.level_v = placement(full)
	deck = atlas.bridge_deck_rect()
	if not passage_ready() or not verify(world.fog.valley_open(),"open projection"):
		quit(2)
		return
	if film == "bridge":
		film_stride = 3
		if not read_moves():
			quit(2)
			return
	var line := gate_line()
	if line.size() < 2:
		quit(2)
		return
	camera_route = Motion.build(Array(line))
	bridge_at = actors.route_station(camera_route,Atlas.BRIDGE_CENTER).station
	# Let site props and the true character meshes finish loading offscreen.
	print("FILM waiting for models ",Time.get_ticks_msec())
	follow(world.site_anchor(SITE).center)
	for i in 60:
		actors.tick(DT)
		var pending := 0
		for rig in actors.rigs.values():
			if rig.load_state == "loading":
				rig.poll_load(true)
				pending += 1
		await process_frame
		if pending == 0 and i >= 5:
			break
	for layer: CanvasLayer in game.find_children("*","CanvasLayer",true,false):
		layer.hide()
	print("FILM ",film," steps per image=",film_stride," bridge=",bridge_at)
	if film == "gate":
		for back in [false,true]:
			await march(full,Array(line),true,back)
	else:
		await march(full,[],false,false)
	verify(film_rows.size() == ceili(float(film_tick)/film_stride) and film_rows.size()>0, "complete timeline")
	if not dry_run:
		verify(saved_frames.size() == (film_rows.size() if selected_frames.is_empty() else selected_frames.size()),"complete frames",saved_frames.size())
	report.capture = {"route":film,"fps":FILM_HZ,"size":[FILM_SIZE.x,FILM_SIZE.y],"simulation_hz":HZ,
		"steps_per_image":film_stride,"speed_factor":float(FILM_HZ*film_stride)/HZ,
		"duration_seconds":float(film_rows.size())/FILM_HZ,"dry_run":dry_run,"saved":Array(saved_frames),
		"max_target_step_m":max_pan,"columns":["frame","leg","leg_tick","zoom","aim_x","aim_y","aim_z",
		"gate_width_m","actor_pixels_xy","clip","clip_seconds"],"frames":film_rows}
	report.checks = checks
	report.failures = failures
	save("film",report)
	save("trajectory",traces)
	print("FILM frames=",film_rows.size()," saved=",saved_frames.size()," checks=",checks," failures=",failures.size()," max_pan=",max_pan)
	root.disable_3d = true
	await release_scene()
	quit(0 if failures.is_empty() else 1)

# A symmetric window over the same track in both directions smooths the
# switchbacks and eases to rest at the camp. No independent camera or edits.
func aim_camera(p: Vector3,frame: int,returning: bool) -> void:
	var total := float(camera_route.total)
	var at := float(actors.route_station(camera_route,p).station) if film == "bridge" else minf(total,WALK*DT*frame)
	if returning:
		at = total-at
	# Start and end at rest over the first/last five metres. The walkers
	# still use the exact unedited positions from the route at every tick.
	var edge := minf(at,total-at)
	if edge < 5.0:
		var x := edge / 5.0
		var eased := 5.0 * x * x * (2.0-x)
		at = eased if at < 5.0 else total-eased
	var target := Vector3.ZERO
	var sum := 0.0
	for i in range(-10,11):
		var sample := clampf(at+float(i)*0.85,0.0,total)
		var q: Vector3 = actors.lane_point(camera_route,sample,0.0)
		var w := 1.0 + cos(PI*float(i)/11.0)
		target += world.ground_point(q.x,q.z)*w
		sum += w
	target /= sum
	var gate_weight := 1.0-smoothstep(11.0,31.0,at)
	var bridge_weight := 1.0-smoothstep(7.0,27.0,absf(at-bridge_at))
	var camp_weight := 1.0-smoothstep(6.0,22.0,total-at)
	target = target.lerp(stage.walls.main_gate,0.32*gate_weight)
	target.y += 1.2 + 2.1*gate_weight
	stage.target = target
	stage.zoom = 38.0 - 6.0*gate_weight - 10.0*bridge_weight - 8.0*camp_weight
	stage.update_camera(0,true)
	if last_aim != Vector3.INF:
		max_pan = maxf(max_pan,last_aim.distance_to(target))
		verify(last_aim.distance_to(target)<1.2,"abrupt camera step",frame)
	last_aim = target

func capture_step(ids: Array,frame: int,returning: bool) -> void:
	var captain = actors.rigs[ids[0]]
	var index := film_rows.size()
	game.last_ok_msec = Time.get_ticks_msec()
	aim_camera(captain.global_position,frame,returning)
	if film == "gate":
		actors.tick(DT)
	# Give the game's normal tree fade the additional elapsed walk time.
	var extra := DT*film_stride - 1.0/FILM_HZ
	if world.occluders != null:
		world._update_occluders(extra)
		world.occluders._process(extra)
	var positions := []
	for id in ids:
		var p: Vector3 = actors.rigs[id].global_position + Vector3.UP
		var uv: Vector2 = stage.camera.unproject_position(p) / root.get_visible_rect().size
		verify(uv.x > 0.1 and uv.x < 0.9 and uv.y > 0.1 and uv.y < 0.9,"actor outside safe frame",index)
		positions.append([roundi(uv.x*FILM_SIZE.x),roundi(uv.y*FILM_SIZE.y)])
	film_rows.append([index,current,frame,stage.camera_zoom,last_aim.x,last_aim.y,last_aim.z,
		gate_half_width * 2.0,positions,captain.player.current_animation,captain.player.current_animation_position])
	if index%50 == 0:
		print("FILM frame ",index," ",current," ",frame," ",last_aim)
	if not dry_run and (selected_frames.is_empty() or selected_frames.has(index)):
		root.disable_3d = false
		RenderingServer.render_loop_enabled = true
		await RenderingServer.frame_post_draw
		var shot := root.get_texture().get_image()
		var path := out.path_join("frame_%05d.png" % index)
		if shot == null or shot.get_size() != FILM_SIZE or shot.save_png(path) != OK:
			printerr("Cannot save frame ",path)
			quit(4)
			return
		saved_frames.append(index)
		RenderingServer.render_loop_enabled = false
		if not selected_frames.is_empty() or film == "bridge" and frame+film_stride >= CLIP_END:
			root.disable_3d = true
	await process_frame

func release_scene() -> void:
	game.queue_free()
	await frames(8)
	var sound := root.get_node_or_null("Sound")
	if sound != null:
		sound.queue_free()
		# Fixed simulation frames can run faster than the audio driver.
		# Let it return its actual Ogg playback buffers after the last stop.
		var drain := Time.get_ticks_msec() + 300
		while Time.get_ticks_msec() < drain:
			await process_frame
