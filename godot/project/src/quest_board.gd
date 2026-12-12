extends VBoxContainer
## The quest board on the settlement screen (build 1034): under the profile, a small medallion
## (a scroll in a gilt diamond) with a red count of finished quests whose reward waits, and a
## chevron; they open a compact window with the three quests the player works on now, each with its hint (what to tap and why), its progress, its reward and one
## button: «Claim» (gold, the reward flies to the counters) or «Go» (the building, its glowing plots,
## the barracks, the hunt or the queues). Finished quests rise to the top. The header shows the
## chapter, how many rewards were taken and «All» (the full list, src/v6_economy.gd objectives).
## Open or closed is remembered in user://hud.cfg (open on the first launch).
## Data and texts: src/quest_book.gd. Rewards are credited only by the server (starter71).

const Lang = preload("res://src/i18n/loc.gd")
const UiKit = preload("res://src/ui_kit.gd")
const QuestBook = preload("res://src/quest_book.gd")

const WIDTH := 440.0
const ROWS := 3
const HUD_STATE := "user://hud.cfg"

var ui: Node                     # src/main.gd
var header_chapter: Label
var header_count: Label
var all_button: Button
var rows_box: VBoxContainer
var folded := false
var claiming := {}
var shown_ids: Array = []
var signature := ""
var pulse := 0.0
## Finished quests whose reward waits (set by refresh; the medallion's red count).
var ready_count := 0

var window: PanelContainer
var medallion: Button
var chevron: Button

func attach(main: Node, parent: Container) -> void:
	ui = main
	name = "QuestBoard"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	add_theme_constant_override("separation", 6)
	add_child(make_medallion_row())
	window = PanelContainer.new()
	window.name = "QuestWindow"
	window.mouse_filter = Control.MOUSE_FILTER_STOP
	window.custom_minimum_size = Vector2(WIDTH, 0)
	window.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(0.085, 0.06, 0.035, 0.9)
	plate.border_color = Color("#a8803f")
	plate.set_border_width_all(1)
	plate.set_corner_radius_all(12)
	plate.shadow_color = Color(0, 0, 0, 0.38)
	plate.shadow_size = 6
	plate.content_margin_left = 12
	plate.content_margin_right = 10
	plate.content_margin_top = 8
	plate.content_margin_bottom = 10
	window.add_theme_stylebox_override("panel", plate)
	add_child(window)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	window.add_child(column)
	column.add_child(make_header())
	rows_box = VBoxContainer.new()
	rows_box.name = "QuestRows"
	rows_box.add_theme_constant_override("separation", 6)
	rows_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(rows_box)
	var saved := ConfigFile.new()
	if saved.load(HUD_STATE) == OK:
		folded = bool(saved.get_value("hud", "quests_folded", false))
	parent.add_child(self)
	hide()
	set_process(true)

## The medallion: a gilt diamond with the quest scroll, the red count of waiting rewards on its
## corner (it glows while there is one), and the chevron that opens or closes the window.
func make_medallion_row() -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 2)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	medallion = Button.new()
	medallion.name = "QuestMedallion"
	medallion.flat = true
	medallion.focus_mode = Control.FOCUS_NONE
	medallion.custom_minimum_size = Vector2(62, 62)
	medallion.tooltip_text = Lang.t("Задания")
	medallion.accessibility_name = Lang.t("Задания")
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		medallion.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	medallion.pressed.connect(toggle_fold)
	medallion.draw.connect(draw_medallion)
	line.add_child(medallion)
	chevron = Button.new()
	chevron.name = "QuestChevron"
	chevron.flat = true
	chevron.focus_mode = Control.FOCUS_NONE
	chevron.custom_minimum_size = Vector2(28, 62)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		chevron.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	chevron.pressed.connect(toggle_fold)
	chevron.draw.connect(draw_chevron)
	line.add_child(chevron)
	return line

func draw_medallion() -> void:
	var c := medallion.size * 0.5
	var ready := ready_count
	var glow := 0.5 + 0.5 * sin(pulse * 4.0)
	var r := 24.0
	var diamond := func(radius: float) -> PackedVector2Array:
		# A diamond with softened corners (eight points).
		var cut := radius * 0.22
		return PackedVector2Array([c + Vector2(-cut, -radius + cut), c + Vector2(cut, -radius + cut), c + Vector2(radius - cut, -cut),
			c + Vector2(radius - cut, cut), c + Vector2(cut, radius - cut), c + Vector2(-cut, radius - cut), c + Vector2(-radius + cut, cut),
			c + Vector2(-radius + cut, -cut)])
	if ready > 0:
		medallion.draw_colored_polygon(diamond.call(r + 5.0 + glow * 2.0), Color(1.0, 0.78, 0.3, 0.22 + 0.22 * glow))
	medallion.draw_colored_polygon(diamond.call(r + 2.0), Color(0, 0, 0, 0.45))
	medallion.draw_colored_polygon(diamond.call(r), Color("#f0c869") if ready > 0 else Color("#c99a4a"))
	medallion.draw_colored_polygon(diamond.call(r - 3.0), Color("#5a3d1b"))
	medallion.draw_colored_polygon(diamond.call(r - 5.0), Color("#2b1c0e"))
	var art := UiKit.tex("kit_emb_scroll")
	if art != null:
		medallion.draw_texture_rect(art, Rect2(c - Vector2(15, 15), Vector2(30, 30)), false, Color(1.0, 0.97, 0.9))
	if ready > 0:
		var at := c + Vector2(17, -18)
		medallion.draw_circle(at, 11.5, Color(0, 0, 0, 0.4))
		medallion.draw_circle(at, 10.5, Color("#d6261f").lerp(Color("#ff4a3a"), glow * 0.5))
		medallion.draw_arc(at, 10.5, 0.0, TAU, 24, Color("#ffd9a0"), 1.2, true)
		var text := str(ready) if ready < 10 else "9+"
		var font: Font = UiKit.LABEL_FONT
		var size := 14 if ready < 10 else 12
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		medallion.draw_string(font, at + Vector2(-width * 0.5, 5.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, Color.WHITE)

func draw_chevron() -> void:
	var c := chevron.size * 0.5
	chevron.draw_circle(c, 11.0, Color(0.08, 0.055, 0.03, 0.85))
	chevron.draw_arc(c, 11.0, 0.0, TAU, 24, Color("#a8803f"), 1.2, true)
	var points := PackedVector2Array([c + Vector2(-4.5, -2), c + Vector2(0, 2.5), c + Vector2(4.5, -2)]) if folded else \
		PackedVector2Array([c + Vector2(-4.5, 2), c + Vector2(0, -2.5), c + Vector2(4.5, 2)])
	chevron.draw_polyline(points, Color("#f7e2ad"), 2.0, true)

func make_header() -> Control:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", -3)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(words)
	var eyebrow := Label.new()
	eyebrow.text = Lang.t("ЗАДАНИЯ")
	eyebrow.add_theme_font_override("font", UiKit.LABEL_FONT)
	eyebrow.add_theme_font_size_override("font_size", 12)
	eyebrow.add_theme_color_override("font_color", Color("#d9b46a"))
	eyebrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(eyebrow)
	header_chapter = Label.new()
	header_chapter.name = "QuestChapter"
	header_chapter.add_theme_font_override("font", UiKit.LABEL_FONT)
	header_chapter.add_theme_font_size_override("font_size", 16)
	header_chapter.add_theme_color_override("font_color", UiKit.IVORY)
	header_chapter.clip_text = true
	header_chapter.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header_chapter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(header_chapter)
	header_count = Label.new()
	header_count.name = "QuestCount"
	header_count.add_theme_font_override("font", UiKit.LABEL_FONT)
	header_count.add_theme_font_size_override("font_size", 14)
	header_count.add_theme_color_override("font_color", Color("#f7e2ad"))
	header_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header_count.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(header_count)
	all_button = small_button(Lang.t("Все"), Lang.t("Все задания и награды"))
	all_button.name = "QuestAll"
	all_button.pressed.connect(open_all)
	head.add_child(all_button)
	return head

func small_button(text: String, tip: String) -> Button:
	var control := Button.new()
	control.text = text
	control.tooltip_text = tip
	control.accessibility_name = tip
	control.focus_mode = Control.FOCUS_NONE
	control.custom_minimum_size = Vector2(58, 30)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	control.add_theme_font_override("font", UiKit.LABEL_FONT)
	control.add_theme_font_size_override("font_size", 15)
	var normal := UiKit.flat(Color(1, 1, 1, 0.07), Color("#8c6a3c"), 8, Vector2(10, 3))
	var hover := UiKit.flat(Color(1, 1, 1, 0.14), Color("#d9b46a"), 8, Vector2(10, 3))
	for state in ["normal", "focus", "disabled"]:
		control.add_theme_stylebox_override(state, normal)
	for state in ["hover", "pressed", "hover_pressed"]:
		control.add_theme_stylebox_override(state, hover)
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		control.add_theme_color_override(state, Color("#f7e2ad"))
	return control

# ------------------------------------------------------------------ state

func current_steps() -> Array:
	if ui == null or not ui.state is Dictionary:
		return []
	return QuestBook.steps_of(ui.state)

func wanted_visible(steps: Array) -> bool:
	if ui == null or String(ui.map_name) != "city" or steps.is_empty():
		return false
	if steps.all(func(s): return s.get("claimed", false)):
		return false
	var story: Node = ui.get("story_flow")
	if story != null and (not (story.story as Dictionary).is_empty() or story.playing()):
		return false
	var accounts: Variant = ui.get("account_flow")
	if accounts != null and accounts.first_launch:
		return false
	if was_placing:
		return false
	return true

## Called by the story flow after every confirmed state and on a change of map.
func refresh() -> void:
	var steps := current_steps()
	visible = wanted_visible(steps)
	if not visible:
		return
	var total := steps.size()
	var done := QuestBook.claimed_count(steps)
	var ready := QuestBook.claimable_count(steps)
	ready_count = ready
	var picked := QuestBook.shown(steps, ROWS)
	var chapter := int(picked[0].get("chapter", 1)) if not picked.is_empty() else 1
	header_chapter.text = "%s. %s" % [QuestBook.ROMAN[clampi(chapter, 1, 5) - 1], QuestBook.chapter_name(chapter)]
	header_count.text = "%d/%d" % [done, total]
	window.visible = not folded
	var tip := Lang.t("Задания: %d/%d") % [done, total]
	if ready > 0:
		tip += " · " + Lang.t("награды ждут: %d") % ready
	medallion.tooltip_text = tip
	medallion.accessibility_name = tip
	medallion.queue_redraw()
	chevron.queue_redraw()
	var next := JSON.stringify([picked, folded, claiming.keys(), Lang.language])
	if next == signature:
		return
	signature = next
	for child in rows_box.get_children():
		rows_box.remove_child(child)
		child.queue_free()
	shown_ids.clear()
	for step: Dictionary in picked:
		rows_box.add_child(make_row(step))
		shown_ids.append(str(step.get("id", "")))

var was_placing := false

func _process(delta: float) -> void:
	# While a building is placed or moved the board steps aside (it covered glowing plots).
	var panels: Variant = ui.get("v6_panels") if ui != null else null
	var placing: bool = panels != null and panels.build != null and panels.build.placing_active()
	if placing != was_placing:
		was_placing = placing
		refresh()
	if not visible:
		return
	pulse += delta
	if ready_count > 0:
		medallion.queue_redraw()
	for row in rows_box.get_children():
		if row.has_meta("claim"):
			var claim: Button = row.get_meta("claim")
			if is_instance_valid(claim) and not claim.disabled:
				claim.self_modulate = Color(1, 1, 1).lerp(Color(1.25, 1.15, 0.85), 0.5 + 0.5 * sin(pulse * 4.0))

# ------------------------------------------------------------------ a quest row

func make_row(step: Dictionary) -> Control:
	var id := str(step.get("id", ""))
	var claimable := bool(step.get("claimable", false))
	var locked := bool(step.get("locked", false))
	var row := PanelContainer.new()
	row.name = "Quest_" + id
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	var plate := StyleBoxFlat.new()
	plate.bg_color = Color(0.32, 0.24, 0.08, 0.55) if claimable else Color(1, 1, 1, 0.045)
	plate.border_color = Color("#e9c15f") if claimable else Color(1, 1, 1, 0.08)
	plate.set_border_width_all(1)
	plate.set_corner_radius_all(9)
	plate.content_margin_left = 8
	plate.content_margin_right = 8
	plate.content_margin_top = 6
	plate.content_margin_bottom = 6
	row.add_theme_stylebox_override("panel", plate)
	row.tooltip_text = QuestBook.hint(step)
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 9)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line)
	var medal := Control.new()
	medal.custom_minimum_size = Vector2(42, 42)
	medal.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	medal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var art := QuestBook.emblem(step)
	medal.draw.connect(func():
		var c := Vector2(21, 21)
		medal.draw_circle(c, 21, Color("#e0b23e") if claimable else Color("#8c6a3c"))
		medal.draw_circle(c, 19, Color("#2a1d10"))
		if art != null:
			medal.draw_texture_rect(art, Rect2(c - Vector2(15, 15), Vector2(30, 30)), false, Color(1, 1, 1, 0.55 if locked else 1.0)))
	line.add_child(medal)
	var words := VBoxContainer.new()
	words.add_theme_constant_override("separation", 1)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.add_child(words)
	var title := Label.new()
	title.name = "Title"
	title.text = QuestBook.title(step)
	title.add_theme_font_override("font", UiKit.LABEL_FONT)
	title.add_theme_font_size_override("font_size", 16)
	title.add_theme_color_override("font_color", UiKit.GOLD if claimable else UiKit.IVORY)
	title.add_theme_color_override("font_outline_color", Color("#120c07"))
	title.add_theme_constant_override("outline_size", 2)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.max_lines_visible = 2
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(title)
	var hint := Label.new()
	hint.name = "Hint"
	if claimable:
		hint.text = Lang.t("Выполнено! Заберите награду.")
	elif locked:
		hint.text = QuestBook.locked_line(step)
	else:
		hint.text = QuestBook.hint(step)
	hint.add_theme_font_override("font", UiKit.LABEL_FONT)
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color("#a6e08f") if claimable else Color(0.93, 0.87, 0.76, 0.78))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.max_lines_visible = 2
	hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hint.custom_minimum_size.x = 200
	hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(hint)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 8)
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(foot)
	var reward: Dictionary = step.get("reward", {})
	for resource: String in QuestBook.RESOURCES:
		var amount := int(reward.get(resource, 0))
		if amount <= 0:
			continue
		var chip := HBoxContainer.new()
		chip.add_theme_constant_override("separation", 2)
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon := TextureRect.new()
		icon.texture = ui.resource_icons.get(resource)
		icon.custom_minimum_size = Vector2(18, 18)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(icon)
		var value := Label.new()
		value.text = "+" + ui.format_balance(amount)
		value.add_theme_font_override("font", UiKit.LABEL_FONT)
		value.add_theme_font_size_override("font_size", 13)
		value.add_theme_color_override("font_color", Color("#bfe7a3"))
		value.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(value)
		chip.tooltip_text = "%s +%s" % [ui.RESOURCE_NAMES.get(resource, resource), ui.format_balance(amount)]
		foot.add_child(chip)
	var progress := QuestBook.progress_text(step)
	if not progress.is_empty() and not claimable:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		foot.add_child(spacer)
		var count := Label.new()
		count.name = "Progress"
		count.text = progress
		count.add_theme_font_override("font", UiKit.LABEL_FONT)
		count.add_theme_font_size_override("font_size", 13)
		count.add_theme_color_override("font_color", Color("#f7e2ad"))
		count.mouse_filter = Control.MOUSE_FILTER_IGNORE
		foot.add_child(count)
	var action := Button.new()
	action.focus_mode = Control.FOCUS_NONE
	action.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if claimable:
		action.name = "Claim"
		action.text = Lang.t("Забрать")
		UiKit.style_button(action, "green", 16)
		action.disabled = claiming.has(id)
		action.pressed.connect(claim.bind(step, row))
		row.set_meta("claim", action)
	else:
		action.name = "Go"
		action.text = Lang.t("Перейти")
		UiKit.style_button(action, "tertiary" if locked else "primary", 15)
		action.pressed.connect(func(): QuestBook.go(ui, step))
	action.custom_minimum_size = Vector2(98, 40)
	action.tooltip_text = QuestBook.hint(step)
	line.add_child(action)
	return row

# ------------------------------------------------------------------ actions

func toggle_fold() -> void:
	folded = not folded
	var saved := ConfigFile.new()
	saved.load(HUD_STATE)
	saved.set_value("hud", "quests_folded", folded)
	saved.save(HUD_STATE)
	signature = ""
	refresh()

func open_all() -> void:
	var panels: Variant = ui.get("v6_panels")
	if panels != null:
		panels.objectives()

## Claim: the button turns off at once (a second tap sends nothing), the server credits the reward
## once; on success the amounts fly from the row to the resource counters.
func claim(step: Dictionary, row: Control) -> void:
	var id := str(step.get("id", ""))
	if claiming.has(id):
		return
	claiming[id] = true
	if row.has_meta("claim"):
		var button: Button = row.get_meta("claim")
		button.disabled = true
		button.text = "…"
	var origin := row.get_global_rect().get_center() if is_instance_valid(row) else global_position
	var accepted: bool = await ui.command({"kind": "starter71", "objectiveId": id})
	claiming.erase(id)
	if accepted:
		Sound.ui("reward")
		fly_rewards(step.get("reward", {}), origin)
		var parts: PackedStringArray = []
		for resource: String in QuestBook.RESOURCES:
			var amount := int(step.get("reward", {}).get(resource, 0))
			if amount > 0:
				parts.append("+%s %s" % [ui.format_balance(amount), ui.RESOURCE_NAMES.get(resource, resource)])
		ui.message.text = Lang.t("Награда получена: %s") % ", ".join(parts)
	signature = ""
	refresh()

## The reward's amounts rise from the quest and fly to their counters, which pop when they land.
func fly_rewards(reward: Dictionary, origin: Vector2) -> void:
	var layer: CanvasLayer = ui.hud
	var delay := 0.0
	for resource: String in QuestBook.RESOURCES:
		var amount := int(reward.get(resource, 0))
		if amount <= 0:
			continue
		var target_button: Control = ui.resource_buttons.get(resource)
		var chip := HBoxContainer.new()
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_theme_constant_override("separation", 3)
		var icon := TextureRect.new()
		icon.texture = ui.resource_icons.get(resource)
		icon.custom_minimum_size = Vector2(30, 30)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		chip.add_child(icon)
		var value := Label.new()
		value.text = "+" + ui.format_balance(amount)
		value.add_theme_font_override("font", UiKit.LABEL_FONT)
		value.add_theme_font_size_override("font_size", 22)
		value.add_theme_color_override("font_color", Color("#c8f5a6"))
		value.add_theme_color_override("font_outline_color", Color("#120c07"))
		value.add_theme_constant_override("outline_size", 5)
		chip.add_child(value)
		layer.add_child(chip)
		chip.position = origin - Vector2(40, 16)
		chip.modulate.a = 0.0
		var end := (target_button.get_global_rect().get_center() - Vector2(30, 16)) if is_instance_valid(target_button) else origin - Vector2(0, 200)
		var tween := chip.create_tween()
		tween.tween_interval(delay)
		tween.tween_property(chip, "modulate:a", 1.0, 0.12)
		tween.parallel().tween_property(chip, "position:y", chip.position.y - 26.0, 0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(chip, "position", end, 0.55).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		tween.parallel().tween_property(chip, "scale", Vector2(0.7, 0.7), 0.55)
		tween.tween_callback(func():
			if is_instance_valid(target_button):
				target_button.pivot_offset = target_button.size * 0.5
				var pop := target_button.create_tween()
				pop.tween_property(target_button, "scale", Vector2(1.15, 1.15), 0.08)
				pop.tween_property(target_button, "scale", Vector2.ONE, 0.16))
		tween.tween_property(chip, "modulate:a", 0.0, 0.12)
		tween.tween_callback(chip.queue_free)
		delay += 0.08
