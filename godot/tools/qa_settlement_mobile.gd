extends "qa_settlement_views.gd"
## Run from a disposable profile, in the editor build after import:
## XDG_DATA_HOME=$(mktemp -d) godot --headless --rendering-method mobile --path godot/project \
##     -s ../tools/qa_settlement_mobile.gd -- --out=/tmp/drenovar-mobile --mobile-defaults --round-trip
## The dummy renderer checks resource selection, scene and viewport state. It cannot report
## device FPS or GPU memory, and OS.has_feature("mobile") is false on a Linux host.
const Graphics = preload("res://src/pc/pc_graphics.gd")
const Canopy = preload("res://src/forest_rescue/world/forest_canopy.gd")
const Impostors = preload("res://src/forest_rescue/world/forest_impostors.gd")
const SHADOW := "rendering/lights_and_shadows/"
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		push_error(message)

func exercise() -> void:
	result_code = 1
	if game.pc_profile != null or RenderingServer.get_current_rendering_method() != "mobile":
		push_error("Unset DRENOVAR_PC and use --rendering-method mobile")
		result_code = 2
		return
	root.size = Vector2i(1366, 630)
	report = {"seed": SEED, "os": OS.get_name(), "mobile": OS.has_feature("mobile"),
		"method": RenderingServer.get_current_rendering_method(), "display": DisplayServer.get_name(),
		"viewport": str(root.size), "atlas": Impostors.source, "views": {},
		"mobile_shadow_override": options.has("mobile-defaults") and not OS.has_feature("mobile")}
	var initial := [game.power_saving, game.reduced_motion, game.map_brightness]
	# Exercise the actual single-scene path even on a Linux test host.
	game.single_scene = true
	check(not game.two_scenes_fit(), "Phone path kept a second scene")
	check_profile()
	for level in [1, 2, 3, 0, 4, 5]:
		prepare(level)
		root.disable_3d = true
		await settle()
		overview(level)
		var bits := Fog.count_bits(world.displayed_bits)
		var row := canopy_counts()
		row.bits = bits
		row.valley = world.fog.valley_open()
		row.houses = 0
		for marker in stage.place_markers:
			row.houses += int(marker.kind == "building")
		report.views[str(level)] = row
		check(row.houses == 27 and stage.walls.visible, "Lost plots or walls at %d" % level)
		check(row.valley == (level >= 4), "Valley did not follow explored state at %d" % level)
		check((bits > 784 and bits < 3136) if level == 0 else bits == (3136 if level >= 4 else 784),
			"Unexpected exploration projection at %d" % level)
		check(row.shadow_batches > 0 and row.tree_cards > 0, "No tree cards or casters at %d" % level)
		check(row.lod[0] + row.lod[1] == 0, "High-detail forest left at overview zoom")
		check(world.canopy.lod_bias == 1.0, "PC forest bias leaked into the mobile scene")
		check(Impostors.source == "shipped", "The phone would need a cold atlas bake")
		check(stage.town.wear_texture.get_size() == stage.town.mask_texture.get_size(), "Street atlas sizes differ")
	report.street_mask = str(stage.town.mask_texture.get_size())
	check_lod()
	await check_settings()
	if options.has("round-trip"):
		await check_switch()
	game.set_power_saving(initial[0])
	game.set_reduced_motion(initial[1])
	game.preview_map_brightness(initial[2])
	game.save_map_brightness()
	report.checks = checks
	report.failures = failures
	save_json("mobile", report)
	print("QA_SETTLEMENT_MOBILE ", checks, " checks, failures=", failures)
	result_code = 0 if failures.is_empty() else 1

func settle() -> void:
	await settle_projection()
	for i in 900:
		if not world.fog.target_pending():
			world.fog.finish_now()
			return
		await process_frame
	check(false, "Fog update did not finish")

func check_profile() -> void:
	var size: int = ProjectSettings.get_setting(SHADOW + "directional_shadow/size.mobile")
	var quality: int = ProjectSettings.get_setting(SHADOW + "directional_shadow/soft_shadow_filter_quality.mobile")
	var spot: int = ProjectSettings.get_setting(SHADOW + "positional_shadow/soft_shadow_filter_quality.mobile")
	var driver: String = ProjectSettings.get_setting("rendering/rendering_device/driver.ios")
	var env: Environment = stage.camera.environment
	var sun: Array = stage.get_children().filter(func(child): return child is DirectionalLight3D)
	check(sun.size() == 1 and sun[0].shadow_enabled, "Single settlement sun missing")
	if not sun.is_empty():
		check(sun[0].directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL,
			"Settlement switched to multiple shadow passes")
		report.sun = {"energy": sun[0].light_energy, "ambient": env.ambient_light_energy,
			"distance": sun[0].directional_shadow_max_distance, "angles": str(sun[0].rotation_degrees),
			"exposure": stage.daylight_exposure, "fog_density": env.fog_density}
	report.profile = {"ios_driver": driver, "mobile_atlas": size, "mobile_directional_quality": quality,
		"mobile_positional_quality": spot, "host_atlas_setting": ProjectSettings.get_setting_with_override(
		SHADOW + "directional_shadow/size"), "msaa": root.msaa_3d, "screen_aa": root.screen_space_aa,
		"anisotropy": root.anisotropic_filtering_level, "lod": root.mesh_lod_threshold}
	check(driver == "metal" and ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile") == "mobile",
		"iOS renderer override changed")
	check(size == 2048 and quality == RenderingServer.SHADOW_QUALITY_HARD and spot == quality,
		"Phone shadow budget changed")
	check(not Graphics.active and not Graphics.ambient_occlusion and not env.ssao_enabled, "Unexpected PC passes")
	check(Graphics.detail_reach == 1.0 and Graphics.creature_lod_scale == 1.0, "PC detail reach on phone")
	check(root.msaa_3d == Viewport.MSAA_2X and root.screen_space_aa == Viewport.SCREEN_SPACE_AA_DISABLED,
		"Phone anti-aliasing profile changed")
	check(root.anisotropic_filtering_level == Viewport.ANISOTROPY_4X and root.mesh_lod_threshold == 1.0,
		"Filtering or mesh LOD is not using phone defaults")
	check(Fog.quality_level() == 1, "PC fallback changed mobile cloud detail")

func canopy_counts() -> Dictionary:
	var row := {"trees": 0, "tree_cards": 0, "shadow_batches": 0, "capacity_bytes": 0, "uploads": 0}
	for layer in [world.canopy, world.outer_groves]:
		if not is_instance_valid(layer) or not layer.is_visible_in_tree():
			continue
		row.uploads += layer.uploads
		for key: Vector2i in layer.nodes:
			var batch: MultiMeshInstance3D = layer.nodes[key]
			row.capacity_bytes += batch.multimesh.instance_count * Canopy.STRIDE * 4
			if not batch.visible:
				continue
			row.shadow_batches += int(batch.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
			if key == Canopy.IMPOSTOR_KEY:
				row.tree_cards += batch.multimesh.visible_instance_count
			elif layer.meshes[key.x].kind != Canopy.KIND_TREE:
				continue
			row.trees += batch.multimesh.visible_instance_count
	var stats: Dictionary = world.last_cull
	row.lod = [stats.lod0, stats.lod1, stats.lod2]
	row.batches = stats.batches
	row.triangles_est = stats.tris_est
	row.static_bytes = OS.get_static_memory_usage()
	return row

func check_lod() -> void:
	var far := canopy_counts()
	if not world.impostors.available:
		check(false, "Missing atlas in shipped assets")
		return
	# The pack ships the atlas. If a corrupted/missing atlas cannot be regenerated,
	# the same visible trees must still have valid 3D LOD2 geometry.
	world.impostors.available = false
	world.on_camera_changed()
	var fallback := canopy_counts()
	world.impostors.available = true
	world.on_camera_changed()
	var restored := canopy_counts()
	check(fallback.trees == far.trees and fallback.tree_cards == 0, "Missing or doubled fallback trees")
	check(fallback.triangles_est > far.triangles_est, "No geometry reduction from tree atlas")
	check(restored.trees == far.trees and restored.tree_cards == far.tree_cards, "Failed to return to atlas")
	world.on_camera_changed()
	check(canopy_counts().uploads == restored.uploads, "Static overview uploaded new vegetation buffers")
	report.fallback = fallback
	report.restore = restored
	var route_samples := []
	for stop in [Vector3(-5, 0, -5), Atlas.BRIDGE_CENTER, Vector3(Water.POND_CENTER.x, 5, Water.POND_CENTER.y)]:
		for zoom in [64, 24]:
			pose(stop, zoom)
			var sample := canopy_counts()
			sample.zoom = zoom
			sample.target = str(stop)
			route_samples.append(sample)
			world.on_camera_changed()
			check(canopy_counts().uploads == sample.uploads, "Idle tree buffer change at %s/%d" % [stop, zoom])
	report.route = route_samples
	overview(5)

func check_settings() -> void:
	var deck: Environment = stage.camera.environment
	var multiplier: float = stage.daylight_exposure
	var steps := []
	for key in [-1, 50, 101, 67]:
		game.preview_map_brightness(key)
		game.save_map_brightness()
		var step := clampi(key, 0, 100)
		check(is_equal_approx(deck.tonemap_exposure, multiplier * pow(2.0, (step - 50) * 0.017)),
			"Brightness did not apply to the map at %d" % key)
		steps.append([step, deck.tonemap_exposure])
	report.exposure_steps = steps
	var normal_cap: int = game.PHONE_MAX_FPS if OS.has_feature("mobile") else 0
	report.power = []
	for enabled in [true, false, true]:
		game.set_power_saving(enabled)
		game.set_reduced_motion(enabled)
		await frames(2)
		report.power.append({"on": enabled, "scale": root.scaling_3d_scale, "fps_cap": Engine.max_fps})
		check(Engine.max_fps == (30 if enabled else normal_cap), "Frame cap mismatch")
		check(is_equal_approx(root.scaling_3d_scale, 0.75 if enabled else 1.0), "3D resolution mismatch")
		check(root.size == Vector2i(1366, 630), "Battery saver resized the HUD")
		check(world.reduced_motion == enabled and world.fog.reduced_motion == enabled, "Forest motion out of sync")
		var saved := ConfigFile.new()
		check(saved.load(game.HUD_STATE_PATH) == OK and saved.get_value("settings", "power_saving") == enabled
			and saved.get_value("settings", "reduced_motion") == enabled
			and saved.get_value("settings", "map_brightness") == 67, "HUD settings were not saved")
		check(saved.load(game.forest_game.SETTINGS_PATH) == OK and saved.get_value("presentation", "reduced_motion") == enabled,
			"Forest motion setting was not saved")
		check(not FileAccess.file_exists(Graphics.SETTINGS_PATH), "Phone created a PC display profile")

func check_switch() -> void:
	var previous: WeakRef = weakref(stage)
	var before: Array = game.state.city.buildings.duplicate(true)
	var fog_before: PackedByteArray = world.displayed_bits.duplicate()
	await game.open_world_map()
	check(game.map_name == "world" and game.scene_cache.size() == 1, "City not released on world entry")
	check(previous.get_ref() == null, "City still retained")
	previous = weakref(game.stage)
	await game.show_scene("city")
	stage = game.stage
	game.forest_game.track_stage()
	await game.forest_game.ensure_world(120000)
	world = stage.forest_world
	await settle()
	check(previous.get_ref() == null and game.scene_cache.size() == 1, "World not released on city reentry")
	check(world.displayed_bits == fog_before, "Exploration changed while switching maps")
	check(game.state.city.buildings == before, "Store changed while switching maps")
	check(world.reduced_motion and game.power_saving and is_equal_approx(root.scaling_3d_scale, 0.75),
		"Energy or motion setting was lost on city reentry")
	check(is_equal_approx(stage.camera.environment.tonemap_exposure, stage.daylight_exposure * pow(2.0, 0.289)),
		"Brightness setting was lost on city reentry")
	overview(5)
	report.reload = canopy_counts()
