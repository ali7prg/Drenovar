extends SceneTree
## The creature cards (animals task after build 1034, the owner's Viking Rise reference): every
## hunted species at every level opened on the world map, and the city hunt's card, rendered
## against the synthetic UI fixture (drenovar-server v6/tests/buildings-ui-local.mjs):
##   xvfb-run -a -s "-screen 0 1366x630x24" godot --path godot/project --rendering-driver opengl3 \
##     -s qa_beast_cards.gd -- --server=http://127.0.0.1:8792 --shots=/abs/dir [--size=2532x1170] [--only=world,city]
## World stand-ins: the fixture's world has Velkors; the other species are drawn as display-only
## copies of its first creature with their catalogue rows (gameplay37 catalog.mjs), never sent.
## Checks (printed, exit code 1 on a failure): the card has its art, the creature rises above the
## card, five or so reward tiles, the attack is the footer's first child and the card is on screen.

const SPECIES := {
	"tenerys": {"name": "Тенерис", "strength": [15000, 35000, 90000], "hp": 1400, "attack": 80, "defense": 25, "food": [1500, 4000, 10000], "item": "claws", "rare": "dusk_crystal"},
	"velkor": {"name": "Лесной Велькор", "strength": [10000, 25000, 60000], "hp": 1900, "attack": 95, "defense": 35, "food": [1000, 3000, 8000], "item": "antlers", "rare": "forest_crystal"},
	"kamneklyk": {"name": "Камнеклык", "strength": [12000, 30000, 75000], "hp": 2300, "attack": 110, "defense": 70, "food": [1200, 3600, 9000], "item": "bones", "rare": "stone_crystal"},
	"kornelom": {"name": "Древний Корнелом", "strength": [20000, 50000, 110000], "hp": 4200, "attack": 150, "defense": 95, "food": [2000, 5000, 12000], "item": "heartwood", "rare": "forest_crystal"},
}

var game: Node
var shots_dir := "user://beast_cards"
var fixture := "http://127.0.0.1:8792"
var view_size := Vector2i(1366, 630)
var only: PackedStringArray = []
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			shots_dir = arg.trim_prefix("--shots=")
		elif arg.begins_with("--server="):
			fixture = arg.trim_prefix("--server=").trim_suffix("/")
		elif arg.begins_with("--only="):
			only = arg.trim_prefix("--only=").split(",")
		elif arg.begins_with("--size="):
			var parts := arg.trim_prefix("--size=").split("x")
			view_size = Vector2i(int(parts[0]), int(parts[1]))
	call_deferred("run")

func wanted(name: String) -> bool:
	return only.is_empty() or name in only

func check(value: bool, detail: String) -> void:
	checks += 1
	print("  ok   " if value else "  FAIL ", detail)
	if not value:
		failures.append(detail)

func frames(count: int) -> void:
	for i in count:
		await process_frame

func wait_until(condition: Callable, seconds := 10.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	return false

func shot(name: String, settle := 30) -> void:
	await frames(settle)
	var dir := ProjectSettings.globalize_path(shots_dir)
	DirAccess.make_dir_recursive_absolute(dir)
	root.get_texture().get_image().save_png(dir.path_join(name + ".png"))
	print("SHOT ", name)

## A display-only creature of `species` at `level`, standing where `base` stands.
func stand_in(base: Dictionary, species: String, level: int) -> Dictionary:
	var row: Dictionary = SPECIES[species]
	var i := level - 1
	var copy := base.duplicate(true)
	copy.id = "qa-%s-%d" % [species, level]
	copy.level = level
	copy.status = "alive"
	copy.hp = roundi(float(row.hp) * [1.0, 2.5, 6.0][i])
	copy.spec = {"id": species, "name": row.name, "level": level, "strength": row.strength[i], "hp": copy.hp,
		"attack": roundi(float(row.attack) * [1.0, 1.7, 3.0][i]), "defense": roundi(float(row.defense) * [1.0, 1.5, 2.2][i]),
		"xp": [15, 40, 100][i], "requiredHall": [1, 3, 5][i], "item": row.item, "rare": row.rare,
		"rewards": {"food": row.food[i], "hides": [10, 25, 60][i], "material": [5, 15, 30][i], "rareChance": [0.0, 0.08, 0.2][i]}}
	return copy

func check_card(tag: String) -> void:
	await frames(3)
	var card := game.modal_tools.find_child("BeastCard", true, false) as Control
	check(card != null, "%s: the card has its art head" % tag)
	if card == null:
		return
	var beast := card.find_child("BeastArt", true, false) as TextureRect
	check(beast != null and beast.texture != null, "%s: the creature's key art is loaded" % tag)
	var rise: float = card.call("overflow")
	check(rise > 40.0, "%s: the creature rises %.0f units above the card's top" % [tag, rise])
	var modal_rect: Rect2 = game.modal.get_global_rect()
	var view := root.get_visible_rect()
	check(view.encloses(modal_rect.grow_individual(0, rise, 0, 0)), "%s: the card and the creature above it are on screen (%s)" % [tag, modal_rect])
	var tiles := game.modal_body.find_child("RewardTiles", true, false) as Container
	check(tiles != null and tiles.get_child_count() >= 4, "%s: %d reward tiles" % [tag, tiles.get_child_count() if tiles != null else 0])
	var first := game.modal_footer.get_child(0) as Button if game.modal_footer.get_child_count() > 0 else null
	check(first != null and first.name == "BeastAttack", "%s: the attack is the footer's first child" % tag)
	check(not game.modal_header.visible, "%s: no window header (the ribbon carries the name)" % tag)

func run() -> void:
	root.size = view_size
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 240000
	while (game.scene_loading or not is_instance_valid(game.stage)) and Time.get_ticks_msec() < deadline:
		await process_frame
	await frames(30)
	while is_instance_valid(game.v6_panels) and not game.v6_panels.warming.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	if wanted("world"):
		await game.show_scene("world")
		await wait_until(func(): return game.map_name == "world" and not game.scene_loading, 90.0)
		await frames(40)
		var encounters: Array = game.state.get("world", {}).get("encounters", [])
		check(not encounters.is_empty(), "world: the fixture has creatures")
		if not encounters.is_empty():
			var base: Dictionary = encounters[0]
			game.inspect_encounter(base)
			await check_card("world velkor (fixture)")
			await shot("world_fixture_velkor")
			for species: String in SPECIES:
				for level in ([1, 2, 3] if species == "tenerys" else [2]):
					game.close_modal()
					await frames(2)
					game.inspect_encounter(stand_in(base, species, level))
					await check_card("world %s %d" % [species, level])
					await shot("world_%s_%d" % [species, level])
			# Display only: the attack as a signed-in player of the right hall sees it (the fixture's
			# device is not signed in), to check the cranberry «attack» beside the lapis dossier.
			game.close_modal()
			await frames(2)
			game.inspect_encounter(stand_in(base, "tenerys", 1))
			var ready := game.modal_footer.find_child("BeastAttack", true, false) as Button
			if ready != null:
				ready.disabled = false
			await shot("world_attack_ready")
			# The dossier in place of the rewards.
			var about := game.modal_footer.find_child("BeastAbout", true, false) as Button
			if about != null:
				about.pressed.emit()
				await shot("world_dossier", 10)
			game.close_modal()
	if wanted("city"):
		await game.show_scene("city")
		await wait_until(func(): return game.map_name == "city" and not game.scene_loading, 90.0)
		await frames(40)
		var hunts: Array = game.state.get("encounters", [])
		print("CITY encounters=", hunts.size())
		var base_city: Dictionary = hunts[0] if not hunts.is_empty() else {}
		if base_city.is_empty():
			var world: Array = game.state.get("world", {}).get("encounters", [])
			if not world.is_empty():
				base_city = stand_in(world[0], "tenerys", 2)
				base_city.position = {"x": 40, "z": -20}
		if not base_city.is_empty():
			game.inspect_encounter(base_city)
			await check_card("city hunt")
			await shot("city_hunt")
	print("QA_BEAST_CARDS checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures:
		print("  FAIL ", failure)
	quit(0 if failures.is_empty() else 1)
