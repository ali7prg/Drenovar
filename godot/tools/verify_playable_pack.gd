extends SceneTree

# Verify the exported entry, not just a manually instantiated game behind a lab
# export override. No account credentials and no requests to the shared server.
func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var failures: Array[String] = []
	var entry: String = ProjectSettings.get_setting_with_override("application/run/main_scene")
	if OS.has_feature("combat_lab") or entry != "res://main.tscn":
		failures.append("export must open the interactive game")
	# Check the two contracts with the packaged math before creating any
	# scene, texture or worker that can retain a reference to the terrain.
	var profile = load("res://src/map_profile.gd")
	var landscape = load("res://src/landscape.gd")
	for version in ["1035","1036"]:
		if not profile.configure(version):
			failures.append("map profile missing " + version)
		verify_map(landscape, version, failures)
	var game = load(entry).instantiate()
	root.add_child(game)
	var deadline := Time.get_ticks_msec() + 90000
	while game.scene_loading or not is_instance_valid(game.stage):
		if Time.get_ticks_msec() > deadline:
			push_error("playable city boot timeout")
			quit(1)
			return
		await process_frame
	if game.endpoint != "https://drenovar-game.ali069587.workers.dev": failures.append("unexpected game server")
	if game.api.requests_total != 0: failures.append("fresh install must wait for account confirmation")
	# Build 1032: a fresh install opens in English (the default; «Language · Язык» in the menu switches it),
	# with the English table and the story layer's Russian table packed.
	var Lang = load("res://src/i18n/loc.gd")
	if Lang.language != "en": failures.append("a fresh install must start in English")
	if Lang.table.size() < 2000 or Lang.ru_table.is_empty() or Lang.patterns.is_empty(): failures.append("language tables missing from the pack")
	var accounts = game.get("account_flow")
	var mobile_accounts := OS.has_feature("mobile_accounts") or OS.get_environment("DRENOVAR_MOBILE_ACCOUNTS") == "1"
	if "--verify-mobile-accounts" in OS.get_cmdline_user_args() and not OS.has_feature("mobile_accounts"):
		failures.append("iOS export lost the native account feature")
	if mobile_accounts and (accounts == null or game.get("pc_profile") != null):
		failures.append("mobile export must have profiles without desktop controls")
	if str(ProjectSettings.get_setting("application/config/build_number")) != "1036":
		failures.append("wrong desktop build")
	if mobile_accounts and game.display_build() != "1036.13":
		failures.append("wrong iPhone package revision")
	if profile.legacy:
		failures.append("production must start directly on map 1036")
	if accounts != null:
		# Native account builds: a fresh install plays the intro first (its loading, then the story) with
		# «Skip intro» and «Played before? Sign in»; the save window follows it. No device key exists and
		# nothing reaches the server before a choice.
		var first_deadline := Time.get_ticks_msec() + 60000
		while not game.launch_done and Time.get_ticks_msec() < first_deadline:
			await process_frame
		await process_frame
		if not accounts.first_launch: failures.append("a fresh native install must start as a first launch")
		if not str(game.session).is_empty(): failures.append("a device key exists before the account choice")
		if root.find_child("FirstLaunchIntro", true, false) == null and game.story_flow.intro == null: failures.append("the intro must open a fresh native install")
		if game.api.requests_total != 0: failures.append("the first launch must send nothing before the choice")
		if root.find_child("AlreadyPlayed", true, false) == null: failures.append("«Played before? Sign in» must be on the first screen")
		if root.find_child("SignInGoogle", true, false) != null or root.find_child("LinkGoogle", true, false) != null: failures.append("no Google sign-in in the native build")
	elif not game.modal.visible or game.modal_title.text != Lang.t("Аккаунт"): failures.append("account entry missing")
	if not is_instance_valid(game.stage.combat_view): failures.append("combat presentation missing from main game")
	# Build 1021: data read at run time by the march lanes and the town plan.
	for data_file in ["res://assets/environment/scenery-footprints.json", "res://assets/city/town_lots.json"]:
		if not FileAccess.file_exists(data_file): failures.append("missing " + data_file)
	if load("res://src/march_lanes.gd").footprint_table().size() < 70: failures.append("scenery footprints not loaded")
	# Check the imported files through the release remaps, not the source tree.
	for name in ["evergreen", "oak", "leafy"]:
		var tree := load("res://assets/trees/owner/owner_%s.glb" % name) as PackedScene
		if tree == null:
			failures.append("missing owner tree " + name)
			continue
		var instance := tree.instantiate()
		if instance.find_children("*", "MeshInstance3D", true, false).is_empty():
			failures.append("empty owner tree " + name)
		instance.free()
	for species in ["tenerys", "kamneklyk", "velkor", "kornelom"]:
		for asset in ["beast", "head", "scene"]:
			if not load("res://assets/ui/creatures/%s_%s.webp" % [species, asset]) is Texture2D:
				failures.append("missing creature art %s/%s" % [species, asset])
		for cue in ["attack", "roar", "death"]:
			var audio := load("res://assets/audio/sfx/creature/%s/%s_0.ogg" % [species, cue]) as AudioStream
			if audio == null or audio.get_length() <= 0.0:
				failures.append("missing voice %s/%s" % [species, cue])
	for shader in ["forest_rescue/world/forest_surface", "forest_rescue/world/forest_ground", "forest_rescue/world/forest_water", "forest", "water", "world_road", "biome", "forest_rescue/world/forest_fog", "fog/world_edge", "trees/owner_tree", "trees/owner_tree_card", "river/river_water", "fx_impact"]:
		if not load("res://src/%s.gdshader" % shader) is Shader:
			failures.append("missing shader " + shader)
	for family in ["ashlar","forge","lime","linen","loam","oak","shakes","slate","sward","thatch","tile"]:
		for kind in ["albedo","normal","orm"]:
			var surface_path := "res://assets/city/surfaces/%s-%s.png" % [family, kind]
			if not load(surface_path) is Texture2D:
				failures.append("missing material " + surface_path)
	var models := 0
	var architecture := 0
	for id in game.data.unitModels:
		for role in (["field"] if id == "SIEGE-RAM-01" else ["preview", "field"]):
			var model = load(game.data.unitModels[id][role]).instantiate()
			if id != "SIEGE-RAM-01":
				var players: Array = model.find_children("*", "AnimationPlayer", true, false)
				if players.is_empty() or not players[0].has_animation("Death"): failures.append(id + " " + role)
			models += 1
			model.free()
	for type in game.data.levelModels:
		for level in range(6, 12):
			var packed = load(str(game.data.levelModels[type].get(str(level), {}).get("path", ""))) as PackedScene
			if packed == null:
				failures.append("missing building %s/%s" % [type, level])
				continue
			var model = packed.instantiate()
			if model.find_children("*", "MeshInstance3D", true, false).is_empty(): failures.append("empty building %s/%s" % [type, level])
			else: architecture += 1
			model.free()
	await game.show_scene("world")
	if not game.stage.has_node("WorldEdgeClouds"): failures.append("world edge not instantiated")
	if game.map_name != "world" or not is_instance_valid(game.stage.combat_view): failures.append("world combat presentation missing")
	game.stage.target = Vector3(-9.7, 6.2, 82.7)
	game.stage.zoom = 22.5
	game.stage.update_camera(0, true)
	var patch_trees := 0
	var species := {}
	for batch in game.stage.render_batches:
		var layer: Dictionary = batch.layer
		if not layer.get("tree", false) or layer.get("town", false):
			continue
		if not layer.has("owner_tree"):
			failures.append("legacy world tree")
			continue
		if not layer.get("far", false):
			if layer.get("resource", false):
				patch_trees += int(batch.total)
			if batch.get("near_trees", []).size() != 2:
				failures.append("missing high detail tree batches")
			elif batch.node.visible:
				var expected := [0, 0, 0]
				for cell in batch.mask.size():
					var tier := int(batch.mask[cell]) - 1
					if tier >= 0:
						expected[tier] += int(batch.clusters[cell].size() / 12)
				if expected != [batch.visible, batch.near_trees[0].visible, batch.near_trees[1].visible]:
					failures.append("tree instances lost or duplicated between detail levels")
			var kind := int(layer.owner_tree)
			species[kind] = true
			var trees = game.stage.OwnerTrees
			if layer.get("tree_meshes", []) != trees.lods(kind) or batch.node.material_override != trees.lit_material(kind):
				failures.append("mismatched tree mesh or palette")
	if patch_trees == 0:
		failures.append("missing timber site trees")
	print("World timber site trees=", patch_trees)
	if species.size() != 3:
		failures.append("expected all three settlement tree species on world map")
	await game.show_scene("city")
	# Build 1022: five-unit roster (ENG-01, 02, 03, 04, 06) x preview+field, plus the siege ram field model.
	if models != 11 or architecture != 162: failures.append("model coverage changed")
	for kept in ["ENG-01", "ENG-02", "ENG-03", "ENG-04", "ENG-06"]:
		if not game.data.unitModels.has(kept): failures.append("missing unit model " + kept)
	# Native account builds run the intro on a local town before signing in.
	if accounts != null:
		await verify_forest(game, failures)
		print("Packed forest state=", game.stage.forest_attach_state, " requests=", game.api.requests_total)
		await verify_native_entry(game, failures)
	if game.api.requests_total != 0: failures.append("first launch sent a request before account choice")
	game.queue_free()
	for i in 35:
		await process_frame
	# The autoload outlives the game. Stop it before shutting down
	# the dummy mixer so that it releases the active Ogg streams.
	var sound := root.get_node_or_null("Sound")
	if sound != null:
		sound.queue_free()
	await create_timer(0.25).timeout
	if is_instance_valid(game): failures.append("game scene was not freed")
	print(JSON.stringify({"entry":entry,"build":ProjectSettings.get_setting("application/config/build_number"),"models_loaded":models,"architecture":architecture,"failures":failures,"scope":"Linux host, exported pack, no device acceptance"}))
	quit(0 if failures.is_empty() else 1)


func verify_forest(game, failures: Array[String]) -> void:
	# The forest scripts compile off-thread. At a fresh account prompt we
	# can reach this point before even the HUD has finished compiling.
	# Exercise the packed fonts and controls before tearing the game down.
	var forest_deadline := Time.get_ticks_msec() + 90000
	while not is_instance_valid(game.forest_game) and Time.get_ticks_msec() < forest_deadline:
		await process_frame
	if not is_instance_valid(game.forest_game):
		failures.append("forest startup timed out")
	else:
		var hud: Node = game.forest_game.hud
		if not is_instance_valid(hud) or not hud.is_inside_tree() or not hud.has_method("build_toasts") \
				or not hud.find_child("LockedCta", true, false) is Button \
				or not hud.find_child("TargetArrow", true, false) is Control:
			failures.append("forest HUD absent from exported game")
		if not await game.forest_game.ensure_world(120000) or game.stage.forest_attach_state != "attached":
			failures.append("packed forest world failed to attach")
		else:
			var fog = game.stage.forest_world.fog
			var limit := Time.get_ticks_msec() + 45000
			while fog.target_pending() and Time.get_ticks_msec() < limit:
				await process_frame
			if fog.target_pending():
				failures.append("forest fog did not finish")
	await create_timer(0.75).timeout


# Exercise the actual buttons with the production endpoint configured. No code is sent.
func verify_native_entry(game, failures: Array[String]) -> void:
	var played := root.find_child("AlreadyPlayed", true, false) as Button
	if played == null:
		failures.append("returning-player action vanished during startup")
		return
	played.pressed.emit()
	await process_frame
	await process_frame
	var body: Control = game.modal_body
	if not body.find_child("EmailField", true, false) is LineEdit or not body.find_child("SendCode", true, false) is Button:
		failures.append("returning players must reach email sign-in")
	for node in body.find_children("*", "", true, false):
		if (node is Button or node is Label) and "chatgpt" in str(node.text).to_lower():
			failures.append("legacy provider in native sign-in")
	# On a clean mobile launch there is no implicit browser sign-in. The optional
	# recovery entry must stay local until the owner deliberately goes to Safari.
	var recovery := body.find_child("LegacyRecovery", true, false) as Button
	if recovery == null or not recovery.is_visible_in_tree():
		failures.append("missing optional town recovery")
		return
	recovery.pressed.emit()
	await process_frame
	var start := body.find_child("LegacyStart", true, false) as Button
	if start == null:
		failures.append("missing recovery confirmation")
		return
	start.pressed.emit()
	var limit := Time.get_ticks_msec() + 6000
	while game.account_flow.signing and Time.get_ticks_msec() < limit:
		await process_frame
	var pending: Dictionary = game.account_flow.pending_recovery()
	var plate = body.find_child("LoginCode", true, false)
	var cancel := body.find_child("LegacyCancel", true, false) as Button
	if pending.is_empty() or plate == null or cancel == null or not body.find_child("LegacyCheck", true, false) is Button or not body.find_child("LegacyBrowser", true, false) is Button:
		failures.append("recovery controls missing")
		return
	if plate.code != str(pending.proof).sha256_text().left(8).to_upper() or game.api.requests_total != 0 or game.old_api.requests_total != 0 or not game.account_flow.vault.profiles().is_empty():
		failures.append("unexpected approval code, profile or remote login")
	cancel.pressed.emit()
	while game.account_flow.signing and Time.get_ticks_msec() < limit:
		await process_frame
	if not game.account_flow.pending_recovery().is_empty() or not game.account_flow.vault.active().is_empty():
		failures.append("cancelling legacy recovery left a pending login or switched accounts")
	var pair := body.find_child("EnterPair", true, false) as Button
	if pair == null:
		failures.append("missing previous-installation transfer")
		return
	pair.pressed.emit()
	await process_frame
	await process_frame
	var field := body.find_child("PairInput", true, false) as LineEdit
	var accept := body.find_child("PairAccept", true, false) as Button
	if field == null or accept == null:
		failures.append("connection code controls missing")
		return
	field.text = "123456"
	accept.pressed.emit()
	await process_frame
	if game.api.requests_total != 0 or str(game.session) != "":
		failures.append("invalid device code must not send a request or create a profile")
	print("Native sign-in checked, email and transfer, desktop controls=", game.pc_profile != null)

func verify_map(landscape, version: String, failures: Array[String]) -> void:
	var fixture := "map-1035-compat.json" if version == "1035" else "../project/tests/river_1035/server_river.json"
	var path: String = get_script().resource_path.get_base_dir().path_join(fixture)
	var ref = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not ref is Dictionary or ref.ground.size() != 2079:
		failures.append("missing map fixture " + version)
		return
	var level := float(ref.level if version == "1035" else ref.waterLevel)
	var heights := 0
	var water := 0
	for row in ref.ground:
		var height: float = landscape.raw_height_for_lots(row[0], row[1], [])
		if not is_finite(height) or absf(height - float(row[2])) > 0.00001:
			heights += 1
		if (height < level) != (float(row[2]) < level):
			water += 1
	print("MAP_",version," points=2079 height_mismatch=",heights," water_mismatch=",water)
	if heights != 0 or water != 0:
		failures.append("terrain mismatch " + version)
