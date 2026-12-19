extends RefCounted
## The menu, the account and its pairing code, the names window and the confirmations
## (premium UI stage 4b, ui_premium/STAGE4B.md).
##
## «Меню»: a full window. At the left, on dark oak, the settlement's crest with its name, the
## hall level and a few figures, and the settings as premium switches (sound, less motion).
## At the right, grouped medallion tiles (Поселение, Карта, Сведения) with enamel badges: free
## builders, running work, rewards ready, unread reports. Every tile is a real Button whose
## `text` is its caption.
## «Аккаунт»: the same oak column (or the game's crest before a city is joined) and, at the
## right, what the player can do now as cards: sign in (a large code), another device (the
## pairing code), names and settlements, the archive, join by code, sign out.
## «Код подключения»: the code large and legible in groups of four, the time it is valid,
## «Скопировать код». The code is drawn, never printed or logged.
## Confirmations: a small centred window with a medallion, the question, «Отмена» and the
## action.
const Lang = preload("res://src/i18n/loc.gd")

const UiKit = preload("res://src/ui_kit.gd")
const KitMore = preload("res://src/kit_more.gd")
const ROMAN := ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI"]

var panels
var ui
var last_open_usec := 0

func _init(owner_panels) -> void:
	panels = owner_panels
	ui = owner_panels.ui

# ------------------------------------------------------------------ shared parts

## The left column on dark oak: the profile card and, under it, extra controls.
func oak_column(card: Control, share := 0.3) -> VBoxContainer:
	var hero: Control = ui.modal_hero
	var backdrop := Panel.new()
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var back := UiKit.nine("kit_body_dark", Vector4.ZERO, Vector4.ZERO, true)
	backdrop.add_theme_stylebox_override("panel", back)
	hero.add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	hero.add_child(column)
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	column.offset_left = 26
	column.offset_right = -20
	column.offset_top = 26
	column.offset_bottom = -16
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(card)
	ui.modal_hero_share = share
	ui.arrange_modal()
	return column

## A colour of the settlement's pennant, the same for a name every time.
static func banner_colour(seed_text: String) -> Color:
	var colours := [Color("#8e2419"), Color("#2c5a86"), Color("#2f6b3a"), Color("#6b3f86"), Color("#9a6a1a"), Color("#7a2f4f")]
	return colours[absi(hash(seed_text)) % colours.size()]

func hall_line() -> String:
	if panels.enabled():
		var hall: Dictionary = panels.building("B01")
		if not hall.is_empty():
			return "%s %s" % [str(panels.row_for("B01", 1).get("name_ru", Lang.t("Ратуша"))), ROMAN[clampi(int(hall.get("level", 1)), 1, 11) - 1]]
	return Lang.t("Ратуша %s") % ROMAN[clampi(int(ui.hall_level()), 1, 11) - 1]

## The player's settlement on the profile card: name, hall, troops at home, builders, work.
func settlement_card() -> Control:
	var card := KitMore.ProfileCard.new()
	card.name = "ProfileCard"
	card.emblem = UiKit.tex("kit_emb_helm")
	var city: Dictionary = ui.state.get("city", {})
	card.title = str(city.get("name", Lang.t("Поселение")))
	card.banner = banner_colour(str(ui.player_id) + card.title)
	card.pill = hall_line()
	if panels.enabled():
		var v6: Dictionary = ui.state.v6
		var home := 0
		for id: String in v6.get("healthy", {}):
			home += int(v6.healthy[id])
		var use: Array = panels.build.builder_use() if panels.build != null else [0, 0]
		var running: int = v6.get("orders", []).filter(func(o): return o.get("status", "") == "pending").size()
		card.lines = [[Lang.t("Воинов дома"), ui.format_balance(home), UiKit.tex("kit_emb_sword")],
			[Lang.t("Строители"), Lang.t("%d из %d свободны") % [maxi(0, int(use[1]) - int(use[0])), int(use[1])], UiKit.tex("kit_emb_craft")],
			[Lang.t("Работы в очередях"), str(running), UiKit.tex("kit_emb_speed")],
			[Lang.t("Армия"), "%s / %s" % [UiKit.compact(int(v6.get("army_used", 0))), UiKit.compact(int(v6.get("army_capacity", 0)))], UiKit.tex("kit_emb_shield")]]
	elif not ui.player_id.is_empty():
		card.lines = [[Lang.t("Поселение"), Lang.t("подключено"), null]]
	return card

## The game's crest before a settlement is joined (the account entry at the first launch).
func game_card() -> Control:
	var card := KitMore.ProfileCard.new()
	card.name = "ProfileCard"
	card.emblem = UiKit.tex("kit_emb_key")
	card.title = "DRENOVAR"
	card.banner = Color("#2c5a86")
	card.pill = Lang.t("Общий город") if primary_server() else Lang.t("Тестовый мир")
	card.lines = [[Lang.t("Версия"), str(ProjectSettings.get_setting("application/config/version")), null],
		[Lang.t("Сборка"), ui.display_build(), null]]
	card.note = Lang.t("Город хранится на сервере.")
	return card

func primary_server() -> bool:
	return ui.endpoint == "https://drenovar-game.ali069587.workers.dev"

func tile_grid(parent: Container) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 6
	grid.theme = KitMore.drawn_buttons_theme()
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	parent.add_child(grid)
	return grid

func tile(grid: Container, caption: String, emblem: String, action: Callable, note := "", badge := "", tone := "red") -> Button:
	var control := KitMore.MenuTile.new().setup(caption, emblem, note, badge, tone)
	control.name = "Tile_" + emblem.trim_prefix("kit_emb_")
	control.pressed.connect(action)
	grid.add_child(control)
	return control

func close_then(action: Callable) -> Callable:
	return func():
		ui.close_modal()
		action.call()

## A muted note on linen (calm: what to do next, never alarming).
func note(text: String, colour := UiKit.INK_MUTED, size := 16) -> Label:
	var label: Label = UiKit.label(ui.modal_body, text, size, colour)
	return label

func card(title: String, subtitle: String, emblem: String, height := 88.0) -> Control:
	var row := KitMore.Card.new()
	row.title = title
	row.subtitle = subtitle
	row.icon = UiKit.tex(emblem)
	row.icon_mode = "disc"
	row.custom_minimum_size.y = height
	ui.modal_body.add_child(row)
	return row

func styled(control: Button, kind: String, size := 18, height := 50.0) -> Button:
	UiKit.style_button(control, kind, size)
	control.custom_minimum_size.y = height
	return control

# ------------------------------------------------------------------ menu

func open() -> void:
	var started := Time.get_ticks_usec()
	var selecting: bool = ui.relocation_pins.visible
	var city: bool = ui.map_name == "city"
	ui.open_modal(Lang.t("Меню"), "full", "DRENOVAR")
	var column := oak_column(settlement_card() if not ui.player_id.is_empty() else game_card())
	settings(column)
	var v6: bool = panels.enabled()
	if selecting:
		UiKit.section_header(ui.modal_body, Lang.t("Переселение"))
		var moving := tile_grid(ui.modal_body)
		tile(moving, Lang.t("Список свободных мест"), "kit_emb_march", ui.show_relocation_list)
		tile(moving, Lang.t("Вернуться к выбору на карте"), "kit_emb_map", ui.show_relocation)
	UiKit.section_header(ui.modal_body, Lang.t("Поселение"))
	var home := tile_grid(ui.modal_body)
	home.name = "MenuSettlement"
	var builders: String = ui.nav_buttons.build.badge if ui.nav_buttons.has("build") else ""
	tile(home, Lang.t("Поселение и строительство"), "kit_emb_craft", ui.show_city_actions, "", builders, "green")
	if v6:
		var running: int = ui.state.v6.get("orders", []).filter(func(o): return o.get("status", "") == "pending").size()
		tile(home, Lang.t("Очереди"), "kit_emb_speed", panels.queues, "", str(running) if running > 0 else "", "bronze")
	tile(home, Lang.t("Экономика"), "kit_emb_sheaf", ui.show_economy)
	var ready := 0
	if v6:
		for step: Dictionary in ui.state.v6.get("starter", []):
			if step.get("ready", false) and not step.get("claimed", false):
				ready += 1
	tile(home, Lang.t("Задания"), "kit_emb_scroll", panels.objectives if v6 else ui.show_starter_goals, "", str(ready) if ready > 0 else "", "green")
	tile(home, Lang.t("Армия"), "kit_emb_sword", ui.show_armies)
	var unread: String = ui.nav_buttons.reports.badge if ui.nav_buttons.has("reports") else ""
	tile(home, Lang.t("Летопись сражений"), "kit_emb_scroll", ui.show_reports, "", unread, "red")
	UiKit.section_header(ui.modal_body, Lang.t("Карта и вид"))
	var map := tile_grid(ui.modal_body)
	map.name = "MenuMap"
	if city:
		# A one-line caption leaves room for the next view on small touch screens.
		var title: String = ui.next_city_view().get("title", "")
		var aim := tile(map, Lang.t("Центрировать город"), "kit_emb_aim", ui.center_city.bind(true), title)
		aim.set("caption", Lang.t("Камера"))
		aim.disabled = title.is_empty()
		# Below Town Hall III the tile says when the map opens; pressing it explains (open_world_map).
		tile(map, Lang.t("Карта мира"), "kit_emb_map", close_then(ui.open_world_map),
			"" if ui.world_map_open() else Lang.t("с ратушей III"))
	else:
		tile(map, Lang.t("Показать весь мир"), "kit_emb_map", ui.show_world_overview)
		tile(map, Lang.t("Общий мир"), "kit_emb_globe", ui.show_world_directory)
		tile(map, Lang.t("Слои карты"), "kit_emb_layers", ui.show_map_options)
		tile(map, Lang.t("Повернуть карту"), "kit_emb_rotate", close_then(ui.rotate_world))
		tile(map, Lang.t("Мой город"), "kit_emb_town", close_then(ui.show_scene.bind("city")))
	tile(map, Lang.t("Приблизить"), "kit_emb_zoom_in", close_then(ui.zoom_scene.bind(1.2)))
	tile(map, Lang.t("Отдалить"), "kit_emb_zoom_out", close_then(ui.zoom_scene.bind(0.83)))
	tile(map, Lang.t("Яркость карты"), "kit_emb_gauge", map_light, "%d %%" % ui.map_brightness).name = "Tile_map_light"
	UiKit.section_header(ui.modal_body, Lang.t("Сведения"))
	var about := tile_grid(ui.modal_body)
	about.name = "MenuAbout"
	tile(about, Lang.t("Аккаунт"), "kit_emb_key", ui.show_account)
	var forest = ui.forest_game
	if forest != null and forest.client.available(): # FOREST_RESCUE hook: journal entry
		tile(about, str(forest.content.text("title")), "kit_emb_tree", forest.open_journal)
	if city and ui.story_flow != null: # STORY hook: the intro again from the menu (never marks it seen)
		tile(about, Lang.t("Вступление"), "kit_emb_book", close_then(ui.story_flow.play_intro.bind(true)))
	tile(about, Lang.t("Звук и музыка"), "kit_emb_bell", sound_settings)
	# 1032: the language is chosen here; the caption reads in both languages so either reader finds it.
	tile(about, "Language · Язык", "kit_emb_globe", language_settings, str(Lang.NAMES.get(Lang.language, ""))).name = "Tile_language"
	tile(about, Lang.t("Плавность на устройстве"), "kit_emb_gauge", ui.show_performance)
	tile(about, Lang.t("О приложении"), "kit_emb_info", ui.show_application)
	if ui.window_controls != null:
		# PC (1034): leaving the game from the menu too (the same question as the «×» in the corner).
		tile(about, Lang.t("Выйти из игры"), "kit_emb_exit", ui.window_controls.ask_exit).name = "Tile_exit_game"
	last_open_usec = Time.get_ticks_usec() - started

## A side panel leaves the landscape visible at its actual exposure.
func map_light() -> void:
	var title := Lang.t("Яркость карты")
	ui.open_modal(title, "right", Lang.t("Карта и вид"))
	var line := HBoxContainer.new()
	ui.modal_body.add_child(line)
	var dark := UiKit.label(line, Lang.t("Темнее"), 18, UiKit.INK, UiKit.LABEL_FONT, false)
	dark.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var value := UiKit.label(line, "%d %%" % ui.map_brightness, 20, UiKit.INK, UiKit.LABEL_FONT, false)
	value.name = "MapBrightnessPercent"
	var light := UiKit.label(line, Lang.t("Светлее"), 18, UiKit.INK, UiKit.LABEL_FONT, false)
	light.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	light.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var slider := HSlider.new()
	slider.name = "MapBrightness"
	slider.accessibility_name = title
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 1
	slider.value = ui.map_brightness
	slider.scrollable = false
	slider.custom_minimum_size.y = 64
	slider.add_to_group("panel_slider")
	var knob := compact_knob()
	if knob != null:
		slider.add_theme_icon_override("grabber", knob)
		slider.add_theme_icon_override("grabber_highlight", knob)
	ui.modal_body.add_child(slider)
	slider.value_changed.connect(func(level: float):
		ui.preview_map_brightness(int(level))
		value.text = "%d %%" % ui.map_brightness)
	slider.drag_ended.connect(func(_changed: bool): ui.save_map_brightness())
	slider.tree_exiting.connect(ui.save_map_brightness)
	note(Lang.t("Для поселения, леса и карты мира. Яркость меню не меняется."))
	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(controls)
	var reset := styled(ui.button(controls, Lang.t("По умолчанию"), func():
		slider.value = ui.Landscape.DEFAULT_BRIGHTNESS
		ui.save_map_brightness()), "tertiary", 17, 54)
	reset.name = "MapBrightnessReset"
	var done := styled(ui.button(controls, Lang.t("Готово"), ui.close_modal), "primary", 18, 54)
	done.name = "MapBrightnessDone"
	for button: Button in [reset, done]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL

## The settings under the profile card: premium switches on the oak.
## 1024: the switches are 52 px tall (32 pt on an iPhone 15; they were 40) and «Громкость…» sits beside
## «Звук», so the column keeps to the oak panel at 1366 x 630 (it ran 9 px past the screen's bottom; the
## profile card above takes what is left). «Экономия заряда» is in «Плавность на устройстве»
## (main.gd show_performance).
func settings(column: VBoxContainer) -> void:
	var caption: Label = UiKit.label(column, Lang.t("Настройки"), 16, UiKit.GOLD_DIM, UiKit.LABEL_FONT, false)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var sound_line := HBoxContainer.new()
	sound_line.name = "SoundLine"
	sound_line.add_theme_constant_override("separation", 10)
	column.add_child(sound_line)
	for entry: Array in [[Lang.t("Звук"), ui.sound_on, ui.set_sound, "SoundSwitch", sound_line], [Lang.t("Меньше движения"), ui.reduced_motion, ui.set_reduced_motion, "MotionSwitch", column]]:
		var toggle := switch(entry[0], entry[1], entry[2], entry[3])
		toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		(entry[4] as Container).add_child(toggle)
	var volumes: Button = styled(Button.new(), "tertiary", 16, 52)
	volumes.name = "SoundSettingsButton"
	volumes.text = Lang.t("Громкость…")
	volumes.custom_minimum_size.x = 150
	volumes.pressed.connect(sound_settings)
	sound_line.add_child(volumes)

## A premium switch on the oak (52 px tall: a finger's target; the look comes from the kit's icons).
static func switch(text: String, on: bool, changed: Callable, node_name: String) -> CheckButton:
	var toggle := CheckButton.new()
	toggle.name = node_name
	toggle.text = text
	toggle.button_pressed = on
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.custom_minimum_size.y = 52
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		toggle.add_theme_color_override(state, UiKit.IVORY)
	toggle.toggled.connect(changed)
	return toggle

# ------------------------------------------------------------------ language (build 1032)
## Each language describes itself in its own words (Lang.t_for).
const LANGUAGE_HINTS := {"en": "Вся игра на английском языке", "ru": "Вся игра на русском языке"}
const LANGUAGE_QUESTIONS := {"en": "Переключить игру на английский язык? Игра перезагрузится, прогресс сохранится.",
	"ru": "Переключить игру на русский язык? Игра перезагрузится, прогресс сохранится."}

## «Language · Язык»: English or Russian for the whole game (windows, captions, the server's
## texts, the forest campaign). The choice is saved on the device; switching reloads the game
## scene so everything is built again in the new language (the settlement stays on the server).
func language_settings() -> void:
	ui.open_modal("Language · Язык", "settings", "SETTINGS · НАСТРОЙКИ")
	var list := VBoxContainer.new()
	list.name = "LanguageList"
	list.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(list)
	for code: String in Lang.LANGUAGES:
		var current: bool = code == Lang.language
		var choice: Button = styled(Button.new(), "primary" if current else "secondary", 22, 64)
		choice.name = "Language_" + code
		choice.text = ("✓  " if current else "") + str(Lang.NAMES[code])
		choice.tooltip_text = Lang.t_for(code, LANGUAGE_HINTS[code])
		choice.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		# The language in use is shown as chosen, not offered (QA 1032-pc3: a press on it changed nothing).
		choice.disabled = current
		choice.pressed.connect(func():
			if code != Lang.language:
				confirm_language(code))
		list.add_child(choice)
		var hint: Label = UiKit.label(list, Lang.t_for(code, LANGUAGE_HINTS[code]), 16, UiKit.INK_MUTED)
		hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note(Lang.t("Игра перезагрузится на выбранном языке. Поселение и прогресс сохраняются на сервере."), UiKit.INK_MUTED, 15)

## The question is asked in the language chosen; «Cancel» in the current one returns to the list.
func confirm_language(code: String) -> void:
	ui.open_modal(Lang.t_for(code, "Сменить язык"), "dialog")
	# Shown as written in the language chosen (the TranslationServer would turn Russian into English).
	ui.modal_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var medal := MedalHead.new()
	medal.emblem = UiKit.tex("kit_emb_globe")
	ui.modal_body.add_child(medal)
	var text: Label = UiKit.label(ui.modal_body, Lang.t_for(code, LANGUAGE_QUESTIONS[code]), 19, UiKit.INK)
	text.name = "Question"
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	ui.modal_footer.show()
	var cancel: Button = styled(ui.button(ui.modal_footer, Lang.t("Отмена"), language_settings), "tertiary", 18, 52)
	cancel.custom_minimum_size.x = 190
	var go: Button = styled(ui.button(ui.modal_footer, Lang.t_for(code, "Переключить"), switch_language.bind(code)), "primary", 19, 52)
	go.name = "ConfirmLanguage"
	go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	go.custom_minimum_size.x = 230

func switch_language(code: String) -> void:
	Lang.choose(code)
	ui.close_modal()
	if ui.has_method("reload_for_language"):
		ui.reload_for_language()
	else:
		ui.get_tree().reload_current_scene.call_deferred()

# ------------------------------------------------------------------ sound (build 1024)
const SOUND_ROWS := [["master", "Общая громкость"], ["music", "Музыка"], ["sfx", "Эффекты"],
	["ui", "Кнопки"], ["ambient", "Окружение"], ["voice", "Голоса"]]

## «Звук и музыка»: six volumes 0–100 % with a switch each (off = silent), saved on the device
## (user://hud.cfg) by the Sound hub; and the authors of the music and sounds.
func sound_settings() -> void:
	# 1024: the full-height window and a smaller knob (still a finger's width) fit all six rows and the
	# credits at 1366 × 630 without scrolling (qa_audio_1024 checks it).
	ui.open_modal(Lang.t("Звук и музыка"), "settings", Lang.t("НАСТРОЙКИ"))
	var rows := VBoxContainer.new()
	rows.name = "SoundRows"
	rows.add_theme_constant_override("separation", 2)
	ui.modal_body.add_child(rows)
	for entry: Array in SOUND_ROWS:
		sound_row(rows, entry[0], Lang.t(entry[1]))
	note(Lang.t("Переключатель справа выключает звук целиком; ползунок — громкость. Беззвучный режим iPhone тоже отключает звуки игры."), UiKit.INK_MUTED, 15)
	var credits: Button = styled(ui.button(ui.modal_body, Lang.t("Музыка и звуки: авторы"), sound_credits), "tertiary", 18, 50)
	credits.name = "SoundCredits"

func sound_row(parent: Container, key: String, caption: String) -> void:
	var row := HBoxContainer.new()
	row.name = "SoundRow_" + key
	row.add_theme_constant_override("separation", 14)
	row.custom_minimum_size.y = SOUND_KNOB
	parent.add_child(row)
	var label: Label = UiKit.label(row, caption, 19, UiKit.INK, UiKit.LABEL_FONT, false)
	label.custom_minimum_size.x = 210
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var slider := HSlider.new()
	slider.name = "Volume_" + key
	slider.min_value = 0
	slider.max_value = 100
	slider.step = 1
	slider.value = roundf(float(Sound.volume[key]) * 100.0)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.custom_minimum_size = Vector2(300, SOUND_KNOB)
	var knob := compact_knob()
	if knob != null:
		slider.add_theme_icon_override("grabber", knob)
		slider.add_theme_icon_override("grabber_highlight", knob)
	slider.focus_mode = Control.FOCUS_NONE
	slider.accessibility_name = caption
	slider.add_to_group("panel_slider")
	row.add_child(slider)
	var percent: Label = UiKit.label(row, "%d %%" % int(slider.value), 18, UiKit.INK_MUTED, UiKit.LABEL_FONT, false)
	percent.name = "Percent_" + key
	percent.custom_minimum_size.x = 70
	percent.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	percent.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var toggle := CheckButton.new()
	toggle.name = "Mute_" + key
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.tooltip_text = Lang.t("Включить или выключить: ") + caption
	toggle.accessibility_name = caption + Lang.t(": звук")
	toggle.button_pressed = not bool(Sound.muted[key])
	# 1024: the switch takes the row's full height (its look is unchanged: the styles are empty and the
	# icon is centred), a 64 x 50 target instead of 64 x 34 (31 pt instead of 21 on an iPhone 15).
	toggle.size_flags_vertical = Control.SIZE_FILL
	row.add_child(toggle)
	var last_tick := [int(slider.value)]
	slider.value_changed.connect(func(v: float):
		Sound.set_volume(key, v / 100.0)
		percent.text = "%d %%" % int(v)
		if v > 0.0 and not toggle.button_pressed:
			# Moving a silenced slider turns its sound back on.
			toggle.button_pressed = true
		if absi(int(v) - last_tick[0]) >= 10:
			last_tick[0] = int(v)
			Sound.ui("slider"))
	slider.drag_ended.connect(func(_changed: bool): sound_preview(key))
	toggle.toggled.connect(func(on: bool):
		if key == "master":
			ui.set_sound(on)
		else:
			Sound.set_muted(key, not on)
		if on:
			sound_preview(key))

## The volume knob of «Звук и музыка»: the kit's knob at SOUND_KNOB px (68 px made the window scroll).
const SOUND_KNOB := 50
static var knob_cache: Texture2D = null

static func compact_knob() -> Texture2D:
	if knob_cache != null:
		return knob_cache
	var source := UiKit.tex("kit_knob")
	var image: Image = source.get_image() if source != null else null
	if image == null or image.is_empty():
		return null
	image = image.duplicate()
	if image.is_compressed():
		image.decompress()
	image.resize(SOUND_KNOB, SOUND_KNOB, Image.INTERPOLATE_LANCZOS)
	knob_cache = ImageTexture.create_from_image(image)
	return knob_cache

## A short sample of what the slider changes (the music and the ambience are already playing).
func sound_preview(key: String) -> void:
	match key:
		"sfx":
			Sound.sfx("combat/clash")
		"ui":
			Sound.ui("press")
		"voice":
			# The war cry is 5 dB louder in fights since the creature voices (sound.gd); the settings sample
			# keeps its old level.
			Sound.sfx("voice/war_cry", null, -8.0)
		"master":
			Sound.ui("reward")

func sound_credits() -> void:
	ui.open_modal(Lang.t("Музыка и звуки: авторы"), "center", "DRENOVAR")
	note(Lang.t("Музыка и звуки — свободные записи (CC0 и CC-BY). Спасибо авторам!"), UiKit.INK, 17)
	var list := VBoxContainer.new()
	list.name = "CreditsList"
	list.add_theme_constant_override("separation", 6)
	ui.modal_body.add_child(list)
	for entry: Array in Sound.Bank.CREDITS:
		var line: Label = UiKit.label(list, "%s — %s · %s" % [Lang.quote(str(entry[0])), entry[1], entry[2]], 15, UiKit.INK)
		line.tooltip_text = String(entry[3])
	var back: Button = styled(ui.button(ui.modal_body, Lang.t("Назад к громкости"), sound_settings), "tertiary", 18, 50)
	back.name = "CreditsBack"

## «Поселение» (city actions of a V6 settlement): a docked window of tiles.
func city_actions() -> void:
	ui.open_modal(Lang.t("Поселение"), "right", Lang.t("ОБЩИЙ ГОРОД · I–XI"))
	var grid := tile_grid(ui.modal_body)
	grid.columns = 3
	var builders: String = ui.nav_buttons.build.badge if ui.nav_buttons.has("build") else ""
	tile(grid, Lang.t("Строить"), "kit_emb_craft", panels.catalog, "", builders, "green")
	tile(grid, Lang.t("Очереди и отмена"), "kit_emb_speed", panels.queues)
	tile(grid, Lang.t("Ресурсы и доход"), "kit_emb_sheaf", panels.economy)
	tile(grid, Lang.t("Армия"), "kit_emb_sword", panels.army)
	tile(grid, Lang.t("Найти существо"), "kit_emb_march", ui.show_city_hunt)
	tile(grid, Lang.t("Цели поселения"), "kit_emb_award", panels.objectives)
	var s: Dictionary = ui.state.v6
	var figures := KitMore.ChipRow.new()
	figures.chips = [[UiKit.tex("kit_emb_craft"), Lang.t("Строители: %d") % int(ui.state.get("workers", 0))],
		[UiKit.tex("kit_ic_places"), Lang.t("Работники: %d / %d") % [int(s.workforce.used), int(s.workforce.capacity)]]]
	ui.modal_body.add_child(figures)

# ------------------------------------------------------------------ account

func account() -> void:
	if ui.get("account_flow") != null:
		native_account()
		return
	var started := Time.get_ticks_usec()
	var primary := primary_server()
	ui.open_modal(Lang.t("Аккаунт"), "full", Lang.t("DRENOVAR · ОБЩИЙ ГОРОД") if primary else Lang.t("DRENOVAR · ТЕСТОВАЯ ВЕРСИЯ"))
	ui.message.text = ""
	var joined: bool = panels.enabled() and ui.connected()
	oak_column(settlement_card() if joined else game_card())
	if not ui.login_proof.is_empty():
		login_code(primary)
		version_line()
		return
	if ui.client_update_required:
		UiKit.section_header(ui.modal_body, Lang.t("Обновление"))
		note(Lang.t("Сервер запросил обновление приложения. Здесь указан номер установленной сборки."))
		styled(ui.button(ui.modal_body, Lang.t("Открыть сборки DRENOVAR"), func(): OS.shell_open("https://github.com/ali7prg/Drenovar/releases")), "secondary")
	if primary and not panels.enabled():
		UiKit.section_header(ui.modal_body, Lang.t("Вход"))
		styled(ui.button(ui.modal_body, Lang.t("Войти через ChatGPT"), ui.begin_main_login), "primary", 20, 54)
	if not joined:
		UiKit.section_header(ui.modal_body, Lang.t("О городе") if primary else Lang.t("Тестовый мир"))
	note(Lang.t("Войдите через ChatGPT, чтобы открыть свой существующий город. Здания, ресурсы и армия останутся на общем сервере. Подключение по коду — дополнительный способ входа.") if primary else Lang.t("Это отдельный тестовый мир V6. Поселения действующей игры здесь пока недоступны; их прогресс сохранён в действующей версии."))
	styled(ui.button(ui.modal_body, Lang.t("Открыть основной город в браузере") if primary else Lang.t("Открыть действующую веб-версию"), func(): OS.shell_open(ui.OLD_SERVER_URL)), "tertiary", 18, 46)
	if ui.restoring_session:
		note(Lang.t("Восстанавливаем подключение к вашему городу…"), UiKit.BRONZE)
		styled(ui.button(ui.modal_body, Lang.t("Повторить подключение"), ui.restore_account), "secondary")
		version_line()
		return
	if not ui.connected():
		styled(ui.button(ui.modal_body, Lang.t("Подключить устройство") if primary else Lang.t("Подключиться к тестовому миру"), func():
			await ui.device_login()
			panels.account()
		), "primary", 20, 54)
		version_line()
		return
	if ui.saved_session_error:
		note(Lang.t("Не удалось сохранить вход на устройстве. Не закрывайте приложение до подключения второго устройства."), UiKit.WARN)
	if panels.enabled():
		UiKit.section_header(ui.modal_body, Lang.t("Поселение"))
		var names := card(Lang.t("Имена и поселения"), Lang.t("Имя игрока, название поселения и другие поселения аккаунта."), "kit_emb_helm")
		names.name = "NamesCard"
		names.add_action(Lang.t("Изменить"), "tertiary", Vector2(170, 50)).pressed.connect(profile)
		if not ui.state.v6.get("legacy_building_archive", []).is_empty():
			var kept := card(Lang.t("Архив прежних зданий"), Lang.t("Здания прежней версии и компенсация за них."), "kit_emb_chest")
			var open_archive: Button = kept.add_action(Lang.t("Архив прежних зданий"), "tertiary", Vector2(250, 50))
			open_archive.pressed.connect(panels.archive)
		UiKit.section_header(ui.modal_body, Lang.t("Другое устройство"))
		var pair := card(Lang.t("Код подключения"), Lang.t("Чтобы открыть этот же город на другом устройстве, получите код и введите его там. Код действует 10 минут."), "kit_emb_key", 104.0)
		pair.name = "PairCard"
		pair.add_action(Lang.t("Получить код подключения"), "secondary", Vector2(300, 52)).pressed.connect(panels.pairing_code)
	else:
		note(Lang.t("Введите код из своего города в веб-версии. Новое поселение для этого создавать не нужно.") if primary else Lang.t("Введите код из аккаунта веб-версии V6 или создайте отдельное тестовое поселение."))
		if not primary:
			styled(ui.button(ui.modal_body, Lang.t("Создать тестовое поселение"), ui.create_settlement), "primary", 20, 54)
	UiKit.section_header(ui.modal_body, Lang.t("Подключить по коду"))
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(line)
	var input := LineEdit.new()
	input.name = "PairInput"
	input.placeholder_text = Lang.t("16 знаков из веб-версии V6")
	input.max_length = 20
	input.custom_minimum_size = Vector2(300, 52)
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(input)
	var join: Button = ui.button(line, Lang.t("Открыть мой город") if primary else Lang.t("Подключить тестовое поселение"), func():
		var response: Dictionary = await ui.send_request("pair/accept", {"code":input.text})
		if response.has("error"):
			ui.show_error(response)
		else:
			ui.player_id = ""
			await ui.sync_account()
			panels.account()
	)
	styled(join, "secondary", 18, 52)
	var out: Button = ui.button(ui.modal_body, Lang.t("Выйти из аккаунта на устройстве"), ui.confirm_profile_action.bind(ui.sign_out_question(), ui.sign_out))
	styled(out, "tertiary", 17, 46)
	out.icon = UiKit.tex("kit_emb_exit")
	out.expand_icon = true
	out.add_theme_constant_override("icon_max_width", 26)
	version_line()
	last_open_usec = Time.get_ticks_usec() - started

## Native accounts use email, local profile selection and a one-time device transfer.
## Without an active profile the start window of the first launch opens.
func native_account() -> void:
	var started := Time.get_ticks_usec()
	if not ui.connected():
		ui.account_flow.show_choice()
		return
	var waiting: bool = ui.account_flow.waiting_for_town()
	if waiting and not ui.client_update_required:
		ui.account_flow.show_reconnect()
		return
	var primary := primary_server()
	ui.open_modal(Lang.t("Аккаунт"), "full", Lang.t("DRENOVAR · ОБЩИЙ ГОРОД") if primary else Lang.t("DRENOVAR · ТЕСТОВАЯ ВЕРСИЯ"))
	ui.message.text = ""
	oak_column(settlement_card() if not waiting and panels.enabled() else game_card())
	if ui.client_update_required:
		UiKit.section_header(ui.modal_body, Lang.t("Обновление"))
		note(Lang.t("Сервер запросил обновление приложения. Здесь указан номер установленной сборки."))
		styled(ui.button(ui.modal_body, Lang.t("Открыть сборки DRENOVAR"), func(): OS.shell_open("https://github.com/ali7prg/Drenovar/releases")), "secondary")
	if waiting:
		return
	if ui.restoring_session:
		note(Lang.t("Восстанавливаем подключение к вашему городу…"), UiKit.BRONZE)
		styled(ui.button(ui.modal_body, Lang.t("Повторить подключение"), ui.restore_account), "secondary")
	ui.account_flow.account_section(ui.modal_body)
	if panels.enabled():
		UiKit.section_header(ui.modal_body, Lang.t("Поселение"))
		var names := card(Lang.t("Имена и поселения"), Lang.t("Имя игрока, название поселения и другие поселения аккаунта."), "kit_emb_helm")
		names.name = "NamesCard"
		names.add_action(Lang.t("Изменить"), "tertiary", Vector2(170, 50)).pressed.connect(profile)
		if not ui.state.v6.get("legacy_building_archive", []).is_empty():
			var kept := card(Lang.t("Архив прежних зданий"), Lang.t("Здания прежней версии и компенсация за них."), "kit_emb_chest")
			var open_archive: Button = kept.add_action(Lang.t("Архив прежних зданий"), "tertiary", Vector2(250, 50))
			open_archive.pressed.connect(panels.archive)
		UiKit.section_header(ui.modal_body, Lang.t("Другое устройство"))
		var pair := card(Lang.t("Код подключения"), Lang.t("Чтобы открыть этот же город на другом устройстве, получите код и введите его там. Код действует 10 минут."), "kit_emb_key", 104.0)
		pair.name = "PairCard"
		pair.add_action(Lang.t("Получить код подключения"), "secondary", Vector2(300, 52)).pressed.connect(panels.pairing_code)
	version_line()
	last_open_usec = Time.get_ticks_usec() - started

func version_line() -> void:
	var line: Label = UiKit.label(ui.modal_body, Lang.t("Версия %s · сборка %s") % [ProjectSettings.get_setting("application/config/version"), ui.display_build()], 14, UiKit.INK_MUTED)
	line.name = "VersionLine"
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

## Sign-in in Safari with a confirmation code (shown large; never logged).
func login_code(primary: bool) -> void:
	var challenge: String = ui.login_proof.sha256_text()
	var code: String = challenge.left(8).to_upper()
	UiKit.section_header(ui.modal_body, Lang.t("Вход через ChatGPT") if primary else Lang.t("Подтверждение входа"))
	var caption: Label = UiKit.label(ui.modal_body, Lang.t("Код подтверждения"), 17, UiKit.BRONZE, UiKit.LABEL_FONT, false)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var plate := KitMore.CodePlate.new()
	plate.name = "LoginCode"
	plate.code = code
	plate.accessibility_name = Lang.t("Код подтверждения: ") + code
	ui.modal_body.add_child(plate)
	if ui.pending_login_save_error:
		note(Lang.t("Не удалось сохранить незавершённый вход. Если приложение перезапустится, начните вход заново."), UiKit.WARN)
	note(Lang.t("В Safari войдите в тот же аккаунт ChatGPT, которому принадлежит ваш город. Введите этот код и нажмите «Разрешить вход». Затем вернитесь в DRENOVAR — откроется существующий город."))
	styled(ui.button(ui.modal_body, Lang.t("Открыть вход через ChatGPT"), ui.open_login_page.bind(challenge)), "primary", 20, 54)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	for entry: Array in [[Lang.t("Скопировать код"), func(): DisplayServer.clipboard_set(code); ui.message.text = Lang.t("Код скопирован"), "secondary"],
			[Lang.t("Проверить вход"), ui.finish_login.bind(true), "tertiary"]]:
		var control: Button = styled(ui.button(row, entry[0], entry[1]), entry[2])
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var again := HBoxContainer.new()
	again.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(again)
	for entry: Array in [[Lang.t("Начать вход заново"), ui.restart_login], [Lang.t("Отмена входа"), ui.cancel_transfer]]:
		var control: Button = styled(ui.button(again, entry[0], entry[1]), "tertiary", 17, 46)
		control.size_flags_horizontal = Control.SIZE_EXPAND_FILL

## «Код подключения»: the code in groups of four on oak, how long it is valid, copy.
func pairing(response: Dictionary) -> void:
	var code := str(response.get("code", ""))
	ui.open_modal(Lang.t("Код подключения"), "dialog")
	var plate := KitMore.CodePlate.new()
	plate.name = "PairingCode"
	plate.code = code
	plate.accessibility_name = Lang.t("Код подключения: ") + code
	ui.modal_body.add_child(plate)
	# The server's own deadline (`expires_at`, server clock ms) against the server clock: the window
	# read `expiresAt`, never sent, and counted ten fresh minutes from the moment the answer arrived
	# (QA 1032-pc3: 10:01 shown with 595.8 s left on the server).
	var ends := float(response.get("expires_at", response.get("expiresAt", 0.0)))
	if ends <= 0.0:
		ends = float(ui.timer_now()) + 600000.0
	var left := Label.new()
	left.name = "PairingTime"
	left.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	left.add_theme_font_override("font", UiKit.LABEL_FONT)
	left.add_theme_font_size_override("font_size", 17)
	left.add_theme_color_override("font_color", UiKit.BRONZE)
	ui.modal_body.add_child(left)
	var tip: Label = UiKit.label(ui.modal_body, Lang.t("В веб-версии откройте «Аккаунт» и введите код. Показывайте код только своему устройству."), 16, UiKit.INK_MUTED)
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.modal_footer.show()
	var back: Button = styled(ui.button(ui.modal_footer, Lang.t("Готово"), panels.account), "tertiary", 18, 50)
	back.custom_minimum_size.x = 180
	var copy: Button = styled(ui.button(ui.modal_footer, Lang.t("Скопировать код"), func():
		DisplayServer.clipboard_set(code)
		ui.message.text = Lang.t("Код скопирован")), "secondary", 18, 50)
	copy.name = "CopyCode"
	copy.custom_minimum_size.x = 240
	copy.icon = UiKit.tex("kit_emb_copy")
	copy.expand_icon = true
	copy.add_theme_constant_override("icon_max_width", 26)
	var renew: Button = styled(ui.button(ui.modal_footer, Lang.t("Получить новый код"), panels.pairing_code), "secondary", 18, 50)
	renew.name = "RenewCode"
	renew.custom_minimum_size.x = 240
	renew.hide()
	# At zero the code is shown as spent and the window offers a new one in place of «Скопировать».
	var show_left := func() -> void:
		var remaining := ends - float(ui.timer_now())
		if remaining > 0.0:
			left.text = "%s · %s" % [Lang.t("Действует ещё"), ui.clock_text(ceili(remaining / 1000.0))]
			return
		left.text = Lang.t("Код истёк · получите новый код")
		left.add_theme_color_override("font_color", UiKit.INK)
		plate.modulate = Color(1, 1, 1, 0.4)
		copy.hide()
		renew.show()
	var clock := Timer.new()
	clock.wait_time = 1.0
	clock.autostart = true
	left.add_child(clock)
	clock.timeout.connect(show_left)
	show_left.call()

## A question before an action: a medallion, the question, «Отмена» and the action.
## «Отмена» returns to the account (as the window it replaces did).
func confirm(question: String, action: Callable, confirm_text := "Подтвердить", danger := true, emblem := "kit_emb_exit") -> void:
	confirm_text = Lang.t(confirm_text)
	ui.open_modal(Lang.t("Подтверждение"), "dialog")
	var medal := MedalHead.new()
	medal.emblem = UiKit.tex(emblem)
	ui.modal_body.add_child(medal)
	var text: Label = UiKit.label(ui.modal_body, question, 19, UiKit.INK)
	text.name = "Question"
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.modal_footer.show()
	var cancel: Button = styled(ui.button(ui.modal_footer, Lang.t("Отмена"), ui.show_account), "tertiary", 18, 52)
	cancel.custom_minimum_size.x = 190
	var go: Button = styled(ui.button(ui.modal_footer, confirm_text, action), "danger" if danger else "primary", 19, 52)
	go.name = "ConfirmAction"
	go.custom_minimum_size.x = 230

## «Имена и поселения»: the player's and the settlement's names (editNames) and the
## settlements of the account (switch with a confirmation).
func profile() -> void:
	ui.open_modal(Lang.t("Имена и поселения"), "full", Lang.t("ПРОФИЛЬ"))
	oak_column(settlement_card())
	var wait: Label = note(Lang.t("Загружаем поселения…"), UiKit.BRONZE)
	var generation: int = ui.modal_generation
	var answer: Dictionary = await ui.request("account")
	if generation != ui.modal_generation:
		return
	wait.queue_free()
	if not answer.has("profiles"):
		ui.show_error(answer)
		styled(ui.button(ui.modal_body, Lang.t("Повторить"), profile), "secondary")
		return
	if answer.get("playerId") != null:
		UiKit.section_header(ui.modal_body, Lang.t("Имена"))
		ui.add_name_fields(answer, profile)
	UiKit.section_header(ui.modal_body, Lang.t("Поселения аккаунта"))
	for item: Dictionary in answer.profiles:
		var row := KitMore.Card.new()
		row.title = str(item.get("name", Lang.t("Поселение")))
		row.subtitle = Lang.t("%s воинов") % ui.format_balance(int(item.get("troops", 0)))
		row.icon = UiKit.tex("kit_emb_town")
		row.icon_mode = "disc"
		row.custom_minimum_size.y = 84
		ui.modal_body.add_child(row)
		if item.get("active", false):
			row.ribbon = Lang.t("Текущее")
			row.plate = "gold"
		else:
			var id := str(item.id)
			row.add_action(Lang.t("Открыть"), "secondary", Vector2(170, 48)).pressed.connect(ui.confirm_profile_action.bind(Lang.t("Открыть «%s»?") % item.name, ui.select_profile.bind(id)))
	if answer.profiles.is_empty():
		styled(ui.button(ui.modal_body, Lang.t("Основать поселение"), ui.create_settlement), "primary", 20, 54)

## The medallion at the head of a confirmation.
class MedalHead extends Control:
	var emblem: Texture2D

	func _init() -> void:
		custom_minimum_size.y = 84
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		KitMore.Paint.draw_medal(self, Vector2(size.x * 0.5, 42.0), 76.0, emblem, true)
