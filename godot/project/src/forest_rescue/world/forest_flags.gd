extends RefCounted
## Versioned feature flag for the «Лес потерянных» world layer.
##
## Resolution order (first match wins):
##   1. test override `set_override()` (QA scripts only),
##   2. command line user arg `--forest-rescue-v1=on|off` (after `--`),
##   3. user setting `[features] forest_rescue_v1` in user://drenovar-settings.cfg,
##   4. compiled default DEFAULT_ENABLED.
## OFF = rollback: landscape.gd builds the legacy city forest byte-identically and no
## ForestWorld node exists (stage.forest_world == null).

const FLAG_ID := "forest_rescue_v1"
const FLAG_VERSION := 1
const DEFAULT_ENABLED := true
const SETTINGS_PATH := "user://drenovar-settings.cfg"
const SECTION := "features"

static var _override := -1


static func enabled() -> bool:
	if _override >= 0:
		return _override == 1
	for arg in OS.get_cmdline_user_args():
		var value := ""
		if arg.begins_with("--forest-rescue-v1="):
			value = arg.trim_prefix("--forest-rescue-v1=")
		elif arg.begins_with("--forest_rescue_v1="):
			value = arg.trim_prefix("--forest_rescue_v1=")
		if value in ["off", "0", "false", "legacy"]:
			return false
		if value in ["on", "1", "true"]:
			return true
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) == OK:
		return bool(config.get_value(SECTION, FLAG_ID, DEFAULT_ENABLED))
	return DEFAULT_ENABLED


## Persist the user's choice (takes effect the next time the city scene is built).
static func set_enabled(on: bool) -> void:
	var config := ConfigFile.new()
	config.load(SETTINGS_PATH)
	config.set_value(SECTION, FLAG_ID, on)
	config.set_value(SECTION, FLAG_ID + "_version", FLAG_VERSION)
	config.save(SETTINGS_PATH)


## -1 clears, 0 forces OFF, 1 forces ON. For QA scripts only.
static func set_override(value: int) -> void:
	_override = value


# ============================================================================================
# 1022: lazy forest layers. Neither layer is compiled with main.tscn any more (each costs about 0.3 s
# of GDScript compilation, which made the 1022 launch four times slower than 1021). main.gd creates
# the game layer and ForestGame attaches the world layer only after the city is interactive and only
# when the server projects state.adventure: with the adventure off nothing below is ever loaded.
# They load one resource per frame, leaves first, so no frame carries a whole layer's compilation.
# qa_forest_world checks that each list holds every resource its script preloads (transitively).

const GAME_LAYER_SCRIPT := "res://src/forest_rescue/game/forest_game.gd"
const WORLD_LAYER_SCRIPT := "res://src/forest_rescue/world/forest_world.gd"

# Both layers use WallGuard, which needs the same terrain, trees and lanes as city marches.
# Landscape normally has these cached, but either layer must also load independently.
const SHARED_LAYER := [
	"res://src/weathered_surfaces.gd",
	"res://src/i18n/loc.gd",
	"res://src/pc/pc_graphics.gd",
	"res://src/river/river_shape.gd",
	"res://src/town_grade.gd",
	"res://src/trees/yard_rule.gd",
	"res://src/beasts/beast_glades.gd",
	"res://src/field_march/field_rules.gd",
	"res://src/trees/owner_tree.gdshader",
	"res://src/trees/owner_tree_card.gdshader",
	"res://src/trees/owner_trees.gd",
	"res://src/march_lanes.gd",
	"res://src/forest_rescue/game/wall_guard.gd",
]

static var GAME_LAYER := SHARED_LAYER + [
	"res://grave/ocelli.gdshader",
	"res://grave/mist.gdshader",
	"res://grave/halo.gdshader",
	"res://grave/root.gdshader",
	"res://grave/score.gd",
	"res://grave/anatomy.gd",
	"res://grave/atmosphere.gdshader",
	"res://grave/field_fx.gd",
	"res://src/creature_v2.gdshader",
	"res://src/creature_visuals.gd",
	"res://src/forest_rescue/game/adventure_content.gd",
	"res://src/forest_rescue/game/adventure_client.gd",
	"res://assets/ui/NotoSerif-Regular.ttf",
	# The kit's fonts, src/ui_kit.gd and src/safe_area.gd are loaded by main.gd before the
	# adventure (cached: staging them costs nothing); listed so the layer is complete on its own.
	"res://assets/ui/fonts/RuslanDisplay-Regular.ttf",
	"res://assets/ui/fonts/Philosopher-Bold.ttf",
	"res://src/ui_kit.gd",
	"res://src/safe_area.gd",
	"res://src/forest_rescue/game/hud_style.gd",
	"res://src/forest_rescue/game/hud_art.gd",
	"res://src/forest_rescue/game/adventure_hud.gd",
	"res://src/beast_card.gd",
	"res://src/forest_rescue/game/adventure_panels.gd",
	"res://src/forest_rescue/game/mechanism_ui.gd",
	"res://src/forest_rescue/game/intro_director.gd",
	"res://src/forest_rescue/world/forest_surface.gdshader",
	"res://src/forest_rescue/world/forest_wind.gdshader",
	"res://src/forest_rescue/world/forest_wind_cutout.gdshader",
	"res://src/forest_rescue/world/forest_kit.gd",
	"res://src/forest_rescue/game/actor_rig.gd",
	"res://src/forest_rescue/game/path_motion.gd",
	"res://src/forest_rescue/game/boss_telegraphs.gd",
	"res://src/forest_rescue/game/actor_director.gd",
	"res://src/forest_rescue/game/reward_fx.gd",
	"res://src/forest_rescue/game/adventure_audio.gd",
	GAME_LAYER_SCRIPT,
]

static var WORLD_LAYER := SHARED_LAYER + [
	"res://src/forest_rescue/world/forest_masks.gd",
	"res://src/forest_rescue/world/forest_atlas.gd",
	"res://src/forest_rescue/world/forest_horizon.gd",
	"res://src/forest_rescue/world/forest_terrain.gd",
	"res://src/forest_rescue/world/gate_trail.gd",
	"res://src/forest_rescue/world/forest_surface.gdshader",
	"res://src/forest_rescue/world/forest_wind.gdshader",
	"res://src/forest_rescue/world/forest_wind_cutout.gdshader",
	"res://src/forest_rescue/world/forest_kit.gd",
	"res://src/forest_rescue/world/forest_canopy.gd",
	"res://src/forest_rescue/world/forest_wind_owner.gdshader",
	"res://src/forest_rescue/world/forest_wind_under.gdshader",
	"res://src/forest_rescue/world/forest_verges.gd",
	"res://src/forest_rescue/world/forest_fog.gdshader",
	"res://src/forest_rescue/world/forest_fog.gd",
	"res://src/forest_rescue/world/forest_impostor.gdshader",
	"res://src/forest_rescue/world/forest_impostors.gd",
	"res://src/forest_rescue/world/forest_mist_crowns.gdshader",
	"res://src/forest_rescue/world/forest_mist_crowns.gd",
	"res://src/forest_rescue/world/forest_outer_groves.gd",
	"res://src/forest_rescue/world/forest_layout_rules.gd",
	"res://src/forest_rescue/world/forest_wind_fade.gdshader",
	"res://src/forest_rescue/world/forest_wind_cutout_fade.gdshader",
	"res://src/forest_rescue/world/forest_occluders.gd",
	"res://src/river/river_water.gdshader",
	"res://src/river/river_water.gd",
	"res://src/river/river_banks.gd",
	"res://src/forest_rescue/world/forest_spray.gdshader",
	"res://src/forest_rescue/world/forest_cascade.gd",
	"res://src/forest_rescue/world/forest_water.gdshader",
	"res://src/forest_rescue/world/forest_waterfall.gdshader",
	"res://src/forest_rescue/world/forest_water.gd",
	"res://src/forest_rescue/world/forest_quarry.gd",
	"res://src/forest_rescue/world/forest_landmarks.gd",
	"res://src/forest_rescue/world/forest_ground.gdshader",
	"res://src/forest_rescue/world/forest_path.gdshader",
	"res://src/forest_rescue/world/forest_river.gdshader",
	"res://src/beasts/beast_fight_fade.gd",
	WORLD_LAYER_SCRIPT,
]

static var _eager_override := -1
static var staged_last := ""   # entry probe: the resource load_staged() loaded last


## QA / capture tools only: `-- --forest-eager` (or set_eager(true)) builds both layers the 1021+forest
## way (game layer in main._ready, world layer inside the city build). Players never get it.
static func eager() -> bool:
	if _eager_override >= 0:
		return _eager_override == 1
	return "--forest-eager" in OS.get_cmdline_user_args()


static func set_eager(value: int) -> void:
	_eager_override = value


# Wake the loader even if there will be no next frame. During tree_exiting
# Godot still has the scripts needed by the compiler on the worker thread.
class PendingLoad:
	signal finished(active: bool)

	func poll(path: String) -> void:
		if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			finished.emit(true)

	func stop() -> void:
		finished.emit(false)


## Loads `paths` in order, each on a worker thread (a threaded ResourceLoader request, one at a time,
## leaves first): the main thread never compiles a forest script or parses a shader, so the city keeps
## its frame rate and the load goes on while the player touches the screen (1023). Up to 1022 each
## resource was compiled on the main thread (50–290 ms frames) and waited for an idle moment (no
## finger down, camera still, 600 ms after the last touch): a player panning the city kept the
## adventure from loading at all (the real client on staging: 90 s of panning, nothing loaded; the
## layers were ready 6 s after the finger lifted). `_gate` is no longer used.
## `layer` names the list in `progress` (done, total) for the loading indicator.
static func load_staged(paths: Array, host: Node, _gate := Callable(), layer := "") -> bool:
	var tree := host.get_tree()
	if not layer.is_empty():
		progress[layer] = Vector2i(0, paths.size())
	var done := 0
	for path in paths:
		if not ResourceLoader.has_cached(path):
			staged_last = path
			if ResourceLoader.load_threaded_request(path) == OK:
				# Each accepted request gets exactly one matching get, even when
				# two layers are waiting on the same resource during a reload.
				var active := true
				if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
					var request := PendingLoad.new()
					var poll := request.poll.bind(path)
					tree.process_frame.connect(poll)
					host.tree_exiting.connect(request.stop)
					active = await request.finished
					tree.process_frame.disconnect(poll)
					host.tree_exiting.disconnect(request.stop)
				ResourceLoader.load_threaded_get(path)
				if not active:
					return false
			else:
				load(path)
		done += 1
		if not layer.is_empty():
			progress[layer] = Vector2i(done, paths.size())
	staged_last = ""
	return true


## Per layer ("game", "world"): resources loaded / in the list, for main.gd's loading indicator.
static var progress: Dictionary = {}


## Starts the world layer's scripts on a worker as soon as the game layer starts (1023): both lists
## compile side by side instead of one after the other; attach_forest_world then finds them cached.
static func prefetch(paths: Array, host: Node) -> void:
	await load_staged(paths, host, Callable(), "world")
