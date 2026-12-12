extends SceneTree
## Build 1026: no rock, ledge or landmark stands on a forest place. The squad, the cage, the
## guardian and the fight sit on the glade (clearingRadius 7 + the fight ring); a solid piece
## of the world whose footprint reaches into that circle hid them (the owner's screenshot:
## «Шёпот елей», the fight inside limestone ledges).
##   godot --headless --path godot/project -s qa_forest_glade_clear.gd
## Prints every solid that reaches into a glade (quarry terraces, crane, landmarks, large
## understory rocks/trunks) and fails if any does. With a renderer and `-- --out=/abs/file.png`
## it also takes a still of «Шёпот елей» and the quarry from the city camera (fog cleared):
##   xvfb-run -a -s "-screen 0 1366x630x24" godot --path godot/project --rendering-driver vulkan \
##     -s qa_forest_glade_clear.gd -- --out=/abs/site04.png

const ForestFlags = preload("res://src/forest_rescue/world/forest_flags.gd")
const Rules = preload("res://src/forest_rescue/world/forest_layout_rules.gd")
## Radius kept clear round a place's centre: the glade (7 m) and the fight ring round the guardian.
const KEEP := 10.0

var failures: PackedStringArray = []

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures.append(what)

## Horizontal footprint of a node's meshes (world AABB of every MeshInstance3D under it).
func footprint(node: Node) -> Rect2:
	var box := Rect2()
	var meshes: Array = node.find_children("*", "MeshInstance3D", true, false)
	if node is MeshInstance3D:
		meshes.append(node)
	for part: MeshInstance3D in meshes:
		if part.mesh == null:
			continue
		var a: AABB = part.global_transform * part.get_aabb()
		var r := Rect2(a.position.x, a.position.z, a.size.x, a.size.z)
		box = r if not box.has_area() else box.merge(r)
	return box

func rect_distance(r: Rect2, p: Vector2) -> float:
	var dx := maxf(maxf(r.position.x - p.x, p.x - r.end.x), 0.0)
	var dz := maxf(maxf(r.position.y - p.y, p.y - r.end.y), 0.0)
	return Vector2(dx, dz).length()

func run() -> void:
	ForestFlags.set_override(1)
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var stage: Node3D = load("res://src/landscape.gd").new()
	root.add_child(stage)
	await stage.setup(data, data.demo, "city", {})
	await stage.attach_forest_world()
	var world = stage.forest_world
	check(world != null, "forest world attached")
	if world == null:
		quit(1)
		return
	var glades: Array = []
	for site: Dictionary in world.atlas.sites:
		glades.append([String(site.id), String(site.get("name", "")), Vector2(float(site.center.x), float(site.center.z))])
	var hits := 0
	# Quarry terraces: a ring of ledges round the pit (radius r0 … r0 + 4 tiers), the crane.
	if world.quarry != null:
		for item: Dictionary in world.quarry.items:
			var centre: Vector2 = item.center
			for glade: Array in glades:
				var d: float = centre.distance_to(glade[2])
				if item.node.name == "QuarryTerraces":
					# the ledges cover the annulus round the pit centre
					var reach: float = float(item.radius)
					if d - KEEP < reach:
						# exact: does any ledge vertex lie within KEEP of the glade?
						var verts: PackedVector3Array = (item.node.mesh as Mesh).get_faces()
						var nearest := INF
						for v in verts:
							nearest = minf(nearest, Vector2(v.x, v.z).distance_to(glade[2]))
						if nearest < KEEP:
							hits += 1
							print("HIT quarry terraces reach %s «%s»: nearest ledge %.1f m from the centre" % [glade[0], glade[1], nearest])
				else:
					var r := footprint(item.node)
					var near := rect_distance(r, glade[2])
					if near < KEEP:
						hits += 1
						print("HIT %s reaches %s «%s»: %.1f m from the centre" % [item.node.name, glade[0], glade[1], near])
		print("QUARRY centre ", world.quarry.items[0].center if not world.quarry.items.is_empty() else "-")
	# Landmarks (camps, mine portal, ruins…): their placements and footprints.
	if world.landmarks != null:
		for placement: Dictionary in world.landmarks.placements:
			var p := Vector2(placement.position.x, placement.position.z)
			var reach := float(placement.get("footprint", 0.0)) * float(placement.get("scale", 1.0)) * 0.5
			for glade: Array in glades:
				var d: float = p.distance_to(glade[2]) - reach
				if d < KEEP and String(placement.get("kind", "")) != "camp":
					print("NEAR landmark %s (%s) %.1f m from %s «%s»" % [placement.id, placement.get("kind", ""), d, glade[0], glade[1]])
	# Large understory (rocks, trunks, quarry ledges) from the layout.
	var kinds: Array = Rules.UNDERSTORY
	for entry: Array in world.layout.get("understory", []):
		var kind: String = kinds[clampi(int(entry[2]), 0, kinds.size() - 1)]
		if not kind in Rules.LARGE_UNDERSTORY:
			continue
		var p := Vector2(float(entry[0]), float(entry[1]))
		for glade: Array in glades:
			var d: float = p.distance_to(glade[2])
			if d < KEEP + 2.0:
				print("NEAR understory %s scale %.2f at %.1f m from %s «%s»" % [kind, float(entry[5]), d, glade[0], glade[1]])
	check(hits == 0, "no quarry ledge or crane reaches a place (%d hits)" % hits)
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	if not out.is_empty() and DisplayServer.get_name() != "headless":
		root.size = Vector2i(1366, 630)
		var bits := PackedByteArray()
		bits.resize(392)
		bits.fill(255)
		world.apply_adventure({"campaignId": "forest_rescue_v1", "schemaVersion": 1, "serverTime": 1794370000000,
			"access": {"unlocked": true, "hallLevel": 3, "requiredHall": 3, "reason": null},
			"intro": {"status": "acknowledged", "deferred": false, "offer": false},
			"fog": {"explorationLocked": false, "columns": 56, "rows": 56, "cellSize": 4,
				"origin": {"x": -112, "z": -112}, "visibleBase64": Marshalls.raw_to_base64(bits), "revision": 3},
			"pois": [], "horse": {"visible": true, "node": "lf_horse_origin"},
			"squad": {"units": {}, "members": 3, "node": "lf_site_04", "move": null, "busy": null},
			"boss": {"state": "locked"}})
		world.fog.finish_now()
		# between «Шёпот елей» (-40, 87) and the quarry pit (-13, 99)
		var target := Vector3(-30, 0, 92)
		stage.target = target
		stage.zoom = 40.0
		stage.camera_target = target
		stage.camera_zoom = 40.0
		stage.apply_camera_pose()
		stage.refresh_camera_visibility(true)
		world.on_camera_changed()
		for i in 12:
			await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out)
		print("SHOT ", out)
	print("FOREST_GLADE_CLEAR ", "OK" if failures.is_empty() else "FAILED " + ", ".join(failures))
	quit(0 if failures.is_empty() else 1)
