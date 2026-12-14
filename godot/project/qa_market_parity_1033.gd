extends SceneTree
## QA 1033 pc7, item 3: after the market (B05) goes from level I to II, the city on screen must equal the
## same city built again from the upgraded state (the next launch or a reload): the ground tiles, the
## town ground (yards and streets), the ground cover and scenery instances, the yard dressing, the
## buildings. The tester found 63 of 7 406 town ground points up to 0.141 higher and 3 grass clumps
## raised after the upgrade (native-supplement.json, city_parity_diagnosis).
##
##   godot --headless --path . -s qa_market_parity_1033.gd -- --states=<market-city.json> [--no-pc]
## market-city.json: {"before", "after", "sweep"} /api/state answers made by a drenovar-server checkout's V6 code:
##   DRENOVAR_SERVER_ROOT=<drenovar-server> node godot/tools/qa-pc7/make-market-city.mjs <market-city.json>
## Buildings stay within levels I–V (VI and higher are not in the game yet).

const Lang = preload("res://src/i18n/loc.gd")
const EPS := 0.0005

var failures: Array[String] = []
var checks := 0
var report := {}
var relevelled := 0

func check(value: bool, detail: String) -> void:
	checks += 1
	if not value:
		failures.append(detail)
		push_error(detail)
	print(("PASS " if value else "FAIL ") + detail)

func _initialize() -> void:
	call_deferred("run")

func arg(name: String, fallback := "") -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.trim_prefix("--" + name + "=")
	return fallback

func game_data() -> Dictionary:
	# The same data main.gd uses (game.json plus the V6 art manifest).
	var data: Dictionary = JSON.parse_string(Lang.localize_json(FileAccess.get_file_as_string("res://assets/game.json")))
	var v6_art: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/architecture-v6/manifest.json"))
	if v6_art is Dictionary:
		for type: String in v6_art.get("levels", {}):
			if not data.levelModels.has(type):
				data.levelModels[type] = {}
			data.levelModels[type].merge(v6_art.levels[type], false)
	return data

func settle(stage: Node3D, frames := 90) -> void:
	if not arg("shots").is_empty():
		frames = 3   # a window on a software renderer: seconds per frame
	for i in frames:
		await process_frame
	# A street layout on a worker (PC) finishes and is presented.
	var deadline := Time.get_ticks_msec() + 20000
	while not stage.town_plan_tasks.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	for i in (3 if not arg("shots").is_empty() else 30):
		await process_frame

## Every vertex of a mesh (world space), keyed by its X/Z position (rounded to 1 mm).
func mesh_heights(node: MeshInstance3D) -> Dictionary:
	var out := {}
	if node == null or not is_instance_valid(node) or node.mesh == null:
		return out
	for s in node.mesh.get_surface_count():
		var arrays: Array = node.mesh.surface_get_arrays(s)
		for v: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			var w := node.global_transform * v
			out[Vector3i(roundi(w.x * 1000.0), s, roundi(w.z * 1000.0))] = w.y
	return out

## The X/Z of a key: Vector3i(x mm, surface, z mm) or "…@x mm,z mm".
func where(key: Variant) -> Vector2:
	if key is Vector3i:
		return Vector2(key.x / 1000.0, key.z / 1000.0)
	var tail := str(key).get_slice("@", str(key).get_slice_count("@") - 1)
	return Vector2(float(tail.get_slice(",", 0)) / 1000.0, float(tail.get_slice(",", 1)) / 1000.0)

func compare_heights(label: String, a: Dictionary, b: Dictionary) -> Dictionary:
	var differ := 0
	var worst := 0.0
	var at := Vector2.ZERO
	var unmatched := 0
	for key in a:
		if not b.has(key):
			unmatched += 1
			continue
		var d := absf(float(a[key]) - float(b[key]))
		if d > EPS:
			differ += 1
			if d > worst:
				worst = d
				at = where(key)
	unmatched += b.size() - (a.size() - unmatched)
	var row := {"points": a.size(), "differ": differ, "max": snappedf(worst, 0.0001), "at": var_to_str(at), "unmatched": unmatched}
	report[label] = row
	return row

func tile_heights(stage: Node3D) -> Dictionary:
	var out := {}
	var index := 0
	for part: Variant in stage.city_ground_meshes:
		index += 1
		if part is MeshInstance3D and is_instance_valid(part):
			var rows := mesh_heights(part)
			for key: Vector3i in rows:
				out[Vector3i(key.x, key.y + 16 * index, key.z)] = rows[key]
	return out

## The instances of every scenery batch (grass, flowers, stones, trees, dressing) as (mesh, x, z) → y.
func batch_heights(stage: Node3D) -> Dictionary:
	var out := {}
	for batch: Dictionary in stage.render_batches:
		if not is_instance_valid(batch.node):
			continue
		var mm: MultiMesh = (batch.node as MultiMeshInstance3D).multimesh
		var key_mesh := str(mm.mesh.resource_path) + "#" + str(mm.mesh.get_aabb()) + "#" + JSON.stringify(batch.layer) + \
			("#ground" if batch.node.get_parent() == stage.city_ground_detail else "")
		var xform: Transform3D = (batch.node as Node3D).global_transform
		# Every instance (the cluster buffers), not only the ones the camera shows.
		for buffer: PackedFloat32Array in batch.clusters:
			for slot in range(0, buffer.size(), 12):
				var w := xform * Vector3(buffer[slot + 3], buffer[slot + 7], buffer[slot + 11])
				out[key_mesh + "@" + str(roundi(w.x * 1000.0)) + "," + str(roundi(w.z * 1000.0))] = w.y
	return out

func node_heights(parent: Node3D) -> Dictionary:
	var out := {}
	for child in parent.get_children():
		if child is Node3D:
			var w: Vector3 = (child as Node3D).global_position
			out[str(child.get_meta("city_signature", child.name)).get_slice("|", 0) + "@" + str(roundi(w.x * 1000.0)) + "," + str(roundi(w.z * 1000.0))] = w.y
	return out

func town_dressing(stage: Node3D) -> Dictionary:
	var out := {}
	for child in stage.town.get_children():
		if child is MeshInstance3D and child != stage.town.ground:
			var rows := mesh_heights(child)
			for key in rows:
				out[str(child.name) + str(key)] = rows[key]
		elif child is MultiMeshInstance3D:
			var mm: MultiMesh = child.multimesh
			for i in mm.instance_count:
				var w: Transform3D = child.global_transform * mm.get_instance_transform(i)
				out[str(child.name) + "@" + str(roundi(w.origin.x * 1000.0)) + "," + str(roundi(w.origin.z * 1000.0))] = w.origin.y
	return out

func compare(label: String, live: Node3D, fresh: Node3D) -> void:
	for zoom in [36.0, 80.0]:
		for stage in [live, fresh]:
			stage.target = Vector3(-12, 0, 16)
			stage.zoom = zoom
			stage.update_camera(0, true)
			stage.update_visible_batches()
	var rows := {
		"town ground": compare_heights(label + " town ground", mesh_heights(live.town.ground), mesh_heights(fresh.town.ground)),
		"ground tiles": compare_heights(label + " ground tiles", tile_heights(live), tile_heights(fresh)),
		"scenery": compare_heights(label + " scenery", batch_heights(live), batch_heights(fresh)),
		"yard dressing": compare_heights(label + " yard dressing", town_dressing(live), town_dressing(fresh)),
		"buildings": compare_heights(label + " buildings", node_heights(live.buildings), node_heights(fresh.buildings)),
	}
	for part in rows:
		var row: Dictionary = rows[part]
		check(row.differ == 0 and row.unmatched == 0, "%s: %s heights equal a rebuild (%d points, %d differ, max %.4f at %s, %d unmatched)" % [
			label, part, row.points, row.differ, row.max, row.at, row.unmatched])

## --shots=<dir> (a window, not --headless): the same camera near the market on the live scene and on
## the rebuilt one.
func shot(stage: Node3D, other: Node3D, path: String) -> void:
	other.visible = false
	stage.visible = true
	stage.camera.make_current()
	for i in 3:
		stage.target = Vector3(-12, 0, 16)
		stage.zoom = 26.0
		stage.update_camera(0, true)
		stage.update_visible_batches()
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
	other.visible = true

func rebuilt(data: Dictionary, state: Dictionary) -> Node3D:
	var stage = load("res://src/landscape.gd").new()
	root.add_child(stage)
	if not arg("shots").is_empty():
		for other in root.get_children():
			if other != stage and other is Node3D:
				other.visible = false
	await stage.setup(data, state.duplicate(true), "city", {})
	await settle(stage)
	return stage

func run() -> void:
	if arg("pc", "1") != "0" and not "--no-pc" in OS.get_cmdline_user_args():
		Engine.set_meta("drenovar_pc", true)
	var states: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(arg("states")))
	var before: Dictionary = states.before
	var after: Dictionary = states.after
	var data := game_data()
	print("QA_MARKET_PARITY buildings=", before.city.buildings.size(), " pc=", Engine.get_meta("drenovar_pc", false))
	# 1. The city as it was, then the upgrade arrives (the live game: present(state) after the server's answer).
	var live: Node3D = await rebuilt(data, before)
	if arg("shots").is_empty():
		var plain: Node3D = await rebuilt(data, before)
		compare("initial", plain, live)
		plain.free()
	live.present(after.duplicate(true))
	await settle(live)
	# 2. The same upgraded state built from the start (a reload / the next launch).
	var fresh: Node3D = await rebuilt(data, after)
	compare("market I→II", live, fresh)
	var shots := arg("shots")
	if not shots.is_empty():
		await shot(live, fresh, shots.path_join("market-upgraded.png"))
		await shot(fresh, live, shots.path_join("market-reloaded.png"))
		print("QA_MARKET_PARITY shots ", shots, " checks=", checks, " failures=", failures.size())
		quit(0 if failures.is_empty() else 1)
		return
	# 3. Once more on the result (a second upgrade answer echoing the same city changes nothing).
	live.present(after.duplicate(true))
	await settle(live, 20)
	compare("echo", live, fresh)
	fresh.free()
	# 4. Every building one level up, each on its own, on the same live scene (back to «before» between).
	for row: Dictionary in states.get("sweep", []):
		# Buildings go up to level V in the game (VI and higher are still in development).
		var above_five: Array = row.state.city.buildings.filter(func(b): return int(b.level) > 5)
		check(above_five.is_empty(), "%s +1: every building within levels I–V" % row.type)
		if not above_five.is_empty():
			continue
		var was := batch_heights(live)
		live.present(row.state.duplicate(true))
		await settle(live, 20)
		var now := batch_heights(live)
		var lifted := 0
		for key in now:
			if was.has(key) and absf(float(was[key]) - float(now[key])) > EPS:
				lifted += 1
		relevelled += lifted
		if lifted > 0:
			print("NOTE %s +1: %d scenery instances followed the ground" % [row.type, lifted])
		var again: Node3D = await rebuilt(data, row.state)
		compare("%s +1" % row.type, live, again)
		again.free()
		live.present(before.duplicate(true))
		await settle(live, 20)
	fresh = await rebuilt(data, before)
	compare("back to the start", live, fresh)
	var out := arg("out")
	if not out.is_empty():
		var file := FileAccess.open(out, FileAccess.WRITE)
		file.store_string(JSON.stringify({"checks": checks, "failures": failures, "relevelled": relevelled, "report": report}, "  "))
	print("QA_MARKET_PARITY checks=", checks, " failures=", failures.size(), " relevelled=", relevelled)
	live.free()
	fresh.free()
	quit(0 if failures.is_empty() else 1)
