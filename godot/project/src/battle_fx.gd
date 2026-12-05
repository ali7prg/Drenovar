class_name BattleFx
extends Node3D

# Battle presentation layer: weapon/claw sweeps, impact flashes, floating damage
# numbers, the battle area ring and the creature's badge (head, name, health).
#
# Stateless per frame: the landscape re-requests every effect from the server's
# battle timeline each frame (begin() ... requests ... finish()), so effects stay in
# step with the authoritative events, survive scene switches and never accumulate.
# Nodes come from fixed pools created once; unused ones are hidden. No particles,
# no per-frame allocation, one small shader per effect type.
#
# Build 1035 (the owner's Viking Rise reference): a creature's contact is a starburst with spikes, a
# white-hot core and sparks (burst); Tenerys rakes with crimson claw streaks (claw) and leaves scratches
# on the ground, Kornelom's slam sends a shockwave and its roots crack the earth, Velkor's antlers flash
# runes (ground, burst mode 1); the creature's badge is its head in a red-rimmed shield with its health
# and level, its red name under it and a red line to the troop it fights (bar, plate, tether); damage
# numbers are bold and outlined, pop and float up, the creature's blows orange-red, the troop's blows
# white, the killing blow and special blows bigger; the special attack's name floats up in gold (skill).

const SLASH := preload("res://src/fx_slash.gdshader")
const SPARK := preload("res://src/fx_spark.gdshader")
const DUST := preload("res://src/fx_dust.gdshader")
const RING := preload("res://src/fx_ring.gdshader")
const BAR := preload("res://src/fx_badge.gdshader")
const BURST := preload("res://src/fx_burst.gdshader")
const CLAW := preload("res://src/fx_claw.gdshader")
const GROUND := preload("res://src/fx_ground.gdshader")
const TETHER := preload("res://src/fx_tether.gdshader")
const SKILL_FONT := preload("res://assets/ui/fonts/Philosopher-Bold.ttf")
const HEADS := ["tenerys", "kamneklyk", "velkor", "kornelom"]
const POOL := {"slash": 16, "spark": 14, "dust": 12, "number": 10, "ring": 3, "bar": 3, "plate": 3,
	"burst": 8, "claw": 6, "ground": 8, "tether": 3, "skill": 2}
const LABELS := ["number", "skill"]
## Badge: height and its bottom above the anchor, shares of the viewport height (fx_badge.gdshader);
## the creature's name under it (em height, same unit).
const BADGE_HEIGHT := 0.1
const BADGE_ASPECT := 1.46
const NAME_EM := 0.03
const BADGE_LIFT := 0.034
## Damage numbers by weight: font size (design pixels at 630 high) and outline.
## 0 the troop's blow on the creature, 1 the creature's blow, 2 a special / heavy blow, 3 a killing blow.
const NUMBER_FONT := [22, 27, 33, 40]
const NUMBER_OUTLINE := [6, 7, 8, 9]
const NUMBER_RISE := 34.0

var pools := {}
# For the device report: when a battle was last drawn and with how many events.
var last_battle_msec := -1
var last_battle_events := 0
var used := {}
var number_requests: Array = []
var number_rects: Array[Rect2] = []
var number_evidence: Array = []
var skill_requests: Array = []
## Screen rects numbers keep clear of (badges and names of this frame), canvas units.
var reserved: Array[Rect2] = []
var heads := {}
var number_font: FontVariation
## The camera shake of this frame on screen (landscape.apply_battle_shake), canvas units: numbers and names are
## laid out where the fight stands without it, so a slot by the screen's edge does not flip from frame to frame.
var shake_px := Vector2.ZERO

func _ready() -> void:
	number_font = FontVariation.new()
	number_font.base_font = ThemeDB.fallback_font
	number_font.variation_embolden = 0.9
	for species in HEADS:
		var path := "res://assets/ui/creatures/%s_head.webp" % species
		heads[species] = load(path) if ResourceLoader.exists(path) else null
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	for kind in POOL:
		var items: Array = []
		for index in POOL[kind]:
			items.append(make(kind, quad))
		pools[kind] = items
		used[kind] = 0

func make(kind: String, quad: QuadMesh) -> Node3D:
	var node: Node3D
	if kind in LABELS:
		node = Node3D.new()
		var label := Label.new()
		label.name = "Text"
		label.visible = false
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_override("font", number_font if kind == "number" else SKILL_FONT)
		label.add_theme_color_override("font_outline_color", Color("#170b05") if kind == "number" else Color("#2c1400"))
		label.add_theme_constant_override("outline_size", 6)
		label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
		label.add_theme_constant_override("shadow_offset_x", 0)
		label.add_theme_constant_override("shadow_offset_y", 2)
		label.add_theme_constant_override("shadow_outline_size", 6 if kind == "number" else 2)
		node.add_child(label)
	elif kind == "plate":
		var label := Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.shaded = false
		label.double_sided = true
		label.render_priority = 6
		label.outline_render_priority = 5
		# Constant on-screen size, readable at any zoom (pixel_size set per camera in health()).
		label.fixed_size = true
		label.font = number_font
		label.font_size = 44
		label.outline_size = 10
		label.pixel_size = 0.0008
		label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		label.outline_modulate = Color(0.08, 0.02, 0.02, 0.95)
		node = label
	else:
		var mesh := MeshInstance3D.new()
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := ShaderMaterial.new()
		material.shader = {"slash": SLASH, "spark": SPARK, "dust": DUST, "ring": RING, "bar": BAR, "burst": BURST,
			"claw": CLAW, "ground": GROUND, "tether": TETHER}[kind]
		material.render_priority = {"ring": 0, "ground": 1, "claw": 3, "burst": 4, "tether": 4, "bar": 5}.get(kind, 2)
		if kind == "ring" or kind == "ground":
			var plane := PlaneMesh.new()
			plane.size = Vector2(2, 2)
			mesh.mesh = plane
		else:
			mesh.mesh = quad
		if kind == "bar" or kind == "tether":
			# Drawn in clip space at a constant screen size: never culled by the node's own small box.
			mesh.extra_cull_margin = 16384.0
		mesh.material_override = material
		node = mesh
	node.visible = false
	add_child(node)
	return node

func take(kind: String) -> Node3D:
	var index: int = used[kind]
	var items: Array = pools[kind]
	if index >= items.size():
		return null
	used[kind] = index + 1
	var node: Node3D = items[index]
	node.visible = true
	if kind in LABELS: node.get_node("Text").show()
	return node

func begin() -> void:
	number_requests.clear()
	number_rects.clear()
	number_evidence.clear()
	skill_requests.clear()
	reserved.clear()
	for kind in used:
		used[kind] = 0

func finish() -> void:
	place_skills()
	place_numbers()
	for kind in pools:
		var items: Array = pools[kind]
		for index in range(used[kind], items.size()):
			items[index].visible = false
			if kind in LABELS: items[index].get_node("Text").hide()

# Sweep from an attacker toward a target. progress 0..1 over the swing. glow 1: a creature's blazing arc.
func slash(at: Vector3, toward: Vector3, progress: float, tint: Color, size := 1.6, glow := 0.0) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("slash") as MeshInstance3D
	if node == null:
		return
	node.position = at.lerp(toward, 0.35) + Vector3.UP * 1.0
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", size)
	material.set_shader_parameter("glow", glow)
	# Screen-space angle: sweep across the attack direction, alternating per strike.
	material.set_shader_parameter("angle", atan2(toward.z - at.z, toward.x - at.x) * 0.5 + 0.6)

# hot 1: a blow landing on a creature (white-hot core over the bodies).
func spark(at: Vector3, progress: float, tint: Color, size := 1.3, seed := 0.0, hot := 0.0) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("spark") as MeshInstance3D
	if node == null:
		return
	node.position = at + Vector3.UP * 1.1
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", size)
	material.set_shader_parameter("seed", seed)
	material.set_shader_parameter("hot", hot)

# Dust kicked up at the feet (a charge, a creature's lunge): a low, wide, soft puff. chips: stones thrown.
func dust(at: Vector3, progress: float, size := 1.5, seed := 0.0, chips := 0.0, tint := Color(0.72, 0.62, 0.46, 0.55)) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("dust") as MeshInstance3D
	if node == null:
		return
	node.position = at + Vector3.UP * (0.35 + progress * 0.45)
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", size * (0.8 + progress * 0.7))
	material.set_shader_parameter("seed", seed)
	material.set_shader_parameter("chips", chips)

# A creature's contact: starburst (mode 0) or a flash with a ring of rune marks (mode 1), at `height`
# above `at`.
func burst(at: Vector3, progress: float, tint: Color, size := 2.0, seed := 0.0, mode := 0, height := 1.1) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("burst") as MeshInstance3D
	if node == null:
		return
	node.position = at + Vector3.UP * height
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", size)
	material.set_shader_parameter("seed", seed)
	material.set_shader_parameter("mode", mode)

# Claw rake across the struck soldiers: `streaks` crimson streaks torn along the blow from `from` to `at`.
func claw(at: Vector3, from: Vector3, progress: float, tint: Color, size := 2.0, streaks := 3, flip := false) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("claw") as MeshInstance3D
	if node == null:
		return
	node.position = at + Vector3.UP * 1.0
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", size)
	material.set_shader_parameter("streaks", float(streaks))
	material.set_shader_parameter("bend", -0.22 if flip else 0.22)
	# On screen the rake runs diagonally across the blow's direction, mirrored for alternate blows.
	var camera := get_viewport().get_camera_3d()
	var across := 0.0
	if camera != null:
		var a := camera.unproject_position(from)
		var b := camera.unproject_position(at)
		across = atan2(-(b.y - a.y), b.x - a.x)
	material.set_shader_parameter("angle", across + (0.95 if flip else -0.95))

# A mark on the ground at `at`, `radius` metres, its +X turned by `yaw` (as Node3D.rotation.y) toward the struck
# soldiers and laid on the slope `normal` (the terrain's, so a hillside does not swallow half of it):
# 0 scratches, 1 cracks, 2 shockwave, 3 rune circle.
func ground(at: Vector3, yaw: float, radius: float, progress: float, tint: Color, mode := 0, seed := 0.0, normal := Vector3.UP) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("ground") as MeshInstance3D
	if node == null:
		return
	var up := normal.normalized() if normal.length_squared() > 0.0001 else Vector3.UP
	var x := Vector3(cos(yaw), 0.0, -sin(yaw))
	x = (x - up * x.dot(up)).normalized()
	node.transform = Transform3D(Basis(x * radius, up, x.cross(up) * radius), at + up * 0.16)
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("mode", mode)
	material.set_shader_parameter("seed", seed)

# Damage number that pops, rises and fades. weight 0..3 (see NUMBER_FONT).
func number(at: Vector3, text: String, progress: float, tint: Color, big := false, ids: Array = [], target := "", final := false, weight := -1, born := 0.0) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	number_requests.append({"at":at,"text":text,"progress":progress,"tint":tint,"big":big,"ids":ids,"target":target,"final":final,
		"weight":weight if weight >= 0 else (2 if big else 0),"born":born})

# A special attack's name over the creature, in gold: pops in, rises, fades.
func skill(at: Vector3, text: String, progress: float) -> void:
	if progress < 0.0 or progress > 1.0 or skill_requests.size() >= POOL.skill:
		return
	skill_requests.append({"at": at, "text": text, "progress": progress})

func pixel_scale() -> float:
	return 1.0 / maxf(0.01, get_viewport().get_stretch_transform().get_scale().x)

func place_skills() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	for request in skill_requests:
		if camera.is_position_behind(request.at):
			continue
		var item := take("skill")
		if item == null:
			break
		var label := item.get_node("Text") as Label
		var t: float = request.progress
		label.text = request.text
		label.add_theme_font_size_override("font_size", 26)
		label.add_theme_constant_override("outline_size", 5)
		label.add_theme_color_override("font_color", Color("#ffcf3f"))
		label.reset_size()
		var size := label.get_minimum_size()
		var anchor := camera.unproject_position(request.at) - shake_px
		var centre := anchor + Vector2(0.0, -26.0 * smoothstep(0.0, 1.0, t))
		label.pivot_offset = size * 0.5
		var pop := 1.0 + 0.45 * (1.0 - smoothstep(0.0, 0.12, t))
		label.scale = Vector2.ONE * pop
		label.position = centre - size * 0.5
		label.modulate = Color(1, 1, 1, smoothstep(0.0, 0.06, t) * (1.0 - smoothstep(0.78, 1.0, t)))
		reserved.append(Rect2(centre - size * 0.5 - Vector2(4, 30), size + Vector2(8, 34)))

func place_numbers() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null: return
	var pixel := pixel_scale()
	var viewport := get_viewport().get_visible_rect().grow(-8.0*pixel)
	var protected: Array[Rect2] = reserved.duplicate()
	for request in number_requests:
		var contact := camera.unproject_position(request.at + Vector3.UP * 1.1) - shake_px
		protected.append(Rect2(contact-Vector2(38,30),Vector2(76,60)))
	# The killing blows first, then oldest first: a number keeps its place while newer ones appear
	# (each is placed by where it was born, then floats up from there).
	number_requests.sort_custom(func(a, b):
		if a.final != b.final: return a.final
		if a.born != b.born: return a.born < b.born
		if a.progress != b.progress: return a.progress > b.progress
		return a.text < b.text)
	for request in number_requests:
		if int(used.number) >= POOL.number: break
		if camera.is_position_behind(request.at): continue
		var item: Node3D = pools.number[int(used.number)]
		var label := item.get_node("Text") as Label
		var weight: int = clampi(int(request.weight), 0, 3)
		label.text = request.text
		label.add_theme_font_size_override("font_size",NUMBER_FONT[weight])
		label.add_theme_constant_override("outline_size",NUMBER_OUTLINE[weight])
		label.add_theme_color_override("font_color", request.tint)
		label.reset_size()
		var size := label.get_minimum_size() + Vector2(6,2)
		var contact := camera.unproject_position(request.at + Vector3.UP * 1.1) - shake_px
		var t: float = request.progress
		var rise := NUMBER_RISE * smoothstep(0.0, 1.0, t)
		# Rows above the contact beside it, then a column further out, then below it (a big creature near the
		# top of the screen, its badge and name in the way).
		for slot in 34:
			var row: int = (slot % 14) / 2 if slot < 28 else (slot - 28) / 2
			var side := 1.0 if slot % 2 == 0 else -1.0
			var column := 1.0 if slot >= 14 and slot < 28 else 0.0
			var lift := -44.0-row*(size.y+3.0) if slot < 28 else 34.0+size.y*0.5+row*(size.y+3.0)
			var centre := contact + Vector2(side*(46.0+size.x*0.5+column*(size.x+8.0)), lift)
			var rect := Rect2(centre-size*0.5,size)
			var path := Rect2(rect.position - Vector2(0, NUMBER_RISE), rect.size + Vector2(0, NUMBER_RISE))
			if not viewport.encloses(path) or protected.any(func(r):return r.intersects(rect)) or number_rects.any(func(r):return r.intersects(rect)):
				continue
			take("number")
			label.pivot_offset = size * 0.5
			# Pop: born large, settles in a tenth of its life with a little overshoot.
			var pop := 1.0 + 0.55 * (1.0 - smoothstep(0.0, 0.11, t)) - 0.06 * sin(PI * clampf((t - 0.08) / 0.12, 0.0, 1.0))
			label.scale = Vector2.ONE * pop
			label.position = rect.position + Vector2(3, 1 - rise)
			label.modulate = Color(1, 1, 1, 1.0 - smoothstep(0.7, 1.0, t))
			number_rects.append(rect)
			number_evidence.append({"rect":rect,"event_ids":request.ids,"target":request.target,"text":request.text,"final":request.final})
			break

# First-use preparation. Every effect kind is drawn once, transparent or at a
# negligible size, just in front of the camera when a scene opens, so its render
# pipelines are compiled then and not on the frame of the first blow. Measured on
# the Mobile renderer: the first fight compiled 3-6 surface/specialization
# pipelines exactly when its effects first appeared. Nothing visible is drawn.
func warm(camera: Camera3D) -> void:
	var at := camera.global_position - camera.global_transform.basis.z * (camera.near + 2.0)
	var side := camera.global_transform.basis.x * 0.01
	slash(at, at + side, 0.999, Color(1, 1, 1, 0.0), 0.001)
	spark(at, 0.999, Color(1, 1, 1, 0.0), 0.001)
	dust(at, 0.999, 0.001)
	ring(at, 0.001, Color(1, 1, 1, 0.0))
	burst(at, 0.999, Color(1, 1, 1, 0.0), 0.001)
	claw(at, at + side, 0.999, Color(1, 1, 1, 0.0), 0.001)
	ground(at, 0.0, 0.001, 0.999, Color(1, 1, 1, 0.0))
	health(at, "·", 0.5, 0.6, Color(1, 1, 1, 0.0), 1.0, "tenerys", 1, 0.0, at + side, 0.0)
	var plate := pools.plate[maxi(0, int(used.plate) - 1)] as Label3D
	plate.modulate = Color(1, 1, 1, 0.0)
	plate.outline_modulate = Color(0, 0, 0, 0.0)
	var label := take("number").get_node("Text") as Label
	label.text = "-0123456789 ×"
	label.modulate = Color(1, 1, 1, 0.0)
	var skill_label := take("skill").get_node("Text") as Label
	skill_label.text = "·"
	skill_label.modulate = Color(1, 1, 1, 0.0)

func ring(centre: Vector3, radius: float, tint: Color) -> void:
	var node := take("ring") as MeshInstance3D
	if node == null:
		return
	node.position = centre + Vector3.UP * 0.12
	node.scale = Vector3(radius, 1.0, radius)
	(node.material_override as ShaderMaterial).set_shader_parameter("tint", tint)

# The creature's badge above it (head in a red-rimmed shield, health bar, level), its red name under the
# badge and, while it fights, a red line from the badge to the troop (`tether`, Vector3.INF for none).
# `at`: the creature's top. ratio / recent: health now and before the latest blows. flash: a blow landing.
func health(at: Vector3, title: String, ratio: float, recent: float, tint: Color, _scale := 1.0, species := "",
		level := 1, flash := 0.0, tether := Vector3.INF, fade := 1.0) -> void:
	var bar := take("bar") as MeshInstance3D
	var plate := take("plate") as Label3D
	if bar == null or plate == null:
		return
	bar.position = at
	var material: ShaderMaterial = bar.material_override
	material.set_shader_parameter("ratio", clampf(ratio, 0.0, 1.0))
	material.set_shader_parameter("recent", clampf(maxf(ratio, recent), 0.0, 1.0))
	material.set_shader_parameter("fill", tint if tint.a > 0.0 else Color("#d8402c"))
	material.set_shader_parameter("height", BADGE_HEIGHT)
	material.set_shader_parameter("lift", BADGE_LIFT)
	material.set_shader_parameter("level", float(level))
	material.set_shader_parameter("flash", clampf(flash, 0.0, 1.0))
	material.set_shader_parameter("fade", fade if tint.a > 0.0 else 0.0)
	material.set_shader_parameter("head", heads.get(species))
	plate.text = title
	plate.position = at
	plate.modulate = Color("#ff4f3f")
	plate.outline_modulate = Color(0.08, 0.02, 0.02, 0.95)
	var camera := get_viewport().get_camera_3d()
	if camera != null:
		# fixed_size: the label's height is pixel_size × font size × (half the orthographic size, or the view
		# depth); the em is NAME_EM of the viewport height on both cameras.
		var per_height := 2.0 if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else 2.0 * tan(deg_to_rad(camera.fov) * 0.5)
		plate.pixel_size = NAME_EM * per_height / float(plate.font_size)
		if not camera.is_position_behind(at):
			var view := get_viewport().get_visible_rect().size
			var anchor := camera.unproject_position(at) - shake_px
			var h := BADGE_HEIGHT * view.y
			var bottom := anchor.y - BADGE_LIFT * view.y
			reserved.append(Rect2(anchor.x - h * BADGE_ASPECT * 0.5, bottom - h, h * BADGE_ASPECT, h + BADGE_LIFT * view.y + 4.0))
			# the name under it is wider than the badge: numbers keep clear of it too
			var em := NAME_EM * view.y
			var wide := number_font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, plate.font_size).x * em / float(plate.font_size)
			reserved.append(Rect2(anchor.x - wide * 0.5 - 4.0, anchor.y - em * 1.3, wide + 8.0, em * 1.45))
	if tether != Vector3.INF:
		var line := take("tether") as MeshInstance3D
		if line != null:
			line.position = at
			var lm: ShaderMaterial = line.material_override
			lm.set_shader_parameter("from_point", at)
			lm.set_shader_parameter("to_point", tether)
			lm.set_shader_parameter("drop", -BADGE_LIFT)
			lm.set_shader_parameter("width", 0.0042)
			lm.set_shader_parameter("tint", Color(0.96, 0.2, 0.16, 0.85 * fade) if tint.a > 0.0 else Color(1, 1, 1, 0.0))
