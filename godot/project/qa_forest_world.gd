extends SceneTree
## Headless QA for the «Лес потерянных» world layer.
##   godot --headless --path godot/project -s qa_forest_world.gd
## Builds the city Landscape directly (flag ON and OFF), then checks resource-id preservation,
## masks, layout/remap invariants, chunk selection + pinning, fog bit layout (fog.mjs), locked
## projection, heights continuity and the WORLD_API surface.

const BeastGlades = preload("res://src/beasts/beast_glades.gd")
const YardRule = preload("res://src/trees/yard_rule.gd")
const ForestFlags = preload("res://src/forest_rescue/world/forest_flags.gd")
const ForestMasks = preload("res://src/forest_rescue/world/forest_masks.gd")
const ForestFog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Rules = preload("res://src/forest_rescue/world/forest_layout_rules.gd")
const ForestOccluders = preload("res://src/forest_rescue/world/forest_occluders.gd")

var failures: Array[String] = []
var checks := 0
var notes: Dictionary = {}


func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		push_error("QA_FOREST_WORLD FAIL: " + detail)


func _initialize() -> void:
	call_deferred("run")


func build_city(data: Dictionary, flag_on: bool) -> Node3D:
	ForestFlags.set_override(1 if flag_on else 0)
	var stage: Node3D = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, data.demo, "city", {})
	# 1022: the city is built with the 1021 forest; the world layer is attached afterwards (lazy path).
	check(stage.forest_world == null, "the city build itself creates no forest_world (lazy layer)")
	if flag_on:
		var legacy_trees: Node = stage.trees.get("node")
		check(legacy_trees != null and legacy_trees.find_child("Canopy", true, false) == null, "the city opens with the 1021 forest")
		await stage.attach_forest_world()
		check(stage.forest_attach_state == "attached", "world layer attached after the city: " + stage.forest_attach_state)
		check(not is_instance_valid(legacy_trees), "the 1021 trees are replaced once the kit forest is built")
		check(stage.find_child("ForestReplaced", true, false) == null, "no replaced forest group left behind")
	return stage


## 1022: every resource the two layers preload (transitively) is in ForestFlags.GAME_LAYER / WORLD_LAYER,
## leaves before the scripts that preload them, so load_staged() never compiles a whole layer in one frame.
func check_layer_lists() -> void:
	# This QA constructs Landscape directly. In the actual game main.gd owns
	# the map handshake before either forest layer can start. Check the
	# dependency in that entry point, then reproduce its cache state here.
	var profile_path := "res://src/map_profile.gd"
	check(_preloads("res://src/main.gd").has(profile_path), "main must preload map selection before the forest")
	var profile := ResourceLoader.load(profile_path) as Script
	check(profile != null and profile.can_instantiate() and ResourceLoader.has_cached(profile_path), "map selection compiled and cached")
	for entry in [[ForestFlags.GAME_LAYER, ForestFlags.GAME_LAYER_SCRIPT], [ForestFlags.WORLD_LAYER, ForestFlags.WORLD_LAYER_SCRIPT]]:
		var listed: Array = entry[0]
		var wanted: Array = []
		_preload_order(String(entry[1]), {}, wanted)
		for path in wanted:
			# forest_flags.gd is preloaded by landscape.gd / main.gd themselves (tiny, no dependencies).
			var always_loaded: bool = path == "res://src/forest_rescue/world/forest_flags.gd" or \
				(ResourceLoader.has_cached(path) and not String(path).begins_with("res://src/forest_rescue"))
			check(listed.has(path) or always_loaded,
				"%s preloads %s: missing from its staged list" % [String(entry[1]).get_file(), path])
		var position := {}
		for i in listed.size():
			position[listed[i]] = i
		for path in wanted:
			for dep in _preloads(path):
				if position.has(path) and position.has(dep):
					check(position[dep] < position[path], "staged order: %s before %s" % [dep.get_file(), String(path).get_file()])
		check(listed.back() == entry[1], "staged list ends with " + String(entry[1]).get_file())


static func _preloads(path: String) -> Array:
	var out: Array = []
	if not (path.ends_with(".gd") or path.ends_with(".gdshader") or path.ends_with(".gdshaderinc")):
		return out
	var regex := RegEx.create_from_string("preload\\(\"(res://[^\"]+)\"\\)")
	for line in FileAccess.get_file_as_string(path).split("\n"):
		if line.strip_edges().begins_with("#"):
			continue
		for m in regex.search_all(line):
			if not out.has(m.get_string(1)):
				out.append(m.get_string(1))
	return out


static func _preload_order(path: String, seen: Dictionary, out: Array) -> void:
	if seen.has(path):
		return
	seen[path] = true
	for dep in _preloads(path):
		_preload_order(dep, seen, out)
	out.append(path)


func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	check_layer_lists()
	# ---- Rollback: flag OFF builds the legacy forest and no world layer -----------------------
	var legacy: Node3D = await build_city(data, false)
	check(legacy.forest_world == null, "flag OFF must not create forest_world")
	var legacy_ids := {}
	for tree in legacy.selectable_trees:
		legacy_ids[tree.id] = tree
	var legacy_batches: int = legacy.render_batches.size()
	legacy.free()
	# ---- Flag ON -----------------------------------------------------------------------------
	var stage: Node3D = await build_city(data, true)
	var world: Node3D = stage.forest_world
	check(world != null, "flag ON must create stage.forest_world")
	if world == null:
		finish()
		return
	# WORLD_API surface (exact names).
	for method in ["apply_adventure", "is_locked", "height_at", "ground_point", "site_anchor", "poi_position",
			"route_points", "actors_root", "props_root", "fog_cleared_at", "play_entrance_reveal", "set_reduced_motion",
			"pin_area", "unpin_area", "focus_bounds", "set_boss_arena_state", "set_site_post_state", "perf_snapshot"]:
		check(world.has_method(method), "WORLD_API method missing: " + method)
	check(world.has_signal("world_ready") and world.has_signal("fog_reveal_finished"), "WORLD_API signals missing")
	# ---- Resource trees: every id kept, same felled/pickable set, remapped outer positions ----
	var ids := {}
	for tree in stage.selectable_trees:
		ids[tree.id] = tree
	var woods := {}
	for tree in data.woods:
		woods[tree.id] = tree
	check(ids.size() == legacy_ids.size(), "pickable resource ids changed: %d vs legacy %d" % [ids.size(), legacy_ids.size()])
	var missing := 0
	var changed_fields := 0
	var inner_moved := 0
	var outer_displacements := PackedFloat32Array()
	var inner_jitter := PackedFloat32Array()
	var on_old_point := 0
	for id in legacy_ids:
		if not ids.has(id):
			missing += 1
			continue
		var a: Dictionary = legacy_ids[id]
		var b: Dictionary = ids[id]
		for field in ["name", "wood", "xp", "durationMs", "level", "variant", "village"]:
			if a.get(field) != b.get(field):
				changed_fields += 1
		# Both layers pick at the drawn position. Measure the plan against the original resource data.
		var original: Array = woods[id].p
		var old := Vector2(float(original[0]), float(original[2]))
		var now := Vector2(float(b.p[0]), float(b.p[2]))
		check(Vector2(float(a.p[0]), float(a.p[2])).distance_to(now) < 0.01, "pick position changed on layer swap for " + id)
		if maxf(absf(old.x), absf(old.y)) <= 56.0:
			# layout v2: inner (±56) trees are jittered off the spiral rows by ≤ 3.5 m, same id
			inner_jitter.append(old.distance_to(now))
			if old.distance_to(now) > Rules.MAX_INNER_JITTER + 0.01:
				inner_moved += 1
		else:
			outer_displacements.append(old.distance_to(now))
			if old.distance_to(now) < 0.5:
				on_old_point += 1
		var visual: Vector3 = world.resource_tree_position(id)
		check(Vector2(visual.x, visual.z).distance_to(now) < 0.01, "pick position != rendered position for " + id)
	check(missing == 0, "resource ids missing after remap: %d" % missing)
	check(changed_fields == 0, "resource tree fields changed: %d" % changed_fields)
	check(inner_moved == 0, "inner (±56) resource trees moved more than %.1f m: %d" % [Rules.MAX_INNER_JITTER, inner_moved])
	inner_jitter.sort()
	notes.inner_jitter = {"count": inner_jitter.size(), "median_m": inner_jitter[inner_jitter.size() / 2] if not inner_jitter.is_empty() else 0.0,
		"max_m": inner_jitter[-1] if not inner_jitter.is_empty() else 0.0}
	outer_displacements.sort()
	var n := outer_displacements.size()
	check(n > 1000, "too few outer resource trees checked: %d" % n)
	var off_rows := 1.0 - float(on_old_point) / maxf(1.0, n)
	check(off_rows >= 0.9, "old spiral rows: only %.1f%% of outer trees moved ≥0.5 m" % (off_rows * 100.0))
	notes.remap = {"outer": n, "median_m": outer_displacements[n / 2], "p95_m": outer_displacements[int(n * 0.95)],
		"max_m": outer_displacements[n - 1], "moved_ge_0_5m_pct": off_rows * 100.0}
	# Spiral-row metric: nearest-neighbour regularity of outer instances vs. the legacy layout.
	var layout: Dictionary = world.layout
	check(layout.get("layoutId", "") == Rules.LAYOUT_ID and int(layout.get("layoutVersion", 0)) == Rules.LAYOUT_VERSION, "layout id/version mismatch")
	# The static remap retains trees covered by a moving lair. Check the
	# actual IDs, including every reserved slot, instead of comparing totals.
	var glades := BeastGlades.lines_of(data.demo.encounters)
	var reserved := 0
	for id in layout.resourceRemap:
		if ids.has(id):
			continue
		check(woods.has(id) and BeastGlades.covers(YardRule.drawn_spot(woods[id]), 0.0, glades),
			"outer tree missing outside a glade: " + id)
		reserved += 1
	for id in ids:
		var original: Array = woods[id].p
		if maxf(absf(original[0]), absf(original[2])) > 56.0:
			check(layout.resourceRemap.has(id), "missing remap for " + id)
	check(layout.resourceRemap.size() == n + reserved, "remap must cover visible and reserved outer trees")
	# ---- Felled → stump at the remapped position, still pickable -----------------------------
	var some_outer := ""
	for id in layout.resourceRemap:
		if ids.has(id):
			some_outer = id
			break
	var city: Dictionary = data.demo.city.duplicate(true)
	city.progress.felled = [some_outer]
	stage.build_forest(city, [])
	var still := false
	for tree in stage.selectable_trees:
		if tree.id == some_outer:
			still = true
			check(Vector2(float(tree.p[0]), float(tree.p[2])).distance_to(world.remap[some_outer]) < 0.01, "felled tree pick position not remapped")
	check(still, "felled tree no longer pickable (needs 'Подготовить участок')")
	var standing := 0
	for cell in stage.standing_tree_cells:
		standing += stage.standing_tree_cells[cell].size()
	check(standing == stage.selectable_trees.size() - 1, "standing_tree_cells must exclude exactly the felled tree")
	stage.build_forest(data.demo.city, [])
	# ---- Masks: no ambient trees/understory inside reserves, routes (crown), glades, arena ----
	var masks = world.masks
	var bad_trees := 0
	for item in layout.trees:
		var x := float(item[0])
		var z := float(item[1])
		if maxf(absf(x), absf(z)) <= 56.0:
			bad_trees += 1
			continue
		# v2 rule: trunk ≥ route clearance + ROUTE_TRUNK_MARGIN + ROUTE_CROWN_OVERHANG × crown (pass 3);
		# atlas v2: on the far side of a trail (away from the camera) ≥ FAR_SIDE_TRUNK_CLEAR
		var crown: float = world.TREE_CROWN[int(item[2])] * float(item[5])
		# (the hollow-oak hero stands at the end of its own spur by design: the trail ends at its hollow)
		# pass 2 (art/01 dark dense south pines): a south pine stands FAR_SIDE_TRUNK_CLEAR off a trail
		# centre on both sides, its crown may overhang the trail (walkers faded through at runtime)
		var dense_pine: bool = int(item[2]) == Rules.PINE and item.size() > 6 and int(item[6]) == 5
		if int(item[2]) != Rules.HOLLOW_OAK and _route_trunk_violation(masks, x, z, crown, dense_pine, dense_pine):
			bad_trees += 1
			print("QA bad ambient tree (route clearance): ", item)
		for site in world.atlas.sites:
			if Vector2(x, z).distance_to(Vector2(site.center.x, site.center.z)) < site.radius + Rules.GLADE_TRUNK_MARGIN + crown * 0.4 - 0.05:
				bad_trees += 1
		if Vector2(x, z).distance_to(Vector2(world.atlas.arena_center.x, world.atlas.arena_center.z)) < 17.0:
			bad_trees += 1
		if world.atlas.river_bank_distance(x, z) < -0.5:
			bad_trees += 1
	check(bad_trees == 0, "ambient trees inside reserve/route-crown/glade/arena/river masks: %d" % bad_trees)
	var bad_under := 0
	for item in layout.understory:
		var x := float(item[0])
		var z := float(item[1])
		var mask: Dictionary = masks.hit(x, z, 0.0, ["core", "route", "glade", "arena", "bridge", "reserve"])
		if not mask.is_empty():
			bad_under += 1
			print("QA understory inside a mask: ", item, " ", mask.get("kind", ""), " ", mask.get("id", ""))
	check(bad_under == 0, "understory inside masks: %d" % bad_under)
	var remap_in_mask := 0
	for id in layout.resourceRemap:
		var e: Array = layout.resourceRemap[id]
		# atlas v2: on the far side of a trail a trunk may stand FAR_SIDE_TRUNK_CLEAR off its centre
		var mask: Dictionary = masks.hit(float(e[0]), float(e[1]), 0.0, ["glade", "arena", "bridge"])
		if not mask.is_empty() or _route_trunk_violation(masks, float(e[0]), float(e[1]), 0.0, true):
			remap_in_mask += 1
			print("QA resource tree in a clearance: ", id, " ", e)
	check(remap_in_mask == 0, "remapped resource trees still inside route/glade/arena/bridge masks: %d" % remap_in_mask)
	# ---- Camera clearance (checkpoint-2 P0.2): no crown between the city camera and a unit ----
	# on a trail / in a glade / arena / horse spot; resource trees that cannot move are young and
	# listed for the runtime whole-tree fade; the crown cut-away and every Bayer dither are gone.
	var zones: Array = []
	for route in world.atlas.routes:
		var pts: PackedVector3Array = route.points
		for i in range(pts.size() - 1):
			zones.append([Vector2(pts[i].x, pts[i].z), Vector2(pts[i + 1].x, pts[i + 1].z), 1.6, true])
	for site in world.atlas.sites:
		var c := Vector2(site.center.x, site.center.z)
		zones.append([c, c, float(site.radius), false])
	var arena_c := Vector2(world.atlas.arena_center.x, world.atlas.arena_center.z)
	zones.append([arena_c, arena_c, 19.5, false])
	var horse_c := Vector2(world.atlas.horse_origin.x, world.atlas.horse_origin.z)
	zones.append([horse_c, horse_c, 4.0, false])
	var hides := func(cap: Array, strict_only: bool) -> bool:
		for zone in zones:
			if strict_only and bool(zone[3]):
				continue
			if Rules.segment_segment_distance(cap[0], cap[1], zone[0], zone[1]) < float(cap[2]) + Rules.UNIT_RADIUS + float(zone[2]):
				return true
		return false
	var hiding_ambient := 0
	var over_trail := 0
	var caps: Array = []
	for item in layout.trees:
		var cap := Rules.crown_capsule(float(item[0]), float(item[1]), int(item[2]), int(item[3]), float(item[5]), deg_to_rad(float(item[4])))
		caps.append(cap)
		# layout pass 3 (art/01 groves of big crowns): a crown may stand in front of a trail — the walkers
		# behind it are faded through whole at runtime (ForestOccluders) — never in front of a glade,
		# the arena or the horse spot
		if hides.call(cap, true) and int(item[2]) != Rules.HOLLOW_OAK:   # hero: faded by the occluders at its hollow
			hiding_ambient += 1
			print("QA ambient tree hiding a glade / arena / horse-spot unit: ", item)
		elif hides.call(cap, false):
			over_trail += 1
	check(hiding_ambient == 0, "ambient trees whose crown hides a glade / arena / horse-spot unit: %d" % hiding_ambient)
	notes.ambient_crowns_over_trails = over_trail
	var listed: Array = layout.get("cameraOccluders", [])
	var hiding_resource := 0
	var unlisted := 0
	for section in ["resourceRemap", "innerRemap"]:
		for id in layout[section]:
			var e: Array = layout[section][id]
			# build 1035: the owner tree plan carries each tree's species (Rules 6..8) and height
			var species: int = int(e[5]) if e.size() > 5 else Rules.RESOURCE_SPECIES.get(String(woods[id].name), Rules.PINE)
			var cap := Rules.crown_capsule(float(e[0]), float(e[1]), species, int(e[3]) % Rules.GREEN_VARIANT_BASE, float(e[4]), float(woods[id].angle))
			if hides.call(cap, false):
				hiding_resource += 1
				if not listed.has(id):
					unlisted += 1
	check(unlisted == 0, "resource trees hiding a unit zone but not listed for the runtime fade: %d" % unlisted)
	# layout pass 3: every trail point must be revealable by the runtime whole-tree fade — no more crowns
	# over a walker than ForestOccluders fades at once
	for section in ["resourceRemap"]:
		for id in layout[section]:
			var e: Array = layout[section][id]
			var species: int = int(e[5]) if e.size() > 5 else Rules.RESOURCE_SPECIES.get(String(woods[id].name), Rules.PINE)
			caps.append(Rules.crown_capsule(float(e[0]), float(e[1]), species, int(e[3]) % Rules.GREEN_VARIANT_BASE, float(e[4]), float(woods[id].angle)))
	var cap_grid := {}
	for i in caps.size():
		var cp: Array = caps[i]
		var lo: Vector2 = (cp[0] as Vector2).min(cp[1]) - Vector2.ONE * float(cp[2])
		var hi: Vector2 = (cp[0] as Vector2).max(cp[1]) + Vector2.ONE * float(cp[2])
		for gz in range(floori(lo.y / 8.0), floori(hi.y / 8.0) + 1):
			for gx in range(floori(lo.x / 8.0), floori(hi.x / 8.0) + 1):
				var key := Vector2i(gx, gz)
				if not cap_grid.has(key):
					cap_grid[key] = PackedInt32Array()
				cap_grid[key].append(i)
	var worst := 0
	for route in world.atlas.routes:
		var pts: PackedVector3Array = route.points
		for i in range(0, pts.size(), 4):
			var q := Vector2(pts[i].x, pts[i].z)
			var crowns_over := 0
			for idx in cap_grid.get(Vector2i(floori(q.x / 8.0), floori(q.y / 8.0)), PackedInt32Array()):
				var cp: Array = caps[idx]
				if Rules.segment_segment_distance(cp[0], cp[1], q, q) < float(cp[2]) + Rules.UNIT_RADIUS + 0.6:
					crowns_over += 1
			if crowns_over > worst:
				notes.trail_occlusion_worst_at = [snappedf(q.x, 0.1), snappedf(q.y, 0.1), String(route.get("id", ""))]
			worst = maxi(worst, crowns_over)
	var fade_cap: int = ForestOccluders.MAX_FADED
	check(worst <= fade_cap, "a trail point hidden by %d crowns (> %d faded at once)" % [worst, fade_cap])
	notes.trail_occlusion = {"worst_crowns_over_a_walker": worst, "fade_capacity": fade_cap, "resource_hiding": hiding_resource}
	notes.camera_clearance = {"ambient_hiding": hiding_ambient, "resource_hiding": hiding_resource, "listed": listed.size()}
	for path in ["res://src/forest_rescue/world/forest_painted.gdshaderinc", "res://src/forest_rescue/world/forest_impostor.gdshader",
			"res://src/forest_rescue/world/forest_fog.gdshader", "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"]:
		var code := FileAccess.get_file_as_string(path)
		check(not code.contains("bayer") and not code.contains("FRAGCOORD"), "screen-door dither left in " + path)
		check(not code.contains("fade_circles"), "crown cut-away left in " + path)
	check(world.get("occluders") != null and world.occluders.has_method("query"), "whole-tree occluder fade missing")
	# ---- Chunk selection + pinning (port of selectChunks) ------------------------------------
	var all := ForestMasks.all_chunks()
	check(all.size() == 16 and all[0].id == "lf_chunk_0_0" and all[15].id == "lf_chunk_3_3", "16 chunks lf_chunk_X_Z")
	check(ForestMasks.chunk_id_at(-112, -112) == "lf_chunk_0_0" and ForestMasks.chunk_id_at(111.9, 111.9) == "lf_chunk_3_3" \
		and ForestMasks.chunk_id_at(112, 0) == "", "chunk_id_at bounds")
	var sel := ForestMasks.select_chunks(Vector2(0, 0), 65.0)
	check(sel.full.size() == 4 and sel.proxy.size() <= 8 and sel.overflow == 0, "budget 4 full / ≤8 proxy")
	var pins := [Vector2(-100, -100), Vector2(100, -100), Vector2(-100, 100), Vector2(100, 100), Vector2(0, 0)]
	sel = ForestMasks.select_chunks(Vector2(0, 0), 65.0, pins)
	for p in pins:
		check(sel.full.has(ForestMasks.chunk_id_at(p.x, p.y)), "pinned chunk evicted " + str(p))
	check(sel.overflow == sel.full.size() - 4 and sel.overflow > 0, "pin overflow reported, not evicted")
	sel = ForestMasks.select_chunks(Vector2(0, 0), 65.0, [], func(id): return id == "lf_chunk_1_1")
	check(sel.fogOnly.size() > 0 and not sel.full.has("lf_chunk_0_0"), "unexplored chunks are fogOnly")
	world.pin_area("qa", Vector3(-95, 0, 95), 6.0)
	check(world.perf_snapshot().full_chunks >= 1 and world.last_cull.select.full.has("lf_chunk_0_3"), "pin_area keeps its chunk full")
	world.unpin_area("qa")
	# ---- Fog bit layout (fog.mjs): bit i = row*56+col, LSB first, 392 bytes / 524 chars -------
	var town := ForestFog.default_town_bits()
	check(town.size() == 392 and ForestFog.count_bits(town) == 28 * 28, "createFogState: 28×28 town cells")
	check(Marshalls.raw_to_base64(town).length() == 524, "base64 length 524")
	var probe := PackedByteArray()
	probe.resize(392)
	ForestFog.set_bit(probe, 3, 2)          # index 2*56+3 = 115 → byte 14, bit 3
	check(probe[14] == 8 and ForestFog.count_bits(probe) == 1, "bit layout row*56+col LSB-first")
	var cell := ForestFog.cell_of(-112 + 3 * 4 + 1, -112 + 2 * 4 + 1)
	check(cell == Vector2i(3, 2), "cellAt(x,z) = floor((x+112)/4)")
	check(ForestFog.decode_base64(Marshalls.raw_to_base64(probe)) == probe, "decode round trip")
	check(ForestFog.decode_base64("AAAA").is_empty() and ForestFog.decode_base64("not base64!").is_empty(), "invalid fog encodings rejected")
	check(ForestFog.decode_base64("A".repeat(522) + "!=").is_empty(), "invalid symbol in a full-length fog grid rejected")
	var corridor := ForestFog.corridor_bits(Vector2(-8, -55), Vector2(-12, -60), 3.0)
	var outside := 0
	for row in 56:
		for column in 56:
			if ForestFog.bit(corridor, column, row) and not ForestFog.bit(town, column, row):
				outside += 1
	check(outside >= 1 and outside <= 4, "entrance corridor opens only a few cells beyond the town (%d)" % outside)
	# ---- Locked projection hides POIs; unlocking never clears the forest by itself ------------
	# The new southern clearing no longer opens the terrain at site 12.
	# Replay a patrol over the site explicitly to test both fog states.
	world.apply_adventure({})
	check(world.is_locked(), "no adventure → locked")
	var overlap: Vector3 = world.atlas.site_by_id["lf_site_12"].center
	check(not world.fog_cleared_at(overlap.x, overlap.z), "southern patrol keeps site 12 hidden")
	var patrol := [{"map":"city", "position":{"x":overlap.x, "z":overlap.z},
		"patrol":[{"x":overlap.x + 2.0, "z":overlap.z}]}]
	world.apply_state_hint({"encounters": patrol})
	while world.fog.target_pending():
		await process_frame
	for site in world.atlas.sites:
		check(world.fog_cleared_at(site.center.x, site.center.z) == (site.id == "lf_site_12"),
			"only the patrol's ground is clear while locked: " + site.id)
	check(not world.actors_root().visible and not world.props_root().visible, "adventure hidden on clear ground")
	# Removing the patrol restores the plain locked projection.
	world.apply_state_hint({})
	while world.fog.target_pending():
		await process_frame
	check(world.fog.target_bits == town, "no patrol: visible terrain returns to town cells")
	for site in world.atlas.sites:
		check(not world.fog_cleared_at(site.center.x, site.center.z), "locked: site visible " + site.id)
	check(world.fog_cleared_at(0, 0) and world.fog_cleared_at(-50, 50), "town must stay clear while locked")
	var locked_adv := {"access": {"unlocked": false, "hallLevel": 2}, "fog": {"visibleBase64": Marshalls.raw_to_base64(town), "revision": 3},
		"intro": {"status": "pending"}, "pois": []}
	world.apply_state_hint({"adventure": locked_adv, "encounters": patrol})
	while world.fog.target_pending():
		await process_frame
	check(world.fog.target_bits == world.displayed_bits, "rendered fog follows the restored patrol")
	check(world.is_locked() and not world.fog_cleared_at(-20, -65), "hall 2 → locked")
	check(world.fog_cleared_at(overlap.x, overlap.z), "hall 2 still sees the patrol")
	check(not world.actors_root().visible and not world.props_root().visible, "hall 2 hides adventure at the patrol")
	var unlocked_bits := town.duplicate()
	for i in 392:
		unlocked_bits[i] = unlocked_bits[i] | corridor[i]
	var unlocked := {"access": {"unlocked": true, "hallLevel": 3}, "fog": {"visibleBase64": Marshalls.raw_to_base64(unlocked_bits), "revision": 4},
		"intro": {"status": "playing"}}
	world.set_reduced_motion(true)
	world.apply_adventure(unlocked)
	check(not world.is_locked(), "hall 3 → unlocked")
	check(world.actors_root().visible and world.props_root().visible, "unlock restores adventure visibility")
	check(not world.fog_cleared_at(-12, -60), "entrance corridor held until play_entrance_reveal")
	world.play_entrance_reveal(1200)
	check(world.fog_cleared_at(-12, -60), "entrance reveal opens the corridor")
	check(not world.fog_cleared_at(-43, -67), "unlock must not clear other forest cells")
	world.apply_adventure({"access": {"unlocked": true}, "fog": {"visibleBase64": "garbage", "revision": 5}})
	check(not world.fog_cleared_at(-12, -60) and world.fog_cleared_at(0, 0), "invalid projection fails closed to the town default")
	# ---- Heights: continuous along routes, flat pads, bridge deck --------------------------
	var worst_step := 0.0
	var worst_route := ""
	for route in world.atlas.routes:
		var pts: PackedVector3Array = world.route_points(route.id)
		for i in range(1, pts.size()):
			var a := pts[i - 1]
			var b := pts[i]
			for k in 5:
				var t0 := k / 5.0
				var t1 := (k + 1) / 5.0
				var p0 := a.lerp(b, t0)
				var p1 := a.lerp(b, t1)
				var step := absf(world.height_at(p1.x, p1.z) - world.height_at(p0.x, p0.z)) / maxf(0.01, Vector2(p1.x - p0.x, p1.z - p0.z).length())
				if step > worst_step:
					worst_step = step
					worst_route = route.id + " at " + str(p0)
	notes.max_route_slope = rad_to_deg(atan(worst_step))
	check(rad_to_deg(atan(worst_step)) < 25.0, "route height discontinuity/slope %.1f° on %s" % [rad_to_deg(atan(worst_step)), worst_route])
	for site in world.atlas.sites + world.atlas.extra_glades:
		var c: Vector3 = site.center
		var spread := 0.0
		var pad_y: float = world.height_at(c.x, c.z)
		for angle in 12:
			var q := Vector2(c.x, c.z) + Vector2(cos(angle * TAU / 12.0), sin(angle * TAU / 12.0)) * 6.0
			spread = maxf(spread, absf(world.height_at(q.x, q.y) - pad_y))
		check(spread < 0.15, "glade pad not flat: %s spread %.2f" % [site.id, spread])
	check(is_equal_approx(world.height_at(90.48, 20.0), 1.1), "bridge deck height 1.1")
	check(absf(world.terrain.ground_height(90.48, 20.0) - world.terrain.original_height(90.48, 20.0)) < 0.001, "river under the bridge untouched")
	var jumps := 0
	for i in 2000:
		var x := -110.0 + fmod(i * 7.31, 220.0)
		var z := -110.0 + fmod(i * 3.17, 220.0)
		var natural := absf(world.terrain.original_height(x + 0.2, z) - world.terrain.original_height(x, z))
		if absf(world.height_at(x + 0.2, z) - world.height_at(x, z)) > maxf(0.6, natural + 0.15) and not world.terrain.on_bridge_deck(x + 0.2, z):
			jumps += 1
			print("QA jump at ", x, ",", z, " h0=", world.height_at(x, z), " h1=", world.height_at(x + 0.2, z), " orig=", world.terrain.original_height(x, z), "/", world.terrain.original_height(x + 0.2, z))
	check(jumps == 0, "earthwork-induced height jumps > 0.6 m over 0.2 m: %d" % jumps)
	var anchor: Dictionary = world.site_anchor("lf_site_01")
	check(anchor.has_all(["center", "cage", "guardian", "artifact", "approach", "plate_left", "plate_right", "landmarks", "cage_yaw"]), "site_anchor keys")
	check(world.poi_position("lf_home_reception").distance_to(Vector3(-7, 0, -51)) < 10.0, "lf_home_reception position")
	check(world.poi_position("lf_site_03:cage") != Vector3.INF and world.poi_position("lf_key_05") != Vector3.INF, "poi target ids")
	check(world.focus_bounds() == Rect2(-112, -112, 224, 224), "focus_bounds")
	_check_uv2_manifest()
	notes.perf = world.perf_snapshot()
	notes.legacy_batches = legacy_batches
	notes.kit = world.kit_status()
	var kit = load("res://src/forest_rescue/world/forest_kit.gd")
	var creatures = load("res://src/creature_visuals.gd")
	var retained := [kit._cache.size(), kit._painted.size(), kit.materials.size(), kit.fog_receivers.size(),
		creatures._materials.size()]
	stage.free()
	await process_frame
	# A GLB loaded on a later city visit may have different material IDs, even with unchanged inputs.
	var revisit := await build_city(data, true)
	var after := [kit._cache.size(), kit._painted.size(), kit.materials.size(), kit.fog_receivers.size(),
		creatures._materials.size()]
	check(after == retained, "city rebuild must reuse cached assets/materials: %s -> %s" % [retained, after])
	revisit.free()
	await process_frame
	var base := StandardMaterial3D.new()
	base.resource_name = "lf_rock_test"
	var painted = kit.painted_material(base, true, 0.5)
	check(kit.painted_material(base.duplicate(), true, 0.5) == painted, "equivalent material is shared")
	base.albedo_color = Color.RED
	check(kit.painted_material(base, true, 0.5) != painted, "different albedo keeps its own material")
	var first = kit.shaded_copy(painted, {"limestone_base_y": 1.0})
	var second = kit.shaded_copy(painted, {"limestone_base_y": 2.0})
	check(first != second and first.get_shader_parameter("limestone_base_y") == 1.0,
		"quarry overrides must not modify another elevation")
	finish()


## Same route-clearance rule as the layout builder (blocked_exact), per route capsule; `bare`
## checks the plain clearance (route.clear, far side FAR_SIDE_TRUNK_CLEAR) without the crown margin.
func _route_trunk_violation(masks, x: float, z: float, crown: float, bare := false, dense := false) -> bool:
	var reach := 6.0 + crown * 0.55
	for gz in range(floori((z - reach) / masks.cell), floori((z + reach) / masks.cell) + 1):
		for gx in range(floori((x - reach) / masks.cell), floori((x + reach) / masks.cell) + 1):
			for index in masks.grid.get(Vector2i(gx, gz), PackedInt32Array()):
				var mask: Dictionary = masks.masks[index]
				if String(mask.get("kind", "")) != "route":
					continue
				var a := Vector2(float(mask.a.x), float(mask.a.z))
				var b := Vector2(float(mask.b.x), float(mask.b.z))
				var ab := b - a
				var t := clampf((Vector2(x, z) - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
				var offset := Vector2(x, z) - (a + ab * t)
				var limit: float = float(mask.radius) + (0.0 if bare else Rules.ROUTE_TRUNK_MARGIN + crown * Rules.ROUTE_CROWN_OVERHANG) - 0.05
				if dense or Rules.far_side(offset):
					limit = Rules.FAR_SIDE_TRUNK_CLEAR - 0.05
				if offset.length() < limit:
					return true
	return false


## Phone-build readiness: an exported pack has no raw .glb, so ActorRig reads the UV2 material names from
## the generated manifest. Every GLB whose baseColorTexture uses texCoord 1 must be listed with exactly
## those materials (and nothing stale may be listed).
func _check_uv2_manifest() -> void:
	const ActorRig := preload("res://src/forest_rescue/game/actor_rig.gd")
	var listed: Dictionary = ActorRig.uv2_manifest_entries()
	var glbs: Array = []
	_collect_glbs("res://assets", glbs)
	var with_uv2 := 0
	for path: String in glbs:
		var raw: Array = ActorRig.glb_uv2_materials_raw(path).keys()
		raw.sort()
		var have: Array = listed.get(path, [])
		if not raw.is_empty():
			with_uv2 += 1
		check(raw == have, "uv2 manifest entry for %s: glb %s manifest %s" % [path, raw, have])
	for path: String in listed:
		check(path in glbs, "uv2 manifest lists a missing GLB %s" % path)
	check(with_uv2 > 0 and glbs.size() > 100, "uv2 manifest scan: %d GLBs, %d with UV2 materials" % [glbs.size(), with_uv2])
	notes.uv2_manifest = {"glbs": glbs.size(), "with_uv2": with_uv2}


static func _collect_glbs(dir_path: String, out: Array) -> void:
	for sub in DirAccess.get_directories_at(dir_path):
		if not sub.begins_with("."):
			_collect_glbs(dir_path.path_join(sub), out)
	for file in DirAccess.get_files_at(dir_path):
		if file.get_extension().to_lower() == "glb":
			out.append(dir_path.path_join(file))


func finish() -> void:
	ForestFlags.set_override(-1)
	print("QA_FOREST_WORLD_NOTES ", JSON.stringify(notes))
	print("QA_FOREST_WORLD checks=", checks, " failures=", failures.size())
	for f in failures:
		print("  FAIL ", f)
	quit(0 if failures.is_empty() else 1)
