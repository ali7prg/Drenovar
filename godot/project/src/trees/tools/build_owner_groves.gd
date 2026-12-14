extends "res://src/forest_rescue/world/tools/build_forest_layout.gd"
## Build 1035: the forest round the settlement in groves like Viking Rise, with the owner's three trees.
##   godot --headless --path godot/project -s res://src/trees/tools/build_owner_groves.gd
## Output: res://data/trees/owner_forest_plan.json, merged by ForestWorld over the base layout
## (forest_layout_v2.json keeps the understory, the trail dressing and the inner jitter).
##
## The owner: «not too many, not too few, medium; no lush dense forest». In the reference (Viking Rise,
## the settlement edge) the trees stand in groves of about 3–15 with open glades, roads and meadows between
## them; one species leads a grove, a few others mix in; sizes and yaws vary.
##
## 1. Grove centres: a jittered Poisson field over the forest square (outside the base ±56), ~GROVE_GAP m
##    apart; each grove a noisy ellipse (GROVE_RADIUS) led by one species chosen from the art/01 region
##    (dark south pines / arena gorge -> evergreen, golden grove and west -> oak + green leafy, east bank
##    and river -> green leafy, the town belt and the quarry mixed).
## 2. Slots inside a grove: Poisson by crown size (the crowns touch or overlap a little, never a wall),
##    every slot clear of the trails, glades, arena, bridge, landmarks, water, quarry and the hero oak
##    by the same rules as the base layout (blocked_exact / ground_ok, the crown of the tree that will
##    stand there), and no crown between the city camera and a glade / arena / horse-spot unit.
## 3. Every server resource tree keeps its id and stays pickable: the outer ones (base ±56 outside) take
##    the nearest free slot of their species («Сосна» evergreen, «Дуб» oak or green leafy); the inner
##    ones keep their jittered spot (base layout) and get their owner species and height.
## 4. Free grove slots take decor trees, so every grove is complete (most free slots lie beyond the forest
##    square, under the edge fog, where the groves stand closer).
## 5. Resource trees whose crown still hides a unit zone are listed for the runtime whole-tree fade.
## 6. The meadow trees (inner trees between the inner groves) are out of the game: their ids go to
##    data/trees/owner_meadow_ids.json, which the server's forest-yard rule reads too (yard_rule.gd).

const OwnerTrees = preload("res://src/trees/owner_trees.gd")
const PLAN_PATH := "res://data/trees/owner_forest_plan.json"
const MEADOW_PATH := "res://data/trees/owner_meadow_ids.json"
const PLAN_ID := "owner_groves_v1"
const OWNER_SEED := 1035
const FOREST := 112.0              # the camera's forest square (fog edge beyond)
const EDGE := 138.0                # instances up to here (ForestCanopy.EXTENT 140)
const GROVE_GAP := 17.0            # mean distance between grove centres (m)
const GROVE_RADIUS := [6.0, 12.0]  # grove half length (m)
const SLOT_STEP := 1.6             # candidate lattice inside a grove
## Trunk spacing inside a grove as a share of the two crown radii (crowns touch / overlap a little).
const SPACING := {"evergreen": 0.45, "leafy": 0.6, "oak": 0.6}
const MIN_GAP := 2.3
## Evergreen share of a grove's lead species by region (Z_* indices of the base builder).
const CONIFER := [0.32, 0.5, 0.88, 0.42, 0.38, 0.92, 0.62, 0.56]
## Inside a broadleaf grove: share of the big oak (else green leafy); golden grove / west lean to oaks.
const OAK_IN_BROADLEAF := [0.85, 0.75, 0.5, 0.6, 0.5, 0.55, 0.65, 0.65]
## Share of a grove's slots given to the other species (mixing).
const MIX := 0.16
## Lead species share of the groves [evergreen, oak]; the rest leads with the green leafy tree.
const LEAD_SHARE := [0.52, 0.3]

var owner_rng := RandomNumberGenerator.new()
var inner_rng := RandomNumberGenerator.new()
var edge_noise := FastNoiseLite.new()
var groves: Array = []             # [centre: Vector2, rx, rz, rot, lead species (owner 0..2), oak share, region]
var slots: Array = []              # [x, z, owner species, height, yaw_deg, grove, taken]
var slot_grid := {}
var placed: Array = []             # [x, z, crown radius, species]
var placed_grid := {}
var stats := {}


func run() -> void:
	var started := Time.get_ticks_msec()
	_prepare()
	print("OWNER_GROVES setup ms=", Time.get_ticks_msec() - started, " unit zones=", unit_zones.size())
	var base: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(Rules.LAYOUT_PATH))
	hero = Vector2(float(base.heroCaveOak[0]), float(base.heroCaveOak[1]))
	_plan_grove_centres()
	_fill_slots()
	var woods := {}
	var outer: Array = []
	for tree in data.woods:
		woods[tree.id] = tree
		if maxf(absf(float(tree.p[0])), absf(float(tree.p[2]))) > CORE:
			outer.append(tree)
	outer.sort_custom(func(a, b): return String(a.id).naturalnocasecmp_to(String(b.id)) < 0)
	var remap := _assign(outer)
	var inner_remap := _inner(base, woods)
	var trees := _decor_trees(base)
	var occluders: Array = []
	for section in [remap, inner_remap]:
		for id in section:
			var e: Array = section[id]
			if capsule_hits_units(Rules.crown_capsule(float(e[0]), float(e[1]), int(e[5]), 1, float(e[4]), float(woods[id].angle))):
				occluders.append(String(id))
	_count(remap, trees)
	var grove_rows: Array = []
	for g in groves:
		grove_rows.append([snappedf(g[0].x, 0.1), snappedf(g[0].y, 0.1), snappedf(g[1], 0.1), snappedf(g[2], 0.1),
			snappedf(rad_to_deg(g[3]), 0.1), int(g[4])])
	var result := {
		"planId": PLAN_ID, "baseLayoutId": Rules.LAYOUT_ID, "atlasId": atlas.atlas_id, "seed": OWNER_SEED,
		"generator": "res://src/trees/tools/build_owner_groves.gd", "species": OwnerTrees.NAMES,
		"format": {"trees": "[x, z, speciesIndex (Rules: 6 evergreen, 7 oak, 8 leafy; 4 = hero oak, kit scale), variant 1, yawDeg, height m, zoneIndex]",
			"resourceRemap": "{id: [x, z, reason 0, variant 1, height m, speciesIndex, (spare x, spare z)]} every outer resource tree; the spare slot (beyond the town's reach) is drawn when the town blocks the slot",
			"innerRemap": "{id: [x, z, reason, variant 1, height m, speciesIndex, meadow 0/1]} every inner (±56) resource tree, ≤ 3.9 m from its server spot",
			"groves": "[cx, cz, rx, rz, rotDeg, lead owner species 0 evergreen 1 oak 2 leafy]"},
		"cameraOccluders": occluders, "groves": grove_rows, "stats": stats,
		"trees": trees, "resourceRemap": remap, "innerRemap": inner_remap}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(PLAN_PATH.get_base_dir()))
	var file := FileAccess.open(PLAN_PATH, FileAccess.WRITE)
	file.store_string(JSON.stringify(result, "", false))
	file.close()
	# the meadow ids (sorted like JS Array.sort): removed from the game by client and server (yard_rule.gd)
	var meadow: Array = []
	for id in inner_remap:
		if (inner_remap[id] as Array).size() > 6 and int(inner_remap[id][6]) == 1:
			meadow.append(String(id))
	meadow.sort()
	var ids_file := FileAccess.open(MEADOW_PATH, FileAccess.WRITE)
	ids_file.store_string(JSON.stringify(meadow))
	ids_file.close()
	stats.meadow_ids = meadow.size()
	print("OWNER_GROVES ", JSON.stringify(stats))
	print("OWNER_GROVES_DONE trees=", trees.size(), " remap=", remap.size(), " inner=", inner_remap.size(),
		" occluders=", occluders.size(), " ms=", Time.get_ticks_msec() - started)
	quit()


## The base builder's environment (atlas, analytic terrain, masks, landmarks, water, glade clearings,
## unit zones), exactly as build_forest_layout.gd prepares it before planting.
func _prepare() -> void:
	rng.seed = Rules.SEED
	warp.seed = Rules.SEED + 11
	warp.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	warp.frequency = 1.0 / 46.0
	warp.fractal_octaves = 3
	owner_rng.seed = OWNER_SEED
	edge_noise.seed = OWNER_SEED + 7
	edge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	edge_noise.frequency = 1.0 / 7.0
	edge_noise.fractal_octaves = 2
	atlas = ForestAtlas.load_default()
	terrain = ForestTerrain.new(atlas)
	terrain.read_analytic()
	masks = ForestMasks.MaskSet.new(8.0)
	for mask in atlas.static_masks():
		masks.add(mask)
	data = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var landmarks = ForestLandmarks.new()
	landmarks.plan(atlas, masks, func(x: float, z: float) -> float: return ForestTerrain.base_height(x, z))
	terrain.extra_pads = landmarks.pads()
	terrain.quarry_center = landmarks.quarry_center()
	water = ForestWater.bodies(atlas)
	terrain.water_bodies = water
	terrain.bake()
	for disc in landmarks.clearances():
		landmark_discs.append(disc)
	for placement in landmarks.placements:
		if placement.id == "lf_env_quarry_mine":
			var mine_p := Vector2(placement.position.x, placement.position.z)
			var glade_p := Vector2(atlas.site_by_id.lf_site_05.center.x, atlas.site_by_id.lf_site_05.center.z)
			quarry_center = mine_p.lerp(glade_p, 0.45)
			var axis := ((mine_p - glade_p).normalized() * 0.6 + Vector2(-0.7071, -0.7071) * 0.4).normalized()
			quarry_axis = atan2(axis.y, axis.x)
	if landmarks.dead_tree_spot != Vector2.INF:
		landmark_discs.append([landmarks.dead_tree_spot, 3.2])
	landmark_discs.append([Vector2(19.8, -67.3), 5.2])
	landmark_discs.append([ForestWater.POND_CENTER, ForestWater.POND_RADIUS + 3.5])
	landmark_discs.append([ForestWater.POND_CENTER + Vector2(3.5, 3.5), 4.5])
	for site in atlas.sites:
		var gc := Vector2(site.center.x, site.center.z)
		glade_clearings.append([gc, GLADE_CLEARING_DENSE if dominant_zone(gc.x, gc.y) in [Z_SPRUCE, Z_RIVER] else GLADE_CLEARING])
	for extra in atlas.extra_glades:
		glade_clearings.append([Vector2(extra.center.x, extra.center.z), GLADE_CLEARING])
	var deck: Rect2 = atlas.bridge_deck_rect()
	for end_x in [deck.position.x, deck.end.x]:
		landmark_discs.append([Vector2(end_x, atlas.BRIDGE_CENTER.z), 9.0])
	landmarks.free()
	_build_unit_zones()


func _weighted(table: Array, x: float, z: float) -> float:
	var w := zone_weights(x, z)
	var total := 0.0
	for i in w.size():
		total += float(table[i]) * w[i]
	return total


## 1. Jittered Poisson grove centres over the forest square and its fogged edge.
func _plan_grove_centres() -> void:
	var cells := {}
	var cell := GROVE_GAP / SQRT2
	var tries := 0
	while tries < 60000:
		tries += 1
		var p := Vector2(owner_rng.randf_range(-EDGE, EDGE), owner_rng.randf_range(-EDGE, EDGE))
		if maxf(absf(p.x), absf(p.y)) < CORE + 3.0:
			continue
		# beyond the forest square (under the edge fog) the groves stand closer: the spare slots of the trees
		# near the town (step 3) and the overflow of the ring stay near their server spots
		var gap := GROVE_GAP * owner_rng.randf_range(0.8, 1.15) * (0.8 if maxf(absf(p.x), absf(p.y)) > FOREST else 1.0)
		var key := Vector2i(floori(p.x / cell), floori(p.y / cell))
		var ok := true
		for dz in range(-3, 4):
			for dx in range(-3, 4):
				for other: Vector2 in cells.get(key + Vector2i(dx, dz), []):
					if other.distance_to(p) < gap:
						ok = false
		if not ok:
			continue
		if not cells.has(key):
			cells[key] = []
		cells[key].append(p)
		var rx := owner_rng.randf_range(GROVE_RADIUS[0], GROVE_RADIUS[1])
		var rz := rx * owner_rng.randf_range(0.55, 1.0)
		var lead := OwnerTrees.EVERGREEN if owner_rng.randf() < _weighted(CONIFER, p.x, p.y) else OwnerTrees.LEAFY
		var oak_share := _weighted(OAK_IN_BROADLEAF, p.x, p.y)
		if lead == OwnerTrees.LEAFY and owner_rng.randf() < oak_share:
			lead = OwnerTrees.OAK
		groves.append([p, rx, rz, owner_rng.randf() * PI, lead, oak_share, dominant_zone(p.x, p.y)])
	# The lead species by quota (rework r1: about 55 % evergreen, 30 % green leafy, 15 % oak over the whole
	# forest): the groves most conifer-like by region (CONIFER weight, a little noise) lead with the evergreen,
	# then the most oak-like (OAK_IN_BROADLEAF) with the oak, the rest with the green leafy tree.
	var order := range(groves.size())
	var conifer := {}
	var oakish := {}
	for i in order:
		var c: Vector2 = groves[i][0]
		conifer[i] = _weighted(CONIFER, c.x, c.y) + owner_rng.randf_range(-0.15, 0.15)
		oakish[i] = float(groves[i][5]) + owner_rng.randf_range(-0.15, 0.15)
	order.sort_custom(func(a, b): return conifer[a] > conifer[b])
	var n_ever := int(round(groves.size() * LEAD_SHARE[0]))
	var rest: Array = order.slice(n_ever)
	rest.sort_custom(func(a, b): return oakish[a] > oakish[b])
	var n_oak := int(round(groves.size() * LEAD_SHARE[1]))
	for k in order.size():
		groves[order[k]][4] = OwnerTrees.EVERGREEN if k < n_ever else -1
	for k in rest.size():
		groves[rest[k]][4] = OwnerTrees.OAK if k < n_oak else OwnerTrees.LEAFY
	stats.groves = groves.size()


func _grove_distance(g: Array, q: Vector2) -> float:
	var d: Vector2 = (q - g[0]).rotated(-float(g[3]))
	return Vector2(d.x / float(g[1]), d.y / float(g[2])).length()


func _crown(species: int, height: float) -> float:
	return Rules.CROWN_RADIUS[Rules.OWNER_FIRST + species] * height


func _spacing_ok(x: float, z: float, crown: float, species: int) -> bool:
	var k := 0.0
	var reach := crown + 9.0
	for gz in range(floori((z - reach) / 8.0), floori((z + reach) / 8.0) + 1):
		for gx in range(floori((x - reach) / 8.0), floori((x + reach) / 8.0) + 1):
			for index in placed_grid.get(Vector2i(gx, gz), PackedInt32Array()):
				var o: Array = placed[index]
				if species == OwnerTrees.OAK or int(o[3]) == OwnerTrees.OAK:
					k = SPACING.oak
				elif species == OwnerTrees.EVERGREEN and int(o[3]) == OwnerTrees.EVERGREEN:
					k = SPACING.evergreen
				else:
					k = SPACING.leafy
				var need := maxf(MIN_GAP, k * (crown + float(o[2])))
				if Vector2(x - float(o[0]), z - float(o[1])).length_squared() < need * need:
					return false
	return true


func _place(x: float, z: float, crown: float, species: int) -> void:
	var index := placed.size()
	placed.append([x, z, crown, species])
	var key := Vector2i(floori(x / 8.0), floori(z / 8.0))
	if not placed_grid.has(key):
		placed_grid[key] = PackedInt32Array()
	placed_grid[key].append(index)


## 2. Slots: per grove, a shuffled lattice inside its noisy ellipse; each candidate draws its species
## (lead or a mixed one) and height, and is kept when its trunk and crown pass the clearances.
func _fill_slots() -> void:
	var rejected := {"mask": 0, "ground": 0, "camera": 0, "spacing": 0}
	for gi in groves.size():
		var g: Array = groves[gi]
		var c: Vector2 = g[0]
		var r := float(g[1]) * 1.35
		var candidates: Array = []
		var x := c.x - r
		while x <= c.x + r:
			var z := c.y - r
			while z <= c.y + r:
				var q := Vector2(x + owner_rng.randf_range(-0.6, 0.6), z + owner_rng.randf_range(-0.6, 0.6))
				var limit := 1.0 + 0.28 * edge_noise.get_noise_2d(q.x, q.y)
				if _grove_distance(g, q) < limit and maxf(absf(q.x), absf(q.y)) < EDGE and maxf(absf(q.x), absf(q.y)) > CORE + 0.8:
					candidates.append(q)
				z += SLOT_STEP
			x += SLOT_STEP
		# the centre first: groves grow outward, so a grove cut by a trail keeps its core
		candidates.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.distance_squared_to(c) < b.distance_squared_to(c))
		for i in candidates.size():
			var j := mini(candidates.size() - 1, i + owner_rng.randi() % 4)
			var tmp: Vector2 = candidates[i]
			candidates[i] = candidates[j]
			candidates[j] = tmp
		# the grove's oaks first (big crowns need the room): 2–4 in an oak grove, now and then one or two
		# in a green leafy grove of the golden grove / west; then the lead species fills the rest
		var oaks := 0
		if int(g[4]) == OwnerTrees.OAK:
			oaks = 3 + owner_rng.randi() % 4          # a real oak grove: 3–6 oaks (green leafy round them)
		elif int(g[4]) == OwnerTrees.LEAFY and owner_rng.randf() < float(g[5]) * 0.5:
			oaks = 1
		for q: Vector2 in candidates:
			var species := int(g[4])
			if oaks > 0:
				if _try_slot(q, OwnerTrees.OAK, gi, rejected):
					oaks -= 1
				continue
			var roll := owner_rng.randf()
			if roll < MIX:
				# a mixed tree: an evergreen in a broadleaf grove, a broadleaf in a conifer grove
				if species == OwnerTrees.EVERGREEN:
					species = OwnerTrees.OAK if owner_rng.randf() < float(g[5]) else OwnerTrees.LEAFY
				else:
					species = OwnerTrees.EVERGREEN
			elif species == OwnerTrees.OAK:
				# an oak grove: after its 3–6 oaks, more oaks now and then among the green leafy trees
				species = OwnerTrees.OAK if owner_rng.randf() < 0.45 else OwnerTrees.LEAFY
			_try_slot(q, species, gi, rejected)
	_glade_oaks(rejected)
	var per := [0, 0, 0]
	var ring := [0, 0, 0]
	for s in slots:
		per[int(s[2])] += 1
		if maxf(absf(float(s[0])), absf(float(s[1]))) < FOREST:
			ring[int(s[2])] += 1
	stats.slots = {"evergreen": per[0], "oak": per[1], "leafy": per[2], "ring": ring, "rejected": rejected}
	print("OWNER_GROVES groves ", groves.size(), " slots ", stats.slots)


## Solitary oaks at the edges of the forest places (atlas sites and extra glades): up to GLADE_OAKS per
## glade, on its rim (clearing radius + the oak's crown share the base rules ask), crown clear of the
## glade's units for the camera like every other slot. They read as old trees standing alone at a clearing.
const GLADE_OAKS := 2
func _glade_oaks(rejected: Dictionary) -> void:
	var glades: Array = []
	for site in atlas.sites:
		glades.append([Vector2(site.center.x, site.center.z), float(site.radius)])
	for extra in atlas.extra_glades:
		glades.append([Vector2(extra.center.x, extra.center.z), float(extra.radius)])
	var placed_count := 0
	for g in glades:
		var c: Vector2 = g[0]
		var clearing := GLADE_CLEARING
		for disc in glade_clearings:
			if (disc[0] as Vector2).distance_to(c) < 0.5:
				clearing = float(disc[1])
		var got := 0
		var start := owner_rng.randf() * TAU
		for k in 24:
			if got >= GLADE_OAKS:
				break
			var a := start + k * TAU / 24.0
			for extra_r in [3.5, 5.0, 6.5, 8.0, 9.5]:
				var q := c + Vector2.from_angle(a) * (clearing + float(extra_r))
				if maxf(absf(q.x), absf(q.y)) < CORE + 0.8 or maxf(absf(q.x), absf(q.y)) > EDGE:
					continue
				if _try_slot(q, OwnerTrees.OAK, -1, rejected):
					got += 1
					break
		placed_count += got
	stats.glade_oaks = placed_count


## One slot of `species` at q when its trunk and crown pass the clearances (see the header, step 2).
func _try_slot(q: Vector2, species: int, gi: int, rejected: Dictionary) -> bool:
	# a grove's tallest trees stand in its middle, the younger ones at its edge (a natural grove profile)
	var edge := clampf(_grove_distance(groves[gi], q), 0.0, 1.0) if gi >= 0 else 0.3
	var height := OwnerTrees.height_for(species, clampf(owner_rng.randf() * 0.7 + (1.0 - edge) * 0.45 - 0.1, 0.0, 1.0)) * lerpf(1.0, 0.82, edge)
	var crown := _crown(species, height)
	if not _spacing_ok(q.x, q.y, crown, species):
		rejected.spacing += 1
		return false
	if blocked_exact(q.x, q.y, true, 1.0, crown):
		rejected.mask += 1
		return false
	if not ground_ok(q.x, q.y, true):
		rejected.ground += 1
		return false
	var yaw := owner_rng.randf() * 360.0
	var capsule := Rules.crown_capsule(q.x, q.y, Rules.OWNER_FIRST + species, 1, height, deg_to_rad(yaw))
	if capsule_hits_units(capsule, true):
		rejected.camera += 1
		return false
	_place(q.x, q.y, crown, species)
	var index := slots.size()
	slots.append([q.x, q.y, species, height, yaw, gi, false])
	var key := Vector2i(floori(q.x / 8.0), floori(q.y / 8.0))
	if not slot_grid.has(key):
		slot_grid[key] = PackedInt32Array()
	slot_grid[key].append(index)
	return true


## 3. Outer resource trees -> nearest free slot of their species family (evergreen / broadleaf). When a
## family runs out of slots the tree takes a free slot of the other family and that slot's species
## becomes the tree's own (a mixed tree).
func _assign(outer: Array) -> Dictionary:
	var remap := {}
	var order := range(outer.size())
	for i in order.size():
		var j := owner_rng.randi() % order.size()
		var t: int = order[i]
		order[i] = order[j]
		order[j] = t
	var displaced := PackedFloat32Array()
	var converted := 0
	var spares := 0
	for t in order:
		var tree: Dictionary = outer[t]
		var p := Vector2(float(tree.p[0]), float(tree.p[2]))
		var pine := String(tree.name) in ["Сосна", "Pine"]
		var index := _nearest_slot(p, pine, false)
		if index < 0:
			index = _nearest_slot(p, not pine, true)
			converted += 1
		if index < 0:
			push_error("OWNER_GROVES: no slot left for " + String(tree.id))
			continue
		var s: Array = slots[index]
		s[6] = true
		# a slot the grown town may claim (its wall band, gate roads or drill yard): a spare slot beyond it,
		# where ForestWorld draws the tree when the slot is blocked
		var spare := Vector2.INF
		if _near_town(Vector2(float(s[0]), float(s[1]))):
			var si := _nearest_slot(Vector2(float(s[0]), float(s[1])), int(s[2]) == OwnerTrees.EVERGREEN, true, true)
			if si >= 0:
				slots[si][6] = true
				spare = Vector2(float(slots[si][0]), float(slots[si][1]))
				spares += 1
		var species := int(s[2])
		var height := float(s[3])
		if pine and species != OwnerTrees.EVERGREEN:
			species = OwnerTrees.EVERGREEN
			height = OwnerTrees.height_for(species, owner_rng.randf())
		elif not pine and species == OwnerTrees.EVERGREEN:
			species = OwnerTrees.LEAFY
			height = OwnerTrees.height_for(species, owner_rng.randf())
		remap[tree.id] = [snappedf(float(s[0]), 0.01), snappedf(float(s[1]), 0.01), 0, 1, snappedf(height, 0.001), Rules.OWNER_FIRST + species]
		if spare != Vector2.INF:
			remap[tree.id].append_array([snappedf(spare.x, 0.01), snappedf(spare.y, 0.01)])
		displaced.append(p.distance_to(Vector2(float(s[0]), float(s[1]))))
	displaced.sort()
	stats.remap = {"trees": remap.size(), "converted": converted, "spares": spares, "displacementMedian": snappedf(displaced[displaced.size() / 2], 0.1),
		"displacementP95": snappedf(displaced[int(displaced.size() * 0.95)], 0.1)}
	return remap


## The ring the town may claim at Town Hall V: within TOWN_RESERVE m beyond the hall-V yard's base line
## (wall band 8 m, gate roads 16 m, a drill yard at the edge of the base square).
const TOWN_RESERVE := 22.0
func _near_town(p: Vector2) -> bool:
	var c := Vector2(-5.0, 0.0)
	var d := p - c
	var a := atan2(d.y, d.x)
	var cx := absf(cos(a)) / 1.1
	var cz := absf(sin(a))
	var base := 46.0 / pow(pow(cx, 2.6) + pow(cz, 2.6), 1.0 / 2.6)
	return d.length() < base + TOWN_RESERVE


func _nearest_slot(p: Vector2, evergreen: bool, any_family: bool, away_from_town := false) -> int:
	var best := -1
	var best_d := INF
	var ring := 0
	while ring < 40:
		var c := Vector2i(floori(p.x / 8.0), floori(p.y / 8.0))
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				for index in slot_grid.get(c + Vector2i(dx, dz), PackedInt32Array()):
					var s: Array = slots[index]
					if bool(s[6]):
						continue
					if not any_family and (int(s[2]) == OwnerTrees.EVERGREEN) != evergreen:
						continue
					if away_from_town and _near_town(Vector2(float(s[0]), float(s[1]))):
						continue
					var d := p.distance_squared_to(Vector2(float(s[0]), float(s[1])))
					if d < best_d:
						best_d = d
						best = index
		if best >= 0 and sqrt(best_d) < (ring - 0.5) * 8.0:
			return best
		ring += 1
	return best


## 3b. Inner trees (the base square ±56, round the town): they stay within 3.9 m of their server spot (the
## server clears plots, groves and sites by those spots), on the same side of every plot square and off
## the town roads, like the base layout's jitter. Groves: a Poisson field of small groves (INNER_GROVE_*);
## a tree in a grove moves toward its centre (the grove closes up, the land between opens), full size;
## a tree between the groves stays where it is as a young tree (INNER_YOUNG of the species' height), so
## the meadows read open while every server tree stays standing and pickable.
const INNER_GROVE_GAP := 17.0
const INNER_GROVE_RADIUS := [5.5, 9.5]
const INNER_YOUNG := [0.2, 0.3]
const INNER_MATURE := [0.82, 1.0]
const INNER_REACH := 3.9
const HOME_CLEAR := 3.6            # the squad's reception spot by the town (ForestAtlas.HOME_RECEPTION)


func _inner(base: Dictionary, woods: Dictionary) -> Dictionary:
	# its own random stream: the inner layout (and so the meadow ids the server removes, see
	# src/trees/yard_rule.gd) does not change when the outer groves are tuned
	inner_rng.seed = OWNER_SEED + 77
	var centres: Array = []
	var tries := 0
	while tries < 20000:
		tries += 1
		var p := Vector2(inner_rng.randf_range(-CORE, CORE), inner_rng.randf_range(-CORE, CORE))
		var gap := INNER_GROVE_GAP * inner_rng.randf_range(0.85, 1.15)
		var ok := true
		for g in centres:
			if (g[0] as Vector2).distance_to(p) < gap:
				ok = false
				break
		if ok:
			var rx := inner_rng.randf_range(INNER_GROVE_RADIUS[0], INNER_GROVE_RADIUS[1])
			centres.append([p, rx, rx * inner_rng.randf_range(0.6, 1.0), inner_rng.randf() * PI])
	var plot_rects: Array = []
	for plot in data.plots + data.legacyPlots:
		plot_rects.append(Rect2(float(plot.x) - 6.7, float(plot.z) - 6.7, 13.4, 13.4))
	for grove in data.clearings:
		var half := float(grove.size) * 0.5
		plot_rects.append(Rect2(float(grove.x) - half, float(grove.z) - half, float(grove.size), float(grove.size)))
	var horse := Vector2(atlas.horse_origin.x, atlas.horse_origin.z)
	var home: Vector2 = ForestAtlas.HOME_RECEPTION
	var entry_route := PackedVector3Array()
	for route in atlas.routes:
		if route.from == "lf_horse_origin" or route.to == "lf_horse_origin":
			entry_route.append_array(route.points)
	var ids: Array = base.innerRemap.keys()
	ids.sort_custom(func(a, b): return String(a).naturalnocasecmp_to(String(b)) < 0)
	# grove members first (they pick their spots toward the centres), then the young trees in place
	var members: Array = []
	var rest: Array = []
	for id in ids:
		var e: Array = base.innerRemap[id]
		var b := Vector2(float(e[0]), float(e[1]))
		var best_g := -1
		var best_d := INF
		for gi in centres.size():
			var d := _grove_distance([centres[gi][0], centres[gi][1], centres[gi][2], centres[gi][3]], b)
			if d < best_d:
				best_d = d
				best_g = gi
		var limit := 1.0 + 0.3 * edge_noise.get_noise_2d(b.x * 1.3, b.y * 1.3)
		if best_d < limit:
			members.append([id, best_g])
		else:
			rest.append([id, -1])
	var placed_inner: Array = []
	var out := {}
	var moved := PackedFloat32Array()
	var counts := {"grove": 0, "young": 0}
	for item in members + rest:
		var id: String = item[0]
		var tree: Dictionary = woods[id]
		var e: Array = base.innerRemap[id]
		var o := Vector2(float(tree.p[0]), float(tree.p[2]))
		var b := Vector2(float(e[0]), float(e[1]))
		var at := b
		var grove := int(item[1])
		var crowded := b.distance_to(home) < HOME_CLEAR
		for other: Vector2 in placed_inner:
			if other.distance_squared_to(b) < 2.2 * 2.2:
				crowded = true
				break
		if grove >= 0 or crowded:
			# a grove tree moves toward its grove's centre; a young tree whose spot a grove tree took
			# moves to the nearest free spot (same rules)
			var c: Vector2 = centres[grove][0] if grove >= 0 else b
			var membership := _rect_membership(o, plot_rects)
			var best_score := b.distance_to(c) if not crowded else INF
			for k in 36:
				var angle := inner_rng.randf() * TAU
				var q := o + Vector2(cos(angle), sin(angle)) * INNER_REACH * sqrt(inner_rng.randf())
				if maxf(absf(q.x), absf(q.y)) > CORE - 0.4 or _rect_membership(q, plot_rects) != membership:
					continue
				if _near_road(q, 1.8) or not ground_ok(q.x, q.y, true):
					continue
				# the squad's reception and the mare's spot: kept clear; a tree whose server spot lies between
				# them (no clear spot within reach) takes the spot farthest from both
				var clearance := minf(q.distance_to(home) - HOME_CLEAR, q.distance_to(horse) - HORSE_CLEAR)
				if _entry_distance(q, entry_route) < ENTRY_CLEAR or (clearance < 0.0 and grove >= 0):
					continue
				var free := true
				for other: Vector2 in placed_inner:
					if other.distance_squared_to(q) < 2.4 * 2.4:
						free = false
						break
				if not free:
					continue
				var score := q.distance_to(c) if clearance >= 0.0 else 100.0 - clearance
				if score < best_score:
					best_score = score
					at = q
		var free_b := true
		for other: Vector2 in placed_inner:
			if other.distance_squared_to(at) < 1.0:
				free_b = false
		placed_inner.append(at)
		var look := OwnerTrees.resource_look(tree)
		var species := int(look[0])
		var span: Array = INNER_MATURE if grove >= 0 else INNER_YOUNG
		var height := OwnerTrees.height_for(species, OwnerTrees.id_hash(id, 2)) * lerpf(float(span[0]), float(span[1]), OwnerTrees.id_hash(id, 3))
		counts["grove" if grove >= 0 else "young"] += 1
		moved.append(at.distance_to(o))
		out[id] = [snappedf(at.x, 0.01), snappedf(at.y, 0.01), 0 if at != o else 3, 1, snappedf(height, 0.001),
			Rules.OWNER_FIRST + species, 0 if grove >= 0 else 1]
		if not free_b:
			push_warning("OWNER_GROVES: inner tree %s shares its spot" % id)
	moved.sort()
	stats.inner = {"groves": centres.size(), "grove_trees": counts.grove, "young_trees": counts.young,
		"offsetMedian": snappedf(moved[moved.size() / 2], 0.01), "offsetMax": snappedf(moved[-1], 0.01)}
	return out


## 4. Decor trees: the hero oak (base layout entry, kept as the hollow-oak species so its landmark rules
## stay), and every free grove slot.
func _decor_trees(base: Dictionary) -> Array:
	var trees: Array = []
	for item in base.trees:
		if int(item[2]) == Rules.HOLLOW_OAK:
			trees.append(item)
	for s in slots:
		if bool(s[6]):
			continue
		trees.append([snappedf(float(s[0]), 0.01), snappedf(float(s[1]), 0.01), Rules.OWNER_FIRST + int(s[2]), 1,
			snappedf(float(s[4]), 0.1), snappedf(float(s[3]), 0.001), dominant_zone(float(s[0]), float(s[1]))])
	return trees


func _count(remap: Dictionary, trees: Array) -> void:
	var ring_area := (FOREST * 2.0) * (FOREST * 2.0) - (CORE * 2.0) * (CORE * 2.0)
	var in_ring := 0
	var species := [0, 0, 0]
	for id in remap:
		var e: Array = remap[id]
		if maxf(absf(float(e[0])), absf(float(e[1]))) < FOREST:
			in_ring += 1
			species[int(e[5]) - Rules.OWNER_FIRST] += 1
	for item in trees:
		if maxf(absf(float(item[0])), absf(float(item[1]))) < FOREST:
			in_ring += 1
			species[Rules.owner_species(int(item[2])) - Rules.OWNER_FIRST] += 1
	stats.ring = {"trees": in_ring, "per100m2": snappedf(in_ring / ring_area * 100.0, 0.01),
		"evergreen": species[0], "oak": species[1], "leafy": species[2]}
	stats.decor = trees.size()
