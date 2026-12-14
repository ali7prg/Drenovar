extends SceneTree
## Build 1035, solids (task #12, round 7): the main gate scene's solid parts for the server's city routes, so a
## march out of the main gate goes round its wings as the device does (march_lanes.gd _add_scene: the scene's
## meshes between GATE_LOW and GATE_HIGH above its ground, rasterised in GATE_CELL cells of its own axes, each row
## merged into runs). One entry a wall level (game.json levelModels SUP-03, scaled by landscape.gd
## GATE_SCENE_SCALES): boxes [centre x, centre z, half x, half z] in the scene's own units, local x along the wall,
## local z outward. Written for the device (data/field_march/gate_scenes.json, for reference) and the server.
##   cd godot/project && godot --headless --path . -s ../tools/gate_scenes_1035.gd -- <drenovar-server root>
const MarchLanes = preload("res://src/march_lanes.gd")
## landscape.gd GATE_SCENE_SCALES (its preload pulls the game's autoloads into a tool run)
const GATE_SCENE_SCALES := [1.9, 2.0, 2.0, 2.1, 2.2]

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var server: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else ""
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var levels := {}
	for level in range(1, 6):
		var entry: Variant = data.get("levelModels", {}).get("SUP-03", {}).get(str(level))
		if not entry is Dictionary:
			continue
		var packed: Variant = load(String(entry.path))
		if not packed is PackedScene:
			continue
		var scene: Node3D = (packed as PackedScene).instantiate()
		root.add_child(scene)
		var occupied := {}
		for mesh: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
			if mesh.mesh == null:
				continue
			var to_local: Transform3D = scene.global_transform.affine_inverse() * mesh.global_transform
			for s in mesh.mesh.get_surface_count():
				var arrays: Array = mesh.mesh.surface_get_arrays(s)
				var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
				var count := idx.size() if not idx.is_empty() else verts.size()
				for k in range(0, count - 2, 3):
					var a: Vector3 = to_local * verts[idx[k] if not idx.is_empty() else k]
					var b: Vector3 = to_local * verts[idx[k + 1] if not idx.is_empty() else k + 1]
					var c: Vector3 = to_local * verts[idx[k + 2] if not idx.is_empty() else k + 2]
					if maxf(a.y, maxf(b.y, c.y)) < MarchLanes.GATE_LOW or minf(a.y, minf(b.y, c.y)) > MarchLanes.GATE_HIGH:
						continue
					var n := maxi(1, ceili(maxf(a.distance_to(b), maxf(b.distance_to(c), c.distance_to(a))) / MarchLanes.GATE_CELL))
					for i in n + 1:
						for j in n + 1 - i:
							var p: Vector3 = a + (b - a) * (float(i) / n) + (c - a) * (float(j) / n)
							if p.y >= MarchLanes.GATE_LOW and p.y <= MarchLanes.GATE_HIGH:
								occupied[Vector2i(floori(p.x / MarchLanes.GATE_CELL), floori(p.z / MarchLanes.GATE_CELL))] = true
		var rows := {}
		for cell: Vector2i in occupied:
			if not rows.has(cell.y):
				rows[cell.y] = []
			rows[cell.y].append(cell.x)
		var boxes: Array = []
		var cs := MarchLanes.GATE_CELL
		for z: int in rows:
			var xs: Array = rows[z]
			xs.sort()
			var start: int = xs[0]
			for i in range(1, xs.size() + 1):
				if i == xs.size() or int(xs[i]) != int(xs[i - 1]) + 1:
					var end: int = xs[i - 1]
					boxes.append([snappedf((start + end + 1) * 0.5 * cs, 0.001), snappedf((z + 0.5) * cs, 0.001), snappedf((end - start + 1) * 0.5 * cs, 0.001), snappedf(0.5 * cs, 0.001)])
					if i < xs.size():
						start = xs[i]
		levels[str(level)] = {"scale": GATE_SCENE_SCALES[level - 1], "boxes": boxes}
		scene.free()
		print("GATE level %d: %d boxes" % [level, boxes.size()])
	var text := JSON.stringify({"version": 1, "source": "godot/tools/gate_scenes_1035.gd (build 1035 solids): the main gate scene's solid parts", "levels": levels})
	var f := FileAccess.open("res://data/field_march/gate_scenes.json", FileAccess.WRITE)
	f.store_string(text)
	f = null
	if not server.is_empty():
		var g := FileAccess.open(server.path_join("v6/gate-scenes.json"), FileAccess.WRITE)
		g.store_string(text)
	quit(0)
