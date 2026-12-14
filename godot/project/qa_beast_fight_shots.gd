extends SceneTree
## Creature fight stills for the owner's Viking Rise comparison (animals task, build 1035 work): a combat
## lab fixture (assets/combat-lab) replayed on the real city or world scene (src/landscape.gd) with the
## battle clock stepped by hand, the creature optionally swapped for another species, frames saved as PNG.
##   xvfb-run -a -s "-screen 0 1366x630x24" godot --path godot/project --rendering-driver opengl3 \
##     -s qa_beast_fight_shots.gd -- --case=R11 [--species=kamneklyk] [--level=2] --shots=/abs/dir
##     [--from=-1500 --to=14000 --step=100 --zoom=23 --size=1366x630]
## --species/--level change only what is drawn (species id, its shown name and level of the fixture's target),
## never the fixture's events: the same server fight played by another beast.

const FPS := 30.0
const CreatureVisuals = preload("res://src/creature_visuals.gd")

var data: Dictionary
var lab: Node
var stage: Node3D
var next_packet := -INF
var packet_state: Dictionary = {}

func _initialize() -> void:
	call_deferred("run")

func arg(name: String, fallback: String) -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--%s=" % name):
			return argument.trim_prefix("--%s=" % name)
	return fallback

## The fixture with its target drawn as `species` at `level` (every snapshot).
func swapped(c: Dictionary, species: String, level: int) -> Dictionary:
	var out: Dictionary = c.duplicate(true)
	for snapshot: Dictionary in out.snapshots:
		var rows: Array = snapshot.state.world.encounters if out.map == "world" else snapshot.state.encounters
		for e: Dictionary in rows:
			if e.id != out.target:
				continue
			if not species.is_empty():
				if out.map == "world":
					e.spec.id = species
				else:
					e.species = species
					e.spec.id = species
				# the name the game shows for that species (creatures-v2 registry), not the fixture's own beast's
				var shown := str(CreatureVisuals.entry(species).get("name", ""))
				if not shown.is_empty():
					e.spec.name = shown
					if e.has("name"):
						e.name = shown
			if level > 0:
				e.level = level
	return out

func run() -> void:
	var case_name := arg("case", "R11")
	var species := arg("species", "")
	var level := int(arg("level", "0"))
	var shots := arg("shots", "")
	var from := float(arg("from", "-1500"))
	var to := float(arg("to", "14000"))
	var step := float(arg("step", "100"))
	var size := arg("size", "1366x630").split("x")
	root.size = Vector2i(int(size[0]), int(size[1]))
	if not shots.is_empty():
		DirAccess.make_dir_recursive_absolute(shots)
	lab = load("res://src/combat_lab.gd").new()
	data = lab.load_game_data()
	var cases := {}
	for file in ["cases", "regressions", "matrix"]:
		for c in JSON.parse_string(FileAccess.get_file_as_string("res://assets/combat-lab/%s.json" % file)):
			cases[String(c.name)] = c
	var c: Dictionary = swapped(cases[case_name], species, level)
	var initial: Dictionary = c.snapshots[0].state
	stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, initial, String(c.map), {})
	var rows: Array = initial.world.encounters if c.map == "world" else initial.encounters
	var target: Dictionary = rows.filter(func(e): return e.id == c.target)[0]
	stage.target = stage.ground_point(stage.point(target.position)) + Vector3(-3, 2, -3)
	stage.zoom = float(arg("zoom", "23" if c.map == "city" else "42"))
	stage.update_camera(0, true)
	stage.combat_view = load("res://src/combat_presentation.gd").new()
	var army: Dictionary = initial.armies[0] if c.map == "city" else initial.world.armies[0]
	# Warm-up: models and combat libraries load before the first saved frame.
	for i in 90:
		frame(c, army, from, 1.0 / FPS)
		await process_frame
	var elapsed := from
	var index := 0
	while elapsed <= to:
		frame(c, army, elapsed, step / 1000.0)
		await process_frame
		await RenderingServer.frame_post_draw
		if not shots.is_empty():
			root.get_texture().get_image().save_png(shots.path_join("f_%04d_%+07.0f.png" % [index, elapsed]))
		index += 1
		elapsed += step
	print("QA_BEAST_FIGHT_SHOTS case=%s species=%s frames=%d" % [case_name, species, index])
	lab.free()
	quit(0)

func frame(c: Dictionary, army: Dictionary, elapsed: float, delta: float) -> void:
	if elapsed >= next_packet or elapsed < next_packet - 800.0:
		packet_state = lab.packet(c, elapsed)
		next_packet = elapsed + 800.0
	var view: Dictionary = stage.combat_view.frame(packet_state, float(army.battleAt) + elapsed, c.map)
	stage.present_armies(view.state, view.time)
	stage.present_creatures(view.state, view.time, delta)
	stage.update_camera(delta)
