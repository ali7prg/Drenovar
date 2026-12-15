extends SceneTree
## No sockets or saved profile. Inject final replies at the adventure client boundary.
const Client = preload("res://src/forest_rescue/game/adventure_client.gd")
const Content = preload("res://src/forest_rescue/game/adventure_content.gd")
const CLAIM := {"siteId":"lf_site_01", "taskId":"recover_artifact"}

class Transport extends Node:
	var replies: Array = []
	var calls := []
	func request(_path: String, body: Dictionary, key: String) -> Dictionary:
		calls.append([body.duplicate(true), key])
		return replies.pop_front()
	func accept(_reply: Dictionary) -> void:
		pass

var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		push_error("ART " + label)
		failures += 1

func run() -> void:
	var host := Transport.new()
	root.add_child(host)
	var content := Content.new()
	check(content.load_all(), "content loaded")
	var client := Client.new(host, content)
	client.ingest({"adventure":{"campaignId":Client.CAMPAIGN_ID, "schemaVersion":Client.SCHEMA_VERSION, "access":{"unlocked":true}}})
	for trace in [true, false]:
		client.sent_log.clear()
		client.trace_attempts = trace
		for i in 512:
			host.replies.append({"city":{}, "world":{}})
			await client.send("move", {"targetId":"lf_site_01"})
		print("ART trace=",trace," sent=",host.calls.size()," retained=",client.sent_log.size())
		check(host.calls.size() == 512 and client.sent_log.size() == (512 if trace else 0), "QA diagnostics separate from release commands")
		host.calls.clear()
	check(client.classify({"error":"Localized transport failure", "transportFailure":true}) == "uncertain", "transport flag")
	check(client.classify({"httpStatus":409, "error":"NOT_ARRIVED"}) == "definitive", "arrival proof required")
	# A Retry-After beyond the retry budget must not trigger a rapid duplicate,
	# or claim that the user is offline. A manual retry still has the original key.
	host.replies = [{"httpStatus":503, "retryAfter":60}, {"city":{}, "world":{}}]
	var reply: Dictionary = await client.send("attempt_task", CLAIM)
	check(host.calls.size() == 1 and reply.get("error") == "SERVER_BUSY", "respect Retry-After")
	check(reply.get("message") != content.text("network.offline") and client.has_pending_retry(), "server busy is distinguishable")
	reply = await client.retry_pending()
	check(reply.ok and host.calls.size() == 2 and host.calls[0] == host.calls[1], "same body and key")
	check(not client.has_pending_retry(), "confirmed claim is final")
	for partial in [{"transportFailure":true, "linkActive":true, "retryAfter":60},
			{"transportFailure":true, "httpStatus":200, "retryAfter":60}]:
		host.replies = [partial, {"city":{}, "world":{}}]
		reply = await client.send("attempt_task", CLAIM)
		check(reply.get("error") == "SERVER_BUSY" and reply.message != content.text("network.offline"), "active link without a usable reply")
		reply = await client.retry_pending()
		check(reply.ok and host.calls[-1] == host.calls[-2], "retry confirms original order")
	host.replies = [{"transportFailure":true, "retryAfter":60}]
	reply = await client.send("attempt_task", CLAIM)
	check(reply.get("error") == "OFFLINE" and reply.message == content.text("network.offline"), "actual transport loss is reported")
	check(client.sent_log.is_empty(), "manual retry needs no diagnostic log")
	client.reset_profile()
	check(not client.has_pending_retry(), "retry never follows a profile change")
	print("ART retries checks=",checks," failures=",failures)
	host.queue_free()
	await create_timer(1.7).timeout
	quit(0 if failures == 0 else 1)
