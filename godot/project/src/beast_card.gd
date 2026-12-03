extends Control
## The art head of a creature's window (animals task after build 1034; the owner's Viking Rise
## reference): the creature's key art (godot/tools/creature_art) standing in its own night scene
## and bursting out of the top of the window, as the reference's dire wolf does.
##
## Layers, back to front: the scene in a bronze-rimmed frame (clipped), drifting motes in the
## creature's colour, its halo (stronger with each level), the creature itself (unclipped: its
## upper part rises above the window's edge), the level badge. The creature breathes slowly and
## its halo pulses; nothing here takes input.

const UiKit = preload("res://src/ui_kit.gd")
const Lang = preload("res://src/i18n/loc.gd")
const DIR := "res://assets/ui/creatures/"

## Per species: the creature's width as a share of the card, how far left/right it is moved, its
## light colour and how high its feet stand in the frame (share of the frame's height).
const LOOKS := {
	"tenerys": {"width": 0.93, "shift": 0.0, "feet": 0.97, "colour": Color("#8fd4ff")},
	"kamneklyk": {"width": 0.90, "shift": 0.02, "feet": 0.98, "colour": Color("#ffa452")},
	"velkor": {"width": 0.80, "shift": 0.0, "feet": 0.98, "colour": Color("#86ffad")},
	"kornelom": {"width": 0.70, "shift": 0.0, "feet": 1.0, "colour": Color("#ffcf6e")},
}
const HALO := [0.22, 0.42, 0.66]
const FRAME_HEIGHT := 128.0

var species := "velkor"
var level := 1
var frame: Panel
var scene_art: TextureRect
var halo: TextureRect
var beast: TextureRect
var motes: CPUParticles2D
var badge: Label
var place: Label
## Gap from the card's right edge to the window's: the pointer toward the creature sits in it
## (negative: no pointer, as in a window that is not beside its creature).
var pointer_gap := 22.0
## Inside a scrolling window the creature stays within its frame (the forest site's guardian).
var contained := false
var clock := 0.0

static func art(species_id: String, part: String) -> Texture2D:
	var path := DIR + "%s_%s.webp" % [species_id, part]
	return load(path) if ResourceLoader.exists(path) else null

static func known(species_id: String) -> bool:
	return LOOKS.has(species_id) and ResourceLoader.exists(DIR + species_id + "_beast.webp")

func _init(species_id := "velkor", creature_level := 1, roman := "I", where := "") -> void:
	species = species_id if LOOKS.has(species_id) else "velkor"
	level = clampi(creature_level, 1, 3)
	name = "BeastCard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(0, FRAME_HEIGHT)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var look: Dictionary = LOOKS[species]
	frame = Panel.new()
	frame.name = "BeastFrame"
	frame.clip_contents = true
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	box.bg_color = Color("#07090b")
	box.set_corner_radius_all(10)
	box.anti_aliasing = true
	frame.add_theme_stylebox_override("panel", box)
	add_child(frame)
	scene_art = TextureRect.new()
	scene_art.name = "BeastScene"
	scene_art.texture = art(species, "scene")
	scene_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scene_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	scene_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(scene_art)
	motes = UiKit.embers(400.0, FRAME_HEIGHT)
	motes.name = "BeastMotes"
	motes.amount = 10 + level * 6
	motes.color_ramp = mote_ramp(look.colour)
	frame.add_child(motes)
	# The frame's rim over the scene (under the creature, which overlaps it like the reference's wolf).
	var rim := Panel.new()
	rim.name = "BeastRim"
	rim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := StyleBoxFlat.new()
	line.draw_center = false
	line.border_color = Color("#c99a4e")
	line.set_border_width_all(2)
	line.set_corner_radius_all(10)
	line.shadow_color = Color(0, 0, 0, 0.45)
	line.shadow_size = 3
	line.anti_aliasing = true
	rim.add_theme_stylebox_override("panel", line)
	frame.add_child(rim)
	rim.set_anchors_preset(Control.PRESET_FULL_RECT)
	halo = TextureRect.new()
	halo.name = "BeastHalo"
	halo.texture = art(species, "glow")
	halo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	halo.stretch_mode = TextureRect.STRETCH_SCALE
	halo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	halo.self_modulate = Color(look.colour, HALO[level - 1])
	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	halo.material = additive
	halo.z_index = 1
	add_child(halo)
	beast = TextureRect.new()
	beast.name = "BeastArt"
	beast.texture = art(species, "beast")
	beast.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	beast.stretch_mode = TextureRect.STRETCH_SCALE
	beast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	beast.z_index = 2
	add_child(beast)
	# Level: a gilded roman numeral in the frame's top-left corner.
	badge = Label.new()
	badge.name = "BeastLevel"
	badge.text = Lang.t("УР. %s") % roman
	badge.add_theme_font_override("font", UiKit.LABEL_FONT)
	badge.add_theme_font_size_override("font_size", 17)
	badge.add_theme_color_override("font_color", UiKit.GOLD)
	badge.add_theme_color_override("font_outline_color", Color("#1a0f06"))
	badge.add_theme_constant_override("outline_size", 6)
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(0.06, 0.04, 0.02, 0.72)
	plate.border_color = Color("#c99a4e")
	plate.set_border_width_all(2)
	plate.set_corner_radius_all(18)
	plate.content_margin_left = 10
	plate.content_margin_right = 10
	plate.anti_aliasing = true
	badge.add_theme_stylebox_override("normal", plate)
	badge.custom_minimum_size = Vector2(40, 36)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.z_index = 3
	add_child(badge)
	# Where it lives, small in the frame's lower-left corner (the reference prints such facts on its art).
	place = Label.new()
	place.name = "BeastPlace"
	place.text = where
	place.add_theme_font_override("font", UiKit.LABEL_FONT)
	place.add_theme_font_size_override("font_size", 14)
	place.add_theme_color_override("font_color", Color("#f1e4c6"))
	place.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	place.add_theme_constant_override("outline_size", 5)
	place.mouse_filter = Control.MOUSE_FILTER_IGNORE
	place.z_index = 3
	place.visible = not where.is_empty()
	add_child(place)

func mote_ramp(colour: Color) -> Gradient:
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.2, 0.75, 1.0])
	fade.colors = PackedColorArray([Color(colour, 0), Color(colour.lightened(0.3), 0.9), Color(colour, 0.5), Color(colour, 0)])
	return fade

func _ready() -> void:
	resized.connect(arrange)
	arrange()

## The creature's rest rect: its width a share of the card, its feet on the frame's ground line.
func beast_rect() -> Rect2:
	var look: Dictionary = LOOKS[species]
	var texture := beast.texture
	var aspect := float(texture.get_height()) / float(texture.get_width()) if texture != null else 0.65
	var width := size.x * float(look.width)
	var height := width * aspect
	var feet := FRAME_HEIGHT * float(look.feet)
	if contained:
		height = minf(height, FRAME_HEIGHT * 0.94)
		width = height / aspect
		feet = FRAME_HEIGHT * 0.97
	return Rect2(Vector2((size.x - width) * 0.5 + size.x * float(look.shift), feet - height), Vector2(width, height))

## How far the creature rises above the card's top edge (the window keeps that much room).
func overflow() -> float:
	return maxf(0.0, -beast_rect().position.y)

func arrange() -> void:
	frame.position = Vector2.ZERO
	frame.size = Vector2(size.x, FRAME_HEIGHT)
	scene_art.position = Vector2.ZERO
	scene_art.size = frame.size
	motes.position = Vector2(size.x * 0.5, FRAME_HEIGHT - 20.0)
	motes.emission_rect_extents = Vector2(size.x * 0.48, 30.0)
	var rect := beast_rect()
	beast.position = rect.position
	beast.size = rect.size
	beast.pivot_offset = Vector2(rect.size.x * 0.5, rect.size.y)
	halo.position = rect.position - rect.size * 0.04
	halo.size = rect.size * 1.08
	halo.pivot_offset = halo.size * 0.5
	badge.position = Vector2(10, 8)
	badge.size = badge.get_combined_minimum_size()
	place.size = place.get_combined_minimum_size()
	place.position = Vector2(12, FRAME_HEIGHT - place.size.y - 6)
	queue_redraw()

## A gilded pointer on the window's right edge toward the creature (the camera centres it).
func _draw() -> void:
	if pointer_gap < 0.0:
		return
	var x := size.x + pointer_gap - 2.0
	# Level with the creature: the camera centres it a little above the screen's middle.
	var y := clampf(get_viewport_rect().size.y * 0.5 - 18.0 - global_position.y, 16.0, FRAME_HEIGHT + 120.0)
	var tip := PackedVector2Array([Vector2(x, y - 13), Vector2(x + 15, y), Vector2(x, y + 13)])
	draw_colored_polygon(PackedVector2Array([Vector2(x - 1, y - 15), Vector2(x + 18, y), Vector2(x - 1, y + 15)]), Color("#3a2410"))
	draw_colored_polygon(tip, Color("#e6c27a"))

func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	clock += delta
	# Breathing: the chest rises and falls (a hair taller, pivot at the feet), the halo pulses.
	var breath := sin(clock * TAU / 3.2)
	beast.scale = Vector2(1.0 + breath * 0.004, 1.0 + breath * 0.012)
	var look: Dictionary = LOOKS[species]
	halo.self_modulate = Color(look.colour, HALO[level - 1] * (0.85 + 0.15 * sin(clock * TAU / 2.4)))
