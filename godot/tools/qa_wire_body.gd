extends SceneTree
## A local HTTP peer sends full and interrupted replies. No game state or keys.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_valid_int() or int(args[0]) <= 0 or int(args[0]) >= 65536:
		quit(2)
		return
	var pool := ApiPool.new()
	root.add_child(pool)
	pool.configure("http://127.0.0.1:" + args[0])
	var failures: Array[String] = []
	for path: String in ["fixed", "short", "chunked", "gzip", "partial_gzip", "empty", "cached", "fixed_again"]:
		var result := await pool.request(HTTPClient.METHOD_POST, "/" + path, PackedStringArray(["Content-Type: application/json"]), "{}", 5.0, 262144)
		var status := int(result[0])
		var code := int(result[1])
		var data: PackedByteArray = result[3]
		var ok := status == HTTPRequest.RESULT_SUCCESS and code == 200 and data.get_string_from_utf8() == "{\"ok\":true}"
		if path in ["short", "partial_gzip"]:
			ok = status == HTTPRequest.RESULT_CONNECTION_ERROR and code == 200 and data.is_empty()
		elif path in ["empty","cached"]:
			ok = status == HTTPRequest.RESULT_SUCCESS and code == (204 if path == "empty" else 304) and data.is_empty()
		print("WIRE ", path, " result=", status, " HTTP=", code, " bytes=", data.size())
		if not ok:
			failures.append(path)
	pool.queue_free()
	await process_frame
	print("WIRE failures=", failures)
	quit(0 if failures.is_empty() else 1)
