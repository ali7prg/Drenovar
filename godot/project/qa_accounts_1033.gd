extends SceneTree
## Accounts of the PC build 1033 end to end (QA only, never shipped), against the TEST server
## (drenovar-game-test, synthetic realm) through a local forwarder, headless or rendered:
##   DRENOVAR_PC=1 godot --headless --path . -s qa_accounts_1033.gd -- --server=http://127.0.0.1:8418 --hosted \
##     --step=<step> --out=<json> [--auth-browser=https://drenovar-game-test.ali069587.workers.dev]
## Steps (each a separate launch on the same user folder, in this order):
##   first     a clean install: the intro starts at once with «Skip intro»; skip → the choice window;
##             quit on the choice window
##   again     the next launch comes back to the choice window (no intro); «Continue on this account»
##             (twice, as a double click) → one guest → link offer → «Play without linking»
##   restart   the next launch opens that guest directly, with its game ID
##   switch    Menu → Account → Switch account → «Sign in to another account» → email code (QA mailbox of
##             the test server) → the other profile; then back to the guest from the saved list
##   google    link Google to the guest (fake Google of the test server, the browser played by this
##             script up to the game's own 127.0.0.1 return)
## The report has the checks, the game IDs seen and the timings of the windows.

var game: Node
var step := "first"
var out_path := "user://qa-accounts-1033.json"
var report := {"checks": [], "failures": [], "ids": {}, "timings": {}}
var email := ""

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--step="):
			step = arg.trim_prefix("--step=")
		elif arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
		elif arg.begins_with("--email="):
			email = arg.trim_prefix("--email=")
	call_deferred("run")

func check(ok: bool, what: String) -> bool:
	report.checks.append({"ok": ok, "what": what})
	if not ok:
		report.failures.append(what)
	print("QA_ACCOUNTS %s %s" % ["PASS" if ok else "FAIL", what])
	return ok

func until(condition: Callable, timeout: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout * 1000.0)
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return false
		await process_frame
	return true

func seconds(value: float) -> void:
	var stop := Time.get_ticks_msec() + int(value * 1000.0)
	while Time.get_ticks_msec() < stop:
		await process_frame

func named(node_name: String) -> Control:
	for node in root.find_children(node_name, "Control", true, false):
		if (node as Control).is_visible_in_tree():
			return node
	return null

func press(node_name: String, timeout := 20.0) -> bool:
	if not await until(func(): return named(node_name) is BaseButton and not (named(node_name) as BaseButton).disabled, timeout):
		check(false, "button %s is there" % node_name)
		return false
	(named(node_name) as BaseButton).pressed.emit()
	await process_frame
	return true

func flow() -> Node:
	return game.account_flow

func run() -> void:
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var started := Time.get_ticks_msec()
	await until(func(): return game.launch_done, 600.0)
	report.timings.launch_ms = Time.get_ticks_msec() - started
	check(flow() != null, "the PC account flow is on")
	match step:
		"first":
			await first()
		"again":
			await again()
		"restart":
			await restart()
		"switch":
			await switch()
		"google":
			await google()
	report.vault = {"protection": flow().vault.protection, "profiles": flow().vault.profiles().map(func(p): return {"playerId": p.playerId, "guest": p.guest, "settlement": p.settlement}),
		"active_player": str(flow().vault.profile(flow().vault.active()).get("playerId", "")), "stage": flow().vault.stage()}
	var file := FileAccess.open(out_path, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "  "))
	file.close()
	print("QA_ACCOUNTS_RESULT %s %d/%d" % ["PASS" if report.failures.is_empty() else "FAIL", report.checks.size() - report.failures.size(), report.checks.size()])
	quit(0 if report.failures.is_empty() else 3)

func first() -> void:
	check(flow().first_launch, "a clean install starts as a first launch")
	check(str(game.session).is_empty(), "no device key is in use before the choice")
	var skip_seen := await until(func(): return named("SkipIntro") != null or named("Skip") != null, 30.0)
	check(skip_seen, "«Skip intro» is on screen from the start")
	var intro_started := await until(func(): return game.story_flow.intro != null and is_instance_valid(game.story_flow.intro), 240.0)
	check(intro_started, "the intro starts after the loading")
	await seconds(3.0)
	var t0 := Time.get_ticks_msec()
	if named("Skip") != null:
		(named("Skip") as BaseButton).pressed.emit()
	elif named("SkipIntro") != null:
		(named("SkipIntro") as BaseButton).pressed.emit()
	var choice := await until(func(): return named("ContinueHere") != null and named("SignInExisting") != null, 20.0)
	report.timings.skip_to_choice_ms = Time.get_ticks_msec() - t0
	check(choice, "after «Skip» the choice window shows both buttons")
	check(game.modal_required, "the choice window cannot be dismissed with Esc")
	check(str(game.session).is_empty() and flow().vault.active().is_empty(), "still no device key after the intro")
	check(flow().vault.stage() == "choice", "the vault remembers the choice stage")
	await seconds(1.0)

func again() -> void:
	var choice := await until(func(): return named("ContinueHere") != null, 60.0)
	check(choice, "the next launch returns to the choice window")
	check(game.story_flow.intro == null or not is_instance_valid(game.story_flow.intro), "no intro the second time")
	var t0 := Time.get_ticks_msec()
	(named("ContinueHere") as BaseButton).pressed.emit()
	(named("ContinueHere") as BaseButton).pressed.emit()   # a double click
	await process_frame
	report.timings.continue_reaction_ms = Time.get_ticks_msec() - t0
	check((named("ContinueHere") as BaseButton).disabled, "«Continue» shows «Creating…» at once and takes no second click")
	var offered := await until(func(): return named("LinkLater") != null, 60.0)
	report.timings.continue_to_settlement_ms = Time.get_ticks_msec() - t0
	check(offered, "the guest is created: the link offer appears")
	report.ids.guest = str(game.player_id)
	check(not str(game.player_id).is_empty() and str(game.player_id) != "first-launch", "a real game ID (%s)" % game.player_id)
	check(named("LinkGoogle") != null and named("LinkEmail") != null, "«Link Google», «Link email», «Play without linking»")
	await press("LinkLater")
	await seconds(1.0)
	check(not game.modal.visible, "«Play without linking» opens the settlement")
	check(flow().vault.stage() == "done" and str(flow().vault.data.pending_guest).is_empty(), "the vault holds the guest, no creation pending")

func restart() -> void:
	var ok := await until(func(): return not str(game.player_id).is_empty() and game.player_id != "first-launch" and not game.restoring_session, 120.0)
	check(ok, "the restart opens the last profile by itself")
	report.ids.after_restart = str(game.player_id)
	check(not flow().first_launch, "no choice window on a normal launch")
	check(named("ContinueHere") == null, "the choice window is not shown")

func switch() -> void:
	await until(func(): return not str(game.player_id).is_empty() and not game.restoring_session, 120.0)
	var guest_id := str(game.player_id)
	report.ids.guest = guest_id
	game.show_account()
	await press("SwitchAccount")
	await press("SignInAnother")
	# Leaving an unlinked guest: the link offer first, «Skip» goes on.
	if await until(func(): return named("LinkLater") != null, 5.0):
		check(true, "leaving an unlinked guest offers linking first")
		await press("LinkLater")
	await press("SignInEmail")
	await until(func(): return named("EmailField") != null, 10.0)
	(named("EmailField") as LineEdit).text = email
	await press("SendCode")
	var asked := await until(func(): return named("CodeField") != null, 30.0)
	check(asked, "the code was sent (%s)" % email)
	var code := await mailbox_code()
	check(code.length() == 6, "the test server's QA mailbox has the code")
	(named("CodeField") as LineEdit).text = code
	(named("CodeField") as LineEdit).text_changed.emit(code)
	var switched := await until(func(): return not str(game.player_id).is_empty() and str(game.player_id) != guest_id and not game.restoring_session and not game.modal.visible, 60.0)
	check(switched, "signed in: another game ID is open (%s)" % game.player_id)
	report.ids.other = str(game.player_id)
	check(flow().vault.profiles().size() >= 2, "both profiles are saved on this computer")
	# Back to the guest from the saved list.
	game.show_account()
	await press("SwitchAccount")
	await until(func(): return named("OpenProfile") != null, 10.0)
	(named("OpenProfile") as BaseButton).pressed.emit()
	await process_frame
	if await until(func(): return named("LinkLater") != null, 3.0):
		await press("LinkLater")
	var back := await until(func(): return str(game.player_id) == guest_id and not game.modal.visible, 60.0)
	check(back, "back in the guest A from the saved list (%s)" % game.player_id)

func mailbox_code() -> String:
	var http := HTTPRequest.new()
	root.add_child(http)
	var base: String = str(game.endpoint)
	for attempt in 10:
		http.request(base + "/api/qa/mail?email=" + email.uri_encode(), ["Accept: application/json", "X-Drenovar-Economy: DRENOVAR-V6-C1.0", "X-Drenovar-Session: device." + "0".repeat(64)])
		var result: Array = await http.request_completed
		var parsed: Variant = JSON.parse_string((result[3] as PackedByteArray).get_string_from_utf8())
		if parsed is Dictionary and str(parsed.get("code", "")).length() == 6:
			http.queue_free()
			return str(parsed.code)
		await seconds(1.0)
	http.queue_free()
	return ""

func google() -> void:
	await until(func(): return not str(game.player_id).is_empty() and not game.restoring_session, 120.0)
	report.ids.guest = str(game.player_id)
	game.show_account()
	await press("AccountLinkGoogle")
	var waiting := await until(func(): return named("GoogleWaiting") != null, 10.0)
	check(waiting, "the game waits for the browser")
	# The browser: the start URL of the test server, its fake consent, the callback, the redirect home.
	var port: int = flow().browser.port
	check(port > 0, "the game listens on 127.0.0.1:%d for the way back" % port)
	var url := "%s/auth/google/start?n=%s&p=%d&l=en&qa_sub=qa-google-%d" % [str(game.endpoint), flow().google_nonce.sha256_text(), port, Time.get_unix_time_from_system()]
	var landed := await browse(url)
	check(landed.begins_with("http://127.0.0.1:%d/drenovar/auth?r=ok" % port), "the browser comes back to the game (%s)" % landed.left(60))
	var linked := await until(func(): return named("GoogleWaiting") == null and game.modal.visible and game.modal_title.text != "", 30.0)
	await seconds(2.0)
	var methods: Array = flow().vault.profile(str(game.session)).get("methods", [])
	check(methods.any(func(m): return m.get("kind", "") == "google"), "Google is linked to the guest's game ID")

## Follows redirects like a browser; the last hop (the game's 127.0.0.1 page) is fetched too.
func browse(url: String) -> String:
	var http := HTTPRequest.new()
	root.add_child(http)
	http.max_redirects = 0
	var current := url
	for hop in 6:
		http.request(current, ["User-Agent: DRENOVAR-QA-browser"])
		var result: Array = await http.request_completed
		var location := ""
		for line: String in result[2]:
			if line.to_lower().begins_with("location:"):
				location = line.substr(9).strip_edges()
		if location.is_empty():
			http.queue_free()
			return current
		if location.begins_with("/"):
			location = str(game.endpoint) + location
		current = location
	http.queue_free()
	return current
