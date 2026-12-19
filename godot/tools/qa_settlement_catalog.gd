extends SceneTree
## Compare the playable map, the live building card and the indexed scene at each tier.
## godot --headless --path godot/project -s ../tools/qa_settlement_catalog.gd
## An exported desktop pack can be tested with --main-pack and this external script.
const Preview = preload("res://src/building_stage.gd")
const V6 = "res://assets/city/architecture-v6/manifest.json"
var failures: Array[String] = []
var checks := 0

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures.append(what)
		printerr("FAIL ", what)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	game.loopback = true
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage) or not game.launch_done:
		await process_frame
	game.set_process(false)
	var city = game.stage
	var tile := Node3D.new()
	root.add_child(tile)
	var types: Array = data.levelModels.keys()
	types.sort()
	check(types.size() == 27, "expected all building families")
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(V6))
	for type: String in manifest.levels:
		if data.levelModels.has(type):
			data.levelModels[type].merge(manifest.levels[type], false)
	var count := 0
	var next_level := 0
	for type: String in types:
		for level in range(1, 7):
			var key := "%s-%d" % [type,level]
			var record: Dictionary = city.level_model_for(type,level)
			var card := Preview.level_visual(data,type,level)
			var actual: Array = city.level_visual(type,level)
			check(not record.is_empty() and not actual.is_empty() and actual == card, "map / card " + key)
			if record.is_empty() or card.is_empty():
				continue
			check(card[0] == record.path and is_equal_approx(card[1],record.get("scale",1.0)), "path / scale " + key)
			if level <= 5:
				count += 1
				check(record.path == "res://assets/city/architecture-v2/levels/%s.tscn" % key, "wrong level " + key)
			else:
				next_level += 1
				check(record.path.begins_with("res://assets/city/architecture-v6/"), "VI fallback " + key)
			var packed := load(record.path) as PackedScene
			check(packed != null, "missing scene " + key)
			if packed == null:
				continue
			var map := packed.instantiate() as Node3D
			city.prepare_model_materials(map)
			var preview := Preview.place_building(tile, packed, card[1])
			var raw := packed.instantiate() as Node3D
			var original := raw.find_children("*", "MeshInstance3D", true, false)
			check(map.get_child_count() == raw.get_child_count(), "different structure on map " + key)
			check(preview.get_child_count() == raw.get_child_count(), "different structure on card " + key)
			for mesh: MeshInstance3D in original:
				var path := raw.get_path_to(mesh)
				var live := map.get_node_or_null(path) as MeshInstance3D
				var card_part := preview.get_node_or_null(path) as MeshInstance3D
				check(live != null and live.mesh == mesh.mesh and live.transform == mesh.transform,
					"map did not use the authored geometry " + key)
				check(card_part != null and card_part.mesh == mesh.mesh and card_part.transform == mesh.transform,
					"preview did not use the authored geometry " + key)
			raw.free()
			var parts := map.find_children("*", "MeshInstance3D", true, false)
			check(not parts.is_empty(), "no visible mesh " + key)
			for part: MeshInstance3D in parts:
				var clone := preview.get_node_or_null(map.get_path_to(part)) as MeshInstance3D
				check(clone != null and clone.mesh == part.mesh, "different mesh " + key)
				if clone == null or clone.mesh == null:
					continue
				for index in part.mesh.get_surface_count():
					var mat := part.get_active_material(index)
					check(mat != null and mat == clone.get_active_material(index), "different material " + key)
					if level == 6:
						check(part.get_surface_override_material(index) == null, "I–V finish crossed into VI " + key)
					elif mat is BaseMaterial3D and mat.emission_enabled and mat.albedo_texture == null:
						check(mat.texture_filter != BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC,
							"untextured glow on anisotropic shader " + key)
			map.free()
			preview.free()
	await preload("../project/qa_scene_shutdown.gd").release(self, game)
	tile.free()
	check(count == 135 and next_level == 27, "incomplete catalog")
	print("QA_SETTLEMENT_CATALOG models=%d next=%d checks=%d failures=%d" % [count,next_level,checks,failures.size()])
	quit(0 if failures.is_empty() else 1)
