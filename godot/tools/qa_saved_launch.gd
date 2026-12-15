extends SceneTree
## Cold start with a retained native login. Run from godot/project on Linux
## with a fresh XDG_DATA_HOME=$(mktemp -d /tmp/drenovar-cold-XXXXXX),
## DRENOVAR_MOBILE_ACCOUNTS=1 and an external timeout (detects a blocked render thread).
## Pass -- --old-cache to simulate an update without a map 1036 snapshot.
const Session = preload("res://src/session_store.gd")
const Vault = preload("res://src/pc/account_vault.gd")
const Profile = preload("res://src/map_profile.gd")

class FixtureApi extends "res://src/api_pool.gd":
	var city: Dictionary
	func request(_method: HTTPClient.Method, path: String, _headers: PackedStringArray, _body: String, _timeout: float, _limit: int, _foreground := true, _current := Callable(), _json := false, _probe := 0) -> Array:
		await get_tree().process_frame
		var value := city if path.ends_with("/state") else {"api_version":6}
		return [HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(["X-Drenovar-Required-Map-Build: 1036"]), JSON.stringify(value).to_utf8_buffer(), value]

var boots := 0
var fixture: Dictionary

func intercept(node: Node) -> void:
	if node.scene_file_path != "res://main.tscn":
		return
	boots += 1
	for key in ["api", "old_api"]:
		node.get(key).free()
		var api := FixtureApi.new()
		api.city = fixture
		node.set(key, api)

func _initialize() -> void:
	if not OS.get_user_data_dir().begins_with("/tmp/drenovar-cold-"):
		quit(9)
		return
	call_deferred("run")

func run() -> void:
	root.size = Vector2i(1366, 630)
	var device := "device." + "c".repeat(64)
	var vault := Vault.new()
	vault.remember(device)
	vault.set_active(device)
	vault.set_stage("done")
	if not vault.save_now():
		quit(2)
		return
	var origin = load("res://src/main.gd").LIVE_SERVER
	fixture = JSON.parse_string(FileAccess.get_file_as_string("res://assets/first-launch-state.json"))
	fixture.serverTime = Time.get_unix_time_from_system() * 1000.0
	fixture.city.buildings[0].level = 4
	for version in ["1035", "1036"]:
		if version == "1036" and OS.get_cmdline_user_args().has("--old-cache"):
			continue
		Profile.configure(version)
		if Session.save_state(device, fixture, 0.0, origin) != OK:
			quit(2)
			return
	fixture.city.buildings[0].level = 5
	fixture.serverTime += 1
	node_added.connect(intercept)
	var start := Time.get_ticks_msec()
	change_scene_to_file("res://main.tscn")
	while Time.get_ticks_msec() - start < 100000:
		await process_frame
		var game = current_scene
		if not is_instance_valid(game) or not game.launch_done or game.restoring_session or game.changing_map:
			continue
		var ok: bool = boots == 1 and not Profile.legacy and not game.showing_cached_state and game.hall_level() == 5 and game.account_flow != null
		print("SAVED_LAUNCH ok=", ok, " scenes=", boots, " hall=", game.hall_level(), " ms=", Time.get_ticks_msec() - start)
		game.queue_free()
		for i in 35:
			await process_frame
		root.get_node("Sound").queue_free()
		await create_timer(0.25).timeout
		quit(0 if ok else 1)
		return
	quit(4)
