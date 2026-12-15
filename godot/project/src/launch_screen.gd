extends CanvasLayer
const Lang = preload("res://src/i18n/loc.gd")

## The DRENOVAR emblem (crown, crossed swords, shield with the D, the name and the banner) cut
## out of the app icon onto transparency, so the launch scene shows through around it.
const CREST = preload("res://assets/icons/drenovar_emblem.png")
const TITLE_FONT = preload("res://assets/ui/NotoSerif-Regular.ttf")
const PcGraphics = preload("res://src/pc/pc_graphics.gd")
## Emblem height in the 1366×630 layout (≈ half the screen height; the name is part of it).
const CREST_HEIGHT := 318.0

var panel := Control.new()
var status: Label
var progress: ProgressBar

func _ready() -> void:
	layer = 10
	add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP

	var scene := TextureRect.new()
	scene.texture = load("res://assets/intro/keep-wide.png")
	scene.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scene.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	panel.add_child(scene)
	scene.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var shade := ColorRect.new()
	shade.color = Color(0.02, 0.04, 0.06, 0.32)
	panel.add_child(shade)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# A soft dark pool behind the emblem keeps its gold readable over the bright sunset sky.
	var halo := Control.new()
	halo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(halo)
	halo.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	halo.draw.connect(func():
		var centre := Vector2(halo.size.x * 0.5, halo.size.y * 0.5 - 52.0)
		for i in 14:
			var r := CREST_HEIGHT * (0.95 - i * 0.045)
			halo.draw_circle(centre, r, Color(0.02, 0.03, 0.04, 0.035), true, -1.0, true))

	var stack := VBoxContainer.new()
	panel.add_child(stack)
	stack.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	stack.offset_left = -370
	stack.offset_right = 370
	stack.offset_top = -CREST_HEIGHT * 0.5 - 52.0
	stack.offset_bottom = CREST_HEIGHT * 0.5 - 52.0 + 40.0
	stack.add_theme_constant_override("separation", 6)
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var crest := TextureRect.new()
	crest.name = "Crest"
	crest.texture = CREST
	crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	crest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var aspect := float(CREST.get_width()) / maxf(1.0, float(CREST.get_height()))
	crest.custom_minimum_size = Vector2(CREST_HEIGHT * aspect, CREST_HEIGHT)
	crest.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	crest.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(crest)
	# The name is written on the emblem itself; the motto stays under it.
	stack.add_child(centered_label(Lang.t("ЗЕМЛИ СЕМИ ЗНАМЁН"), 21, Color("#f1cd90"), true))
	if DisplayServer.get_name() != "headless":
		crest.pivot_offset = crest.custom_minimum_size * 0.5
		crest.modulate.a = 0.0
		crest.scale = Vector2(0.94, 0.94)
		var rise := create_tween().set_parallel(true)
		rise.tween_property(crest, "modulate:a", 1.0, 0.45).set_ease(Tween.EASE_OUT)
		rise.tween_property(crest, "scale", Vector2.ONE, 0.6).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	var footer := VBoxContainer.new()
	panel.add_child(footer)
	footer.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	footer.offset_left = -205
	footer.offset_right = 205
	footer.offset_top = -105
	footer.offset_bottom = -48
	footer.add_theme_constant_override("separation", 12)
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status = centered_label(Lang.t("Открываем земли семи знамён…"), 18, Color("#f4e5cb"))
	footer.add_child(status)
	progress = ProgressBar.new()
	progress.show_percentage = false
	progress.custom_minimum_size.y = 4
	var track := StyleBoxFlat.new()
	track.bg_color = Color("#ffffff45")
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color("#f2ce87")
	progress.add_theme_stylebox_override("background", track)
	progress.add_theme_stylebox_override("fill", fill)
	progress.value = 12
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(progress)
	# QA 1032-pc3: with no graphics card in use (a software rasterizer) the first start takes minutes;
	# the player learns why before the long wait, not after it.
	if PcGraphics.software_rasterizer():
		var note := centered_label(Lang.t("Игра рисуется без видеокарты (%s): первый запуск займёт несколько минут. Установите или обновите драйвер видеокарты.") % RenderingServer.get_video_adapter_name(), 15, Color("#f1cd90"))
		note.name = "SoftwareNote"
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size.x = 520
		footer.offset_left = -270
		footer.offset_right = 270
		footer.offset_top = -160
		footer.add_child(note)

func centered_label(value: String, pixels: int, color: Color, serif := false) -> Label:
	var label := Label.new()
	label.text = value
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", pixels)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color("#081115"))
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.add_theme_constant_override("shadow_outline_size", 7)
	if serif:
		label.add_theme_font_override("font", TITLE_FONT)
	return label

func show_step(value: String, amount: int) -> void:
	status.text = value
	progress.value = amount

func settlement_step(amount: int) -> void:
	show_step(Lang.t("Готовим поселение…"), amount)

func finish() -> void:
	show_step(Lang.t("Поселение готово"), 100)
	if DisplayServer.get_name() == "headless":
		queue_free()
		return
	var fade := create_tween()
	fade.tween_property(panel, "modulate:a", 0.0, 0.28)
	fade.tween_callback(queue_free)
