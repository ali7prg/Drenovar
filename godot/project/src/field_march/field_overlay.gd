extends Control
## Build 1035 field march, the screen layer (Viking Rise «Открытое поле»): drawn over the city under the HUD.
##  · the card of a tapped open spot: a landscape picture, «Открытое поле», the blue «Марш» button, a pointer
##    to the spot; an invalid spot gets only a red tag with the server's reason;
##  · green name labels over the player's field armies;
##  · a selected army: the banner (lead soldier's portrait in a hexagon, name, troops) and two round buttons
##    under it: an emote and «return»;
##  · the pin under the finger while an army is dragged: a stick, a green (red) head, the distance (or the
##    reason) on a pill;
##  · emote bubbles over armies; the march slots at the right edge (marches out / allowed, one portrait each).
## The controller (field_march.gd) fills the view model every frame; nothing here asks the server.

const UiKit = preload("res://src/ui_kit.gd")
const Lang = preload("res://src/i18n/loc.gd")
const CARD_PICTURE := preload("res://assets/ui/field_march/open_field.webp")

const NAME_GREEN := Color("#6ef07e")
const PIN_GREEN := Color("#3fc95a")
const PIN_RED := Color("#d8463c")
const TEXT_RED := Color("#ff9a8f")
const SHADE := Color(0.04, 0.05, 0.04, 0.72)

signal march_pressed
signal emote_pressed
signal return_pressed
signal slot_pressed(army_id: String)

var reduced_motion := false
var card: FieldCard
var emote_button: FieldMedallion
var return_button: FieldMedallion
var slots: FieldSlots

## View model (screen space): set by the controller each frame.
var labels: Array = []          # [Vector2 above the army, text, alpha]
var banner := {}                # {at: Vector2 (bottom centre), portrait, name, count, t: 0..1}
var pin := {}                   # {ground: Vector2, ok: bool, text: String}
var tag := {}                   # {at: Vector2, text}: a tapped spot the army cannot take

var bubbles: Array = []         # [Vector2, text, age 0..1]
var buttons_at := Vector2.INF   # centre between the two round buttons
var buttons_t := 0.0            # their pop-in (0..1)

static var _shapes := {}


func _ready() -> void:
	name = "FieldMarchLayer"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card = FieldCard.new()
	card.visible = false
	add_child(card)
	card.go.pressed.connect(func(): march_pressed.emit())
	emote_button = FieldMedallion.new()
	emote_button.kind = "emote"
	emote_button.name = "FieldEmote"
	emote_button.tooltip_text = Lang.t("Эмоция")
	emote_button.accessibility_name = Lang.t("Эмоция")
	emote_button.pressed.connect(func(): emote_pressed.emit())
	add_child(emote_button)
	return_button = FieldMedallion.new()
	return_button.kind = "return"
	return_button.name = "FieldReturn"
	return_button.tooltip_text = Lang.t("Вернуть")
	return_button.accessibility_name = Lang.t("Вернуть войско")
	return_button.pressed.connect(func(): return_pressed.emit())
	add_child(return_button)
	emote_button.visible = false
	return_button.visible = false
	slots = FieldSlots.new()
	slots.visible = false
	add_child(slots)
	slots.chosen.connect(func(id: String): slot_pressed.emit(id))


## The round buttons under a selected army (hidden when `at` is INF).
func place_buttons(at: Vector2, t: float, can_return: bool) -> void:
	buttons_at = at
	buttons_t = t
	var shown := at != Vector2.INF
	emote_button.visible = shown
	return_button.visible = shown and can_return
	if not shown:
		return
	var gap := FieldMedallion.SIZE * 0.5 + 8.0
	var lone := not return_button.visible
	emote_button.position = at + Vector2(0.0 if lone else -gap, 0.0) - Vector2.ONE * FieldMedallion.SIZE * 0.5
	return_button.position = at + Vector2(gap, 0.0) - Vector2.ONE * FieldMedallion.SIZE * 0.5
	emote_button.set_pop(t)
	return_button.set_pop(clampf(t * 1.15 - 0.1, 0.0, 1.0))


func _draw() -> void:
	var font: Font = UiKit.LABEL_FONT
	for entry: Array in labels:
		var text: String = entry[1]
		var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)
		var at: Vector2 = entry[0] - Vector2(size.x * 0.5, 0.0)
		var colour := Color(NAME_GREEN, float(entry[2]))
		draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, Color(0.02, 0.05, 0.02, 0.85 * float(entry[2])))
		draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, colour)
	if not banner.is_empty():
		_draw_banner(font)
	if not tag.is_empty():
		_draw_pill(tag.at, str(tag.text), TEXT_RED, font)
	if not pin.is_empty():
		_draw_pin(font)
	for bubble: Array in bubbles:
		_draw_bubble(bubble[0], str(bubble[1]), float(bubble[2]), font)


## Hexagon (pointed top and bottom) of radius r round c.
static func hexagon(c: Vector2, r: float) -> PackedVector2Array:
	var points := PackedVector2Array()
	for k in 6:
		var a := -PI * 0.5 + k * TAU / 6.0
		points.append(c + Vector2(cos(a), sin(a)) * r)
	return points


func _draw_banner(font: Font) -> void:
	var t: float = banner.get("t", 1.0)
	var alpha := clampf(t * 1.6, 0.0, 1.0)
	var at: Vector2 = banner.at
	var r := 27.0
	var name_text: String = banner.name
	var count_text: String = banner.count
	var w := maxf(font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x, font.get_string_size(count_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x)
	var left := at.x - (r * 2.0 + 12.0 + w) * 0.5
	var slide := (1.0 - t) * 10.0
	var centre := Vector2(left + r, at.y - r - 4.0 + slide)
	# The dark strip behind the text (Viking Rise's banner), the portrait on its left end.
	var strip := Rect2(Vector2(centre.x, centre.y - 22.0), Vector2(r + 14.0 + w + 10.0, 44.0))
	draw_rect(strip, Color(SHADE, SHADE.a * alpha))
	draw_rect(Rect2(strip.position + Vector2(0, strip.size.y - 2.0), Vector2(strip.size.x, 2.0)), Color(NAME_GREEN, 0.55 * alpha))
	var outer := hexagon(centre, r + 3.0)
	draw_colored_polygon(outer, Color(0.06, 0.09, 0.06, alpha))
	var inner := hexagon(centre, r)
	var portrait: Texture2D = banner.get("portrait")
	if portrait != null:
		var uvs := PackedVector2Array()
		for p in inner:
			uvs.append(Vector2(0.5, 0.42) + (p - centre) / (r * 2.0) * 0.84)
		var colours := PackedColorArray()
		colours.resize(inner.size())
		colours.fill(Color(1, 1, 1, alpha))
		draw_polygon(inner, colours, uvs, portrait)
	else:
		draw_colored_polygon(inner, Color(0.25, 0.3, 0.25, alpha))
	var ring: PackedVector2Array = inner.duplicate()
	ring.append(inner[0])
	draw_polyline(ring, Color(NAME_GREEN, alpha), 2.4, true)
	var text_x := centre.x + r + 12.0
	draw_string_outline(font, Vector2(text_x, centre.y - 3.0), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 4, Color(0, 0, 0, 0.7 * alpha))
	draw_string(font, Vector2(text_x, centre.y - 3.0), name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(NAME_GREEN, alpha))
	draw_string_outline(font, Vector2(text_x, centre.y + 16.0), count_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color(0, 0, 0, 0.7 * alpha))
	draw_string(font, Vector2(text_x, centre.y + 16.0), count_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.93, 0.97, 0.9, alpha))


## A dark pill with one line of text, its bottom centre at `at`.
func _draw_pill(at: Vector2, text: String, colour: Color, font: Font) -> Rect2:
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15)
	var rect := Rect2(at - Vector2(size.x * 0.5 + 12.0, 28.0), Vector2(size.x + 24.0, 26.0))
	var box: StyleBoxFlat = _shapes.get("pill")
	if box == null:
		box = StyleBoxFlat.new()
		box.bg_color = Color(0.06, 0.07, 0.06, 0.82)
		box.set_corner_radius_all(13)
		box.anti_aliasing = true
		_shapes["pill"] = box
	draw_style_box(box, rect)
	draw_string(font, Vector2(rect.position.x + 12.0, rect.position.y + 18.5), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, colour)
	return rect


## Where the pin's head goes: 86 px over the ground point, or — when its head or its label would cover the
## army's banner (round 2: 11_drag_invalid) — below the banner, to its side (the stick slanting), or above it.
func pin_head(ground: Vector2, text_width: float) -> Vector2:
	var head := ground + Vector2(0, -86.0)
	var box := banner_box()
	if box.size == Vector2.ZERO:
		return head
	var keep := box.grow(6.0)
	var covers := func(h: Vector2) -> bool:
		var boxes := pin_boxes(h, text_width)
		return keep.intersects(boxes[0]) or keep.intersects(boxes[1])
	if not covers.call(head):
		return head
	var below := Vector2(ground.x, keep.end.y + 52.0)
	if below.y <= ground.y - 34.0 and not covers.call(below):
		return below
	var side := text_width * 0.5 + 16.0
	var right := Vector2(keep.end.x + side, head.y)
	var left := Vector2(keep.position.x - side, head.y)
	var aside := right if absf(right.x - ground.x) <= absf(left.x - ground.x) else left
	if not covers.call(aside):
		return aside
	return Vector2(ground.x, keep.position.y - 22.0)


## The screen box of the banner (_draw_banner's portrait and strip), or an empty one.
func banner_box() -> Rect2:
	if banner.is_empty():
		return Rect2()
	var font: Font = UiKit.LABEL_FONT
	var r := 27.0
	var w := maxf(font.get_string_size(str(banner.name), HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x, font.get_string_size(str(banner.count), HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x)
	var at: Vector2 = banner.at
	var left := at.x - (r * 2.0 + 12.0 + w) * 0.5
	var slide := (1.0 - float(banner.get("t", 1.0))) * 10.0
	var cy := at.y - r - 4.0 + slide
	return Rect2(Vector2(left - 3.0, cy - r - 3.0), Vector2(r * 2.0 + 14.0 + w + 10.0 + 3.0, (r + 3.0) * 2.0))


## The pin's label and head as drawn for a head at `head` (pin_head keeps them off the banner).
static func pin_boxes(head: Vector2, text_width: float) -> Array:
	return [Rect2(head + Vector2(-text_width * 0.5 - 12.0, -50.0), Vector2(text_width + 24.0, 26.0)), Rect2(head - Vector2(19, 19), Vector2(38, 38))]


func _draw_pin(font: Font) -> void:
	var ground: Vector2 = pin.ground
	var ok: bool = pin.ok
	var head := pin_head(ground, font.get_string_size(str(pin.text), HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x)
	pin.head = head
	draw_circle(ground, 4.0, Color(0, 0, 0, 0.35), true, -1.0, true)
	draw_line(ground + Vector2(1.5, 0), head + Vector2(1.5, 14.0), Color(0, 0, 0, 0.35), 3.0, true)
	draw_line(ground, head + Vector2(0, 14.0), Color(0.97, 0.97, 0.94), 3.0, true)
	draw_circle(head + Vector2(0, 2.5), 19.0, Color(0, 0, 0, 0.35), true, -1.0, true)
	draw_circle(head, 18.0, Color(0.97, 0.98, 0.95), true, -1.0, true)
	draw_circle(head, 15.0, PIN_GREEN if ok else PIN_RED, true, -1.0, true)
	if ok:
		# A small banner on a pole: where the army will stand.
		var white := Color(0.98, 1.0, 0.97)
		draw_line(head + Vector2(-5, 8), head + Vector2(-5, -9), white, 2.2, true)
		draw_colored_polygon(PackedVector2Array([head + Vector2(-4, -9), head + Vector2(8, -5), head + Vector2(-4, -1)]), white)
	else:
		var white := Color(1, 0.97, 0.96)
		draw_line(head + Vector2(-6, -6), head + Vector2(6, 6), white, 3.2, true)
		draw_line(head + Vector2(6, -6), head + Vector2(-6, 6), white, 3.2, true)
	_draw_pill(head + Vector2(0, -22.0), str(pin.text), Color(0.95, 0.97, 0.93) if ok else TEXT_RED, font)


## Round 2 (Viking Rise's sticker): a big bubble that pops in with a bounce, floats gently and fades out at the
## end of its EMOTE_S life; with less motion it only fades.
const EMOTE_S := 2.5
const BUBBLE_FONT := 25
const BUBBLE_H := 62.0


func _draw_bubble(at: Vector2, text: String, age: float, font: Font) -> void:
	var t := age * EMOTE_S
	var k := 1.0 if reduced_motion else maxf(0.0, 1.0 - exp(-9.0 * t) * cos(16.0 * t))
	var alpha := 1.0 - smoothstep(EMOTE_S - 0.35, EMOTE_S, t)
	if not reduced_motion:
		alpha *= clampf(t / 0.06, 0.0, 1.0)
	var lift := 0.0 if reduced_motion else t * 6.0 + sin(t * 2.6) * 3.0
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, BUBBLE_FONT)
	var h := BUBBLE_H
	var w := size.x + 92.0
	draw_set_transform(at + Vector2(0, -lift), 0.0, Vector2(k, k))
	var rect := Rect2(Vector2(-w * 0.5, -h - 14.0), Vector2(w, h))
	var box: StyleBoxFlat = _shapes.get("bubble")
	if box == null:
		box = StyleBoxFlat.new()
		box.bg_color = Color("#fbf3df")
		box.border_color = Color("#b98a3e")
		box.set_border_width_all(3)
		box.set_corner_radius_all(31)
		box.anti_aliasing = true
		box.shadow_color = Color(0, 0, 0, 0.32)
		box.shadow_size = 6
		box.shadow_offset = Vector2(0, 3)
		_shapes["bubble"] = box
	var faded := box
	if alpha < 1.0:
		faded = box.duplicate() as StyleBoxFlat
		faded.bg_color.a = alpha
		faded.border_color.a = alpha
		faded.shadow_color.a = 0.3 * alpha
	draw_style_box(faded, rect)
	draw_colored_polygon(PackedVector2Array([Vector2(-12, -16.5), Vector2(12, -16.5), Vector2(0, -2)]), Color(box.bg_color, alpha))
	draw_polyline(PackedVector2Array([Vector2(-12, -15.5), Vector2(0, -2), Vector2(12, -15.5)]), Color(box.border_color, alpha), 3.0, true)
	FieldMedallion.smiley(self, Vector2(rect.position.x + 36.0, rect.position.y + h * 0.5), 21.0, Color("#f2b632", alpha), Color("#5a3510", alpha))
	draw_string(font, Vector2(rect.position.x + 66.0, rect.position.y + h * 0.5 + 9.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, BUBBLE_FONT, Color(UiKit.INK, alpha))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## The card of a tapped open spot (Viking Rise: picture, «Открытое поле», blue «Марш», a pointer).
class FieldCard extends Control:
	static var boxes := {}
	const WIDTH := 300.0
	const PICTURE_H := 92.0
	const TITLE_H := 40.0
	const HEIGHT := 196.0
	var picture: TextureRect
	var title: Label
	var go: Button
	var pointer_right := true
	var pointer_y := HEIGHT * 0.5
	var pop := 1.0

	func _init() -> void:
		name = "FieldCard"
		custom_minimum_size = Vector2(WIDTH, HEIGHT)
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_STOP
		picture = TextureRect.new()
		picture.name = "FieldPicture"
		picture.texture = CARD_PICTURE
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		picture.position = Vector2(6, 6)
		picture.size = Vector2(WIDTH - 12.0, PICTURE_H)
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		picture.clip_contents = true
		add_child(picture)
		title = Label.new()
		title.name = "FieldTitle"
		title.text = Lang.t("Открытое поле")
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		title.add_theme_font_override("font", UiKit.LABEL_FONT)
		title.add_theme_font_size_override("font_size", 21)
		title.add_theme_color_override("font_color", UiKit.IVORY)
		title.add_theme_color_override("font_outline_color", Color("#120c07"))
		title.add_theme_constant_override("outline_size", 5)
		title.add_theme_stylebox_override("normal", UiKit.nine("kit_strip", Vector4(26, 14, 26, 14), Vector4(30, 2, 30, 4)))
		title.position = Vector2(0, PICTURE_H - 8.0)
		title.size = Vector2(WIDTH, TITLE_H + 8.0)
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(title)
		go = Button.new()
		go.name = "FieldMarchGo"
		go.text = Lang.t("Марш")
		go.focus_mode = Control.FOCUS_NONE
		UiKit.style_button(go, "secondary", 20)
		go.custom_minimum_size = Vector2(168, 48)
		go.size = go.custom_minimum_size
		go.position = Vector2((WIDTH - 168.0) * 0.5, HEIGHT - 60.0)
		add_child(go)

	func _draw() -> void:
		var body := Rect2(Vector2.ZERO, size)
		var shadow: StyleBoxFlat = boxes.get("card_shadow")
		if shadow == null:
			shadow = StyleBoxFlat.new()
			shadow.bg_color = Color(0, 0, 0, 0.0)
			shadow.shadow_color = Color(0, 0, 0, 0.42)
			shadow.shadow_size = 12
			shadow.shadow_offset = Vector2(0, 5)
			shadow.set_corner_radius_all(10)
			boxes["card_shadow"] = shadow
		draw_style_box(shadow, body)
		draw_style_box(UiKit.nine("kit_row", Vector4(24, 24, 24, 24), Vector4.ZERO), body)
		# The pointer at the spot: a parchment triangle on the card's side.
		var y := clampf(pointer_y, 24.0, HEIGHT - 24.0)
		var tip := Vector2(WIDTH + 14.0, y) if pointer_right else Vector2(-14.0, y)
		var base_x := WIDTH - 3.0 if pointer_right else 3.0
		var triangle := PackedVector2Array([Vector2(base_x, y - 12.0), tip, Vector2(base_x, y + 12.0)])
		draw_colored_polygon(triangle, Color("#efe3c5"))
		draw_polyline(PackedVector2Array([triangle[0], tip, triangle[2]]), Color("#b98a3e"), 2.0, true)


## A round button under a selected army: «emote» (lapis enamel, a smiling face) or «return» (amber enamel,
## a turning-back arrow), in the gold bezel of the game's medallions.
class FieldMedallion extends Button:
	const SIZE := 62.0
	var kind := "emote"
	var pop := 1.0
	static var enamel := {}

	func _init() -> void:
		flat = true
		focus_mode = Control.FOCUS_NONE
		custom_minimum_size = Vector2(SIZE, SIZE)
		size = custom_minimum_size
		action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
		for state in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
			add_theme_stylebox_override(state, StyleBoxEmpty.new())

	func set_pop(value: float) -> void:
		if not is_equal_approx(value, pop):
			pop = value
			modulate.a = clampf(value * 2.0, 0.0, 1.0)
			queue_redraw()

	static func gradient(kind_name: String) -> Texture2D:
		if enamel.has(kind_name):
			return enamel[kind_name]
		var fade := Gradient.new()
		if kind_name == "emote":
			fade.colors = PackedColorArray([Color("#7cc4ff"), Color("#2e7fd0"), Color("#164a86")])
		else:
			fade.colors = PackedColorArray([Color("#ffd36e"), Color("#d99a2a"), Color("#8a5510")])
		fade.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
		var texture := GradientTexture2D.new()
		texture.gradient = fade
		texture.width = 96
		texture.height = 96
		texture.fill = GradientTexture2D.FILL_RADIAL
		texture.fill_from = Vector2(0.38, 0.3)
		texture.fill_to = Vector2(1.0, 0.9)
		enamel[kind_name] = texture
		return texture

	## A smiling face: disc, two eyes, a smile.
	static func smiley(item: CanvasItem, c: Vector2, r: float, face: Color, ink: Color) -> void:
		item.draw_circle(c, r, face, true, -1.0, true)
		item.draw_circle(c + Vector2(-r * 0.34, -r * 0.22), r * 0.14, ink, true, -1.0, true)
		item.draw_circle(c + Vector2(r * 0.34, -r * 0.22), r * 0.14, ink, true, -1.0, true)
		item.draw_arc(c + Vector2(0, r * 0.02), r * 0.52, 0.18 * PI, 0.82 * PI, 18, ink, maxf(1.6, r * 0.13), true)

	func _draw() -> void:
		var e := pop
		if e < 1.0:
			var c := 1.7
			var u := e - 1.0
			var k := clampf(1.0 + (c + 1.0) * u * u * u + c * u * u, 0.0, 1.3)
			draw_set_transform(Vector2.ONE * SIZE * 0.5 * (1.0 - k), 0.0, Vector2(k, k))
		var pressed_now := get_draw_mode() == DRAW_PRESSED or get_draw_mode() == DRAW_HOVER_PRESSED
		var d := SIZE - (4.0 if pressed_now else 0.0)
		var c := Vector2(SIZE * 0.5, SIZE * 0.5 + (1.5 if pressed_now else 0.0))
		draw_circle(c + Vector2(0, 3.0), d * 0.5 + 1.5, Color(0, 0, 0, 0.38), true, -1.0, true)
		# Gold bezel, enamel, a glint.
		draw_circle(c, d * 0.5, Color("#7a531c"), true, -1.0, true)
		draw_circle(c, d * 0.5 - 1.5, Color("#e9c06a"), true, -1.0, true)
		draw_circle(c, d * 0.5 - 4.0, Color("#a8782c"), true, -1.0, true)
		var inner := d * 0.5 - 5.5
		# The enamel: the radial gradient laid on a disc (a 40-gon with its texture coordinates).
		var disc := PackedVector2Array()
		var uvs := PackedVector2Array()
		for k in 40:
			var a := TAU * k / 40.0
			var u := Vector2(cos(a), sin(a))
			disc.append(c + u * inner)
			uvs.append(Vector2(0.5, 0.5) + u * 0.5)
		var tints := PackedColorArray()
		tints.resize(40)
		tints.fill(Color.WHITE)
		draw_polygon(disc, tints, uvs, gradient(kind))
		draw_arc(c, inner, 0, TAU, 48, Color("#7a531c"), 1.2, true)
		draw_arc(c, d * 0.5 - 1.0, 0, TAU, 48, Color("#f6dc95"), 1.2, true)
		draw_arc(c + Vector2(0, -inner * 0.18), inner * 0.78, PI * 1.12, PI * 1.88, 24, Color(1, 1, 1, 0.28), 3.0, true)
		var white := Color(0.99, 0.99, 0.97)
		if kind == "emote":
			var ink := Color("#2366ad") if not pressed_now else Color("#1c4f86")
			smiley(self, c, inner * 0.6, white, ink)
		else:
			# A turning-back arrow (Viking Rise's «return», ↶): the head pointing left at the top, the shaft
			# running right and bending down and back under it.
			var r := inner * 0.62
			var o := c + Vector2(r * 0.12, r * 0.02)
			var bend := o + Vector2(r * 0.18, r * 0.12)
			var shadow := Color(0, 0, 0, 0.2)
			for pass_i in 2:
				var tint := shadow if pass_i == 0 else white
				var shift := Vector2(0, 1.5) if pass_i == 0 else Vector2.ZERO
				var w := r * 0.2
				draw_line(o + Vector2(-r * 0.35, -r * 0.3) + shift, bend + Vector2(0, -r * 0.42) + shift, tint, w, true)
				draw_arc(bend + shift, r * 0.42, -PI * 0.5, PI * 0.5, 20, tint, w, true)
				draw_line(bend + Vector2(0, r * 0.42) + shift, o + Vector2(-r * 0.3, r * 0.54) + shift, tint, w, true)
				draw_colored_polygon(PackedVector2Array([o + Vector2(-r * 0.78, -r * 0.3) + shift, o + Vector2(-r * 0.3, -r * 0.72) + shift,
					o + Vector2(-r * 0.3, r * 0.12) + shift]), tint)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## The march slots at the right edge (Viking Rise «1/4»): marches out / allowed, one portrait per march.
class FieldSlots extends Control:
	signal chosen(army_id: String)
	static var boxes := {}

	static func hex(c: Vector2, r: float) -> PackedVector2Array:
		var points := PackedVector2Array()
		for k in 6:
			var a := -PI * 0.5 + k * TAU / 6.0
			points.append(c + Vector2(cos(a), sin(a)) * r)
		return points

	const W := 72.0
	const SLOT := 56.0
	var out := 0
	var allowed := 0
	## [army id, portrait, state glyph: "go" / "stand" / "back"]
	var entries: Array = []

	func _init() -> void:
		name = "FieldSlots"
		mouse_filter = Control.MOUSE_FILTER_STOP

	func set_entries(count: int, limit: int, list: Array) -> void:
		var changed := count != out or limit != allowed or list.size() != entries.size()
		if not changed:
			for i in list.size():
				if list[i][0] != entries[i][0] or list[i][2] != entries[i][2]:
					changed = true
					break
		out = count
		allowed = limit
		entries = list
		custom_minimum_size = Vector2(W, 40.0 + entries.size() * (SLOT + 8.0))
		size = custom_minimum_size
		if changed:
			queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		var press: bool = (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT) or \
			(event is InputEventScreenTouch and event.pressed)
		if not press:
			return
		var index := int((event.position.y - 40.0) / (SLOT + 8.0))
		if event.position.y >= 40.0 and index >= 0 and index < entries.size():
			accept_event()
			chosen.emit(str(entries[index][0]))

	func _draw() -> void:
		var box: StyleBoxFlat = boxes.get("slots")
		if box == null:
			box = StyleBoxFlat.new()
			box.bg_color = Color(0.05, 0.06, 0.07, 0.62)
			box.set_corner_radius_all(8)
			box.border_color = Color(0.85, 0.7, 0.4, 0.35)
			box.set_border_width_all(1)
			boxes["slots"] = box
		draw_style_box(box, Rect2(Vector2.ZERO, size))
		var font: Font = UiKit.LABEL_FONT
		var text := "%d/%d" % [out, allowed]
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
		draw_string_outline(font, Vector2((W - w) * 0.5, 27.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, 4, Color(0, 0, 0, 0.8))
		draw_string(font, Vector2((W - w) * 0.5, 27.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, UiKit.IVORY)
		for i in entries.size():
			var c := Vector2(W * 0.5, 40.0 + i * (SLOT + 8.0) + SLOT * 0.5)
			var r := SLOT * 0.5 - 2.0
			draw_colored_polygon(hex(c, r + 2.5), Color("#0e120e"))
			var inner: PackedVector2Array = hex(c, r)
			var portrait: Texture2D = entries[i][1]
			if portrait != null:
				var uvs := PackedVector2Array()
				for p in inner:
					uvs.append(Vector2(0.5, 0.42) + (p - c) / (r * 2.0) * 0.84)
				draw_polygon(inner, PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE, Color.WHITE]), uvs, portrait)
			var ring: PackedVector2Array = inner.duplicate()
			ring.append(inner[0])
			draw_polyline(ring, Color("#e3c27a"), 2.0, true)
			# The march's state on a small green disc at the corner.
			var badge := c + Vector2(r * 0.62, r * 0.62)
			draw_circle(badge, 9.0, Color("#0e120e"), true, -1.0, true)
			draw_circle(badge, 7.5, PIN_GREEN, true, -1.0, true)
			var white := Color(1, 1, 1)
			match str(entries[i][2]):
				"go":
					draw_colored_polygon(PackedVector2Array([badge + Vector2(-3, -4), badge + Vector2(4, 0), badge + Vector2(-3, 4)]), white)
				"back":
					draw_colored_polygon(PackedVector2Array([badge + Vector2(3, -4), badge + Vector2(-4, 0), badge + Vector2(3, 4)]), white)
				_:
					draw_line(badge + Vector2(-2, 4), badge + Vector2(-2, -4), white, 1.6, true)
					draw_colored_polygon(PackedVector2Array([badge + Vector2(-1.5, -4), badge + Vector2(4, -2.5), badge + Vector2(-1.5, -0.5)]), white)
