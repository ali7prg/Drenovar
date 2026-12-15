extends RefCounted
## Build 1035, beasts visible in fights (task #13): beyond the glade round a lair (beast_glades.gd) a tree whose crown
## stands between the camera and a fight — a fight away from the lair line (a beast met on its way to a new lair, a
## crowd the slot solver pushed out), a tall crown just outside the glade on the camera's side — is drawn faded while
## the fight is on screen, and comes back after it: the forest layer's whole-tree occluder fade (forest_occluders.gd,
## a see-through copy of the tree, no dither, the crown never cut) gets the fight's beast and soldiers as targets.
## The 1021 forest and the world map keep their own fade round the battle focus (owner_tree.gdshader, forest.gdshader).
## Client only and cheap: the fight is the one the city's battle focus follows (landscape.gd update_battle_focus:
## the fight nearest the camera's centre), gathered when the occluders query is due (every 0.2 s), at any zoom.

const BeastGlades = preload("res://src/beasts/beast_glades.gd")

## Heights (m) the crown test keeps clear above a target's feet: a beast's back, a soldier's head.
const BEAST_HEIGHT := 3.0
const SOLDIER_HEIGHT := 2.0
## Beyond the crowd's own ground (battle_focus_core) still part of the fight: a rider's half length, the archers.
const MARGIN_M := 3.0


## Appends the fight's targets ([feet, height]) to `out` (forest_world.gd _update_occluders hook).
static func gather(stage: Node3D, out: Array) -> void:
	if not BeastGlades.enabled or stage == null or stage.get("map_name") != "city":
		return
	var radius := float(stage.get("focus_core_radius"))
	if radius <= 0.0:
		return
	var core: Vector3 = stage.get("focus_core")
	var centre := Vector2(core.x, core.z)
	var reach := radius + MARGIN_M
	var creatures: Node3D = stage.get("creatures")
	if creatures != null:
		for child in creatures.get_children():
			if child is Node3D and (child as Node3D).visible:
				var p := (child as Node3D).global_position
				if Vector2(p.x, p.z).distance_to(centre) <= MARGIN_M + 1.0:
					out.append([p, BEAST_HEIGHT])
	var actors: Node3D = stage.get("actors")
	if actors != null:
		for army in actors.get_children():
			if not (army is Node3D) or not (army as Node3D).visible:
				continue
			for unit in army.get_children():
				if unit is Node3D and (unit as Node3D).visible:
					var q := (unit as Node3D).global_position
					if Vector2(q.x, q.z).distance_to(centre) <= reach:
						out.append([q, SOLDIER_HEIGHT])
