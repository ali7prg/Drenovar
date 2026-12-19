extends "res://qa_townsfolk.gd"

## Additional offline coverage for the standard growing demo town. Run alongside qa_townsfolk.gd:
## godot --headless --path godot/project -s ../tools/qa_townsfolk_access.gd
## A connected graph can still have omitted a door altogether. Start from the
## fixture's lots and walk both directions on each pair of real door nodes.
const LOTS := [4, 4, 8, 8, 14]

func run() -> void:
	root.size = Vector2i(1366, 630)
	game = load("res://main.tscn").instantiate()
	game.endpoint = "http://127.0.0.1:9"
	root.add_child(game)
	while game.scene_loading or not is_instance_valid(game.stage):
		await process_frame
	game.loopback = true
	game.player_id = "qa-townsfolk"
	# main.gd's _ready runs its smoke test at its end when `smoke` is set: only after it.
	var settle := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < settle:
		await process_frame
	game.smoke = true
	stage = game.stage
	# The townsfolk script loads on a worker after the launch (landscape.attach_townsfolk).
	while not stage.attach_townsfolk():
		await process_frame
	tf = stage.townsfolk
	for hall in range(1, 6):
		await town(hall)
		# As in the movement scenario, let ActorRig collect background
		# model loads before the next town replaces the current people.
		tf.simulate_all = true
		var loaded: bool = await wait_ready(60.0)
		tf.simulate_all = false
		check(loaded, "hall %d: models not loaded in 60 s" % hall)
		await build_solids()
		build_ground()
		access(hall)
	solids.free()
	await preload("../project/qa_scene_shutdown.gd").release(self, game)
	print("QA_TOWNSFOLK_ACCESS checks=%d failures=%d" % [checks, failures])
	quit(0 if failures == 0 else 1)

func access(hall: int) -> void:
	var label := "hall %d" % hall
	var count: int = tf.plan.lots.size()
	check(not tf.building and tf.hall_level == hall and count == LOTS[hall - 1], "%s: stale town or unfinished plan" % label)
	network_checks(label)
	var seen := {}
	for i in count:
		var lot: Dictionary = tf.plan.lots[i]
		var name := "%s %s (%s)" % [label, lot.id, lot.type]
		check(tf.door_node.has(i), "%s: omitted door" % name)
		if not tf.door_node.has(i):
			continue
		var n: int = tf.door_node[i]
		var at: Vector2 = tf.g_nodes[n]
		check(tf.door_lot.get(n, -1) == i and tf.door_stop[i].distance_to(at) < 0.08, "%s: mismatched door" % name)
		check(not tf.g_edges[n].is_empty() and tf.walkable(at), "%s: inaccessible stop at %s" % [name, at])
		seen[at] = true
	var directions := 0
	for i: int in tf.door_node:
		var a: int = tf.door_node[i]
		for j: int in tf.door_node:
			if i == j:
				continue
			var b: int = tf.door_node[j]
			var route: PackedInt32Array = tf.route(a, b)
			var line := walk(route, a, b)
			check(line.size() > 1, "%s: no clear route %s -> %s" % [label, tf.plan.lots[i].id, tf.plan.lots[j].id])
			if line.size() < 2:
				continue
			directions += 1
			for k in range(1, line.size()):
				var steps := maxi(1, ceili(line[k - 1].distance_to(line[k]) / 0.2))
				for s in steps:
					seen[line[k - 1].lerp(line[k], float(s) / steps)] = true
	check(directions == count * (count - 1), "%s: incomplete directed routes" % label)
	var hits := []
	var bad_ground := []
	var skipped := 0
	for at: Vector2 in seen:
		var y: float = tf.ground_y(at.x, at.y)
		var ground := drawn_ground(at.x, at.y, y)
		if inside_building(Vector3(at.x, y, at.y)):
			hits.append([at, last_hit])
		if in_footprint_off_street(at) or stage.sample_city(at.x, at.y) < -0.25 or nearest_trunk(at) < 0.9:
			hits.append([at, "footprint, water or tree"])
		if stage.walls.visible and not stage.walls.inside(at.x, at.y, 0.5):
			hits.append([at, "wall"])
		for rect: Rect2 in tf.blocked_rects:
			if rect.has_point(at):
				hits.append([at, "restricted area"])
		if is_nan(ground):
			skipped += 1 # Frayed mask edge, as in qa_townsfolk.
		if not is_finite(y) or (not is_nan(ground) and absf(y - ground) >= 0.05):
			bad_ground.append([at, y, ground])
	check(hits.is_empty(), "%s: %d blocked samples %s" % [label, hits.size(), hits.slice(0, 3)])
	check(bad_ground.is_empty(), "%s: %d ground errors %s" % [label, bad_ground.size(), bad_ground.slice(0, 3)])
	print("%s: doors=%d/%d directions=%d samples=%d frayed=%d" % [label, tf.door_node.size(), count, directions, seen.size(), skipped])

# A right-hand walking line between the two threshold centres. The same
# offset and rounding fallbacks as a normal walk without a slot lead.
func walk(nodes: PackedInt32Array, a: int, b: int) -> PackedVector2Array:
	if nodes.size() < 2 or nodes[0] != a or nodes[-1] != b:
		return PackedVector2Array()
	for option: Vector2 in [Vector2(0.8, 0.8), Vector2(0.4, 0.8), Vector2(0, 0.8),
			Vector2(0.8, 0.3), Vector2(0, 0.3), Vector2(0, 0.12), Vector2.ZERO]:
		var line: PackedVector2Array = tf.walk_line(nodes, option.x, tf.g_nodes[a], tf.g_nodes[b],
			option.y > 0.0, Vector2.INF, Vector2.INF, option.y)
		if (option.y <= 0.12 or tf.smooth(line)) and tf.line_clear(line):
			return line
	return PackedVector2Array()
