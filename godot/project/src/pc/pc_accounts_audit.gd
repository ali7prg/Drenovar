extends RefCounted
## The accounts route of the PC autopilot (--autoplay=accounts --autoplay-step=<step>): the account
## windows played with the mouse and keyboard in the game's own executable, one step per launch, each
## install in its own user folder (QA of the email accounts of build 1033 pc5; only created with
## those arguments). Codes come from /api/qa/mail: the test server's QA mailbox, or a real inbox read
## by the local forwarder (godot/tools/qa-hosted-forwarder.py, QA_MAILTM_INBOX) against a server that
## sends real email.
##   first         a clean install: the intro starts at once with «Skip intro» and «Played before? Sign
##                 in»; nothing is created; skip → the save window (closed there)
##   save          the next launch returns to the save window; «Save settlement» → the guest (one game
##                 ID); progress (the lumber camp visited, its task claimed); the email → the code
##                 window (the address, «Change address», the resend countdown) → the code → saved; the
##                 nickname; the game ID and its progress are written to --autoplay-ids
##   later         the next launch returns to the save window; «Later — play as a guest» → the guest plays
##                 (progress: the lumber camp visited, its task claimed) → later Menu → Account → «Save
##                 settlement» → the email → the code → the same game ID with its progress is saved
##   restart       the next launch opens the same game ID with the same progress by itself
##   fresh-login   a clean install: «Played before? Sign in» during the intro → the email → a new code →
##                 the same game ID and progress (no intro, no save window)
##   codes         a clean install: «Played before? Sign in» → a wrong code (attempts left), the resend
##                 after its countdown (the old code no longer works), the new code → «no settlement
##                 with this address» for an unused address (--autoplay-email3)
##   expired       the same: a code entered after 10 minutes → «this code no longer works»
##   occupied      a clean install: a second guest saves with the address of `save` → after the code:
##                 «Open that settlement», «Give another address», «Back to the guest game»; another
##                 address (--autoplay-email2) saves it; nothing was merged
##   switch        Menu → Account → Switch account → «Sign in with another email» (the first address)
##                 → the first settlement; then back to the second one from the saved list
##   logout        Menu → Account → Sign out → the start window; sign in again with a code → the same ID
##   upgrade       an install of 1032 (its device key in the old session store): the base opens without
##                 a window, the key moves to the sealed vault (DPAPI on Windows), the old copy is removed
## --autoplay-ids=<file>: game IDs and progress seen by earlier steps (JSON), compared and extended.

const Lang = preload("res://src/i18n/loc.gd")
const SessionStore = preload("res://src/session_store.gd")

var ap: Node        # pc_autoplay.gd
var ui: Node        # main.gd
var step := "first"
var email := ""
var email2 := ""
var email3 := ""
var ids_path := ""
var ids := {}

func _init(autoplay: Node) -> void:
	ap = autoplay
	ui = autoplay.ui
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay-step="):
			step = arg.trim_prefix("--autoplay-step=")
		elif arg.begins_with("--autoplay-email="):
			email = arg.trim_prefix("--autoplay-email=")
		elif arg.begins_with("--autoplay-email2="):
			email2 = arg.trim_prefix("--autoplay-email2=")
		elif arg.begins_with("--autoplay-email3="):
			email3 = arg.trim_prefix("--autoplay-email3=")
		elif arg.begins_with("--autoplay-ids="):
			ids_path = arg.trim_prefix("--autoplay-ids=")
	if not ids_path.is_empty() and FileAccess.file_exists(ids_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ids_path))
		if parsed is Dictionary:
			ids = parsed

func flow() -> Node:
	return ui.account_flow

func save_ids() -> void:
	if ids_path.is_empty():
		return
	var file := FileAccess.open(ids_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(ids, "  "))
		file.close()

func run() -> void:
	ap.report["accounts_step"] = step
	ap.report["language"] = Lang.language
	if not ap.check(flow() != null, "the PC account flow is on (%s)" % step):
		return
	match step:
		"first":
			await first()
		"save":
			await save()
		"later":
			await later()
		"restart":
			await restart()
		"fresh-login":
			await fresh_login()
		"codes":
			await codes()
		"expired":
			await expired()
		"occupied":
			await occupied()
		"switch":
			await switch()
		"logout":
			await logout()
		"upgrade":
			await upgrade()
		_:
			ap.check(false, "known step (%s)" % step)
	ap.report["vault"] = {"protection": flow().vault.protection, "stage": flow().vault.stage(), "profiles": flow().vault.profiles().size(),
		"active_player": str(flow().vault.profile(flow().vault.active()).get("playerId", "")), "error": flow().vault.last_error}
	save_ids()

func named(control_name: String) -> Control:
	return ap.named(control_name)

func wait_named(control_name: String, timeout: float) -> bool:
	return await ap.until(func(): return named(control_name) != null, timeout)

func text_of(control_name: String) -> String:
	var control := named(control_name)
	if control is Label:
		return (control as Label).text
	if control is Button:
		return (control as Button).text
	if control is LineEdit:
		return (control as LineEdit).text
	return ""

func opened() -> bool:
	return not str(ui.player_id).is_empty() and str(ui.player_id) != "first-launch" and not ui.restoring_session and not ui.modal.visible

## What the settlement has: its ID, names, buildings, the starter tasks claimed and its stock.
func fingerprint() -> Dictionary:
	var v6: Dictionary = ui.state.get("v6", {}) if ui.state.get("v6") is Dictionary else {}
	var buildings: Array = []
	for b in v6.get("buildings", []):
		if b is Dictionary:
			buildings.append("%s@%s:%d" % [str(b.get("type", "")), str(b.get("plot", "")), int(b.get("level", 0))])
	buildings.sort()
	var claimed: Array = []
	for s in v6.get("starter", []):
		if s is Dictionary and s.get("claimed", false):
			claimed.append(str(s.get("id", "")))
	var city: Dictionary = ui.state.get("city", {}) if ui.state.get("city") is Dictionary else {}
	var stock: Dictionary = {}
	for key in v6.get("stock", {}):
		stock[key] = int(v6.stock[key])
	return {"playerId": str(ui.state.get("playerId", "")), "nickname": str(ui.state.get("nickname", "")) if ui.state.get("nickname") != null else "",
		"settlement": str(city.get("name", "")), "buildings": buildings, "claimed": claimed, "stock": stock}

## The same settlement and progress: names, buildings and tasks equal; no resource below what it was
## (the settlement keeps producing while nobody looks).
func same_progress(now: Dictionary, saved: Dictionary) -> bool:
	if saved.is_empty():
		return false
	for key in ["playerId", "nickname", "settlement", "buildings", "claimed"]:
		if JSON.stringify(now.get(key)) != JSON.stringify(saved.get(key)):
			ap.note("progress differs in %s: %s vs %s" % [key, JSON.stringify(now.get(key)), JSON.stringify(saved.get(key))])
			return false
	for key in saved.get("stock", {}):
		if int(now.get("stock", {}).get(key, -1)) < int(saved.stock[key]):
			ap.note("stock %s lower: %s vs %s" % [key, str(now.get("stock", {}).get(key)), str(saved.stock[key])])
			return false
	return true

func mailbox_code(address: String, previous := "") -> String:
	# The game's own client (the same connection as every game request).
	# A throwaway device key: a clean install has none yet (the test server reads its mailbox only for one).
	var reader := "device." + Crypto.new().generate_random_bytes(32).hex_encode()
	for attempt in 20:
		var answer: Dictionary = await ui.send_request("qa/mail?email=" + address.uri_encode(), null, false, 20.0, "", "", Callable(), PackedStringArray(), reader)
		var code := str(answer.get("code", ""))
		if code.length() == 6 and code != previous:
			return code
		await ap.seconds(1.5)
	return ""

## The email window (already open): the address, «Send code», the code window. Returns the code read
## from the mailbox (or "" when something failed).
func send_and_read(address: String, what: String, previous := "") -> String:
	if not ap.check(await wait_named("EmailField", 30.0), "the email window (%s)" % what):
		return ""
	(named("EmailField") as LineEdit).text = address
	await ap.shot(what + "-email")
	var started := Time.get_ticks_msec()
	await ap.click_named("SendCode")
	var sent: bool = await wait_named("CodeField", 60.0)
	ap.report[what + "_send_ms"] = Time.get_ticks_msec() - started
	if not ap.check(sent, "the code was sent (%s, %d ms)" % [what, ap.report[what + "_send_ms"]]):
		ap.note("email window says: %s" % text_of("EmailStatus"))
		return ""
	var code := await mailbox_code(address, previous)
	ap.report[what + "_mail_ms"] = Time.get_ticks_msec() - started
	ap.check(code.length() == 6, "the email with the code arrived (%s, %d ms after «Send code»)" % [what, ap.report[what + "_mail_ms"]])
	return code

func type_code(code: String) -> void:
	var field := named("CodeField") as LineEdit
	if field == null:
		return
	field.text = code
	field.text_changed.emit(code)

func open_account() -> void:
	ui.modal_required = false
	ui.close_modal()
	await ap.click_control(ui.nav_buttons.menu)
	await ap.until(func(): return named("Tile_key") != null, 15.0)
	await ap.click_named("Tile_key")
	await ap.until(func(): return named("SwitchAccount") != null, 30.0)
	await ap.seconds(0.6)

## A clean install: the intro (or its loading) with «Skip intro» and «Played before? Sign in».
func intro_start() -> bool:
	ap.check(flow().first_launch, "a clean install starts as a first launch")
	ap.check(str(ui.session).is_empty() and flow().vault.profiles().is_empty(), "no game ID and no profile before anything is chosen")
	var both: bool = await ap.until(func(): return (named("SkipIntro") != null or named("Skip") != null) and named("AlreadyPlayed") != null, 60.0)
	ap.check(both, "«Skip intro» and «Played before? Sign in» are on screen from the start")
	return both

func first() -> void:
	if not await intro_start():
		return
	await ap.shot("first-launch-loading")
	watch_long_frames()
	# A computer with a graphics card loads the intro's forest in seconds; one without (a test machine
	# drawing on its processor) may need more than ten minutes: there «Skip intro» is pressed on the
	# loading screen itself, which is the same promise (skippable from the first moment).
	# --autoplay-skip-at=<seconds>: «Skip intro» that many seconds after it appeared, while the forest
	# may still be loading (the QA 1033 pc7 case); without it, up to 180 s for the intro.
	var skip_at := -1.0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay-skip-at="):
			skip_at = float(arg.trim_prefix("--autoplay-skip-at="))
	var intro: bool = await ap.until(func(): return ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro), 180.0 if skip_at < 0.0 else skip_at)
	if skip_at >= 0.0:
		intro = false
		ap.report["forest_loading_at_skip"] = ui.forest_game == null or not ui.forest_game.world_ready()
		# The frames a player waits for while the intro's forest loads (what a click has to wait for).
		var loading: Array = []
		var until_usec := Time.get_ticks_usec() + 1500000
		while Time.get_ticks_usec() < until_usec:
			var t := Time.get_ticks_usec()
			await RenderingServer.frame_post_draw
			loading.append((Time.get_ticks_usec() - t) / 1000.0)
		loading.sort()
		ap.report["loading_frames"] = {"count": loading.size(), "p50_ms": snappedf(loading[loading.size() / 2], 0.1),
			"max_ms": snappedf(loading[-1], 0.1)} if not loading.is_empty() else {}
	elif intro:
		ap.report["intro_started_s"] = snappedf(Time.get_ticks_msec() / 1000.0, 0.1)
	ap.report["intro_started"] = intro
	if intro:
		ap.check(true, "the intro starts at once, without any account window")
		await ap.seconds(6.0)
		ap.check(named("AlreadyPlayed") != null, "«Played before? Sign in» stays during the intro")
		await ap.shot("intro")
	else:
		ap.note("the intro's forest is still loading after 180 s: «Skip intro» on the loading screen")
	watching_frames = false
	var skip := "Skip" if named("Skip") != null else "SkipIntro"
	var started := Time.get_ticks_usec()
	var timing: Dictionary = await timed_skip(skip)
	var shown: bool = await ap.until(func(): return named("SaveSettlement") != null and named("SignInExisting") != null, 60.0)
	ap.report["skip_to_save_window_ms"] = snappedf((Time.get_ticks_usec() - started) / 1000.0, 0.1)
	if shown and timing.has("release_usec"):
		if timing.get("window_with_reaction", false):
			timing["window_drawn_ms"] = timing.reaction_drawn_ms
		else:
			await RenderingServer.frame_post_draw
			timing["window_drawn_ms"] = snappedf((Time.get_ticks_usec() - int(timing.release_usec)) / 1000.0, 0.1)
		# How the save window answers input: the frames right after it is on screen.
		var frames: Array = []
		for i in 6:
			var t := Time.get_ticks_usec()
			await RenderingServer.frame_post_draw
			frames.append(snappedf((Time.get_ticks_usec() - t) / 1000.0, 0.1))
		timing["window_frames_ms"] = frames
		timing.erase("release_usec")
	ap.report["skip_timing"] = timing
	ap.note("skip timing: %s" % JSON.stringify(timing))
	ap.check(shown, "after the intro: «Save settlement» and «Sign in to an existing account» (%.0f ms)" % ap.report.skip_to_save_window_ms)
	ap.check(named("PlayLater") != null, "a quiet «Later — play as a guest»")
	await ap.seconds(1.0)
	await ap.shot("save-window")
	ap.check(ui.modal_required, "the save window stays until a choice is made")
	await ap.tap_key(KEY_ESCAPE)
	ap.check(named("SaveSettlement") != null, "Esc does not close the save window")
	ap.check(str(ui.session).is_empty() and flow().vault.active().is_empty() and flow().vault.profiles().is_empty(), "nothing was created by the intro")
	ap.check(flow().vault.stage() == "choice", "the vault remembers the save window")
	ap.check(ui.get_viewport().gui_get_focus_owner() == named("SaveSettlement"), "«Save settlement» has the keyboard focus")
	if "--autoplay-check-email-form" in OS.get_cmdline_user_args():
		await check_first_login_form()

## Check a single click in a clean installation. Do not enter or submit an address.
func check_first_login_form() -> void:
	if not ap.check(ui.endpoint.begins_with("http://127.0.0.1:") and ui.OLD_SERVER.begins_with("http://127.0.0.1:"), "both QA endpoints are local"):
		return
	# The previous choice screen may have polled the loopback server for auth/info.
	var before: int = ui.api.requests_total
	if not ap.check(await ap.click_named("SignInExisting"), "existing account choice reached by mouse"):
		return
	if not ap.check(await wait_named("EmailField", 15.0), "one click opens email sign-in"):
		return
	await ap.frames(3)
	var field := named("EmailField") as LineEdit
	ap.check(field != null and field.text.is_empty() and field.has_focus(), "empty email field ready for keyboard input")
	ap.check(named("SendCode") is Button and named("EmailBack") is Button, "email controls visible")
	ap.check(named("EnterPair") is Button and named("LegacyRecovery") is Button, "transfer and opt-in recovery available")
	ap.check(named("SignInGoogle") == null and named("LegacyBrowser") == null, "no provider prompt during email sign-in")
	await ap.shot("email-form")
	ap.report["entry_requests"] = {"before_email": before, "game": ui.api.requests_total, "legacy": ui.old_api.requests_total}
	ap.check(ui.api.requests_total == before and ui.old_api.requests_total == 0, "opening the email form sends no request")
	ap.check(str(ui.session).is_empty() and flow().vault.profiles().is_empty(), "sign-in form creates no account")

var watching_frames := false

## Every frame over 250 ms while the first-launch screen waits (what a click could wait behind), with
## what the game was loading then (report: long_frames).
func watch_long_frames() -> void:
	watching_frames = true
	var rows: Array = []
	ap.report["long_frames"] = rows
	var last := Time.get_ticks_usec()
	while watching_frames:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var ms := (now - last) / 1000.0
		last = now
		if ms >= 250.0:
			rows.append({"t": snappedf(Time.get_ticks_msec() / 1000.0, 0.01), "ms": snappedf(ms, 0.1), "doing": ap.context(),
				"screen": "loading" if named("IntroLoadingLine") != null else ("intro" if ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro) else "other")})

## «Skip intro» pressed like a mouse (press, release) with the times a player feels: from the release
## to the game's handler, to the first frame drawn after it (the visible reaction), and the frames
## spent getting there (QA 1033 pc7: 88 s from the click to the save window on a computer without a
## graphics card).
func timed_skip(control_name: String) -> Dictionary:
	var control := named(control_name)
	if control == null:
		return {}
	var at: Vector2 = control.get_global_transform_with_canvas() * (control.size * 0.5)
	await ap.move_to(at)
	var marks := {}
	var on_pressed := func(): marks["handler_usec"] = Time.get_ticks_usec()
	if control is BaseButton:
		(control as BaseButton).pressed.connect(on_pressed)
	ap.button_event(MOUSE_BUTTON_LEFT, true)
	await ap.frames(1)
	var release := Time.get_ticks_usec()
	ap.button_event(MOUSE_BUTTON_LEFT, false)
	var frames := 0
	var longest := 0.0
	var last := Time.get_ticks_usec()
	var deadline := release + 600 * 1000000
	while not marks.has("handler_usec") and Time.get_ticks_usec() < deadline:
		await RenderingServer.frame_post_draw
		frames += 1
		longest = maxf(longest, (Time.get_ticks_usec() - last) / 1000.0)
		last = Time.get_ticks_usec()
	var timing := {"release_usec": release}
	if not marks.has("handler_usec"):
		timing["error"] = "the press never reached «%s»" % control_name
		return timing
	# The handler runs in the frame's input step; the frame drawn right after it shows the reaction.
	timing["handler_ms"] = snappedf((int(marks.handler_usec) - release) / 1000.0, 0.1)
	if frames == 0:
		# Handled at once (the event went straight in): the reaction is on the next drawn frame.
		var t := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		frames = 1
		longest = (Time.get_ticks_usec() - t) / 1000.0
		last = Time.get_ticks_usec()
	timing["reaction_drawn_ms"] = snappedf((last - release) / 1000.0, 0.1)
	timing["frames_to_reaction"] = frames
	timing["window_with_reaction"] = named("SaveSettlement") != null
	timing["longest_frame_ms"] = snappedf(longest, 0.1)
	return timing

func save() -> void:
	ap.check(await wait_named("SaveSettlement", 180.0), "the next launch returns to the save window")
	ap.check(ui.story_flow.intro == null or not is_instance_valid(ui.story_flow.intro), "no intro the second time")
	var button: Control = named("SaveSettlement")
	var at: Vector2 = button.get_global_transform_with_canvas() * (button.size * 0.5)
	await ap.move_to(at)
	var started := Time.get_ticks_usec()
	ap.button_event(MOUSE_BUTTON_LEFT, true)
	await ap.frames(1)
	ap.button_event(MOUSE_BUTTON_LEFT, false)
	await ap.frames(1)
	var reaction := (Time.get_ticks_usec() - started) / 1000.0
	ap.button_event(MOUSE_BUTTON_LEFT, true, true)   # the second click of a double click
	await ap.frames(1)
	ap.button_event(MOUSE_BUTTON_LEFT, false)
	ap.report["save_reaction_ms"] = snappedf(reaction, 0.1)
	ap.check(named("SaveSettlement") == null or (named("SaveSettlement") as BaseButton).disabled, "«Save settlement» answers at once (%.0f ms) and takes no second click" % reaction)
	var created: bool = await ap.until(func(): return named("EmailField") != null and not flow().vault.active().is_empty(), 120.0)
	ap.report["save_to_email_ms"] = snappedf((Time.get_ticks_usec() - started) / 1000.0, 0.1)
	ap.check(created, "the guest is created (one game ID) and the email window opens (%.0f ms)" % ap.report.save_to_email_ms)
	ap.check(flow().vault.profiles().size() == 1, "exactly one profile on this computer")
	var guest := str(ui.player_id)
	ap.check(not guest.is_empty() and guest != "first-launch", "a real game ID (%s)" % guest)
	ids["saved"] = guest
	# Progress before the address: the lumber camp visited and its task claimed (+45 wood).
	var visited: bool = await ui.command({"kind": "v6collect"}, func(): pass)
	var claimed: bool = await ui.command({"kind": "starter71", "objectiveId": "wood"}, func(): pass)
	ap.check(visited and claimed and fingerprint().claimed.has("wood"), "progress: the lumber camp visited, its task claimed")
	if named("EmailField") == null:
		await open_account()
		await ap.click_named("AccountSave")
	var code := await send_and_read(email, "save")
	ap.check(text_of("CodeRecipient") == email, "the code window shows the address it was sent to")
	ap.check(named("ChangeEmail") != null, "«Change address» is offered")
	var resend := named("ResendCode") as Button
	var countdown := RegEx.create_from_string("\\d+")
	ap.check(resend != null and resend.disabled and countdown.search(resend.text) != null, "the resend counts down (%s)" % (resend.text if resend != null else "-"))
	await ap.shot("code-window")
	if code.is_empty():
		return
	type_code(code)
	var saved: bool = await ap.until(func(): return named("SavedLine") != null, 90.0)
	ap.check(saved, "the code confirms the address: the settlement is saved")
	var entry: Dictionary = flow().vault.profile(str(ui.session))
	ap.check(not flow().email_of(entry).is_empty() and not flow().is_guest(str(ui.session)), "the profile is a saved account now (%s)" % flow().email_of(entry))
	ap.check(str(ui.player_id) == guest, "the same game ID after saving (%s)" % ui.player_id)
	await ap.shot("saved")
	ap.check(named("NicknameField") != null, "a nickname is offered after the confirmation")
	var nick := "QA %s%d" % ["RU" if Lang.language == "ru" else "EN", int(Time.get_unix_time_from_system()) % 100000]
	if named("NicknameField") != null:
		(named("NicknameField") as LineEdit).text = nick
		await ap.click_named("NicknameSave")
		var named_ok: bool = await ap.until(func(): return str(ui.state.get("nickname", "")) == nick and not ui.modal.visible, 60.0)
		ap.check(named_ok, "the nickname is saved (%s)" % nick)
	ap.check(flow().vault.stage() == "done", "no save window at the next launch")
	await ap.seconds(2.0)
	ids["saved_progress"] = fingerprint()
	ids["saved_nickname"] = nick
	ap.report["saved_progress"] = ids.saved_progress
	await ap.shot("saved-settlement")

func later() -> void:
	ap.check(await wait_named("PlayLater", 180.0), "the next launch returns to the save window with «Later»")
	await ap.click_named("PlayLater")
	var playing: bool = await ap.until(func(): return opened() and not flow().vault.active().is_empty(), 120.0)
	ap.check(playing, "«Later»: the guest is created and the settlement is open (%s)" % ui.player_id)
	var guest := str(ui.player_id)
	ids["saved"] = guest
	ap.check(flow().is_guest(str(ui.session)) and flow().vault.stage() == "done", "a guest, not saved yet; no save window next time")
	# The guest plays: the lumber camp visited and its task claimed (+45 wood).
	var visited: bool = await ui.command({"kind": "v6collect"})
	var claimed: bool = await ui.command({"kind": "starter71", "objectiveId": "wood"})
	await ap.until(func(): return fingerprint().claimed.has("wood"), 30.0)
	ap.check(visited and claimed and fingerprint().claimed.has("wood"), "the guest's progress: the lumber camp visited, its task claimed")
	await ap.seconds(2.0)
	var before := fingerprint()
	await ap.shot("guest-playing")
	await open_account()
	ap.check(named("AccountSave") != null, "Menu → Account offers «Save settlement» to the guest")
	await ap.shot("guest-account")
	await ap.click_named("AccountSave")
	var code := await send_and_read(email, "later")
	if code.is_empty():
		return
	type_code(code)
	ap.check(await ap.until(func(): return named("SavedLine") != null, 90.0), "the code saves the guest's settlement")
	ap.check(str(ui.player_id) == guest and not flow().is_guest(str(ui.session)), "the same game ID, now a saved account (%s)" % ui.player_id)
	var nick := "QA %s%d" % ["RU" if Lang.language == "ru" else "EN", int(Time.get_unix_time_from_system()) % 100000]
	if named("NicknameField") != null:
		(named("NicknameField") as LineEdit).text = nick
		await ap.click_named("NicknameSave")
		ap.check(await ap.until(func(): return str(ui.state.get("nickname", "")) == nick and not ui.modal.visible, 60.0), "the nickname is saved (%s)" % nick)
	await ap.seconds(2.0)
	var after := fingerprint()
	before.nickname = after.nickname
	ap.check(same_progress(after, before), "the guest's progress is kept after saving (buildings, tasks, resources)")
	ids["saved_progress"] = after
	ids["saved_nickname"] = nick
	ap.report["saved_progress"] = after
	await open_account()
	ap.check(text_of("AccountSaveLine").contains(email.get_slice("@", 1)) or text_of("AccountSaveLine").contains("@"), "Menu → Account shows the address (%s)" % text_of("AccountSaveLine"))
	await ap.shot("saved-account")
	ui.close_modal()

func restart() -> void:
	var ok: bool = await ap.until(opened, 180.0)
	ap.check(ok, "the restart opens the last profile by itself")
	ap.check(str(ui.player_id) == str(ids.get("saved", "")), "the same game ID as before the restart (%s)" % ui.player_id)
	ap.check(named("SaveSettlement") == null and named("SignInExisting") == null, "no account window on a normal launch")
	await ap.seconds(2.0)
	ap.report["progress"] = fingerprint()
	ap.check(same_progress(fingerprint(), ids.get("saved_progress", {})), "the same progress (buildings, tasks, names, resources)")
	ap.check(flow().vault.protection == ("dpapi" if OS.get_name() == "Windows" else "file-key"), "the vault is sealed (%s)" % flow().vault.protection)
	await ap.shot("restart")

func fresh_login() -> void:
	if not await intro_start():
		return
	# --autoplay-login-at=<seconds>: when «Played before? Sign in» is pressed (the loading screen, its
	# change to the intro, the intro); 3 s by default.
	var login_at := 3.0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay-login-at="):
			login_at = float(arg.trim_prefix("--autoplay-login-at="))
	var base := Time.get_ticks_msec()
	note_intro_start(base)
	await ap.seconds(login_at)
	ap.report["login_pressed_at_s"] = snappedf((Time.get_ticks_msec() - base) / 1000.0, 0.01)
	ap.report["login_pressed_on"] = "loading" if named("IntroLoadingLine") != null or ui.forest_game == null or not ui.forest_game.world_ready() \
		else ("intro" if ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro) else "other")
	await ap.click_named("AlreadyPlayed")
	var code := await send_and_read(email, "login")
	if code.is_empty():
		return
	type_code(code)
	var ok: bool = await ap.until(opened, 120.0)
	ap.check(ok, "signed in: a settlement is open (%s)" % ui.player_id)
	ap.check(str(ui.player_id) == str(ids.get("saved", "?")), "it is the saved settlement (%s)" % ids.get("saved", "?"))
	await ap.seconds(2.0)
	ap.report["progress"] = fingerprint()
	ap.check(same_progress(fingerprint(), ids.get("saved_progress", {})), "the same progress (buildings, tasks, names, resources)")
	ap.check(ui.story_flow.intro == null or not is_instance_valid(ui.story_flow.intro), "the intro was skipped")
	ap.check(flow().vault.profiles().size() == 1 and flow().vault.stage() == "done", "one profile on this computer; no save window next time")
	await ap.shot("signed-in")

## When the intro begins, in seconds from `base` (report: intro_began_at_s).
func note_intro_start(base: int) -> void:
	while is_instance_valid(ui) and not (ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro)):
		if flow().login_from_intro:
			return
		await ui.get_tree().process_frame
	ap.report["intro_began_at_s"] = snappedf((Time.get_ticks_msec() - base) / 1000.0, 0.01)

func codes() -> void:
	if not await intro_start():
		return
	await ap.click_named("AlreadyPlayed")
	var first_code := await send_and_read(email3, "codes")
	if first_code.is_empty():
		return
	var wrong := "000000" if first_code != "000000" else "111111"
	type_code(wrong)
	var refused: bool = await ap.until(func(): return text_of("EmailStatus") == Lang.t("Неверный код. Осталось попыток: %d.") % 4, 60.0)
	ap.check(refused, "a wrong code: «%s»" % text_of("EmailStatus"))
	await ap.shot("wrong-code")
	var resend := named("ResendCode") as Button
	ap.check(resend != null and resend.disabled, "the resend waits for its minute")
	var ready: bool = await ap.until(func(): return named("ResendCode") != null and not (named("ResendCode") as Button).disabled, 75.0)
	ap.check(ready, "the resend is offered after the countdown")
	await ap.click_named("ResendCode")
	var resent: bool = await ap.until(func(): return text_of("EmailStatus") == Lang.t("Новый код отправлен. Прежний код больше не действует."), 60.0)
	ap.check(resent, "a new code is sent («%s»)" % text_of("EmailStatus"))
	var second_code := await mailbox_code(email3, first_code)
	ap.check(second_code.length() == 6 and second_code != first_code, "the new email has a new code")
	type_code(first_code)
	var old_refused: bool = await ap.until(func(): return text_of("EmailStatus").begins_with(Lang.t("Неверный код. Осталось попыток: %d.").get_slice("%", 0)), 60.0)
	ap.check(old_refused, "the previous code no longer works («%s»)" % text_of("EmailStatus"))
	type_code(second_code)
	var nothing: bool = await ap.until(func(): return named("EmailField") != null and text_of("EmailStatus").contains(email3), 60.0)
	ap.check(nothing, "the new code works: «%s»" % text_of("EmailStatus"))
	ap.check(flow().vault.profiles().is_empty() and str(ui.session).is_empty(), "signing in never creates a settlement")
	ids["codes_checked"] = true
	await ap.shot("no-settlement")

func expired() -> void:
	if not await intro_start():
		return
	await ap.click_named("AlreadyPlayed")
	var code := await send_and_read(email3, "expired")
	if code.is_empty():
		return
	ap.note("waiting 10 minutes and 20 seconds for the code to expire")
	await ap.seconds(620.0)
	type_code(code)
	var gone: bool = await ap.until(func(): return text_of("EmailStatus") == Lang.t("Этот код больше не действует: истёк срок или уже отправлен новый. Запросите код ещё раз."), 60.0)
	ap.check(gone, "an expired code: «%s»" % text_of("EmailStatus"))
	await ap.shot("expired-code")

func occupied() -> void:
	if not await intro_start():
		return
	var skip := "Skip" if named("Skip") != null else "SkipIntro"
	await ap.until(func(): return ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro), 120.0)
	skip = "Skip" if named("Skip") != null else "SkipIntro"
	await ap.click_named(skip)
	ap.check(await wait_named("SaveSettlement", 60.0), "the save window")
	await ap.click_named("SaveSettlement")
	ap.check(await ap.until(func(): return named("EmailField") != null and not flow().vault.active().is_empty(), 120.0), "a second guest is created")
	var guest := str(ui.player_id)
	ap.check(guest != str(ids.get("saved", "")) and not guest.is_empty(), "its own game ID (%s)" % guest)
	var code := await send_and_read(email, "occupied")
	if code.is_empty():
		return
	type_code(code)
	var conflict: bool = await ap.until(func(): return named("ConflictOpen") != null, 90.0)
	ap.check(conflict, "the address of another settlement: a window after the code")
	ap.check(named("ConflictOtherEmail") != null and named("ConflictStay") != null, "«Open that settlement», «Give another address», «Back to the guest game»")
	await ap.shot("address-in-use")
	ap.check(str(ui.player_id) == guest and flow().is_guest(str(ui.session)), "nothing was overwritten or merged: still the guest (%s)" % ui.player_id)
	await ap.click_named("ConflictOtherEmail")
	var code2 := await send_and_read(email2, "other-address")
	if code2.is_empty():
		return
	type_code(code2)
	var saved: bool = await ap.until(func(): return named("SavedLine") != null, 90.0)
	ap.check(saved, "another address saves the second settlement")
	ap.check(str(ui.player_id) == guest, "the same game ID (%s)" % ui.player_id)
	await ap.click_named("NicknameLater")
	ids["second"] = guest
	await ap.until(func(): return not ui.modal.visible, 20.0)
	await ap.shot("second-saved")

func switch() -> void:
	ap.check(await ap.until(opened, 180.0), "the second settlement opens")
	var second := str(ui.player_id)
	ap.check(second == str(ids.get("second", "")), "it is the second settlement (%s)" % second)
	await open_account()
	await ap.shot("account")
	ap.check(named("SignOut") != null, "«Sign out» in Menu → Account")
	await ap.click_named("SwitchAccount")
	ap.check(await wait_named("SignInAnother", 15.0), "«Sign in with another email» in Switch account")
	await ap.shot("switch-list")
	await ap.click_named("SignInAnother")
	var code := await send_and_read(email, "switch")
	if code.is_empty():
		return
	type_code(code)
	var first_open: bool = await ap.until(func(): return opened() and str(ui.player_id) == str(ids.get("saved", "")), 120.0)
	ap.check(first_open, "switched: the first settlement is open (%s)" % ui.player_id)
	await ap.seconds(2.0)
	ap.check(same_progress(fingerprint(), ids.get("saved_progress", {})), "with its progress")
	await open_account()
	await ap.click_named("SwitchAccount")
	await ap.until(func(): return named("OpenProfile") != null, 15.0)
	await ap.click_named("OpenProfile")
	var back: bool = await ap.until(func(): return opened() and str(ui.player_id) == second, 120.0)
	ap.check(back, "back in the second settlement from the saved list (%s)" % ui.player_id)
	await ap.shot("switched-back")

func logout() -> void:
	ap.check(await ap.until(opened, 180.0), "a settlement opens")
	var current := str(ui.player_id)
	await open_account()
	await ap.click_named("SignOut")
	ap.check(await wait_named("SignOutConfirm", 15.0), "«Sign out?» asks first")
	await ap.shot("sign-out")
	await ap.click_named("SignOutConfirm")
	var start: bool = await ap.until(func(): return named("SignInExisting") != null and named("StartNew") != null, 60.0)
	ap.check(start, "after signing out: «Sign in to an existing account» and «Start a new settlement»")
	ap.check(flow().vault.active().is_empty() and str(ui.session).is_empty(), "no profile is active on this computer")
	ap.check(not flow().vault.profiles().any(func(e): return str(e.get("playerId", "")) == current), "its key left this computer")
	await ap.shot("signed-out")
	await ap.click_named("SignInExisting")
	var code := await send_and_read(email2, "logout")
	if code.is_empty():
		return
	type_code(code)
	var back: bool = await ap.until(func(): return opened() and str(ui.player_id) == current, 120.0)
	ap.check(back, "the code opens the same settlement again (%s)" % ui.player_id)
	await ap.shot("signed-in-again")

func upgrade() -> void:
	var ok: bool = await ap.until(opened, 180.0)
	ap.check(ok, "the 1032 key opens its base after the update (%s)" % ui.player_id)
	ap.check(not flow().first_launch and named("SaveSettlement") == null, "no intro and no account window for an updated install")
	ap.check(flow().vault.migrated_from_1032, "the key came from the 1032 session store")
	await ap.until(func(): return not FileAccess.file_exists(SessionStore.SESSION_PATH), 20.0)
	ap.check(not FileAccess.file_exists(SessionStore.SESSION_PATH), "the old plain copy of the key is removed")
	ap.check(flow().vault.protection == ("dpapi" if OS.get_name() == "Windows" else "file-key"), "the key is sealed (%s)" % flow().vault.protection)
	ids["owner"] = str(ui.player_id)
	await ap.shot("upgrade-base")
	await open_account()
	await ap.shot("upgrade-account")
	ap.check(named("AccountSave") != null and named("SignOut") != null, "the account offers saving with an email address and signing out")
