extends RefCounted
## Profiles saved on this computer (accounts-v1, PC builds from 1033).
##
## Every profile is a device key of the shared server ("device.<64 hex>": the server knows only its
## hash) and what the account window shows about it (game ID, nickname, settlement, world, hall, linked
## ways in). The active profile opens at launch; the others stay for «Switch account».
##
## Protection: on Windows the whole record is sealed with DPAPI for the signed-in Windows user
## (CryptProtectData, scope CurrentUser, through the system's own PowerShell: no extra binary). It is
## readable only by this Windows user on this computer. Elsewhere (Linux, macOS, QA) it is an
## AES-encrypted file with a random key next to it, as the session store of 1032 (src/session_store.gd).
##
## Also kept here: the first-launch stage («intro» → «choice» → «done»), so a player who closed the game
## on the choice window comes back to it, and the key of a guest creation in flight (`pending_guest`):
## it is written before the request leaves, so a repeat after a lost answer or a restart is the same
## creation on the server (POST /api/auth/guest is keyed by the device key).

const SessionStore = preload("res://src/session_store.gd")

const PATH := "user://accounts-v1.dat"
const KEY_PATH := "user://accounts-v1.key"
const ENTROPY := "DRENOVAR-accounts-v1"
const MAGIC_DPAPI := "DRENOVAR-DPAPI-1\n"
const MAGIC_FILE := "DRENOVAR-FILE-1\n"
const STAGES := ["", "intro", "choice", "done"]

var data := {"version": 1, "profiles": [], "active": "", "stage": "", "pending_guest": "", "pending_guest_at": 0.0}
var protection := ""        # "dpapi", "file-key" or "" (nothing saved yet)
var last_error := ""
var migrated_from_1032 := false
## Something in the record changed since the last save (remember() of the same summary changes nothing).
var changed := false
var _mutex := Mutex.new()
var _save_thread: Thread = null
var _save_again := false

static func windows() -> bool:
	return OS.get_name() == "Windows"

## A new device key (256 random bits).
static func new_session() -> String:
	return SessionStore.DEVICE_PREFIX + Crypto.new().generate_random_bytes(32).hex_encode()

# ------------------------------------------------------------------ profiles

func profiles() -> Array:
	return data.profiles

func active() -> String:
	return str(data.get("active", ""))

func stage() -> String:
	return str(data.get("stage", ""))

func profile(session: String) -> Dictionary:
	for entry: Dictionary in data.profiles:
		if entry.get("session", "") == session:
			return entry
	return {}

## Adds or updates a profile (by its device key) with what the server said about it.
func remember(session: String, info := {}) -> Dictionary:
	if not SessionStore.is_device(session):
		return {}
	var entry := profile(session)
	if entry.is_empty():
		entry = {"session": session, "playerId": "", "nickname": "", "settlement": "", "world": "", "hall": 1, "guest": true, "methods": [], "used": 0.0}
		data.profiles.append(entry)
	var before := JSON.stringify(entry)
	for key in ["playerId", "nickname", "settlement", "hall", "guest", "methods"]:
		if info.has(key) and info[key] != null:
			entry[key] = info[key]
	if info.get("world") is Dictionary:
		entry.world = str(info.world.get("name", ""))
	elif info.has("world") and info.world != null:
		entry.world = str(info.world)
	changed = changed or JSON.stringify(entry) != before
	return entry

func set_active(session: String) -> void:
	data.active = session
	var entry := profile(session)
	if not entry.is_empty():
		entry.used = Time.get_unix_time_from_system()

func set_stage(value: String) -> void:
	if value in STAGES:
		data.stage = value

func forget_profile(session: String) -> void:
	data.profiles = data.profiles.filter(func(e): return e.get("session", "") != session)
	if active() == session:
		data.active = ""

# ------------------------------------------------------------------ load (a worker thread at launch)

## Reads the record (blocking: PowerShell starts in ~0.3-1 s on Windows; main.gd runs it on a thread
## while the launch screen builds the city). A 1032 install without a record brings its device key
## along (the session store of pc1..pc5), so an update opens the same base.
func load_now() -> void:
	var loaded := false
	if FileAccess.file_exists(PATH):
		var raw := FileAccess.get_file_as_bytes(PATH)
		var text := raw.get_string_from_utf8()
		var plain := ""
		if text.begins_with(MAGIC_DPAPI):
			plain = dpapi(false, text.trim_prefix(MAGIC_DPAPI).strip_edges())
			protection = "dpapi"
		elif text.begins_with(MAGIC_FILE):
			plain = file_unseal(text.trim_prefix(MAGIC_FILE).strip_edges())
			protection = "file-key"
		var parsed: Variant = JSON.parse_string(plain) if not plain.is_empty() else null
		if parsed is Dictionary and parsed.get("profiles") is Array:
			_mutex.lock()
			data.merge(parsed, true)
			data.profiles = (parsed.profiles as Array).filter(func(e): return e is Dictionary and SessionStore.is_device(str(e.get("session", ""))))
			_mutex.unlock()
			loaded = true
		elif not plain.is_empty() or not text.is_empty():
			last_error = "unreadable record (%s)" % protection
	if not loaded:
		var old := SessionStore.read_session()
		if SessionStore.is_device(old):
			remember(old, {"guest": false})
			set_active(old)
			set_stage("done")
			migrated_from_1032 = true

# ------------------------------------------------------------------ save (sealed, atomic)

## Writes the record on a worker thread; `await vault.save()` returns once it is on disk.
func save() -> bool:
	changed = false
	var snapshot := JSON.stringify(data)
	if _save_thread != null and _save_thread.is_alive():
		_save_again = true
		while _save_thread.is_alive():
			await Engine.get_main_loop().process_frame
	if _save_thread != null:
		_save_thread.wait_to_finish()
	_save_thread = Thread.new()
	_save_thread.start(_write.bind(snapshot))
	while _save_thread.is_alive():
		await Engine.get_main_loop().process_frame
	var ok: bool = _save_thread.wait_to_finish()
	_save_thread = null
	if _save_again:
		_save_again = false
		return await save()
	return ok

## Blocking save (the game closing; QA).
func save_now() -> bool:
	return _write(JSON.stringify(data))

func _write(plain: String) -> bool:
	var sealed := ""
	var kind := ""
	if windows():
		sealed = dpapi(true, Marshalls.utf8_to_base64(plain))
		kind = MAGIC_DPAPI if not sealed.is_empty() else ""
	if kind.is_empty():
		sealed = file_seal(plain)
		kind = MAGIC_FILE if not sealed.is_empty() else ""
	if kind.is_empty():
		last_error = "cannot seal the record"
		return false
	var temporary := PATH + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		last_error = "cannot write %s" % temporary
		return false
	file.store_string(kind + sealed + "\n")
	file.close()
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(PATH)) != OK:
		DirAccess.remove_absolute(temporary)
		last_error = "cannot replace %s" % PATH
		return false
	_mutex.lock()
	protection = "dpapi" if kind == MAGIC_DPAPI else "file-key"
	_mutex.unlock()
	# The 1032 store kept the key in a file next to its own key; once the sealed record holds it,
	# the old copy goes (the cached city stays, it holds no key).
	if FileAccess.file_exists(SessionStore.SESSION_PATH):
		DirAccess.remove_absolute(SessionStore.SESSION_PATH)
	return true

# ------------------------------------------------------------------ DPAPI (Windows)

const DPAPI_SCRIPT := "$ErrorActionPreference='Stop';Add-Type -AssemblyName System.Security;$i=[Console]::In.ReadLine();" + \
	"$e=[Text.Encoding]::UTF8.GetBytes('%s');$s=[Security.Cryptography.DataProtectionScope]::CurrentUser;" + \
	"$o=[Security.Cryptography.ProtectedData]::%s([Convert]::FromBase64String($i),$e,$s);[Console]::Out.WriteLine([Convert]::ToBase64String($o))"

## Seals (protect) or opens (unprotect) base64 data with DPAPI for this Windows user. The data goes
## through the process's standard input, never its command line. Returns base64, or "" on failure.
static func dpapi(protect: bool, base64: String) -> String:
	if not windows() or base64.is_empty():
		return ""
	var script := DPAPI_SCRIPT % [ENTROPY, "Protect" if protect else "Unprotect"]
	var encoded := Marshalls.raw_to_base64(script.to_utf16_buffer())
	var shell := OS.get_environment("SystemRoot").path_join("System32/WindowsPowerShell/v1.0/powershell.exe")
	if not FileAccess.file_exists(shell):
		shell = "powershell.exe"
	var pipe := OS.execute_with_pipe(shell, ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded], true)
	if pipe.is_empty() or not pipe.get("stdio") is FileAccess:
		return ""
	var io: FileAccess = pipe.stdio
	io.store_string(base64 + "\n")
	io.flush()
	var answer := ""
	while not io.eof_reached():
		var line := io.get_line().strip_edges()
		if not line.is_empty():
			answer = line
	var pid := int(pipe.get("pid", -1))
	var deadline := Time.get_ticks_msec() + 20000
	while pid > 0 and OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(5)
	io.close()
	if pid > 0 and OS.get_process_exit_code(pid) != 0:
		return ""
	return answer if Marshalls.base64_to_raw(answer).size() > 0 else ""

# ------------------------------------------------------------------ elsewhere: a file key

static func file_key(create: bool) -> PackedByteArray:
	if FileAccess.file_exists(KEY_PATH):
		var stored := FileAccess.get_file_as_bytes(KEY_PATH)
		if stored.size() == 32:
			return stored
	if not create:
		return PackedByteArray()
	var secret := Crypto.new().generate_random_bytes(32)
	var file := FileAccess.open(KEY_PATH, FileAccess.WRITE)
	if file == null:
		return PackedByteArray()
	file.store_buffer(secret)
	file.close()
	return secret

static func file_seal(plain: String) -> String:
	var key := file_key(true)
	if key.size() != 32:
		return ""
	var aes := AESContext.new()
	var iv := Crypto.new().generate_random_bytes(16)
	var bytes := plain.to_utf8_buffer()
	var pad := 16 - bytes.size() % 16
	for i in pad:
		bytes.append(pad)
	aes.start(AESContext.MODE_CBC_ENCRYPT, key, iv)
	var sealed := aes.update(bytes)
	aes.finish()
	var mac := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key, iv + sealed)
	return Marshalls.raw_to_base64(iv + sealed + mac)

static func file_unseal(base64: String) -> String:
	var key := file_key(false)
	var raw := Marshalls.base64_to_raw(base64)
	if key.size() != 32 or raw.size() < 64 or (raw.size() - 48) % 16 != 0:
		return ""
	var iv := raw.slice(0, 16)
	var sealed := raw.slice(16, raw.size() - 32)
	var mac := raw.slice(raw.size() - 32)
	if not Crypto.new().constant_time_compare(mac, Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key, iv + sealed)):
		return ""
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, key, iv)
	var bytes := aes.update(sealed)
	aes.finish()
	var pad := bytes[bytes.size() - 1] if not bytes.is_empty() else 0
	if pad < 1 or pad > 16:
		return ""
	return bytes.slice(0, bytes.size() - pad).get_string_from_utf8()
