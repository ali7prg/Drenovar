extends SceneTree
## Build 1035 «туман как в Viking Rise» (fog-cloud-1035): the fog over unexplored forest is a deck of soft,
## bright, billowing clouds (sunlit cream tops, cool blue-grey hollows) that thins into translucent wisps
## over the last 10–20 m before explored ground, casts faint cloud shadows there, drifts and churns slowly.
## Offline (main.tscn, fixture states through a stub transport, no server), like qa_river_1035.
##
##  checks (headless; CPU mirror of the shader's coverage profile, ForestFog.coverage_range):
##   godot --headless --path godot/project --fixed-fps 30 -s qa_fog_1035.gd [-- --report=<file.json>]
##   A. coverage follows the state grid: explored cells clear, including all four corners along the edge,
##      unexplored centres covered (≥ 0.35 next to explored ground, ≥ 0.9 from 12 m
##      in); the world's own fog_cleared_at() equals the bits;
##   B. a reveal runs, finishes (reveal_finished, settled state) and ends clear in the opened cells;
##   C. the receivers: trees deep in fog are culled, every kept tree stands within the fog band;
##   D. reduced motion: every animated fog uniform is 0 and reveals snap;
##   E. no hard edge: the coverage ramp across an edge spans ≥ 8 m (0.1 → 0.9).
##  rendered checks (the shader itself through its debug view; A and E on screen, D by pixels):
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot/project --rendering-driver opengl3 \
##     --fixed-fps 30 -s qa_fog_1035.gd -- --render-checks [--report=<file.json>]
##  stills (1920 wide, the game camera; the same cameras on the code before this build):
##   ... -s qa_fog_1035.gd -- --out=<dir> [--shots=a,b]
##  perf (rendered; software rasterizer numbers are relative only): ... -- --perf --report=<file.json>

const ForestFog = preload("res://src/forest_rescue/world/forest_fog.gd")
const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const FPS := 30.0
const PERF_FRAMES := 16
const FILL_TYPES := ["RES-01", "RES-04", "MIL-01", "ECO-04", "ECO-01", "MIL-02", "MIL-03", "RES-02", "RES-03",
	"RES-05", "ECO-03", "SUP-01", "SUP-02", "SUP-04", "SUP-05", "MIL-04", "MIL-05"]
const WET_PLOTS := ["v1-16", "v1-32", "v1-35"]
## The disc a reveal opens in the «site02» state (west of the explored grove) and its camera.
const REVEAL_AT := Vector2(-84.0, 62.0)
const REVEAL_RADIUS := 12.0

## Stills: [state, target, zoom]. The same cameras before and after.
const VIEWS := {
	"prologue_z70": ["prologue", Vector3(-24, 0, -44), 70.0],
	"prologue_corridor_z40": ["prologue", Vector3(-10, 0, -66), 40.0],
	"prologue_corner_z40": ["prologue", Vector3(-58, 0, -58), 40.0],
	"site02_z84": ["site02", Vector3(-64, 0, -6), 84.0],
	"site02_edge_z40": ["site02", Vector3(-86, 0, 54), 40.0],
	"site02_edge_z24": ["site02", Vector3(-92, 0, 46), 24.0],
	"site02_north_z46": ["site02", Vector3(-70, 0, -84), 46.0],
	"hall5_overview_z112": ["hall5", Vector3(-6, 0, -4), 112.0],
	"hall5_corner_z60": ["hall5", Vector3(-96, 0, -96), 60.0],
	"locked_town_z70": ["locked", Vector3(5, 0, -4), 70.0],
	"locked_overview_z112": ["locked", Vector3(-6, 0, -4), 112.0],
	"locked_edge_z40": ["locked", Vector3(-48, 0, -58), 40.0],
}

class StubHost extends Node:
	var main: Node
	var busy := false
	var replies: Array = []
	func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
		return replies.pop_front() if not replies.is_empty() else {"error":"Сервер недоступен"}
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass

var game: Node
var forest: Node
var world: Node
var clock := 0.0
var checks := 0
var failures: Array[String] = []
var out := ""
var pick: PackedStringArray = []
var report_path := ""
var report := {}
var current_key := ""


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--shots="):
			pick = arg.trim_prefix("--shots=").split(",")
		elif arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
	call_deferred("run")


func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		printerr("QA_FOG FAIL: ", detail)


func note(text: String) -> void:
	print(text)


func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))


func frames(count: int) -> void:
	for i in count:
		clock += 1000.0 / FPS
		if forest != null:
			forest.client.manual_clock_ms = clock
		await process_frame


# ------------------------------------------------------------------ states
func city_for(hall: int, layout: String) -> Dictionary:
	var city: Dictionary = fixture("site01_escort_walking").city.duplicate(true)
	var buildings: Array = [{"id": "building-v1-0", "type": "ECO-05", "plotId": "v1-0", "level": hall}]
	var cleared: Array = ["v1-0"]
	if layout == "fixture":
		for entry in [["v1-1", "RES-01"], ["v1-2", "RES-04"], ["v1-3", "MIL-01"]]:
			buildings.append({"id": "building-" + entry[0], "type": entry[1], "plotId": entry[0], "level": 1})
			cleared.append(entry[0])
	else:
		var n := 0
		for plot in game.data.plots:
			if plot.id == "v1-0" or plot.id in WET_PLOTS:
				continue
			var type: String = "SUP-03" if plot.id == "v1-15" else FILL_TYPES[n % FILL_TYPES.size()]
			n += 1
			buildings.append({"id": "building-" + plot.id, "type": type, "plotId": plot.id,
				"level": hall if type == "SUP-03" else clampi(1 + n % 3, 1, hall)})
			cleared.append(plot.id)
	city.buildings = buildings
	city.kingdom.clearedPlots = cleared
	city.progress.felled = []
	var spot := Vector2(0, 45)
	city.military.garrison = {"id": "garrison-terrace", "x": spot.x, "z": spot.y, "halfWidth": 14, "halfDepth": 11,
		"elevation": float(game.stage.raw_city_height(spot.x, spot.y)) + 0.65}
	return city


## Hall V, the forest explored, the squad at home, every site done (qa_trees_1035 «hall5»).
func hall5_state() -> Dictionary:
	var st: Dictionary = fixture("site01_escort_walking")
	st.city = city_for(5, "all")
	var adv: Dictionary = st.adventure
	adv.escort = null
	adv.squad.erase("move")
	adv.horse.erase("move")
	adv.squad.busy = null
	adv.squad.node = "lf_home_reception"
	adv.squad.position = {"x": -8.0, "y": 6.783, "z": -52.0}
	adv.horse.node = "lf_home_reception"
	var bits := PackedByteArray()
	bits.resize(392)
	bits.fill(255)
	adv.fog.visibleBase64 = Marshalls.raw_to_base64(bits)
	adv.fog.revision = 9100
	var pois: Array = []
	for poi in fixture("boss_unlocked").adventure.pois:
		if String(poi.get("kind", "")) == "site":
			poi.discovered = true
			poi.available = true
			poi.cagePose = "open"
			if poi.get("guardian") is Dictionary:
				poi.guardian.state = "defeated"
			for person in poi.get("captives", []):
				person.state = "home"
		pois.append(poi)
	adv.pois = pois
	st.armies = []
	return st


func state_named(key: String) -> Dictionary:
	match key:
		"prologue":
			return fixture("prologue")
		"site02":
			return fixture("site02_rune_1of3")
		"locked":
			return fixture("locked_hall2")
		"hall5":
			return hall5_state()
	return {}


## site02 with one more disc opened (the reveal's target state).
func site02_opened() -> Dictionary:
	var st := fixture("site02_rune_1of3")
	var bits := Marshalls.base64_to_raw(String(st.adventure.fog.visibleBase64))
	ForestFog.stamp_disc(bits, REVEAL_AT, REVEAL_RADIUS)
	st.adventure.fog.visibleBase64 = Marshalls.raw_to_base64(bits)
	st.adventure.fog.revision = int(st.adventure.fog.get("revision", 0)) + 1
	return st


func apply(st: Dictionary, finish := true) -> void:
	game.close_modal()
	if forest != null:
		forest.actors.on_stage_changed()
		forest.actors.first_state = true
		forest.client.adv = {}
		forest.client.primed = false
		clock = float(st.adventure.serverTime)
		forest.client.manual_clock_ms = clock
	game.showing_cached_state = true
	game.accept(st)
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	await frames(4)
	if world != null and world.fog != null:
		for i in 240:
			if not world.fog.target_pending():
				break
			await frames(1)
		check(not world.fog.target_pending(), "the fog projection is ready")
	if finish and world != null and world.fog != null:
		world.fog.finish_now()
	await frames(2)


func use_state(key: String) -> void:
	if key == current_key:
		return
	current_key = key
	await apply(state_named(key))


func look(target: Vector3, zoom: float) -> void:
	game.stage.target = target
	game.stage.zoom = zoom
	game.stage.update_camera(0, true)


func settle(count: int) -> void:
	root.disable_3d = true
	await frames(count)
	root.disable_3d = false
	await frames(2)
	root.disable_3d = true


func grab() -> Image:
	root.disable_3d = false
	await process_frame
	for key in ["connection_badge", "link_hint"]:
		var badge: Variant = game.get(key)
		if badge is CanvasItem and is_instance_valid(badge):
			(badge as CanvasItem).visible = false
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	root.disable_3d = true
	return image


func shoot(name: String) -> void:
	var image := await grab()
	var path := out.path_join(name + ".png")
	image.save_png(path)
	note("SHOT " + path)


func hide_hud() -> Array:
	var layers: Array = []
	for layer: CanvasLayer in game.find_children("*", "CanvasLayer", true, false):
		if layer.visible:
			layers.append(layer)
			layer.visible = false
	return layers


func wanted(name: String) -> bool:
	if pick.is_empty():
		return true
	for item in pick:
		if name.begins_with(item):
			return true
	return false


# ------------------------------------------------------------------ stills
func shots() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var hidden := hide_hud()
	for name in VIEWS:
		if not wanted(name):
			continue
		var v: Array = VIEWS[name]
		await use_state(v[0])
		look(v[1], v[2])
		await settle(16)
		await shoot(name)
	if wanted("reveal"):
		await reveal_shots()
	if wanted("drift"):
		await drift_shots()
	for layer: CanvasLayer in hidden:
		layer.visible = true


## The clouds parting over a new disc: frames at reveal progress 0, 0.2 … 1 (the reveal clock held).
func reveal_shots() -> void:
	current_key = ""
	await apply(fixture("site02_rune_1of3"))
	look(Vector3(REVEAL_AT.x + 2.0, 0.0, REVEAL_AT.y - 2.0), 40.0)
	await settle(12)
	# the gameplay layer would fly the camera to the opened disc: held still for the frames
	forest.process_mode = Node.PROCESS_MODE_DISABLED
	await apply(site02_opened(), false)
	var fog: Node = world.fog
	fog.set_process(false)
	for step in 6:
		fog.reveal_t = step / 5.0
		fog.revealing = step < 5
		fog._push_reveal()
		look(Vector3(REVEAL_AT.x + 2.0, 0.0, REVEAL_AT.y - 2.0), 40.0)
		await settle(3)
		await shoot("reveal_%d" % step)
		if OS.get_cmdline_user_args().has("--reveal-debug"):
			debug_view(true)
			await settle(2)
			await shoot("reveal_%d_debug" % step)
			debug_view(false)
	fog.reveal_t = 1.0
	fog.revealing = true
	fog._process(0.0)
	forest.process_mode = Node.PROCESS_MODE_INHERIT
	current_key = ""


## The deck drifting: four frames one second apart (fixed 30 fps clock), same camera.
func drift_shots() -> void:
	await use_state("prologue")
	look(Vector3(-58, 0, -58), 40.0)
	await settle(16)
	for k in 4:
		await shoot("drift_%ds" % k)
		root.disable_3d = true
		await frames(int(FPS) - 1)


# ------------------------------------------------------------------ perf
func measure(name: String, target: Vector3, zoom: float) -> Dictionary:
	look(target, zoom)
	root.disable_3d = false
	await frames(6)
	var times := PackedFloat32Array()
	var draws := PackedInt32Array()
	var prims := PackedInt32Array()
	var last := Time.get_ticks_usec()
	for i in PERF_FRAMES:
		var a := TAU * i / float(PERF_FRAMES)
		game.stage.target = target + Vector3(sin(a) * 3.0, 0.0, cos(a) * 2.0)
		game.stage.update_camera(0.0, true)
		await frames(1)
		var now := Time.get_ticks_usec()
		times.append((now - last) / 1000.0)
		last = now
		draws.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		prims.append(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME))
	times.sort()
	draws.sort()
	prims.sort()
	var row := {"scenario": name, "zoom": zoom, "frameMsMedian": snappedf(times[times.size() / 2], 0.1),
		"frameMsP90": snappedf(times[int(times.size() * 0.9)], 0.1), "drawCallsMedian": draws[draws.size() / 2],
		"primitivesMedian": prims[prims.size() / 2],
		"videoMemMiB": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)}
	root.disable_3d = true
	note("PERF " + JSON.stringify(row))
	return row


func perf_run() -> void:
	var hidden := hide_hud()
	var rows: Array = []
	await use_state("prologue")
	rows.append(await measure("early_fogged_z70", Vector3(-24, 0, -44), 70.0))
	# the same view with the fog's «light» quality (a PC on «light»; no effect on code without it)
	for material: ShaderMaterial in world.fog.materials:
		material.set_shader_parameter("quality", 0)
	rows.append(await measure("early_fogged_z70_light", Vector3(-24, 0, -44), 70.0))
	for material: ShaderMaterial in world.fog.materials:
		material.set_shader_parameter("quality", 1)
	await use_state("hall5")
	rows.append(await measure("hall5_overview_z112", Vector3(-6, 0, -4), 112.0))
	# a reveal held in progress (reveal_t 0.5, the curl at its peak)
	current_key = ""
	await apply(fixture("site02_rune_1of3"))
	await apply(site02_opened(), false)
	var fog: Node = world.fog
	fog.set_process(false)
	fog.reveal_t = 0.5
	fog.revealing = true
	fog._push_reveal()
	rows.append(await measure("reveal_mid_z40", Vector3(REVEAL_AT.x + 2.0, 0.0, REVEAL_AT.y - 2.0), 40.0))
	fog.reveal_t = 1.0
	fog._process(0.0)
	current_key = ""
	report.perf = rows
	for layer: CanvasLayer in hidden:
		layer.visible = true


# ------------------------------------------------------------------ checks (CPU mirror)
func cell_center(column: int, row: int) -> Vector2:
	return Vector2(ForestFog.ORIGIN + (column + 0.5) * ForestFog.CELL, ForestFog.ORIGIN + (row + 0.5) * ForestFog.CELL)


func headless_checks() -> void:
	var fog: Node = world.fog
	var mirror: bool = fog.has_method("coverage_range")
	check(mirror, "ForestFog.coverage_range (CPU mirror of the shader's coverage) exists")
	# A. coverage follows the grid
	for key in ["prologue", "site02", "locked", "hall5"]:
		current_key = ""
		await use_state(key)
		var bits: PackedByteArray = world.displayed_bits
		check(bits.size() == ForestFog.BYTES, "%s: displayed bits" % key)
		var terrain: PackedByteArray = fog.target_bits
		var unexpected := 0
		for i in bits.size():
			var protected_byte: int = world._trail_guard[i] if not world._trail_guard.is_empty() else 255
			if (bits[i] & ~terrain[i]) or ((terrain[i] & ~bits[i]) & protected_byte):
				unexpected += 1
		check(unexpected == 0, "%s: all discovered ground is clear and hidden trails and tasks stay covered" % key)
		if key in ["locked", "prologue"]:
			check(bits == terrain, "%s: no landscape infill before discovery" % key)
		var stats := {"clear_inner": 0, "clear_edge": 0, "fog_edge": 0, "fog_deep": 0, "bad": 0, "cleared_at_mismatch": 0}
		var worst := {"clear_inner": 0.0, "clear_edge": 0.0, "fog_edge": 1.0, "fog_deep": 1.0}
		for row in ForestFog.ROWS:
			for column in ForestFog.COLUMNS:
				var c := cell_center(column, row)
				var open := ForestFog.bit(bits, column, row)
				if world.fog_cleared_at(c.x, c.y) != open:
					stats.cleared_at_mismatch += 1
				if not mirror:
					continue
				var d: float = fog.sdf_at(c.x, c.y)
				var cover: Vector3 = fog.coverage_range(c.x, c.y)   # least / middle / most the wisps allow
				if ForestFog.bit(terrain, column, row):
					var cls := "clear_inner" if d >= 8.0 else "clear_edge"
					stats[cls] += 1
					var high := cover.z
					if d <= ForestFog.CELL * 0.5:
						for dx in [-1.99, 1.99]:
							for dz in [-1.99, 1.99]:
								high = maxf(high, fog.coverage_range(c.x + dx, c.y + dz).z)
					worst[cls] = maxf(worst[cls], high)
					if high > 0.001:
						stats.bad += 1
				else:
					var cls := "fog_deep" if d <= -12.0 else "fog_edge"
					stats[cls] += 1
					var low := cover.x
					worst[cls] = minf(worst[cls], low)
					if (cls == "fog_deep" and low < 0.9) or (cls == "fog_edge" and low < 0.35):
						stats.bad += 1
		note("COVER %s %s worst %s" % [key, JSON.stringify(stats), JSON.stringify(worst)])
		report["cover_" + key] = {"stats": stats, "worst": worst}
		check(stats.cleared_at_mismatch == 0, "%s: fog_cleared_at() follows the bits (%d cells differ)" % [key, stats.cleared_at_mismatch])
		if mirror:
			check(stats.bad == 0, "%s: coverage at cell centres and explored corners follows the grid (%d cells off: %s)" % [key, stats.bad, JSON.stringify(worst)])
	var guard := PackedByteArray()
	guard.resize(ForestFog.BYTES)
	var pocket := PackedByteArray()
	pocket.resize(ForestFog.BYTES)
	for row in range(44, 52):
		for col in range(44, 52):
			if not (row == 47 and col in [47, 48]):
				ForestFog.set_bit(pocket, col, row)
	var interior := ForestFog.scenery_gaps(pocket, guard)
	check(ForestFog.count_bits(interior) == 2 and ForestFog.bit(interior, 47, 47) and ForestFog.bit(interior, 48, 47),
		"two unreachable landscape cells between passes leave no detached cloud")
	ForestFog.set_bit(guard, 47, 47)
	check(ForestFog.count_bits(ForestFog.scenery_gaps(pocket, guard)) == 0,
		"a hidden path keeps its buffer even in a small pocket")
	check(not ForestFog.bit(pocket, 47, 47), "the filter never writes back to exploration")
	check(is_zero_approx(fog.dim_strength), "a saved journey stays bright when the party goes home")
	current_key = ""
	await apply(fixture("locked_hall2"))
	var restored := site02_opened()
	restored.adventure.intro = {"status":"acknowledged"}
	await apply(restored, false)
	check(not fog.revealing and fog.reveal_t == 1.0, "a saved campaign restores without replaying discoveries")
	var bits_a: PackedByteArray = fog.target_bits.duplicate()
	ForestFog.stamp_disc(bits_a, Vector2(90, 90), 10.0)
	fog.set_target(bits_a, world.anchor_bits, true)
	while fog.target_pending():
		await frames(1)
	var bits_b := bits_a.duplicate()
	ForestFog.stamp_disc(bits_b, Vector2(100, 90), 10.0)
	fog.set_target(bits_b, world.anchor_bits, true)
	while fog.target_pending():
		await frames(1)
	var old_index := ((ForestFog.GRID_OFFSET + 50) * ForestFog.GRID + ForestFog.GRID_OFFSET + 50) * 4
	var pairs: PackedByteArray = fog.state_image.get_data()
	check(fog.revealing and pairs[old_index] > 127 and pairs[old_index] == pairs[old_index + 1],
		"the next checkpoint cannot restart a cloud on the last one")
	var bits_c := bits_b.duplicate()
	ForestFog.stamp_disc(bits_c, Vector2(74, 90), 10.0)
	fog.set_target(bits_c, world.anchor_bits, true)
	fog.finish_now()
	while fog.target_pending():
		await frames(1)
	check(not fog.revealing and fog.reveal_t == 1.0, "finishing a pending reveal is final")
	# E. the edge ramp: along the line from the town across the prologue's west edge (x = -56 … -80, z = 0)
	current_key = ""
	await use_state("prologue")
	if mirror:
		var x01 := INF
		var x09 := INF
		var x := -50.0
		while x >= -90.0:
			var cv: float = fog.coverage_range(x, 0.0).y
			if cv >= 0.1 and x01 == INF:
				x01 = x
			if cv >= 0.9 and x09 == INF:
				x09 = x
			x -= 0.25
		var band := absf(x01 - x09)
		note("EDGE ramp 0.1 at x=%.2f, 0.9 at x=%.2f: band %.2f m" % [x01, x09, band])
		report.edge_band_m = band
		check(band >= 8.0 and band <= 22.0, "the coverage ramp across the edge spans 8–22 m (%.2f m)" % band)
	# C. receivers cull deep-fog trees
	var canopy: Node = world.canopy
	var kept_deep := 0
	var kept := 0
	var culled_seen := 0
	var deepest_kept := 0.0
	for cell in canopy.cell_buffers:
		var shown: Dictionary = canopy.visible_buffers(cell)
		for mesh_index in shown:
			var buffer: PackedFloat32Array = shown[mesh_index]
			for i in buffer.size() / 16:
				var bx := buffer[i * 16 + 3]
				var bz := buffer[i * 16 + 11]
				var d: float = fog.sdf_at(bx, bz)
				kept += 1
				deepest_kept = minf(deepest_kept, d)
				if mirror and fog.coverage_range(bx, bz).x >= 0.995:
					kept_deep += 1
	culled_seen = canopy.culled
	note("CULL prologue: kept %d, culled %d, deepest kept sdf %.2f m, kept under opaque fog %d" % [kept, culled_seen, deepest_kept, kept_deep])
	report.cull = {"kept": kept, "culled": culled_seen, "deepest_kept": deepest_kept, "kept_under_opaque": kept_deep}
	check(culled_seen > 1000, "deep-fog trees are culled (%d)" % culled_seen)
	check(deepest_kept >= -float(world.FOG_BAND) - 0.01, "no tree kept deeper than the fog band (%.2f m)" % deepest_kept)
	# B. a reveal runs and ends clear
	current_key = ""
	await apply(fixture("site02_rune_1of3"))
	var finished := [false]
	var on_finished := func() -> void: finished[0] = true
	fog.reveal_finished.connect(on_finished)
	await apply(site02_opened(), false)
	var started := clock
	check(fog.revealing, "a new disc starts a reveal")
	var mid_cover := -1.0
	for i in 200:
		if finished[0]:
			break
		await frames(1)
		if mirror and mid_cover < 0.0 and fog.reveal_t >= 0.5:
			mid_cover = fog.coverage_range(REVEAL_AT.x, REVEAL_AT.y).y
	fog.reveal_finished.disconnect(on_finished)
	var took := (clock - started) / 1000.0
	note("REVEAL finished=%s after %.2f s, reveal_t %.2f, mid coverage at the disc %.2f" % [str(finished[0]), took, fog.reveal_t, mid_cover])
	report.reveal = {"finished": finished[0], "seconds": took}
	check(finished[0] and not fog.revealing and fog.reveal_t >= 1.0, "the reveal finishes")
	check(took <= ForestFog.REVEAL_SECONDS + 0.5, "the reveal takes about %.1f s (%.2f s)" % [ForestFog.REVEAL_SECONDS, took])
	var data: PackedByteArray = fog.state_image.get_data()
	var unsettled := 0
	for o in range(0, data.size(), 4):
		if data[o] != data[o + 1] or data[o + 2] != data[o + 3]:
			unsettled += 1
	check(unsettled == 0, "the state settles after the reveal (%d texels)" % unsettled)
	if mirror:
		var centre_cover: float = fog.coverage_range(REVEAL_AT.x, REVEAL_AT.y).z
		check(centre_cover <= 0.001, "the opened disc ends clear (%.3f)" % centre_cover)
	check(world.fog_cleared_at(REVEAL_AT.x, REVEAL_AT.y), "the opened disc is cleared for the world")
	# Follow the outside of a single exposed corner. No square cut in the cloud.
	var small := ForestFog.default_town_bits()
	ForestFog.set_bit(small, 50, 50)
	fog.set_target(small, world.anchor_bits, false)
	while fog.target_pending():
		await frames(1)
	check(fog.coverage_range(92.01, 92.01).z < 0.001 and fog.coverage_range(93.99, 93.99).x > 0.35,
		"the feather begins beyond the known corner and covers the next centre")
	# D. reduced motion
	world.set_reduced_motion(true)
	var still := true
	for material: ShaderMaterial in fog.materials:
		for uniform in ["drift_speed", "churn_speed"]:
			var v: Variant = material.get_shader_parameter(uniform)
			if v != null and float(v) != 0.0:
				still = false
	for material: ShaderMaterial in fog.receivers:
		var v: Variant = material.get_shader_parameter("fog_drift_speed")
		if v != null and float(v) != 0.0:
			still = false
	check(still, "reduced motion: drift and churn uniforms are 0")
	current_key = ""
	await apply(fixture("site02_rune_1of3"))
	await apply(site02_opened(), false)
	check(not fog.revealing and fog.reveal_t >= 1.0, "reduced motion: a reveal snaps")
	world.set_reduced_motion(false)
	check(float(fog.materials[0].get_shader_parameter("drift_speed")) > 0.0, "motion back on")


# ------------------------------------------------------------------ checks (rendered: the shader itself)
## The fog shader's debug view: its opacity in four saturated classes (blue < 0.1, red < 0.5, yellow < 0.9,
## green ≥ 0.9) so the tonemap cannot blur them; the forest's trees, landmarks and actors are hidden meanwhile
## (they would stand in front of the shell).
var _debug_hidden: Array = []

func debug_view(on: bool) -> void:
	for material: ShaderMaterial in world.fog.materials:
		material.set_shader_parameter("debug_view", 1 if on else 0)
	if on:
		for node in [world.canopy, world.landmarks, world.actors_root(), world.props_root()]:
			if node != null and node.visible:
				node.visible = false
				_debug_hidden.append(node)
	else:
		for node in _debug_hidden:
			node.visible = true
		_debug_hidden.clear()


## Pixel of a world point in a grabbed frame (the root texture is larger than the 2D content rect).
var frame_size := Vector2(1920, 885)

func screen_of(p: Vector3) -> Vector2:
	var camera: Camera3D = game.stage.camera
	return camera.unproject_position(p) * (frame_size / camera.get_viewport().get_visible_rect().size)


## Opacity class 0..3 of a debug-view pixel, −1 where the pixel is not the fog shell's.
func classes_at(image: Image, s: Vector2) -> int:
	if s.x < 1 or s.y < 1 or s.x >= image.get_width() - 1 or s.y >= image.get_height() - 1:
		return -1
	var c := image.get_pixelv(Vector2i(s))
	var hi := func(v: float) -> bool: return v > 0.6
	var lo := func(v: float) -> bool: return v < 0.3
	if lo.call(c.r) and lo.call(c.g) and hi.call(c.b):
		return 0
	if hi.call(c.r) and lo.call(c.g) and lo.call(c.b):
		return 1
	if hi.call(c.r) and hi.call(c.g) and lo.call(c.b):
		return 2
	if lo.call(c.r) and hi.call(c.g) and lo.call(c.b):
		return 3
	return -1


## Pixels (every 7th) that differ between two frames, counting only those looking at ground at least 4 m
## inside the fog (the river, the actors and the town animate by themselves).
func fog_pixels_changed(a: Image, b: Image) -> int:
	var camera: Camera3D = game.stage.camera
	var changed := 0
	for py in range(0, a.get_height(), 7):
		for px in range(0, a.get_width(), 7):
			var at := Vector2(px, py) * (camera.get_viewport().get_visible_rect().size / Vector2(a.get_size()))
			var origin := camera.project_ray_origin(at)
			var ray := camera.project_ray_normal(at)
			var p := origin + ray * ((0.0 - origin.y) / ray.y)
			for i in 3:
				p = origin + ray * ((float(world.height_at(p.x, p.z)) - origin.y) / ray.y)
			if world.fog.sdf_at(p.x, p.z) > -4.0:
				continue
			var ca := a.get_pixel(px, py)
			var cb := b.get_pixel(px, py)
			if maxf(absf(ca.r - cb.r), maxf(absf(ca.g - cb.g), absf(ca.b - cb.b))) > 2.0 / 255.0:
				changed += 1
	return changed


func render_checks() -> void:
	var hidden := hide_hud()
	var fog: Node = world.fog
	for spec in [["prologue", Vector3(-58, 0, -58), 70.0], ["site02", Vector3(-70, 0, 20), 84.0],
			["locked", Vector3(-48, 0, -58), 70.0]]:
		current_key = ""
		await use_state(spec[0])
		look(spec[1], spec[2])
		fog.set_reduced_motion(true)
		debug_view(true)
		await settle(6)
		var image := await grab()
		frame_size = Vector2(image.get_size())
		note("RENDER_VIEW %s image %s viewport %s target on screen %s" % [spec[0], str(image.get_size()),
			str(game.stage.camera.get_viewport().get_visible_rect().size), str(screen_of(spec[1]))])
		debug_view(false)
		var marked := image.duplicate()
		var bits: PackedByteArray = fog.target_bits
		var stats := {"clear_inner_bad": 0, "clear_edge_bad": 0, "fog_edge_bad": 0, "fog_deep_bad": 0, "sampled": 0}
		for row in ForestFog.ROWS:
			for column in ForestFog.COLUMNS:
				var c := cell_center(column, row)
				if maxf(absf(c.x), absf(c.y)) < 52.0:
					continue      # the town: no shell there
				var y: float = world.height_at(c.x, c.y)
				var at := screen_of(Vector3(c.x, y, c.y))
				var cls := classes_at(image, at)
				if at.x >= 2 and at.y >= 2 and at.x < marked.get_width() - 2 and at.y < marked.get_height() - 2:
					marked.fill_rect(Rect2i(Vector2i(at) - Vector2i(2, 2), Vector2i(5, 5)),
						Color(1, 1, 1) if ForestFog.bit(bits, column, row) else Color(0, 0, 0))
				if cls < 0:
					continue
				stats.sampled += 1
				var d: float = fog.sdf_at(c.x, c.y)
				var bad := ""
				if ForestFog.bit(bits, column, row):
					if d >= 8.0 and cls > 0:
						bad = "clear_inner_bad"
					elif d < 8.0 and cls > 0:
						bad = "clear_edge_bad"
				else:
					if d <= -12.0 and cls < 3:
						bad = "fog_deep_bad"
					elif d > -12.0 and cls < 1:
						bad = "fog_edge_bad"
				if not bad.is_empty():
					stats[bad] += 1
					if stats.get("cells", []).size() < 12:
						var cells: Array = stats.get("cells", [])
						cells.append([bad, snappedf(c.x, 0.1), snappedf(c.y, 0.1), snappedf(d, 0.1), cls])
						stats["cells"] = cells
		if not out.is_empty():
			marked.save_png(out.path_join("debug_%s.png" % spec[0]))
		note("RENDER_COVER %s %s" % [spec[0], JSON.stringify(stats)])
		report["render_cover_" + spec[0]] = stats
		check(stats.sampled > 100, "%s: cells sampled on screen (%d)" % [spec[0], stats.sampled])
		check(stats.clear_inner_bad == 0 and stats.clear_edge_bad == 0, "%s: explored cell centres clear on screen %s" % [spec[0], JSON.stringify(stats)])
		check(stats.fog_deep_bad == 0 and stats.fog_edge_bad == 0, "%s: unexplored cell centres covered on screen %s" % [spec[0], JSON.stringify(stats)])
		# E on screen: the ramp along the ground line z = 0 from the town west into the fog (prologue)
		if spec[0] == "prologue":
			look(Vector3(-62, 0, 0), 40.0)
			debug_view(true)
			await settle(6)
			var ramp := await grab()
			debug_view(false)
			if not out.is_empty():
				ramp.save_png(out.path_join("debug_ramp.png"))
			var firsts := {1: INF, 3: INF}
			var x := -51.0
			while x >= -90.0:
				var cls := classes_at(ramp, screen_of(Vector3(x, float(world.height_at(x, 0.0)), 0.0)))
				for k in [1, 3]:
					if cls >= k and firsts[k] == INF:
						firsts[k] = x
				x -= 0.25
			var band := absf(float(firsts[1]) - float(firsts[3]))
			note("RENDER_EDGE ramp ≥0.1 at x=%.2f, ≥0.9 at x=%.2f: band %.2f m" % [firsts[1], firsts[3], band])
			report.render_edge_band_m = band
			check(band >= 8.0, "on screen the edge ramp spans ≥ 8 m (%.2f m)" % band)
			# D by pixels: with reduced motion two frames 1 s apart are the same
			look(Vector3(-58, 0, -58), 40.0)
			await settle(6)
			var a := await grab()
			root.disable_3d = true
			await frames(int(FPS))
			var b := await grab()
			var differ := fog_pixels_changed(a, b)
			note("RENDER_STILL reduced motion: %d sampled pixels changed in 1 s" % differ)
			check(differ == 0, "reduced motion: the fog does not move (%d px)" % differ)
			fog.set_reduced_motion(false)
			await settle(2)
			var c1 := await grab()
			root.disable_3d = true
			await frames(int(FPS))
			var c2 := await grab()
			var moved := fog_pixels_changed(c1, c2)
			note("RENDER_DRIFT motion on: %d sampled pixels changed in 1 s" % moved)
			check(moved > 300, "the fog drifts with motion on (%d px)" % moved)
		fog.set_reduced_motion(false)
	for layer: CanvasLayer in hidden:
		layer.visible = true


# ------------------------------------------------------------------ the city without the adventure
## No adventure projected (the world layer never attaches): what the edges of the settlement look like.
func noadv_shots() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	var st: Dictionary = fixture("site01_escort_walking")
	st.erase("adventure")
	st.city = city_for(5, "all")
	st.armies = []
	game.showing_cached_state = true
	game.accept(st)
	game.close_modal()
	await frames(30)
	note("NOADV forest_world %s attach_state '%s'" % [str(game.stage.forest_world), str(game.stage.get("forest_attach_state"))])
	# build 1035: the edge clouds close the known land (src/fog/edge_clouds.gd), built on worker threads
	var edge: Node = null
	for i in 1800:
		edge = game.stage.get_node_or_null("EdgeClouds")
		if edge != null and edge.get("fog") != null and not bool(edge.get("building")):
			break
		await frames(1)
	var built := edge != null and edge.get("fog") != null
	check(game.stage.forest_world == null, "no adventure: no forest layer")
	check(built, "no adventure: the edge clouds are built")
	if built:
		var fog: Node = edge.fog
		check(fog.shells.size() == 1, "edge clouds: one shell (%d)" % fog.shells.size())
		check(fog.coverage_range(0.0, 0.0).z == 0.0 and fog.coverage_range(-100.0, 60.0).z == 0.0, "edge clouds: the known land is clear")
		check(fog.coverage_range(-140.0, -10.0).x >= 0.9 and fog.coverage_range(30.0, 139.0).x >= 0.9, "edge clouds: beyond ±129 m is cloud")
	var hidden := hide_hud()
	for spec in [["noadv_default_z70", Vector3(5, 0, -4), 70.0], ["noadv_overview_z112", Vector3(-6, 0, -4), 112.0],
			["noadv_edge_z60", Vector3(-70, 0, -60), 60.0], ["noadv_max_z120", Vector3(-147, 0, -118), 120.0]]:
		look(spec[1], spec[2])
		await settle(16)
		await shoot(spec[0])
	for layer: CanvasLayer in hidden:
		layer.visible = true


# ------------------------------------------------------------------ run
func run() -> void:
	root.size = Vector2i(1920, 1080)
	var started := Time.get_ticks_msec()
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.get("scene_loading") or not is_instance_valid(game.get("stage")):
		await process_frame
	root.disable_3d = true
	if OS.get_cmdline_user_args().has("--noadv"):
		await noadv_shots()
		await finish()
		return
	forest = await game.ensure_forest_game()
	var attached: bool = await forest.ensure_world(900000)
	check(attached, "world layer attached")
	world = game.stage.forest_world
	report.world_ready_ms = Time.get_ticks_msec() - started
	note("QA_FOG world layer ready in %d ms" % report.world_ready_ms)
	var stub := StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	await process_frame
	await use_state("prologue")
	for i in 600:
		var warming := false
		for id in forest.actors.rigs:
			warming = warming or String(id).begins_with("__warm")
		if not warming and i > 10:
			break
		await frames(1)
	var args := OS.get_cmdline_user_args()
	if args.has("--perf"):
		await perf_run()
	elif args.has("--render-checks"):
		await render_checks()
	elif not out.is_empty():
		if args.has("--no-shell"):
			for shell: Node3D in world.fog.shells:
				shell.visible = false
		if args.has("--no-receivers"):
			for material: ShaderMaterial in world.fog.receivers:
				material.set_shader_parameter("fog_enabled", false)
		if args.has("--light"):
			# the fog's «light» quality (a PC on «light»): one bank sample, no churn tap
			for material: ShaderMaterial in world.fog.materials:
				material.set_shader_parameter("quality", 0)
		await shots()
	else:
		await headless_checks()
	await finish()


func finish() -> void:
	report.checks = checks
	report.failures = failures
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		file.store_string(JSON.stringify(report, "  "))
	note("QA_FOG checks %d, failures %d" % [checks, failures.size()])
	for f in failures.slice(0, 40):
		note("  FAIL " + f)
	await preload("res://qa_scene_shutdown.gd").release(self, game)
	quit(1 if not failures.is_empty() else 0)
