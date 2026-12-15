extends SceneTree
## Offline, synthetic credentials only. Launch in a private temporary data directory:
## XDG_DATA_HOME=$(mktemp -d -t drenovar-map-qa-XXXXXXXX) gd --headless --path godot/project -s ../tools/qa_map_session.gd
const Session = preload("res://src/session_store.gd")
const Profile = preload("res://src/map_profile.gd")
const OLD_CACHE := "user://drenovar-v6-test-state.bin"
const SERVER := "offline-synthetic"
var passed := 0
var failures := 0


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		failures += 1
		push_error("Map session: " + what)


func isolated() -> bool:
	var folder := OS.get_environment("XDG_DATA_HOME").simplify_path()
	if not folder.is_absolute_path() or not folder.get_file().begins_with("drenovar-map-qa-"):
		return false
	if not OS.get_user_data_dir().simplify_path().begins_with(folder + "/"):
		return false
	# The engine can open logs before the script runs. Refuse any other
	# entries, including hidden files, links and saved profile directories.
	var dir := DirAccess.open("user://")
	if dir == null:
		return false
	dir.include_hidden = true
	if not dir.get_files().is_empty():
		return false
	for child in dir.get_directories():
		if child != "logs" or dir.is_link(child):
			return false
	return true


func synthetic_file(path: String) -> bool:
	if FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string("synthetic")
	file.close()
	return true


func saved_city(token: String) -> String:
	return Session.read_state(token, SERVER).get("state", {}).get("city", {}).get("id", "")


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	if not isolated():
		push_error("Use an empty temporary XDG_DATA_HOME named drenovar-map-qa-XXXXXXXX")
		quit(1)
		return
	var token := "device." + "7".repeat(64)
	var other := "device." + "9".repeat(64)
	var paths := [OLD_CACHE]
	check(Session.save_session(token) == OK, "save synthetic login")
	for build in ["1035", "1036"]:
		check(Profile.configure(build), build + " configure")
		paths.append(Session.STATE_PATH)
		check(Session.read_state(token, SERVER).is_empty(), build + " no stale map")
		check(Session.read_session() == token, build + " same login")
		var state := {"playerId": "synthetic", "city": {"id": build}, "world": {"id": "synthetic"}}
		check(Session.save_state(token, state, 0, SERVER) == OK, build + " save")
		check(saved_city(token) == build, build + " restore")
		check(Session.read_state(other, SERVER).is_empty(), build + " wrong profile")
		check(Session.read_state(token, "other").is_empty(), build + " wrong server")
	check(Profile.configure("1035") and saved_city(token) == "1035", "switch back")
	for path: String in paths:
		check(synthetic_file(path + ".tmp"), "prepare interrupted save")
	check(synthetic_file(OLD_CACHE), "prepare pre-upgrade cache")
	Session.forget_state()
	for path: String in paths:
		check(not FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".tmp"), "clear " + path)
	check(Session.read_session() == token, "clear maps keeps login")
	Session.forget()
	check(not FileAccess.file_exists(Session.KEY_PATH) and Session.read_session().is_empty(), "clear login")
	print("MAP_SESSION passed=", passed, " failures=", failures)
	quit(0 if failures == 0 else 1)
