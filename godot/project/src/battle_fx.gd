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
# Round 2: the light of the claw marks, the lunge smear and (round 3b) a blow on the ground is added (blend_add) in
# a second pass over a first pass of pigment (blood, earth, dust) that keeps their shape on bright ground. Round 3b:
# the hit star and the tusk / antler sweep are light only: one additive pass, so they never darken what is under
# them.
const CLAW_GLOW := preload("res://src/fx_claw_glow.gdshader")
const ARC := preload("res://src/fx_arc.gdshader")
const TRAIL := preload("res://src/fx_trail.gdshader")
const TRAIL_GLOW := preload("res://src/fx_trail_glow.gdshader")
const IMPACT := preload("res://src/fx_impact.gdshader")
const IMPACT_GLOW := preload("res://src/fx_impact_glow.gdshader")
const GLOW_PASS := {"claw": CLAW_GLOW, "trail": TRAIL_GLOW, "impact": IMPACT_GLOW}
# Round 2 (the owner: "real effects, not drawn"): flipbooks and masks baked by
# godot/tools/battle_fx/make_fx_atlases.py, real light flashes and earth chunks thrown on ballistic arcs.
const SMOKE_TEX := preload("res://assets/fx/fx_smoke_4x4.png")
const STREAK_TEX := preload("res://assets/fx/fx_streaks.png")
const GROUND_TEX := preload("res://assets/fx/fx_ground.png")
const TEXTURES := {"dust": {&"smoke": SMOKE_TEX}, "claw": {&"streak": STREAK_TEX},
	"arc": {&"streak": STREAK_TEX}, "trail": {&"streak": STREAK_TEX}, "ground": {&"marks": GROUND_TEX}}
## Light flashes at once: the Mobile renderer lights each mesh with at most 8 omni lights (and every light costs
## each object it touches), so a fight keeps to two short flashes; the strongest win.
const MAX_FLASHES := 2
## Earth and stone chunks thrown by heavy blows (one MultiMesh, drawn in a single call).
const MAX_CHUNKS := 32
## Smallest size on screen (canvas px at 630 high) of a hit's effects, so they read at the default zooms too.
const MIN_PX := {"burst": 96.0, "claw": 120.0, "arc": 230.0, "impact": 150.0}
const SKILL_FONT := preload("res://assets/ui/fonts/Philosopher-Bold.ttf")
const HEADS := ["tenerys", "kamneklyk", "velkor", "kornelom"]
const POOL := {"slash": 16, "spark": 14, "dust": 18, "number": 10, "ring": 3, "bar": 3, "plate": 3,
	"burst": 8, "claw": 6, "ground": 8, "tether": 3, "skill": 2, "arc": 6, "trail": 3, "impact": 4}
const LABELS := ["number", "skill"]
## Badge: height and its bottom above the anchor, shares of the viewport height (fx_badge.gdshader);
## the creature's name under it (em height, same unit).
const BADGE_HEIGHT := 0.1
const BADGE_ASPECT := 1.46
const NAME_EM := 0.03
## Round 2: the name stands this far (shares of the view height) above the creature's top and the badge above
## it, so a blow at the head of a creature facing away from the camera is not hidden under the badge.
const NAME_LIFT := 0.026
const BADGE_LIFT := 0.034 + NAME_LIFT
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
var flashes: Array[OmniLight3D] = []
var flash_requests: Array = []
var chunks: MultiMeshInstance3D
var chunk_count := 0

func _ready() -> void:
	number_font = FontVariation.new()
	number_font.base_font = ThemeDB.fallback_font
	number_font.variation_embolden = 0.9
	for species in HEADS:
		var path := "res://assets/ui/creatures/%s_head.webp" % species
		heads[species] = load(path) if ResourceLoader.exists(path) else null
	for index in MAX_FLASHES:
		var light := OmniLight3D.new()
		light.shadow_enabled = false
		light.light_specular = 0.3
		light.omni_attenuation = 1.4
		light.visible = false
		add_child(light)
		flashes.append(light)
	chunks = MultiMeshInstance3D.new()
	chunks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var rock := SphereMesh.new()
	rock.radius = 0.5
	rock.height = 0.8
	rock.radial_segments = 6
	rock.rings = 3
	var stone := StandardMaterial3D.new()
	stone.vertex_color_use_as_albedo = true
	stone.roughness = 1.0
	rock.material = stone
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = rock
	multimesh.instance_count = MAX_CHUNKS
	multimesh.visible_instance_count = 0
	chunks.multimesh = multimesh
	# chunks fly within a few metres of a fight: a generous box, the node itself never moves
	chunks.custom_aabb = AABB(Vector3(-4096, -64, -4096), Vector3(8192, 512, 8192))
	add_child(chunks)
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
			"claw": CLAW, "ground": GROUND, "tether": TETHER, "arc": ARC, "trail": TRAIL, "impact": IMPACT}[kind]
		# the fire of a hit under the claws and sweeps that cross it, the badge over everything
		material.render_priority = {"ring": 0, "ground": 1, "impact": 1, "trail": 2, "burst": 3, "claw": 4, "arc": 4, "tether": 4, "bar": 5}.get(kind, 2)
		if GLOW_PASS.has(kind):
			var glow := ShaderMaterial.new()
			glow.shader = GLOW_PASS[kind]
			glow.render_priority = material.render_priority
			material.next_pass = glow
		if kind == "ring" or kind == "ground":
			var plane := PlaneMesh.new()
			plane.size = Vector2(2, 2)
			mesh.mesh = plane
		else:
			mesh.mesh = quad
		if kind == "bar" or kind == "tether" or kind == "trail":
			# Drawn in clip space at a constant screen size: never culled by the node's own small box.
			mesh.extra_cull_margin = 16384.0
		for slot in TEXTURES.get(kind, {}):
			material.set_shader_parameter(slot, TEXTURES[kind][slot])
			if material.next_pass != null:
				(material.next_pass as ShaderMaterial).set_shader_parameter(slot, TEXTURES[kind][slot])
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

## A parameter on an effect's material and on its glow pass (the same name in both shaders).
func param(material: ShaderMaterial, name: StringName, value: Variant) -> void:
	material.set_shader_parameter(name, value)
	if material.next_pass != null:
		(material.next_pass as ShaderMaterial).set_shader_parameter(name, value)

## Round 3: how much bigger a fight's effects and numbers are drawn when the camera is far out (the world map's
## default zoom, 42): 1 up to the city's default zoom and the world's close zoom (28), growing to 1.6 at 42 and
## beyond, so they stay readable there; close up nothing changes.
func far_boost(at: Vector3) -> float:
	return 1.0 + 0.6 * smoothstep(0.037, 0.052, world_per_px(at))

## World units per canvas pixel at `at` (orthographic city or perspective world camera).
func world_per_px(at: Vector3) -> float:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return 0.0
	var high := get_viewport().get_visible_rect().size.y
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return camera.size / high
	var depth := maxf(0.1, -(camera.global_transform.affine_inverse() * at).z)
	return 2.0 * depth * tan(deg_to_rad(camera.fov) * 0.5) / high

func begin() -> void:
	flash_requests.clear()
	chunk_count = 0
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
	place_flashes()
	chunks.multimesh.visible_instance_count = chunk_count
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
# `forward`: metres toward the camera (dust around a big body, so the body does not hide it).
func dust(at: Vector3, progress: float, size := 1.5, seed := 0.0, tint := Color(0.72, 0.62, 0.46, 0.55), forward := 0.0) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("dust") as MeshInstance3D
	if node == null:
		return
	# a big cloud's base sits on the ground (the camera-facing quad would otherwise bury its dense middle there)
	node.position = at + Vector3.UP * (0.35 + progress * 0.45 + size * (0.8 + progress * 0.7) * 0.3)
	if forward != 0.0:
		var camera := get_viewport().get_camera_3d()
		if camera != null:
			var back := camera.global_transform.basis.z
			node.position += Vector3(back.x, 0.0, back.z).normalized() * forward
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", size * (0.8 + progress * 0.7))
	material.set_shader_parameter("seed", seed)
	material.set_shader_parameter("ground_y", at.y)

# Round 3: a puff of dust rolling low along the ground (a creature's fall): its base on the ground at `at`,
# `size` metres across, swelling and thinning with `progress`; depth-tested, so a body in front of it hides it.
func puff(at: Vector3, progress: float, size: float, seed: float, tint: Color) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("dust") as MeshInstance3D
	if node == null:
		return
	var grown := size * (0.75 + progress * 0.55) * far_boost(at)
	# the quad is 1.1 x size high (fx_dust.gdshader): its bottom a little under the ground, its top in the air
	node.position = at + Vector3.UP * grown * 0.42
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("progress", progress)
	material.set_shader_parameter("tint", tint)
	material.set_shader_parameter("size", grown)
	material.set_shader_parameter("seed", seed)
	material.set_shader_parameter("ground_y", at.y)

# A creature's contact: starburst (mode 0), a flash with a ring of rune marks (mode 1) or a plain flash with a
# ring (mode 2, a creature's death), at `height`
# above `at`.
func burst(at: Vector3, progress: float, tint: Color, size := 2.0, seed := 0.0, mode := 0, height := 1.1, flame := 1.0) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("burst") as MeshInstance3D
	if node == null:
		return
	node.position = at + Vector3.UP * height
	var material: ShaderMaterial = node.material_override
	var wpp := world_per_px(node.position)
	var drawn := maxf(size, MIN_PX.burst * wpp * (1.5 if mode == 1 else 1.0)) * far_boost(node.position) if size > 0.01 else size
	param(material, &"progress", progress)
	param(material, &"tint", tint)
	param(material, &"size", drawn)
	param(material, &"seed", seed)
	param(material, &"mode", mode)
	param(material, &"flame", flame)
	# Round 3b: the damage numbers keep off a hit star's hot core and halo while it burns (place_numbers)
	if mode == 0 and progress < 0.5 and size > 0.01 and wpp > 0.0:
		var camera := get_viewport().get_camera_3d()
		if not camera.is_position_behind(node.position):
			var half := clampf(0.2 * drawn / wpp, 16.0, 70.0)
			reserved.append(Rect2(camera.unproject_position(node.position) - shake_px - Vector2(half, half), Vector2(half, half) * 2.0))

# Claw marks of a blow from `from` (the creature) at `at`: `streaks` 3 a rake, three parallel curved slashes
# across the struck soldiers, convex toward them (a little askew, mirrored for alternate blows); 1 a bite's single
# crescent. `around` (round 3b, «Кровавый прыжок»): one broad crescent sweeping round the struck soldiers at `at`,
# under them and a little toward the creature, so it passes through the contact zone in front of the beast.
func claw(at: Vector3, from: Vector3, progress: float, tint: Color, size := 2.0, streaks := 3, flip := false, around := false) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("claw") as MeshInstance3D
	if node == null:
		return
	node.position = at + Vector3.UP * 1.0
	var material: ShaderMaterial = node.material_override
	param(material, &"progress", progress)
	param(material, &"tint", tint)
	param(material, &"size", maxf(size, MIN_PX.claw * world_per_px(node.position) * (0.7 if streaks < 2 else 1.0)) * far_boost(node.position) if size > 0.01 else size)
	param(material, &"streaks", float(streaks))
	param(material, &"flip", 1.0 if flip else 0.0)
	param(material, &"curve", 1.0 if around else 0.0)
	# The marks' convex side (the quad's +Y) on screen: toward the struck soldiers, or under them for `around`.
	var camera := get_viewport().get_camera_3d()
	var facing := Vector2(0.0, -1.0)
	if camera != null:
		var a := camera.unproject_position(from)
		var b := camera.unproject_position(at)
		var blow := Vector2(b.x - a.x, a.y - b.y)
		blow = blow.normalized() if blow.length_squared() > 1.0 else Vector2(0.0, -1.0)
		facing = (Vector2(0.0, -1.0) - blow * 0.35).normalized() if around else blow.rotated(-0.3 if flip else 0.3)
	param(material, &"angle", atan2(-facing.x, facing.y))

# A heavy sweep of tusks or antlers through `contact`, from the creature at `from`: an energy crescent (round 3b:
# a thin white-hot edge over a band of its colour, fx_arc.gdshader) in front of the creature, convex toward the
# struck soldiers, that crosses `contact` (progress 0..1 over its life; the sweep itself takes the first half),
# `size` metres across and at least MIN_PX.arc on screen. `rip`: the sweep
# rises through the contact (a tusk's upward rip): the circle's centre beside it on screen, on the creature's side.
func arc(contact: Vector3, from: Vector3, progress: float, tint: Color, size := 3.0, flip := false, rip := false) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("arc") as MeshInstance3D
	if node == null:
		return
	var camera := get_viewport().get_camera_3d()
	var hit := contact
	var span := maxf(size, MIN_PX.arc * world_per_px(hit)) * far_boost(hit) if size > 0.01 else size
	# the circle's centre lies behind the contact, toward the creature, one radius (0.38 of the quad) away on screen
	var back := Vector3(from.x - contact.x, 0.0, from.z - contact.z)
	back = back.normalized() if back.length_squared() > 0.0001 else Vector3.BACK
	var across := 0.0
	var centre := hit + back * span * 0.38
	var sweep_up := flip
	if camera != null and size > 0.01:
		var h := camera.unproject_position(hit)
		var want := 0.38 * span / maxf(world_per_px(hit), 0.0001)
		if rip:
			var side := 1.0 if h.x >= camera.unproject_position(from).x else -1.0
			var depth := maxf(0.1, -(camera.global_transform.affine_inverse() * hit).z)
			centre = camera.project_position(h - Vector2(side * want, 0.0), depth)
			across = 0.0 if side > 0.0 else PI
			sweep_up = side > 0.0
		else:
			var c := camera.unproject_position(centre)
			var screen := h.distance_to(c)
			# the ground direction foreshortens on screen: move the centre so its screen distance is the radius
			if screen > 0.5:
				centre = hit + back * span * 0.38 * want / screen
				c = camera.unproject_position(centre)
			across = atan2(-(h.y - c.y), h.x - c.x)
	node.position = centre
	var material: ShaderMaterial = node.material_override
	param(material, &"progress", progress)
	param(material, &"tint", tint)
	param(material, &"size", span)
	param(material, &"angle", across)
	param(material, &"flip", 1.0 if sweep_up else 0.0)

# Round 3b: a heavy blow on the ground at `at` (Kornelom's slam, its roots bursting up, Kamneklyk's stomp), drawn
# facing the camera as the ground circle would look under its tilt, so it reads on a raft or a bank too: dark cracks,
# a dust ring racing out with a lit rim, a brief warm flash on the ground (`warmth`), no star; `size` metres across
# (the ring's widest), at least MIN_PX.impact on screen. Mode 0 the slam, 1 a stomp, 2 roots tearing up (a spray of
# dirt).
func impact(at: Vector3, progress: float, size: float, seed: float, mode := 0, tint := Color(0.5, 0.42, 0.32, 0.9), warmth := 1.0) -> void:
	if progress < 0.0 or progress > 1.0:
		return
	var node := take("impact") as MeshInstance3D
	if node == null:
		return
	node.position = at
	var camera := get_viewport().get_camera_3d()
	var material: ShaderMaterial = node.material_override
	param(material, &"progress", progress)
	param(material, &"size", maxf(size, MIN_PX.impact * world_per_px(at)) * far_boost(at))
	param(material, &"seed", seed)
	param(material, &"mode", mode)
	param(material, &"tint", tint)
	param(material, &"warmth", warmth)
	# a circle on the ground looks this much flatter than wide from the camera
	param(material, &"squash", clampf(absf(camera.global_transform.basis.z.y), 0.25, 1.0) if camera != null else 0.55)

# The smear of a lunging creature from where its body was a moment ago to where it is, `width` metres across.
func trail(from: Vector3, to: Vector3, width: float, strength: float, tint: Color) -> void:
	if strength <= 0.01:
		return
	var node := take("trail") as MeshInstance3D
	if node == null:
		return
	node.position = to
	var material: ShaderMaterial = node.material_override
	param(material, &"from_point", from)
	param(material, &"to_point", to)
	param(material, &"width", width * far_boost(to))
	param(material, &"strength", clampf(strength, 0.0, 1.0))
	param(material, &"tint", tint)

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

# A short flash of real light at a contact (lights the beast, the soldiers and the ground): `energy` at its start,
# gone after `span` ms; `age` ms since the contact. Only the MAX_FLASHES strongest of a frame are lit.
func flash(at: Vector3, age: float, colour: Color, energy: float, reach: float, span := 160.0) -> void:
	if age < 0.0 or age > span:
		return
	var k := 1.0 - age / span
	flash_requests.append([energy * k * k, at, colour, reach])

func place_flashes() -> void:
	# the two strongest (a linear pick: no sort, no closure on the frame)
	var first := -1
	var second := -1
	for index in flash_requests.size():
		var energy: float = flash_requests[index][0]
		if first < 0 or energy > float(flash_requests[first][0]):
			second = first
			first = index
		elif second < 0 or energy > float(flash_requests[second][0]):
			second = index
	for index in MAX_FLASHES:
		var light := flashes[index]
		var pick := first if index == 0 else second
		if pick < 0:
			light.visible = false
			continue
		var row: Array = flash_requests[pick]
		light.visible = true
		light.position = row[1]
		light.light_energy = row[0]
		light.light_color = row[2]
		light.omni_range = row[3]

# `count` earth / stone chunks thrown out of `at` by a heavy blow (toward `toward`, a unit vector on the ground,
# or all round when zero), `age` ms after it: ballistic arcs under gravity, one bounce, then they settle and
# shrink away. A pure function of the blow (its seed): the same on every frame, device and replay.
func debris(at: Vector3, toward: Vector3, age: float, count: int, size: float, seed: float, colour: Color, life := 1300.0) -> void:
	if age < 0.0 or age > life:
		return
	var t := age / 1000.0
	var gravity := 16.0
	var multimesh := chunks.multimesh
	for i in count:
		if chunk_count >= MAX_CHUNKS:
			return
		var h1 := fposmod(sin((i + 1) * 12.9898 + seed * 78.233) * 43758.5453, 1.0)
		var h2 := fposmod(sin((i + 1) * 39.3468 + seed * 11.135) * 24634.6345, 1.0)
		var h3 := fposmod(sin((i + 1) * 73.156 + seed * 52.235) * 13758.937, 1.0)
		var ang := (h1 - 0.5) * (2.2 if toward != Vector3.ZERO else TAU)
		var base := toward if toward != Vector3.ZERO else Vector3.FORWARD
		var out := base.rotated(Vector3.UP, ang)
		var speed := (2.0 + 3.5 * h2) * clampf(size * 2.5, 0.6, 1.6)
		var up := 4.0 + 4.0 * h3
		# first flight until it lands, then a low bounce (a third of the speed), then it lies there
		var land := 2.0 * up / gravity
		var pos := at + out * (0.2 + h3 * 0.4) * size * 4.0
		var spin := t
		if t < land:
			pos += out * speed * t + Vector3.UP * (up * t - 0.5 * gravity * t * t)
		else:
			var t2 := t - land
			var up2 := up * 0.3
			var land2 := 2.0 * up2 / gravity
			pos += out * speed * land
			if t2 < land2:
				pos += out * speed * 0.35 * t2 + Vector3.UP * (up2 * t2 - 0.5 * gravity * t2 * t2)
			else:
				pos += out * speed * 0.35 * land2
				spin = land + land2
		var scale := size * (0.55 + 0.6 * h2) * (1.0 - smoothstep(life * 0.75, life, age))
		var turn := Basis(Vector3(h1, h2 + 0.3, h3).normalized(), spin * (6.0 + 6.0 * h1))
		var lump := Basis.from_scale(Vector3(1.0 + h1 * 0.5, 0.7 + h2 * 0.3, 0.8 + h3 * 0.4) * maxf(scale, 0.001))
		multimesh.set_instance_transform(chunk_count, Transform3D(turn * lump, pos + Vector3.UP * scale * 0.3))
		multimesh.set_instance_color(chunk_count, colour.darkened(h3 * 0.3))
		chunk_count += 1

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
		label.add_theme_font_size_override("font_size",roundi(NUMBER_FONT[weight] * (1.0 + 0.55 * (far_boost(request.at) - 1.0))))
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
	arc(at + side, at, 0.999, Color(1, 1, 1, 0.0), 0.001)
	impact(at, 0.999, 0.001, 0.0, 0, Color(1, 1, 1, 0.0), 0.0)
	flash(at, 159.0, Color(1, 0.6, 0.3), 0.0001, 0.01)
	debris(at, Vector3.ZERO, 1.0, 1, 0.001, 0.0, Color(0.4, 0.35, 0.3))
	trail(at, at + side, 0.001, 1.0, Color(1, 1, 1, 0.0))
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
		level := 1, flash := 0.0, tether := Vector3.INF, fade := 1.0, bounds := PackedVector3Array()) -> void:
	var bar := take("bar") as MeshInstance3D
	var plate := take("plate") as Label3D
	if bar == null or plate == null:
		return
	# Round 2: the badge and the name float above the whole creature on screen, as in the reference: `bounds`, the
	# corners of its box in the world, lift them above its highest point at any zoom and facing (a beast facing away
	# from the camera reaches up the screen with its head).
	var camera := get_viewport().get_camera_3d()
	var view := get_viewport().get_visible_rect().size
	var extra := 0.0
	var anchor := Vector2.ZERO
	var visible_anchor := camera != null and not camera.is_position_behind(at)
	if visible_anchor:
		anchor = camera.unproject_position(at) - shake_px
		var top := anchor.y
		for corner in bounds:
			if not camera.is_position_behind(corner):
				top = minf(top, camera.unproject_position(corner).y - shake_px.y)
		extra = maxf(0.0, anchor.y - top) / view.y
	var name_lift := NAME_LIFT + extra
	var badge_lift := BADGE_LIFT + extra
	bar.position = at
	var material: ShaderMaterial = bar.material_override
	material.set_shader_parameter("ratio", clampf(ratio, 0.0, 1.0))
	material.set_shader_parameter("recent", clampf(maxf(ratio, recent), 0.0, 1.0))
	material.set_shader_parameter("fill", tint if tint.a > 0.0 else Color("#d8402c"))
	material.set_shader_parameter("height", BADGE_HEIGHT)
	material.set_shader_parameter("lift", badge_lift)
	material.set_shader_parameter("level", float(level))
	material.set_shader_parameter("flash", clampf(flash, 0.0, 1.0))
	material.set_shader_parameter("fade", fade if tint.a > 0.0 else 0.0)
	material.set_shader_parameter("head", heads.get(species))
	plate.text = title
	plate.position = at
	plate.modulate = Color("#ff4f3f")
	plate.outline_modulate = Color(0.08, 0.02, 0.02, 0.95)
	if camera != null:
		# fixed_size: the label's height is pixel_size × font size × (half the orthographic size, or the view
		# depth); the em is NAME_EM of the viewport height on both cameras.
		var per_height := 2.0 if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else 2.0 * tan(deg_to_rad(camera.fov) * 0.5)
		plate.pixel_size = NAME_EM * per_height / float(plate.font_size)
		plate.offset = Vector2(0.0, name_lift / NAME_EM * float(plate.font_size))
		if visible_anchor:
			var h := BADGE_HEIGHT * view.y
			var bottom := anchor.y - badge_lift * view.y
			reserved.append(Rect2(anchor.x - h * BADGE_ASPECT * 0.5, bottom - h, h * BADGE_ASPECT, h + 4.0))
			# the name under it is wider than the badge: numbers keep clear of it too
			var em := NAME_EM * view.y
			var wide := number_font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, plate.font_size).x * em / float(plate.font_size)
			var name_y := anchor.y - name_lift * view.y
			reserved.append(Rect2(anchor.x - wide * 0.5 - 4.0, name_y - em * 1.3, wide + 8.0, em * 1.45))
	if tether != Vector3.INF:
		var line := take("tether") as MeshInstance3D
		if line != null:
			line.position = at
			var lm: ShaderMaterial = line.material_override
			lm.set_shader_parameter("from_point", at)
			lm.set_shader_parameter("to_point", tether)
			lm.set_shader_parameter("drop", -badge_lift)
			lm.set_shader_parameter("width", 0.0042)
			lm.set_shader_parameter("tint", Color(0.96, 0.2, 0.16, 0.85 * fade) if tint.a > 0.0 else Color(1, 1, 1, 0.0))
