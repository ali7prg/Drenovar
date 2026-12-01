extends Node
## Forest of the Lost shots from the build's own forest states (res://data/forest_rescue/game/fixtures,
## shipped in DRENOVAR.pck): the game is offline (unreachable loopback endpoint), accepts a saved
## adventure state and presents it with its own world, actors, clips, telegraphs and effects. The
## forest clock (client.manual_clock_ms, a hook the build has for frame-exact movies) is driven per frame.
const FIXTURES := "res://data/forest_rescue/game/fixtures/"
var d: Node
var game: Node
var forest: Node
var dry := false

class StubHost extends Node:
	var main: Node
	var busy := false
	var replies: Array = []
	func request(_path: String, _payload: Variant = null, _key := "") -> Dictionary:
		return replies.pop_front() if not replies.is_empty() else {"error": "offline"}
	func accept(response: Dictionary) -> void:
		main.accept(response)
	func poll_account_state() -> void:
		pass

var stub: StubHost

func _init(director: Node) -> void:
	d = director
	game = director.game
	dry = director.args.has("dry")

func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + name + ".json"))

func rec(take: String, seconds: float, per_frame := Callable()) -> void:
	var n := int(round(seconds * d.FPS))
	if dry:
		await d.snapshot(take + "_a")
		for i in n:
			if per_frame.is_valid():
				per_frame.call(float(i) / n)
			await d.frames(1)
			if i == n / 2:
				await d.snapshot(take + "_b")
		await d.snapshot(take + "_c")
		return
	await d.rec_on(take)
	for i in n:
		if per_frame.is_valid():
			per_frame.call(float(i) / n)
		await d.frames(1)
	d.rec_off()

func setup(first_state: Dictionary) -> void:
	if forest != null:
		return
	# The forest layer exists once the game is given an adventure (main.gd creates forest_game then).
	d.vms = float(first_state.adventure.serverTime)
	game.virtual_ms = d.vms
	stub = StubHost.new()
	stub.main = game
	add_child(stub)
	if game.forest_game != null:
		game.forest_game.client.host = stub   # before the first state: its requests go to the stub
	game.accept(first_state)
	await d.until(func(): return game.forest_game != null, 600)
	forest = game.forest_game
	forest.client.host = stub
	d.log_line("forest game %s" % str(forest))

## Loads a shipped forest state at its own server time (the director's clock then runs from it).
func fresh(name: String) -> void:
	var state := fixture(name)
	await setup(state)
	if not forest.world_ready():
		d.log_line("forest world: building")
		var L = load("res://src/landscape.gd")
		L.launching = true
		await forest.ensure_world(3600000)
		L.launching = false
		d.log_line("forest world ready: %s" % str(forest.world_ready()))
	if d.args.has("reaccept"):
		forest.actors.on_stage_changed()
		forest.actors.first_state = true
		forest.client.adv = {}
		forest.client.primed = false
		d.vms = float(state.adventure.serverTime)
		forest.client.manual_clock_ms = d.vms
		game.virtual_ms = d.vms
		game.accept(state)
	else:
		# The state given before the world was built stays; the forest clock restarts at its time.
		d.vms = float(state.adventure.serverTime)
		forest.client.manual_clock_ms = d.vms
		game.virtual_ms = d.vms
	game.battle_results.pending.clear()
	game.result_notice.hide()
	game.close_modal()
	d.log_line("forest state %s at %d" % [name, int(d.vms)])
	await d.frames(3)

func look(target: Vector3, zoom: float) -> void:
	game.stage.target = target
	game.stage.zoom = zoom
	game.stage.update_camera(0.0, true)

## E: the first guardian fight — Tenerys at the Bone Grove cage (site 01), close.
func guardian() -> void:
	await fresh("site01_battle_active")
	d.hud(false)
	var at: Vector3 = forest.target_position("forest_rescue_v1:lf_site_01:guardian")
	if at == Vector3.INF:
		at = forest.target_position("lf_site_01")
	look(at, 26.0)
	d.vms -= 2200.0   # from just before the first blows (the fixture is 2.5 s into the fight)
	await d.frames(int(d.FPS * 0.5))
	await rec("e_guardian_tenerys", 7.0, func(k: float) -> void:
		look(at + Vector3(-1.5, 0, 1.5) * k, lerpf(26.0, 20.0, k)))

## F/G/H: the Forebear. Whole fight in two takes: awakening + phases (from 10 %), last stand + death (from 60 %).
func boss_a() -> void:
	await fresh("boss_battle_10")
	d.hud(false)
	var at: Vector3 = forest.target_position("lf_boss_ancient_maw")
	# closer than the last-stand take: the beast and the squad by its banners both in frame
	look(at + Vector3(2.2, 0, 2.2), 28.0)
	await d.frames(int(d.FPS * 0.5))
	await rec("f_boss_a", 13.0, func(k: float) -> void:
		look(at + Vector3(2.2, 0, 2.2) + Vector3(-0.8, 0, 0.6) * k, lerpf(28.0, 22.0, smoothstep(0.0, 0.7, k))))

func boss_b() -> void:
	await fresh("boss_battle_60")
	d.hud(false)
	var at: Vector3 = forest.target_position("lf_boss_ancient_maw")
	look(at + Vector3(1, 0, 3), 36.0)
	await d.frames(int(d.FPS * 0.3))
	await rec("h_boss_b", 15.0, func(k: float) -> void:
		look(at + Vector3(1, 0, 3) + Vector3(-1, 0, -1) * k, lerpf(36.0, 30.0, smoothstep(0.0, 0.5, k))))

## T4 background: the forest seen from above (the reveal glide the game plays when the forest opens).
func reveal() -> void:
	# The forest's own unlock presentation (intro_director.gd): offered, accepted, then the glide over the
	# Forest of the Lost. The world is built first with the forest clock standing still.
	d.clock_rate = 0.0
	var offer := fixture("intro_offer")
	await setup(offer)
	if not forest.world_ready():
		var L = load("res://src/landscape.gd")
		L.launching = true
		await forest.ensure_world(3600000)
		L.launching = false
	d.log_line("forest world ready: %s" % str(forest.world_ready()))
	d.hud(false)
	look(Vector3(5, 0, -4), 70.0)
	stub.replies = [fixture("intro_playing").merged({"events": [{"type": "intro_present", "seq": 9001, "revision": 1}]})]
	d.vms = float(offer.adventure.serverTime)
	forest.client.manual_clock_ms = d.vms
	d.clock_rate = 1.0
	game.accept(offer)
	await d.frames(3)
	await rec("t3_forest_reveal", 9.0)

## H, close: the Forebear's last attack, the squad's answer and its fall (from 85 % of the fight).
func boss_c() -> void:
	await fresh("boss_battle_85")
	d.hud(false)
	var at: Vector3 = forest.target_position("lf_boss_ancient_maw")
	look(at + Vector3(1.8, 0, 1.8), 23.0)
	await d.frames(int(d.FPS * 0.3))
	await rec("h_boss_c", 9.5, func(k: float) -> void:
		look(at + Vector3(1.8, 0, 1.8) + Vector3(0.6, 0, 0.6) * k, lerpf(23.0, 20.0, smoothstep(0.0, 0.8, k))))
