extends SceneTree
## A shutdown while the townsfolk script is loading must release its worker request.
## The second half of present_workers() will never run in this case.

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var landscape = load("res://src/landscape.gd")
	var scene = landscape.new()
	# Only the loader is under test. Parent the children normally installed
	# in setup() so disposal is identical without building the whole valley.
	for node in [scene.buildings, scene.actors, scene.creatures, scene.training,
			scene.scenery, scene.city_ground_detail, scene.parade, scene.workers,
			scene.effects, scene.march_lines, scene.battle_fx, scene.combat_audio, scene.camera]:
		scene.add_child(node)
	var path: String = landscape.TOWNSFOLK_SCRIPT
	if ResourceLoader.load_threaded_request(path) != OK:
		quit(2)
		return
	scene.townsfolk_load = "loading"
	scene.free()
	if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		ResourceLoader.load_threaded_get(path)
		push_error("Pending townsfolk request survived disposal of Landscape")
		quit(1)
		return
	print("QA_TOWN_CLEANUP checks=1 failures=0")
	quit()
