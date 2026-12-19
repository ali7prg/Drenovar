extends SceneTree
## Build 1035 «деревья как в Viking Rise»: every tree of the game is one of the owner's three Tripo models
## (evergreen, oak, green leafy; src/trees/owner_trees.gd), the forest stands in groves with glades and
## meadows between them, no tree sways, and from Town Hall III no decor tree stands inside the wall.
## Offline (main.tscn, fixture states through a stub transport, no server), like qa_forest_wall_route_1035.
##
##  checks (headless):
##   godot --headless --path godot/project --fixed-fps 30 -s qa_trees_1035.gd [-- --report=<file.json>]
##   A. meshes: every tree instance of the forest layer, the 1021 city forest, the world map and the
##      felling copy uses one of the three owner meshes; no lf_env_* / forest60 tree mesh is drawn;
##   B. placement: no tree on water (river, lake, ponds), roads and trails, building plots / lots,
##      the drill yard, the forest glades and POIs; resource trees keep their ids and pick = render;
##   C. wall: at halls III, IV, V no tree (decor or server) stands inside the wall or within 1 m of it;
##      the forest-yard rule (yard_rule.gd, the server's own rule): choppable trees left per hall, level-1
##      trees, the nearest one to the hall at hall I, no gone tree offered or left as a stump, the
##      CLEARINGS empty from hall III; --yard measures the rule's margins and the residual (0);
##   D. no wind: tree vertices do not move between idle frames (shader code and the drawn transforms);
##   E. felling: topple_tree drops the same owner species and size as the tree that stood there;
##   F. density: trees per 100 m² outside the walls, groves (clusters) and their sizes.
##  perf (rendered, any driver; numbers from a software rasterizer are relative only):
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --path godot/project --rendering-driver opengl3 \
##     --fixed-fps 30 -s qa_trees_1035.gd -- --perf [--perf-world] --report=<file.json>
##  stills (1920×1080, the game camera):
##   ... -s qa_trees_1035.gd -- --out=<dir> [--only=hall,forest,close,fell,world]
##  impostor atlas (after a tree change; a rendering device: Vulkan, e.g. lavapipe):
##   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a godot --path godot/project --rendering-driver vulkan \
##     -s qa_trees_1035.gd -- --bake-only --ship-impostors
## The stills and perf modes run on the code before this build too (same cameras), for before/after.

const FIXTURES := "res://data/forest_rescue/game/fixtures/"
const OWNER_TREES := "res://src/trees/owner_trees.gd"
const ForestCanopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const FPS := 30.0
const FILL_TYPES := ["RES-01", "RES-04", "MIL-01", "ECO-04", "ECO-01", "MIL-02", "MIL-03", "RES-02", "RES-03",
	"RES-05", "ECO-03", "SUP-01", "SUP-02", "SUP-04", "SUP-05", "MIL-04", "MIL-05"]
## Close-up spots (x, z, zoom) of one tree per species, the same for the before and after runs.
## (x, z, zoom, tree height): an evergreen, an oak and a green leafy tree of owner_forest_plan.json.
const CLOSE := {"evergreen": [-68.5, 36.1, 14.5, 9.5], "oak": [-34.8, -64.5, 17.0, 7.8], "leafy": [-60.7, 2.8, 14.5, 9.6]}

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
var only: PackedStringArray = []
var perf := false
var pick: PackedStringArray = []     # --shots=a,b: only these stills
var report_path := ""                # --report=<file>: the JSON report (checks / census / perf)
var lines: Array[String] = []
var report := {}


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=").split(",")
		elif arg == "--perf":
			perf = true
		elif arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
		elif arg.begins_with("--shots="):
			pick = arg.trim_prefix("--shots=").split(",")
	call_deferred("run")


func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		printerr("QA_TREES FAIL: ", detail)


func note(text: String) -> void:
	print(text)
	lines.append(text)


func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))


func frames(count: int) -> void:
	for i in count:
		clock += 1000.0 / FPS
		if forest != null:
			forest.client.manual_clock_ms = clock
		await process_frame


func wanted(name: String) -> bool:
	if only.is_empty():
		return true
	for item in only:
		if name.begins_with(item):
			return true
	return false


# ------------------------------------------------------------------ states
## "fixture": the hall and the three starter buildings; "all": a building on every plot.
const DISTRICTS := {"south": Vector2(0, 45), "north": Vector2(4, -50), "west": Vector2(-45, 12)}

func city_for(hall: int, layout: String, district := "south") -> Dictionary:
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
			if plot.id == "v1-0":
				continue
			var type: String = "SUP-03" if plot.id == "v1-15" else FILL_TYPES[n % FILL_TYPES.size()]
			n += 1
			buildings.append({"id": "building-" + plot.id, "type": type, "plotId": plot.id,
				"level": hall if type == "SUP-03" else clampi(1 + n % 3, 1, hall)})
			cleared.append(plot.id)
	city.buildings = buildings
	city.kingdom.clearedPlots = cleared
	city.progress.felled = []
	var spot: Variant = DISTRICTS.get(district)
	city.military.garrison = null if spot == null else {"id": "garrison-terrace", "x": spot.x, "z": spot.y, "halfWidth": 14, "halfDepth": 11,
		"elevation": float(game.stage.raw_city_height(spot.x, spot.y)) + 0.65}
	return city


## The forest fully explored (every fog cell clear), the squad resting at home, every site done.
func state_for(city: Dictionary) -> Dictionary:
	var st: Dictionary = fixture("site01_escort_walking")
	st.city = city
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
	adv.fog.revision = 9000 + randi() % 999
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
	return st


func apply(st: Dictionary) -> void:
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
	if world != null and world.fog != null and world.fog.has_method("finish_now"):
		world.fog.finish_now()
	await frames(2)


func hall(level: int, layout: String) -> void:
	await apply(state_for(city_for(level, layout)))


func look(target: Vector3, zoom: float) -> void:
	game.stage.target = target
	game.stage.zoom = zoom
	game.stage.update_camera(0, true)


## Catch-up frames without the 3D pass (a software-rendered 1080p frame takes seconds), then drawn ones.
func settle(count: int) -> void:
	root.disable_3d = true
	await frames(count)
	root.disable_3d = false
	await frames(2)
	root.disable_3d = true


func shoot(name: String) -> void:
	if not pick.is_empty() and not pick.has(name):
		return
	root.disable_3d = false
	await process_frame
	for key in ["connection_badge", "link_hint"]:
		var badge: Variant = game.get(key)
		if badge is CanvasItem and is_instance_valid(badge):
			(badge as CanvasItem).visible = false
	await RenderingServer.frame_post_draw
	var path := out.path_join(name + ".png")
	root.get_texture().get_image().save_png(path)
	root.disable_3d = true
	note("SHOT " + path)


## The settlement edge seen like the reference: the camera's screen-up side of the yard (world −X−Z),
## the wall low in the frame and the groves beyond it.
func edge_view(level: int) -> Vector3:
	var walls = game.stage.walls
	var centre := Vector2(-5.0, 0.0)
	var reach := 31.0
	if walls.visible:
		centre = walls.center
		reach = walls.radius_at(centre.x - 30.0, centre.y - 30.0)
	var up := Vector2(-0.7071, -0.7071)
	var p := centre + up * (reach + 10.0) + Vector2(10.0, -8.0)
	return Vector3(p.x, 0.0, p.y)


# ------------------------------------------------------------------ stills
func shots() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	if wanted("hall"):
		for c in [[1, "fixture"], [3, "fixture"], [5, "all"]]:
			await hall(c[0], c[1])
			look(edge_view(c[0]), 66.0)
			await settle(20)
			await shoot("hall%d_edge" % c[0])
			# the whole settlement and its ring of groves
			look(Vector3(-6.0, 0.0, -4.0), 112.0)
			await settle(12)
			await shoot("hall%d_overview" % c[0])
	if wanted("norule") and ResourceLoader.exists(OWNER_TREES):
		# for comparison: the forest-yard rule off (every server tree drawn), same cameras
		var OwnerTrees = load(OWNER_TREES)
		for c in [[1, "fixture"], [3, "fixture"], [5, "all"]]:
			await hall(c[0], c[1])
			OwnerTrees.hide_resource_inside_wall = false
			OwnerTrees.thin_inner_meadows = false
			game.stage.build_forest(game.stage.forest_last_city, game.stage.forest_last_exclusions)
			look(edge_view(c[0]), 66.0)
			await settle(20)
			await shoot("hall%d_edge_norule" % c[0])
			OwnerTrees.hide_resource_inside_wall = true
			OwnerTrees.thin_inner_meadows = true
			game.stage.build_forest(game.stage.forest_last_city, game.stage.forest_last_exclusions)
	if wanted("forest"):
		await hall(3, "fixture")
		for spec in [["forest_glade01_z44", Vector3(-80, 0, -11), 44.0], ["forest_grove_z68", Vector3(-76, 0, 8), 68.0],
				["forest_south_z68", Vector3(58, 0, 90), 68.0], ["forest_east_z68", Vector3(90, 0, -36), 68.0]]:
			look(spec[1], spec[2])
			await settle(16)
			await shoot(spec[0])
	if wanted("close"):
		await hall(3, "fixture")
		var hidden := hide_hud()
		for species in CLOSE:
			var c: Array = CLOSE[species]
			# the tree's middle at the frame centre, the whole tree in view (no HUD over it)
			look(Vector3(c[0], float(world.height_at(c[0], c[1])) + float(c[3]) * 0.5, c[1]), c[2])
			await settle(12)
			await shoot("close_" + species)
		show_hud(hidden)
	if wanted("fell"):
		await felling_shots()
	if wanted("world") or wanted("cards"):
		await world_shots()


## The game's own HUD layers hidden for the close-ups and the felling (the trees in clear view).
func hide_hud() -> Array:
	var layers: Array = []
	for layer: CanvasLayer in game.find_children("*", "CanvasLayer", true, false):
		if layer.visible:
			layers.append(layer)
			layer.visible = false
	return layers


func show_hud(layers: Array) -> void:
	for layer: CanvasLayer in layers:
		layer.visible = true


## Resource trees standing on their own near the hall III town fall: an evergreen and an oak, eight frames
## each at the game camera (standing, the accelerating fall, the impact and bounce, lying, sinking).
const FELL_TIMES := [0.0, 0.55, 0.95, 1.25, 1.42, 1.58, 2.4, 3.6]

func felling_shots() -> void:
	await hall(3, "fixture")
	var hidden := hide_hud()
	for species in [0, 1]:
		var tree := fell_candidate(true, species)
		if tree.is_empty():
			note("FELL no candidate tree for species %d" % species)
			continue
		var trunk: Vector3 = game.stage.array_point(tree.p)
		var name: String = ["evergreen", "oak", "leafy"][species]
		var height := float(tree.get("owner_look", [0, 8.0])[1])
		note("FELL %s: tree %s %s at (%.1f, %.1f), %.1f m" % [name, tree.id, tree.name, trunk.x, trunk.z, height])
		look(trunk + Vector3(0.0, height * 0.3, 0.0), maxf(20.0, height * 2.6))
		await settle(10)
		await shoot("fell_%s_0_standing" % name)
		var works = game.stage.works
		works.seen_work[tree.id] = true
		var st: Dictionary = game.state.duplicate(true)
		st.serverTime = float(game.state.get("serverTime", 0.0)) + 1000.0
		st.city.progress.felled.append(tree.id)
		game.accept(st)
		var at := 0.0
		for i in range(1, FELL_TIMES.size()):
			var t: float = FELL_TIMES[i]
			await settle(maxi(0, int(round((t - at) * FPS)) - 2))
			at = t + 2.0 / FPS
			await shoot("fell_%s_%d_%03dms" % [name, i, int(t * 1000.0)])
		await frames(int(FPS * 3.0))
	show_hud(hidden)


## A standing resource tree in view of the town (outside the wall, not felled); alone: no other tree
## within 7 m (the topple reads clearly).
func fell_candidate(alone := false, species := -1) -> Dictionary:
	var best := {}
	var best_d := INF
	var walls = game.stage.walls
	var others: Array = forest_trees() if alone and world != null else []
	for tree in game.stage.selectable_trees:
		if tree.id in game.state.city.progress.felled:
			continue
		if species >= 0 and (int(tree.get("owner_look", [-1])[0]) != species or float(tree.get("owner_look", [0, 0.0])[1]) < 6.0):
			continue
		var p: Vector3 = game.stage.array_point(tree.p)
		if walls.visible and walls.inside(p.x, p.z, -6.0):
			continue
		var crowded := false
		for t in others:
			var d2 := Vector2(t[0] - p.x, t[1] - p.z).length_squared()
			if d2 > 0.01 and d2 < (72.0 if species == 1 else 49.0):
				crowded = true
				break
		if crowded:
			continue
		var d := Vector2(p.x, p.z).distance_to(Vector2(-40.0, -30.0))
		if d < best_d:
			best_d = d
			best = tree
	return best


func world_shots() -> void:
	await game.show_scene("world")
	await frames(30)
	var stage = game.stage
	var views := [["world_fit", stage.target, stage.zoom], ["world_z90", stage.target + Vector3(-20, 0, 10), 90.0],
		["world_z55", stage.target + Vector3(-30, 0, 20), 55.0]]
	for v in views:
		stage.target = v[1]
		stage.zoom = v[2]
		stage.update_camera(0, true)
		await settle(10)
		await shoot(v[0])
	await world_card_shots()
	await game.show_scene("city")
	await frames(10)


## The world map's far cards next to the near LOD of the same species, same light (the forest scenery
## hidden): one frame with the three pairs (LOD3 left, card right) and one without them (pixel mask).
func world_card_shots() -> void:
	var OwnerTrees = load(OWNER_TREES)
	var stage = game.stage
	var item: Dictionary = {}
	for e in game.data.environment:
		if e.id == "medium_pine" and absf(float(e.x) - 21.9) < 0.5 and absf(float(e.z) - 70.96) < 0.5:
			item = e
	if item.is_empty():
		return
	var base := Vector3(float(item.x), float(item.y), float(item.z))
	stage.scenery.visible = false
	var holder := Node3D.new()
	stage.add_child(holder)
	for species in 3:
		for kind in 2:
			var node := MeshInstance3D.new()
			if kind == 0:
				node.mesh = OwnerTrees.lods(species)[3]
				node.material_override = OwnerTrees.lit_material(species)
			else:
				node.mesh = OwnerTrees.card_mesh(species)
				node.material_override = OwnerTrees.card_material()
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(node)
			node.global_transform = OwnerTrees.transform_for(base.x + (species - 1) * 16.0 + (kind * 2 - 1) * 4.5, base.y, base.z, 0.6, 5.5)
	stage.target = base
	stage.zoom = 46.0
	stage.update_camera(0, true)
	var hidden := hide_hud()
	await settle(8)
	await shoot("world_cards_pairs")
	holder.visible = false
	await settle(4)
	await shoot("world_cards_bg")
	show_hud(hidden)
	holder.queue_free()
	stage.scenery.visible = true


## --yard: the margins of the forest-yard rule (src/trees/yard_rule.gd). For every layout (halls III–V,
## starter / all plots, troop district none / south / north / west) and every server tree the server keeps
## standing (woodland.js: not on a prepared plot, not blocked by a building or the district) whose SERVER
## spot lies inside the client's drawn wall or within 1 m outside it: its distance beyond the server's yard
## line (lairSight.outside) and beyond the district box. M must exceed every such distance of a tree outside
## the district box + M2; the residual (covered by the client wall, kept by the rule) must be 0.
func yard_run() -> void:
	var YardRule = load("res://src/trees/yard_rule.gd")
	var woods := {}
	for tree in game.data.woods:
		woods[tree.id] = tree
	var pairs: Array = []           # [outside, district distance, label] of the trees under the client wall
	var visible: Array = []         # the same of the drawn trees beyond the wall's cleared band
	var residual := 0
	var rows := {}
	for hall_level in [3, 4, 5]:
		for layout in ["fixture", "all"]:
			for district in ["none", "south", "north", "west"]:
				var city := city_for(hall_level, layout, district)
				await apply(state_for(city))
				var walls = game.stage.walls
				var ctx: Dictionary = YardRule.context(city, game.data, woods)
				var covered := 0
				var kept := 0
				var worst := -INF
				for tree in game.data.woods:
					var p := Vector2(float(tree.p[0]), float(tree.p[2]))
					if server_blocked(city, p, woods) or YardRule.is_meadow(String(tree.id)):
						continue
					if not walls.inside(p.x, p.y, -1.0):
						# a tree beyond the client wall's cleared band (8 m) is drawn: the rule should keep it
						if not walls.inside(p.x, p.y, -walls.BAND_OUTSIDE):
							visible.append([YardRule.outside(ctx.plan, p), district_distance(city, p), "hall%d_%s_%s" % [hall_level, layout, district]])
						continue
					covered += 1
					var o: float = YardRule.outside(ctx.plan, p)
					pairs.append([o, district_distance(city, p), "hall%d_%s_%s %s (%.1f, %.1f)" % [hall_level, layout, district, tree.id, p.x, p.y]])
					worst = maxf(worst, o)
					if not YardRule.in_yard(city, ctx.plan, int(ctx.level), p):
						kept += 1
				residual += kept
				var key := "hall%d_%s_%s" % [hall_level, layout, district]
				rows[key] = {"covered": covered, "kept": kept, "worstOutside": snappedf(worst, 0.01)}
				note("YARD %s: %d trees under the client wall (+1 m), worst beyond the yard line %.2f m, kept by the rule %d" % [key, covered, worst, kept])
	# the least M for each district margin M2 (0 = no district term)
	var table := {}
	for m2 in [0.0, 2.0, 4.0, 6.0, 8.0, 10.0, 12.0]:
		var need := -INF
		var at := ""
		for pr in pairs:
			if m2 > 0.0 and float(pr[1]) < m2:
				continue
			if float(pr[0]) > need:
				need = float(pr[0])
				at = String(pr[2])
		table[str(m2)] = [snappedf(need, 0.01), at]
		note("YARD with M2=%.0f the rule needs M > %.2f (worst: %s)" % [m2, need, at])
	# grid: residual (under the client wall, kept) and drawn trees the rule would take, per (M, M2)
	var grid := []
	for m2 in [0.0, 8.0, 10.0, 12.0, 14.0, 16.0]:
		for m in range(4, 17):
			var res := 0
			for pr in pairs:
				if not (float(pr[0]) < m or (m2 > 0.0 and float(pr[1]) < m2)):
					res += 1
			var lost := 0
			for v in visible:
				if float(v[0]) < m or (m2 > 0.0 and float(v[1]) < m2):
					lost += 1
			grid.append([m, m2, res, lost])
			if res == 0:
				note("YARD grid M=%d M2=%.0f: residual 0, drawn trees taken %d (over %d layouts)" % [m, m2, lost, rows.size()])
	report.yard = {"rows": rows, "needM": table, "grid": grid, "residual": residual, "M": YardRule.YARD_MARGIN, "M2": YardRule.DISTRICT_MARGIN}
	note("YARD with M=%.1f M2=%.1f the residual is %d" % [YardRule.YARD_MARGIN, YardRule.DISTRICT_MARGIN, residual])
	check(residual == 0, "forest-yard rule residual: %d trees under the client wall kept by the rule" % residual)


## woodland.js visibleForest's exclusions that matter here: a prepared plot (clearedPlots ±6.7, the district
## box, prepared sites ±6.5) or a building (district +1.7, a building plot ±7): the server never shows it.
func server_blocked(city: Dictionary, p: Vector2, woods: Dictionary) -> bool:
	var YardRule = load("res://src/trees/yard_rule.gd")
	for id in city.get("kingdom", {}).get("clearedPlots", []):
		var t: Vector2 = YardRule.plot_position(String(id), woods)
		if t != Vector2.INF and absf(t.x - p.x) < 6.7 and absf(t.y - p.y) < 6.7:
			return true
	for b in city.get("buildings", []):
		var q: Vector2 = YardRule.plot_position(String(b.plotId), woods)
		if q != Vector2.INF and absf(p.x - q.x) < 7.0 and absf(p.y - q.y) < 7.0:
			return true
	return YardRule.inside_district(city, p, 1.7)


## Metres beyond the district box (negative inside; INF without a district).
func district_distance(city: Dictionary, p: Vector2) -> float:
	var d: Variant = city.get("military", {}).get("garrison")
	if not d is Dictionary:
		return INF
	return maxf(absf(p.x - float(d.x)) - float(d.halfWidth), absf(p.y - float(d.z)) - float(d.halfDepth))


## Density / grove / inside-the-wall numbers only (runs on the code before this build too).
func census_run() -> void:
	report.census = {}
	for c in [[1, "fixture"], [3, "fixture"], [3, "all"], [5, "all"]]:
		await hall(c[0], c[1])
		var walls = game.stage.walls
		var trees := forest_trees()
		var resource := {}
		for tree in game.stage.selectable_trees:
			var p: Vector3 = game.stage.array_point(tree.p)
			resource["%.2f:%.2f" % [p.x, p.z]] = tree.id
		var inside_decor := 0
		var inside_resource := 0
		var near_town := 0
		for t in trees:
			if walls.visible and walls.inside(t[0], t[1], 0.0):
				if resource.has("%.2f:%.2f" % [t[0], t[1]]):
					inside_resource += 1
				else:
					inside_decor += 1
			if maxf(absf(t[0]), absf(t[1])) < 56.0:
				near_town += 1
		var row := {"trees": trees.size(), "treesInBaseSquare": near_town, "insideWallDecor": inside_decor,
			"insideWallResource": inside_resource, "pickable": game.stage.selectable_trees.size(), "density": density_stats(trees, walls)}
		report.census["hall%d_%s" % c] = row
		note("CENSUS hall%d_%s %s" % [c[0], c[1], JSON.stringify(row)])
		if ResourceLoader.exists(OWNER_TREES):
			# for comparison: the forest-yard rule off
			var OwnerTrees = load(OWNER_TREES)
			OwnerTrees.hide_resource_inside_wall = false
			OwnerTrees.thin_inner_meadows = false
			game.stage.build_forest(game.stage.forest_last_city, game.stage.forest_last_exclusions)
			var all_trees := forest_trees()
			var opt := {"trees": all_trees.size(), "pickable": game.stage.selectable_trees.size(), "density": density_stats(all_trees, walls)}
			report.census["hall%d_%s_norule" % c] = opt
			note("CENSUS hall%d_%s_norule %s" % [c[0], c[1], JSON.stringify(opt)])
			OwnerTrees.hide_resource_inside_wall = true
			OwnerTrees.thin_inner_meadows = true
			game.stage.build_forest(game.stage.forest_last_city, game.stage.forest_last_exclusions)


# ------------------------------------------------------------------ perf
const PERF_FRAMES := 8

func measure(name: String, target: Vector3, zoom: float) -> Dictionary:
	look(target, zoom)
	root.disable_3d = false
	await frames(6)
	var times := PackedFloat32Array()
	var draws := PackedInt32Array()
	var prims := PackedInt32Array()
	var last := Time.get_ticks_usec()
	for i in PERF_FRAMES:
		# a slow pan round the spot (the cull and LOD selection run as in play)
		var a := TAU * i / float(PERF_FRAMES)
		game.stage.target = target + Vector3(sin(a) * 6.0, 0.0, cos(a) * 4.0)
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
		"frameMsMax": snappedf(times[-1], 0.1), "drawCallsMedian": draws[draws.size() / 2],
		"primitivesMedian": prims[prims.size() / 2], "primitivesMax": prims[-1],
		"videoMemMiB": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1)}
	var stage = game.stage
	if stage.get("forest_world") != null and stage.map_name == "city":
		var snap: Dictionary = stage.forest_world.perf_snapshot()
		row.forest = {"instances": snap.instances, "trisEst": snap.tris_est, "lod0": snap.lod0, "lod1": snap.lod1,
			"lod2": snap.lod2, "batches": snap.batches}
	root.disable_3d = true
	note("PERF " + JSON.stringify(row))
	return row


func perf_run() -> void:
	var rows: Array = []
	var world_only := OS.get_cmdline_user_args().has("--perf-world")
	for c in ([] if world_only else [[1, "fixture"], [3, "fixture"], [5, "all"]]):
		await hall(c[0], c[1])
		rows.append(await measure("city_hall%d_edge_z66" % c[0], edge_view(c[0]), 66.0))
		rows.append(await measure("city_hall%d_town_z42" % c[0], Vector3(-6, 0, -6), 42.0))
		rows.append(await measure("city_hall%d_overview_z112" % c[0], Vector3(-6, 0, -4), 112.0))
	if not world_only:
		await hall(3, "fixture")
		rows.append(await measure("forest_glade01_z44", Vector3(-80, 0, -11), 44.0))
		rows.append(await measure("forest_grove_z68", Vector3(-76, 0, 8), 68.0))
		rows.append(await measure("forest_close_z26", Vector3(-80, 0, -11), 26.0))
	var started := Time.get_ticks_msec()
	await game.show_scene("world")
	var world_ms := Time.get_ticks_msec() - started
	await frames(20)
	var stage = game.stage
	var fit: Vector3 = stage.target
	var fit_zoom: float = stage.zoom
	rows.append(await measure("world_fit", fit, fit_zoom))
	rows.append(await measure("world_z90", fit + Vector3(-20, 0, 10), 90.0))
	rows.append(await measure("world_z55", fit + Vector3(-30, 0, 20), 55.0))
	report.perf = rows
	report.world_scene_load_ms = world_ms
	note("PERF world scene first load %d ms" % world_ms)
	await game.show_scene("city")


# ------------------------------------------------------------------ run
func run() -> void:
	# In the data checks the graphics device may still draw on a resource
	# upload with --disable-render-loop. Keep captures and bakes separate.
	if not RenderingServer.render_loop_enabled and DisplayServer.get_name() != "headless" \
			and out.is_empty() and not perf and not OS.get_cmdline_user_args().has("--bake-only"):
		RenderingServer.viewport_set_active(root.get_viewport_rid(), false)
		note("QA_TREES viewport inactive for the resource checks")
	root.size = Vector2i(1920, 1080)
	var started := Time.get_ticks_msec()
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.get("scene_loading") or not is_instance_valid(game.get("stage")):
		await process_frame
	report.city_ready_ms = Time.get_ticks_msec() - started
	root.disable_3d = true   # (the world layer builds faster without drawing 1080p frames)
	forest = await game.ensure_forest_game()
	var attached: bool = await forest.ensure_world(900000)
	check(attached, "world layer attached")
	world = game.stage.forest_world
	report.world_ready_ms = Time.get_ticks_msec() - started
	if world != null:
		report.world_setup_ms = world.setup_ms.duplicate()
	var impostor_script = load("res://src/forest_rescue/world/forest_impostors.gd")
	report.impostors = "%s %s" % [str(impostor_script.source), str(impostor_script.shipped_note)]
	note("QA_TREES city ready %d ms, world layer %d ms %s; impostors %s" % [report.city_ready_ms, report.world_ready_ms,
		str(report.get("world_setup_ms", {})), report.impostors])
	root.disable_3d = true
	if OS.get_cmdline_user_args().has("--bake-only"):
		# with -- --ship-impostors on a rendering device: the world layer's setup wrote the impostor atlas
		var Impostors = load("res://src/forest_rescue/world/forest_impostors.gd")
		note("QA_TREES impostors: source %s %s" % [str(Impostors.source), str(Impostors.shipped_note)])
		# load cost of the world map's scenery (a fresh world Landscape; build_world_scenery included)
		var world_stage: Node3D = load("res://src/landscape.gd").new()
		world_stage.set_active(false)
		root.add_child(world_stage)
		var t0 := Time.get_ticks_usec()
		var st: Dictionary = game.state.duplicate(true)
		await world_stage.setup(game.data, st, "world", {})
		note("QA_TREES world map setup %.0f ms, %d render batches" % [(Time.get_ticks_usec() - t0) / 1000.0, world_stage.render_batches.size()])
		world_stage.queue_free()
		await process_frame
		await finish()
		return
	var stub := StubHost.new()
	stub.main = game
	root.add_child(stub)
	forest.client.host = stub
	await process_frame
	await hall(3, "fixture")
	for i in 600:
		var warming := false
		for id in forest.actors.rigs:
			warming = warming or String(id).begins_with("__warm")
		if not warming and i > 10:
			break
		await frames(1)
	if OS.get_cmdline_user_args().has("--yard"):
		await yard_run()
	elif OS.get_cmdline_user_args().has("--census"):
		await census_run()
	elif perf:
		await perf_run()
	elif not out.is_empty():
		await shots()
	else:
		await run_checks()
	await finish()


const OLD_TREE_IDS := ["lf_env_golden_oak", "lf_env_dark_pine", "lf_env_birch", "lf_env_willow", "lf_env_hollow_oak", "deadtree", "forest60"]

func run_checks() -> void:
	if not ResourceLoader.exists(OWNER_TREES):
		check(false, "src/trees/owner_trees.gd missing (code before build 1035)")
		return
	var OwnerTrees = load(OWNER_TREES)
	check(OwnerTrees.available(), "owner tree assets present (assets/trees/owner)")
	check(world != null, "forest layer present")
	if world == null:
		return
	check_shaders()
	# ---- A + B + C per hall level and layout -------------------------------------------------
	var halls: Array = [[1, "fixture"], [2, "fixture"], [3, "fixture"], [3, "all"], [4, "all"], [5, "all"], [5, "fixture"]]
	report.halls = {}
	for c in halls:
		await hall(c[0], c[1])
		look(Vector3(-6, 0, -4), 68.0)
		await frames(3)
		var row := tree_census(OwnerTrees, "hall%d_%s" % c, int(c[0]))
		report.halls["hall%d_%s" % c] = row
	# ---- C'. the forest-yard rule: what is left to chop, level-1 trees, no gone tree anywhere ---------
	await rule_checks(OwnerTrees)
	# ---- D. no wind: drawn tree transforms stay put over idle frames --------------------------
	await hall(3, "fixture")
	look(Vector3(-76, 0, 8), 40.0)
	# Give actors and props one frame to enter the new view, then a full
	# occluder interval. A timer on a frame boundary can expire one tick later.
	await frames(ceili(FPS * world.occluders.UPDATE_SECONDS) + 2)
	check_idle_comparison()
	var fades := {}
	var before := canopy_snapshot(fades)
	check(not before.is_empty(), "no visible tree batches for the idle check")
	var stable := true
	for frame in 75:
		await frames(1)
		var current := canopy_snapshot(fades)
		check(before == current, "tree instance buffers changed at idle frame %d (%d vs %d batches)" % [frame + 1, before.size(), current.size()])
		stable = stable and before == current
	note("D idle: %d tree batches compared on each of 75 frames, stable: %s, verified faded trees: %d" % [before.size(), stable, fades.size()])
	# ---- E. felling ---------------------------------------------------------------------------
	await check_felling(OwnerTrees)
	# ---- A (1021 forest) + world map -----------------------------------------------------------
	await check_legacy_forest(OwnerTrees)
	await check_world_map(OwnerTrees)


## The forest-yard rule (src/trees/yard_rule.gd): per hall the choppable trees left (standing, offered),
## how many are level 1 (woodland.js treeDefinition: within 36 m of the origin), the nearest level-1 tree
## to the hall at hall I (the «Срубить дерево» quest); no meadow / yard-gone tree is drawn, offered or
## left as a stump; from hall III no drawn tree stands inside the wall or within 1 m of it; the three
## CLEARINGS read empty from hall III. Each layout's city and the client's gone ids go to the report
## (report.rule.dump) for the server comparison (godot/tools/qa-trees-1035-yard.mjs).
func rule_checks(OwnerTrees) -> void:
	var YardRule = load("res://src/trees/yard_rule.gd")
	var woods := {}
	for tree in game.data.woods:
		woods[tree.id] = tree
	report.rule = {"M": YardRule.YARD_MARGIN, "M2": YardRule.DISTRICT_MARGIN, "meadow": YardRule.meadow_ids().size(), "halls": {}, "dump": []}
	for c in [[1, "fixture", "south"], [2, "fixture", "south"], [3, "fixture", "south"], [3, "all", "north"], [4, "all", "west"],
			[5, "all", "south"], [5, "fixture", "none"]]:
		var city := city_for(c[0], c[1], c[2])
		await apply(state_for(city))
		var label := "hall%d_%s_%s" % c
		var stage = game.stage
		var walls = stage.walls
		var ctx: Dictionary = OwnerTrees.yard_context(city, game.data)
		var gone := []
		for tree in game.data.woods:
			if OwnerTrees.tree_gone(tree, ctx):
				gone.append(String(tree.id))
		gone.sort()
		var lines := []
		for line: PackedVector2Array in ctx.glades:
			var points := []
			for q: Vector2 in line:
				points.append({"x": q.x, "z": q.y})
			lines.append(points)
		var drawn_spots := {}
		report.rule.dump.append({"label": label, "city": city, "gone": gone, "glades": lines, "drawn": drawn_spots})
		var offered := {}
		for tree in stage.selectable_trees:
			offered[tree.id] = tree
		var bad_offer := 0
		for id in gone:
			if offered.has(id):
				bad_offer += 1
		check(bad_offer == 0, "%s: %d gone trees still offered" % [label, bad_offer])
		var hall_at := Vector2(-5, -5)
		var standing := 0
		var level1 := 0
		var nearest := ""
		var nearest_d := INF
		for id in offered:
			if id in city.progress.felled:
				continue
			standing += 1
			var t: Dictionary = woods[id]
			var spot: Vector2 = world.visual_pos[id]
			drawn_spots[id] = [spot.x, spot.y]
			check(spot.distance_to(YardRule.drawn_spot(t)) < 0.01, "%s: %s drawn outside its navigation slot at %s" % [label, id, spot])
			var sp := Vector2(float(t.p[0]), float(t.p[2]))
			if sp.length() <= 36.0:
				level1 += 1
				var drawn: Vector3 = stage.array_point(offered[id].p)
				var d := Vector2(drawn.x, drawn.z).distance_to(hall_at)
				if d < nearest_d:
					nearest_d = d
					nearest = "%s %s at (%.1f, %.1f), %.1f m from the hall" % [id, t.name, drawn.x, drawn.z, d]
		# drawn trees inside the wall (+1 m) from hall III: none at all
		var inside := 0
		if walls.visible and int(c[0]) >= 3:
			for t in forest_trees():
				if walls.inside(t[0], t[1], -1.0):
					inside += 1
			check(inside == 0, "%s: %d drawn trees inside the wall (+1 m)" % [label, inside])
		var clear_empty := []
		for grove in game.data.clearings:
			clear_empty.append(OwnerTrees.clearing_empty(grove, city, game.data, offered))
		if int(c[0]) >= 3:
			check(not clear_empty.has(false), "%s: a clearing still has trees from hall III %s" % [label, str(clear_empty)])
		if int(c[0]) <= 2:
			check(level1 > 0 and nearest_d < 40.0, "%s: a level-1 tree near the hall for the first quest (%s)" % [label, nearest])
		var row := {"gone": gone.size(), "standing": standing, "level1": level1, "nearestLevel1": nearest, "insideWall": inside,
			"clearingsEmpty": clear_empty}
		report.rule.halls[label] = row
		note("RULE %s: gone %d, choppable left %d (level 1: %d), drawn inside the wall %d, clearings empty %s%s" % [label, gone.size(),
			standing, level1, inside, str(clear_empty), ("; nearest level-1: " + nearest) if int(c[0]) == 1 else ""])
	# a gone tree the server let finish (felled while gone) leaves no stump; a meadow id is never drawn
	var city := city_for(3, "fixture", "south")
	var meadow_id: String = YardRule.meadow_ids().keys()[0]
	city.progress.felled = [meadow_id]
	await apply(state_for(city))
	var mt: Dictionary = woods[meadow_id]
	var mp := Vector2(float(mt.p[0]), float(mt.p[2]))
	var stumps := 0
	for cell in world.canopy.cell_buffers:
		var buffers: Dictionary = world.canopy.cell_buffers[cell]
		for mesh_index in buffers:
			if int(world.canopy.meshes[mesh_index].kind) != 2:
				continue
			var buffer: PackedFloat32Array = buffers[mesh_index]
			for n in buffer.size() / 16:
				if Vector2(buffer[n * 16 + 3], buffer[n * 16 + 11]).distance_to(mp) < 4.5:
					stumps += 1
	var visual: Vector3 = world.resource_tree_position(meadow_id)
	check(stumps == 0, "a felled meadow tree leaves no stump (%d near %s)" % [stumps, str(mp)])
	note("RULE felled meadow tree %s: stumps near it %d, offered %s" % [meadow_id, stumps, str(world.visual_pos.has(meadow_id))])
	check(not world.visual_pos.has(meadow_id), "a meadow tree is not offered")


## Shader sources: no wind / sway uniform and no TIME in any tree vertex stage.
func check_shaders() -> void:
	for path in ["res://src/forest_rescue/world/forest_painted.gdshaderinc", "res://src/forest_rescue/world/forest_impostor.gdshader",
			"res://src/trees/owner_tree.gdshader", "res://src/trees/owner_tree_card.gdshader", "res://src/forest.gdshader"]:
		var code := FileAccess.get_file_as_string(path)
		var start := code.find("void vertex()")
		var end := code.find("\n}", start)
		var vertex_code := code.substr(start, end - start) if start >= 0 else ""
		check(not vertex_code.contains("TIME"), "TIME in the vertex stage of " + path)
		for word in ["vertex_wind", "wind_strength", "branch_amp", "uniform float sway"]:
			check(not code.contains(word), "%s still declares %s" % [path, word])
	var kit := FileAccess.get_file_as_string("res://src/forest_rescue/world/forest_kit.gd")
	check(not kit.contains("wind_enabled"), "ForestKit.wind_enabled removed")


## Tree instances of the forest layer: [x, z, height, mesh key].
func forest_trees() -> Array:
	var out: Array = []
	var canopy = world.canopy
	for cell in canopy.cell_buffers:
		var buffers: Dictionary = canopy.cell_buffers[cell]
		for mesh_index in buffers:
			var spec: Dictionary = canopy.meshes[mesh_index]
			if int(spec.kind) != 0:
				continue
			var buffer: PackedFloat32Array = buffers[mesh_index]
			for n in buffer.size() / 16:
				var o := n * 16
				var scale := Vector3(buffer[o], buffer[o + 4], buffer[o + 8]).length()
				out.append([buffer[o + 3], buffer[o + 11], scale, String(spec.key), float(spec.radius) * scale])
	return out


## An occluding tree is drawn as a separate translucent mesh. ForestCanopy hides
## its ordinary instance with CUSTOM.r until ForestOccluders releases the copy.
## Check the live ID and exact transform before normalising that single flag.
## Impostors use another layout, so compare their entire buffers verbatim.
func idle_bytes(buffer: PackedFloat32Array, mesh: int, faded: Dictionary, seen: Dictionary) -> PackedByteArray:
	if mesh == ForestCanopy.IMPOSTOR_KEY.x:
		return buffer.to_byte_array()
	for o in range(0, buffer.size(), ForestCanopy.STRIDE):
		var at := Vector2(buffer[o + 3], buffer[o + 11])
		var cell := ForestCanopy.cell_of(at.x, at.y)
		var id := "%d:%d:%.2f:%.2f" % [cell, mesh, at.x, at.y]
		if not faded.has(id):
			if buffer[o + 12] != 0.0:
				return PackedByteArray()
			continue
		var entry: Dictionary = faded[id]
		if buffer[o + 12] != 1.0 or entry.cell != cell or entry.mesh != mesh or entry.origin != at:
			return PackedByteArray()
		var copy: MeshInstance3D = entry.node
		if not is_instance_valid(copy) or not copy.is_visible_in_tree() or copy.is_queued_for_deletion() or copy.mesh == null:
			return PackedByteArray()
		var basis := Basis(Vector3(buffer[o], buffer[o + 4], buffer[o + 8]),
			Vector3(buffer[o + 1], buffer[o + 5], buffer[o + 9]), Vector3(buffer[o + 2], buffer[o + 6], buffer[o + 10]))
		if copy.global_transform != Transform3D(basis, Vector3(at.x, buffer[o + 7], at.y)):
			return PackedByteArray()
		seen[id] = true
		buffer[o + 12] = 0.0
	return buffer.to_byte_array()


func check_idle_comparison() -> void:
	var reference := PackedFloat32Array([1, 0, 0, 2, 0, 1, 0, 3, 0, 0, 1, 4, 0, 1, 1, 0])
	var tree := MeshInstance3D.new()
	tree.mesh = BoxMesh.new()
	tree.position = Vector3(2, 3, 4)
	root.add_child(tree)
	var cell := ForestCanopy.cell_of(2, 4)
	var id := "%d:0:2.00:4.00" % cell
	var faded := {id: {"node":tree, "cell":cell, "mesh":0, "origin":Vector2(2, 4)}}
	var hidden := reference.duplicate()
	hidden[12] = 1.0
	check(idle_bytes(hidden.duplicate(), 0, faded, {}) == reference.to_byte_array(), "valid fade changes only visibility")
	check(idle_bytes(hidden.duplicate(), 0, {}, {}).is_empty(), "unregistered hidden tree rejected")
	check(idle_bytes(hidden.duplicate(), 1, faded, {}).is_empty(), "a different mesh cannot authorise a fade")
	check(idle_bytes(reference.duplicate(), 0, faded, {}).is_empty(), "duplicate opaque tree rejected")
	tree.position.y += 1.0
	check(idle_bytes(hidden.duplicate(), 0, faded, {}).is_empty(), "displaced fade copy rejected")
	tree.free()
	for i in ForestCanopy.STRIDE:
		var changed := reference.duplicate()
		changed[i] += 0.25
		check(idle_bytes(changed, 0, {}, {}) != reference.to_byte_array(), "changed tree component %d rejected" % i)


func canopy_snapshot(fades: Dictionary) -> Dictionary:
	var snap := {}
	for key in world.canopy.nodes:
		var node: MultiMeshInstance3D = world.canopy.nodes[key]
		var spec_key: String = "impostors" if key == world.canopy.IMPOSTOR_KEY else String(world.canopy.meshes[key.x].key)
		if node.visible and (spec_key.begins_with("tree:") or spec_key == "impostors"):
			var count := node.multimesh.visible_instance_count
			var buffer := node.multimesh.buffer.slice(0, count * ForestCanopy.STRIDE)
			var bytes := idle_bytes(buffer, key.x, world.occluders.faded, fades)
			if bytes.size() != count * ForestCanopy.STRIDE * 4:
				check(false, "unverified tree visibility flag or missing copy in batch %s" % str(key))
			snap[str(key)] = bytes
	return snap


## A, B, C, F for the current state.
func tree_census(OwnerTrees, label: String, level: int) -> Dictionary:
	var stage = game.stage
	var walls = stage.walls
	var trees := forest_trees()
	var keys := {}
	var bad_mesh := 0
	for t in trees:
		keys[t[3]] = int(keys.get(t[3], 0)) + 1
		if not String(t[3]).begins_with("tree:owner_"):
			bad_mesh += 1
	for spec in world.canopy.meshes:
		for old in OLD_TREE_IDS:
			check(not String(spec.key).contains(old), "%s: an old tree mesh is registered: %s" % [label, spec.key])
	check(bad_mesh == 0, "%s: %d tree instances not on an owner mesh" % [label, bad_mesh])
	# resource trees (pickable) vs decor
	var resource := {}
	for tree in stage.selectable_trees:
		if tree.id in game.state.city.progress.felled:
			continue
		var p: Vector3 = stage.array_point(tree.p)
		resource["%.2f:%.2f" % [p.x, p.z]] = tree
		var drawn: Vector3 = world.resource_tree_position(tree.id)
		check(Vector2(drawn.x, drawn.z).distance_to(Vector2(p.x, p.z)) < 0.01, "%s: pick != render for %s" % [label, tree.id])
	# B. placement
	var exclusions: Array = stage.forest_last_exclusions
	var garrison: Variant = game.state.city.military.get("garrison")
	var yard_rect := Rect2()
	if garrison is Dictionary:
		yard_rect = Rect2(float(garrison.x) - float(garrison.halfWidth), float(garrison.z) - float(garrison.halfDepth), float(garrison.halfWidth) * 2.0, float(garrison.halfDepth) * 2.0)
	var problems := {"water": 0, "trail": 0, "street": 0, "plot": 0, "drill_yard": 0, "glade": 0, "poi": 0, "wall_band": 0}
	var examples := {}
	var pois: Array = []
	for id in ["lf_home_reception", "lf_horse_origin"]:
		var q: Vector3 = world.poi_position(id)
		if q != Vector3.INF:
			pois.append(Vector2(q.x, q.z))
	for disc in world.landmarks.clearances():
		if world.landmarks.dead_tree_spot == Vector2.INF or (disc[0] as Vector2).distance_to(world.landmarks.dead_tree_spot) > 0.5:
			pois.append(disc)
	var bodies: Array = load("res://src/forest_rescue/world/forest_water.gd").bodies(world.atlas)
	var ForestTerrain = load("res://src/forest_rescue/world/forest_terrain.gd")
	# the drawn trails as the squad walks them (bent round the city wall by wall_guard near the town)
	var bent := {}      # Vector2i(4 m cell) -> [Vector2]
	if world.wall_guard.active:
		for route in world.atlas.routes:
			var pts: PackedVector3Array = route.points
			for i in pts.size():
				if maxf(absf(pts[i].x), absf(pts[i].z)) < 75.0:
					var b: Vector3 = world.wall_guard.bend(pts[i])
					var key := Vector2i(floori(b.x / 4.0), floori(b.z / 4.0))
					if not bent.has(key):
						bent[key] = []
					bent[key].append(Vector2(b.x, b.z))
	for t in trees:
		var q := Vector2(t[0], t[1])
		var hit := ""
		if world.atlas.river_bank_distance(q.x, q.y) < 0.5 or world.terrain.ground_height(q.x, q.y) < -0.35:
			hit = "water"
		for body in bodies:
			if ForestTerrain.shore_distance(body, q.x, q.y) < 0.5:
				hit = "water"
		if hit.is_empty():
			# the trunk stays off the drawn dirt ribbon (±0.8 m + 0.55 m grassy fringe) of every trail
			var route: Dictionary = world.atlas.nearest_route(q.x, q.y, true)
			if float(route.get("distance", 99.0)) < 1.6:
				hit = "trail"
			var cell := Vector2i(floori(q.x / 4.0), floori(q.y / 4.0))
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					for b: Vector2 in bent.get(cell + Vector2i(dx, dz), []):
						if b.distance_to(q) < 1.6:
							hit = "trail"
		if hit.is_empty() and maxf(absf(q.x), absf(q.y)) < 58.0 and stage.on_street(q, 0.6):
			hit = "street"
		if hit.is_empty():
			for rect: Rect2 in exclusions:
				if rect.has_point(q):
					hit = "plot"
					break
		if hit.is_empty() and yard_rect.has_point(q):
			hit = "drill_yard"
		if hit.is_empty() and walls.blocks(q.x, q.y):
			hit = "wall_band"
		if hit.is_empty():
			for site in world.atlas.sites:
				if q.distance_to(Vector2(site.center.x, site.center.z)) < float(site.radius) + 0.5:
					hit = "glade"
			if q.distance_to(Vector2(world.atlas.arena_center.x, world.atlas.arena_center.z)) < 17.0:
				hit = "glade"
		if hit.is_empty():
			for poi in pois:
				var c: Vector2 = poi if poi is Vector2 else poi[0]
				var r: float = 2.5 if poi is Vector2 else float(poi[1]) * 0.75
				if q.distance_to(c) < r:
					hit = "poi"
					break
		if not hit.is_empty():
			problems[hit] += 1
			if not examples.has(hit):
				var rkey := "%.2f:%.2f" % [q.x, q.y]
				var rid: String = String(resource[rkey].id) if resource.has(rkey) else ""
				var planned: Vector2 = world.remap.get(rid, Vector2.INF) if not rid.is_empty() else Vector2.INF
				examples[hit] = [snappedf(q.x, 0.1), snappedf(q.y, 0.1), t[3], rid,
					snappedf(planned.distance_to(q), 0.01) if planned != Vector2.INF else -1.0]
	for kind in problems:
		check(problems[kind] == 0, "%s: %d trees on %s (e.g. %s)" % [label, problems[kind], kind, str(examples.get(kind, []))])
	# C. wall
	var inside_decor := 0
	var inside_resource: Array = []
	if walls.visible:
		for t in trees:
			if walls.inside(t[0], t[1], 0.0):
				var key := "%.2f:%.2f" % [t[0], t[1]]
				if resource.has(key):
					inside_resource.append(String(resource[key].id))
				else:
					inside_decor += 1
	if level >= 3:
		check(inside_decor == 0, "%s: %d decor trees inside the wall" % [label, inside_decor])
		check(inside_resource.is_empty(), "%s: %d server trees inside the wall (forest-yard rule)" % [label, inside_resource.size()])
	inside_resource.sort()
	# F. density outside the wall, in the forest square
	var density := density_stats(trees, walls)
	var row := {"trees": trees.size(), "meshes": keys, "resourceStanding": resource.size(), "insideWallDecor": inside_decor,
		"insideWallResource": inside_resource.size(), "insideWallResourceIds": inside_resource, "density": density,
		"wallVisible": walls.visible, "hallLevel": walls.hall_level}
	note("CENSUS %s trees %d (%s) resource %d, inside wall: decor %d, resource %d %s; density %s" % [label, trees.size(), str(keys),
		resource.size(), inside_decor, inside_resource.size(), str(inside_resource.slice(0, 12)), JSON.stringify(density)])
	return row


## Trees per 100 m² of open land outside the wall (the forest square ±112), groves (single-link clusters:
## two trunks link when their crowns touch: 0.85 × the two crown reaches), crown cover.
func density_stats(trees: Array, walls) -> Dictionary:
	var pts: Array = []
	for t in trees:
		var q := Vector2(t[0], t[1])
		if maxf(absf(q.x), absf(q.y)) >= 112.0:
			continue
		if walls.visible and walls.inside(q.x, q.y, -walls.BAND_OUTSIDE):
			continue
		# crown reach: the mesh's registered horizontal radius × instance scale (same measure before / after)
		pts.append([q, float(t[4]), 0])
	# land: the forest square minus the yard (+ band) minus water (sampled on a 2 m lattice)
	var land := 0
	var water := 0
	var covered := 0
	var cover_grid := {}
	for p in pts:
		var r: float = p[2] * 0.0 + float(p[1])
		var c: Vector2 = p[0]
		for gz in range(floori((c.y - r) / 2.0), floori((c.y + r) / 2.0) + 1):
			for gx in range(floori((c.x - r) / 2.0), floori((c.x + r) / 2.0) + 1):
				if Vector2(gx * 2.0 + 1.0, gz * 2.0 + 1.0).distance_to(c) < r:
					cover_grid[Vector2i(gx, gz)] = true
	for gz in range(-56, 56):
		for gx in range(-56, 56):
			var q := Vector2(gx * 2.0 + 1.0, gz * 2.0 + 1.0)
			if walls.visible and walls.inside(q.x, q.y, -walls.BAND_OUTSIDE):
				continue
			if not walls.visible and maxf(absf(q.x + 5.0), absf(q.y)) < 34.0:
				continue
			if world.atlas.river_bank_distance(q.x, q.y) < 0.0:
				water += 1
				continue
			land += 1
			if cover_grid.has(Vector2i(gx, gz)):
				covered += 1
	var area := land * 4.0
	# clusters
	var parent := range(pts.size())
	var grid := {}
	for i in pts.size():
		var key := Vector2i(floori(pts[i][0].x / 10.0), floori(pts[i][0].y / 10.0))
		if not grid.has(key):
			grid[key] = []
		grid[key].append(i)
	var find := func(i: int) -> int:
		while parent[i] != i:
			parent[i] = parent[parent[i]]
			i = parent[i]
		return i
	for i in pts.size():
		var key := Vector2i(floori(pts[i][0].x / 10.0), floori(pts[i][0].y / 10.0))
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				for j in grid.get(key + Vector2i(dx, dz), []):
					if j <= i:
						continue
					var link := 0.85 * (float(pts[i][1]) + float(pts[j][1]))     # crowns touch
					if (pts[i][0] as Vector2).distance_to(pts[j][0]) < link:
						var a: int = find.call(i)
						var b: int = find.call(j)
						if a != b:
							parent[a] = b
	var sizes := {}
	for i in pts.size():
		var r: int = find.call(i)
		sizes[r] = int(sizes.get(r, 0)) + 1
	var list: Array = sizes.values()
	list.sort()
	var groves := 0
	var in_groves := 0
	var singles := 0
	var large := 0
	for n in list:
		if n >= 3 and n <= 15:
			groves += 1
			in_groves += n
		elif n > 15:
			large += n
		elif n <= 2:
			singles += n
	return {"trees": pts.size(), "landM2": int(area), "per100m2": snappedf(pts.size() / maxf(area, 1.0) * 100.0, 0.01),
		"crownCover": snappedf(float(covered) / maxf(1.0, land), 0.01), "clusters": list.size(), "groves3to15": groves,
		"shareInGroves3to15": snappedf(float(in_groves) / maxf(1.0, pts.size()), 0.01),
		"shareSingleOrPair": snappedf(float(singles) / maxf(1.0, pts.size()), 0.01),
		"shareInClustersOver15": snappedf(float(large) / maxf(1.0, pts.size()), 0.01),
		"clusterMedian": list[list.size() / 2] if not list.is_empty() else 0, "clusterMax": list[-1] if not list.is_empty() else 0}


## E. the felled tree falls as the owner model of its own species and height.
func check_felling(OwnerTrees) -> void:
	var tree := fell_candidate()
	check(not tree.is_empty(), "a standing resource tree to fell")
	if tree.is_empty():
		return
	var stage = game.stage
	var trunk: Vector3 = stage.array_point(tree.p)
	look(trunk, 30.0)
	await frames(3)
	var standing: Array = world.owner_tree_look(String(tree.id))
	var works = stage.works
	works.seen_work[tree.id] = true
	var st: Dictionary = game.state.duplicate(true)
	st.serverTime = float(game.state.get("serverTime", 0.0)) + 1000.0
	st.city.progress.felled.append(tree.id)
	game.accept(st)
	await frames(3)
	var falling: Array = works.find_children("Falling", "", true, false)
	check(falling.size() == 1, "the felled tree topples (Falling copies: %d)" % falling.size())
	if falling.size() == 1 and not standing.is_empty():
		var copy: MeshInstance3D = falling[0]
		var species := int(standing[0])
		check(copy.mesh == OwnerTrees.lods(species)[0], "the falling copy is the owner %s LOD0" % OwnerTrees.NAMES[species])
		check(absf(copy.transform.basis.get_scale().x - float(standing[1])) < 0.01, "the falling copy has the standing tree's height (%.2f vs %.2f)" % [copy.transform.basis.get_scale().x, standing[1]])
		check(copy.material_override == standing[2], "the falling copy wears the standing tree's material")
		note("E felled %s (%s): falls as owner %s, %.2f m" % [tree.id, tree.name, OwnerTrees.NAMES[species], standing[1]])
	# the drawn tree left its cell
	var gone := true
	for t in forest_trees():
		if Vector2(t[0], t[1]).distance_to(Vector2(trunk.x, trunk.z)) < 0.01:
			gone = false
	check(gone, "the felled tree's standing instance is gone")
	await frames(60)


## A for the 1021 city forest (flag OFF: no forest layer): every tree batch is an owner mesh.
func check_legacy_forest(OwnerTrees) -> void:
	var ForestFlags = load("res://src/forest_rescue/world/forest_flags.gd")
	ForestFlags.set_override(0)
	var stage: Node3D = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(game.data, state_for(city_for(3, "fixture")), "city", {})
	ForestFlags.set_override(-1)
	var owner := 0
	var old := 0
	for batch in stage.render_batches:
		var layer: Dictionary = batch.layer
		if layer.has("tree_lod"):
			if layer.has("owner_tree"):
				owner += 1
			else:
				old += 1
	check(owner > 0 and old == 0, "1021 forest: %d owner tree batches, %d old tree batches" % [owner, old])
	var tree: Dictionary = stage.selectable_trees[0] if not stage.selectable_trees.is_empty() else {}
	if not tree.is_empty():
		var look: Array = stage.works.falling_look(tree)
		check(look.size() >= 2 and look == OwnerTrees.resource_look(tree), "1021 forest: falling look = drawn look")
	note("A 1021 forest: %d owner batches, %d old; %d pickable trees" % [owner, old, stage.selectable_trees.size()])
	stage.queue_free()
	await frames(2)


func check_world_map(OwnerTrees) -> void:
	await game.show_scene("world")
	await frames(10)
	var owner := 0
	var old := 0
	var instances := 0
	for batch in game.stage.render_batches:
		var layer: Dictionary = batch.layer
		if layer.get("tree", false):
			if layer.has("owner_tree"):
				owner += 1
				if not layer.get("far", false):
					instances += int(batch.total)
			else:
				old += 1
	check(owner > 0 and old == 0, "world map: %d owner tree batches, %d old tree batches" % [owner, old])
	note("A world map: %d owner tree batches (%d trees), %d old tree batches" % [owner, instances, old])
	await game.show_scene("city")
	await frames(5)


func finish() -> void:
	# A final map transition can leave a state request awaiting its local
	# response. Stop scheduling new refreshes before retiring the scene.
	game.set_process(false)
	var probe := OS.get_cmdline_user_args().has("--qa-pending-exit")
	if probe:
		var local: bool = game.loopback and game.endpoint == "http://127.0.0.1:9"
		if local:
			game.player_id = "qa-local"
			game.poll_account_state(true)
		check(local and game.polls_in_flight > 0, "local state request pending at shutdown")
	if game.polls_in_flight > 0:
		var until := Time.get_ticks_msec() + 13000
		while game.polls_in_flight > 0 and Time.get_ticks_msec() < until:
			await process_frame
		note("QA_TREES polls left on exit %d" % game.polls_in_flight)
	if probe:
		check(game.polls_in_flight == 0, "state request completed before exit")
	note("QA_TREES checks %d, failures %d" % [checks, failures.size()])
	for failure in failures:
		note("  FAIL " + failure)
	if report_path.is_empty() and not out.is_empty():
		report_path = out.path_join("qa_trees_report.json")
	if not report_path.is_empty():
		DirAccess.make_dir_recursive_absolute(report_path.get_base_dir())
		var f := FileAccess.open(report_path, FileAccess.WRITE)
		report.lines = lines
		f.store_string(JSON.stringify(report, "\t"))
		f.close()
	await preload("res://qa_scene_shutdown.gd").release(self, game)
	quit(1 if not failures.is_empty() else 0)
