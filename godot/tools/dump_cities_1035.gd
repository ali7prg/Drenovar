extends SceneTree
# Build 1035, solids (task #12): towns of every town hall level I-V (and a dense level-V town), each with its wall
# as the client sends it with a march (main.gd march_wall) and targets round it (the town's creatures and a ring
# 8-14 m beyond the wall line on dry ground), for the server's city routes (godot/tools/solids-routes-1035.mjs).
#   cd godot/project && godot --headless --path . -s ../tools/dump_cities_1035.gd -- /tmp/cities.json
const TYPES := ["ECO-05", "RES-01", "RES-02", "RES-03", "RES-04", "ECO-01", "ECO-02", "ECO-03", "ECO-04",
	"MIL-01", "MIL-02", "MIL-03", "SUP-01", "SUP-03", "SUP-04", "SUP-05", "RES-01", "RES-02", "RES-03", "RES-04",
	"ECO-01", "ECO-02", "MIL-01", "SUP-01"]
const LAYOUTS := [["hall1", 1, 4], ["hall2", 2, 6], ["hall3", 3, 9], ["hall4", 4, 12], ["hall5", 5, 16], ["hall5_dense", 5, 24]]


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var out: Array = []
	for layout: Array in LAYOUTS:
		var state: Dictionary = data.demo.duplicate(true)
		var buildings: Array = []
		for n in int(layout[2]):
			buildings.append({"id": "building-%d" % n, "type": TYPES[n], "plotId": data.plots[n].id, "level": int(layout[1])})
		state.city.buildings = buildings
		state.city.kingdom.clearedPlots = data.plots.slice(0, int(layout[2])).map(func(p): return p.id)
		var stage = load("res://src/landscape.gd").new()
		root.add_child(stage)
		await stage.setup(data, state, "city", {})
		var walls = stage.walls
		var wall := {}
		if walls.visible and walls.radii.size() == walls.SAMPLES:
			var radii: Array = []
			for r in walls.radii:
				radii.append(snappedf(r, 0.1))
			var gates: Array = []
			for k in walls.gates.size():
				gates.append([int(walls.gates[k]), int(walls.gate_half(k))])
			wall = {"cx": snappedf(walls.center.x, 0.01), "cz": snappedf(walls.center.y, 0.01), "radii": radii, "gates": gates}
		var targets: Array = state.encounters.map(func(e): return {"id": e.id, "x": float(e.position.x), "z": float(e.position.z)})
		for k in 16:
			var a := TAU * k / 16.0
			var d := Vector2(cos(a), sin(a))
			var centre: Vector2 = walls.center if walls.radii.size() == walls.SAMPLES else Vector2(0, 5)
			var r: float = walls.radius_at(centre.x + d.x * 40.0, centre.y + d.y * 40.0) if walls.radii.size() == walls.SAMPLES else 30.0
			for beyond in [11.0, 8.0, 14.0]:
				var q: Vector2 = centre + d * (r + beyond)
				q = Vector2(roundf(q.x), roundf(q.y))
				if maxf(absf(q.x), absf(q.y)) <= 54.0 and stage.dry_ground(Vector3(q.x, 0.0, q.y)):
					targets.append({"id": "ring%02d" % k, "x": q.x, "z": q.y})
					break
		out.append({"name": layout[0], "hall": layout[1], "state": state, "wall": wall, "targets": targets})
		print("DUMPED %s walls.visible=%s targets=%d" % [layout[0], walls.visible, targets.size()])
		stage.free()
		await process_frame
	var f := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	quit()
