extends RefCounted

## Wind down the real game with a live scene tree. Final work on the audio
## callback may take longer than a headless test's last simulation frames.
static func release(tree: SceneTree, game: Node) -> void:
	tree.root.disable_3d = true
	# As in qa_net_1023, retire any world being built during the last
	# open panel. The background gate normally pauses during interaction.
	if game.has_method("release_inactive_scene"):
		game.release_inactive_scene()
		if not game.prewarm_name.is_empty():
			game.prewarm_stage.background_gate = Callable()
			await game.prewarm_finished
		game.drain_retired_scenes(true)
	game.queue_free()
	for tick in 8:
		await tree.process_frame
	await release_audio(tree)

static func release_audio(tree: SceneTree) -> void:
	var sound := tree.root.get_node_or_null("Sound")
	if sound != null:
		sound.queue_free()
		var drain_until := Time.get_ticks_msec() + 300
		while Time.get_ticks_msec() < drain_until:
			await tree.process_frame
