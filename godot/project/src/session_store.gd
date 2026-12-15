extends RefCounted
const Lang = preload("res://src/i18n/loc.gd")

const SESSION_PATH := "user://drenovar-v6-test-session.bin"
const TOKEN_LENGTH := 129
# Device account of the Cloudflare server: "device." + a 256-bit secret in hex.
const DEVICE_PREFIX := "device."
const DEVICE_LENGTH := 71

static func valid(token: String) -> bool:
	if token.length() == DEVICE_LENGTH and token.begins_with(DEVICE_PREFIX):
		for index in range(DEVICE_PREFIX.length(), DEVICE_LENGTH):
			if not token[index] in "0123456789abcdef":
				return false
		return true
	if token.length() != TOKEN_LENGTH or token[64] != ".":
		return false
	for index in TOKEN_LENGTH:
		if index != 64 and not token[index] in "0123456789abcdef":
			return false
	return true

static func is_device(token: String) -> bool:
	return token.begins_with(DEVICE_PREFIX) and valid(token)

const KEY_PATH := "user://drenovar-v6-test-session.key"

# v1 derived the key from OS.get_unique_id() (identifierForVendor on iOS), which iOS
# may change for a re-signed sideloaded app; the saved login then became unreadable.
# v2 uses a random per-install secret kept next to the session (both live in the
# app's private container). v1 files are still read once and re-saved as v2.
static func legacy_key() -> PackedByteArray:
	var device := OS.get_unique_id()
	if device.is_empty():
		return PackedByteArray()
	return ("DRENOVAR-iOS-session-v1:" + device).sha256_buffer()

static func key(create := false) -> PackedByteArray:
	if FileAccess.file_exists(KEY_PATH):
		var stored := FileAccess.get_file_as_bytes(KEY_PATH)
		if stored.size() == 32:
			return ("DRENOVAR-iOS-session-v2:" + stored.hex_encode()).sha256_buffer()
	if not create:
		return PackedByteArray()
	var secret := Crypto.new().generate_random_bytes(32)
	var file := FileAccess.open(KEY_PATH, FileAccess.WRITE)
	if file == null:
		return PackedByteArray()
	file.store_buffer(secret)
	file.close()
	return ("DRENOVAR-iOS-session-v2:" + secret.hex_encode()).sha256_buffer()

static func read_with(encryption_key: PackedByteArray) -> String:
	if encryption_key.is_empty() or not FileAccess.file_exists(SESSION_PATH):
		return ""
	var file := FileAccess.open_encrypted(SESSION_PATH, FileAccess.READ, encryption_key)
	if file == null or not file.get_length() in [TOKEN_LENGTH, DEVICE_LENGTH]:
		return ""
	var token := file.get_as_text()
	return token if valid(token) else ""

static func read_session() -> String:
	var token := read_with(key())
	if token.is_empty():
		token = read_with(legacy_key())
		if not token.is_empty():
			save_session(token)
	return token

static func save_session(token: String) -> Error:
	if not valid(token):
		return ERR_INVALID_DATA
	var encryption_key := key(true)
	if encryption_key.is_empty():
		return ERR_UNAVAILABLE
	var temporary := SESSION_PATH + ".tmp"
	var file := FileAccess.open_encrypted(temporary, FileAccess.WRITE, encryption_key)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(token)
	file.close()
	var result := DirAccess.rename_absolute(temporary, SESSION_PATH)
	if result != OK:
		DirAccess.remove_absolute(temporary)
	return result

# Last known game state of the signed-in account, encrypted with the same per-install
# key. It lets the app open the player's own city immediately at launch while the
# server is contacted in the background. It is bound to the session that wrote it:
# a different login never sees another account's city.
# Keep credentials across map upgrades but never apply snapshots to the other terrain.
const MapProfile = preload("res://src/map_profile.gd")
static var STATE_PATH: String:
	get:
		return "user://drenovar-v6-test-state-map1035.bin" if MapProfile.legacy else "user://drenovar-v6-test-state-map1036.bin"
const STATE_LIMIT := 16 * 1024 * 1024

static func save_state(token: String, game_state: Dictionary, clock_offset: float, server_id := "") -> Error:
	if not valid(token) or not game_state.has("city") or not game_state.has("world"):
		return ERR_INVALID_DATA
	var encryption_key := key(true)
	if encryption_key.is_empty():
		return ERR_UNAVAILABLE
	# 1032: the copy is in the language it was shown in (server texts are translated as they
	# arrive); a copy of another language is not shown (read_state).
	var record := JSON.stringify({"owner": token.sha256_text(), "offset": clock_offset,
		"server": server_id, "savedAt": Time.get_unix_time_from_system(), "language": Lang.language, "state": game_state})
	var temporary := STATE_PATH + ".tmp"
	var file := FileAccess.open_encrypted(temporary, FileAccess.WRITE, encryption_key)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(record)
	file.close()
	var result := DirAccess.rename_absolute(temporary, STATE_PATH)
	if result != OK:
		DirAccess.remove_absolute(temporary)
	return result

# Returns {"state": Dictionary, "offset": float, "savedAt": float} or {} when there is
# no usable copy for this session.
static func read_state(token: String, server_id := "") -> Dictionary:
	var encryption_key := key()
	if not valid(token) or encryption_key.is_empty() or not FileAccess.file_exists(STATE_PATH):
		return {}
	var file := FileAccess.open_encrypted(STATE_PATH, FileAccess.READ, encryption_key)
	if file == null or file.get_length() > STATE_LIMIT:
		return {}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary:
		return {}
	var record: Dictionary = parser.data
	if record.get("owner", "") != token.sha256_text() or not record.get("state") is Dictionary:
		return {}
	if not server_id.is_empty() and record.get("server", "") != server_id:
		return {}
	if str(record.get("language", "ru")) != Lang.language:
		return {}
	var game_state: Dictionary = record.state
	if not game_state.has("city") or not game_state.has("world") or not game_state.has("playerId"):
		return {}
	return {"state": game_state, "offset": float(record.get("offset", 0.0)), "savedAt": float(record.get("savedAt", 0.0))}

static func forget_state() -> void:
	# Explicit sign-out also drops snapshots made before map negotiation.
	for cache in ["user://drenovar-v6-test-state.bin", "user://drenovar-v6-test-state-map1035.bin", "user://drenovar-v6-test-state-map1036.bin"]:
		for path in [cache, cache + ".tmp"]:
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)

static func forget() -> void:
	forget_pending_login()
	forget_state()
	for path in [SESSION_PATH, SESSION_PATH + ".tmp", KEY_PATH]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

# A browser sign-in can outlive the iOS process while Safari is in front.
# Only the proof is retained, encrypted and bound to the selected servers.
const LOGIN_PATH := "user://drenovar-v6-browser-login.bin"
static func save_pending_login(proof: String, server_id: String, login_host: String, expires_at: float) -> Error:
	if proof.length() != 64:
		return ERR_INVALID_DATA
	for letter in proof:
		if not letter in "0123456789abcdef":
			return ERR_INVALID_DATA
	var encryption_key := key(true)
	if encryption_key.is_empty():
		return ERR_UNAVAILABLE
	var temporary := LOGIN_PATH + ".tmp"
	var file := FileAccess.open_encrypted(temporary, FileAccess.WRITE, encryption_key)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify({"proof":proof,"server":server_id,"login_host":login_host,"expires_at":expires_at}))
	file.close()
	var result := DirAccess.rename_absolute(temporary, LOGIN_PATH)
	if result != OK:
		DirAccess.remove_absolute(temporary)
	return result

static func read_pending_login(server_id: String, login_host: String, now := -1.0) -> Dictionary:
	var encryption_key := key()
	if encryption_key.is_empty() or not FileAccess.file_exists(LOGIN_PATH):
		return {}
	var file := FileAccess.open_encrypted(LOGIN_PATH, FileAccess.READ, encryption_key)
	if file == null or file.get_length() > 2048:
		return {}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary:
		return {}
	var record: Dictionary = parser.data
	if record.get("server", "") != server_id or record.get("login_host", "") != login_host:
		return {}
	var deadline := float(record.get("expires_at", 0.0))
	var current := Time.get_unix_time_from_system() if now < 0.0 else now
	if deadline <= current or deadline > current + 300.0:
		return {}
	var proof := str(record.get("proof", ""))
	if proof.length() != 64:
		return {}
	for letter in proof:
		if not letter in "0123456789abcdef":
			return {}
	return {"proof":proof,"expires_at":deadline}

static func forget_pending_login() -> void:
	for path in [LOGIN_PATH, LOGIN_PATH + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
