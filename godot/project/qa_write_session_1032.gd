extends SceneTree
## QA only: puts a device key into the session store of build 1032 (src/session_store.gd), as an
## install of pc1..pc5 keeps it, so a later run of 1033 over that folder is an update of a signed-in
## install. Usage: godot --main-pack <1032 pack> -s qa_write_session_1032.gd -- --secret-file=<file>

func _initialize() -> void:
	var secret := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--secret-file="):
			secret = FileAccess.get_file_as_string(arg.trim_prefix("--secret-file=")).strip_edges()
	var store: Script = load("res://src/session_store.gd")
	var result: int = store.call("save_session", "device." + secret)
	print("QA_SESSION_1032 saved=%s path=%s" % [result == OK, ProjectSettings.globalize_path("user://drenovar-v6-test-session.bin")])
	quit(0 if result == OK else 1)
