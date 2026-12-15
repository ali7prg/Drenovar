extends RefCounted
## Network + state ingest for «Лес потерянных» (forest_rescue/CONTRACT.md §1–§5).
## * State arrives through main.accept() (polling and command responses) → ingest().
## * Commands go through main.request() with an explicit Idempotency-Key. An uncertain
##   outcome (transport failure, timeout, 5xx, CAS_CONFLICT_RETRY) is retried with the SAME
##   key and the SAME body, so the server can only apply it once.
## * Events of a command response are deduplicated by revision + type (+ identity fields).
## * The client never sends success flags, rewards, positions, time or revision.
const Lang = preload("res://src/i18n/loc.gd")

signal state_changed(adv: Dictionary, previous: Dictionary)
signal events_arrived(events: Array)
signal network_status(status: String, detail: String)
signal profile_reset

const CAMPAIGN_ID := "forest_rescue_v1"
const SCHEMA_VERSION := 1
# 1022: one network stack with the city (main.gd COMMAND_RETRY_DELAYS / transient_failure):
# silent repeats after 0.4, 1.2 and 2.8 s with the same Idempotency-Key and body.
# 1024: the same schedule as the city's (then 4, 6, 8 s), jittered, within RETRY_WINDOW_MS; the key of an
# uncertain command is kept on the device (main.gd remember_retry_key), so the same command given again
# after a restart of the app is the same command to the server.
const RETRY_DELAYS := [0.4, 1.2, 2.8, 4.0, 6.0, 8.0]
const RETRY_WINDOW_MS := 30000
const RETRY_JITTER := 0.2
const UNCERTAIN_HTTP := [408, 425, 429, 500, 502, 503, 504, 520, 521, 522, 523, 524, 525, 526, 527, 530]
const TRANSPORT_ERRORS := ["Сервер недоступен", "Сервер не ответил вовремя. Проверь соединение и повтори.",
	"Не удалось установить защищённое соединение с сервером."]
const LOCAL_BUSY := "Подожди завершения предыдущего запроса."
const ERROR_STRINGS := {
	"FOREST_LOCKED_HALL_LEVEL":"error.forestLocked", "HALL_LEVEL_TOO_LOW":"error.forestLocked",
	"CAMPAIGN_PAUSED":"pause.note", "TASK_OUT_OF_ORDER":"error.invalidAction", "ACT_LOCKED":"act.locked",
	"NOT_ARRIVED":"error.invalidAction", "TARGET_UNKNOWN":"error.invalidAction",
	"SQUAD_EMPTY":"error.insufficientSquad", "SQUAD_BUSY":"error.insufficientSquad",
	"MECHANISM_NOT_READY":"error.invalidAction", "PLATES_NOT_OCCUPIED":"mechanism.paired",
	"NO_BATTLE_PROOF":"error.unverifiedBattle", "ARTIFACT_MISSING":"artifact.missing",
	"ESCORT_NOT_ARRIVED":"error.invalidAction", "BOSS_LOCKED":"boss.locked",
	"IDEMPOTENCY_BODY_MISMATCH":"error.replayConflict", "BAD_FIELDS":"error.invalidAction",
	"STATE_CORRUPT":"error.version", "SCHEMA_UNSUPPORTED":"error.version",
	"CAS_CONFLICT_RETRY":"network.pending"
}

var host: Node
var content
var adv: Dictionary = {}
var known := false
var supported := true
var received_ticks := 0
var received_server_ms := 0.0
var clock_ms := 0.0
var clock_ticks := -1
var seen: Dictionary = {}
var seen_queue: Array[String] = []
var primed := false
var in_flight := false
var pending: Dictionary = {}
var profile_serial := 0
var last_result: Dictionary = {}
## The forest QA scripts and desktop autoplay inspect the full transport sequence.
## Ordinary exported sessions only retain the pending order for safe retries.
var trace_attempts := false
var sent_log: Array[Dictionary] = []

func _init(main_node: Node, authored) -> void:
	host = main_node
	content = authored
	trace_attempts = OS.has_feature("editor") or host.get("loopback") == true or host.get("probing") == true

## Called for every accepted public state (polling and command responses).
func ingest(state: Dictionary) -> void:
	var previous := adv
	var value: Variant = state.get("adventure")
	if value is Dictionary and String(value.get("campaignId", "")) == CAMPAIGN_ID:
		known = true
		supported = int(value.get("schemaVersion", 0)) == SCHEMA_VERSION
		adv = value if supported else {"error":{"error":"SCHEMA_UNSUPPORTED"}}
	else:
		known = false
		supported = true
		adv = {}
	if previous.is_empty():
		clock_ticks = -1
	received_ticks = Time.get_ticks_msec()
	received_server_ms = float(adv.get("serverTime", state.get("serverTime", 0)))
	# Lazily settled server events (arrivals, fog reveals, escort home) come through
	# recentEvents. On the first state after (re)load they are only marked as seen: poses
	# are restored from state, nothing is replayed.
	var recent: Array = adv.get("recentEvents", [])
	var fresh := []
	if previous.is_empty() or not primed:
		primed = not adv.is_empty()
		for event in recent:
			if event is Dictionary:
				remember(event_key(event, ""))
	else:
		fresh = dedupe(recent)
	state_changed.emit(adv, previous)
	if not fresh.is_empty():
		events_arrived.emit(fresh)

func available() -> bool:
	# A corrupt/future-schema save is projected with an «error» object: show it, send nothing.
	return known and supported and not adv.has("error")

func load_error() -> String:
	var problem: Variant = adv.get("error") if known else null
	if problem is Dictionary:
		return String(problem.get("message", content.text("error.version")))
	return content.text("error.version") if known and not supported else ""

func unlocked() -> bool:
	return available() and bool(adv.get("access", {}).get("unlocked", false))

func hall_level() -> int:
	return int(adv.get("access", {}).get("hallLevel", 0))

func required_hall() -> int:
	return int(adv.get("access", {}).get("requiredHall", 3))

## QA movie rendering only (fixed-fps --write-movie): drive presentation time per frame.
var manual_clock_ms := -1.0

## CONTRACT §5: t = serverTime + (localNow - receivedAt). Monotonic, never jumps backwards.
func server_now() -> float:
	if manual_clock_ms >= 0.0:
		return manual_clock_ms
	var ticks := Time.get_ticks_msec()
	var target := received_server_ms + float(ticks - received_ticks)
	var elapsed := float(ticks - clock_ticks)
	# A delayed poll or multiple samples in one frame must not rewind a walk.
	# Slew as a fraction of elapsed time, independent of actor count and FPS.
	if clock_ticks < 0 or target > clock_ms + elapsed + 1500.0:
		clock_ms = target
	else:
		clock_ms = clampf(target, clock_ms + 0.90 * elapsed, clock_ms + 1.10 * elapsed)
	clock_ticks = ticks
	return clock_ms

func campaign() -> Dictionary:
	return adv.get("campaign", {})

func phase() -> String:
	return String(campaign().get("phase", "prologue"))

func revision() -> int:
	return int(campaign().get("revision", 0))

func poi(id: String) -> Dictionary:
	for entry in adv.get("pois", []):
		if String(entry.get("id", "")) == id:
			return entry
	return {}

func site_state(id: String) -> Dictionary:
	for entry in campaign().get("sites", []):
		if String(entry.get("id", "")) == id:
			return entry
	return {}

func squad() -> Dictionary:
	return adv.get("squad", {})

func battle() -> Dictionary:
	var value: Variant = adv.get("battle")
	return value if value is Dictionary else {}

func escort() -> Dictionary:
	var value: Variant = adv.get("escort")
	return value if value is Dictionary else {}

static func uuid4() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	bytes[6] = (bytes[6] & 0x0f) | 0x40
	bytes[8] = (bytes[8] & 0x3f) | 0x80
	var hex := bytes.hex_encode()
	return "%s-%s-%s-%s-%s" % [hex.substr(0, 8), hex.substr(8, 4), hex.substr(12, 4), hex.substr(16, 4), hex.substr(20, 12)]

## Sends one adventure command. kind is "adventure" or "adventure_intro".
func send(action: String, fields: Dictionary = {}, kind := "adventure") -> Dictionary:
	if not available():
		return _fail("UNAVAILABLE", content.text("hud.unavailable"))
	if not unlocked():
		return _fail("FOREST_LOCKED_HALL_LEVEL", content.text("error.forestLocked"))
	if in_flight:
		return _fail("LOCAL_BUSY", content.text("network.pending"))
	var signature := "adventure|" + JSON.stringify([kind, action, fields])
	var key := ""
	if host.has_method("recall_retry_key"):
		key = host.recall_retry_key(signature)
	if key.is_empty():
		key = uuid4()
	# CONTRACT v1.1: optional body requestId equal to the Idempotency-Key header; both are
	# reused unchanged when an uncertain request is retried.
	var body := {"kind":kind, "campaignId":CAMPAIGN_ID, "action":action, "requestId":key}
	for name in fields:
		body[name] = fields[name]
	pending = {"body":body, "key":key, "attempts":0, "signature":signature}
	if host.has_method("remember_retry_key"):
		host.remember_retry_key(signature, key)
	return await _deliver()

func _settled() -> void:
	if host.has_method("forget_retry_key") and pending.has("signature"):
		host.forget_retry_key(String(pending.signature))

## Re-sends the last uncertain request with the same key and body.
func retry_pending() -> Dictionary:
	if pending.is_empty() or in_flight:
		return _fail("NOTHING_TO_RETRY", "")
	pending.attempts = 0
	pending.erase("first_sent")
	return await _deliver()

func has_pending_retry() -> bool:
	return not pending.is_empty() and not in_flight

## The previous command may still be awaiting a response or a retry timer.
## Replace the dictionary to invalidate only that coroutine, not the next player's order.
func reset_profile() -> void:
	profile_serial += 1
	clock_ticks = -1
	pending = {}
	in_flight = false
	adv = {}
	primed = false
	last_result = {}
	seen.clear()
	seen_queue.clear()
	profile_reset.emit()

func _deliver() -> Dictionary:
	var delivery := pending
	in_flight = true
	network_status.emit("pending", content.text("network.pending"))
	if not pending.has("first_sent"):
		pending.first_sent = Time.get_ticks_msec()
	while true:
		if not is_same(pending, delivery):
			return {"ok": false, "cancelled": true, "error": "STALE_PROFILE"}
		# 1022: requests no longer wait for one another (main.send_request never refuses).
		pending.attempts = int(pending.attempts) + 1
		if trace_attempts:
			sent_log.append({"key":pending.key, "body":pending.body.duplicate(true), "attempt":pending.attempts})
		var response: Dictionary = await host.request("command", pending.body, pending.key)
		if not is_same(pending, delivery):
			return {"ok": false, "cancelled": true, "error": "STALE_PROFILE"}
		var verdict := classify(response)
		if verdict == "ok":
			var body: Dictionary = pending.body
			_settled()
			pending = {}
			in_flight = false
			host.accept(response)
			var fresh := dedupe(response.get("events", []), String(body.get("action", "")))
			network_status.emit("idle", "")
			last_result = {"ok":true, "events":response.get("events", []), "fresh":fresh, "action":body.action}
			if not fresh.is_empty():
				events_arrived.emit(fresh)
			return last_result
		if verdict == "busy":
			pending.attempts = int(pending.attempts) - 1
			if trace_attempts:
				sent_log.pop_back()
			if Time.get_ticks_msec() - int(pending.first_sent) >= RETRY_WINDOW_MS:
				in_flight = false
				last_result = {"ok":false, "error":"LOCAL_BUSY", "retry":true, "message":content.text("network.pending")}
				return last_result
			await host.get_tree().create_timer(0.25).timeout
			continue
		if verdict == "uncertain":
			var pause := 0.0
			if int(pending.attempts) <= RETRY_DELAYS.size():
				pause = float(RETRY_DELAYS[int(pending.attempts) - 1]) * (1.0 + randf_range(-RETRY_JITTER, RETRY_JITTER))
				pause = maxf(pause, float(response.get("retryAfter", 0.0)))
			if int(pending.attempts) > RETRY_DELAYS.size() or Time.get_ticks_msec() - int(pending.first_sent) + int(pause * 1000.0) > RETRY_WINDOW_MS:
				in_flight = false
				# A busy Worker or a conflicting write is a reply, not a lost connection.
				var status := int(response.get("httpStatus", 0))
				var detail: String = content.text("network.offline")
				if status > 0:
					detail = Lang.t("Сервер временно перегружен. Повторите попытку.") if status >= 400 else Lang.t("Ответ сервера не удалось прочитать.")
				elif response.get("linkActive", false):
					detail = Lang.t("Сервер не ответил вовремя. Проверь соединение и повтори.")
				var reachable := status > 0 or bool(response.get("linkActive", false))
				network_status.emit("error" if reachable else "offline", detail)
				last_result = {"ok":false, "error":"SERVER_BUSY" if reachable else "OFFLINE", "httpStatus":status, "retry":true, "message":detail}
				return last_result
			network_status.emit("retrying", content.text("network.pending"))
			await host.get_tree().create_timer(pause).timeout
			continue
		_settled()
		pending = {}
		in_flight = false
		var code := String(response.get("error", "ERROR"))
		var message := error_message(response)
		network_status.emit("error", message)
		last_result = {"ok":false, "error":code, "message":message, "httpStatus":int(response.get("httpStatus", 0))}
		return last_result
	return {}

func classify(response: Dictionary) -> String:
	if response.has("city") and response.has("world"):
		return "ok"
	if response.get("transportFailure", false):
		return "uncertain"  # independent of the language of the diagnostic
	var status := int(response.get("httpStatus", 0))
	var code := String(response.get("error", ""))
	if status > 0:
		if status in UNCERTAIN_HTTP or (status == 409 and (code == "CAS_CONFLICT_RETRY" or response.get("retryable", false) == true)) \
				or response.get("unreadable", false):
			return "uncertain"
		return "definitive"
	if code == Lang.t(LOCAL_BUSY):
		return "busy"
	if code in TRANSPORT_ERRORS.map(func(e: String) -> String: return Lang.t(e)) or code.begins_with(Lang.t("Сервер вернул неожиданный ответ")):
		return "uncertain"
	return "definitive"

func error_message(response: Dictionary) -> String:
	var code := String(response.get("error", ""))
	# CONTRACT §1: errors carry a Russian «message» written for this exact case; the
	# authored ui.ru.json strings are the fallback when the server sends none.
	var server_text := String(response.get("message", ""))
	if not server_text.is_empty() and server_text != code:
		return server_text
	if ERROR_STRINGS.has(code):
		return content.text(ERROR_STRINGS[code])
	if code.length() > 0 and not code.to_upper() == code:
		return code
	return content.text("error.invalidAction")

func _fail(code: String, message: String) -> Dictionary:
	return {"ok":false, "error":code, "message":message}

func remember(key: String) -> void:
	if seen.has(key):
		return
	seen[key] = true
	seen_queue.append(key)

func event_key(event: Dictionary, action: String) -> String:
	var kind := String(event.get("type", ""))
	if event.has("seq"):
		return "seq:%s|%s" % [str(event.seq), kind]
	var rev: Variant = event.get("revision")
	if rev == null:
		if kind == "fog_revealed":
			rev = "fog" + str(int(adv.get("fog", {}).get("revision", 0)))
		elif kind == "intro_present":
			rev = "intro:" + str(pending.get("key", action)) + ":" + String(adv.get("intro", {}).get("status", ""))
		else:
			rev = revision()
	var identity: PackedStringArray = []
	for field in ["siteId", "taskId", "phase", "reportId"]:
		if event.has(field):
			identity.append(str(event[field]))
	return "%s|%s|%s" % [str(rev), kind, ",".join(identity)]

## Drops events already presented (same revision+type+identity), bounded memory.
func dedupe(events: Array, action := "") -> Array:
	var fresh := []
	for event in events:
		if not event is Dictionary:
			continue
		var key := event_key(event, action)
		if seen.has(key):
			continue
		remember(key)
		fresh.append(event)
	while seen_queue.size() > 256:
		seen.erase(seen_queue.pop_front())
	return fresh

## Latest pending settle time (ms) of all timed objects; INF if none (QA clock stepping).
func last_settle_ms() -> float:
	var latest := -INF
	for movable in [squad().get("move"), adv.get("horse", {}).get("move"), escort().get("move")]:
		if movable is Dictionary and movable.has("arriveAt"):
			latest = maxf(latest, float(movable.arriveAt))
	var fight := battle()
	if not fight.is_empty() and String(fight.get("outcome", "pending")) == "pending" and fight.has("endsAt"):
		latest = maxf(latest, float(fight.endsAt))
	for entry in adv.get("pois", []):
		var plates: Variant = entry.get("mechanism", {}).get("plates")
		if plates is Dictionary and plates.get("readyAt") != null and String(plates.get("state", "")) != "held":
			latest = maxf(latest, float(plates.readyAt))
	return latest if latest > -INF else INF

## Earliest server time (ms) at which a timed object settles (arriveAt/endsAt); INF if none.
func next_settle_ms() -> float:
	var best := INF
	for movable in [squad().get("move"), adv.get("horse", {}).get("move"), escort().get("move")]:
		if movable is Dictionary and movable.has("arriveAt"):
			best = minf(best, float(movable.arriveAt))
	var fight := battle()
	if not fight.is_empty() and String(fight.get("outcome", "pending")) == "pending" and fight.has("endsAt"):
		best = minf(best, float(fight.endsAt))
	for entry in adv.get("pois", []):
		var plates: Variant = entry.get("mechanism", {}).get("plates")
		if plates is Dictionary and plates.get("readyAt") != null and String(plates.get("state", "")) != "held":
			best = minf(best, float(plates.readyAt))
	return best
