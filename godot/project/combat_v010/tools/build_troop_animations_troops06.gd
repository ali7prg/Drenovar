# Rebuild the combat libraries from the same V4 skeletons as the recruitment stage.
# godot --headless --path godot/project -s res://combat_v010/tools/build_troop_animations_troops06.gd
extends SceneTree

const SRC := "res://assets/army/troops06/"
const OUT := "res://combat_v010/animations/troops/"
# Melee and crossbow use their embedded Attack, as in CombatV010.SOURCE_FIGHT.
# Keep the archer's two-second event window and release time used by the battle clock.
const SPECS := {
	"ENG-01": {"source":"Attack", "phase":0.47, "family":"spear"},
	"ENG-02": {"source":"Attack", "phase":0.47, "family":"sword"},
	"ENG-03": {"source":"Bow_Draw", "phase":0.43, "family":"bow"},
	"ENG-04": {"source":"Attack", "phase":0.50, "family":"crossbow"},
	"ENG-06": {"source":"Attack", "phase":0.45, "family":"mounted"}
}
const SCALE_EPS := 0.0005
var report := {"package":"DRENOVAR-combat-v0.1.0", "rebuild":"English V4", "engine":Engine.get_version_info().string,
	"generator":"res://combat_v010/tools/build_troop_animations_troops06.gd", "models":[]}

func _initialize():
	call_deferred("build")

func build():
	DirAccess.make_dir_recursive_absolute(OUT)
	for id in SPECS:
		var spec: Dictionary = SPECS[id]
		var file: String = SRC + id + "-lod1.gltf"
		if not ResourceLoader.exists(file):
			push_error("Missing V4 source " + file)
			quit(1)
			return
		var model: Node3D = load(file).instantiate()
		root.add_child(model)
		await process_frame
		var player: AnimationPlayer = model.find_children("*","AnimationPlayer",true,false)[0]
		var skel: Skeleton3D = model.find_children("*","Skeleton3D",true,false)[0]
		var source: Animation = strip_scale(player.get_animation(spec.source))
		var library := AnimationLibrary.new()
		for pair in [["Walk","walk"],["Run","run"],["Trot","trot"],["Idle","idle"],["Hit","hit"],["Death","death"]]:
			if pair[0] == "Trot" and id != "ENG-06":
				continue
			var copied: Animation = strip_scale(player.get_animation(pair[0]))
			copied.loop_mode = Animation.LOOP_LINEAR if pair[1] in ["idle","walk","run","trot"] else Animation.LOOP_NONE
			if spec.family == "bow":
				var scale_path := NodePath("%s:nocked_arrow" % model.get_path_to(skel))
				var track := copied.find_track(scale_path, Animation.TYPE_SCALE_3D)
				if track < 0:
					track = copied.add_track(Animation.TYPE_SCALE_3D)
					copied.track_set_path(track, scale_path)
				copied.track_insert_key(track, 0.0, Vector3.ONE * 0.0001)
				for key in copied.track_get_key_count(track):
					copied.track_set_key_value(track, key, Vector3.ONE * 0.0001)
			library.add_animation(pair[1], copied)
		for variant in 2:
			var clip := retime_draw(source, spec.phase, variant) if spec.family == "bow" else source
			clip.loop_mode = Animation.LOOP_NONE
			library.add_animation("attack_a" if variant == 0 else "attack_b", clip)
		var path: String = OUT + id + ".res"
		if ResourceSaver.save(library, path) != OK:
			push_error("Failed to save " + path)
			quit(1)
			return
		var lod_report := []
		for lod in ["lod1", "lod2"]:
			var f: String = SRC + id + "-" + lod + ".gltf"
			var test: Node3D = load(f).instantiate()
			var missing := []
			for clip in library.get_animation_list():
				var a: Animation = library.get_animation(clip)
				for track in a.get_track_count():
					var p := a.track_get_path(track)
					var n := test.get_node_or_null(NodePath(p.get_concatenated_names()))
					if n == null or (p.get_subname_count() > 0 and (n as Skeleton3D).find_bone(str(p.get_subname(0))) < 0):
						missing.append(str(p))
			lod_report.append({"file": f, "sha256": FileAccess.get_sha256(f), "buffers": buffer_hashes(f), "missing_bindings": missing})
			assert(missing.is_empty())
			test.free()
		report.models.append({"id":id, "file":file, "library":"animations/troops/"+id+".res",
			"source_sha256":FileAccess.get_sha256(file), "source_attack":spec.source, "family":spec.family,
			"length_s":source.length, "contact_or_release_s":source.length * spec.phase,
			"event":"release" if spec.family in ["bow","crossbow","javelin"] else "contact",
			"clips":Array(library.get_animation_list()), "skeleton_path":str(model.get_path_to(skel)),
			"bone_count":skel.get_bone_count(), "lod_validation":lod_report,
			"validation":"Both LODs instantiated and every animated bone resolved."})
		model.free()
		print("EXPORTED ", id, " ", path)
	var manifest := FileAccess.open(OUT + "manifest.json", FileAccess.WRITE)
	manifest.store_string(JSON.stringify(report, "  ") + "\n")
	manifest.close()
	quit()

func buffer_hashes(file: String) -> Dictionary:
	var gltf: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file))
	var hashes := {}
	for buffer in gltf.buffers:
		hashes[buffer.uri] = FileAccess.get_sha256(file.get_base_dir().path_join(buffer.uri))
	return hashes

# Retime the whole take, including fingers, string and prop visibility together.
# In V4 the visibility switch is at frame 100/120. Preserve its short transition.
# Only the draw speed and recovery vary. The original shoulder and wrist rotations stay intact.
func retime_draw(source: Animation, event_phase: float, variant: int) -> Animation:
	var result := Animation.new()
	result.length = source.length
	var release := source.length * (100.0 / 120.0)
	var event := source.length * event_phase
	var settle := 1.66 if variant == 0 else 1.80
	for i in source.get_track_count():
		result.add_track(source.track_get_type(i))
		result.track_set_path(i, source.track_get_path(i))
		result.track_set_interpolation_type(i, source.track_get_interpolation_type(i))
		if source.track_get_type(i) == Animation.TYPE_SCALE_3D:
			# The live projectile takes over at the event. Keep it hidden through
			# recovery. Avoid a half-size prop while the action blends in.
			var hidden := Vector3.ONE * 0.0001
			result.track_insert_key(i, 0.0, hidden)
			result.track_insert_key(i, 0.169, hidden)
			result.track_insert_key(i, 0.17, Vector3.ONE)
			result.track_insert_key(i, event - 0.001, Vector3.ONE)
			result.track_insert_key(i, event, hidden)
			continue
		var drawn := 0.605 if variant == 0 else 0.635
		for k in source.track_get_key_count(i):
			var t := source.track_get_key_time(i, k)
			var dst: float
			if t < 0.15:
				dst = remap(t, 0.0, 0.15, 0.0, 0.24)
			elif t < 1.0:
				dst = remap(t, 0.15, 1.0, 0.24, drawn)
			elif t < release - 0.05:
				dst = remap(t, 1.0, release - 0.05, drawn, event - 0.025)
			elif t < release + 0.05:
				dst = event + (t - release) * 0.5
			else:
				dst = remap(t, release + 0.05, source.length, event + 0.025, settle)
			result.track_insert_key(i, dst, source.track_get_key_value(i, k))
	return result

# The troops06 clips carry identity scale tracks on every bone. They are dropped
# (acceptance: no bone scales); a non-identity key aborts the build. Exception: the archer's
# nocked arrow joint (godot/art/tripo bowstring rig) hides the arrow by scale after the release.
const SCALED_JOINTS := ["nocked_arrow"]

func strip_scale(original: Animation) -> Animation:
	var a: Animation = original.duplicate(true)
	for i in range(a.get_track_count() - 1, -1, -1):
		if a.track_get_type(i) != Animation.TYPE_SCALE_3D:
			continue
		if bone_of(a.track_get_path(i)) in SCALED_JOINTS:
			continue
		for k in a.track_get_key_count(i):
			var s: Vector3 = a.track_get_key_value(i, k)
			assert(s.distance_to(Vector3.ONE) < SCALE_EPS, "non-identity bone scale in %s" % a.track_get_path(i))
		a.remove_track(i)
	return a

func bone_of(path: NodePath) -> String:
	return str(path.get_subname(0))
