extends RefCounted

# 1035 changed the world inputs (beast clearings, tree models, camera height).
# Give the frozen 0.5.3 and 0.5.9 renderers those same inputs. Each still builds
# its own cells, selects LODs, culls and uploads the visible transforms.
const BeastGlades = preload("res://src/beasts/beast_glades.gd")
const MarchLanes = preload("res://src/march_lanes.gd")
const OwnerTrees = preload("res://src/trees/owner_trees.gd")

static func setup(stage: Node3D, data: Dictionary) -> void:
	var fixture := data.duplicate()
	var scenery: Array = []
	var trees: Array = []
	var lanes := MarchLanes.world_table()
	for item: Dictionary in data.environment:
		if BeastGlades.world_covers(item, data.environmentModels[item.id], lanes):
			continue
		if OwnerTrees.WORLD_TREES.has(item.id):
			trees.append(item)
		else:
			scenery.append(item)
	fixture.environment = scenery
	await stage.setup(fixture, data.demo, "world", {})
	var first_tree: int = stage.render_batches.size()
	OwnerTrees.batch_world_trees(stage, stage.scenery, trees, data.environmentModels, stage.WORLD_CAMERA_TILT)
	# The live renderer emits these batches first. Preserve the order within each group.
	var batches: Array = stage.render_batches
	stage.render_batches.assign(batches.slice(first_tree) + batches.slice(0, first_tree))

static func cull_at(reference: Node3D, current: Node3D) -> void:
	reference.camera_target = current.camera_target
	reference.camera_zoom = current.camera_zoom
	reference.camera_yaw = current.camera_yaw
	reference.camera.transform = current.camera.transform
	reference.update_visible_batches()
