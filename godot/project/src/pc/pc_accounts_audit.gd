extends RefCounted
## The accounts route of the PC autopilot (--autoplay=accounts --autoplay-step=<step>): the windows of
## accounts-v1 played with the mouse in the game's own executable, one step per launch on the same user
## folder (QA of build 1033; only created with those arguments).
##   first    a clean install: the intro starts with «Skip intro»; skip → the choice window (both buttons);
##            the game closes on the choice window
##   again    the next launch returns to the choice window; «Continue on this account» clicked twice →
##            one guest, the link offer, «Play without linking»
##   restart  the next launch opens that guest by itself
##   google   Menu → Account → «Link Google»; the browser part is played here (the test server's QA
##            consent) up to the game's own 127.0.0.1 page
##   switch   «Switch account» → «Sign in to another account» → a code by email (the test server's QA
##            mailbox, --autoplay-email=) → the other profile; then back to the guest from the list
##   link-email    Menu → Account → «Link email» → the code from the email (a real inbox through the
##                 forwarder when the server sends real email) → email is a sign-in method of this game ID
##   signin-email  a fresh install on the choice window: «Sign in to an existing account» → «Sign in with a
##                 code from email» → the code → the profile the email is linked to (ids.guest) opens
##   google-start  a fresh install on the choice window: «Sign in to an existing account» → «Sign in with
##                 Google»: the server's start link leads to Google's own sign-in page; «Cancel» goes back
##                 (choosing a Google account is a person's step)
##   google-phone  a fresh install: «Sign in with Google», with the server link's nonce taken from
##                 --autoplay-google-nonce=<file>, so a person can choose the Google account on another
##                 device (a phone) through a link made beforehand; the game asks the server as always and
##                 shows the answer. Waits --autoplay-google-minutes=<n> (default 110), restarting the
##                 game's own 10-minute wait as needed.
##   upgrade  an install of 1032 (its device key in the old session store): the base opens without a
##            choice, the key moves to the sealed vault (DPAPI on Windows) and the old copy is removed
## --autoplay-ids=<file>: game IDs seen by earlier steps (JSON), compared and extended.

const Lang = preload("res://src/i18n/loc.gd")
const SessionStore = preload("res://src/session_store.gd")

var ap: Node        # pc_autoplay.gd
var ui: Node        # main.gd
var step := "first"
var email := ""
var ids_path := ""
var ids := {}
var google_nonce_file := ""
var google_minutes := 110.0

func _init(autoplay: Node) -> void:
	ap = autoplay
	ui = autoplay.ui
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--autoplay-step="):
			step = arg.trim_prefix("--autoplay-step=")
		elif arg.begins_with("--autoplay-email="):
			email = arg.trim_prefix("--autoplay-email=")
		elif arg.begins_with("--autoplay-google-nonce="):
			google_nonce_file = arg.trim_prefix("--autoplay-google-nonce=")
		elif arg.begins_with("--autoplay-google-minutes="):
			google_minutes = float(arg.trim_prefix("--autoplay-google-minutes="))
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
	if not ap.check(flow() != null, "the PC account flow is on (%s)" % step):
		return
	match step:
		"first":
			await first()
		"again":
			await again()
		"restart":
			await restart()
		"google":
			await google()
		"switch":
			await switch()
		"upgrade":
			await upgrade()
		"link-email":
			await link_email()
		"signin-email":
			await signin_email()
		"google-start":
			await google_start()
		"google-phone":
			await google_phone()
	ap.report["vault"] = {"protection": flow().vault.protection, "stage": flow().vault.stage(), "profiles": flow().vault.profiles().size(),
		"active_player": str(flow().vault.profile(flow().vault.active()).get("playerId", "")), "error": flow().vault.last_error}
	save_ids()

func named(control_name: String) -> Control:
	return ap.named(control_name)

func wait_named(control_name: String, timeout: float) -> bool:
	return await ap.until(func(): return named(control_name) != null, timeout)

## A mouse click on a named button; returns milliseconds from the click to its first visible answer
## (`answered`), or -1.
func click_timed(control_name: String, answered: Callable, timeout := 10.0) -> float:
	if not await wait_named(control_name, timeout):
		ap.check(false, "«%s» is on screen" % control_name)
		return -1.0
	var started := Time.get_ticks_usec()
	await ap.click_control(named(control_name))
	if not await ap.until(answered, timeout):
		return -1.0
	return (Time.get_ticks_usec() - started) / 1000.0

func first() -> void:
	ap.check(flow().first_launch, "a clean install starts as a first launch")
	ap.check(str(ui.session).is_empty(), "no device key is in use before the choice")
	ap.check(await ap.until(func(): return named("SkipIntro") != null or named("Skip") != null, 60.0), "«Skip intro» is on screen from the start")
	await ap.shot("first-launch-loading")
	# A computer with a graphics card loads the intro's forest in seconds; one without (a test machine
	# drawing on its processor) may need more than ten minutes: there «Skip intro» is pressed on the
	# loading screen itself, which is the same promise (skippable from the first moment).
	var intro: bool = await ap.until(func(): return ui.story_flow.intro != null and is_instance_valid(ui.story_flow.intro), 180.0)
	ap.report["intro_started"] = intro
	if intro:
		ap.check(true, "the intro starts after the loading")
		await ap.seconds(6.0)
		await ap.shot("intro")
	else:
		ap.note("the intro's forest is still loading after 180 s: «Skip intro» on the loading screen")
	var skip := "Skip" if named("Skip") != null else "SkipIntro"
	var ms := await click_timed(skip, func(): return named("ContinueHere") != null and named("SignInExisting") != null, 60.0)
	ap.report["skip_to_choice_ms"] = ms
	ap.check(ms >= 0.0, "«Skip intro» opens the choice window (%.0f ms)" % ms)
	await ap.seconds(1.0)
	await ap.shot("choice")
	ap.check(ui.modal_required, "the choice window stays until a choice is made")
	await ap.tap_key(KEY_ESCAPE)
	ap.check(named("ContinueHere") != null, "Esc does not close the choice window")
	ap.check(str(ui.session).is_empty() and flow().vault.active().is_empty(), "still no device key after the intro")
	ap.check(flow().vault.stage() == "choice", "the vault remembers the choice stage")
	# The keyboard: the first button has the focus.
	ap.check(ui.get_viewport().gui_get_focus_owner() == named("ContinueHere"), "«Continue on this account» has the keyboard focus")

func again() -> void:
	ap.check(await wait_named("ContinueHere", 120.0), "the next launch returns to the choice window")
	ap.check(ui.story_flow.intro == null or not is_instance_valid(ui.story_flow.intro), "no intro the second time")
	await ap.shot("choice-again")
	var button: Control = named("ContinueHere")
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
	ap.report["continue_reaction_ms"] = snappedf(reaction, 0.1)
	ap.check((named("ContinueHere") as BaseButton).disabled, "«Continue» answers at once (%.0f ms) and takes no second click" % reaction)
	await ap.shot("creating")
	var offered: bool = await ap.until(func(): return named("LinkLater") != null, 120.0)
	ap.report["continue_to_settlement_ms"] = snappedf((Time.get_ticks_usec() - started) / 1000.0, 0.1)
	ap.check(offered, "the guest is created: the link offer appears (%.0f ms)" % ap.report.continue_to_settlement_ms)
	ids["guest"] = str(ui.player_id)
	ap.check(not str(ui.player_id).is_empty() and str(ui.player_id) != "first-launch", "a real game ID (%s)" % ui.player_id)
	ap.check(named("LinkGoogle") != null and named("LinkEmail") != null, "«Link Google», «Link email», «Play without linking»")
	await ap.shot("link-offer")
	await ap.click_named("LinkLater")
	await ap.seconds(1.5)
	ap.check(not ui.modal.visible, "«Play without linking» opens the settlement")
	ap.check(flow().vault.stage() == "done" and str(flow().vault.data.pending_guest).is_empty(), "the vault holds the guest, no creation pending")
	await ap.shot("guest-settlement")

func restart() -> void:
	var ok: bool = await ap.until(func(): return not str(ui.player_id).is_empty() and ui.player_id != "first-launch" and not ui.restoring_session, 180.0)
	ap.check(ok, "the restart opens the last profile by itself")
	ap.check(str(ui.player_id) == str(ids.get("guest", "")), "the same game ID as before the restart (%s)" % ui.player_id)
	ap.check(not flow().first_launch and named("ContinueHere") == null, "no choice window on a normal launch")
	ap.check(flow().vault.protection == ("dpapi" if OS.get_name() == "Windows" else "file-key"), "the vault is sealed (%s)" % flow().vault.protection)
	await ap.shot("restart")

func open_account() -> void:
	ui.close_modal()
	await ap.click_control(ui.nav_buttons.menu)
	await ap.until(func(): return named("Tile_key") != null, 10.0)
	await ap.click_named("Tile_key")
	await ap.until(func(): return named("SwitchAccount") != null, 20.0)
	await ap.seconds(0.6)

func google() -> void:
	await ap.until(func(): return not str(ui.player_id).is_empty() and not ui.restoring_session, 180.0)
	await open_account()
	await ap.shot("account")
	ap.check(await ap.click_named("AccountLinkGoogle"), "«Link Google» in Menu → Account")
	ap.check(await wait_named("GoogleWaiting", 15.0), "the game waits for the browser")
	await ap.shot("google-waiting")
	var port: int = flow().browser.port
	ap.check(port > 0, "the game listens on 127.0.0.1:%d for the way back" % port)
	var base: String = str(ui.auth_browser_base) if not str(ui.auth_browser_base).is_empty() else str(ui.endpoint)
	var url := "%s/auth/google/start?n=%s&p=%d&l=%s&qa_sub=autoplay-%d" % [base, flow().google_nonce.sha256_text(), port, Lang.language, Time.get_unix_time_from_system()]
	var landed := await browse(url)
	ap.check(landed.begins_with("http://127.0.0.1:%d/drenovar/auth?r=ok" % port), "the browser comes back to the game")
	# A machine without a GPU draws a frame in seconds: the answer may take a minute to show.
	var linked := func() -> bool:
		var now: Array = flow().vault.profile(str(ui.session)).get("methods", [])
		return now.any(func(m): return m.get("kind", "") == "google")
	var done: bool = await ap.until(linked, 180.0)
	await ap.seconds(1.0)
	await ap.shot("google-linked")
	ap.check(done, "Google is linked to the guest's game ID")
	ap.check(str(ui.player_id) == str(ids.get("guest", ui.player_id)), "the same game ID after linking")

func switch() -> void:
	await ap.until(func(): return not str(ui.player_id).is_empty() and not ui.restoring_session, 180.0)
	var guest := str(ui.player_id)
	await open_account()
	await ap.click_named("SwitchAccount")
	await ap.until(func(): return named("SignInAnother") != null, 10.0)
	await ap.shot("switch-list")
	await ap.click_named("SignInAnother")
	if await wait_named("LinkLater", 4.0):
		ap.check(true, "leaving an unlinked guest offers linking first")
		await ap.click_named("LinkLater")
	await ap.click_named("SignInEmail")
	await wait_named("EmailField", 10.0)
	(named("EmailField") as LineEdit).text = email
	await ap.click_named("SendCode")
	ap.check(await wait_named("CodeField", 40.0), "the code was sent")
	var code := await mailbox_code()
	ap.check(code.length() == 6, "the test server's mailbox has the code")
	await ap.shot("code-entry")
	(named("CodeField") as LineEdit).text = code
	(named("CodeField") as LineEdit).text_changed.emit(code)
	var switched: bool = await ap.until(func(): return not str(ui.player_id).is_empty() and str(ui.player_id) != guest and not ui.restoring_session and not ui.modal.visible, 90.0)
	ap.check(switched, "signed in: the other profile is open (%s)" % ui.player_id)
	ids["other"] = str(ui.player_id)
	await ap.shot("profile-b")
	await open_account()
	await ap.click_named("SwitchAccount")
	await ap.until(func(): return named("OpenProfile") != null, 10.0)
	await ap.click_named("OpenProfile")
	if await wait_named("LinkLater", 3.0):
		await ap.click_named("LinkLater")
	var back: bool = await ap.until(func(): return str(ui.player_id) == guest and not ui.modal.visible and not ui.restoring_session, 90.0)
	ap.check(back, "back in the guest from the saved list (%s)" % ui.player_id)
	await ap.shot("guest-again")

## The email and code windows: the address, «Send code», the 6 digits from the email. True once the
## code is typed (the game checks it by itself).
func enter_email_code(what: String) -> bool:
	if not ap.check(await wait_named("EmailField", 10.0), "the email field (%s)" % what):
		return false
	(named("EmailField") as LineEdit).text = email
	await ap.shot(what + "-email")
	var sent_at := Time.get_ticks_msec()
	await ap.click_named("SendCode")
	var sent: bool = await wait_named("CodeField", 60.0)
	ap.report[what + "_send_ms"] = Time.get_ticks_msec() - sent_at
	ap.check(sent, "the server sent the code (%d ms)" % ap.report[what + "_send_ms"])
	if not sent:
		return false
	var code := await mailbox_code()
	ap.report[what + "_mail_ms"] = Time.get_ticks_msec() - sent_at
	if not ap.check(code.length() == 6, "the email with the code arrived (%d ms after «Send code»)" % ap.report[what + "_mail_ms"]):
		return false
	await ap.shot(what + "-code")
	(named("CodeField") as LineEdit).text = code
	(named("CodeField") as LineEdit).text_changed.emit(code)
	return true

func link_email() -> void:
	await ap.until(func(): return not str(ui.player_id).is_empty() and not ui.restoring_session, 180.0)
	var guest := str(ui.player_id)
	ap.check(guest == str(ids.get("guest", guest)), "the guest opens (%s)" % guest)
	await open_account()
	await ap.shot("account-before-link")
	ap.check(await ap.click_named("AccountLinkEmail"), "«Link email» in Menu → Account")
	if not await enter_email_code("link"):
		return
	var linked := func() -> bool:
		var now: Array = flow().vault.profile(str(ui.session)).get("methods", [])
		return now.any(func(m): return m.get("kind", "") == "email")
	ap.check(await ap.until(linked, 90.0), "email is a sign-in method of this game ID")
	await ap.seconds(1.0)
	await ap.shot("email-linked")
	ap.check(str(ui.player_id) == guest, "the same game ID after linking (%s)" % ui.player_id)
	ids["email_linked_to"] = guest

func to_sign_in() -> bool:
	if not ap.check(await wait_named("SignInExisting", 180.0), "the choice window"):
		return false
	ap.check(str(ui.session).is_empty() and flow().vault.active().is_empty(), "no game ID on this computer yet")
	await ap.click_named("SignInExisting")
	var both: bool = await ap.until(func(): return named("SignInGoogle") != null and named("SignInEmail") != null, 10.0)
	ap.check(both, "«Sign in»: Google and a code from email")
	await ap.shot("sign-in")
	return both

func signin_email() -> void:
	if not await to_sign_in():
		return
	await ap.click_named("SignInEmail")
	if not await enter_email_code("signin"):
		return
	var opened: bool = await ap.until(func(): return not str(ui.player_id).is_empty() and str(ui.player_id) != "first-launch" and not ui.restoring_session and not ui.modal.visible, 120.0)
	ap.check(opened, "signed in: a settlement is open (%s)" % ui.player_id)
	ap.check(str(ui.player_id) == str(ids.get("email_linked_to", "?")), "it is the profile the email is linked to (%s)" % ids.get("email_linked_to", "?"))
	ap.check(flow().vault.profiles().size() == 1 and flow().vault.stage() == "done", "one saved profile on this computer, no choice window next time")
	ids["signed_in"] = str(ui.player_id)
	await ap.seconds(2.0)
	await ap.shot("signed-in-settlement")

func google_start() -> void:
	if not await to_sign_in():
		return
	await ap.click_named("SignInGoogle")
	ap.check(await wait_named("GoogleWaiting", 15.0), "the game waits for the browser")
	await ap.shot("google-waiting")
	var base: String = str(ui.endpoint)
	var path := "/auth/google/start?n=%s&p=%d&l=%s" % [flow().google_nonce.sha256_text(), flow().browser.port, Lang.language]
	ui.api.configure(base)
	var result: Array = await ui.api.request(HTTPClient.METHOD_GET, path, PackedStringArray(["Accept: text/html", "User-Agent: DRENOVAR-QA-browser"]), "", 20.0, 65536, false)
	var location := ""
	for line: String in (result[2] if result.size() > 2 and result[2] is PackedStringArray else PackedStringArray()):
		if line.to_lower().begins_with("location:"):
			location = line.substr(9).strip_edges()
	ap.report["google_location"] = location.get_slice("?", 0)
	ap.check(location.begins_with("https://accounts.google.com/o/oauth2/v2/auth?"), "the server sends the browser to Google (%s)" % location.get_slice("?", 0))
	ap.check(location.contains("redirect_uri=" + (str(ui.LIVE_SERVER) + "/auth/google/callback").uri_encode()) or not str(ui.auth_browser_base).is_empty(),
		"Google returns to %s/auth/google/callback" % ui.LIVE_SERVER)
	ap.check(location.contains("code_challenge_method=S256") and location.contains("scope=openid"), "PKCE and the openid scope")
	await ap.seconds(7.0)   # two polls of the server: still pending, nothing created
	await ap.click_named("GoogleCancel")
	ap.check(await wait_named("SignInExisting", 15.0), "«Cancel» goes back to the choice window")
	ap.check(str(ui.session).is_empty() and flow().vault.profiles().is_empty(), "nothing was created on this computer")

## The text the account windows show under their buttons (choice window or sign-in window).
func account_status() -> String:
	for status_name in ["ChoiceStatus", "SignInStatus"]:
		var label := named(status_name) as Label
		if label != null and label.visible and not label.text.is_empty():
			return label.text
	return ""

## The texts of the open window (its labels), for the report.
func modal_texts() -> String:
	var lines := PackedStringArray()
	if ui.modal.visible:
		for label: Node in ui.modal_body.find_children("*", "Label", true, false):
			if (label as Label).visible and not (label as Label).text.is_empty():
				lines.append((label as Label).text)
	return " | ".join(lines)

func google_linked() -> bool:
	var methods: Array = flow().vault.profile(str(ui.session)).get("methods", [])
	return methods.any(func(m): return m is Dictionary and m.get("kind", "") == "google")

## A profile open on this computer: Menu → Account → «Link Google» (link mode); a fresh install on the
## choice window: «Sign in to an existing account» → «Sign in with Google» (sign-in mode).
func google_phone() -> void:
	var nonce := FileAccess.get_file_as_string(google_nonce_file).strip_edges() if not google_nonce_file.is_empty() else ""
	if not ap.check(nonce.length() == 64, "the nonce of the link made beforehand (--autoplay-google-nonce)"):
		return
	var linking: bool = not flow().vault.active().is_empty()
	var profile_id := ""
	if linking:
		var ready: bool = await ap.until(func(): return not str(ui.player_id).is_empty() and str(ui.player_id) != "first-launch" and not ui.restoring_session, 180.0)
		profile_id = str(ui.player_id)
		ap.check(ready, "the test profile opens (%s)" % profile_id)
		ap.check(not google_linked(), "Google is not linked to it yet")
	elif not await to_sign_in():
		return
	ap.report["google_mode"] = "link" if linking else "sign-in"
	var timed_out := Lang.t("Время входа через Google истекло. Начните заново.")
	var deadline := Time.get_ticks_msec() + int(google_minutes * 60000.0)
	var rounds := 0
	var outcome := ""
	while Time.get_ticks_msec() < deadline:
		if linking:
			await open_account()
			if not await ap.click_named("AccountLinkGoogle"):
				ap.check(false, "«Link Google» in Menu → Account")
				return
		else:
			if named("SignInGoogle") == null and named("SignInExisting") != null:
				await ap.click_named("SignInExisting")
				await wait_named("SignInGoogle", 10.0)
			await ap.click_named("SignInGoogle")
		if not await wait_named("GoogleWaiting", 15.0):
			ap.check(false, "the game waits for the browser")
			return
		flow().google_nonce = nonce   # the link on the phone; the game's polls ask for it
		rounds += 1
		print("AUTOPLAY_NOTE google-phone: waiting (%s, round %d)" % [ap.report.google_mode, rounds])
		if rounds == 1:
			await ap.shot("google-waiting")
		await ap.until(func(): return named("GoogleWaiting") == null, flow().GOOGLE_WAIT_SECONDS + 30.0)
		await ap.seconds(1.5)
		outcome = account_status()
		if outcome.is_empty():
			outcome = modal_texts()
		var opened: bool = not linking and not str(ui.player_id).is_empty() and str(ui.player_id) != "first-launch" and not ui.modal.visible
		if opened or (linking and google_linked()) or account_status() != timed_out:
			break
	var opened_profile: bool = not linking and not str(ui.player_id).is_empty() and str(ui.player_id) != "first-launch" and not ui.modal.visible
	ap.report["google_outcome"] = outcome
	ap.report["google_profile"] = str(ui.player_id) if opened_profile or linking else ""
	ap.report["google_linked"] = linking and google_linked()
	print("AUTOPLAY_NOTE google-phone outcome: %s | profile: %s | linked: %s" % [outcome, ap.report.google_profile, ap.report.google_linked])
	await ap.shot("google-result")
	if linking:
		ap.check(google_linked(), "Google is linked to the test profile (%s)" % profile_id)
		ap.check(str(ui.player_id) == profile_id, "the same game ID after linking")
		return
	ap.check(opened_profile or (not outcome.is_empty() and outcome != timed_out), "the game got Google's answer through the server")
	if not opened_profile:
		ap.check(flow().vault.profiles().is_empty() and str(ui.session).is_empty(), "nothing was created on this computer")

func upgrade() -> void:
	var opened: bool = await ap.until(func(): return not str(ui.player_id).is_empty() and ui.player_id != "first-launch" and not ui.restoring_session, 180.0)
	ap.check(opened, "the 1032 key opens its base after the update (%s)" % ui.player_id)
	ap.check(not flow().first_launch and named("ContinueHere") == null, "no intro and no choice for an updated install")
	ap.check(flow().vault.migrated_from_1032, "the key came from the 1032 session store")
	await ap.until(func(): return not FileAccess.file_exists(SessionStore.SESSION_PATH), 20.0)
	ap.check(not FileAccess.file_exists(SessionStore.SESSION_PATH), "the old plain copy of the key is removed")
	ap.check(flow().vault.protection == ("dpapi" if OS.get_name() == "Windows" else "file-key"), "the key is sealed (%s)" % flow().vault.protection)
	ids["owner"] = str(ui.player_id)
	await ap.shot("upgrade-base")
	await open_account()
	await ap.shot("upgrade-account")
	ap.check(named("AccountLinkGoogle") != null and named("AccountLinkEmail") != null, "the account offers linking Google and email to this game ID")

func mailbox_code() -> String:
	# The game's own client (the same connection as every game request; HTTPRequest read the answer of
	# this Worker as non-JSON on the Windows runner).
	for attempt in 15:
		var answer: Dictionary = await ui.send_request("qa/mail?email=" + email.uri_encode(), null, false, 15.0)
		if str(answer.get("code", "")).length() == 6:
			return str(answer.code)
		ap.note("mailbox: %s" % JSON.stringify(answer).left(160))
		await ap.seconds(1.0)
	return ""

## The browser's part: the start URL on the server (the game's client, no redirect followed), then the
## redirect it answers with, fetched like a browser (the game's own 127.0.0.1 page). Returns the last URL.
func browse(url: String) -> String:
	var base: String = str(ui.endpoint)
	var path := url.trim_prefix(base)
	ui.api.configure(base)
	var result: Array = await ui.api.request(HTTPClient.METHOD_GET, path, PackedStringArray(["Accept: text/html", "User-Agent: DRENOVAR-QA-browser"]), "", 20.0, 65536, false)
	var location := ""
	for line: String in (result[2] if result.size() > 2 and result[2] is PackedStringArray else PackedStringArray()):
		if line.to_lower().begins_with("location:"):
			location = line.substr(9).strip_edges()
	ap.note("browser: %s → HTTP %s, location %s" % [path.left(40), str(result[1]) if result.size() > 1 else "?", location.left(60)])
	if location.is_empty():
		return url
	var http := HTTPRequest.new()
	ap.add_child(http)
	http.max_redirects = 0
	http.request(location, ["User-Agent: DRENOVAR-QA-browser"])
	var back: Array = await http.request_completed
	ap.note("browser: the game's page answered %s" % str(back[1]))
	http.queue_free()
	return location
