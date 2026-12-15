extends RefCounted
## Build 1035 «река широкая и реалистичная, как у Viking Rise» (server patch river-1035-v1).
## The one entry point landscape.gd calls (short hooks only; the code lives in src/river/):
##   ground(x, z, land)   the city ground with the new river (raw_city_height)
##   prepare_data(data)   game.json: resource trees and understory that the wider water took away
##   carve_ground(stage)  the baked ground tiles follow the new river; the bank band
##   build(stage)         the water (one mesh, one draw call), bank rocks and reeds, the raft landing stages
##   walls_changed(stage) the town landing stage shows only clear of the town wall

const MapProfile = preload("res://src/map_profile.gd")
const RiverShape = preload("res://src/river/river_shape.gd")
const RiverWater = preload("res://src/river/river_water.gd")
const RiverGround = preload("res://src/river/river_ground.gd")
const RiverBanks = preload("res://src/river/river_banks.gd")
const META_MS := "river_1035_ms"
# Southern glade on the town side of the water. Same compact town,
# same two safe patrol legs as the 1036 server's gateLairSpots.
const DEMO_LAIR := {"x": 18, "z": 46}
const DEMO_PATROL := [DEMO_LAIR, {"x": 11.18, "z": 47.63}, DEMO_LAIR, {"x": 13.05, "z": 50.95}, DEMO_LAIR]


static func ground(x: float, z: float, land: float) -> float:
	return RiverShape.surface_with_land(x, z, land)


## The server keeps only the trees on plantable ground (woodland forestLayout); game.json was made with the
## v92 river. Takes out the resource trees (woods) and the understory now in the water or on its bank strip,
## once per data dictionary.
static func prepare_data(data: Dictionary) -> void:
	# game.json may survive a reconnect. Keep the original arrays so a newly
	# negotiated legacy session can recover all trees, props and demo positions.
	if MapProfile.legacy:
		if data.has("_river_base"):
			var original: Dictionary = data["_river_base"]
			if original.has("encounters"):
				data.demo.encounters = original.encounters
				original.erase("encounters")
			data.merge(original, true)
			data.erase("_river_base")
			data.erase("river_1035")
		return
	if data.get("river_1035", false):
		return
	data["river_1035"] = true
	var base := {}
	for key in ["woods", "cityUnderstory"]:
		if data.has(key):
			base[key] = data[key]
	data["_river_base"] = base
	if data.get("woods") is Array:
		data.woods = (data.woods as Array).filter(func(tree): return keeps_tree(tree))
	if data.get("cityUnderstory") is Array:
		data.cityUnderstory = (data.cityUnderstory as Array).filter(func(prop): return dry_prop(float(prop.x), float(prop.z)))
	# Relocate only the offline demo. Online hunts and patrols keep their
	# authoritative positions, including active reservations across upgrades.
	var demo: Variant = data.get("demo")
	if demo is Dictionary and demo.get("encounters") is Array:
		# main.gd already holds a reference to data.demo at this point.
		base["encounters"] = demo.encounters
		demo.encounters = demo.encounters.duplicate(true)
		for e: Dictionary in demo.encounters:
			var home: Dictionary = e.get("home", e.get("position", {}))
			if String(e.get("map", "city")) == "city" and not home.is_empty() and not RiverShape.plantable(float(home.x), float(home.z)):
				e.home = DEMO_LAIR.duplicate()
				e.position = DEMO_LAIR.duplicate()
				e.patrol = DEMO_PATROL.duplicate(true)


## A server resource tree the wide river did not take (the server's plantable at its spot).
static func keeps_tree(tree: Dictionary) -> bool:
	var p: Array = tree.p
	var x := float(p[0])
	var z := float(p[2])
	if RiverShape.reach(z) <= 0.0 or x <= RiverShape.center_92(z):
		return true   # the river is v92 there: game.json already holds only plantable trees
	return RiverShape.plantable(x, z)


## Small scenery (ferns, bushes, rocks) stays off the new water and its bank strip.
static func dry_prop(x: float, z: float) -> bool:
	if RiverShape.reach(z) <= 0.0 or x <= RiverShape.center_92(z):
		return true
	return RiverShape.distance(x, z) > 2.5


static func carve_ground(stage: Node3D) -> void:
	var stats := RiverGround.carve(stage.city_ground_meshes)
	stage.set_meta(META_MS, {"ground": stats})


## The wall was planned again: the town landing stage shows only while it is clear of it.
static func walls_changed(stage: Node3D) -> void:
	RiverBanks.walls_changed(stage)


static func build(stage: Node3D) -> void:
	var started := Time.get_ticks_usec()
	RiverWater.build(stage)
	var water_ms := (Time.get_ticks_usec() - started) / 1000.0
	var banks := RiverBanks.build(stage)
	var meta: Dictionary = stage.get_meta(META_MS) if stage.has_meta(META_MS) else {}
	meta["water"] = snappedf(water_ms, 0.1)
	meta["banks"] = banks
	stage.set_meta(META_MS, meta)
