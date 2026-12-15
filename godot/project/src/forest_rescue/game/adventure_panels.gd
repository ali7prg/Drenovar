extends RefCounted
## Adventure panels built inside the existing DRENOVAR modal (main.open_modal), so they keep
## the game's look, scrolling and touch handling: route, squad formation, journal (12 sites,
## captives, testimony), reward reserve (escrow) with claim and auto-refill, site, horse, boss,
## battle result. All strings come from the authored JSON files (see adventure_content.gd).
const Lang = preload("res://src/i18n/loc.gd")

const Style = preload("res://src/forest_rescue/game/hud_style.gd")
const UiKit = preload("res://src/ui_kit.gd")
const CreatureVisuals = preload("res://src/creature_visuals.gd")
const BeastCard = preload("res://src/beast_card.gd")
## Premium UI stage 4b (ui_premium/STAGE4B.md): the journal opens on a carved oak band with the
## campaign's two counts, its acts under rushnyk headings and its places on linen cards (a gold
## rim once the place is done); the reward reserve is one ledger card. Every text stays a Label
## or a Button (tests and accessibility read them); kit_more.gd is loaded when the journal opens.
const KIT_MORE := "res://src/kit_more.gd"
const RESOURCE_ORDER := ["food", "wood", "stone", "iron", "coins"]
const ROMAN := ["I", "II", "III", "IV"]
## The four circles of the forest in words (the display font draws I as a stroke like «l»).
const CIRCLES := ["Первый круг леса", "Второй круг леса", "Третий круг леса", "Четвёртый круг леса"]
## Forest squad roster (production server, 2026-11-21): only these five units can join the squad; any
## other unit the city owns is never offered here.
const RECRUIT_ORDER := ["ENG-01", "ENG-02", "ENG-03", "ENG-04", "ENG-06"]

var game: Node
var main: Node
var content
var client

func _init(owner_game: Node) -> void:
	game = owner_game
	main = owner_game.main
	content = owner_game.content
	client = owner_game.client

func t(key: String, args := {}) -> String:
	return content.text(key, args)

func body_label(value: String, size := 18, color := Color("#2b2016")) -> Label:
	var label := Label.new()
	label.text = value
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	main.modal_body.add_child(label)
	return label

## A section title between the rushnyk bands of UiKit.section_header (the words stay a Label).
func heading(value: String) -> Label:
	var label := body_label(value, 21, Color("#5a3510"))
	label.add_theme_font_override("font", Style.TITLE_FONT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.custom_minimum_size.y = 36
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.draw.connect(draw_heading_bands.bind(label))
	return label

func draw_heading_bands(label: Label) -> void:
	if label.get_line_count() > 1:
		return
	var font := label.get_theme_font("font")
	var half := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 21).x * 0.5
	var centre := label.size.x * 0.5
	var mid := floorf(label.size.y * 0.5)
	var stitch := UiKit.tex("kit_stitch")
	var rosette := UiKit.tex("kit_rosette")
	for side: float in [-1.0, 1.0]:
		var inner := centre + side * (half + 12.0)
		var outer := 0.0 if side < 0.0 else label.size.x
		var rose_inner := Rect2(inner - (13.0 if side < 0.0 else 0.0), mid - 6.5, 13.0, 13.0)
		var rose_outer := Rect2(outer - (0.0 if side < 0.0 else 13.0), mid - 6.5, 13.0, 13.0)
		var from := minf(rose_inner.position.x, rose_outer.position.x) + 13.0
		var to := maxf(rose_inner.position.x, rose_outer.position.x)
		if to - from > 4.0:
			label.draw_texture_rect(stitch, Rect2(from, mid - 6.0, to - from, 12.0), true, Color(1, 1, 1, 0.9))
		if to - from > -13.0:
			label.draw_texture_rect(rosette, rose_inner, false)
			label.draw_texture_rect(rosette, rose_outer, false)

## "Заданий спасения: 6/60" → ["6/60", "Заданий спасения"] for a StatBand cell.
func stat_cell(icon: String, line: String) -> Array:
	var caption := line.get_slice(":", 0).strip_edges()
	var value := line.substr(line.find(":") + 1).strip_edges() if line.contains(":") else line
	return [UiKit.tex(icon), value, caption]

func action(caption: String, callable: Callable, enabled := true, primary := false) -> Button:
	if primary:
		return main.panel_action(main.modal_body, caption, callable, enabled)
	return main.button(main.modal_body, caption, callable, enabled)

func close_then(callable: Callable) -> Callable:
	return func():
		main.close_modal()
		callable.call()

# ------------------------------------------------------------------ shared pieces of the forest windows
## Five (or n) task pips: gold beads for the tasks done, dark sockets for the rest.
class Pips extends Control:
	var step := 0
	var total := 5
	var bead := 6.0

	func _init(done := 0, count := 5, radius := 6.0) -> void:
		step = done
		total = count
		bead = radius
		custom_minimum_size = Vector2(count * (radius * 2.0 + 5.0) + 2.0, radius * 2.0 + 6.0)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var gap := bead * 2.0 + 5.0
		var y := size.y * 0.5
		var x0 := (size.x - gap * (total - 1)) * 0.5
		draw_line(Vector2(x0, y), Vector2(x0 + gap * (total - 1), y), Color(0.55, 0.37, 0.13, 0.55), 2.0, true)
		for i in total:
			var c := Vector2(x0 + gap * i, y)
			if i < step:
				draw_circle(c, bead + 2.0, Color(1.0, 0.78, 0.32, 0.25), true, -1.0, true)
				draw_circle(c, bead, Color("#f2b23a"), true, -1.0, true)
				draw_circle(c + Vector2(-1.6, -1.6), bead * 0.38, Color("#fff1c4"), true, -1.0, true)
				draw_arc(c, bead, 0, TAU, 20, Color("#8a5a14"), 1.2, true)
			else:
				draw_circle(c, bead, Color("#e7d8b8"), true, -1.0, true)
				draw_arc(c, bead, 0, TAU, 20, Color("#a98049"), 1.2, true)

## A bronze medallion: an emblem, or a number/numeral struck in its face; gold when `gold`.
class Medal extends Control:
	var emblem: Texture2D
	var numeral := ""
	var gold := false
	var dim := false

	func _init(d := 46.0) -> void:
		custom_minimum_size = Vector2(d, d)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var d := minf(size.x, size.y)
		var centre := size * 0.5
		var tone := Color(0.72, 0.7, 0.68) if dim else Color.WHITE
		draw_circle(centre + Vector2(0, 2), d * 0.5 + 1.5, Color(0, 0, 0, 0.28), true, -1.0, true)
		draw_texture_rect(UiKit.tex("kit_rail_on" if gold else "kit_rail"), Rect2(centre - Vector2(d, d) * 0.5, Vector2(d, d)), false, tone)
		if emblem != null:
			var side := d * 0.58
			draw_texture_rect(emblem, Rect2(centre - Vector2(side, side) * 0.5, Vector2(side, side)), false, tone)
		elif not numeral.is_empty():
			var font: Font = UiKit.TITLE_FONT
			var px := int(d * 0.42)
			var w := font.get_string_size(numeral, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
			var at := Vector2(centre.x - w.x * 0.5, centre.y + font.get_ascent(px) * 0.5 - font.get_descent(px) * 0.25)
			draw_string_outline(font, at, numeral, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 4, UiKit.SHADE)
			draw_string(font, at, numeral, HORIZONTAL_ALIGNMENT_LEFT, -1, px, UiKit.GOLD if not dim else Color("#d9ccb4"))

static var chip_styles := {}

## A small rounded tag (a person, the seal, a state): parchment, bronze, green or red tone.
static func chip_style(tone: String) -> StyleBoxFlat:
	if chip_styles.has(tone):
		return chip_styles[tone]
	var box := StyleBoxFlat.new()
	var fills := {"paper": [Color("#f3e7cb"), Color("#c09a5c")], "bronze": [Color("#7a5222"), Color("#e2bd75")],
		"green": [Color("#2f6e36"), Color("#9fd08f")], "dark": [Color("#3a2a1a"), Color("#b48a4e")],
		"red": [Color("#8c2a22"), Color("#f0a27f")]}
	var pair: Array = fills.get(tone, fills.paper)
	box.bg_color = pair[0]
	box.border_color = pair[1]
	box.set_border_width_all(1)
	box.set_corner_radius_all(12)
	box.corner_detail = 6
	box.anti_aliasing = true
	box.content_margin_left = 10
	box.content_margin_right = 10
	box.content_margin_top = 3
	box.content_margin_bottom = 4
	chip_styles[tone] = box
	return box

func chip(parent: Node, value: String, tone := "paper", font_size := 14) -> PanelContainer:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", chip_style(tone))
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var label := Label.new()
	label.text = value
	label.add_theme_font_override("font", Style.TITLE_FONT)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", UiKit.INK if tone == "paper" else Color("#fff4dc"))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(label)
	parent.add_child(box)
	return box

func text_label(parent: Node, value: String, font_size := 16, color := UiKit.INK, font: Font = null, wrap := true) -> Label:
	var label := Label.new()
	label.text = value
	if font != null:
		label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label

## A small-caps bronze line over a block («СЛЕДУЮЩАЯ ЦЕЛЬ», «МЕСТА ЛЕСА»).
func eyebrow(parent: Node, value: String) -> Label:
	var label := text_label(parent, value.to_upper(), 13, UiKit.BRONZE, Style.TITLE_FONT, false)
	label.add_theme_constant_override("outline_size", 0)
	return label

## A linen card (gold rim when `gold`) with a column inside; returns the column.
func card(parent: Node, gold := false) -> VBoxContainer:
	var box := PanelContainer.new()
	box.add_theme_stylebox_override("panel", site_style(gold))
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(column)
	return column

## Row button on the linen plate: the whole row is the touch target (pressed darkens it).
static var row_buttons := {}
func row_button_styles() -> Dictionary:
	if not row_buttons.is_empty():
		return row_buttons
	var normal := UiKit.nine("kit_row", Vector4(14, 14, 14, 14), Vector4(12, 8, 14, 8))
	var pressed := UiKit.tinted("kit_row", Vector4(14, 14, 14, 14), Color(0.86, 0.8, 0.72))
	pressed.content_margin_left = 12
	pressed.content_margin_top = 9
	pressed.content_margin_right = 14
	pressed.content_margin_bottom = 7
	for state in ["normal", "hover", "focus", "disabled"]:
		row_buttons[state] = normal
	for state in ["pressed", "hover_pressed"]:
		row_buttons[state] = pressed
	return row_buttons

func row_button(parent: Node, id: String, on_press: Callable, enabled: bool) -> Array:
	var control := Button.new()
	control.name = id
	control.focus_mode = Control.FOCUS_NONE
	control.custom_minimum_size.y = 64
	for state in row_button_styles():
		control.add_theme_stylebox_override(state, row_button_styles()[state])
	control.disabled = not enabled
	if enabled:
		control.pressed.connect(on_press)
	parent.add_child(control)
	var row := HBoxContainer.new()
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 12
	row.offset_right = -14
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	control.add_child(row)
	return [control, row]

# ------------------------------------------------------------------ route («Маршрут»)
## The route window: the next goal on a gold card with one button, then every place the squad can
## walk to as a row — medallion with its number, name, guardian, task pips — tap the row to go.
func open_route() -> void:
	main.open_modal(t("hud.route"), "left", t("title").to_upper())
	var body: VBoxContainer = main.modal_body
	var squad: Dictionary = client.squad()
	var move: Variant = squad.get("move")
	if move is Dictionary:
		var left := maxi(0, ceili((float(move.get("arriveAt", 0)) - client.server_now()) / 1000.0))
		var walk := card(body)
		eyebrow(walk, t("hud.squad") + Lang.t(" · в пути"))
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		walk.add_child(line)
		var medal := Medal.new(44.0)
		medal.emblem = UiKit.tex("kit_emb_march")
		line.add_child(medal)
		var name := text_label(line, game.target_name(String(move.get("targetId", ""))), 19, UiKit.INK, Style.TITLE_FONT)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		chip(line, "%d:%02d" % [left / 60, left % 60], "bronze", 15)
		if String(squad.get("busy", "")) != "escort":
			action(t("hud.stop"), close_then(func(): game.request_action("stop")))
	var step: Dictionary = game.guide()
	var suggested := String(step.get("target", ""))
	var hint := String(step.get("hint", ""))
	if not suggested.is_empty() and String(step.get("action", "")) == "move":
		var goal := card(body, true)
		eyebrow(goal, Lang.t("Следующая цель"))
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 12)
		goal.add_child(head)
		head.add_child(place_medal(suggested, 50.0))
		var names := VBoxContainer.new()
		names.add_theme_constant_override("separation", 0)
		names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		names.alignment = BoxContainer.ALIGNMENT_CENTER
		head.add_child(names)
		text_label(names, game.target_name(suggested), 22, UiKit.INK, Style.DISPLAY_FONT)
		var guard := guardian_line(suggested)
		if not guard.is_empty():
			text_label(names, guard, 15, UiKit.INK_MUTED)
		if not hint.is_empty():
			var said := text_label(goal, hint.trim_prefix(t("button.inspect") + ": "), 15, Color("#5a4630"), Style.italic())
			said.max_lines_visible = 3
		var go: Button = main.panel_action(goal, "%s → %s" % [t("hud.continue"), game.target_name(suggested)],
			close_then(func(): game.request_action("move", {"targetId":suggested})), true)
		go.name = "RouteContinue"
	elif not hint.is_empty():
		var note := card(body)
		text_label(note, hint, 16, Color("#5a4630"), Style.italic())
	var targets: Array[String] = []
	if bool(client.adv.get("horse", {}).get("visible", false)):
		targets.append("lf_horse_origin")
	for poi in client.adv.get("pois", []):
		var id := String(poi.get("id", ""))
		if String(poi.get("kind", "site")) == "site" and not id.is_empty():
			targets.append(id)
		elif String(poi.get("kind", "")) in ["boss", "arena"]:
			targets.append(id)
	if String(client.adv.get("boss", {}).get("state", "locked")) != "locked" and not targets.has("lf_boss_ancient_maw"):
		targets.append("lf_boss_ancient_maw")
	targets.append("lf_home_reception")
	heading(Lang.t("Места леса"))
	var here := String(squad.get("node", ""))
	for id in targets:
		var site_entry: Dictionary = client.site_state(id)
		# CONTRACT v1.1: a move while moving redirects from the next graph point.
		var enabled: bool = squad.get("busy") == null and here != id and game.total_units(squad.get("units", {})) > 0
		var made := row_button(body, "Route_" + id, close_then(func(): game.request_action("move", {"targetId":id})), enabled)
		var control: Button = made[0]
		var row: HBoxContainer = made[1]
		control.accessibility_name = game.target_name(id)
		var medal := place_medal(id, 42.0)
		row.add_child(medal)
		var texts := VBoxContainer.new()
		texts.add_theme_constant_override("separation", -1)
		texts.alignment = BoxContainer.ALIGNMENT_CENTER
		texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(texts)
		var title := text_label(texts, game.target_name(id), 18, UiKit.INK, Style.TITLE_FONT, false)
		title.clip_text = true
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var sub := guardian_line(id)
		if not sub.is_empty():
			text_label(texts, sub, 14, UiKit.INK_MUTED, null, false)
		if here == id:
			chip(row, Lang.t("Отряд здесь"), "green", 13)
		elif not site_entry.is_empty():
			var done := int(site_entry.get("step", 0))
			if done >= 5:
				chip(row, Lang.t("Пройдено"), "bronze", 13)
			else:
				row.add_child(Pips.new(done, 5, 5.0))
		elif enabled:
			var arrow := TextureRect.new()
			arrow.texture = UiKit.tex("kit_emb_next")
			arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			arrow.custom_minimum_size = Vector2(22, 22)
			arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			arrow.modulate = Color("#8d5f22")
			arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(arrow)
		if not enabled and here != id:
			control.modulate = Color(1, 1, 1, 0.82)

## The medallion of a route point: its number for a place, an emblem for the horse, home and the boss.
func place_medal(id: String, d: float) -> Medal:
	var medal := Medal.new(d)
	var site: Dictionary = content.site(id)
	if not site.is_empty():
		medal.numeral = str(int(site.get("number", 0)))
		medal.gold = int(client.site_state(id).get("step", 0)) >= 5
	elif id.begins_with("lf_horse"):
		medal.emblem = UiKit.tex("kit_emb_horse")
	elif id.begins_with("lf_home"):
		medal.emblem = UiKit.tex("kit_emb_town")
	elif id.begins_with("lf_boss"):
		medal.emblem = UiKit.tex("kit_emb_sword")
	else:
		medal.emblem = UiKit.tex("kit_emb_map")
	return medal

## «Тенерис · уровень 1» for a place with a guardian (empty otherwise).
func guardian_line(id: String) -> String:
	var site: Dictionary = content.site(id)
	if site.is_empty():
		return ""
	var guardian: Dictionary = site.get("guardian", {})
	if guardian.is_empty():
		return ""
	return Lang.t("Страж: %s · ур. %d") % [content.species_name(String(guardian.get("species", ""))), int(guardian.get("level", 1))]

# ------------------------------------------------------------------ squad («Отряд»)
## The squad window: a carved band with the squad size and the healthy warriors, then one card per
## unit — its portrait, name, how many are healthy, a gold slider with the exact number — and the
## two actions under the list.
func open_squad() -> void:
	main.open_modal(t("hud.squad"), "left", t("title").to_upper())
	var body: VBoxContainer = main.modal_body
	var squad: Dictionary = client.squad()
	var current: Dictionary = squad.get("units", {})
	var healthy: Dictionary = main.state.get("healthy", {})
	var pool := {}
	for id in healthy:
		pool[id] = int(healthy[id])
	for id in current:
		pool[id] = maxi(int(pool.get(id, 0)), int(current[id]))
	var available := 0
	for id in RECRUIT_ORDER:
		available += int(pool.get(id, 0))
	if available <= 0:
		var empty_note := card(body)
		text_label(empty_note, t("hud.squadEmpty"), 17, UiKit.WARN, Style.TITLE_FONT)
		return
	var band: Control = load(KIT_MORE).StatBand.new()
	band.name = "SquadCounts"
	band.custom_minimum_size.y = 72
	body.add_child(band)
	var spins := {}
	var refresh := func():
		var chosen := 0
		for id in spins:
			chosen += int(spins[id].value)
		band.cells = [[UiKit.tex("kit_emb_shield"), content.format_amount(chosen), Lang.t("в отряде")],
			[UiKit.tex("kit_emb_helm"), content.format_amount(available), Lang.t("здоровых воинов")]]
		band.queue_redraw()
	var note := HBoxContainer.new()
	note.add_theme_constant_override("separation", 8)
	body.add_child(note)
	var info := TextureRect.new()
	info.texture = UiKit.tex("kit_emb_info")
	info.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	info.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	info.custom_minimum_size = Vector2(20, 20)
	info.modulate = Color("#8d5f22")
	info.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	note.add_child(info)
	var said := text_label(note, t("hud.squadNote"), 14, UiKit.INK_MUTED)
	said.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for id in RECRUIT_ORDER:
		if int(pool.get(id, 0)) <= 0:
			continue
		var box := PanelContainer.new()
		box.name = "SquadRow_" + id
		box.add_theme_stylebox_override("panel", UiKit.nine("kit_row", Vector4(14, 14, 14, 14), Vector4(10, 8, 14, 8)))
		body.add_child(box)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		box.add_child(row)
		var tile := UiKit.icon_tile(main.unit_portrait(id, true), 64)
		row.add_child(tile)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 0)
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_child(column)
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 8)
		column.add_child(head)
		var name := text_label(head, String(main.unit_for_id(id).get("name", id)), 17, UiKit.INK, Style.TITLE_FONT, false)
		name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name.clip_text = true
		name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		text_label(head, Lang.t("из ") + content.format_amount(int(pool[id])), 14, UiKit.INK_MUTED, null, false)
		var pair: Array = UiKit.quantity(column, 0, int(pool[id]), int(current.get(id, 0)))
		var spin: SpinBox = pair[1]
		spin.name = "Squad_" + id
		spin.custom_minimum_size = Vector2(104, 40)
		(pair[0] as HSlider).custom_minimum_size.y = 34
		spin.value_changed.connect(func(_v): refresh.call())
		spins[id] = spin
	refresh.call()
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	body.add_child(actions)
	var fill_all := func():
		for id in spins:
			spins[id].value = spins[id].max_value
	var all_button: Button = main.button(actions, t("hud.squadAll"), fill_all)
	all_button.name = "SquadAll"
	all_button.custom_minimum_size = Vector2(0, 54)
	all_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UiKit.style_button(all_button, "tertiary", 17)
	var submit := func():
		var units := {}
		for id in spins:
			if int(spins[id].value) > 0:
				units[id] = int(spins[id].value)
		if units.is_empty():
			main.modal_status.text = t("error.insufficientSquad")
			main.modal_status.show()
			return
		main.close_modal()
		await game.request_action("form_squad", {"units":units})
	var button: Button = main.panel_action(actions, t("hud.squadForm"), submit, not (squad.get("move") is Dictionary) and squad.get("busy") == null)
	button.name = "SquadSubmit"
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.size_flags_stretch_ratio = 1.3

# ------------------------------------------------------------------ journal («Дороги домой»)
## The journal: the campaign's counts on the carved band with the current goal under it, the
## controls and the two switches on one line, then the circles of the forest. Every place is a
## card: its number medallion, name and guardian, the task pips; the people as name tags; their
## words open under «Что рассказали» (open on the place in progress and the latest one done).
func open_journal() -> void:
	main.open_modal(t("journal"), "wide", t("title").to_upper())
	var body: VBoxContainer = main.modal_body
	var camp: Dictionary = client.campaign()
	var phase := String(camp.get("phase", "prologue"))
	if not client.unlocked():
		var locked := card(body)
		text_label(locked, t("forest.locked.body") if client.available() else t("hud.unavailable"), 18)
		if client.available():
			text_label(locked, t("forest.locked.progress", {"level":clampi(client.hall_level(), 1, 3)}), 16, UiKit.INK_MUTED)
		return
	var tasks_done := 0
	for entry in camp.get("sites", []):
		tasks_done += int(entry.get("step", 0))
	var band: Control = load(KIT_MORE).StatBand.new()
	band.name = "JournalCounts"
	band.custom_minimum_size.y = 76
	var rescued := int(camp.get("rescuedCount", camp.get("rescuedIds", []).size()))
	band.cells = [stat_cell("kit_emb_scroll", t("campaign.progress", {"count":tasks_done})),
		stat_cell("kit_emb_town", t("people.progress", {"count":rescued}))]
	band.accessibility_name = t("campaign.progress", {"count":tasks_done}) + " · " + t("people.progress", {"count":rescued})
	body.add_child(band)
	var goal := text_label(body, t("objective." + phase), 17, UiKit.BRONZE, Style.italic())
	goal.name = "JournalGoal"
	goal.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var bar := HBoxContainer.new()
	bar.name = "JournalControls"
	bar.add_theme_constant_override("separation", 10)
	body.add_child(bar)
	var small := func(caption: String, callable: Callable) -> Button:
		var control: Button = main.button(bar, caption, callable)
		control.custom_minimum_size = Vector2(0, 44)
		UiKit.style_button(control, "tertiary", 16)
		return control
	small.call(t("reward.ledger"), open_rewards)
	if bool(camp.get("paused", false)):
		small.call(t("button.resume"), close_then(func(): game.request_action("resume")))
	else:
		small.call(t("button.pause"), close_then(func(): game.request_action("pause")))
	if client.hall_level() >= 3:
		small.call(t("intro.replay"), close_then(func(): game.intro.replay()))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	var settings := HBoxContainer.new()
	settings.name = "JournalSettings"
	settings.add_theme_constant_override("separation", 18)
	bar.add_child(settings)
	var motion := CheckButton.new()
	motion.text = t("hud.settings.motion")
	motion.button_pressed = game.reduced_motion
	motion.toggled.connect(func(on): game.set_reduced_motion(on))
	settings.add_child(motion)
	var sound := CheckButton.new()
	sound.text = t("hud.settings.sound")
	sound.button_pressed = game.sound_enabled
	sound.toggled.connect(func(on): game.set_sound(on))
	settings.add_child(sound)
	var pause_note := text_label(body, t("pause.note"), 13, Color("#7a6850"))
	pause_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Which conversations stand open: the place in progress, and the latest one finished.
	var next: Variant = client.adv.get("nextTask")
	var focus := String(next.get("siteId", "")) if next is Dictionary and next.get("siteId") != null else ""
	var latest_done := ""
	for site_id in content.site_order:
		if int(client.site_state(site_id).get("step", 0)) >= 5:
			latest_done = site_id
	var unlocked_acts: Array = camp.get("actUnlocked", [true, false, false, false])
	for act in 4:
		var act_open: bool = bool(unlocked_acts[act]) if act < unlocked_acts.size() else false
		heading(Lang.t(CIRCLES[act]))
		if not act_open:
			var shut := card(body)
			var line := HBoxContainer.new()
			line.add_theme_constant_override("separation", 12)
			shut.add_child(line)
			line.add_child(UiKit.lock_icon(30.0))
			var why := text_label(line, t("act.locked"), 16, UiKit.INK_MUTED, Style.italic())
			why.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			continue
		for site_id in content.site_order:
			var site: Dictionary = content.site(site_id)
			if int(site.get("act", 0)) != act + 1:
				continue
			add_site_summary(site_id, site_id == focus or site_id == latest_done)
	heading(String(content.campaign.get("boss", {}).get("displayName", "")))
	var boss_state := String(client.adv.get("boss", {}).get("state", "locked"))
	var finale := card(body, boss_state == "defeated" or phase == "completed")
	var boss_line := HBoxContainer.new()
	boss_line.add_theme_constant_override("separation", 12)
	finale.add_child(boss_line)
	var boss_medal := Medal.new(46.0)
	boss_medal.emblem = load("res://grave/portrait.jpg")
	boss_medal.gold = boss_state == "defeated" or phase == "completed"
	boss_line.add_child(boss_medal)
	var boss_texts := VBoxContainer.new()
	boss_texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	boss_line.add_child(boss_texts)
	if boss_state == "locked":
		text_label(boss_texts, t("boss.locked"), 16, UiKit.INK_MUTED, Style.italic())
	elif boss_state == "defeated" or phase == "completed":
		text_label(boss_texts, t("boss.victory"), 17, UiKit.INK, Style.TITLE_FONT)
		text_label(boss_texts, t("ending.title"), 19, UiKit.BRONZE, Style.DISPLAY_FONT)
		text_label(boss_texts, t("ending.body"), 16, UiKit.INK)
	else:
		text_label(boss_texts, t("boss.warning"), 16)
		text_label(boss_texts, t("boss.noPrisoners"), 15, UiKit.INK_MUTED)

func site_names_for_act(act: int) -> Array:
	var names := []
	for site_id in content.site_order:
		var site: Dictionary = content.site(site_id)
		if int(site.get("act", 0)) == act:
			var known: bool = not client.site_state(site_id).is_empty() and bool(client.site_state(site_id).get("visible", false))
			names.append(String(site.get("name", "")) if known else t("site.unknown"))
	return names

## A place's card. Head: the number medallion (gold once all five tasks are done), the name, the
## guardian, the task pips. Then the people as name tags and the seal. Their words (released lines,
## the testimony, what stays at the place) open under «Что рассказали» — open when `detailed`.
func add_site_summary(site_id: String, detailed: bool) -> void:
	var site: Dictionary = content.site(site_id)
	var entry: Dictionary = client.site_state(site_id)
	var step := int(entry.get("step", 0))
	var visible := bool(entry.get("visible", false)) or step > 0
	var box := PanelContainer.new()
	box.name = "Site_" + site_id
	box.add_theme_stylebox_override("panel", site_style(step >= 5))
	main.modal_body.add_child(box)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	box.add_child(column)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	column.add_child(head)
	var medal := Medal.new(46.0)
	medal.numeral = str(int(site.get("number", 0)))
	medal.gold = step >= 5
	medal.dim = not visible
	head.add_child(medal)
	var names := VBoxContainer.new()
	names.add_theme_constant_override("separation", -1)
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	text_label(names, String(site.get("name", "")) if visible else t("site.unknown"), 20, UiKit.INK if visible else UiKit.INK_MUTED, Style.TITLE_FONT)
	if not visible:
		box.modulate = Color(1, 1, 1, 0.72)
		head.add_child(Pips.new(0, 5, 5.5))
		return
	var guard := guardian_line(site_id)
	if not guard.is_empty():
		text_label(names, guard, 14, UiKit.INK_MUTED)
	var guardian: Dictionary = site.get("guardian", {})
	if int(guardian.get("requiredHall", 1)) > client.hall_level():
		text_label(names, t("site.requiredHall", {"level":int(guardian.get("requiredHall", 1))}), 14, UiKit.WARN)
	var state := VBoxContainer.new()
	state.add_theme_constant_override("separation", 2)
	state.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(state)
	var pips := Pips.new(step, 5, 6.0)
	pips.size_flags_horizontal = Control.SIZE_SHRINK_END
	state.add_child(pips)
	var count := text_label(state, t("site.progress", {"count":step}), 13, UiKit.BRONZE, Style.TITLE_FONT, false)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	# The people and the seal as tags.
	var tags := HFlowContainer.new()
	tags.add_theme_constant_override("h_separation", 6)
	tags.add_theme_constant_override("v_separation", 6)
	column.add_child(tags)
	var free := step >= 4
	for person in site.get("captives", []):
		chip(tags, "%s — %s" % [person.get("name", ""), person.get("role", "")], "green" if free else "paper", 14)
	var artifact: Dictionary = site.get("artifact", {})
	if step >= 1 and not String(artifact.get("name", "")).is_empty():
		var seal_state := t("artifact.bound") if step in [2, 3] else (t("cage.released") if step == 4 else (t("artifact.missing") if step < 2 else ""))
		chip(tags, String(artifact.get("name", "")) + ("" if seal_state.is_empty() else " · " + seal_state), "bronze", 13)
	# Their words, folded under one line.
	var lines: Array = []
	if step >= 4 or detailed:
		for person in site.get("captives", []):
			var said: String = content.released_line(String(person.get("id", "")))
			if step >= 4 and not said.is_empty():
				lines.append([String(person.get("name", "")), said, false])
	var testimony: Dictionary = content.testimony(site_id) if step >= 5 else {}
	if not testimony.is_empty():
		lines.append([String(testimony.get("speaker", "")), String(testimony.get("text", "")), true])
	var post := String(site.get("postState", "")) if step >= 5 else ""
	if lines.is_empty() and post.is_empty():
		return
	var talk := VBoxContainer.new()
	talk.name = "Talk"
	talk.add_theme_constant_override("separation", 6)
	talk.visible = detailed
	var toggle := Button.new()
	toggle.name = "TalkToggle"
	toggle.flat = true
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.add_theme_font_override("font", Style.TITLE_FONT)
	toggle.add_theme_font_size_override("font_size", 15)
	for state_name in ["font_color", "font_hover_color", "font_focus_color"]:
		toggle.add_theme_color_override(state_name, UiKit.BRONZE)
	toggle.add_theme_color_override("font_pressed_color", Color("#5a3510"))
	var caption := Lang.t("Что рассказали спасённые")
	toggle.text = ("▾  " if detailed else "▸  ") + caption
	toggle.pressed.connect(func():
		talk.visible = not talk.visible
		toggle.text = ("▾  " if talk.visible else "▸  ") + caption)
	column.add_child(toggle)
	column.add_child(talk)
	for spoken: Array in lines:
		var quote := PanelContainer.new()
		quote.add_theme_stylebox_override("panel", quote_style(bool(spoken[2])))
		talk.add_child(quote)
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)
		quote.add_child(line)
		var who := text_label(line, String(spoken[0]), 15, UiKit.BRONZE, Style.TITLE_FONT, false)
		who.custom_minimum_size.x = 64
		who.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var words := text_label(line, Lang.quote(str(spoken[1])), 15, UiKit.INK if not spoken[2] else Color("#4a2a0c"), Style.italic())
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not post.is_empty():
		var after := HBoxContainer.new()
		after.add_theme_constant_override("separation", 8)
		talk.add_child(after)
		var mark := TextureRect.new()
		mark.texture = UiKit.tex("kit_rosette")
		mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mark.custom_minimum_size = Vector2(14, 14)
		mark.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		after.add_child(mark)
		var stays := text_label(after, post, 14, Color("#7a6850"), Style.italic())
		stays.size_flags_horizontal = Control.SIZE_EXPAND_FILL

## A spoken line's plate: a pale wash; the testimony (the place's key line) gets a warm gold wash
## and a gold bar at its left.
static var quote_styles := {}
func quote_style(key_line: bool) -> StyleBoxFlat:
	if quote_styles.has(key_line):
		return quote_styles[key_line]
	var box := StyleBoxFlat.new()
	box.bg_color = Color(1.0, 0.86, 0.5, 0.22) if key_line else Color(0.55, 0.4, 0.2, 0.07)
	box.border_color = Color("#c8922f") if key_line else Color(0.55, 0.4, 0.2, 0.25)
	box.border_width_left = 4 if key_line else 2
	box.set_corner_radius_all(6)
	box.anti_aliasing = true
	box.content_margin_left = 12
	box.content_margin_right = 10
	box.content_margin_top = 6
	box.content_margin_bottom = 7
	quote_styles[key_line] = box
	return box

## A place's card: linen in a bronze rim; a done place (all five tasks) gets the gold rim.
static var site_styles := {}
func site_style(done: bool) -> StyleBox:
	if site_styles.has(done):
		return site_styles[done]
	var row := UiKit.nine("kit_row", Vector4(14, 14, 14, 14), Vector4(16, 10, 16, 12))
	var box: StyleBox = row
	if done:
		var layered := Style.Layered.new()
		layered.layers = [row, UiKit.tinted("kit_card_frame", Vector4(16, 16, 16, 16), Color(1.35, 1.18, 0.82))]
		layered.content_margin_left = 16
		layered.content_margin_top = 10
		layered.content_margin_right = 16
		layered.content_margin_bottom = 12
		box = layered
	site_styles[done] = box
	return box

# ------------------------------------------------------------------ reward reserve (escrow)
func open_rewards() -> void:
	main.open_modal(t("hud.rewards"), "left", t("title").to_upper())
	var escrow: Dictionary = client.adv.get("escrow", {})
	var earned: Dictionary = escrow.get("earned", {})
	var claimed: Dictionary = escrow.get("claimed", {})
	var pending: Dictionary = escrow.get("pending", {})
	# One ledger card: the column captions once («Начислено всего», «Получено на склад»,
	# «Осталось забрать»), then a row per resource; what is left to take is in bronze.
	var ledger := PanelContainer.new()
	ledger.name = "EscrowLedger"
	ledger.add_theme_stylebox_override("panel", UiKit.nine("kit_row", Vector4(14, 14, 14, 14), Vector4(18, 12, 18, 14)))
	main.modal_body.add_child(ledger)
	var grid := GridContainer.new()
	grid.name = "EscrowGrid"
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 9)
	grid.draw.connect(draw_ledger_lines.bind(grid))
	ledger.add_child(grid)
	var columns := [["hud.earned", earned], ["reward.claimed", claimed], ["reward.pending", pending]]
	grid.add_child(Control.new())
	for pair in columns:
		var caption := Label.new()
		caption.text = t(pair[0], {"amount":""}).get_slice(":", 0).strip_edges()
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		caption.add_theme_font_override("font", Style.TITLE_FONT)
		caption.add_theme_font_size_override("font_size", 14)
		caption.add_theme_color_override("font_color", UiKit.INK_MUTED)
		grid.add_child(caption)
	var pending_total := 0
	for key in RESOURCE_ORDER:
		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 8)
		main.add_resource_icon(head, key, 28)
		var name := Label.new()
		name.text = t("reward.resources." + key)
		name.add_theme_font_override("font", Style.TITLE_FONT)
		name.add_theme_font_size_override("font_size", 17)
		name.add_theme_color_override("font_color", UiKit.INK)
		head.add_child(name)
		grid.add_child(head)
		for pair in columns:
			var cell := Label.new()
			cell.name = "%s_%s" % [key, String(pair[0]).get_slice(".", 1)]
			cell.text = content.format_amount(int(pair[1].get(key, 0)))
			cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			cell.add_theme_font_size_override("font_size", 16)
			if pair[0] == "reward.pending":
				cell.add_theme_font_override("font", Style.TITLE_FONT)
				cell.add_theme_color_override("font_color", UiKit.BRONZE)
			else:
				cell.add_theme_color_override("font_color", UiKit.INK_MUTED)
			grid.add_child(cell)
		pending_total += int(pending.get(key, 0))
	body_label(t("reward.capacity") if pending_total > 0 else t("reward.reserve"), 15, Color("#6a5843"))
	var claim := action(t("reward.claim"), func(): await claim_rewards(), pending_total > 0 and client.unlocked(), true)
	claim.name = "ClaimRewards"
	var toggle := CheckButton.new()
	toggle.name = "AutoRefill"
	toggle.text = t("reward.autoRefill.label")
	toggle.button_pressed = bool(client.adv.get("autoRefill", false))
	toggle.disabled = not client.unlocked()
	main.modal_body.add_child(toggle)
	body_label(t("reward.autoRefill.description"), 15, Color("#6a5843"))
	if not toggle.button_pressed:
		body_label(t("reward.autoRefill.off"), 15, Color("#8a7a64"))
	toggle.toggled.connect(func(on):
		var result: Dictionary = await game.request_action("set_auto_refill", {"enabled":on})
		if main.modal.visible and main.modal_title.text == t("hud.rewards"):
			open_rewards()
		if not bool(result.get("ok", false)) and is_instance_valid(toggle):
			toggle.set_pressed_no_signal(bool(client.adv.get("autoRefill", false))))

## Hairlines between the ledger's rows.
func draw_ledger_lines(grid: GridContainer) -> void:
	var children := grid.get_children()
	for index in range(grid.columns, children.size(), grid.columns):
		var row_start: Control = children[index]
		var colour := Color(0.55, 0.37, 0.13, 0.45 if index == grid.columns else 0.18)
		grid.draw_rect(Rect2(0, row_start.position.y - 5.0, grid.size.x, 1.0), colour)

func claim_rewards() -> void:
	var before: Dictionary = client.adv.get("escrow", {}).get("pending", {}).duplicate()
	var result: Dictionary = await game.request_action("claim_rewards")
	if bool(result.get("ok", false)):
		var seen_transfer := false
		for event in result.get("events", []):
			if String(event.get("type", "")) == "transfer_rewards":
				seen_transfer = true
		if not seen_transfer:
			var after: Dictionary = client.adv.get("escrow", {}).get("pending", {})
			var moved := {}
			for key in RESOURCE_ORDER:
				moved[key] = maxi(0, int(before.get(key, 0)) - int(after.get(key, 0)))
			on_transfer(moved)
	if main.modal.visible and main.modal_title.text == t("hud.rewards"):
		open_rewards()

func on_transfer(resources: Dictionary) -> void:
	var moved := 0
	var parts: PackedStringArray = []
	for key in RESOURCE_ORDER:
		var amount := int(resources.get(key, 0))
		moved += amount
		if amount > 0:
			parts.append("%s +%s" % [t("reward.resources." + key), content.format_amount(amount)])
	var remaining := 0
	for key in RESOURCE_ORDER:
		remaining += int(client.adv.get("escrow", {}).get("pending", {}).get(key, 0))
	if moved > 0:
		game.hud.toast(t("reward.claimed", {"amount":" · ".join(parts)}), "reward", 5.0)
		game.fx.fly_to_wallet(resources)
		game.audio.play_cue("fr_large_reward")
	if remaining > 0 or bool(resources.get("storageFull", false)):
		game.hud.toast(t("reward.capacity") if moved > 0 else t("reward.noRoom"), "info", 6.0)

func offer_retry(detail: String) -> void:
	if main.modal.visible:
		game.hud.toast(detail, "network", 6.0)
		return
	main.open_modal(t("network.pending"), "center", t("title").to_upper())
	body_label(detail)
	action(t("button.retry"), close_then(func(): game.retry_last()), true, true)
	action(t("button.close"), main.close_modal)

# ------------------------------------------------------------------ site / horse / boss
func open_site(site_id: String) -> void:
	var site: Dictionary = content.site(site_id)
	if site.is_empty():
		return
	main.open_modal(String(site.get("name", "")), "left", "%s · %s" % [t("title").to_upper(), ROMAN[clampi(int(site.get("act", 1)) - 1, 0, 3)]])
	var step := int(client.site_state(site_id).get("step", 0))
	# While its guardian stands (until «defeat_guardian»), the place shows the beast's key art, as the
	# world map's creature card does (src/beast_card.gd), here within its frame.
	var guardian: Dictionary = site.get("guardian", {})
	var guardian_species := CreatureVisuals.shown_species(String(guardian.get("species", "")))
	if not guardian.is_empty() and step <= content.TASKS.find("defeat_guardian") and BeastCard.known(guardian_species):
		var level := clampi(int(guardian.get("level", 1)), 1, 3)
		var art := BeastCard.new(guardian_species, level, ["I", "II", "III"][level - 1])
		art.contained = true
		art.pointer_gap = -1.0
		main.modal_body.add_child(art)
	var next: Variant = client.adv.get("nextTask")
	if step < 5:
		var task_id: String = content.TASKS[clampi(step, 0, 4)]
		var task: Dictionary = content.task(site_id, task_id)
		heading(String(task.get("title", "")))
		body_label(String(task.get("objective", "")), 17)
	add_site_summary(site_id, true)
	var step_guide: Dictionary = game.guide()
	if next is Dictionary and String(next.get("siteId", "")) == site_id and bool(step_guide.get("enabled", false)):
		if next.get("taskId") == "recover_artifact" and step_guide.action in ["move", "attempt_task"] and client.poi(site_id).get("mechanism", {}).get("solved", false):
			# This card promises the same pickup as the solved mechanism, including the walk.
			action(t("button.recover"), close_then(func():
				game.mech.open(site_id)
				game.mech.recover()), true, true)
		else:
			action(String(step_guide.get("label", t("hud.continue"))), close_then(func(): game.on_continue_pressed()), true, true)
	elif String(client.squad().get("node", "")) != site_id and step < 5:
		var enabled: bool = not (client.squad().get("move") is Dictionary) and game.total_units(client.squad().get("units", {})) > 0
		action("%s → %s" % [t("hud.route"), String(site.get("name", ""))], close_then(func(): game.request_action("move", {"targetId":site_id})), enabled)

func open_horse() -> void:
	var prologue: Dictionary = content.campaign.get("prologue", {})
	main.open_modal(String(prologue.get("title", "")), "left", t("title").to_upper())
	for paragraph in content.line("horse_intro").get("paragraphs", prologue.get("intro", [])):
		body_label(String(paragraph), 17)
	if int(client.site_state("lf_site_01").get("step", 0)) >= 5:
		var spoken: Dictionary = content.line("horse_return")
		body_label("%s: %s" % [spoken.get("speaker", ""), Lang.quote(str(spoken.get("text", "")))], 17, Color("#5a3510"))
	if client.phase() == "prologue":
		action(t("button.follow"), close_then(func(): game.on_continue_pressed()), true, true)

func open_boss() -> void:
	var boss: Dictionary = content.campaign.get("boss", {})
	main.open_modal(String(boss.get("displayName", "")), "left", t("title").to_upper())
	var portrait := TextureRect.new()
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.custom_minimum_size = Vector2(0, 156)
	portrait.texture = load("res://grave/portrait.jpg")
	main.modal_body.add_child(portrait)
	body_label(String(boss.get("visualDirection", "")), 16, Color("#6a5843"))
	var state := String(client.adv.get("boss", {}).get("state", "locked"))
	if state == "locked":
		body_label(t("boss.locked"))
	else:
		body_label(t("boss.warning"))
		body_label(t("boss.noPrisoners"), 16)
	for phase in boss.get("phases", []):
		var attacks: PackedStringArray = []
		for attack in phase.get("attacks", []):
			attacks.append(t("boss.telegraph." + String(attack)))
		body_label("%s — %s" % [t("boss.phase." + String(phase.get("id", ""))), "; ".join(attacks)], 15, Color("#6a5843"))
	if state in ["available", "active"] or client.phase() in ["boss_unlocked", "boss_active"]:
		action(t("boss.begin"), close_then(func(): game.on_continue_pressed()), true, true)

func open_battle_result(fight: Dictionary) -> void:
	var outcome := String(fight.get("outcome", ""))
	var species := CreatureVisuals.shown_species(String(fight.get("species", "")))
	var boss_fight := species == "ancient_maw"
	var title := t("boss.victory") if boss_fight and outcome == "victory" else String(content.task(String(fight.get("siteId", "")), "defeat_guardian").get("resultText", "")) if outcome == "victory" else t("boss.retreat") if outcome == "retreat" else t("error.unverifiedBattle")
	main.open_modal(content.species_name(species) if species == "ancient_maw" else content.species_name(species) + " · " + str(int(fight.get("level", 1))), "result")
	var offline := boss_fight and "--gravedigger-replay" in OS.get_cmdline_user_args()
	if offline:
		title = t("boss.replay")
	var big: Label = main.result_label(main.modal_body, content.species_name(species), 34, Color("#f1d28c"), true)
	big.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var verdict: Label = main.result_label(main.modal_body, title, 19, Color("#becab2"))
	verdict.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var losses: Dictionary = fight.get("losses", {})
	var lost := 0
	for bucket in ["wounded", "dead"]:
		for id in losses.get(bucket, {}):
			lost += int(losses[bucket][id])
	if lost > 0:
		var parts: PackedStringArray = []
		for bucket in ["wounded", "dead"]:
			for id in losses.get(bucket, {}):
				parts.append("%s × %d" % [main.unit_for_id(id).get("name", id), int(losses[bucket][id])])
		main.result_label(main.modal_body, " · ".join(parts), 16, Color("#ffc28b")).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var loot_value: Variant = fight.get("loot")
	var loot: Dictionary = loot_value if loot_value is Dictionary else {}   # null on a lost / unverified fight
	var resources: Dictionary = loot.get("resources", loot)
	var chips := HFlowContainer.new()
	chips.alignment = FlowContainer.ALIGNMENT_CENTER
	var has_loot := false
	for key in RESOURCE_ORDER:
		if int(resources.get(key, 0)) > 0:
			has_loot = true
			main.add_reward_chip(chips, t("reward.resources." + key), int(resources[key]), key)
	if has_loot:
		main.result_label(main.modal_body, t("hud.ordinaryLoot"), 16, Color("#ebcc89"))
		main.modal_body.add_child(chips)
	else:
		chips.queue_free()
	if outcome == "victory" and not boss_fight:
		var site_id := String(fight.get("siteId", ""))
		var reward: Dictionary = content.task_reward(site_id, "defeat_guardian")
		var parts: PackedStringArray = []
		for key in RESOURCE_ORDER:
			if int(reward.get(key, 0)) > 0:
				parts.append("%s +%s" % [t("reward.resources." + key), content.format_amount(int(reward[key]))])
		main.result_label(main.modal_body, String(content.task(site_id, "defeat_guardian").get("title", "")) + ": " + " · ".join(parts), 15, Color("#d9cdb2")).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	main.modal_footer.show()
	var next_action: Callable = close_then(func(): game.on_continue_pressed())
	if offline:
		next_action = func(): main.get_tree().quit()
	var next_button: Button = main.panel_action(main.modal_footer, t("boss.closeReplay" if offline else "hud.continue"), next_action)
	next_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
