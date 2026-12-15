extends RefCounted
## Build 1035: every tree of the game is one of the owner's three Tripo models (evergreen, oak, green
## leafy), made game-ready by godot/art/trees/build_owner_trees.py (assets/trees/owner/): Y-up, origin at
## the trunk base, unit height, LOD0 ≈ 6.5k / LOD1 ≈ 1.9k / LOD2 ≈ 0.5k / LOD3 ≈ 0.23k (world map) triangles
## on the Tripo atlas, plus far cards and overview silhouettes (owner_cards.png, quads cut to the opaque
## crop). Instances scale by their height in metres.
##
## Kept light on purpose (no forest layer script is preloaded): the 1021 city forest and the world map
## (landscape.gd) and the felling copy (city_works.gd) use it from main.tscn. The forest layer
## (forest_world.gd) builds its own painted materials on the same meshes.
## No tree moves: the meshes carry no wind data and none of the materials animates vertices.

const DIR := "res://assets/trees/owner/"
const META := DIR + "owner_trees.json"
const CARDS := DIR + "owner_cards.png"
const NAMES := ["evergreen", "oak", "leafy"]
const EVERGREEN := 0
const OAK := 1
const LEAFY := 2
## Height (m) range per species. Beside the town (a two-storey house ≈ 7 m, the hall ≈ 15 m, a soldier
## 1.8 m) the evergreen stands about as tall as the hall's roof ridge, like the Viking Rise spruces; the
## green leafy tree is a little lower and slim; the oak is low and wide (its crown spreads 1.2–1.75× its
## height), so it stays the lowest of the three.
## Rework 1035-r1: all three ×0.87 so that beside the houses and the palisade towers they read like the reference.
const HEIGHT := [[9.2, 11.8], [6.0, 7.7], [8.0, 10.4]]
## Share of the server's «Дуб» trees drawn as the wide oak (the rest: green leafy). «Сосна» = evergreen.
const OAK_SHARE := 0.35
## The server's forest-yard rule (src/trees/yard_rule.gd), both parts on (the owner's choice, rework r1):
## hide_resource_inside_wall: from Town Hall III the trees inside the server's yard line + margin are gone;
## thin_inner_meadows: the meadow trees (data/trees/owner_meadow_ids.json) are gone at every hall level.
## Off only for QA comparisons (qa_trees_1035).
static var hide_resource_inside_wall := true
static var thin_inner_meadows := true
const SHADER := preload("res://src/trees/owner_tree.gdshader")
const MapProfile := preload("res://src/map_profile.gd")
const YardRule := preload("res://src/trees/yard_rule.gd")
const BeastGlades := preload("res://src/beasts/beast_glades.gd")  # [beasts-visible-1035 hook] the glades round the beasts' lairs
const CARD_SHADER := preload("res://src/trees/owner_tree_card.gdshader")
## World map: the 0.5.9 scenery trees (heights of their own models at scale 1, m) -> owner species.
const WORLD_TREES := {
	"medium_pine": [EVERGREEN, 4.1], "small_pine": [EVERGREEN, 2.41], "medium_spruce": [EVERGREEN, 4.07],
	"small_spruce": [EVERGREEN, 2.39], "giant_pine": [EVERGREEN, 6.56], "giant_spruce": [EVERGREEN, 6.51],
	"medium_oak": [OAK, 3.2], "giant_oak": [OAK, 5.0], "ancient_gnarled_tree": [OAK, 5.2], "dead_tree_large": [OAK, 4.4],
	"medium_aspen": [LEAFY, 4.42], "medium_birch": [LEAFY, 4.44], "medium_maple": [LEAFY, 4.44],
	"young_broadleaf": [LEAFY, 4.46], "giant_birch": [LEAFY, 7.1], "giant_maple": [LEAFY, 7.1],
	"giant_aspen": [LEAFY, 7.07], "sapling": [LEAFY, 2.62],
}

## The painted settlement crowns and sunlit world use the same species palette.
const OWNER_LOOK := {
	"owner_evergreen": {"painted_light_mix": 0.68, "height_ao": 0.4, "albedo_sat": 0.95, "albedo_gain": 0.9, "hue_shift": 0.0},
	"owner_oak": {"painted_light_mix": 0.66, "height_ao": 0.36, "albedo_sat": 0.8, "albedo_gain": 0.8, "hue_shift": 7.0},
	"owner_leafy": {"painted_light_mix": 0.66, "height_ao": 0.36, "albedo_sat": 0.78, "albedo_gain": 0.8, "hue_shift": 8.0},
}

static func world_lod(zoom: float, reach: float = 1.0) -> int:
	var size := zoom / reach
	if size < 24.0:
		return 0
	if size < 44.0:
		return 1
	return 2 if size < 76.0 else 3

static var _meta: Dictionary = {}
static var _lods: Dictionary = {}          # species -> [Mesh LOD0, LOD1, LOD2, LOD3]
static var _albedo: Dictionary = {}        # species -> Texture2D
static var _lit: Dictionary = {}           # species -> ShaderMaterial (1021 forest, world map, falling copy)
static var _cards: Dictionary = {}         # species -> ArrayMesh (three crossed cards)
static var _tops: Dictionary = {}          # species -> ArrayMesh (overview silhouette quad)
static var _card_material: ShaderMaterial


static func meta() -> Dictionary:
	if _meta.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(META)) if FileAccess.file_exists(META) else null
		_meta = parsed if parsed is Dictionary else {"species": {}}
	return _meta


static func info(species: int) -> Dictionary:
	return meta().get("species", {}).get(NAMES[clampi(species, 0, 2)], {})


static func available() -> bool:
	return ResourceLoader.exists(DIR + "owner_evergreen.glb") and not info(EVERGREEN).is_empty()


## The imported LOD meshes of a species, [LOD0, LOD1, LOD2, LOD3] (shared; materials are set by the caller
## or per node). A missing LOD repeats the previous one.
static func lods(species: int) -> Array:
	species = clampi(species, 0, 2)
	if _lods.has(species):
		return _lods[species]
	var result: Array = []
	var scene: Variant = load(DIR + "owner_%s.glb" % NAMES[species])
	if scene is PackedScene:
		var root: Node = (scene as PackedScene).instantiate()
		for lod in 4:
			var part := root.find_child("owner_%s_LOD%d" % [NAMES[species], lod], true, false)
			if part is MeshInstance3D and (part as MeshInstance3D).mesh != null:
				result.append((part as MeshInstance3D).mesh)
			elif not result.is_empty():
				result.append(result[-1])
		root.free()
	while not result.is_empty() and result.size() < 4:
		result.append(result[-1])
	_lods[species] = result
	return result


static func albedo(species: int) -> Texture2D:
	species = clampi(species, 0, 2)
	if not _albedo.has(species):
		_albedo[species] = load(DIR + "owner_%s_albedo.jpg" % NAMES[species])
	return _albedo[species]


static func triangles(species: int) -> Array:
	var tris: Array = info(species).get("tris", [6500, 1900, 550, 230])
	while tris.size() < 4:
		tris.append(tris[-1])
	return tris


## [crown base h0, top h1, radius, centre x, centre z] of the unit-height tree (owner_trees.json).
static func crown(species: int) -> Array:
	return info(species).get("crown", [0.1, 1.0, 0.3, 0.0, 0.0])


## Horizontal reach (m per metre of height) of the tree round its trunk base.
static func reach(species: int) -> float:
	var extent: Array = info(species).get("extent", [0.4, 0.4])
	return maxf(float(extent[0]), float(extent[1]))


static func id_hash(id: String, salt := 0) -> float:
	return float(hash(id + ":" + str(salt)) & 0xffff) / 65535.0


## Species of a server resource tree (data.woods / TREE_POOL): «Сосна» is the evergreen; «Дуб» is the
## wide oak for OAK_SHARE of the ids, else the green leafy tree.
static func species_for(tree: Dictionary) -> int:
	var name := String(tree.get("name", ""))
	if name == "Сосна" or name == "Pine":
		return EVERGREEN
	return OAK if id_hash(String(tree.get("id", "")), 1) < OAK_SHARE else LEAFY


static func height_for(species: int, roll: float) -> float:
	var span: Array = HEIGHT[clampi(species, 0, 2)]
	return lerpf(float(span[0]), float(span[1]), clampf(roll, 0.0, 1.0))


## [species, height m] of a resource tree when no forest plan places it (the 1021 forest, inner trees).
static func resource_look(tree: Dictionary) -> Array:
	var species := species_for(tree)
	return [species, height_for(species, id_hash(String(tree.get("id", "")), 2))]


static func transform_for(x: float, y: float, z: float, yaw: float, height: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * height), Vector3(x, y, z))


## Lit material of the 1021 city forest, the world map and the falling copy (owner_tree.gdshader).
static func lit_material(species: int) -> ShaderMaterial:
	species = clampi(species, 0, 2)
	if _lit.has(species) and is_instance_valid(_lit[species]):
		return _lit[species]
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.resource_name = "owner_tree_" + NAMES[species]
	material.set_shader_parameter("albedo_tex", albedo(species))
	var look: Dictionary = OWNER_LOOK["owner_" + NAMES[species]]
	var angle := deg_to_rad(float(look.hue_shift))
	material.set_shader_parameter("albedo_gain", look.albedo_gain)
	material.set_shader_parameter("saturation", look.albedo_sat)
	material.set_shader_parameter("hue_cs", Vector2(cos(angle), sin(angle)))
	material.set_shader_parameter("ao_low", 1.0 - float(look.height_ao))
	_lit[species] = material
	return material


## The forest-yard rule for the 1021 forest and the clearing list (landscape.gd / main.gd hooks).
static func yard_context(city: Dictionary, data: Dictionary) -> Dictionary:
	var woods := {}
	for tree in data.get("woods", []):
		woods[tree.id] = tree
	var ctx := YardRule.context(city, data, woods)
	if (city.get("buildings", []) as Array).is_empty():
		ctx.level = 1
	ctx.glades = BeastGlades.lines  # [beasts-visible-1035 hook] the lairs of the state the city draws
	return ctx


static func tree_gone(tree: Dictionary, ctx: Dictionary) -> bool:
	if thin_inner_meadows and YardRule.is_meadow(String(tree.get("id", ""))):
		return true
	# [beasts-visible-1035 hook] a tree whose drawn spot is in a beast's glade is not drawn, offered or solid
	if BeastGlades.covers(YardRule.drawn_spot(tree), 0.0, ctx.get("glades", [])):
		return true
	return hide_resource_inside_wall and YardRule.in_yard_drawn(tree, ctx)  # round 5: its drawn slot too


## Both city forests use the same spot as navigation (field_forest.json). A tree covered by
## a building, street or wall is hidden, never moved to a place the server treats as open.
## The original position still governs ownership, felling and building-site eligibility.
static func resource_clear(stage: Node3D, tree: Dictionary, drawn: Vector2, exclusions: Array, ctx: Dictionary) -> bool:
	if tree_gone(tree, ctx):
		return false
	if MapProfile.legacy and stage.forest_world != null and _legacy_reserved(stage.forest_world, drawn):
		return false
	var original := Vector2(float(tree.p[0]), float(tree.p[2]))
	return not _blocked(stage, original, exclusions) and (drawn == original or not _blocked(stage, drawn, exclusions))


## The old TREE_POOL predates the forest adventure. Some original positions now
## sit in a pond, on a path or inside a quest site. Suppress those targets and
## their visuals together. Cache only fixed terrain per world, leaving city
## exclusions, the moving gates and the wall-bent paths dynamic.
static func _legacy_reserved(world: Node3D, p: Vector2) -> bool:
	if not world.has_meta("_legacy_tree_slots"):
		var discs: Array = world.landmarks.clearances()
		for site: Dictionary in world.atlas.sites + world.atlas.extra_glades:
			discs.append([Vector2(site.center.x, site.center.z), float(site.radius) + 0.5])
		discs.append([Vector2(world.atlas.arena_center.x, world.atlas.arena_center.z), world.atlas.ARENA_CLEAR_RADIUS])
		for id in ["lf_home_reception", "lf_horse_origin"]:
			var point: Vector3 = world.poi_position(id)
			discs.append([Vector2(point.x, point.z), 2.5])
		world.set_meta("_legacy_tree_slots", {"discs": discs, "reserved": {}})
	var slots: Dictionary = world.get_meta("_legacy_tree_slots")
	if not slots.reserved.has(p):
		slots.reserved[p] = _forest_overlap(world, p, slots.discs)
	return slots.reserved[p]


static func _forest_overlap(world: Node3D, p: Vector2, discs: Array) -> bool:
	if world.atlas.river_bank_distance(p.x, p.y) < 0.5 or world.terrain.ground_height(p.x, p.y) < -0.35:
		return true
	for body: Dictionary in world.terrain.water_bodies:
		if world.ForestTerrain.shore_distance(body, p.x, p.y) < 0.5:
			return true
	for disc: Array in discs:
		if p.distance_to(disc[0]) < float(disc[1]):
			return true
	return float(world.atlas.nearest_route(p.x, p.y, true).get("distance", INF)) < 1.9


static func _blocked(stage: Node3D, spot: Vector2, exclusions: Array) -> bool:
	return stage.inside_exclusions(spot.x, spot.y, exclusions) or stage.on_street(spot, 1.5) or stage.walls.blocks(spot.x, spot.y)


## Felling-1035: felling is open below Town Hall III only (yard_rule.gd felling_open; the server's fellingRefusal).
static func felling_open(city: Dictionary, data: Dictionary) -> bool:
	return YardRule.felling_open(city, data)


static func felling_far(tree: Dictionary, city: Dictionary) -> bool:
	return YardRule.felling_far(tree, city)


static func grove_by_hall(grove: Dictionary, city: Dictionary) -> bool:
	return YardRule.grove_by_hall(grove, city)


## Server CLEARINGS (data.clearings, woodland.js inClearing: |dx| < size/2 and |dz| < size/2): true when no
## tree the server would still fell there is left (not felled, not gone, and offered by this city view:
## `pickable` = ids of stage.selectable_trees, or {} to skip that test). The area job is then not offered.
static func clearing_empty(grove: Dictionary, city: Dictionary, data: Dictionary, pickable: Dictionary = {}) -> bool:
	var ctx := yard_context(city, data)
	var felled := {}
	for id in city.get("progress", {}).get("felled", []):
		felled[id] = true
	var kingdom: bool = city.get("kingdom") is Dictionary
	var half := float(grove.size) * 0.5
	for tree in data.get("woods", []):
		if tree.get("village", false) and not kingdom:
			continue
		if absf(float(tree.p[0]) - float(grove.x)) >= half or absf(float(tree.p[2]) - float(grove.z)) >= half:
			continue
		if felled.has(tree.id) or tree_gone(tree, ctx):
			continue
		if not pickable.is_empty() and not pickable.has(tree.id):
			continue
		return false
	return true


# ---------------------------------------------------------------------------------------- far cards
static func card_material() -> ShaderMaterial:
	if _card_material == null:
		_card_material = ShaderMaterial.new()
		_card_material.shader = CARD_SHADER
		_card_material.resource_name = "owner_tree_cards"
		_card_material.set_shader_parameter("albedo_tex", load(CARDS))
		# per-species tint (owner_tree_card.gdshader): the card colour matches the lit LOD3 of the species
	return _card_material


## Three crossed vertical cards (unit height, 6 triangles drawn double-sided) showing the side view, each
## cut to the opaque crop of its cell (owner_trees.json card.crop: about half the overdraw of full cells).
static func card_mesh(species: int) -> ArrayMesh:
	species = clampi(species, 0, 2)
	if _cards.has(species):
		return _cards[species]
	var card: Dictionary = info(species).get("card", {"size": 1.04, "baseV": 0.98})
	var size := float(card.size)
	var base_v := float(card.baseV)
	var crop: Array = card.get("crop", [0.0, 1.0, 0.0, 1.0])
	var row := float(species)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var u0 := float(crop[0])
	var u1 := float(crop[1])
	var v0 := float(crop[2])
	var v1 := float(crop[3])
	for k in 3:
		var a := k * PI / 3.0
		var side := Vector3(cos(a), 0.0, sin(a))
		var normal := Vector3(-sin(a), 0.0, cos(a))
		var first := vertices.size()
		# cell (u, v) -> card plane: horizontal (u - 0.5) * size, height (base_v - v) * size
		for corner in [[u0, v1], [u1, v1], [u1, v0], [u0, v0]]:
			var u := float(corner[0])
			var v := float(corner[1])
			vertices.append(side * ((u - 0.5) * size) + Vector3.UP * ((base_v - v) * size))
			normals.append(normal)
			uvs.append(Vector2(u * 0.5, (v + row) / 3.0))
		indices.append_array(PackedInt32Array([first, first + 2, first + 1, first, first + 3, first + 2]))
	var mesh := _array_mesh(vertices, normals, uvs, indices)
	_cards[species] = mesh
	return mesh


## Overview silhouette (the world camera's view, tilt WORLD_TILT): a quad of the unit-height tree whose
## base sits at its anchor; landscape.batch_mesh tilts it toward the camera (the "silhouette" layer).
static func top_mesh(species: int, tilt: float) -> ArrayMesh:
	species = clampi(species, 0, 2)
	if _tops.has(species):
		return _tops[species]
	var top: Dictionary = info(species).get("top", {"size": 1.0, "anchor": [0.5, 0.8]})
	var size := float(top.size)
	var anchor: Array = top.anchor
	var crop: Array = top.get("crop", [0.0, 1.0, 0.0, 1.0])
	var row := float(species)
	var rotation := Basis(Vector3.RIGHT, -tilt)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	for corner in [[crop[0], crop[3]], [crop[1], crop[3]], [crop[1], crop[2]], [crop[0], crop[2]]]:
		var local := Vector3((float(corner[0]) - float(anchor[0])) * size, (float(anchor[1]) - float(corner[1])) * size, 0.0)
		vertices.append(rotation * local)
		normals.append(rotation * Vector3.BACK)
		uvs.append(Vector2((float(corner[0]) + 1.0) * 0.5, (float(corner[1]) + row) / 3.0))
	var mesh := _array_mesh(vertices, normals, uvs, PackedInt32Array([0, 2, 1, 0, 3, 2]))
	_tops[species] = mesh
	return mesh


static func _array_mesh(vertices: PackedVector3Array, normals: PackedVector3Array, uvs: PackedVector2Array, indices: PackedInt32Array) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# ---------------------------------------------------------------------------------------- 1021 city forest
## The 1021 city forest (landscape.build_forest without the forest layer): the server's resource trees at
## their own spots, the owner species, LOD0 / LOD1 near the camera focus, crossed cards beyond (the same
## landscape LOD rule as the 0.5.9 trees: "tree_lod" 0 / 1 / 2, "tree_best" from the tree's lod field);
## the cards cast no shadow ("far").
## entries: landscape.eligible_trees ({tree, p: Vector3, detail}); felled ids are skipped.
static func batch_city_forest(stage: Node3D, group: Node3D, entries: Array, felled: Dictionary, cell_size: float) -> int:
	var batches := {}       # "species:best" -> [transforms]
	var count := 0
	for entry: Dictionary in entries:
		var tree: Dictionary = entry.tree
		if felled.has(tree.id):
			continue
		var look := resource_look(tree)
		var p: Vector3 = entry.p
		var key := "%d:%d" % [look[0], int(entry.detail)]
		if not batches.has(key):
			batches[key] = []
		batches[key].append(transform_for(p.x, p.y - 0.05, p.z, float(tree.angle), float(look[1])))
		count += 1
	for key: String in batches:
		var parts := key.split(":")
		var species := int(parts[0])
		var best := int(parts[1])
		var placements: Array = batches[key]
		var cells: Dictionary = stage.group_placements(placements, cell_size)
		var meshes := lods(species)
		if meshes.is_empty():
			continue
		for detail in range(best, 3):
			var mesh: Mesh = card_mesh(species) if detail == 2 else meshes[detail]
			var material: Material = card_material() if detail == 2 else lit_material(species)
			stage.batch_mesh(group, mesh, Transform3D.IDENTITY, cells, placements.size(), material,
				{"city": true, "far": detail == 2, "detail": false, "resource": false, "tree_lod": detail, "tree_best": best, "owner_tree": species})
	return count


# ---------------------------------------------------------------------------------------- world map
## Twelve timber sites used baked clusters, bypassing the ordinary tree
## mapping. Keep their logs, footprint, resource toggle and server centres.
const TIMBER_STANDS := ["small_timber_patch", "timber_forest"]
const PATCH := [
	[1.30, 0.0, EVERGREEN, 2.2], [-0.96, 0.88, LEAFY, 2.3],
	[0.12, -1.30, EVERGREEN, 2.1], [0.79, 1.03, LEAFY, 1.84], [-1.30, -0.23, OAK, 1.56],
]

static func add_timber(stage: Node3D, parent: Node3D, sites: Array, groups: Dictionary) -> void:
	if sites.is_empty():
		return
	var logs := []
	for item: Dictionary in sites:
		var xf: Transform3D = stage.model_transform(item.x, item.y, item.z, item.rotation, item.scale)
		for index in (2 if item.id == TIMBER_STANDS[0] else 5):
			var row: Array = PATCH[index]
			var key := "%d:0:1" % int(row[2])
			if not groups.has(key):
				groups[key] = []
			groups[key].append(xf * transform_for(row[0], -0.04, row[1], index * 2.4, row[3]))
		for pos in [Vector3(0, 0.16, 1.90), Vector3(0.15, 0.14, 1.60), Vector3(0.06, 0.38, 1.75)]:
			logs.append(xf * Transform3D(Basis(Vector3.FORWARD, PI / 2), pos))
	var log_mesh := CylinderMesh.new()
	log_mesh.top_radius = 0.122
	log_mesh.bottom_radius = 0.15
	log_mesh.height = 1.6
	log_mesh.radial_segments = 12
	log_mesh.rings = 1
	var oak := StandardMaterial3D.new()
	preload("res://src/weathered_surfaces.gd").apply(oak, "oak")
	var cells: Dictionary = stage.group_placements(logs)
	for far in [false, true]:
		stage.batch_mesh(parent, log_mesh, Transform3D.IDENTITY, cells, logs.size(), oak,
			{"far":far, "tree":false, "resource":true, "detail":false})

## The world map's trees (landscape.build_world_scenery): per species a near batch (LOD0–3), a far batch
## (crossed cards, no shadows) and, for the trees that had one, an overview silhouette batch.
## items: data.environment entries whose id is in WORLD_TREES; specs: data.environmentModels.
static func batch_world_trees(stage: Node3D, parent: Node3D, items: Array, specs: Dictionary, tilt: float, slice_started := -1) -> int:
	var groups := {}         # "species:canopy:resource" -> [transforms]
	var timber := []
	var processed := 0
	for item: Dictionary in items:
		processed += 1
		if slice_started >= 0 and processed % 256 == 0:
			slice_started = await stage.setup_slice(slice_started)
		if item.id in TIMBER_STANDS:
			timber.append(item)
			continue
		var mapped: Array = WORLD_TREES.get(String(item.id), [LEAFY, 4.0])
		var spec: Dictionary = specs.get(String(item.id), {})
		var canopy: Variant = spec.get("canopy")
		var silhouette: bool = canopy is Dictionary and float(canopy.scale) < 0.65
		var key := "%d:%d:0" % [int(mapped[0]), 1 if silhouette else 0]
		if not groups.has(key):
			groups[key] = []
		var height := float(mapped[1]) * float(item.scale)
		groups[key].append(transform_for(float(item.x), float(item.y), float(item.z), float(item.rotation), height))
	add_timber(stage, parent, timber, groups)
	var count := 0
	for key: String in groups:
		var parts := key.split(":")
		var species := int(parts[0])
		var silhouette := parts[1] == "1"
		var resource := parts[2] == "1"
		var transforms: Array = groups[key]
		var cells: Dictionary = stage.group_placements(transforms, 8.0)
		var meshes := lods(species)
		if meshes.is_empty():
			continue
		count += transforms.size()
		if slice_started >= 0:
			slice_started = await stage.setup_slice(slice_started)
		stage.batch_mesh(parent, meshes[3], Transform3D.IDENTITY, cells, transforms.size(), lit_material(species),
			{"far": false, "tree": true, "detail": false, "resource": resource, "canopy": silhouette, "owner_tree": species,
			"tree_meshes": meshes})
		if slice_started >= 0:
			slice_started = await stage.setup_slice(slice_started)
		stage.batch_mesh(parent, card_mesh(species), Transform3D.IDENTITY, cells, transforms.size(), card_material(),
			{"far": true, "tree": true, "detail": false, "resource": resource, "canopy": silhouette, "owner_tree": species})
		if silhouette:
			if slice_started >= 0:
				slice_started = await stage.setup_slice(slice_started)
			stage.batch_mesh(parent, top_mesh(species, tilt), Transform3D.IDENTITY, cells, transforms.size(), card_material(),
				{"far": true, "tree": true, "detail": false, "resource": resource, "silhouette": true, "canopy": true, "owner_tree": species})
	return count


# ---------------------------------------------------------------------------------------- felling
## The falling copy of a felled tree (city_works.topple_tree): the owner mesh of the tree that stood there,
## at its size. look: [species, height, material or null]; the forest layer passes its painted material so
## the copy matches the standing tree, the 1021 forest the lit one.
static func falling_copy(look: Array) -> MeshInstance3D:
	var species := int(look[0])
	var meshes := lods(species)
	var node := MeshInstance3D.new()
	if meshes.is_empty():
		return node
	node.mesh = meshes[0]
	var material: Variant = look[2] if look.size() > 2 else null
	node.material_override = material if material is Material else lit_material(species)
	node.set_meta("owner_tree", species)
	return node
