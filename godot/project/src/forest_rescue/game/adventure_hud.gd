extends Control
## Adventure overlay inside the existing HUD root (below the main modal/dimmer):
## * bottom row like art/07: task card (banner, title, progress dots, n/N), reward strip
##   (chest, label, five resources), buttons «Маршрут» «Отряд» «Продолжить»;
## * hint pill with the next step, toasts, banner (art/18 centre), locked card (art/18 left),
##   intro prompt (art/18 right), battle header, off-screen target arrow.
## It never blocks map gestures outside its own visible widgets.
## Premium UI stage 4b (ui_premium/STAGE4B.md): the row is a linen task card, a carved oak
## reward strip, two bronze medallions («Маршрут», «Отряд») like the city's HUD actions and a
## gilded «Продолжить» plate; toasts, banner and cards use the same kit as the city.
const Lang = preload("res://src/i18n/loc.gd")

const UiKit = preload("res://src/ui_kit.gd")
const Style = preload("res://src/forest_rescue/game/hud_style.gd")
const Art = preload("res://src/forest_rescue/game/hud_art.gd")
const SafeArea = preload("res://src/safe_area.gd")
const STRIP_ORDER := ["wood", "stone", "food", "iron", "coins"]
## The chevrons on the gilded «Продолжить» (Art multiplies ivory by this tint).
const CONTINUE_INK := Color(0.25, 0.15, 0.05)

var game: Node
var bar: HBoxContainer
var task_card: PanelContainer
var task_icon: Control
var task_title: Label
var task_dots: Control
var task_count: Label
var reward_strip: PanelContainer
var reward_caption: Label
var reward_amounts: Dictionary = {}
var reward_cells: Dictionary = {}
var route_button: Button
var squad_button: Button
var continue_button: Button
var continue_caption: Label
var hint: PanelContainer
var hint_label: Label
var hint_icon: Control
var hint_emblem := "kit_emb_info"
var toasts: VBoxContainer
var banner: Control
var banner_title: Label
var banner_sub: Label
var banner_until := 0.0
var banner_column: VBoxContainer
var banner_plate: PanelContainer
var locked_card: PanelContainer
var locked_title: Label
var locked_body: Label
var locked_progress: Label
var locked_cta: Button
var locked_reason := ""
var locked_dismissed := false
var dwell_started := 0
var dwell_point := Vector3.INF
var invite_button: Button
var battle_header: PanelContainer
var battle_title: Label
var battle_sub: Label
var battle_bar: ProgressBar
var battle_retreat: Button
var battle_timer: Label
var arrow: Control
var arrow_target := Vector3.INF
var arrow_label := ""
var progress_value := 0
var progress_total := 3
var sparkle_rect := Rect2()
var compact := false
var strip_layout: BoxContainer
var strip_head: BoxContainer
var strip_cells: HBoxContainer
var strip_chest: Control
var reward_values := {}
var row_width := 0.0
var last_nav_edge := -1.0
var last_safe_revision := -1
## Build 1024: «sending» — three small pulsing dots on «Продолжить», shown only when a command has
## taken longer than ~1.5 s (forest_game) or the network layer repeats it; never a blocking banner.
var sending_dots: Control
var sending_on := false

func setup(owner_game: Node) -> void:
	game = owner_game
	name = "ForestAdventureHud"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	build_bar()
	build_hint()
	build_toasts()
	build_banner()
	build_locked_card()
	build_invite()
	build_battle_header()
	arrow = Control.new()
	arrow.name = "TargetArrow"
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	arrow.draw.connect(draw_arrow)
	add_child(arrow)
	move_child(arrow, 0)  # name plates and the target arrow stay under cards and toasts
	get_viewport().size_changed.connect(layout)
	layout()

func text(key: String, args := {}) -> String:
	return game.content.text(key, args)

# ---------------------------------------------------------------- bottom row (art/07)
func build_bar() -> void:
	bar = HBoxContainer.new()
	bar.name = "AdventureBar"
	bar.add_theme_constant_override("separation", 8)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bar)
	# Labels invalidate their container's minimum width after a task or font change.
	# Reapply the available width when that minimum settles, including after a resize.
	bar.minimum_size_changed.connect(fit_bar, CONNECT_DEFERRED)
	task_card = PanelContainer.new()
	task_card.name = "TaskCard"
	task_card.add_theme_stylebox_override("panel", Style.parchment())
	task_card.custom_minimum_size = Vector2(214, 78)
	task_card.mouse_filter = Control.MOUSE_FILTER_STOP
	task_card.gui_input.connect(_on_card_input.bind("journal"))
	bar.add_child(task_card)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	task_card.add_child(row)
	task_icon = Art.new("banner", Vector2(38, 54))
	row.add_child(task_icon)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 3)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(column)
	task_title = Style.label("", 15, Style.PARCHMENT_INK, true)
	task_title.add_theme_constant_override("line_spacing", -2)
	task_title.name = "TaskTitle"
	task_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	task_title.max_lines_visible = 2
	task_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(task_title)
	var progress := HBoxContainer.new()
	progress.alignment = BoxContainer.ALIGNMENT_CENTER
	progress.add_theme_constant_override("separation", 10)
	progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(progress)
	task_dots = Control.new()
	task_dots.name = "ProgressDots"
	task_dots.custom_minimum_size = Vector2(96, 22)
	task_dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	task_dots.draw.connect(draw_dots)
	progress.add_child(task_dots)
	var divider := ColorRect.new()
	divider.color = Color(0.55, 0.37, 0.13, 0.45)
	divider.custom_minimum_size = Vector2(1, 20)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	progress.add_child(divider)
	task_count = Style.label("", 17, UiKit.BRONZE, true)
	task_count.name = "TaskCount"
	progress.add_child(task_count)
	reward_strip = PanelContainer.new()
	reward_strip.name = "RewardStrip"
	reward_strip.add_theme_stylebox_override("panel", Style.leather_strip())
	reward_strip.custom_minimum_size = Vector2(0, 78)
	reward_strip.mouse_filter = Control.MOUSE_FILTER_STOP
	reward_strip.gui_input.connect(_on_card_input.bind("rewards"))
	bar.add_child(reward_strip)
	strip_layout = BoxContainer.new()
	strip_layout.alignment = BoxContainer.ALIGNMENT_CENTER
	strip_layout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reward_strip.add_child(strip_layout)
	strip_head = BoxContainer.new()
	strip_head.name = "RewardHead"
	strip_head.alignment = BoxContainer.ALIGNMENT_CENTER
	strip_head.add_theme_constant_override("separation", 2)
	strip_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip_layout.add_child(strip_head)
	var chest := TextureRect.new()
	chest.texture = UiKit.tex("kit_emb_chest")
	chest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	chest.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	chest.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chest.custom_minimum_size = Vector2(36, 40)
	strip_chest = chest
	strip_chest.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	strip_head.add_child(strip_chest)
	reward_caption = Style.label(text("hud.rewardFor"), 13, UiKit.GOLD_DIM, true, 3)
	reward_caption.name = "RewardCaption"
	reward_caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	reward_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	strip_head.add_child(reward_caption)
	strip_cells = HBoxContainer.new()
	strip_cells.alignment = BoxContainer.ALIGNMENT_CENTER
	strip_cells.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip_layout.add_child(strip_cells)
	for index in STRIP_ORDER.size():
		var key: String = STRIP_ORDER[index]
		if index > 0:
			var line := ColorRect.new()
			line.color = Color(0.86, 0.66, 0.36, 0.26)
			line.custom_minimum_size = Vector2(1, 44)
			line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			line.mouse_filter = Control.MOUSE_FILTER_IGNORE
			strip_cells.add_child(line)
		var cell := VBoxContainer.new()
		cell.name = "Reward_" + key
		cell.alignment = BoxContainer.ALIGNMENT_CENTER
		cell.add_theme_constant_override("separation", 0)
		cell.custom_minimum_size = Vector2(64, 0)
		cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
		strip_cells.add_child(cell)
		var icon := TextureRect.new()
		icon.texture = game.main.resource_icons.get(key)
		icon.custom_minimum_size = Vector2(30, 28)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(icon)
		var amount := Style.label("", 14, UiKit.GOLD, true, 4)
		amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cell.add_child(amount)
		reward_amounts[key] = amount
		reward_cells[key] = cell
	route_button = make_medal_button("RouteButton", "kit_emb_march", text("hud.route"), func(): game.on_route_pressed())
	squad_button = make_medal_button("SquadButton", "kit_emb_shield", text("hud.squad"), func(): game.on_squad_pressed())
	continue_button = make_action_button("ContinueButton", "chevrons", text("hud.continue"), "gold", func(): game.on_continue_pressed())
	continue_button.custom_minimum_size = Vector2(118, 78)
	sending_dots = Control.new()
	sending_dots.name = "SendingDots"
	sending_dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sending_dots.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	sending_dots.offset_left = -34
	sending_dots.offset_right = -6
	sending_dots.offset_top = 6
	sending_dots.offset_bottom = 16
	sending_dots.visible = false
	sending_dots.draw.connect(func():
		var phase := Time.get_ticks_msec() / 260.0
		for i in 3:
			var a := 0.35 + 0.65 * maxf(0.0, sin(phase - i * 0.9))
			sending_dots.draw_circle(Vector2(5 + i * 9, 5), 3.2, Color(CONTINUE_INK, a)))
	continue_button.add_child(sending_dots)

## «Продолжить»: a gilded plate with dark chevrons and an ink caption (the kit's primary).
func make_action_button(id: String, icon_kind: String, caption: String, style: String, action: Callable) -> Button:
	var control := Button.new()
	control.name = id
	control.custom_minimum_size = Vector2(88, 78)
	control.tooltip_text = caption
	control.accessibility_name = caption
	Style.apply_button(control, style)
	control.pressed.connect(action)
	bar.add_child(control)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.offset_top = 2
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 0)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	control.add_child(column)
	var icon := Art.new(icon_kind, Vector2(30, 30))
	icon.name = "Icon"
	icon.tint = CONTINUE_INK
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(icon)
	var label := Style.label(caption, 15, UiKit.PRIMARY_INK, true, 0)
	label.name = "Caption"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(label)
	if id == "ContinueButton":
		continue_caption = label
	return control

## «Маршрут» and «Отряд»: a bronze medallion with a forged emblem and the caption under it,
## drawn like the city's HUD actions beside them (src/hud_action.gd). The caption stays a
## Label named "Caption" (tests and accessibility read it).
func make_medal_button(id: String, emblem: String, caption: String, action: Callable) -> Button:
	var control := Button.new()
	control.name = id
	control.custom_minimum_size = Vector2(76, 78)
	control.tooltip_text = caption
	control.accessibility_name = caption
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		control.add_theme_stylebox_override(state, empty)
	control.pressed.connect(action)
	control.draw.connect(draw_medal.bind(control, UiKit.tex(emblem)))
	bar.add_child(control)
	var label := Style.label(caption, 14, Color("#fff1d2"), true, 5)
	label.name = "Caption"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	label.offset_left = -6
	label.offset_right = 6
	label.offset_top = -22
	label.offset_bottom = -2
	control.add_child(label)
	return control

func draw_medal(control: Button, emblem: Texture2D) -> void:
	var held := control.is_pressed()
	var d := 58.0 if compact else 60.0
	var centre := Vector2(control.size.x * 0.5, 32.0)
	if held:
		centre.y += 2.0
		d -= 4.0
	var tone := Color(0.8, 0.76, 0.72) if held else (Color(0.62, 0.6, 0.58) if control.disabled else Color.WHITE)
	control.draw_circle(centre + Vector2(0, 2), d * 0.5 + 3.0, Color(0, 0, 0, 0.32), true, -1.0, true)
	control.draw_texture_rect(UiKit.tex("kit_rail"), Rect2(centre - Vector2(d, d) * 0.5, Vector2(d, d)), false, tone)
	var side := d * 0.6
	control.draw_texture_rect(emblem, Rect2(centre - Vector2(side, side) * 0.5, Vector2(side, side)), false, tone)
	if (control.is_hovered() or control.has_focus()) and not held:
		control.draw_arc(centre, d * 0.5 - 1.0, 0, TAU, 64, Color("#ffe2a0"), 1.8, true)

func draw_dots() -> void:
	var total := maxi(1, progress_total)
	var spacing := minf(30.0, (task_dots.size.x - 16.0) / maxf(1.0, total - 1))
	var y := task_dots.size.y * 0.5
	var start := (task_dots.size.x - spacing * (total - 1)) * 0.5
	task_dots.draw_line(Vector2(start, y), Vector2(start + spacing * (total - 1), y), Color(0.55, 0.37, 0.13, 0.7), 2.0, true)
	for i in total:
		var c := Vector2(start + spacing * i, y)
		if i < progress_value:
			task_dots.draw_circle(c, 9.5, Color(1.0, 0.78, 0.32, 0.28))
			task_dots.draw_circle(c, 7.0, Color("#f6b73c"))
			task_dots.draw_circle(c + Vector2(-2, -2), 2.6, Color("#fff1c4"))
			task_dots.draw_arc(c, 7.0, 0, TAU, 20, Color("#8a5a14"), 1.3, true)
		else:
			task_dots.draw_circle(c, 7.0, Color("#4a3b2c"))
			task_dots.draw_circle(c + Vector2(-1.5, -1.5), 2.2, Color("#7d6a52"))
			task_dots.draw_arc(c, 7.0, 0, TAU, 20, Color("#b8893f"), 1.4, true)

func set_task(title: String, value: int, total: int) -> void:
	task_title.text = title
	progress_value = clampi(value, 0, maxi(1, total))
	progress_total = maxi(1, total)
	task_count.text = "%d / %d" % [progress_value, progress_total]
	task_dots.custom_minimum_size.x = dot_width()
	task_dots.queue_redraw()

func dot_width() -> float:
	return clampf(16.0 * progress_total, 64.0, 96.0) if compact else 96.0

func set_reward(caption: String, resources: Dictionary) -> void:
	reward_caption.text = caption
	reward_caption.visible = not caption.is_empty()
	reward_values = resources.duplicate()
	format_rewards()

func format_rewards(short_numbers := false) -> void:
	var details: PackedStringArray = []
	for key in STRIP_ORDER:
		var amount := int(reward_values.get(key, 0))
		var full: String = "+" + game.content.format_amount(amount) if amount > 0 else "—"
		reward_amounts[key].text = "+" + UiKit.compact(amount) if short_numbers and amount >= 10000 else full
		reward_amounts[key].accessibility_name = full
		reward_cells[key].modulate.a = 1.0 if amount > 0 else 0.55
		if amount > 0:
			details.append("%s %s" % [text("reward.resources." + key), full])
	reward_strip.tooltip_text = " · ".join(details)
	reward_strip.accessibility_name = reward_strip.tooltip_text

func fit_bar() -> void:
	if row_width <= 0.0:
		return
	if reward_strip.visible and bar.get_combined_minimum_size().x > row_width:
		# Only very narrow safe areas or unusually large amounts need abbreviations.
		format_rewards(true)
	bar.size = Vector2(row_width, 84.0)

func set_continue(caption: String, enabled: bool) -> void:
	continue_caption.text = caption
	continue_button.disabled = not enabled
	continue_button.tooltip_text = caption
	continue_caption.add_theme_color_override("font_color", UiKit.PRIMARY_INK if enabled else Color("#efe9dc"))
	var icon = continue_button.find_child("Icon", true, false)
	if icon != null:
		icon.tint = CONTINUE_INK if enabled else Color(0.94, 0.92, 0.86)
		icon.queue_redraw()

## Instant press response (≤ 1 frame): «Продолжить» dips and springs back.
func press_feedback() -> void:
	if not is_instance_valid(continue_button):
		return
	continue_button.pivot_offset = continue_button.size * 0.5
	continue_button.scale = Vector2(0.93, 0.93)
	var tween := continue_button.create_tween()
	tween.tween_property(continue_button, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

func set_sending(on: bool) -> void:
	sending_on = on
	if is_instance_valid(sending_dots):
		sending_dots.visible = on

func strip_center() -> Vector2:
	return reward_strip.get_global_rect().get_center() if is_instance_valid(reward_strip) else Vector2.ZERO

func _on_card_input(event: InputEvent, which: String) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		game.button_pressed.emit("card_" + which)
		if which == "journal":
			game.open_journal()
		else:
			game.open_rewards()

func _on_locked_close() -> void:
	locked_dismissed = true
	locked_card.hide()

# ---------------------------------------------------------------- hint, toasts, banner
func build_hint() -> void:
	hint = PanelContainer.new()
	hint.name = "HintPill"
	hint.add_theme_stylebox_override("panel", Style.hint_pill())
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hint)
	# Build 1026: a bronze medallion with the eye of «осмотреть» at the left, the advice beside it in
	# two lines at most (the long tactics of a guardian wrapped, not a screen-wide strip).
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 10)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint.add_child(line)
	hint_icon = Control.new()
	hint_icon.name = "HintIcon"
	hint_icon.custom_minimum_size = Vector2(30, 30)
	hint_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hint_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_icon.draw.connect(func():
		var d := 30.0
		var centre := hint_icon.size * 0.5
		hint_icon.draw_texture_rect(UiKit.tex("kit_rail"), Rect2(centre - Vector2(d, d) * 0.5, Vector2(d, d)), false)
		var side := d * 0.6
		hint_icon.draw_texture_rect(UiKit.tex(hint_emblem), Rect2(centre - Vector2(side, side) * 0.5, Vector2(side, side)), false))
	line.add_child(hint_icon)
	hint_label = Style.label("", 16, Style.IVORY, false, 0)
	hint_label.name = "HintLabel"
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint_label.max_lines_visible = 2
	hint_label.add_theme_constant_override("line_spacing", -1)
	hint_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	line.add_child(hint_label)
	hint.hide()

func set_hint(value: String) -> void:
	hint_label.text = value
	# a guardian's tactics read as a warning (crossed swords), every other step as advice
	var emblem := "kit_emb_sword" if game.client.battle().size() > 0 and String(game.client.battle().get("outcome", "pending")) == "pending" else "kit_emb_info"
	if emblem != hint_emblem:
		hint_emblem = emblem
		hint_icon.queue_redraw()
	hint.visible = not value.is_empty() and bar.visible
	layout_hint()

func build_toasts() -> void:
	toasts = VBoxContainer.new()
	toasts.name = "Toasts"
	toasts.alignment = BoxContainer.ALIGNMENT_BEGIN
	toasts.add_theme_constant_override("separation", 6)
	toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toasts.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	toasts.offset_left = -330
	toasts.offset_right = 330
	toasts.offset_top = 64
	add_child(toasts)

func toast(value: String, kind := "info", seconds := 4.5) -> void:
	if value.is_empty():
		return
	for existing in toasts.get_children():
		if existing.get_meta("text", "") == value:
			existing.set_meta("until", Time.get_ticks_msec() + seconds * 1000.0)
			return
	# The city's toast (carved oak plate, tone medallion at the left): a reward is good, an
	# error a calm amber mark, a lost connection a wait.
	var pill := PanelContainer.new()
	pill.add_theme_stylebox_override("panel", Style.toast_plate())
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pill.set_meta("text", value)
	pill.set_meta("kind", kind)
	pill.set_meta("until", Time.get_ticks_msec() + seconds * 1000.0)
	var tone: String = {"reward": "good", "error": "warn", "network": "wait"}.get(kind, "info")
	pill.draw.connect(func(): UiKit.draw_tone(pill, Vector2(30.0, pill.size.y * 0.5), 13.0, tone))
	var label := Style.label(value, 17, Style.IVORY, false, 0)
	label.add_theme_font_override("font", Style.BODY_FONT)
	# A short notice sits on a plate fitted to its words; a long one wraps across the column.
	if Style.BODY_FONT.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x > 560.0:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	else:
		pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pill.add_child(label)
	toasts.add_child(pill)
	while toasts.get_child_count() > 3:
		var oldest := toasts.get_child(0)
		toasts.remove_child(oldest)
		oldest.queue_free()

func build_banner() -> void:
	banner = Control.new()
	banner.name = "Banner"
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	banner.offset_left = -300
	banner.offset_right = 300
	banner.offset_top = 70
	banner.offset_bottom = 190
	add_child(banner)
	var column := VBoxContainer.new()
	banner_column = column
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", -10)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_child(column)
	var medal := Art.new("medallion", Vector2(150, 50))
	medal.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(medal)
	var plate := PanelContainer.new()
	banner_plate = plate
	plate.name = "BannerPlate"
	plate.add_theme_stylebox_override("panel", Style.green_banner())
	plate.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.draw.connect(draw_banner_ribbons)
	column.add_child(plate)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 0)
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(words)
	banner_title = Style.title("", 28)
	banner_title.name = "BannerTitle"
	banner_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	words.add_child(banner_title)
	banner_sub = Style.label("", 16, Style.IVORY, false, 4)
	banner_sub.add_theme_color_override("font_outline_color", Color("#0c2412"))
	banner_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	banner_sub.custom_minimum_size.x = 380
	words.add_child(banner_sub)
	banner.hide()

func draw_banner_ribbons() -> void:
	# Red ribbon tails behind the plate edges (art/18 centre), drawn in the plate's own space.
	var rect := Rect2(Vector2.ZERO, banner_plate.size)
	for side in [-1.0, 1.0]:
		var x: float = rect.position.x if side < 0 else rect.end.x
		var y := rect.position.y + 10.0
		var h := rect.size.y - 6.0
		var out: float = x + side * 30.0
		var tail := PackedVector2Array([Vector2(x, y), Vector2(out, y + 6.0), Vector2(out - side * 11.0, y + h * 0.55),
			Vector2(out, y + h), Vector2(x, y + h - 4.0)])
		banner_plate.draw_colored_polygon(tail, Color("#7d2026"))
		banner_plate.draw_polyline(PackedVector2Array([tail[0], tail[1], tail[2], tail[3], tail[4]]), Color("#c49a4f"), 2.0, true)

func show_banner(title: String, subtitle := "", seconds := 4.0) -> void:
	banner_title.text = title
	banner_sub.text = subtitle
	banner_sub.visible = not subtitle.is_empty()
	banner.show()
	toasts.offset_top = 196
	banner.modulate.a = 0.0
	var tween := create_tween()
	tween.tween_property(banner, "modulate:a", 1.0, 0.35)
	banner_until = Time.get_ticks_msec() + seconds * 1000.0 if seconds > 0.0 else INF
	banner.queue_redraw()

func hide_banner() -> void:
	banner_until = 0.0
	banner.hide()
	toasts.offset_top = 64

# ---------------------------------------------------------------- locked card (art/18 left)
func build_locked_card() -> void:
	locked_card = PanelContainer.new()
	locked_card.name = "LockedCard"
	locked_card.add_theme_stylebox_override("panel", Style.slate_card())
	locked_card.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(locked_card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	locked_card.add_child(column)
	var header := HBoxContainer.new()
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(header)
	var left_space := Control.new()
	left_space.custom_minimum_size = Vector2(40, 0)
	left_space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(left_space)
	var medal := Art.new("medallion", Vector2(170, 52))
	medal.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(medal)
	var close := Button.new()
	close.name = "LockedClose"
	close.text = "×"
	close.custom_minimum_size = Vector2(40, 40)
	close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	close.tooltip_text = text("button.close")
	close.accessibility_name = text("button.close")
	Style.close_style(close)
	close.pressed.connect(_on_locked_close)
	header.add_child(close)
	locked_title = Style.title(text("forest.locked.title"), 29)
	locked_title.name = "LockedTitle"
	locked_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(locked_title)
	locked_body = Style.label(text("forest.locked.body"), 19, Color("#efe2c6"), true, 0)
	locked_body.name = "LockedBody"
	locked_body.add_theme_font_override("font", Style.italic())
	locked_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	locked_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	locked_body.custom_minimum_size.x = 400
	column.add_child(locked_body)
	locked_progress = Style.label("", 16, UiKit.GOLD_DIM, true, 0)
	locked_progress.name = "LockedProgress"
	locked_progress.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(locked_progress)
	locked_cta = Button.new()
	locked_cta.name = "LockedCta"
	locked_cta.text = text("forest.locked.cta")
	locked_cta.custom_minimum_size = Vector2(300, 54)
	locked_cta.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	locked_cta.add_theme_font_override("font", Style.TITLE_FONT)
	locked_cta.add_theme_font_size_override("font_size", 22)
	Style.apply_button(locked_cta, "red")
	locked_cta.pressed.connect(func(): game.open_town_hall())
	column.add_child(locked_cta)
	locked_card.hide()

func show_locked(reason: String) -> void:
	locked_reason = reason
	if reason in ["unavailable", "error"]:
		locked_body.text = text("hud.unavailable") if reason == "unavailable" else game.client.load_error()
		locked_progress.hide()
		locked_cta.hide()
	else:
		locked_body.text = text("forest.locked.body")
		# Build 1025 (story chapters): the entrance names its condition, «Town Hall III».
		locked_progress.text = Lang.t("Условие: «Town Hall III» · ") + text("forest.locked.progress", {"level":clampi(game.client.hall_level() if game.client.known else game.main.hall_level(), 1, 3)})
		locked_progress.show()
		locked_cta.show()
	locked_card.show()
	locked_card.modulate.a = 0.0
	create_tween().tween_property(locked_card, "modulate:a", 1.0, 0.2)
	layout()

func hide_locked() -> void:
	locked_card.hide()

# ---------------------------------------------------------------- invite / battle header
func build_invite() -> void:
	invite_button = Button.new()
	invite_button.name = "IntroInvite"
	invite_button.custom_minimum_size = Vector2(250, 50)
	invite_button.add_theme_font_override("font", Style.TITLE_FONT)
	invite_button.add_theme_font_size_override("font_size", 19)
	Style.apply_button(invite_button, "red")
	invite_button.pressed.connect(func(): game.intro.invite_pressed())
	add_child(invite_button)
	invite_button.hide()

## Compact battle panel (art/08): one slim block at the top edge, left of the DRENOVAR resource
## row — name · timer · «Отступить» on one line, a thin HP bar, the current telegraph warning in
## one short line. It never covers the fight: the fight camera frames the boss below it.
func build_battle_header() -> void:
	battle_header = PanelContainer.new()
	battle_header.name = "BattleHeader"
	battle_header.add_theme_stylebox_override("panel", Style.leather_strip(Vector4(28, 7, 28, 8)))
	battle_header.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(battle_header)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 3)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	battle_header.add_child(column)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(row)
	battle_title = Style.label("", 16, UiKit.GOLD, true, 3)
	battle_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	battle_title.custom_minimum_size.x = 210
	battle_title.clip_text = true
	row.add_child(battle_title)
	battle_timer = Style.label("", 14, Color("#ffd49a"), false, 0)
	row.add_child(battle_timer)
	battle_retreat = Button.new()
	battle_retreat.text = text("boss.retreat")
	battle_retreat.custom_minimum_size = Vector2(0, 32)
	battle_retreat.add_theme_font_size_override("font_size", 13)
	Style.apply_button(battle_retreat, "leather")
	battle_retreat.pressed.connect(func(): game.request_action("retreat"))
	row.add_child(battle_retreat)
	battle_bar = ProgressBar.new()
	battle_bar.custom_minimum_size = Vector2(470, 10)
	battle_bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color("#b8352b")
	fill.border_color = Color("#e07a5c")
	fill.border_width_top = 1
	fill.set_corner_radius_all(5)
	fill.anti_aliasing = true
	var back := StyleBoxFlat.new()
	back.bg_color = Color("#1b100b")
	back.border_color = Color("#a88347")
	back.set_border_width_all(1)
	back.set_corner_radius_all(5)
	back.anti_aliasing = true
	battle_bar.add_theme_stylebox_override("fill", fill)
	battle_bar.add_theme_stylebox_override("background", back)
	standard_plate = battle_header.get_theme_stylebox("panel")
	standard_fill = fill
	standard_back = back
	battle_header.draw.connect(draw_legend)
	battle_bar.draw.connect(draw_vitality)
	column.add_child(battle_bar)
	battle_sub = Style.label("", 13, Color("#ffd49a"), false, 0)
	battle_sub.clip_text = true
	battle_sub.custom_minimum_size.x = 470
	column.add_child(battle_sub)
	battle_header.hide()

# The same interactive retreat button and ProgressBar are used for every
# encounter. The legendary frame is paint only, with actual 70/35% breakpoints.
var standard_plate: StyleBox
var standard_back: StyleBox
var standard_fill: StyleBox

func draw_legend() -> void:
	if not legendary_mode:return
	var w:=battle_header.size.x
	var h:=battle_header.size.y
	# Transparent wings, opaque under the words, clear of the arena.
	var dusk:=Color(.041,.026,.022,.91)
	var clear:=Color(.041,.026,.022,0.)
	for pair in [[-65.,33.,clear,dusk],[33.,w-33.,dusk,dusk],[w-33.,w+65.,dusk,clear]]:
		var a: float=pair[0]
		var b: float=pair[1]
		var l: Color=pair[2]
		var r: Color=pair[3]
		battle_header.draw_polygon(PackedVector2Array([Vector2(a,-16),Vector2(b,-16),Vector2(b,h-5),Vector2(a,h-5)]),PackedColorArray([l,r,r,l]))
		battle_header.draw_polygon(PackedVector2Array([Vector2(a,h-5),Vector2(b,h-5),Vector2(b,h+18),Vector2(a,h+18)]),PackedColorArray([l,r,clear,clear]))
	for side in [-1.,1.]:
		var x:=w*.5
		for strand in 3:
			var edge:=Vector2(x+side*(w*.5-17.+strand*9.),41.)
			battle_header.draw_polyline(PackedVector2Array([edge,edge+Vector2(side*21.,-6.-strand*3.),edge+Vector2(side*38.,-4.-strand*5.),edge+Vector2(side*53.,-12.-strand*7.)]),Color("#be9358"),1.4,true)
			battle_header.draw_line(Vector2(x+side*(149.-strand*5.),21.+strand*3.),Vector2(x+side*(164.-strand*4.),15.+strand*3.),Color("#cf9e61"),1.,true)

func jewel(center: Vector2, wide: float, tall: float, tint: Color) -> void:
	var corners:=PackedVector2Array([center+Vector2.LEFT*wide,center+Vector2.UP*tall,center+Vector2.RIGHT*wide,center+Vector2.DOWN*tall])
	battle_bar.draw_polygon(corners,PackedColorArray([tint,tint.lightened(.26),tint,tint.darkened(.5)]))

func draw_vitality() -> void:
	if not legendary_mode:return
	var w:=battle_bar.size.x
	var y:=battle_bar.size.y*.5
	var extent:=w*battle_bar.ratio
	for edge in [-1.,1.]:
		var v:=Vector2(0,y+edge*6.5)
		battle_bar.draw_line(v,v+Vector2(w,0),Color("#b89158"),1.5,true)
	battle_bar.draw_rect(Rect2(0,y-5.7,w,11.4),Color("#17080b"))
	if extent>0.:
		battle_bar.draw_rect(Rect2(0,y-5.,extent,10),Color("#771323"))
		battle_bar.draw_rect(Rect2(0,y-4.,extent,6),Color("#bb2032"))
		battle_bar.draw_rect(Rect2(0,y-3.5,extent,1.8),Color("#f1634b"))
		battle_bar.draw_rect(Rect2(maxf(0.,extent-2.),y-5.,minf(2.,extent),10),Color("#ffc88b"))
	for k in [.35,.70]:
		var x: float=w*k
		battle_bar.draw_line(Vector2(x,y-6.),Vector2(x,y+6.),Color("#461c12"),3.)
		for edge in [-1.,1.]:
			jewel(Vector2(x,y+edge*6.),3.9,4.,Color("#f0c480"))
	for x in [0.,w]:
		var center:=Vector2(x,y)
		jewel(center,16.,11.,Color("#a37544"))
		jewel(center,12.,8.,Color("#2d1a14"))
		jewel(center,8.,6.,Color("#c62732"))
		battle_bar.draw_circle(center+Vector2(-2.,-2.),1.6,Color("#ffdf9b"))

var legendary_mode := false
func legendary(active: bool) -> void:
	legendary_mode = active
	var row := battle_title.get_parent()
	row.move_child(battle_timer,0 if active else 1)
	battle_timer.custom_minimum_size.x = 100. if active else 0.
	battle_timer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if active else HORIZONTAL_ALIGNMENT_LEFT
	battle_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if active else HORIZONTAL_ALIGNMENT_LEFT
	battle_retreat.custom_minimum_size.x = 100. if active else 0.
	battle_title.add_theme_color_override("font_color",Color("#ffdda2") if active else UiKit.GOLD)
	var clear:=StyleBoxEmpty.new()
	var plate:=StyleBoxEmpty.new()
	plate.content_margin_top=1.
	plate.content_margin_bottom=6.
	battle_header.add_theme_stylebox_override("panel",plate if active else standard_plate)
	battle_bar.add_theme_stylebox_override("fill",clear if active else standard_fill)
	battle_bar.add_theme_stylebox_override("background",clear if active else standard_back)
	battle_bar.custom_minimum_size.x = 550. if active else 470.
	battle_sub.add_theme_constant_override("outline_size",3 if active else 0)
	battle_sub.add_theme_color_override("font_outline_color",Color("#140b0b"))
	battle_header.queue_redraw()
	battle_bar.queue_redraw()
	battle_title.add_theme_font_size_override("font_size",26 if active else 16)
	battle_sub.add_theme_font_size_override("font_size",16 if active else 13)
	battle_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if active else HORIZONTAL_ALIGNMENT_LEFT
	battle_title.custom_minimum_size.x = 273 if active else 210
	battle_bar.custom_minimum_size.y = 13 if active else 10
	battle_header.modulate.a = 1.
	layout()

func show_battle(title: String, hp: float, hp_max: float, sub: String, can_retreat: bool, timer := "") -> void:
	battle_title.text = title
	battle_bar.max_value = maxf(1.0, hp_max)
	battle_bar.value = clampf(hp, 0.0, battle_bar.max_value)
	battle_sub.text = sub
	battle_sub.visible = not sub.is_empty()
	battle_timer.text = timer
	battle_timer.visible = not timer.is_empty()
	battle_retreat.visible = can_retreat
	if not battle_header.visible:
		battle_header.show()
		layout()

func hide_battle() -> void:
	battle_header.hide()

# ---------------------------------------------------------------- off-screen target arrow
func set_arrow(target: Vector3, caption: String) -> void:
	arrow_target = target
	arrow_label = caption
	arrow.queue_redraw()

## Screen rectangles of the HUD the world's name plates and the guide arrow's caption keep off:
## the game's medallions, the task row and its hint, the battle header (grown by 4 px).
var hud_rects: Array[Rect2] = []

func collect_hud_rects() -> void:
	hud_rects.clear()
	var parts: Array = []
	for key in game.main.nav_buttons:
		parts.append(game.main.nav_buttons[key])
	parts.append_array([bar, hint, battle_header])
	for part: Variant in parts:
		if part is Control and is_instance_valid(part) and (part as Control).is_visible_in_tree():
			hud_rects.append((part as Control).get_global_rect().grow(4.0))

func draw_tags(camera: Camera3D) -> void:
	# Name plates over revealed places (site, Iskra, landmarks, boss) — readable from the top camera.
	var font: Font = Style.TITLE_FONT
	var view := get_viewport_rect().size
	var placed: Array[Rect2] = []
	for tag in game.actors.tags:
		var p: Vector3 = tag.position
		if camera.is_position_behind(p):
			continue
		var at := camera.unproject_position(p)
		if at.x < -40 or at.y < 40 or at.x > view.x + 40 or at.y > view.y - 100:
			continue
		var caption := String(tag.text)
		var kind := String(tag.get("kind", "site"))
		var size := 15 if kind in ["site", "boss"] else 14
		if kind == "site" and int(tag.get("step", 0)) > 0:
			caption += "  %d/5" % int(tag.step)
		var width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var box := Rect2(at - Vector2(width * 0.5 + 9, 13), Vector2(width + 18, 24))
		var origin_y := box.position.y
		for attempt in 6:
			var clash := false
			for other in placed:
				if other.intersects(box.grow(1.0)):
					clash = true
			if not clash:
				break
			var step := 27.0 * float(attempt / 2 + 1)
			box.position.y = origin_y + (step if attempt % 2 == 0 else -step)
		var blocked: bool = box.position.y > view.y - 118.0 or (game.mech.is_open() and box.position.x < 490.0)
		for rect in hud_rects:
			blocked = blocked or rect.intersects(box)
		if blocked:
			continue
		placed.append(box)
		at = box.position + Vector2(width * 0.5 + 9, 13)
		var fill := Color("#f1e3c1e6") if kind == "site" else (Color("#2a2219e0") if kind != "landmark" else Color("#3d2f14e8"))
		var ink := Color("#3a2716") if kind == "site" else Color("#f6ead0")
		arrow.draw_style_box(Style.frame(fill, fill.darkened(0.08), Color("#8b6a3c"), 6, 1, Vector4(0, 0, 0, 0)), box)
		arrow.draw_string(font, Vector2(box.position.x + 9, box.position.y + 17), caption, HORIZONTAL_ALIGNMENT_LEFT, -1, size, ink)
		if kind == "landmark":
			arrow.draw_circle(at + Vector2(0, 22), 5.0, Color(1.0, 0.8, 0.35, 0.6 + 0.4 * sin(Time.get_ticks_msec() / 200.0)))

func draw_arrow() -> void:
	var stage = game.main.stage
	if not is_instance_valid(stage) or not game.client.unlocked() or not game.city_active():
		return
	var camera: Camera3D = stage.camera
	collect_hud_rects()
	if game.actors != null and not game.intro.presenting():
		draw_tags(camera)
	if arrow_target == Vector3.INF or not bar.visible:
		return
	if camera.is_position_behind(arrow_target):
		return
	var at := camera.unproject_position(arrow_target)
	var view := get_viewport_rect().size
	# The tip stays above the bottom HUD (the medallions, the task row and its hint), with room for
	# its caption, which is drawn 48 px back from the tip (QA 1032-pc3: «Пункт приёма у поселения»
	# ran across «Строить», «Армия» and «Отчёты» while the people were led home).
	var floor_y := view.y - 120.0
	for rect in hud_rects:
		if rect.position.y > view.y * 0.5:
			floor_y = minf(floor_y, rect.position.y - 34.0)
	var margin := Rect2(Vector2(70, 110), Vector2(view.x - 140.0, maxf(80.0, floor_y - 110.0)))
	if margin.has_point(at):
		return
	var center := view * 0.5
	var direction := (at - center).normalized()
	var limit := INF
	for axis in 2:
		if absf(direction[axis]) > 0.0001:
			var edge: float = (margin.end[axis] if direction[axis] > 0 else margin.position[axis]) - center[axis]
			limit = minf(limit, edge / direction[axis])
	var tip := center + direction * limit
	var pulse := 0.75 + 0.25 * sin(Time.get_ticks_msec() / 260.0)
	var side := Vector2(-direction.y, direction.x)
	var shape := PackedVector2Array([tip, tip - direction * 26.0 + side * 15.0, tip - direction * 18.0, tip - direction * 26.0 - side * 15.0])
	arrow.draw_colored_polygon(shape, Color(1.0, 0.8, 0.35, 0.92 * pulse))
	arrow.draw_polyline(PackedVector2Array([shape[0], shape[1], shape[2], shape[3], shape[0]]), Color("#4a2e10"), 2.0, true)
	if not arrow_label.is_empty():
		var font := get_theme_default_font()
		var width := font.get_string_size(arrow_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		var anchor := tip - direction * 48.0 - Vector2(width * 0.5, -5)
		anchor.x = clampf(anchor.x, 8.0, view.x - width - 8.0)
		arrow.draw_string_outline(font, anchor, arrow_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color("#120d08"))
		arrow.draw_string(font, anchor, arrow_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("#ffe6b0"))

# ---------------------------------------------------------------- layout and per-frame
func nav_left_edge() -> float:
	var nav: Dictionary = game.main.nav_buttons
	var left := get_viewport_rect().size.x - SafeArea.right(52.0)
	for key in nav:
		var control: Control = nav[key]
		if is_instance_valid(control) and control.is_visible_in_tree():
			left = minf(left, control.get_parent().get_global_rect().position.x)
	return left

func layout() -> void:
	if bar == null:
		return
	var view := get_viewport_rect().size
	var right_edge := nav_left_edge() - 12.0
	# The row starts where the HUD's frame starts: 52 units or the safe area (1023).
	var row_left := SafeArea.left(52.0)
	row_width = maxf(right_edge - row_left, 300.0)
	# The boss pays two seven-digit amounts. At the standard 810-unit width the
	# chest and caption fit above all five amounts inside the same 84-unit plate.
	compact = row_width < 1060.0
	strip_layout.vertical = compact
	strip_layout.add_theme_constant_override("separation", 2 if compact else 6)
	strip_cells.add_theme_constant_override("separation", 3 if compact else 6)
	reward_caption.visible = not reward_caption.text.is_empty()
	reward_caption.add_theme_font_size_override("font_size", 12 if compact else 13)
	strip_chest.custom_minimum_size = Vector2(22, 22) if compact else Vector2(36, 40)
	# On deeper side insets reclaim the decorative pennant before losing any
	# of the five resource columns. Keep the title and progress at full size.
	task_icon.visible = row_width >= 760.0
	task_card.custom_minimum_size.x = 184.0 if compact else 200.0
	if not task_icon.visible:
		task_card.custom_minimum_size.x -= 48.0
	for key in reward_cells:
		reward_cells[key].custom_minimum_size.x = 36.0 if compact else 46.0
	route_button.custom_minimum_size.x = 70.0 if compact else 76.0
	squad_button.custom_minimum_size.x = 66.0 if compact else 72.0
	continue_button.custom_minimum_size.x = 100.0 if compact else 108.0
	task_dots.custom_minimum_size.x = dot_width()
	bar.add_theme_constant_override("separation", 6 if compact else 8)
	for key in reward_amounts:
		reward_amounts[key].add_theme_font_size_override("font_size", 12 if compact else 14)
	reward_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Even 100-unit insets on both sides of the 1366 canvas leave 714 units.
	reward_strip.visible = row_width >= 714.0
	format_rewards()
	bar.position = Vector2(row_left, view.y - 84 - SafeArea.bottom(8.0))
	bar.size = Vector2(row_width, 84)
	fit_bar.call_deferred()
	layout_hint()
	if locked_card.visible:
		locked_card.reset_size()
		var card := locked_card.get_combined_minimum_size()
		locked_card.position = Vector2((view.x - card.x) * 0.5, view.y - card.y - 110.0)
	invite_button.reset_size()
	invite_button.position = Vector2((view.x - invite_button.size.x) * 0.5, 70)
	if battle_header.visible:
		battle_header.reset_size()
		var size_now := battle_header.get_combined_minimum_size()
		# Top edge, between the profile button and the resource row (≈ 57 % of the width).
		var lane_left := 150.0
		var lane_right := maxf(lane_left + size_now.x, view.x * 0.56)
		battle_header.position = Vector2((view.x-size_now.x)*.5,9.) if legendary_mode else Vector2(lane_left + (lane_right - lane_left - size_now.x) * 0.5, 6)
	last_nav_edge = right_edge
	last_safe_revision = SafeArea.revision

func layout_hint() -> void:
	if hint == null:
		return
	hint.reset_size()
	var width := minf(780.0, bar.size.x)
	hint_label.custom_minimum_size.x = width - 30.0 - 40.0
	hint.reset_size()
	hint.position = Vector2(bar.position.x, bar.position.y - hint.get_combined_minimum_size().y - 8.0)

func tick(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if bar.visible and (absf(nav_left_edge() - 12.0 - last_nav_edge) > 0.5 or last_safe_revision != SafeArea.revision):
		layout()
	for pill in toasts.get_children():
		var until := float(pill.get_meta("until", 0))
		if now > until:
			pill.modulate.a = maxf(0.0, pill.modulate.a - 0.05)
			if pill.modulate.a <= 0.01:
				pill.queue_free()
	if banner.visible and now > banner_until:
		banner.modulate.a = maxf(0.0, banner.modulate.a - 0.04)
		if banner.modulate.a <= 0.01:
			hide_banner()
	arrow.queue_redraw()
	if sending_on and is_instance_valid(sending_dots):
		sending_dots.queue_redraw()
