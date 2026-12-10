extends RefCounted

func run(d: Node) -> void:
	var game: Node = d.game
	if game.modal.visible:
		game.close_modal()
	d.say("CAPTURE_SYSTEM %s %s" % [OS.get_name(), RenderingServer.get_video_adapter_name()])
	d.camera_set(Vector3(-4, 0, 1), 43.0)
	await d.take("capture_sample")
	await d.camera_to(Vector3(5, 0, 5), 52.0, 5.0)
	await d.secs(1.0)
	d.show_pointer(Vector2(620, 330))
	await d.move(Vector2(826, 505), 1.2)
	await d.secs(0.8)
	d.hide_pointer()
	await d.camera_to(Vector3(-10, 0, 2), 41.0, 5.0)
	await d.secs(1.0)
	d.cut(false)
