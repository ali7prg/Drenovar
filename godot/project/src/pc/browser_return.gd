extends Node
## The browser's way back to the game after a Google sign-in (accounts-v1, PC builds from 1033).
##
## Listens on 127.0.0.1 at a free port while one sign-in runs. The server's /auth/google/callback ends
## with a redirect to http://127.0.0.1:<port>/drenovar/auth?r=ok|cancelled|failed; this answers that one
## request with a page in the game's style ("go back to DRENOVAR"), brings the game window to the front
## and emits `returned`. Only GET /drenovar/auth from this computer is read; anything else gets 404.
## The game also asks the server itself every few seconds (account_flow.gd), so a blocked port or a
## browser on another device still finishes the sign-in.

signal returned(result: String)

const PATH := "/drenovar/auth"
var server: TCPServer
var port := 0
var peers: Array = []          # [[StreamPeerTCP, text so far, started msec]]
var lang := "en"

func _init() -> void:
	name = "BrowserReturn"

## Starts listening on a free port of 127.0.0.1; returns the port or 0.
func open() -> int:
	close()
	server = TCPServer.new()
	for attempt in 20:
		var candidate := randi_range(49200, 64800)
		if server.listen(candidate, "127.0.0.1") == OK:
			port = candidate
			set_process(true)
			return port
	server = null
	return 0

func close() -> void:
	if server != null:
		server.stop()
	server = null
	port = 0
	for entry: Array in peers:
		(entry[0] as StreamPeerTCP).disconnect_from_host()
	peers.clear()
	set_process(false)

func _process(_delta: float) -> void:
	if server == null:
		return
	while server.is_connection_available():
		var peer := server.take_connection()
		if peer != null:
			peers.append([peer, "", Time.get_ticks_msec()])
	for entry: Array in peers.duplicate():
		var peer: StreamPeerTCP = entry[0]
		peer.poll()
		if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED or Time.get_ticks_msec() - int(entry[2]) > 5000:
			peer.disconnect_from_host()
			peers.erase(entry)
			continue
		var available := peer.get_available_bytes()
		if available > 0:
			var chunk := peer.get_data(mini(available, 4096))
			if int(chunk[0]) == OK:
				entry[1] = str(entry[1]) + (chunk[1] as PackedByteArray).get_string_from_utf8()
		var text := str(entry[1])
		if text.length() > 8192:
			peer.disconnect_from_host()
			peers.erase(entry)
			continue
		if text.contains("\r\n\r\n") or text.contains("\n\n"):
			answer(peer, text.get_slice("\n", 0).strip_edges())
			peers.erase(entry)

func answer(peer: StreamPeerTCP, request_line: String) -> void:
	var parts := request_line.split(" ")
	var target := parts[1] if parts.size() >= 2 else ""
	var path := target.get_slice("?", 0)
	if parts.is_empty() or parts[0] != "GET" or path != PATH:
		send(peer, 404, "<p>Not found.</p>")
		return
	var query := target.get_slice("?", 1) if target.contains("?") else ""
	var result := "failed"
	for pair in query.split("&"):
		if pair.begins_with("r="):
			result = pair.trim_prefix("r=")
		elif pair.begins_with("l="):
			lang = "ru" if pair.trim_prefix("l=") == "ru" else "en"
	if not result in ["ok", "cancelled", "failed"]:
		result = "failed"
	var ru := lang == "ru"
	var lines := {
		"ok": ["Вход через Google подтверждён", "Вернитесь в окно DRENOVAR — игра продолжит сама. Эту вкладку можно закрыть."] if ru else
			["Google sign-in confirmed", "Go back to the DRENOVAR window: the game continues by itself. You can close this tab."],
		"cancelled": ["Вход отменён", "Вернитесь в DRENOVAR, чтобы выбрать другой способ."] if ru else
			["Sign-in cancelled", "Go back to DRENOVAR to choose another way."],
		"failed": ["Вход не завершён", "Вернитесь в DRENOVAR и попробуйте ещё раз."] if ru else
			["Sign-in not completed", "Go back to DRENOVAR and try again."]}
	send(peer, 200, "<h1>%s</h1><p>%s</p>" % lines[result])
	DisplayServer.window_move_to_foreground()
	returned.emit(result)

func send(peer: StreamPeerTCP, status: int, body: String) -> void:
	var page := ("<!doctype html><html><head><meta charset=\"utf-8\"><title>DRENOVAR</title><style>body{margin:0;min-height:100vh;display:flex;" +
		"align-items:center;justify-content:center;background:#16120c;color:#f1e3c4;font:17px/1.5 Georgia,serif}main{max-width:440px;padding:32px 28px;" +
		"border:2px solid #b98d3e;border-radius:14px;background:#231b12;text-align:center}h1{margin:0 0 12px;color:#e7c27a;font-size:24px}</style></head>" +
		"<body><main>%s</main></body></html>") % body
	var bytes := page.to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" % [
		status, "OK" if status == 200 else "Not Found", bytes.size()]
	peer.put_data(head.to_utf8_buffer() + bytes)
	peer.disconnect_from_host()
