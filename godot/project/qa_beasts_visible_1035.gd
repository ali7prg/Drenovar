extends SceneTree
## Build 1035, beasts visible in fights (task #13): how much of a fight with a beast the default camera sees.
##
## The owner (2026-12-13): «животные Тенерис, они стоят там между деревьями, и их не видно, когда идет драка».
## Every city beast of the test towns (tests/solids_1035/city_routes.json, halls I–V and a dense V; from round 11 also
## the server's 26-building town, tests/beasts_1035/extra_towns.json) fights at its
## lair as the server places it (tests/beasts_1035/lairs.json, made by godot/tools/beast-lairs-1035.mjs from the
## server's gate-lairs.mjs: home and every turn of its patrol, where a hunt can meet it), with the largest army
## (24 figures: foot, archers, riders); --world: every creature site of the shared world map, its patrol's ends.
## The fight is drawn as the game draws it (present_armies / present_creatures, a few seconds into the battle: the
## soldiers at their battle places), the camera on the beast at each zoom of `--zooms` (the city camera is
## orthographic from +x+z; the world camera looks along its yaw).
##
## Sight: rays from points on the beast's body and on each fighting soldier (an ellipsoid in the box of its meshes,
## the half facing the camera) towards the camera, against the real meshes of what stands there: the trees' own
## meshes (the forest layer's canopy instances at LOD1, the 1021 forest's owner trees, the world map's trees), rocks
## and fallen trunks, buildings, the wall and the forest's landmarks. With --world --framing also check terrain
## and screen bounds. A tree drawn faded for the fight (forest_occluders.gd copy, or the owner-tree dither round the battle
## focus) is reported apart: `beast` / `soldiers` count it as no occluder (it is drawn see-through), `raw` counts it.
## Targets (task #13): beast ≥ 90 % of its points seen, ≥ 80 % of the soldiers seen (a soldier is seen when at least
## half of his points are).
##
## The forest layer's trees are all counted, as for a player who has walked the whole forest (--fogged: only those
## the test state's fog leaves drawn).
## --no-glades: as before build 1035 task #13 (no glade round a lair, no fade for the fight), for comparisons.
## --adventure: the forest adventure's guardian fights at its twelve places (forest_world.glade_discs): a guardian the
## size of Tenerys III at the place's middle, the squad (8) round it at the fighting distance; the forest layer's
## occluder fade as forest_occluders.gd chooses it for them (query(), the MAX_FADED best).
## --patrols: every beast's body along its patrol against the solids (city; with --world the world map's creatures).
## --edge: rendered geometry at the world boundaries; --render-edge: test the actual shader with a marker.
## --size=1920x1080: viewport for fight projection and rendered checks.
## -- [--world] [--adventure] [--patrols] [--count] [--yaws=0,90,180,270] [--legacy-forest] [--fogged] [--no-glades] [--zooms=24,68,120] [--only=hall2] [--report=path] [--no-checks]

const ForestFlags = preload("res://src/forest_rescue/world/forest_flags.gd")
const ForestCanopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const BeastGlades = preload("res://src/beasts/beast_glades.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const MarchLanes = preload("res://src/march_lanes.gd")
const ForestFog = preload("res://src/forest_rescue/world/forest_fog.gd")
const BEAST_MIN := 0.9
const SOLDIERS_MIN := 0.8
const REACH := 45.0               # m round the fight whose occluders count
const LAIRS := "res://tests/beasts_1035/lairs.json"

var world := false
var legacy_forest := false
var zooms: Array = [24.0, 68.0, 120.0]
var only := ""
var report := ""
var no_checks := false
var fogged := false
var adventure := false            # --adventure: the forest adventure's fights at its twelve places
var count_mode := false           # --count: what each town's glades take away (instances drawn without and with them)
var patrols := false              # --patrols: every beast's body along its patrol against the solids (city; --world)
var overview := false             # --overview: a still of each lair's glade, no fight (with --shots)
var sequence := false             # --sequence (with --shots): also a still once the fight is over (the trees back)
var sweep := false                # --sweep: per city fight also the engage slots, the fog and the glade's ground (round 10)
var lairs_file := LAIRS           # --lairs=path: another lairs fixture (the same shape), e.g. the lairs before a change
var edge := false                 # --edge: world boundaries at several aspect ratios, yaws and zooms
var window_size := Vector2i(1366, 630) # --size=1920x1080
var aim := false                  # --aim: the world camera's aim (world_aim.gd): smooth over the map (round 10)
var export_far := ""              # --export-far-ground=path: the ground beyond the city map as the device draws it (round 11)
var framing := false              # --framing (--world): frame each fight as main.gd does from round 11 (WorldAim.framing)
var shots := ""                   # --shots=dir: a still of each fight (run with a renderer)
var point_filter := Vector2.INF   # --point=x,z: only the fight there
var tag := ""                     # --tag=before: the stills' file name prefix
var checks := 0
var failures: Array = []
var rows: Array = []

var _shapes := {}                 # Mesh -> Shape3D (trimesh)
var _bodies: Array = []           # RIDs
var _info := {}                   # body RID -> {kind, faded, at}


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--world":
			world = true
		elif arg == "--legacy-forest":
			legacy_forest = true
		elif arg == "--no-checks":
			no_checks = true
		elif arg == "--fogged":
			fogged = true
		elif arg == "--adventure":
			adventure = true
		elif arg == "--count":
			count_mode = true
		elif arg == "--patrols":
			patrols = true
		elif arg == "--overview":
			overview = true
		elif arg == "--sequence":
			sequence = true
		elif arg == "--sweep":
			sweep = true
		elif arg.begins_with("--lairs="):
			lairs_file = arg.trim_prefix("--lairs=")
		elif arg == "--edge":
			edge = true
		elif arg.begins_with("--size="):
			var dimensions := arg.trim_prefix("--size=").split("x")
			window_size = Vector2i(int(dimensions[0]), int(dimensions[1]))
		elif arg == "--aim":
			aim = true
		elif arg == "--framing":
			framing = true
		elif arg.begins_with("--export-far-ground="):
			export_far = arg.trim_prefix("--export-far-ground=")
		elif arg == "--no-glades":
			BeastGlades.enabled = false
		elif arg.begins_with("--shots="):
			shots = arg.trim_prefix("--shots=")
		elif arg.begins_with("--tag="):
			tag = arg.trim_prefix("--tag=")
		elif arg.begins_with("--point="):
			var xz := arg.trim_prefix("--point=").split(",")
			point_filter = Vector2(float(xz[0]), float(xz[1]))
		elif arg.begins_with("--zooms="):
			zooms = Array(arg.trim_prefix("--zooms=").split(",")).map(func(s): return float(s))
		elif arg.begins_with("--yaws="):
			yaws = Array(arg.trim_prefix("--yaws=").split(",")).map(func(v): return deg_to_rad(float(v)))
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=")
		elif arg.begins_with("--report="):
			report = arg.trim_prefix("--report=")
	run()


func check(ok: bool, what: String) -> bool:
	checks += 1
	print(("QA_OK " if ok else "QA_FAIL ") + what)
	if not ok:
		failures.append(what)
	return ok


func run() -> void:
	# The headless display initializes to 64 × 64 after _initialize. Resize it once it is live.
	await process_frame
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = window_size
	await process_frame
	check(root.get_visible_rect().size.is_equal_approx(Vector2(window_size)), "viewport %s" % root.get_visible_rect().size)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	if not export_far.is_empty():
		await run_export_far(data)
	elif edge or OS.get_cmdline_user_args().has("--render-edge"):
		await run_edge(data)
	elif aim:
		await run_aim(data)
	elif overview:
		await run_overview(data)
	elif count_mode:
		await run_count(data)
	elif patrols:
		await run_patrols(data)
	elif world:
		await run_world(data)
	elif adventure:
		await run_adventure(data)
	else:
		await run_city(data)
	var summary := {"checks": checks, "failures": failures.size(), "world": world, "legacy_forest": legacy_forest, "glades": BeastGlades.enabled, "rows": rows}
	print("BEASTS_VISIBLE ", JSON.stringify(summary))
	if not report.is_empty():
		var f := FileAccess.open(report, FileAccess.WRITE)
		f.store_string(JSON.stringify(summary))
	quit(0 if failures.is_empty() or no_checks else 1)


# --------------------------------------------------------------------------------------------- city

func run_city(data: Dictionary) -> void:
	var towns: Array = test_towns()
	var lairs: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(lairs_file))
	ForestFlags.set_override(0 if legacy_forest else 1)
	ForestFlags.set_eager(0 if legacy_forest else 1)
	var worst_beast := 1.0
	var worst_soldiers := 1.0
	var counted := 0
	for town: Dictionary in towns:
		if not only.is_empty() and town.name != only:
			continue
		var state: Dictionary = (town.state as Dictionary).duplicate(true)
		var by_id := {}
		for lair: Dictionary in lairs.get(town.name, []):
			by_id[lair.id] = lair
		for e: Dictionary in state.encounters:
			var lair: Dictionary = by_id.get(e.id, {})
			if not lair.is_empty():
				e.home = lair.home
				e.patrol = lair.patrol
				e.position = lair.home
				e.status = "alive"
		state.armies = []
		if sweep and lairs_file == LAIRS:
			# round 10: the device clears the very fog cells the server counts as known land round these lairs
			var want: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/beasts_1035/lair_fog.json"))
			var got := Marshalls.raw_to_base64(BeastGlades.fog_bits_of(state.encounters))
			check(got == str(want.get(town.name, "")), "%s: the fog cells round the lairs are the server's (lair-room.mjs lairFogCells)" % town.name)
		var stage = load("res://src/landscape.gd").new()
		stage.engage_sync = true
		root.add_child(stage)
		await stage.setup(data, state, "city", {})
		if stage.forest_world != null:
			var waited := 0
			while not stage.forest_world._built_ok and waited < 900:
				await process_frame
				waited += 1
		if sweep and lairs_file == LAIRS and not legacy_forest:
			# round 11: a lair beyond the city map was judged by the server on the device's ground
			# (tests/beasts_1035/far_ground.json = v6/lair-far-ground.json): that table is the ground drawn here
			var table: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/beasts_1035/far_ground.json"))
			var slope := Marshalls.base64_to_raw(String(table.slope))
			var side := int(table.half) * 2 + 1
			var compared := 0
			var differ := 0
			for e: Dictionary in state.encounters:
				var home: Dictionary = e.get("home", {})
				if home.is_empty() or maxf(absf(float(home.x)), absf(float(home.z))) <= 56.0:
					continue
				for dz in range(-12, 13):
					for dx in range(-12, 13):
						if dx * dx + dz * dz > 144:
							continue
						var x := roundi(float(home.x)) + dx
						var z := roundi(float(home.z)) + dz
						if maxi(absi(x), absi(z)) <= 56:
							continue  # (inside the city map the server judges the analytic ground: the town's pads)
						compared += 1
						if far_slope(stage, Vector3(x, 0.0, z)) != slope[(z + int(table.half)) * side + x + int(table.half)]:
							differ += 1
			if compared > 0:
				check(differ == 0, "%s: the ground round the lairs beyond the map is the server's table (%d points, %d differ)" % [town.name, compared, differ])
		for e: Dictionary in state.encounters:
			for q: Dictionary in fight_points(e):
				if point_filter != Vector2.INF and Vector2(float(q.x), float(q.z)).distance_to(point_filter) > 0.6:
					continue
				for zoom in zooms:
					var row := await city_fight(stage, state, town, e, q, float(zoom))
					row.town = town.name
					rows.append(row)
					counted += 1
					worst_beast = minf(worst_beast, float(row.beast))
					worst_soldiers = minf(worst_soldiers, float(row.soldiers))
					print("FIGHT %s %s %s at (%.1f, %.1f) zoom %d: beast %.2f (raw %.2f), soldiers %.2f (raw %.2f) of %d (crowd %.1f m, plan %.1f m); hidden by %s; near: %s" % [town.name, e.species, e.level,
						float(q.x), float(q.z), int(zoom), row.beast, row.beast_raw, row.soldiers, row.soldiers_raw, row.count, row.spread, row.clear, row.by, row.occluders])
					if sweep:
						print("SWEEP %s %s %s at (%.1f, %.1f): slots %d: ring %d, pushed %d, queued %d, unsolved %d (ring %.0f %%); fog m inside: beast %.1f, nearest soldier %.1f, outermost (%.1f m out) %.1f; under the fog %.1f %% of %d points (%d of %d figures); glade open %.0f %%, water %.0f %%, steep %.0f %%, cliff %.0f %%, town %.0f %%" % [town.name, e.species, e.level, float(q.x), float(q.z),
							row.slots, row.ring, row.pushed, row.queued, row.unsolved, row.ring_share * 100.0, row.beast_fog_m, row.soldiers_fog_min_m, row.outermost_m, row.outermost_fog_m,
							row.under_fog * 100.0, row.fog_points, row.figures_under_fog, row.figures, row.glade_open * 100.0, row.glade_water * 100.0, row.glade_steep * 100.0, row.glade_cliff * 100.0, row.glade_town * 100.0])
		for i in 30:
			await process_frame  # (background fog work of the stage ends first)
		stage.free()
		await process_frame
	check(counted > 0 and worst_beast >= BEAST_MIN, "city%s: every beast's body seen at its lair from the camera, %d fights × zoom (worst %.0f %%, target %.0f %%)" % [" [1021 forest]" if legacy_forest else "", counted, worst_beast * 100.0, BEAST_MIN * 100.0])
	check(counted > 0 and worst_soldiers >= SOLDIERS_MIN, "city%s: the fighting soldiers seen (worst %.0f %%, target %.0f %%)" % [" [1021 forest]" if legacy_forest else "", worst_soldiers * 100.0, SOLDIERS_MIN * 100.0])


## The test towns: tests/solids_1035/city_routes.json (halls I–V and a dense V) and, from round 11, the server's own
## 26-building town (tests/beasts_1035/extra_towns.json, godot/tools/beast-lairs-1035.mjs).
func test_towns() -> Array:
	var towns: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/solids_1035/city_routes.json"))
	if FileAccess.file_exists("res://tests/beasts_1035/extra_towns.json"):
		towns.append_array(JSON.parse_string(FileAccess.get_file_as_string("res://tests/beasts_1035/extra_towns.json")))
	return towns


## Where a hunt can meet the beast: its home and each distinct turn of its patrol.
func fight_points(e: Dictionary) -> Array:
	var out: Array = []
	for q in [e.get("home", e.position)] + Array(e.get("patrol", [])):
		if q == null:
			continue
		var p := Vector2(float(q.x), float(q.z))
		var seen := false
		for o: Dictionary in out:
			if Vector2(float(o.x), float(o.z)).distance_to(p) < 1.0:
				seen = true
		if not seen:
			out.append({"x": p.x, "z": p.y})
	return out


func city_fight(stage, state: Dictionary, town: Dictionary, e: Dictionary, q: Dictionary, zoom: float) -> Dictionary:
	var fight: Dictionary = state.duplicate(true)
	var beast := Vector2(float(q.x), float(q.z))
	var centre := Vector2(stage.walls.center.x, stage.walls.center.y) if stage.walls != null else Vector2.ZERO
	var from := beast + (centre - beast).normalized() * 24.0
	var t0 := 1.9e12
	var army := {"id": "qa-fight", "target": e.id, "status": "fighting", "map": "city", "units": town.units,
		"path": [{"x": from.x, "z": from.y}, {"x": beast.x, "z": beast.y}], "startsAt": t0 - 6000.0, "arrivesAt": t0, "travelMs": 6000.0,
		"battleAt": t0, "battleEndsAt": t0 + 120000.0, "battle": {"events": [], "elapsed": 0}, "presentation": {"version": 1, "originalUnits": town.units, "events": []},
		"name": "qa", "level": e.level, "encounterId": e.id, "position": {"x": beast.x, "z": beast.y}}
	for row: Dictionary in fight.encounters:
		if row.id == e.id:
			row.position = {"x": beast.x, "z": beast.y}
			row.status = "fighting"
	fight.armies = [army]
	stage.army_routes.clear()
	stage.target = stage.ground_point(Vector3(beast.x, 0.0, beast.y))
	stage.zoom = zoom
	stage.update_camera(0.0, true)
	var t := t0 + 5000.0
	for i in 45:
		stage.present_creatures(fight, t, 1.0 / 30.0)
		stage.present_armies(fight, t)
		await process_frame
		t += 33.3
	if not shots.is_empty():
		DirAccess.make_dir_recursive_absolute(shots)
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		image.save_png("%s/%s%s_%s%d_%d_%d_z%d.png" % [shots, tag, town.name, e.species, int(e.level), roundi(beast.x), roundi(beast.y), int(zoom)])
	var result := await measure(stage, Vector3(beast.x, 0.0, beast.y), e.id, "qa-fight")
	if sequence and not shots.is_empty():
		# the fade over time: the fight on, then the army gone and the trees back (forest_occluders.gd: 0.45 s out
		# after a 0.6 s hold)
		var name := "%s/%s%s_%s%d_%d_%d_z%d" % [shots, tag, town.name, e.species, int(e.level), roundi(beast.x), roundi(beast.y), int(zoom)]
		var calm: Dictionary = fight.duplicate(true)
		calm.armies = []
		for row: Dictionary in calm.encounters:
			row.status = "alive"
		for i in 30:
			stage.present_creatures(calm, t, 1.0 / 30.0)
			stage.present_armies(calm, t)
			await process_frame
			t += 33.3
		await create_timer(1.5).timeout
		for i in 4:
			stage.present_creatures(calm, t, 1.0 / 30.0)
			stage.present_armies(calm, t)
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(name + "_after_the_fight.png")
	var plan: Dictionary = stage.army_routes.get("qa-fight", {}).get("engage", {})
	result.clear = snappedf(float(plan.get("clear", 0.0)), 0.01)
	var spread := 0.0
	var actor: Node3D = stage.actors.get_node_or_null(NodePath("qa-fight"))
	if actor != null:
		for unit: Node in actor.get_children():
			if unit is Node3D and (unit as Node3D).visible:
				spread = maxf(spread, Vector2((unit as Node3D).global_position.x - beast.x, (unit as Node3D).global_position.z - beast.y).length())
	result.spread = snappedf(spread, 0.01)
	result.species = e.species
	result.level = e.level
	result.at = [snappedf(beast.x, 0.01), snappedf(beast.y, 0.01)]
	result.zoom = zoom
	if sweep:
		result.merge(sweep_metrics(stage, beast, plan, e.id, "qa-fight"))
	# the army leaves: no actor of this fight stays for the next
	fight.armies = []
	for row: Dictionary in fight.encounters:
		row.status = "alive"
	stage.present_armies(fight, t)
	return result


# ---------------------------------------------------------------------------------- lair sweep (round 10)

## Round 10 (task #13 review): does the army surround the beast on open dry ground inside the known land?
##  · slots: every member's place from the engage plan's collision-checked search (CombatSlots.choose): row 0 on
##    the contact ring round the body (at any angle), rows 1-3 pushed farther out, row 4 left where the column
##    halted (queued); `unsolved` kept its first arc place (the search never reached it);
##  · fog: metres inside the clear land (the fog cells the layer shows, + inside / − under the fog) of the beast's
##    feet, of the nearest soldier to the edge and of the outermost soldier; `under_fog`: the share of the figures'
##    body points (the beast's 64, 16 for each soldier, camera-facing) whose pixel the cloud deck veils — the
##    coverage of the ground point the view ray lands on (forest_fog.gdshader's alpha) at the most wisp
##    (ForestFog.edge_cover, wisp 1) above 2 %;
##  · glade: the 12 m disc round the fight point on a 1 m grid: open dry ground (slope ≤ 18°, a soldier's
##    footing), steep (18°-49°), cliff (> 49°, unplantable), water; and the share inside the wall line.
func sweep_metrics(stage, beast: Vector2, plan: Dictionary, beast_id: String, army_id: String) -> Dictionary:
	var out := {}
	var rows_by := [0, 0, 0, 0, 0]
	var unsolved := 0
	var members := 0
	var dry_places := 0
	var reserve_rows: Dictionary = plan.get("reserve_rows", {})
	for member in plan.get("places", {}):
		members += 1
		if not reserve_rows.has(member):
			unsolved += 1
		else:
			rows_by[clampi(int(reserve_rows[member]), 0, 4)] += 1
		if stage.dry_ground(plan.places[member]):
			dry_places += 1
	out.slots = members
	out.ring = rows_by[0]
	out.pushed = rows_by[1] + rows_by[2] + rows_by[3]
	out.queued = rows_by[4]
	out.unsolved = unsolved
	out.ring_share = snappedf(float(rows_by[0]) / maxf(1.0, members), 0.001)
	# why the pushed ones left the ring: the search's rejections on their way out (CombatSlots.test reasons) and
	# the mesh each footprint hit (obstacle kinds)
	var reasons := {}
	var solver = plan.get("slot_solver")
	if solver != null:
		for d: Dictionary in solver.diagnostics:
			if int(d.get("reserve_row", 0)) > 0:
				for k in d.get("rejected", {}):
					reasons[k] = int(reasons.get(k, 0)) + int(d.rejected[k])
	out.push_reasons = reasons
	# who left the ring (unit id: foot ENG-01/02, archers ENG-03, riders ENG-04/06) and how far out they stand
	var pushed_list: Array = []
	for member in reserve_rows:
		if int(reserve_rows[member]) > 0:
			var at: Vector3 = plan.places[member]
			pushed_list.append("%s r%d %.1fm" % [member, int(reserve_rows[member]), Vector2(at.x - beast.x, at.z - beast.y).length()])
	out.pushed_members = pushed_list
	# what the crowd's ground holds (the solver's obstacles on rings of foot footprints round the beast)
	var hits := {}
	if solver != null and solver.space.is_valid():
		for radius in [3.5, 5.0, 6.5]:
			for k in 36:
				var a := k * TAU / 36.0
				var q := Vector3(beast.x + cos(a) * radius, 0.0, beast.y + sin(a) * radius)
				var t: Dictionary = solver.test(q, atan2(beast.x - q.x, beast.y - q.z), false, false, false)
				if not t.get("valid", false):
					var why := String(t.get("reason", "?"))
					if why == "mesh_intersection":
						for o in t.get("obstacles", []):
							var name := String(o).get_slice("/", 0) if not String(o).begins_with("mesh:") else String(o).get_slice("/", 0) + "/" + String(o).get_slice("/", 1)
							hits[name] = int(hits.get(name, 0)) + 1
					else:
						hits[why] = int(hits.get(why, 0)) + 1
	out.ground_hits = hits
	var kinds := {}
	for batch in stage.render_batches:
		if not is_instance_valid(batch.node):
			continue
		var name := "mesh:" + String(batch.node.name)
		for h in hits:
			if String(h).begins_with(name + "/"):
				var mesh: Mesh = batch.node.multimesh.mesh
				kinds[name] = "%s %s %s" % [str(batch.layer), mesh.resource_path, mesh.resource_name]
	out.ground_hit_kinds = kinds
	var wall_gap := 99.0
	if stage.walls != null and stage.walls.visible:
		wall_gap = Vector2(beast.x, beast.y).distance_to(stage.walls.center) - stage.walls.radius_at(beast.x, beast.y)
	out.wall_gap = snappedf(wall_gap, 0.01)
	out.dry_places = dry_places
	# fog
	var fw = stage.forest_world
	var bits := PackedByteArray()
	if fw != null:
		bits = fw.displayed_bits if fw.displayed_bits.size() == ForestFog.BYTES else fw.projection_bits
	out.fog_source = "layer" if bits.size() == ForestFog.BYTES else "none"
	out.beast_fog_m = snappedf(fog_inside(bits, beast), 0.01)
	var camera: Camera3D = stage.camera
	var figures: Array = []
	var beast_node: Node3D = stage.creatures.get_node_or_null(NodePath(beast_id))
	if beast_node != null and beast_node.visible:
		figures.append([beast_node, 64])
	var nearest_edge := INF
	var outer_d := -1.0
	var outer_fog := INF
	var actor: Node3D = stage.actors.get_node_or_null(NodePath(army_id))
	if actor != null:
		for unit: Node in actor.get_children():
			if not (unit is Node3D) or not (unit as Node3D).visible or unit.name == &"Ferry":
				continue
			var p := (unit as Node3D).global_position
			var inside := fog_inside(bits, Vector2(p.x, p.z))
			nearest_edge = minf(nearest_edge, inside)
			var d := Vector2(p.x - beast.x, p.z - beast.y).length()
			if d > outer_d:
				outer_d = d
				outer_fog = inside
			figures.append([unit, 16])
	out.soldiers_fog_min_m = snappedf(nearest_edge, 0.01)
	out.outermost_fog_m = snappedf(outer_fog, 0.01)
	out.outermost_m = snappedf(outer_d, 0.01)
	var points := 0
	var under := 0
	var figures_under := 0
	for f: Array in figures:
		var any := false
		for p: Vector3 in body_points(f[0], camera, int(f[1])):
			points += 1
			var land := view_landing(stage, p, camera)
			var cover := ForestFog.edge_cover(fw.fog.sdf_at(land.x, land.z), 1.0) if fw != null and fw.fog != null else 0.0
			if cover > 0.02:
				under += 1
				any = true
		figures_under += 1 if any else 0
	out.fog_points = points
	out.under_fog = snappedf(float(under) / maxf(1.0, points), 0.001)
	out.figures_under_fog = figures_under
	out.figures = figures.size()
	out.merge(glade_ground(stage, beast))
	return out


## Signed metres from (x, z) to the edge of the clear fog cells: + inside the clear land, − under the fog.
func fog_inside(bits: PackedByteArray, p: Vector2) -> float:
	if bits.size() != ForestFog.BYTES:
		return 99.0
	var col0 := floori((p.x - ForestFog.ORIGIN) / ForestFog.CELL)
	var row0 := floori((p.y - ForestFog.ORIGIN) / ForestFog.CELL)
	var here := col0 >= 0 and row0 >= 0 and col0 < ForestFog.COLUMNS and row0 < ForestFog.ROWS and ForestFog.bit(bits, col0, row0)
	var best := 99.0
	for dr in range(-13, 14):
		for dc in range(-13, 14):
			var col := col0 + dc
			var row := row0 + dr
			var clear := col >= 0 and row >= 0 and col < ForestFog.COLUMNS and row < ForestFog.ROWS and ForestFog.bit(bits, col, row)
			if clear == here:
				continue
			var x0 := ForestFog.ORIGIN + col * ForestFog.CELL
			var z0 := ForestFog.ORIGIN + row * ForestFog.CELL
			var dx := maxf(maxf(x0 - p.x, 0.0), p.x - (x0 + ForestFog.CELL))
			var dz := maxf(maxf(z0 - p.y, 0.0), p.y - (z0 + ForestFog.CELL))
			best = minf(best, Vector2(dx, dz).length())
	return best if here else -best


## Where the camera's view ray through p lands on the ground behind it (the fog shell's alpha is the coverage
## there).
func view_landing(stage, p: Vector3, camera: Camera3D) -> Vector3:
	var back := -to_camera(camera, p)
	var q := p
	for i in 80:
		q = p + back * (i * 0.25)
		if q.y <= stage.ground_point(q).y:
			break
	return q


func glade_ground(stage, at: Vector2) -> Dictionary:
	var n := 0
	var open := 0
	var water := 0
	var steep := 0
	var cliff := 0
	var town := 0
	for z in range(-12, 13):
		for x in range(-12, 13):
			if x * x + z * z > 144:
				continue
			var q := Vector3(at.x + x, 0.0, at.y + z)
			n += 1
			if stage.walls != null and stage.walls.inside(q.x, q.z):
				town += 1
			if not stage.dry_ground(q):
				water += 1
				continue
			var hx: float = (stage.ground_point(q + Vector3(0.5, 0, 0)).y - stage.ground_point(q - Vector3(0.5, 0, 0)).y)
			var hz: float = (stage.ground_point(q + Vector3(0, 0, 0.5)).y - stage.ground_point(q - Vector3(0, 0, 0.5)).y)
			var ny := 1.0 / sqrt(1.0 + hx * hx + hz * hz)
			if ny < 0.65:
				cliff += 1
			elif ny < 0.951:
				steep += 1
			else:
				open += 1
	var k := 1.0 / maxf(1.0, n)
	return {"glade_open": snappedf(open * k, 0.001), "glade_water": snappedf(water * k, 0.001), "glade_steep": snappedf(steep * k, 0.001),
		"glade_cliff": snappedf(cliff * k, 0.001), "glade_town": snappedf(town * k, 0.001)}


# ------------------------------------------------------------------------------- far ground (round 11)

## Round 11: the ground beyond the city map as the device draws it (the forest layer's terrain with its earthworks:
## its roads, clearings and landmark pads reshape the land the server only knows analytically, landform.js — up to
## 2.3 m apart by the south road). For every whole-metre point of [-FAR_HALF, FAR_HALF]² the slope in whole
## degrees (normal from ±0.5 m differences of the drawn ground, as this QA's glade measure reads it; 255: water)
## — the server's lair-room.mjs farPoint keeps a lair beyond the map on ground the device can stand a crowd on.
## `works`: 1 where the forest layer's adventure has a place (one of its clearings, camps or the arena with their
## blend) — a lair beyond the map keeps its glade off them (the adventure's places stay as they are; its trails may
## pass by: the slope above already says whether their banks leave room).
## Written to the path given and checked by --sweep against the live terrain round every lair beyond the map.
const FAR_HALF := 104
const ForestTerrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
func far_works_bytes(stage) -> PackedByteArray:
	var n := FAR_HALF * 2 + 1
	var bytes := PackedByteArray()
	bytes.resize(n * n)
	var fw = stage.forest_world
	for j in n:
		for i in n:
			bytes[j * n + i] = far_works(fw, float(i - FAR_HALF), float(j - FAR_HALF))
	return bytes


func far_works(fw, x: float, z: float) -> int:
	if fw == null or maxf(absf(x), absf(z)) <= 56.0:
		return 0
	var p := Vector2(x, z)
	for site in fw.atlas.sites:
		if p.distance_to(Vector2(site.center.x, site.center.z)) < float(site.radius) + float(site.blend):
			return 1
	for glade in fw.atlas.extra_glades:
		if p.distance_to(Vector2(glade.center.x, glade.center.z)) < float(glade.radius) + 2.0:
			return 1
	return 1 if p.distance_to(Vector2(fw.atlas.arena_center.x, fw.atlas.arena_center.z)) < 19.0 else 0

func far_ground_bytes(stage) -> PackedByteArray:
	var n := FAR_HALF * 2 + 1
	var bytes := PackedByteArray()
	bytes.resize(n * n)
	for j in n:
		for i in n:
			var q := Vector3(i - FAR_HALF, 0.0, j - FAR_HALF)
			bytes[j * n + i] = far_slope(stage, q)
	return bytes


func far_slope(stage, q: Vector3) -> int:
	if not stage.dry_ground(q):
		return 255
	var hx: float = stage.ground_point(q + Vector3(0.5, 0, 0)).y - stage.ground_point(q - Vector3(0.5, 0, 0)).y
	var hz: float = stage.ground_point(q + Vector3(0, 0, 0.5)).y - stage.ground_point(q - Vector3(0, 0, 0.5)).y
	return clampi(roundi(rad_to_deg(atan(sqrt(hx * hx + hz * hz)))), 0, 90)


func run_export_far(data: Dictionary) -> void:
	var towns := test_towns()
	ForestFlags.set_override(1)
	ForestFlags.set_eager(1)
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, (towns[0].state as Dictionary).duplicate(true), "city", {})
	var waited := 0
	while stage.forest_world != null and not stage.forest_world._built_ok and waited < 900:
		await process_frame
		waited += 1
	check(stage.forest_world != null, "far ground: the forest layer is up")
	var bytes := far_ground_bytes(stage)
	var works := far_works_bytes(stage)
	var f := FileAccess.open(export_far, FileAccess.WRITE)
	f.store_string(JSON.stringify({"version": 1, "half": FAR_HALF, "step": 1, "note": "slope degrees of the drawn ground at whole metres, row z then column x from -half; 255 water; works: 1 where the forest layer shapes the land (qa_beasts_visible_1035.gd --export-far-ground)", "slope": Marshalls.raw_to_base64(bytes), "works": Marshalls.raw_to_base64(works)}))
	f.close()
	print("FAR_GROUND written %s (%d points)" % [export_far, bytes.size()])
	for i in 30:
		await process_frame
	stage.free()


# ------------------------------------------------------------------------------------- world aim (round 10)

const WorldAim = preload("res://src/beasts/world_aim.gd")
const WorldEdge = preload("res://src/fog/world_edge.gd")
const EDGE_TARGETS := [Vector2(-147, -118), Vector2(147, -118), Vector2(-147, 118), Vector2(147, 118), Vector2(0, -118), Vector2(0, 118), Vector2(-147, 0), Vector2(147, 0)]
const AIM_ZOOMS := [15.0, 36.0, 132.0]
const DRAG_PX := 25.0                     # 1500 px/s at 60 fps
const KAMNEKLYK := [Vector2(102.5, 20.0), Vector2(-77.5, 75.0), Vector2(92.5, 57.5)]
const VELKOR_RIDGE := Vector2(70.0, -72.5)

## Round 10–11 (task #13 review): the world camera's aim (world_aim.gd). Measured in one run for four aims: `plane`
## (y = 1, before build 1035: --no-glades switches WorldAim off), `round10` (the fights' lift, no floor), `floor`
## (round 11, no fight: the floor alone) and `fights` (round 11, every world creature fighting at once, the lift
## eased in on top of the floor: the worst case):
##  · the aim height's change per metre of pan (1 m steps along x and z over the whole map the camera can look at,
##    ±147 × ±118, and along the diagonals on a 2 m grid) at each zoom of AIM_ZOOMS, default yaw: max, p95, the share
##    above 0.5 m/m;
##  · a fast drag (DRAG_PX per frame: 1500 px/s at 60 fps): the ground it pans per frame, the largest aim change in
##    one frame and how far that moves the picture (px);
##  · the land under the finger: drags across the Kamneklyk hills and the floor's steepest place (each way along x and
##    z, every zoom): the terrain point under the finger when the drag starts, its distance from the finger after each
##    frame;
##  · the camera inside the land: every target on a 2 m grid over the map, every zoom, yaws 0/90/180/270 — the eye
##    or a near-view point (FRUSTUM_NEAR along the frustum's middle and corners) under the terrain, and the eye under
##    the scenery's tops (trees, rocks);
##  · the clamp limits: exposed rays beyond the cloud bank at all corners and edge middles.
##  · each fight framed as main.gd frames it (the target on it, zoom 36, the default yaw), only that fight on: the
##    void in the picture and the beast's and its crowd's ring (FRAME_RING) in the picture.
## --shots=dir: strips of five stills of a drag across Kamneklyk I's hill at zoom 36 for each aim (and `floor` at 15).
const FRAME_RING := 6.0
func run_aim(data: Dictionary) -> void:
	var state: Dictionary = (data.demo as Dictionary).duplicate(true)
	state.world.armies = []
	state.world.encounters = []
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, state, "world", {})
	for i in 10:
		await process_frame
	var sites: Array = JSON.parse_string(FileAccess.get_file_as_string(WORLD_SITES))
	var fighting: Dictionary = {"world": {"armies": []}}
	for site: Dictionary in sites:
		fighting.world.armies.append(aim_army(site))
	var report_rows := {}
	await prepare_edge(stage)
	for mode in ["plane", "round10", "floor", "fights"]:
		aim_mode(stage, mode, fighting)
		var out := {}
		var slopes := {}
		var frames := {}
		for zoom in AIM_ZOOMS:
			stage.world_yaw = 0.0
			stage.zoom = zoom
			stage.target = Vector3.ZERO
			stage.update_camera(0.0, true)
			slopes[str(int(zoom))] = aim_slopes(stage)
			frames[str(int(zoom))] = aim_fast_drag(stage, slopes[str(int(zoom))].jump_grid)
			slopes[str(int(zoom))].erase("jump_grid")
		out.slopes = slopes
		out.fast_drag = frames
		out.finger = await aim_fingers(stage)
		out.inside_land = aim_inside(stage)
		var voids := {}
		for zoom in AIM_ZOOMS:
			var worst_void := 0.0
			var total := 0.0
			var cases := 0
			for t: Vector2 in EDGE_TARGETS:
				for yaw_deg in [0.0, 90.0, 180.0, 270.0]:
					stage.world_yaw = deg_to_rad(yaw_deg)
					stage.zoom = zoom
					stage.target = Vector3(t.x, 0.0, t.y)
					stage.update_camera(0.0, true)
					var v := void_share(stage)
					worst_void = maxf(worst_void, v)
					total += v
					cases += 1
			voids[str(int(zoom))] = {"worst": snappedf(worst_void, 0.0001), "mean": snappedf(total / cases, 0.0001)}
		out.clamp_void = voids
		if mode in ["round10", "fights"]:
			out.framing = aim_framings(stage, sites, mode, fighting)
		report_rows[mode] = out
		print("AIM %s %s" % [mode, JSON.stringify(out)])
		if not shots.is_empty():
			aim_mode(stage, mode, fighting)
			await aim_strip(stage, mode, 36.0)
			if mode in ["plane", "floor"]:
				await aim_strip(stage, mode, 15.0)
	BeastGlades.enabled = true
	WorldAim.floor_on = true
	WorldAim.fights.clear()
	clear_bodies()
	rows.append(report_rows)
	var after: Dictionary = report_rows.fights
	var floor_row: Dictionary = report_rows.floor
	for zoom in AIM_ZOOMS:
		var key := str(int(zoom))
		for row: Dictionary in [floor_row, after]:
			check(float(row.slopes[key].max) <= 0.4 + 0.005, "world aim (%s): at most 0.4 m of aim per metre of pan, zoom %s (max %.3f along the axes, %.3f along the diagonals)" % [
				"no fight" if row == floor_row else "every fight on", key, row.slopes[key].max, row.slopes[key].diagonal_max])
			check(float(row.fast_drag[key].picture_jump_px) <= 10.0, "world aim (%s): a fast drag moves the picture ≤ 10 px a frame, zoom %s (%.1f px)" % ["no fight" if row == floor_row else "every fight on", key, row.fast_drag[key].picture_jump_px])
		for row: Dictionary in [floor_row, after]:
			if zoom < 100.0:
				check(float(row.finger[key].worst_px) <= 1.0, "world aim (%s): the land stays under the finger, zoom %s (worst %.2f px)" % ["no fight" if row == floor_row else "every fight on", key, row.finger[key].worst_px])
	for row: Dictionary in [floor_row, after]:
		var inside: Dictionary = row.inside_land
		check(int(inside.eye_in_land) == 0 and int(inside.near_in_land) == 0, "world aim (%s): the camera never inside the land, %d poses (eye %d, near view %d; under a tree's or rock's top %d)" % [
			"no fight" if row == floor_row else "every fight on", inside.poses, inside.eye_in_land, inside.near_in_land, inside.eye_in_scenery])
		for zoom_key in row.clamp_void:
			check(float(row.clamp_void[zoom_key].worst) == 0.0, "world: no exposed edge at any pan limit, zoom %s (%s)" % [zoom_key, "floor" if row == floor_row else "fights"])
	var framing: Dictionary = after.framing
	check(int(framing.with_void) == 0, "world aim: no fight framed at zoom 36 shows the void past the terrain's edge (%d of %d; round 10: %d)" % [framing.with_void, framing.fights, report_rows.round10.framing.with_void])
	check(int(framing.out_of_frame) == 0, "world aim: every fight's beast and crowd in the picture at its framing (%d out)" % framing.out_of_frame)


## The modes of run_aim: WorldAim's switches and fights.
func aim_mode(stage, mode: String, fighting: Dictionary) -> void:
	BeastGlades.enabled = mode != "plane"
	WorldAim.floor_on = mode in ["floor", "fights"]
	WorldAim.fights.clear()
	WorldAim.clock = 0.0
	if mode in ["round10", "fights"]:
		WorldAim.take(stage, fighting, 1000.0)
		WorldAim.take(stage, fighting, 1000.0 + WorldAim.EASE_MS + 10.0)


func aim_army(site: Dictionary) -> Dictionary:
	var at: Dictionary = site.position
	return {"id": "aim-" + str(site.id), "worldKind": site.species, "status": "fighting",
		"path": [{"x": float(at.x) + 10.0, "z": float(at.z)}, {"x": float(at.x), "z": float(at.z)}]}


## The aim over the map at the camera's zoom and yaw now (1 m grid): slopes along x, z and the diagonals.
func aim_slopes(stage) -> Dictionary:
	var nx := 295
	var nz := 237
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	for j in nz:
		for i in nx:
			h[j * nx + i] = WorldAim.height(stage, Vector3(-147.0 + i, 0.0, -118.0 + j))
	var slopes := PackedFloat32Array()
	var worst := 0.0
	var worst_at := Vector2.ZERO
	var diagonal := 0.0
	for j in nz:
		for i in nx:
			var k := j * nx + i
			if i + 1 < nx:
				var d := absf(h[k + 1] - h[k])
				slopes.append(d)
				if d > worst:
					worst = d
					worst_at = Vector2(-147.0 + i + 0.5, -118.0 + j)
			if j + 1 < nz:
				var d := absf(h[k + nx] - h[k])
				slopes.append(d)
				if d > worst:
					worst = d
					worst_at = Vector2(-147.0 + i, -118.0 + j + 0.5)
			if i + 1 < nx and j + 1 < nz:
				diagonal = maxf(diagonal, absf(h[k + nx + 1] - h[k]) / 1.41421356)
				diagonal = maxf(diagonal, absf(h[k + nx] - h[k + 1]) / 1.41421356)
	slopes.sort()
	var lo := 1e9
	var hi := -1e9
	for v in h:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return {"max": snappedf(worst, 0.001), "max_at": [worst_at.x, worst_at.y], "p95": snappedf(slopes[int(slopes.size() * 0.95)], 0.001),
		"over_half": snappedf(float(slopes.size() - slopes.bsearch(0.5)) / slopes.size(), 0.0001), "diagonal_max": snappedf(diagonal, 0.001),
		"range": [snappedf(lo, 0.01), snappedf(hi, 0.01)], "jump_grid": h}


func aim_fast_drag(stage, h: PackedFloat32Array) -> Dictionary:
	var nx := 295
	var nz := 237
	var size: Vector2 = root.get_visible_rect().size
	var c := size * 0.5
	var mx: float = (stage.ground_at(c) - stage.ground_at(c + Vector2(DRAG_PX, 0))).length()
	var mz: float = (stage.ground_at(c) - stage.ground_at(c + Vector2(0, DRAG_PX))).length()
	var step := maxf(mx, mz)
	var n := maxi(1, roundi(step))
	var jump := 0.0
	for j in nz:
		for i in nx:
			var k := j * nx + i
			if i + n < nx:
				jump = maxf(jump, absf(h[k + n] - h[k]))
			if j + n < nz:
				jump = maxf(jump, absf(h[k + n * nx] - h[k]))
	if step < 1.0:
		jump *= step  # (a frame pans less than the grid's metre: the aim changes at most its slope times that)
	var probe: Vector3 = stage.camera_target
	probe.y = WorldAim.height(stage, probe)
	var before_px: Vector2 = stage.camera.unproject_position(probe)
	stage.camera.position += Vector3.UP * jump
	var after_px: Vector2 = stage.camera.unproject_position(probe)
	stage.camera.position -= Vector3.UP * jump
	return {"m_per_frame_x": snappedf(mx, 0.01), "m_per_frame_z": snappedf(mz, 0.01),
		"aim_jump_per_frame_m": snappedf(jump, 0.001), "picture_jump_px": snappedf(before_px.distance_to(after_px), 0.01)}


## Drags across the Kamneklyk hills and the reverse view of Velkor's ridge.
func aim_fingers(stage) -> Dictionary:
	var anchors := {}
	for zoom in AIM_ZOOMS:
		var worst_px := 0.0
		var worst_case := ""
		var counted := 0
		var reanchored := 0
		var errors := PackedFloat32Array()
		for hill: Vector2 in KAMNEKLYK + [VELKOR_RIDGE]:
			for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
				stage.world_yaw = PI if hill == VELKOR_RIDGE else 0.0
				stage.zoom = zoom
				stage.target = Vector3(hill.x, 0.0, hill.y)
				stage.update_camera(0.0, true)
				var size: Vector2 = root.get_visible_rect().size
				var finger := size * 0.5 - dir * size.y * 0.3
				var far_pt: Vector3 = stage.ground_at(finger)
				stage.target = Vector3(clampf(2.0 * hill.x - far_pt.x, -147, 147), 0.0, clampf(2.0 * hill.y - far_pt.z, -118, 118))
				stage.update_camera(0.0, true)
				var land := terrain_under(stage, finger)
				if land == Vector3.INF:
					continue
				var steps := int(size.y * 0.6 / DRAG_PX)
				for f in steps:
					var next := finger + dir * DRAG_PX
					stage.drag_between(finger, next)
					finger = next
					if stage.camera.is_position_behind(land):
						continue
					# a nearer slope came between the camera and the anchor: the finger now holds that land
					var under := terrain_under(stage, finger)
					if under != Vector3.INF and under.distance_to(land) > 0.5 and stage.camera.global_position.distance_to(under) < stage.camera.global_position.distance_to(land) - 0.5:
						reanchored += 1
						land = under
						continue
					counted += 1
					var err: float = stage.camera.unproject_position(land).distance_to(finger)
					errors.append(err)
					if err > worst_px:
						worst_px = err
						worst_case = "hill (%.0f, %.0f) drag %s frame %d" % [hill.x, hill.y, str(dir), f]
		errors.sort()
		anchors[str(int(zoom))] = {"worst_px": snappedf(worst_px, 0.01), "p95_px": snappedf(errors[int(errors.size() * 0.95)] if errors.size() > 0 else 0.0, 0.01),
			"at": worst_case, "frames": counted, "reanchored": reanchored}
	return anchors


## Every target on a 2 m grid, every zoom, yaws 0/90/180/270: the eye or a near-view point under the terrain, the eye
## under the scenery's tops (WorldAim's envelope less its clearance, before the slope limit: the raw tops).
func aim_inside(stage) -> Dictionary:
	var eye_in := 0
	var near_in := 0
	var poses := 0
	var scenery_in := 0
	var worst_clear := INF
	for zoom in AIM_ZOOMS:
		stage.zoom = zoom
		for yaw_deg in [0.0, 90.0, 180.0, 270.0]:
			stage.world_yaw = deg_to_rad(yaw_deg)
			stage.target = Vector3.ZERO
			stage.update_camera(0.0, true)
			var dir := Vector3(0.0, sin(WorldAim.TILT), cos(WorldAim.TILT)).rotated(Vector3.UP, deg_to_rad(yaw_deg))
			var forward := -dir
			var side := forward.cross(Vector3.UP).normalized()
			var up := side.cross(forward).normalized()
			var size: Vector2 = root.get_visible_rect().size
			var half_v := tan(deg_to_rad(stage.camera.fov) * 0.5)
			var half_h := half_v * size.x / size.y
			var rays: Array = []
			for c: Vector2 in [Vector2.ZERO, Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
				rays.append((forward + side * c.x * half_h + up * c.y * half_v).normalized())
			for z in range(-118, 119, 2):
				for x in range(-147, 148, 2):
					var t := Vector3(x, 0, z)
					t.y = WorldAim.height(stage, t)
					var pitch := WorldAim.tilt(stage, t, zoom)
					var pivot := Basis(side, WorldAim.TILT - pitch)
					var eye: Vector3 = t + (pivot * dir) * zoom
					poses += 1
					var ground: float = stage.terrain_y(eye)
					worst_clear = minf(worst_clear, eye.y - ground)
					if eye.y <= ground + 0.05:
						eye_in += 1
					for r: Vector3 in rays:
						var q: Vector3 = eye + (pivot * r) * WorldAim.FRUSTUM_NEAR
						if q.y <= float(stage.terrain_y(q)) + 0.05:
							near_in += 1
							break
					if eye.y < scenery_top(stage, eye.x, eye.z):
						scenery_in += 1
	return {"poses": poses, "eye_in_land": eye_in, "near_in_land": near_in, "eye_in_scenery": scenery_in, "least_eye_clearance_m": snappedf(worst_clear, 0.01)}


## The tallest tree or rock standing over (x, z) (world_aim.gd's sources), the terrain where none.
var _tops := PackedFloat32Array()
func scenery_top(stage, x: float, z: float) -> float:
	if _tops.is_empty():
		_tops = raw_tops(stage)
	var i := clampi(roundi((x + 150.0) / 1.25), 0, 240)
	var j := clampi(roundi((z + 120.0) / 1.25), 0, 192)
	return _tops[j * 241 + i]


func raw_tops(stage) -> PackedFloat32Array:
	var g: PackedFloat32Array = stage.world_heights.duplicate()
	var specs: Dictionary = stage.data.get("environmentModels", {})
	for item: Dictionary in stage.data.get("environment", []):
		var id := String(item.get("id", ""))
		var spec: Dictionary = specs.get(id, {})
		if spec.is_empty() or (spec.get("detail", false) and not spec.get("tree", false)):
			continue
		if BeastGlades.world_covers(item, spec, MarchLanes.world_table()):
			continue  # (not drawn: a world creature's glade)
		var scale := float(item.get("scale", 1.0))
		var top := 0.0
		var reach := 0.0
		if OwnerTrees.WORLD_TREES.has(id):
			top = float(OwnerTrees.WORLD_TREES[id][1]) * scale
			reach = 0.3 * top
		else:
			var box: AABB = WorldAim._model_box(String(spec.get("near", "")), id)
			top = box.end.y * scale
			reach = maxf(maxf(absf(box.position.x), absf(box.end.x)), maxf(absf(box.position.z), absf(box.end.z))) * scale
		var y := float(item.get("y", 0.0)) + top
		for j in range(maxi(0, floori((float(item.z) - reach + 120.0) / 1.25)), mini(192, ceili((float(item.z) + reach + 120.0) / 1.25)) + 1):
			for i in range(maxi(0, floori((float(item.x) - reach + 150.0) / 1.25)), mini(240, ceili((float(item.x) + reach + 150.0) / 1.25)) + 1):
				var dx := -150.0 + i * 1.25 - float(item.x)
				var dz := -120.0 + j * 1.25 - float(item.z)
				if dx * dx + dz * dz <= reach * reach:
					g[j * 241 + i] = maxf(g[j * 241 + i], y)
	return g


## Each fight alone, framed as main.gd frames it (target on it, zoom 36, default yaw): the void in the picture and
## its beast and crowd ring in the picture.
func aim_framings(stage, sites: Array, mode: String, fighting: Dictionary) -> Dictionary:
	var with_void := 0
	var out_of_frame := 0
	var per := {}
	for site: Dictionary in sites:
		WorldAim.fights.clear()
		WorldAim.clock = 0.0
		var one := {"world": {"armies": [aim_army(site)]}}
		WorldAim.take(stage, one, 1000.0)
		WorldAim.take(stage, one, 1000.0 + WorldAim.EASE_MS + 10.0)
		var at := Vector3(float(site.position.x), 0.0, float(site.position.z))
		stage.world_yaw = 0.0
		stage.zoom = 36.0
		stage.target = at
		stage.update_camera(0.0, true)
		# main.gd focus_fight's framing
		var framed: Dictionary = WorldAim.framing(stage, at, 36.0) if mode == "fights" else {"offset": Vector3.ZERO, "zoom": 36.0}
		var bias: Vector3 = framed.offset
		stage.target = at + bias
		stage.zoom = float(framed.zoom)
		stage.update_camera(0.0, true)
		var v := void_share(stage)
		var size: Vector2 = root.get_visible_rect().size
		var feet := Vector3(at.x, stage.terrain_y(at), at.z)
		var ok := true
		for k in 9:
			var p := feet + (Vector3.UP * 2.6 if k == 8 else Vector3(cos(k * PI / 4.0), 0.0, sin(k * PI / 4.0)) * FRAME_RING)
			if k < 8:
				p.y = stage.terrain_y(p)
			var q: Vector2 = stage.camera.unproject_position(p)
			ok = ok and not stage.camera.is_position_behind(p) and q.x > 20 and q.y > 20 and q.x < size.x - 20 and q.y < size.y - 20
		per[str(site.id)] = {"void": snappedf(v, 0.0001), "in_frame": ok, "aim": snappedf(WorldAim.height(stage, stage.camera_target), 0.01), "shift_m": snappedf(bias.length(), 0.1), "zoom": framed.zoom}
		with_void += 1 if v > 0.0 else 0
		out_of_frame += 0 if ok else 1
	aim_mode(stage, mode, fighting)
	return {"fights": sites.size(), "with_void": with_void, "out_of_frame": out_of_frame, "per": per}


## The terrain point under a screen position (ray march to the heightfield), INF when the ray misses it.
func terrain_under(stage, screen: Vector2) -> Vector3:
	var o: Vector3 = stage.camera.project_ray_origin(screen)
	var d: Vector3 = stage.camera.project_ray_normal(screen)
	var t := 0.0
	var prev := o
	while t < 3000.0:
		var q := o + d * t
		if absf(q.x) > 150.0 or absf(q.z) > 120.0:
			if q.y < -5.0:
				return Vector3.INF
		elif q.y <= stage.terrain_y(q):
			# refine between prev and q
			var a := prev
			var b := q
			for i in 12:
				var m := (a + b) * 0.5
				if m.y <= stage.terrain_y(m):
					b = m
				else:
					a = m
			return b
		prev = q
		t += 0.5
	return Vector3.INF


## Optional rendered regression. Paint everything beyond the water atlas magenta
## and detect exposed pixels. The control deliberately hides the bank for one frame.
func edge_render(stage) -> void:
	if DisplayServer.get_name() == "headless":
		check(false, "world: --render-edge requires a renderer")
		return
	var bank := stage.get_node("WorldEdgeClouds") as MeshInstance3D
	var water := stage.get_node("Water") as MeshInstance3D
	var material := water.material_override
	var mesh := water.mesh
	var marker := ShaderMaterial.new()
	marker.shader = Shader.new()
	marker.shader.code = """
shader_type spatial;
render_mode unshaded, fog_disabled;
varying vec2 point;
void vertex() { point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz; }
void fragment() {
	bool outside = abs(point.x) > 150.0 || abs(point.y) > 120.0;
	ALBEDO = outside ? vec3(1., 0., 1.) : vec3(0., 0.2, 0.25);
}
"""
	var ocean := PlaneMesh.new()
	ocean.size = Vector2(4000.0, 4000.0)
	water.mesh = ocean
	water.material_override = marker
	root.size = window_size
	await process_frame
	var missed := 0
	for k in range(-1, EDGE_TARGETS.size()):
		var at: Vector2 = EDGE_TARGETS[1 if k < 0 else k]
		stage.target = Vector3(at.x, 0.0, at.y)
		stage.world_yaw = deg_to_rad(k * 47.0)
		stage.zoom = [15.0, 36.0, 132.0, 500.0][posmod(k, 4)]
		stage.update_camera(0.0, true)
		bank.visible = k >= 0
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		var pink := 0
		for j in image.get_height():
			for i in image.get_width():
				var c := image.get_pixel(i, j)
				if c.r > 0.65 and c.b > 0.65 and c.g < 0.25:
					pink += 1
		if k < 0:
			check(pink > 1000, "world: marker exposed without the bank (%d pixels)" % pink)
		else:
			missed += pink
	check(missed == 0, "world: %d rendered edge marker pixels exposed" % missed)
	water.material_override = material
	water.mesh = mesh
	if not shots.is_empty():
		DirAccess.make_dir_recursive_absolute(shots)
		for k in [1, 6, 7]:
			var at: Vector2 = EDGE_TARGETS[k]
			stage.target = Vector3(at.x, 0.0, at.y)
			stage.world_yaw = deg_to_rad(k * 37.0)
			stage.zoom = 68.0
			stage.update_camera(0.0, true)
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("%s/%sedge_%d.png" % [shots, tag, k])


## Exercise the actual drawn shell. A ray must strike the terrain or a fully
## opaque part of the bank before meeting the water plane outside the atlas.
## Use the imported ground triangles, not an approximation based on the shore texel.
var _bank_body := RID()
var _water_rays := 0
var _uncovered := 0

func prepare_edge(stage) -> void:
	var bank := stage.get_node_or_null("WorldEdgeClouds") as MeshInstance3D
	if not check(bank != null and bank.is_visible_in_tree() and bank.mesh != null and bank.material_override is ShaderMaterial,
			"world: cloud bank built and visible"):
		return
	add_body(bank.mesh, bank.global_transform, "cloud", false)
	_bank_body = _bodies.back()
	add_world_terrain(stage)
	check(_bodies.size() > 1, "world: terrain triangles loaded")
	await physics_frame
	await physics_frame


func add_world_terrain(stage) -> void:
	for node: Node in stage.find_children("*", "MeshInstance3D", true, false):
		var m := node as MeshInstance3D
		var material := m.material_override as ShaderMaterial
		if material and material.shader == stage.BIOME_SHADER:
			add_body(m.mesh, m.global_transform, "land", false)


func ray_exposed(camera: Camera3D, screen: Vector2) -> bool:
	var o := camera.project_ray_origin(screen)
	var d := camera.project_ray_normal(screen)
	if d.y >= -0.0001:
		return true
	var w := o + d * ((o.y - WorldEdge.WATER) / -d.y)
	if absf(w.x) <= 150.0 and absf(w.z) <= 120.0:
		return false
	_water_rays += 1
	var space := root.world_3d.direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(o, w)
	var hit := space.intersect_ray(ray)
	while not hit.is_empty() and hit.rid == _bank_body:
		var at: Vector3 = hit.position
		if absf(at.x) >= 148.5 or absf(at.z) >= 118.5:
			return false  # shader guarantees full opacity within 1.5 m of the boundary
		# A ridge can put translucent wisps in front of terrain or another part of the bank.
		# Continue from this hit so an intervening wisp never counts as coverage by itself.
		ray.from = at + d * 0.002
		hit = space.intersect_ray(ray)
	if hit.is_empty():
		_uncovered += 1
		if WorldAim.floor_on and _uncovered <= 5:
			print("EXPOSED eye ", o, " direction ", d, " landing ", w)
		return true
	return false


func run_edge(data: Dictionary) -> void:
	var state: Dictionary = data.demo.duplicate(true)
	state.world.armies = []
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, state, "world", {})
	if OS.get_cmdline_user_args().has("--render-edge"):
		await edge_render(stage)
		return
	await prepare_edge(stage)
	for size: Vector2i in [Vector2i(1024, 768), Vector2i(1920, 1080), Vector2i(2560, 1080)]:
		root.size = size
		await process_frame
		var actual := root.get_visible_rect().size
		check(absf(actual.aspect() - Vector2(size).aspect()) < 0.01, "world: aspect %s (%s)" % [size, actual])
		var poses := 0
		var leaks := 0
		for target: Vector2 in EDGE_TARGETS:
			for yaw in [0, 39, 90, 124, 180, 217, 270, 315]:
				for zoom in [15, 36, 132, 500]:
					stage.target = Vector3(target.x, 0.0, target.y)
					stage.world_yaw = deg_to_rad(yaw)
					stage.zoom = zoom
					stage.update_camera(0.0, true)
					poses += 1
					for j in 11:
						for i in 19:
							if ray_exposed(stage.camera, actual * Vector2(i / 18.0, j / 10.0)):
								leaks += 1
		check(leaks == 0, "world: %s, %d camera poses, %d exposed edge rays" % [size, poses, leaks])
	check(_water_rays > 0, "world: rays that would land outside the atlas: %d" % _water_rays)
	clear_bodies()


## The share of a 48 × 24 grid where no terrain or cloud bank covers the atlas edge.
func void_share(stage) -> float:
	var size: Vector2 = root.get_visible_rect().size
	var miss := 0
	var n := 0
	for j in 24:
		for i in 48:
			var screen := Vector2((i + 0.5) / 48.0 * size.x, (j + 0.5) / 24.0 * size.y)
			n += 1
			if ray_exposed(stage.camera, screen):
				miss += 1
	return float(miss) / n


## Five stills of a drag across Kamneklyk I's hill (the fights' framing zoom 36, or another), west to east.
func aim_strip(stage, mode: String, zoom := 36.0) -> void:
	DirAccess.make_dir_recursive_absolute(shots)
	var hill: Vector2 = KAMNEKLYK[0]
	stage.world_yaw = 0.0
	stage.zoom = zoom
	stage.target = Vector3(hill.x - 20.0 * zoom / 36.0, 0.0, hill.y)
	stage.update_camera(0.0, true)
	var size: Vector2 = root.get_visible_rect().size
	var finger := Vector2(size.x * 0.85, size.y * 0.5)
	var per_still := 9 if zoom >= 30.0 else 20
	for k in 5:
		for i in 20:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("%s/aim_%s_z%d_%d.png" % [shots, mode, int(zoom), k])
		for f in per_still:
			var next := finger - Vector2(DRAG_PX, 0)
			stage.drag_between(finger, next)
			finger = next
			if finger.x < size.x * 0.1:
				finger = Vector2(size.x * 0.85, size.y * 0.5)
		finger = Vector2(size.x * 0.85, size.y * 0.5)


# -------------------------------------------------------------------------------------------- world

## The world map's creature sites (tests/beasts_1035/world_sites.json: the server's world62.mjs worldCreatureSites):
## each fights at both ends of its patrol, the camera on it looking along the default yaw (and --yaws).
const WORLD_SITES := "res://tests/beasts_1035/world_sites.json"
const WORLD_UNITS := {"ENG-01": 6, "ENG-02": 6, "ENG-03": 4, "ENG-04": 4, "ENG-06": 4}
var yaws: Array = [0.0]

func run_world(data: Dictionary) -> void:
	var sites: Array = JSON.parse_string(FileAccess.get_file_as_string(WORLD_SITES))
	var state: Dictionary = (data.demo as Dictionary).duplicate(true)
	state.world.armies = []
	state.world.encounters = []
	for site: Dictionary in sites:
		state.world.encounters.append({"id": site.id, "species": site.species, "spec": {"id": site.species, "name": site.species}, "level": site.level,
			"status": "alive", "position": site.position, "patrol": site.patrol, "hp": 1000})
	var stage = load("res://src/landscape.gd").new()
	stage.engage_sync = true
	root.add_child(stage)
	await stage.setup(data, state, "world", {})
	for i in 10:
		await process_frame
	var worst_beast := 1.0
	var worst_soldiers := 1.0
	var counted := 0
	for site: Dictionary in sites:
		if not only.is_empty() and not String(site.id).begins_with(only):
			continue
		var ends: Array = [site.position]
		if site.get("patrol") is Array and (site.patrol as Array).size() >= 2:
			ends = [site.patrol[0], site.patrol[1]]
		for q: Dictionary in ends:
			if point_filter != Vector2.INF and Vector2(float(q.x), float(q.z)).distance_to(point_filter) > 0.6:
				continue
			for yaw in yaws:
				for zoom in zooms:
					var row := await world_fight(stage, state, site, q, float(zoom), float(yaw))
					row.site = site.id
					rows.append(row)
					counted += 1
					worst_beast = minf(worst_beast, float(row.beast))
					worst_soldiers = minf(worst_soldiers, float(row.soldiers))
					print("FIGHT world %s at (%.1f, %.1f) zoom %d yaw %d: beast %.2f (raw %.2f), soldiers %.2f (raw %.2f) of %d (crowd %.1f m, plan %.1f m); hidden by %s; near: %s" % [site.id,
						float(q.x), float(q.z), int(zoom), roundi(rad_to_deg(float(yaw))), row.beast, row.beast_raw, row.soldiers, row.soldiers_raw, row.count, row.spread, row.clear, row.by, row.occluders])
	check(counted > 0 and worst_beast == 1.0, "world: every creature's body seen at its site from the camera, %d fights × zoom × yaw (worst %.2f %%)" % [counted, worst_beast * 100.0])
	check(counted > 0 and worst_soldiers == 1.0, "world: the fighting soldiers seen (worst %.2f %%)" % (worst_soldiers * 100.0))


func world_fight(stage, state: Dictionary, site: Dictionary, q: Dictionary, zoom: float, yaw: float) -> Dictionary:
	var fight: Dictionary = state.duplicate(true)
	var beast := Vector2(float(q.x), float(q.z))
	var from := beast + Vector2(1.0, 0.6).normalized() * 18.0
	var t0 := 1.9e12
	for row: Dictionary in fight.world.encounters:
		if row.id == site.id:
			row.position = {"x": beast.x, "z": beast.y}
			row.status = "reserved"
	fight.world.armies = [{"id": "qa-fight", "owner": fight.get("playerId", "qa"), "target": site.id, "name": "qa", "worldKind": site.species, "status": "fighting",
		"path": [{"x": from.x, "z": from.y}, {"x": beast.x, "z": beast.y}], "units": WORLD_UNITS, "count": 24, "startsAt": t0 - 6000.0, "arrivesAt": t0,
		"travelMs": 6000.0, "battleAt": t0, "battleEndsAt": t0 + 120000.0, "events": [], "fallen": []}]
	stage.army_routes.clear()
	stage.target = Vector3(beast.x, 1.0, beast.y)
	stage.zoom = zoom
	stage.world_yaw = yaw
	stage.update_camera(0.0, true)
	var t := t0 + 5000.0
	for i in 45:
		stage.present_creatures(fight, t, 1.0 / 30.0)
		stage.present_armies(fight, t)
		if framing and i == 1:
			# main.gd focus_fight's framing from round 11 (the fight is known to WorldAim now)
			var framed: Dictionary = WorldAim.framing(stage, Vector3(beast.x, 0.0, beast.y), zoom)
			stage.target = Vector3(beast.x, 1.0, beast.y) + framed.offset
			stage.zoom = framed.zoom
		stage.update_camera(1.0 / 30.0)  # (round 10: the aim's lift for the fight eases in, world_aim.gd)
		await process_frame
		t += 33.3
	if not shots.is_empty():
		DirAccess.make_dir_recursive_absolute(shots)
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("%s/%sworld_%s_%d_%d_z%d_y%d.png" % [shots, tag, site.id, roundi(beast.x), roundi(beast.y), int(zoom), roundi(rad_to_deg(yaw))])
	var result := await measure(stage, Vector3(beast.x, 0.0, beast.y), site.id, "qa-fight")
	var plan: Dictionary = stage.army_routes.get("qa-fight", {}).get("engage", {})
	result.clear = snappedf(float(plan.get("clear", 0.0)), 0.01)
	var spread := 0.0
	var actor: Node3D = stage.actors.get_node_or_null(NodePath("qa-fight"))
	if actor != null:
		for unit: Node in actor.get_children():
			if unit is Node3D and (unit as Node3D).visible:
				spread = maxf(spread, Vector2((unit as Node3D).global_position.x - beast.x, (unit as Node3D).global_position.z - beast.y).length())
	result.spread = snappedf(spread, 0.01)
	result.at = [snappedf(beast.x, 0.01), snappedf(beast.y, 0.01)]
	result.zoom = zoom
	result.yaw = yaw
	fight.world.armies = []
	for row: Dictionary in fight.world.encounters:
		row.status = "alive"
	stage.present_armies(fight, t)
	return result


# ----------------------------------------------------------------------------------------- overview

## A still of every lair of the town(s): the camera on the beast's home at each zoom, no fight (the glade as drawn).
func run_overview(data: Dictionary) -> void:
	var towns: Array = test_towns()
	var lairs: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LAIRS))
	ForestFlags.set_override(0 if legacy_forest else 1)
	ForestFlags.set_eager(0 if legacy_forest else 1)
	for town: Dictionary in towns:
		if not only.is_empty() and town.name != only:
			continue
		var state: Dictionary = (town.state as Dictionary).duplicate(true)
		var by_id := {}
		for lair: Dictionary in lairs.get(town.name, []):
			by_id[lair.id] = lair
		for e: Dictionary in state.encounters:
			var lair: Dictionary = by_id.get(e.id, {})
			if not lair.is_empty():
				e.home = lair.home
				e.patrol = lair.patrol
				e.position = lair.home
				e.status = "alive"
		state.armies = []
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, state, "city", {})
		var waited := 0
		while stage.forest_world != null and not stage.forest_world._built_ok and waited < 900:
			await process_frame
			waited += 1
		for e: Dictionary in state.encounters:
			var home := Vector2(float(e.home.x), float(e.home.z))
			if point_filter != Vector2.INF and home.distance_to(point_filter) > 0.6:
				continue
			for zoom in zooms:
				stage.target = stage.ground_point(Vector3(home.x, 0.0, home.y))
				stage.zoom = float(zoom)
				stage.update_camera(0.0, true)
				for i in 20:
					stage.present_creatures(state, float(state.serverTime), 1.0 / 30.0)
					await process_frame
				if not shots.is_empty():
					DirAccess.make_dir_recursive_absolute(shots)
					await RenderingServer.frame_post_draw
					root.get_texture().get_image().save_png("%s/%s%s_glade_%s%d_z%d.png" % [shots, tag, town.name, e.species, int(e.level), int(zoom)])
				print("OVERVIEW %s %s %d at (%.1f, %.1f) zoom %d" % [town.name, e.species, int(e.level), home.x, home.y, int(zoom)])
		for i in 30:
			await process_frame
		stage.free()
		await process_frame


# ------------------------------------------------------------------------------------------ patrols

const FieldSolids = preload("res://src/field_march/field_solids.gd")
const PATROL_TOLERANCE := 0.02

## Task #13: a beast's body (CreatureVisuals body: half length, half width, at its level's scale and the map's beast
## scale — the device's creature_body) as five discs along its heading, at 200 points of its patrol (the city's loop
## along route_for; the world's leg from one end to the other), against the solids the device and the server plan
## with (the city: FieldSolids with the glades; the world: the shared table's discs and boxes). A frame where a disc
## stands in a solid deeper than PATROL_TOLERANCE is a hit.
func run_patrols(data: Dictionary) -> void:
	var hits := 0
	var frames := 0
	var worst: Array = []
	if world:
		var sites: Array = JSON.parse_string(FileAccess.get_file_as_string(WORLD_SITES))
		var state: Dictionary = (data.demo as Dictionary).duplicate(true)
		state.world.armies = []
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, state, "world", {})
		var solids := FieldSolids.new()
		solids.with_cliffs = false
		MarchLanes.slice_override = 200000
		await solids.prepare(stage)
		for site: Dictionary in sites:
			var e := {"id": site.id, "species": site.species, "level": site.level}
			var ends: Array = site.patrol if site.get("patrol") is Array else [site.position, site.position]
			var a := Vector3(float(ends[0].x), 0.0, float(ends[0].z))
			var b := Vector3(float(ends[1].x), 0.0, float(ends[1].z))
			var heading := atan2(b.x - a.x, b.z - a.z)
			var site_hits := 0
			var deepest := 0.0
			var what := ""
			for k in 201:
				var p := a.lerp(b, k / 200.0)
				var depth := body_depth(stage, solids, e, p, heading)
				frames += 1
				if depth > PATROL_TOLERANCE:
					site_hits += 1
					if depth > deepest:
						deepest = depth
						what = load("res://qa_solids_1035.gd").nearest_solid(solids, Vector2(p.x, p.z))
			hits += site_hits
			rows.append({"site": site.id, "frames": 201, "hits": site_hits, "worst_m": snappedf(deepest, 0.01), "what": what})
			if site_hits > 0:
				worst.append("%s %d frames, %.2f m: %s" % [site.id, site_hits, deepest, what])
		stage.free()
		print("PATROLS world: %d creature body-frames in a solid of %d (%s)" % [hits, frames, "; ".join(PackedStringArray(worst))])
		check(frames > 0 and hits == 0, "world: no creature's body in a solid along its patrol (%d frames, %d in a solid)" % [frames, hits])
		return
	var towns: Array = test_towns()
	var lairs: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LAIRS))
	ForestFlags.set_override(0 if legacy_forest else 1)
	ForestFlags.set_eager(0 if legacy_forest else 1)
	for town: Dictionary in towns:
		if not only.is_empty() and town.name != only:
			continue
		var state: Dictionary = (town.state as Dictionary).duplicate(true)
		var by_id := {}
		for lair: Dictionary in lairs.get(town.name, []):
			by_id[lair.id] = lair
		for e: Dictionary in state.encounters:
			var lair: Dictionary = by_id.get(e.id, {})
			if not lair.is_empty():
				e.home = lair.home
				e.patrol = lair.patrol
				e.position = lair.home
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, state, "city", {})
		var waited := 0
		while stage.forest_world != null and not stage.forest_world._built_ok and waited < 900:
			await process_frame
			waited += 1
		var solids := FieldSolids.new()
		solids.meadow = OwnerTrees.yard_context(state.city, data)
		MarchLanes.slice_override = 200000
		await solids.prepare(stage)
		for e: Dictionary in state.encounters:
			var path: Array = e.get("patrol", [])
			if path.size() < 2:
				continue
			var route: Dictionary = stage.route_for(path)
			var beast_hits := 0
			var deepest := 0.0
			var what := ""
			var clear := INF
			for k in 201:
				var f := k / 200.0
				var p: Vector3 = stage.along_route(route, f)
				var depth := body_depth(stage, solids, e, p, stage.patrol_heading(route, f))
				clear = minf(clear, solids.clearance(Vector2(p.x, p.z), 8.0))
				frames += 1
				if depth > PATROL_TOLERANCE:
					beast_hits += 1
					if depth > deepest:
						deepest = depth
						what = load("res://qa_solids_1035.gd").nearest_solid(solids, Vector2(p.x, p.z))
			hits += beast_hits
			rows.append({"town": town.name, "beast": "%s %d" % [e.species, int(e.level)], "frames": 201, "hits": beast_hits, "worst_m": snappedf(deepest, 0.01),
				"centre_clear_m": snappedf(clear, 0.01), "what": what})
			print("PATROL %s %s %d: %d of 201 body-frames in a solid (deepest %.2f m%s); the patrol line clears every solid by %.2f m" % [town.name, e.species, int(e.level), beast_hits, deepest,
				(": " + what) if not what.is_empty() else "", clear])
			if beast_hits > 0:
				worst.append("%s %s %d" % [town.name, e.species, int(e.level)])
		for i in 30:
			await process_frame
		stage.free()
		await process_frame
	check(frames > 0 and hits == 0, "city%s: no beast's body in a solid along its patrol (%d frames, %d in a solid%s)" % [" [1021 forest]" if legacy_forest else "", frames, hits,
		(": " + ", ".join(PackedStringArray(worst))) if not worst.is_empty() else ""])


## How deep the beast's body (five discs along its heading) stands in a solid at p.
func body_depth(stage, solids, e: Dictionary, p: Vector3, heading: float) -> float:
	var body: Vector2 = stage.creature_body(e)
	var ahead := Vector2(sin(heading), cos(heading))
	var reach := maxf(0.0, body.x - body.y)
	var worst := 0.0
	for k in 5:
		var c := Vector2(p.x, p.z) + ahead * lerpf(-reach, reach, k / 4.0)
		worst = maxf(worst, body.y - solids.clearance(c, body.y + 0.05))
	return worst


# -------------------------------------------------------------------------------------------- count

## Per test town (its lairs as the server gives them): what is drawn without the glades and with them — the forest
## layer's instances by kind (trees, understory, large understory: rocks, fallen trunks, ledges, stumps) and the
## resource trees offered for felling; --legacy-forest: the 1021 forest's trees, understory and meadow rocks.
func run_count(data: Dictionary) -> void:
	var towns: Array = test_towns()
	var lairs: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LAIRS))
	ForestFlags.set_override(0 if legacy_forest else 1)
	ForestFlags.set_eager(0 if legacy_forest else 1)
	for town: Dictionary in towns:
		if not only.is_empty() and town.name != only:
			continue
		var state: Dictionary = (town.state as Dictionary).duplicate(true)
		var by_id := {}
		for lair: Dictionary in lairs.get(town.name, []):
			by_id[lair.id] = lair
		for e: Dictionary in state.encounters:
			var lair: Dictionary = by_id.get(e.id, {})
			if not lair.is_empty():
				e.home = lair.home
				e.patrol = lair.patrol
				e.position = lair.home
		var counts: Array = []
		for on in [false, true]:
			BeastGlades.enabled = on
			BeastGlades.key = "-"
			var stage = load("res://src/landscape.gd").new()
			root.add_child(stage)
			await stage.setup(data, state, "city", {})
			var waited := 0
			while stage.forest_world != null and not stage.forest_world._built_ok and waited < 900:
				await process_frame
				waited += 1
			var c := {"offered": stage.selectable_trees.size()}
			if stage.forest_world != null:
				var canopy = stage.forest_world.canopy
				for cell in canopy.cell_buffers:
					for mesh_index in canopy.cell_buffers[cell]:
						var kind: String = ["trees", "understory", "stumps", "rocks_logs"][int(canopy.meshes[mesh_index].kind)]
						c[kind] = int(c.get(kind, 0)) + (canopy.cell_buffers[cell][mesh_index] as PackedFloat32Array).size() / ForestCanopy.STRIDE
			else:
				var felled := {}
				for id in state.city.get("progress", {}).get("felled", []):
					felled[id] = true
				c.trees = stage.eligible_trees.filter(func(entry): return not felled.has(entry.tree.id)).size()
				for mmi: Node in stage.city_ground_detail.find_children("*", "MultiMeshInstance3D", true, false):
					var m := mmi as MultiMeshInstance3D
					var kind := "meadow_rocks" if m.material_override == stage.meadow_stone else "understory_and_grass"
					c[kind] = int(c.get(kind, 0)) + m.multimesh.instance_count
			counts.append(c)
			for i in 30:
				await process_frame
			stage.free()
			await process_frame
		var lost := {}
		for key in counts[0]:
			lost[key] = int(counts[0][key]) - int(counts[1].get(key, 0))
		rows.append({"town": town.name, "without": counts[0], "with": counts[1], "lost": lost})
		print("COUNT %s%s: without glades %s; with %s; lost %s" % [town.name, " [1021 forest]" if legacy_forest else "", counts[0], counts[1], lost])
	BeastGlades.enabled = true


# ---------------------------------------------------------------------------------------- adventure

const GUARDIAN_HALF := Vector3(2.6, 1.3, 1.0)   # m: a Tenerys III's half box (long, tall, wide)
const SQUAD_RING := 3.6
const SQUAD := 8
var _faded_keys := {}

func run_adventure(data: Dictionary) -> void:
	var towns: Array = test_towns()
	ForestFlags.set_override(1)
	ForestFlags.set_eager(1)
	var worst_beast := 1.0
	var worst_soldiers := 1.0
	var counted := 0
	var town: Dictionary = towns[1]
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, town.state, "city", {})
	var waited := 0
	while stage.forest_world != null and not stage.forest_world._built_ok and waited < 900:
		await process_frame
		waited += 1
	var forest = stage.forest_world
	var occluders = forest.occluders
	for disc: Array in forest.glade_discs():
		var centre: Vector2 = disc[0]
		var y: float = stage.ground_point(Vector3(centre.x, 0.0, centre.y)).y
		for zoom in zooms:
			stage.target = Vector3(centre.x, y, centre.y)
			stage.zoom = float(zoom)
			stage.update_camera(0.0, true)
			for i in 5:
				await process_frame
			var camera: Camera3D = stage.camera
			var beast_c := Vector3(centre.x, y + GUARDIAN_HALF.y, centre.y)
			var targets: Array = [[Vector3(centre.x, y, centre.y), GUARDIAN_HALF.y * 2.0]]
			var squad: Array = []
			for k in SQUAD:
				var a := TAU * k / SQUAD
				var q := centre + Vector2(cos(a), sin(a)) * SQUAD_RING
				var feet: Vector3 = stage.ground_point(Vector3(q.x, 0.0, q.y))
				squad.append(feet)
				targets.append([feet, 2.0])
			_faded_keys.clear()
			var hits: Dictionary = occluders.query(targets) if BeastGlades.enabled else {}
			var ranked: Array = hits.keys()
			ranked.sort_custom(func(a, b): return hits[a].score > hits[b].score)
			for key in ranked.slice(0, occluders.MAX_FADED):
				_faded_keys[key] = true
			clear_bodies()
			add_occluders(stage, Vector3(centre.x, y, centre.y))
			await physics_frame
			await physics_frame
			var by := {}
			var b := [0, 0, 0]
			for p in ellipsoid_points(beast_c, GUARDIAN_HALF, camera, 64):
				var hit := sight(p, camera, by)
				b[0] += 1
				b[1] += 1 if hit.seen else 0
				b[2] += 1 if hit.seen_raw else 0
			var sq := [0, 0, 0]
			for feet: Vector3 in squad:
				var pts := ellipsoid_points(feet + Vector3.UP * 0.9, Vector3(0.35, 0.9, 0.35), camera, 16)
				var seen := 0
				var seen_raw := 0
				for p in pts:
					var hit := sight(p, camera, by)
					seen += 1 if hit.seen else 0
					seen_raw += 1 if hit.seen_raw else 0
				sq[0] += 1
				sq[1] += 1 if seen * 2 >= pts.size() else 0
				sq[2] += 1 if seen_raw * 2 >= pts.size() else 0
			clear_bodies()
			var row := {"place": [snappedf(centre.x, 0.1), snappedf(centre.y, 0.1)], "zoom": zoom, "beast": float(b[1]) / maxf(1.0, b[0]), "beast_raw": float(b[2]) / maxf(1.0, b[0]),
				"soldiers": float(sq[1]) / maxf(1.0, sq[0]), "soldiers_raw": float(sq[2]) / maxf(1.0, sq[0]), "faded": _faded_keys.size(), "by": by}
			rows.append(row)
			counted += 1
			worst_beast = minf(worst_beast, row.beast)
			worst_soldiers = minf(worst_soldiers, row.soldiers)
			print("FIGHT adventure place (%.1f, %.1f) zoom %d: guardian %.2f (raw %.2f), squad %.2f (raw %.2f); faded %d; hidden by %s" % [centre.x, centre.y, int(zoom), row.beast, row.beast_raw, row.soldiers, row.soldiers_raw, row.faded, by])
	_faded_keys.clear()
	for i in 30:
		await process_frame
	stage.free()
	check(counted > 0 and worst_beast >= BEAST_MIN, "adventure: the guardian seen at every place, %d fights × zoom (worst %.0f %%, target %.0f %%)" % [counted, worst_beast * 100.0, BEAST_MIN * 100.0])
	check(counted > 0 and worst_soldiers >= SOLDIERS_MIN, "adventure: the squad seen (worst %.0f %%, target %.0f %%)" % [worst_soldiers * 100.0, SOLDIERS_MIN * 100.0])


func ellipsoid_points(c: Vector3, r: Vector3, camera: Camera3D, n: int) -> Array:
	var out: Array = []
	var golden := PI * (3.0 - sqrt(5.0))
	for i in n:
		var y := 1.0 - (i + 0.5) / n * 2.0
		var rr := sqrt(1.0 - y * y)
		var unit := Vector3(cos(golden * i) * rr, y, sin(golden * i) * rr)
		var normal := (unit / r).normalized()
		if normal.dot(to_camera(camera, c + unit * r)) > 0.1:
			out.append(c + unit * r)
	return out


# ------------------------------------------------------------------------------------------ measure

## {beast, beast_raw, soldiers, soldiers_raw, count, by}: shares seen.
func measure(stage, at: Vector3, beast_id: String, army_id: String) -> Dictionary:
	clear_bodies()
	add_occluders(stage, at)
	await physics_frame
	await physics_frame
	var camera: Camera3D = stage.camera
	var by := {}
	var beast_node: Node3D = stage.creatures.get_node_or_null(NodePath(beast_id))
	var b := [0, 0, 0]
	if beast_node != null and beast_node.visible:
		for p in body_points(beast_node, camera, 64):
			var hit := sight(p, camera, by)
			b[0] += 1
			b[1] += 1 if hit.seen else 0
			b[2] += 1 if hit.seen_raw else 0
	var s := [0, 0, 0]
	var actor: Node3D = stage.actors.get_node_or_null(NodePath(army_id))
	if actor != null:
		for unit: Node in actor.get_children():
			if not (unit is Node3D) or not (unit as Node3D).visible or unit.name == &"Ferry":
				continue
			var pts := body_points(unit as Node3D, camera, 16)
			if pts.is_empty():
				continue
			var seen := 0
			var seen_raw := 0
			for p in pts:
				var hit := sight(p, camera, by)
				seen += 1 if hit.seen else 0
				seen_raw += 1 if hit.seen_raw else 0
			s[0] += 1
			s[1] += 1 if seen * 2 >= pts.size() else 0
			s[2] += 1 if seen_raw * 2 >= pts.size() else 0
	var kinds := {}
	for body in _info:
		var k: String = _info[body].kind + (" faded" if _info[body].faded else "")
		kinds[k] = int(kinds.get(k, 0)) + 1
	clear_bodies()
	var by_text := []
	for key in by:
		by_text.append("%s×%d" % [key, by[key]])
	return {"beast": float(b[1]) / maxf(1.0, b[0]), "beast_raw": float(b[2]) / maxf(1.0, b[0]), "beast_points": b[0],
		"soldiers": float(s[1]) / maxf(1.0, s[0]), "soldiers_raw": float(s[2]) / maxf(1.0, s[0]), "count": s[0], "by": ",".join(PackedStringArray(by_text)),
		"occluders": kinds}


## Points on the camera-facing half of the ellipsoid in the box of the node's meshes (world space).
func body_points(node: Node3D, camera: Camera3D, n: int) -> Array:
	var box := AABB()
	var first := true
	for mi: Node in node.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if not m.is_visible_in_tree() or m.mesh == null:
			continue
		var local := m.global_transform * m.mesh.get_aabb()
		box = local if first else box.merge(local)
		first = false
	if first:
		return []
	var c := box.get_center()
	var r := box.size * 0.5 * Vector3(0.8, 0.9, 0.8)
	var out: Array = []
	var golden := PI * (3.0 - sqrt(5.0))
	for i in n:
		var y := 1.0 - (i + 0.5) / n * 2.0
		var rr := sqrt(1.0 - y * y)
		var unit := Vector3(cos(golden * i) * rr, y, sin(golden * i) * rr)
		var p := c + unit * r
		var normal := (unit / Vector3(r.x, r.y, r.z).max(Vector3.ONE * 0.01)).normalized()
		if normal.dot(to_camera(camera, p)) > 0.1:
			out.append(p)
	return out


func to_camera(camera: Camera3D, p: Vector3) -> Vector3:
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return camera.global_basis.z.normalized()
	return (camera.global_position - p).normalized()


## The first thing between p and the camera: {seen (faded trees see-through), seen_raw}.
func sight(p: Vector3, camera: Camera3D, by: Dictionary) -> Dictionary:
	if world and framing and not camera.is_position_in_frustum(p):
		by["offscreen"] = int(by.get("offscreen", 0)) + 1
		return {"seen": false, "seen_raw": false}
	var space := root.world_3d.direct_space_state
	var dir := to_camera(camera, p)
	var far := 160.0 if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else camera.global_position.distance_to(p) - 0.5
	var exclude: Array[RID] = []
	var seen_raw := true
	for _try in 6:
		var query := PhysicsRayQueryParameters3D.create(p + dir * 0.05, p + dir * far)
		query.exclude = exclude
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			return {"seen": true, "seen_raw": seen_raw}
		var info: Dictionary = _info.get(hit.rid, {"kind": "other", "faded": false})
		seen_raw = false
		if info.faded:
			exclude.append(hit.rid)
			by["faded " + info.kind] = int(by.get("faded " + info.kind, 0)) + 1
			continue
		by[info.kind] = int(by.get(info.kind, 0)) + 1
		return {"seen": false, "seen_raw": false}
	return {"seen": true, "seen_raw": seen_raw}


func clear_bodies() -> void:
	for body in _bodies:
		PhysicsServer3D.free_rid(body)
	_bodies.clear()
	_info.clear()


func shape_of(mesh: Mesh) -> Shape3D:
	if not _shapes.has(mesh):
		_shapes[mesh] = mesh.create_trimesh_shape()
	return _shapes[mesh]


func add_body(mesh: Mesh, xform: Transform3D, kind: String, faded: bool) -> void:
	if mesh == null:
		return
	var shape := shape_of(mesh)
	if shape == null:
		return
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_add_shape(body, shape.get_rid(), Transform3D.IDENTITY)
	PhysicsServer3D.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, xform)
	PhysicsServer3D.body_set_space(body, root.world_3d.space)
	_bodies.append(body)
	_info[body] = {"kind": kind, "faded": faded}


## Everything near the fight that can stand between it and the camera.
func add_occluders(stage, at: Vector3) -> void:
	var centre := Vector2(at.x, at.z)
	# the forest layer's canopy: trees and large understory (rocks, fallen trunks, quarry ledges), LOD1 meshes,
	# a tree drawn faded for the fight (its instance hidden, forest_occluders.gd) flagged
	var forest = stage.forest_world
	if forest != null and forest.canopy != null:
		var canopy = forest.canopy
		for cell in canopy.cell_buffers.keys():
			if ForestCanopy.cell_center(cell).distance_to(centre) > REACH + ForestCanopy.CELL:
				continue
			# every instance of the cell (--fogged: only those the adventure's fog leaves drawn now)
			var buffers: Dictionary = canopy.visible_buffers(cell) if fogged else canopy.cell_buffers[cell]
			for mesh_index in buffers:
				var spec: Dictionary = canopy.meshes[mesh_index]
				var kind := int(spec.kind)
				if kind != ForestCanopy.KIND_TREE and kind != ForestCanopy.KIND_ROCK:
					continue
				var lods: Array = spec.lods
				var mesh: Mesh = lods[mini(1, lods.size() - 1)]
				var buffer: PackedFloat32Array = buffers[mesh_index]
				for n in buffer.size() / ForestCanopy.STRIDE:
					var o := n * ForestCanopy.STRIDE
					var origin := Vector3(buffer[o + 3], buffer[o + 7], buffer[o + 11])
					if Vector2(origin.x, origin.z).distance_to(centre) > REACH:
						continue
					var basis := Basis(Vector3(buffer[o], buffer[o + 4], buffer[o + 8]), Vector3(buffer[o + 1], buffer[o + 5], buffer[o + 9]),
						Vector3(buffer[o + 2], buffer[o + 6], buffer[o + 10]))
					var faded := buffer[o + 12] > 0.5 or _faded_keys.has("%d:%d:%.2f:%.2f" % [cell, mesh_index, origin.x, origin.z])
					add_body(mesh, Transform3D(basis, origin), "tree" if kind == ForestCanopy.KIND_TREE else "rock", faded)
		# the forest's landmarks (sites, ruins, the bridge): their own meshes
		var marks: Node = forest.get_node_or_null("Landmarks")
		if marks != null:
			add_meshes(marks, centre, "landmark")
	# the 1021 forest (deployments without the forest layer): its owner trees, as OwnerTrees.batch_city_forest places
	# them (a multimesh keeps no transforms without a screen), LOD1, the shader's own fade round the fight flagged
	if forest == null:
		var felled := {}
		for id in stage.forest_last_city.get("progress", {}).get("felled", []):
			felled[id] = true
		for entry: Dictionary in stage.eligible_trees:
			var tree: Dictionary = entry.tree
			var p: Vector3 = entry.p
			if felled.has(tree.id) or Vector2(p.x, p.z).distance_to(centre) > REACH:
				continue
			var look := OwnerTrees.resource_look(tree)
			var meshes := OwnerTrees.lods(int(look[0]))
			if meshes.is_empty():
				continue
			var xform := OwnerTrees.transform_for(p.x, p.y - 0.05, p.z, float(tree.angle), float(look[1]))
			add_body(meshes[mini(1, meshes.size() - 1)], xform, "tree", tree_dithered(stage, p))
	# buildings, the wall (its parts, city_walls.gd collect) and its gate
	add_meshes(stage.buildings, centre, "building")
	if stage.walls != null and stage.walls.visible:
		var parts := {}
		stage.walls.collect(parts)
		var wall_meshes: Dictionary = stage.walls.meshes()
		for key in parts:
			var part: Dictionary = parts[key]
			var mesh: Mesh = wall_meshes.get(part.mesh)
			for xform: Transform3D in part.get("transforms", []):
				if Vector2(xform.origin.x, xform.origin.z).distance_to(centre) <= REACH:
					add_body(mesh, xform, "wall", false)
	if is_instance_valid(stage.gate_node):
		add_meshes(stage.gate_node, centre, "wall")
	if stage.map_name == "world":
		add_world_scenery(stage, centre)
		if framing:
			add_world_terrain(stage)


## The world map's scenery as landscape.gd build_world_scenery places it (a multimesh keeps no transforms without a
## screen): its trees (OwnerTrees.batch_world_trees: the owner meshes, LOD3 as drawn near, their height) and every other
## item larger than a tuft (rocks, boulders, the rock massifs and spires, logs, fences, ruins: their own meshes);
## the battle focus fade of the owner trees (owner_tree.gdshader) flagged.
var _scenery_meshes := {}
func add_world_scenery(stage, centre: Vector2) -> void:
	var data: Dictionary = stage.data
	for item: Dictionary in data.environment:
		var p := Vector2(float(item.x), float(item.z))
		if p.distance_to(centre) > REACH:
			continue
		var id := String(item.id)
		if BeastGlades.world_covers(item, data.environmentModels.get(id, {}), MarchLanes.world_table()):
			continue  # not drawn: a creature's glade (build_world_scenery)
		if OwnerTrees.WORLD_TREES.has(id):
			var mapped: Array = OwnerTrees.WORLD_TREES[id]
			var meshes := OwnerTrees.lods(int(mapped[0]))
			if meshes.is_empty():
				continue
			var xform := OwnerTrees.transform_for(float(item.x), float(item.y), float(item.z), float(item.rotation), float(mapped[1]) * float(item.scale))
			add_body(meshes[mini(3, meshes.size() - 1)], xform, "tree", world_tree_faded(stage, xform.origin))
			continue
		var spec: Dictionary = data.environmentModels.get(id, {})
		if spec.is_empty() or bool(spec.get("detail", false)):
			continue
		if not _scenery_meshes.has(id):
			var list: Array = []
			var scene: Variant = load(String(spec.near)) if ResourceLoader.exists(String(spec.near)) else null
			if scene is PackedScene:
				var node: Node = (scene as PackedScene).instantiate()
				for mi: Node in node.find_children("*", "MeshInstance3D", true, false):
					var m := mi as MeshInstance3D
					if m.mesh != null:
						list.append([m.mesh, _local_of(m, node)])
				node.free()
			_scenery_meshes[id] = list
		var base: Transform3D = stage.model_transform(float(item.x), float(item.y), float(item.z), float(item.rotation), float(item.scale))
		for pair: Array in _scenery_meshes[id]:
			add_body(pair[0], base * (pair[1] as Transform3D), "rock" if id.contains("rock") or id.contains("stone") or id.contains("boulder") or id.contains("spire") else "scenery", false)


static func _local_of(node: Node3D, root_node: Node) -> Transform3D:
	var xform := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root_node:
		if n is Node3D:
			xform = (n as Node3D).transform * xform
		n = n.get_parent()
	return xform


## owner_tree.gdshader's keep on the world map: the battle focus and the march clearing mask (world creatures' glades).
func world_tree_faded(stage, origin: Vector3) -> bool:
	var keep := 1.0
	if stage.focus_radius > 0.0:
		var d := Vector2(origin.x - stage.focus_centre.x, origin.z - stage.focus_centre.z).length()
		keep = smoothstep(stage.focus_radius * 0.55, stage.focus_radius, d)
		if stage.focus_core_radius > 0.0:
			var dc := Vector2(origin.x - stage.focus_core.x, origin.z - stage.focus_core.z).length()
			keep = minf(keep, smoothstep(stage.focus_core_radius, stage.focus_core_radius * 1.3, dc))
	var area: Vector4 = stage.march_clear_area
	if area.w > 0.0 and stage.march_clear_image != null:
		var uv := (Vector2(origin.x, origin.z) - Vector2(area.x, area.y)) / area.z
		if uv.x > 0.0 and uv.y > 0.0 and uv.x < 1.0 and uv.y < 1.0:
			var px: int = stage.march_clear_image.get_width()
			var c: Color = stage.march_clear_image.get_pixel(clampi(int(uv.x * px), 0, px - 1), clampi(int(uv.y * px), 0, px - 1))
			keep = minf(keep, 1.0 - c.r)
	return keep < 0.5


func add_meshes(root_node: Node, centre: Vector2, kind: String) -> void:
	for node: Node in root_node.find_children("*", "MeshInstance3D", true, false):
		var m := node as MeshInstance3D
		if not m.is_visible_in_tree() or m.mesh == null or String(m.name).contains("ground"):
			continue
		var at := m.global_transform.origin
		var box := m.global_transform * m.mesh.get_aabb()
		if Vector2(box.get_center().x, box.get_center().z).distance_to(centre) > REACH + box.size.length() * 0.5:
			continue
		if box.size.y < 0.3:
			continue  # decals, flat ground pieces
		add_body(m.mesh, m.global_transform, kind, false)
	add_multimeshes(root_node, centre, kind, null)


func add_multimeshes(root_node: Node, centre: Vector2, kind: String, stage) -> void:
	var list: Array = root_node.find_children("*", "MultiMeshInstance3D", true, false)
	if root_node is MultiMeshInstance3D:
		list.append(root_node)
	for node in list:
		var mmi := node as MultiMeshInstance3D
		if not mmi.is_visible_in_tree() or mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var mm := mmi.multimesh
		var count := mm.visible_instance_count if mm.visible_instance_count >= 0 else mm.instance_count
		for i in count:
			var xform := mmi.global_transform * mm.get_instance_transform(i)
			if Vector2(xform.origin.x, xform.origin.z).distance_to(centre) > REACH:
				continue
			add_body(mm.mesh, xform, kind, stage != null and tree_dithered(stage, xform.origin))


## The owner-tree shader's own fade (owner_tree.gdshader: battle_focus, battle_focus_core, march_clear): a tree
## kept at less than half is drawn mostly see-through.
func tree_dithered(stage, origin: Vector3) -> bool:
	var keep := 1.0
	if stage.focus_radius > 0.0:
		var d := Vector2(origin.x - stage.focus_centre.x, origin.z - stage.focus_centre.z).length()
		keep = smoothstep(stage.focus_radius * 0.55, stage.focus_radius, d)
		if stage.focus_core_radius > 0.0:
			var dc := Vector2(origin.x - stage.focus_core.x, origin.z - stage.focus_core.z).length()
			keep = minf(keep, smoothstep(stage.focus_core_radius, stage.focus_core_radius * 1.3, dc))
	return keep < 0.5
