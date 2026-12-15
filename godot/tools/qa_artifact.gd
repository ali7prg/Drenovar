extends SceneTree
## Real game scene and mechanism button with the isolated V6 synthetic server.
## Run qa-v6-1022-server.mjs with DRENOVAR_SERVER_ROOT set to the server checkout,
## DRENOVAR_QA_PORT=8894 DRENOVAR_QA_ADVENTURE=1 DRENOVAR_QA_CONDITIONAL=1
## DRENOVAR_QA_HALL=3. Start Godot --headless --path godot/project -s <absolute path
## to this script> -- --server=http://127.0.0.1:8894 using an empty data directory.
var game: Node
var forest: Node
var checks := 0
var failures := 0
var network_states: Array[String] = []
var pickups: Array[String] = []
var transport_retry := false

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		push_error("ART " + label)
		failures += 1
	return ok

func fixture(path: String, data := {}) -> Variant:
	var req := HTTPRequest.new()
	root.add_child(req)
	req.timeout = 5.0
	req.request(game.endpoint + path, ["Content-Type: application/json"], HTTPClient.METHOD_POST, JSON.stringify(data))
	var result: Array = await req.request_completed
	req.queue_free()
	check(result[1] == 200, "fixture " + path)
	return JSON.parse_string(result[3].get_string_from_utf8())

func refresh() -> void:
	var response: Dictionary = await game.request("state")
	if check(response.has("city"), "state"):
		game.accept(response)

func settle() -> void:
	var when: float = forest.client.last_settle_ms()
	if when != INF:
		await fixture("/test/clock?time=%d" % int(ceil(when) + 150))
	await refresh()
	await process_frame
	await process_frame

func idle() -> void:
	var deadline := Time.get_ticks_msec() + 40000
	while (forest.acting or forest.client.in_flight or forest.mech.sending or not forest.mech.symbol_queue.is_empty() or not forest.mech.recovery.is_empty()) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(Time.get_ticks_msec() < deadline, "idle")

func send(action: String, fields: Dictionary) -> void:
	var result: Dictionary = await forest.request_action(action, fields)
	check(bool(result.get("ok")), action + " " + str(result.get("error","")))

func run() -> void:
	if not OS.get_cmdline_user_args().has("--server=http://127.0.0.1:8894"):
		quit(2)
		return
	root.size = Vector2i(1366,630)
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 95000
	while (game.forest_game == null or not game.forest_game.world_ready()) and Time.get_ticks_msec() < deadline:
		await process_frame
	forest = game.forest_game
	if not check(game.loopback and forest != null and forest.world_ready(), "isolated fixture loaded"):
		quit(2)
		return
	await refresh()
	deadline = Time.get_ticks_msec() + 4000
	while not forest.intro.presenting() and Time.get_ticks_msec() < deadline:
		await process_frame
	if forest.intro.presenting():
		await forest.intro.on_skip()
	await idle()
	game.close_modal()
	await send("form_squad", {"units":{"ENG-01":5}})
	await send("move", {"targetId":"lf_horse_origin"})
	await settle()
	await send("discover_horse", {})
	forest.client.events_arrived.connect(func(events: Array):
		for e in events:
			if e.type == "task_completed" and e.taskId == "recover_artifact":
				pickups.append(e.siteId))
	forest.client.network_status.connect(func(status: String, _detail: String): network_states.append(status))
	print("ART mounted speed=",forest.client.squad().get("travelSpeed", "legacy"))
	await collect("lf_site_01")
	await collect("lf_site_02", "drop")
	await collect("lf_site_03", "503")
	if failures == 0:
		# Unlock the paired latch through the preceding guardian/cage/escort tasks.
		await send("move", {"targetId":"lf_home_reception"})
		await settle()
		var army := {"units":{"ENG-02":30000, "ENG-03":30000, "ENG-06":30000}}
		await fixture("/test/army", army)
		await refresh()
		await send("form_squad", army)
		for site in ["lf_site_01", "lf_site_02", "lf_site_03"]:
			await rescue(site)
			if failures > 0:
				break
		if failures == 0:
			await collect("lf_site_04", "timeout")
	check(pickups == ["lf_site_01", "lf_site_02", "lf_site_03", "lf_site_04"], "one event per seal")
	check(network_states.count("retrying") + int(transport_retry) == 2 and not network_states.has("offline"), "two silent retries without false disconnection")
	var history: Array = await fixture("/qa/requests")
	var faults := history.filter(func(e): return e.has("fault"))
	check(faults.size() == 3, "drop, HTML 503 and a silent socket")
	for lost in faults:
		var same := history.filter(func(e): return e.receipt == lost.receipt)
		check(same.size() == 2 and same[1].status == 200 and same[1].action == lost.action, "two tries with one receipt")
		print("ART retry=",lost.action," fault=",lost.fault," receipt_attempts=",same.size()," status=",same[-1].status)
	await create_timer(1.7).timeout
	print("ART finished checks=",checks," failures=",failures)
	game.queue_free()
	await process_frame
	# The dummy mixer releases stopped voices on its next audio ticks.
	# Fixed-FPS test frames alone can finish before a single tick elapses.
	var audio := root.get_node_or_null("Sound")
	if is_instance_valid(audio):
		audio.queue_free()
		var audio_deadline := Time.get_ticks_msec() + 750
		while Time.get_ticks_msec() < audio_deadline:
			await process_frame
			OS.delay_msec(4)
	quit(0 if failures == 0 else 1)

func rescue(site: String) -> void:
	await send("move", {"targetId":site + ":guardian"})
	await settle()
	await send("engage_guardian", {"siteId":site})
	await settle()
	if not check(forest.client.battle().get("outcome","") == "victory", "guardian defeated " + site):
		return
	await send("attempt_task", {"siteId":site,"taskId":"defeat_guardian"})
	await send("move", {"targetId":site + ":cage"})
	await settle()
	await send("attempt_task", {"siteId":site,"taskId":"unlock_cage"})
	await send("escort_start", {"siteId":site})
	await settle()
	await send("attempt_task", {"siteId":site,"taskId":"escort_home"})

func collect(site: String, fault := "") -> void:
	await send("move", {"targetId":site})
	await settle()
	await send("attempt_task", {"siteId":site,"taskId":"discover"})
	var ui: Control = forest.mech
	ui.open(site)
	await process_frame
	if ui.kind == "paired_latch":
		await ui.occupy()
		await settle()
	var solution: Array = forest.content.site(site).artifact.puzzle.solution
	for value in solution:
		if ui.kind == "rune_lock" or ui.kind == "winch_sequence":
			# All three taps in one frame, before the first HTTP response.
			ui.send_symbol(str(value))
			continue
		await ui.send_symbol(str(value))
		if not ui.pending_landmark.is_empty():
			await settle()
			await idle()
	await idle()
	var key := str(forest.client.poi(site).targets.key.id)
	if not check(ui.recover_button.is_visible_in_tree() and ui.mechanism().solved, "button visible on solved mechanism"):
		return
	var before: Dictionary = forest.client.adv.escrow.earned.duplicate()
	var expected: Dictionary = forest.content.task_reward(site, "recover_artifact")
	if fault == "drop":
		# A change of profile in mid-route must discard the prior pickup intent.
		ui.recover_button.pressed.emit()
		var deadline := Time.get_ticks_msec() + 10000
		while forest.acting and Time.get_ticks_msec() < deadline:
			await process_frame
		check(not forest.acting and forest.client.squad().move is Dictionary, "walk in progress")
		# Evaluate the actual pickup intent without yielding or sending requests.
		# Leave the server clock, the pending walk and the order intact.
		if forest.client.squad().move is Dictionary:
			var saved_clock: float = forest.client.manual_clock_ms
			var eta: float = forest.client.squad().move.arriveAt
			forest.client.manual_clock_ms = eta - 1000.0
			check(not forest.artifact_arrival_pending(), "ordinary movement still polls")
			forest.client.manual_clock_ms = eta + 60.0
			check(forest.artifact_arrival_pending(), "pickup gets priority over arrival poll")
			if not ui.recovery.is_empty():
				ui.recovery.key = "different-target"
				check(not forest.artifact_arrival_pending(), "redirect releases poll")
				ui.recovery.key = key
			forest.client.manual_clock_ms = eta + 500.0
			check(not forest.artifact_arrival_pending(), "stalled pickup releases poll")
			forest.client.manual_clock_ms = saved_clock
		forest.client.reset_profile()
		check(not ui.is_open() and ui.recovery.is_empty(), "account switch cancels pickup")
		check(not forest.artifact_arrival_pending(), "profile change releases poll")
		await refresh()
		await settle()
		check(int(forest.client.site_state(site).step) == 1, "no stale order after profile change")
		ui.open(site)
	if not fault.is_empty():
		await fixture("/qa/fault", {"kind":"adventure", "mode":fault, "count":1})
	var button: Button = ui.recover_button
	if site == "lf_site_04":
		ui.close()
		forest.panels.open_site(site)
		await process_frame
		var buttons: Array = game.modal_body.get_children().filter(func(b):return b is Button and b.text == forest.content.text("button.recover"))
		if not check(buttons.size() == 1, "site card contains recovery action"):
			return
		button = buttons[0]
	var retries_before := int(game.api.fresh_retries)
	var wins_before := int(game.api.hedge_wins)
	var log_start := int(forest.client.sent_log.size())
	var node := str(forest.client.squad().node)
	var started := Time.get_ticks_usec()
	button.pressed.emit()
	var immediate := Time.get_ticks_usec() - started
	print("ART pressed=",site," kind=",ui.kind," at=",node," key=",key," dispatch_us=",immediate, " disabled=",ui.recover_button.disabled)
	check(ui.recover_button.disabled and ui.feedback.text == forest.content.text("network.pending"), "synchronous recovery feedback")
	# Additional inputs arrive while the response is pending; only one order is owned.
	ui.recover_button.pressed.emit()
	forest.on_continue_pressed()
	await idle()
	var logs: Array = forest.client.sent_log.slice(log_start)
	var actions := logs.map(func(e):return e.body.action)
	print("ART events=",actions," status=",forest.client.last_result.get("error","OK")," step=",forest.client.site_state(site).step," resolved_ms=", (Time.get_ticks_usec() - started) / 1000.0)
	var wanted := ["move", "attempt_task"]
	if fault == "drop":
		# A dropped answer can already be recovered by ApiPool on a fresh socket.
		# In both cases we additionally verify the two server receipts above.
		transport_retry = int(game.api.fresh_retries) == retries_before + 1
		wanted = ["attempt_task"] if transport_retry else ["attempt_task", "attempt_task"]
	elif fault == "503":
		wanted = ["move", "move", "attempt_task"]
	check(actions == wanted, "only required actions")
	if fault == "timeout":
		check(int(game.api.hedge_wins) == wins_before + 1, "fresh socket won the stalled move")
		check(Time.get_ticks_usec() - started < 3400000, "recovered before the old silent socket timeout")
	elif not fault.is_empty():
		if logs.size() == 1:
			check(transport_retry and fault == "drop", "confirmed transport-layer retry")
		elif logs.size() >= 2:
			check(logs[0].body == logs[1].body and logs[0].key == logs[1].key, "retry reuses body and key")
	check(not ui.is_open() and forest.client.poi(site).artifact.held, "server confirmed, panel closed")
	check(int(forest.client.site_state(site).step) == 2, "one press awards seal")
	check(not expected.is_empty(), "reward authored")
	for resource in before:
		check(int(forest.client.adv.escrow.earned[resource]) - int(before[resource]) == int(expected.get(resource,0)), "exact reward for " + resource)
