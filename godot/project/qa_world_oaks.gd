extends SceneTree

# Build 1027: Древний Корнелом and Лесной Велькор all over the shared world map (server patch
# kornelom-world-v1 in ali7prg/drenovar-server, live since 2026-11-29: 12 oaks and 12 Velkors,
# 4 of each level, ids <species>-<level>-<n>; velkor-1..3 and Kamneklyk unchanged). Горный Драгор is out of the
# game since 2026-11-29 (owner): dragor-1..3 are no longer published, and a leftover dragor encounter is not drawn.
# The world encounters below are the server's sites as world62.mjs places them.
# Checks: every oak stands on the world map as the kornelom model of its level, on the
# ground, idle or walking its patrol, and so is every Velkor; every world creature has a tap
# marker; the hunt list holds all 27 creatures nearest first with the species' own portraits.
#   godot --headless --path . -s qa_world_oaks.gd

var checks := 0
var failures := 0

# [id, species, level, x, z, patrol x, patrol z] (server world62.mjs, kornelom-world-v1)
const SITES := [
	["velkor-1", "velkor", 1, -0.346, -60.129, 2.054, -60.129],
	["velkor-2", "velkor", 2, 13.213, -6.909, 11.516, -5.212],
	["velkor-3", "velkor", 3, 14.467, -45.684, 16.867, -45.684],
	["kamneklyk-1", "kamneklyk", 1, 102.5, 20, 104.9, 20],
	["kamneklyk-2", "kamneklyk", 2, -77.5, 75, -75.1, 75],
	["kamneklyk-3", "kamneklyk", 3, 92.5, 57.5, 94.197, 59.197],
	["kornelom-3-1", "kornelom", 3, 7.5, 15, 9.9, 15],
	["kornelom-2-1", "kornelom", 2, -122.5, -72.5, -120.1, -72.5],
	["kornelom-2-2", "kornelom", 2, 110, -57.5, 112.4, -57.5],
	["kornelom-1-1", "kornelom", 1, -47.5, 97.5, -45.1, 97.5],
	["kornelom-3-2", "kornelom", 3, -102.5, 15, -100.1, 15],
	["kornelom-2-3", "kornelom", 2, 35, -57.5, 37.4, -57.5],
	["kornelom-1-2", "kornelom", 1, -57.5, -25, -55.1, -25],
	["kornelom-3-3", "kornelom", 3, -57.5, 42.5, -55.1, 42.5],
	["kornelom-2-4", "kornelom", 2, 10, 67.5, 12.4, 67.5],
	["kornelom-1-3", "kornelom", 1, -117.5, -27.5, -115.1, -27.5],
	["kornelom-3-4", "kornelom", 3, -5, -22.5, -2.6, -22.5],
	["kornelom-1-4", "kornelom", 1, 45, 5, 47.4, 5],
	["velkor-2-2", "velkor", 2, -107.5, 57.5, -105.1, 57.5],
	["velkor-3-2", "velkor", 3, 120, 75, 122.4, 75],
	["velkor-2-3", "velkor", 2, -112.5, -52.5, -110.1, -52.5],
	["velkor-1-2", "velkor", 1, -22.5, 70, -20.1, 70],
	["velkor-1-3", "velkor", 1, 95, -17.5, 97.4, -17.5],
	["velkor-3-3", "velkor", 3, -52.5, 10, -50.1, 10],
	["velkor-3-4", "velkor", 3, 70, -72.5, 72.4, -72.5],
	["velkor-2-4", "velkor", 2, -115, -5, -112.6, -5],
	["velkor-1-4", "velkor", 1, -75, -40, -72.6, -40],
]
# catalog.mjs: name, base hp, food by level, item
const SPECIES := {
	"velkor": ["Лесной Велькор", 1900, [1000, 3000, 8000], "antlers"],
	"kamneklyk": ["Камнеклык", 2300, [1200, 3600, 9000], "bones"],
	"kornelom": ["Древний Корнелом", 4200, [2000, 5000, 12000], "heartwood"],
}

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(description)

func encounters() -> Array:
	var rows: Array = []
	for site: Array in SITES:
		var kind: Array = SPECIES[site[1]]
		var level: int = site[2]
		var hp := roundi(float(kind[1]) * [1.0, 2.5, 6.0][level - 1])
		var from := {"x": site[3], "z": site[4]}
		rows.append({"id": site[0], "level": level, "status": "alive", "hp": hp, "respawnAt": 0,
			"position": from.duplicate(), "patrol": [from, {"x": site[5], "z": site[6]}],
			"spec": {"id": site[1], "name": kind[0], "level": level, "hp": hp, "item": kind[3],
				"xp": [15, 40, 100][level - 1], "requiredHall": [1, 3, 5][level - 1],
				"rewards": {"food": kind[2][level - 1], "material": [5, 15, 30][level - 1]}}})
	return rows

func run() -> void:
	root.size = Vector2i(1366, 630)
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage):
		await process_frame
	game.set_process(false)
	if game.map_name != "world":
		await game.show_scene("world")
	var stage = game.stage
	check(stage.map_name == "world", "World map not shown")
	var state: Dictionary = game.state.duplicate(true)
	state.world.encounters = encounters()
	state.world.armies = []
	check(stage.data.creatureModels.has("kornelom"), "game.json has no creatureModels.kornelom")

	# Every oak: the camera over it, a few presentation frames (one creature is built per frame).
	var oaks := 0
	var velkors := 0
	for site: Array in SITES:
		if site[1] != "kornelom" and site[1] != "velkor":
			continue
		if site[1] == "kornelom":
			oaks += 1
		else:
			velkors += 1
		var id: String = site[0]
		var ground: Vector3 = stage.ground_point(stage.point({"x": site[3], "z": site[4]}))
		stage.target = ground
		stage.zoom = 40.0
		stage.update_camera(0, true)
		for i in 6:
			stage.present_creatures(state, 600000.0 + i * 250.0, 0.25)
			await process_frame
		var actor: Node3D = stage.creatures.get_node_or_null(NodePath(id))
		check(actor != null and actor.visible, id + " is not on the world map")
		if actor == null:
			continue
		var scene := str(actor.scene_file_path)
		check(scene.contains(site[1]), "%s is not the %s model: %s" % [id, site[1], scene])
		check(str(actor.get_meta("clip", "")) in ["Idle", "Walk"], "%s neither stands nor walks: %s" % [id, actor.get_meta("clip", "")])
		var lift: float = actor.global_position.y - stage.ground_point(actor.global_position).y
		check(absf(lift) < 0.35, "%s off the ground by %.2f m" % [id, lift])
		var a: Vector3 = stage.point({"x": site[3], "z": site[4]})
		var b: Vector3 = stage.point({"x": site[5], "z": site[6]})
		var at := Vector2(actor.global_position.x, actor.global_position.z)
		var on_patrol := Geometry2D.get_closest_point_to_segment(at, Vector2(a.x, a.z), Vector2(b.x, b.z)).distance_to(at)
		check(on_patrol < 0.6, "%s left its patrol by %.2f m" % [id, on_patrol])
	check(oaks == 12 and velkors == 12, "Expected 12 oaks and 12 Velkors in the server sites, got %d and %d" % [oaks, velkors])

	var marked := {}
	for marker: Dictionary in stage.creature_markers:
		marked[str(marker.id)] = true
	check(marked.size() == SITES.size(), "Tap markers for %d of %d world creatures" % [marked.size(), SITES.size()])

	# Горный Драгор is out of the game (2026-11-29): a dragor site a server published before the change
	# is neither drawn nor marked, and nothing else changes on the map.
	var leftover: Dictionary = encounters()[0].duplicate(true)
	leftover.id = "dragor-2"
	leftover.position = {"x": 70, "z": -95}
	leftover.patrol = [{"x": 70, "z": -95}, {"x": 72.4, "z": -95}]
	leftover.spec.id = "dragor"
	leftover.spec.name = "Горный Драгор"
	var with_leftover: Dictionary = state.duplicate(true)
	with_leftover.world.encounters.append(leftover)
	stage.target = stage.ground_point(stage.point(leftover.position))
	stage.update_camera(0, true)
	for i in 6:
		stage.present_creatures(with_leftover, 610000.0 + i * 250.0, 0.25)
		await process_frame
	check(stage.creatures.get_node_or_null(NodePath("dragor-2")) == null, "A leftover Dragor is drawn on the world map")
	check(not stage.creature_markers.any(func(m: Dictionary) -> bool: return str(m.id) == "dragor-2"), "A leftover Dragor has a tap marker")
	check(stage.creature_markers.size() == SITES.size(), "Tap markers changed with a leftover Dragor: %d" % stage.creature_markers.size())
	for i in 3:
		stage.present_creatures(state, 612000.0 + i * 250.0, 0.25)
		await process_frame

	# The hunt list: all 27, nearest to the player's town first, each with its species portrait.
	# The offline state has no town of the player on the world map: put it on settlement slot 0.
	game.state.world.encounters = state.world.encounters
	if str(game.player_id).is_empty():
		game.player_id = "qa-player"
	if not game.state.world.cities.any(func(city): return city.id == game.player_id):
		game.state.world.cities.append({"id": game.player_id, "name": "Проверка", "level": 1, "slot": "slot-0",
			"position": {"x": -40.97, "z": -29.41}, "pvp": false})
	game.show_world_hunt()
	await process_frame
	var cards: Array = game.modal_body.get_children().filter(func(child): return String(child.name).begins_with("Hunt_"))
	check(cards.size() == SITES.size(), "Hunt list holds %d of %d world creatures" % [cards.size(), SITES.size()])
	var home := Vector2.INF
	for city: Dictionary in game.state.world.cities:
		if city.id == game.player_id:
			home = Vector2(float(city.position.x), float(city.position.z))
	check(home != Vector2.INF, "The player's town is not on the world map")
	var last := -1.0
	var ordered := true
	for card: Control in cards:
		var id := String(card.name).trim_prefix("Hunt_")
		var row: Array = SITES.filter(func(s): return s[0] == id)
		if row.is_empty():
			ordered = false
			continue
		var d := home.distance_to(Vector2(row[0][3], row[0][4]))
		if not is_finite(d) or d < last - 0.01:
			ordered = false
		last = d
		if row[0][1] == "kornelom":
			var icon: Texture2D = card.icon
			check(icon != null and icon.resource_path.contains("kornelom"), "%s card has no oak portrait: %s" % [id, icon.resource_path if icon else "none"])
	check(ordered, "Hunt list is not nearest first")
	finish()

func finish() -> void:
	print("qa_world_oaks: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
