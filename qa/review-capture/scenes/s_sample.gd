extends RefCounted

func run(d: Node) -> void:
	var game: Node = d.game
	if game.modal.visible:
		game.close_modal()
	d.say("CAPTURE_SYSTEM %s %s" % [OS.get_name(), RenderingServer.get_video_adapter_name()])
	d.camera_set(Vector3(-4, 0, 1), 33.0)
	await d.take("capture_sample")
	await d.camera_to(Vector3(2, 0, 4), 40.0, 4.0)
	await d.secs(0.5)
	d.cut(false)
