extends SceneTree
## Verify the actual cached mesh across a Worker-driven map reload without exiting Godot.
const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Profile = preload("res://src/map_profile.gd")
const Grade = preload("res://src/town_grade.gd")
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var mesh: Mesh
	var tex: Texture2D
	var last := ""
	Profile.configure("1036")
	Fog.prepare_build(Grade.surface)
	for version: String in ["1035", "1035", "1036", "1036", "1035", "1036"]:
		# Also retire a prepared job without consuming it. Its output must
		# never be installed on a new profile, even if build has to run cold.
		Profile.configure(version)
		if not last.is_empty():
			Fog.prepare_build(Grade.surface)
		var fog := Fog.new()
		fog.build(Grade.surface, Vector3.UP)
		var next: Mesh = fog.shells[0].mesh
		var reused: bool = version == last
		var correct_cache: bool = is_same(next, mesh) == reused and is_same(tex, fog.height_texture) == reused
		var ref: PackedVector3Array = Fog.make_shell_arrays(Grade.surface)[Mesh.ARRAY_VERTEX]
		var verts: PackedVector3Array = next.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var bad := absi(verts.size() - ref.size())
		for i in mini(verts.size(), ref.size()):
			if not verts[i].is_equal_approx(ref[i]):
				bad += 1
		if bad or not correct_cache:
			failures += 1
		print("FOG_PROFILE ", version, " vertices=", verts.size(), " wrong=", bad, " cache_ok=", correct_cache)
		mesh = next
		tex = fog.height_texture
		last = version
		fog.free()
	quit(0 if failures == 0 else 1)
