extends SceneTree
# Build 1030 QA («животные должны переносить вес с одной опоры на другую»):
#   city_stop — the town's Tenerys (assets/game.json demo.encounters, levels I-III) at the stop of its loop
#     (from spawnedAt + 20 s, the switch to Idle): its place moves at most 2 cm and its body turns at most
#     3° until it rests, apart from frames of a standing turn step (1030: 0.180 m and 128.9°);
#   mesh — the creatures' Walk and Run on a flat floor at scale 1, every 1/30 s, the skinned mesh itself
#     (MeshInstance3D.bake_mesh_from_current_skeleton_pose, both LODs): no surface more than 2 cm under the
#     floor (1030: Velkor -42.6 cm, Tenerys -19.4, Kamneklyk -13.9, Kornelom's LOD2 +1.4..+2.0 against
#     LOD1's -1.4..-1.2: the two LODs within 1.5 cm of each other), and per support (a leg's paw, a root of Kornelom) the slide of its contact point
#     over each stance (within 1.2 cm of the floor) at most 3 cm in the world frame (the clip in place, the
#     body carried at the clip's speed_mps). Each support's measured stance frames are counted; a support
#     never measured is reported («опора не измерена»). Needs a display (xvfb-run, gl_compatibility):
#     the dummy renderer cannot bake a skinned surface; headless runs report the scenario as not run.
#   xvfb-run -a godot --rendering-method gl_compatibility --rendering-driver opengl3 --fixed-fps 30 \
#       --path godot/project -s qa_gait_1030.gd [-- --only=city_stop,mesh]
const Vis = preload("res://src/creature_visuals.gd")
const SPECIES := ["velkor", "tenerys", "kamneklyk", "kornelom"]
var checks := 0
var failures: Array = []
var only := ""

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, what: String) -> void:
	checks += 1
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		failures.append(what)

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--only="):
			only = argument.trim_prefix("--only=")
	root.size = Vector2i(1366, 630)
	if only.is_empty() or "city_stop" in only:
		await city_stop()
	if only.is_empty() or "mesh" in only:
		await mesh_contact()
	print("QA_GAIT_1030 checks=%d failures=%d" % [checks, failures.size()])
	for f in failures:
		print("  FAIL ", f)
	quit(0 if failures.is_empty() else 1)

func city_stop() -> void:
	print("QA_GAIT_1030 scenario city_stop")
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
	var scene = load("res://src/landscape.gd").new()
	root.add_child(scene)
	var base: Dictionary = data.demo.duplicate(true)
	base.armies = []
	await scene.setup(data, base, "city", {})
	var all: Array = base.encounters.duplicate(true)
	for row in all:
		base.encounters = [row]
		# City targets only appear for a hunt. Exercise the old gait on
		# approach while the local clock still has a moving patrol sample.
		base.armies = [{"id":"gait-hunters", "status":"outbound", "target":row.id}]
		scene.target = scene.ground_point(scene.point(row.patrol[0]))
		scene.zoom = 38.0
		scene.update_camera(0, true)
		var trace := []
		for k in range(-45, 660):
			var t := k / 30.0
			scene.present_creatures(base, float(row.spawnedAt) + maxf(0.0, t) * 1000.0, 1.0 / 30.0)
			await process_frame
			var a: Node3D = scene.creatures.get_node_or_null(NodePath(row.id))
			if a != null and k >= 0:
				trace.append([t, String(a.get_meta("clip", "")), a.position, a.rotation.y, String(a.get_meta("turn_step", ""))])
		var stop := -1
		for i in range(1, trace.size()):
			if trace[i - 1][1] == "Walk" and trace[i][1] == "Idle":
				stop = i
				break
		check(stop > 0, "level %d: the loop stops (Walk -> Idle) within 22 s" % int(row.level))
		if stop < 0:
			continue
		var moved := 0.0
		var turned := 0.0
		var stepped := 0
		var yaw: float = trace[stop][3]
		for i in range(stop, trace.size()):
			if trace[i][1] != "Idle":
				break
			moved = maxf(moved, Vector2(trace[i][2].x - trace[stop][2].x, trace[i][2].z - trace[stop][2].z).length())
			if trace[i][4] != "":
				stepped += 1
				yaw = trace[i][3]   # a stepped turn moves the reference with it
				continue
			turned = maxf(turned, absf(rad_to_deg(angle_difference(yaw, float(trace[i][3])))))
		check(moved <= 0.02, "level %d: from Idle on the place moves %.3f m (at most 0.02)" % [int(row.level), moved])
		check(turned <= 3.0, "level %d: the body turns %.1f° outside turn steps (at most 3; %d frames of turn steps)" % [int(row.level), turned, stepped])
	scene.free()

func mesh_contact() -> void:
	print("QA_GAIT_1030 scenario mesh")
	var scene := Node3D.new()
	root.add_child(scene)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 8.0
	cam.position = Vector3(0, 1.5, 12)
	scene.add_child(cam)
	cam.current = true
	for sp in SPECIES:
		if not Vis.active(sp):
			check(false, "%s: creatures-v2 model available" % sp)
			continue
		var actor: Node3D = load(Vis.model_path(sp, 1, "")).instantiate()
		scene.add_child(actor)
		Vis.install(actor, sp, 1, 1.0)
		var pl: AnimationPlayer = actor.find_children("*", "AnimationPlayer", true, false)[0]
		pl.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		var meshes: Array = []
		for m: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
			if m.mesh and m.skin and not String(m.name).contains("VARIANT"):
				meshes.append(m)
		var labels := support_labels(meshes)
		for variant in ["Walk", "Run"]:
			var clip := Vis.clip_name(sp, variant)
			pl.play(clip, 0)
			var length: float = pl.get_animation(clip).length
			var speed := Vis.clip_speed(sp, variant)
			var frames := roundi(length * 30.0)
			var lows := {}
			var legs := {}   # mesh -> leg -> [frame -> [low_y, contact index, contact position]]
			var baked := true
			for i in frames:
				pl.seek(float(i) / 30.0, true)
				await RenderingServer.frame_post_draw
				for mi in meshes.size():
					var m: MeshInstance3D = meshes[mi]
					var posed := m.bake_mesh_from_current_skeleton_pose()
					if posed == null:
						baked = false
						continue
					var lod := "LOD2" if String(m.name).contains("LOD2") else "LOD1"
					var verts := PackedVector3Array()
					for s in posed.get_surface_count():
						verts.append_array(posed.surface_get_arrays(s)[Mesh.ARRAY_VERTEX])
					var low := INF
					for v in verts:
						low = minf(low, v.y)
					lows[lod] = minf(float(lows.get(lod, INF)), low)
					if lod != "LOD1":
						continue
					for leg in labels[mi]:
						var idx: PackedInt32Array = labels[mi][leg]
						var best := INF
						var at := -1
						for j in idx:
							if verts[j].y < best:
								best = verts[j].y
								at = j
						if not legs.has(leg):
							legs[leg] = []
						legs[leg].append([best, at, verts])
			if not baked:
				check(false, "%s %s: the skinned mesh could be baked (run under a display: xvfb-run, gl_compatibility)" % [sp, variant])
				continue
			for lod in lows:
				check(float(lows[lod]) >= -0.02, "%s %s %s: lowest surface %+.3f m (no deeper than -0.020)" % [sp, variant, lod, float(lows[lod])])
			if lows.has("LOD1") and lows.has("LOD2"):
				# the far LOD stands on the same sole: no rise or sink at the switch (1030: Kornelom -1.4 / +1.4 cm)
				var gap := absf(float(lows.LOD1) - float(lows.LOD2))
				check(gap <= 0.015, "%s %s: LOD1 and LOD2 rest on the same sole (%.3f m apart, at most 0.015)" % [sp, variant, gap])
			for leg in legs:
				var rows: Array = legs[leg]
				var covered := 0
				var worst := 0.0
				# stances: runs of frames within 1.2 cm; the contact point of a stance is the support's lowest
				# vertex at its middle frame (a paw rolls from heel to toe: the heel that touched first lifts
				# while the toes still carry), followed through the whole stance in the world frame
				var runs := []
				var cur := []
				for i in rows.size():
					if float(rows[i][0]) < 0.012:
						cur.append(i)
					elif not cur.is_empty():
						runs.append(cur)
						cur = []
				if not cur.is_empty():
					runs.append(cur)
				for run_ in runs:
					covered += run_.size()
					var mid: int = run_[run_.size() / 2]
					var vid := int(rows[mid][1])
					var a: Vector3 = (rows[mid][2] as PackedVector3Array)[vid] + Vector3(speed * mid / 30.0, 0, 0)
					for i in run_:
						var b: Vector3 = (rows[i][2] as PackedVector3Array)[vid] + Vector3(speed * i / 30.0, 0, 0)
						worst = maxf(worst, 2.0 * Vector2(b.x - a.x, b.z - a.z).length())
				if covered == 0:
					check(sp == "kornelom", "%s %s %s: опора не измерена (no frame within 1.2 cm of the floor)%s" % [sp, variant, leg, " — a root carried in the air" if sp == "kornelom" else ""])
					continue
				check(worst <= 0.03, "%s %s %s: contact slides %.3f m over a stance (at most 0.030; %d frames measured)" % [sp, variant, leg, worst, covered])
		actor.free()
	scene.free()

# Per mesh: support label -> vertex indices whose strongest bone belongs to that leg or root.
func support_labels(meshes: Array) -> Array:
	var out := []
	for m: MeshInstance3D in meshes:
		var skel := m.get_node(m.skeleton) as Skeleton3D
		var names := {}
		for b in m.skin.get_bind_count():
			var bone := m.skin.get_bind_bone(b)
			names[b] = skel.get_bone_name(bone) if bone >= 0 else String(m.skin.get_bind_name(b))
		var legs := {}
		var offset := 0
		for s in m.mesh.get_surface_count():
			var arrays := m.mesh.surface_get_arrays(s)
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var count: int = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			var per := bones.size() / maxi(count, 1)
			for v in count:
				var best := -1
				var w := -1.0
				for k in per:
					if weights[v * per + k] > w:
						w = weights[v * per + k]
						best = bones[v * per + k]
				var n := String(names.get(best, ""))
				var leg := ""
				for side in ["Front_L", "Front_R", "Hind_L", "Hind_R"]:
					if n.ends_with(side) and not n.begins_with("UpperLeg") and not n.begins_with("Shoulder") and not n.begins_with("Hip"):
						leg = side
				if n.begins_with("Root_"):
					leg = n.substr(0, n.rfind("_"))
				if leg != "":
					if not legs.has(leg):
						legs[leg] = PackedInt32Array()
					legs[leg].append(offset + v)
			offset += count
		out.append(legs)
	return out
