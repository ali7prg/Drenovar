extends HBoxContainer
## PC builds (1034): «Свернуть» and «Выйти из игры» in the top right corner of the screen.
##
## The game opens full screen without a title bar, so a player saw no way to leave or hide it
## (Alt+F4 and the Windows key are not known to everyone). «–» minimises the window to the task bar;
## «×» asks «Выйти из игры?» and closes the game the way the window's own close does (every node
## gets the close request first: the window place, the profiles and the diagnostics are saved).
## The settlement lives on the server: nothing is lost. Menu → «Выйти из игры» asks the same.

const Lang = preload("res://src/i18n/loc.gd")
const UiKit = preload("res://src/ui_kit.gd")
const MenuView = preload("res://src/v6_menu.gd")

var ui: Node            # src/main.gd

func _init(host: Node) -> void:
	ui = host
	name = "WindowControls"

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 6)
	set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	grow_horizontal = Control.GROW_DIRECTION_BEGIN
	offset_right = -8
	offset_top = 6
	add_child(make_button("MinimiseButton", "minimise", Lang.t("Свернуть игру"), minimise))
	add_child(make_button("ExitGameButton", "close", Lang.t("Выйти из игры"), ask_exit))

func make_button(node_name: String, glyph: String, tip: String, action: Callable) -> Button:
	var control := Button.new()
	control.name = node_name
	control.flat = true
	control.focus_mode = Control.FOCUS_NONE
	control.custom_minimum_size = Vector2(34, 34)
	control.tooltip_text = tip
	control.accessibility_name = tip
	control.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		control.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	control.pressed.connect(action)
	control.mouse_entered.connect(control.queue_redraw)
	control.mouse_exited.connect(control.queue_redraw)
	control.draw.connect(func():
		var hot := control.is_hovered()
		var c := control.size * 0.5
		var danger := glyph == "close"
		control.draw_circle(c, 16.0, Color(0, 0, 0, 0.35))
		control.draw_circle(c, 15.0, (Color("#a3261d") if danger else Color("#3a2a17")) if hot else Color(0.08, 0.055, 0.03, 0.86))
		control.draw_arc(c, 15.0, 0.0, TAU, 32, Color("#e9c15f") if hot else Color("#a8803f"), 1.4, true)
		var ink := Color("#fbf1dc")
		if danger:
			control.draw_line(c + Vector2(-5.5, -5.5), c + Vector2(5.5, 5.5), ink, 2.2, true)
			control.draw_line(c + Vector2(5.5, -5.5), c + Vector2(-5.5, 5.5), ink, 2.2, true)
		else:
			control.draw_line(c + Vector2(-6, 4), c + Vector2(6, 4), ink, 2.2, true))
	return control

func minimise() -> void:
	var window := get_window()
	# macOS: a window in its own full-screen Space cannot go to the Dock directly; it leaves full
	# screen first (an animation of about half a second), then minimises.
	if OS.get_name() == "macOS" and window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]:
		window.mode = Window.MODE_WINDOWED
		await get_tree().create_timer(0.9).timeout
		if not is_instance_valid(window):
			return
	window.mode = Window.MODE_MINIMIZED

## «Выйти из игры?»: the settlement is kept on the server; «Выйти» closes the game.
func ask_exit() -> void:
	ui.open_modal(Lang.t("Выйти из игры?"), "dialog")
	var medal := MenuView.MedalHead.new()
	medal.emblem = UiKit.tex("kit_emb_exit")
	ui.modal_body.add_child(medal)
	var text: Label = UiKit.label(ui.modal_body, Lang.t("Поселение сохранено на сервере: стройка, обучение и производство идут и без вас. Вернуться можно в любой момент."), 19, UiKit.INK)
	text.name = "ExitQuestion"
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ui.modal_footer.show()
	var stay: Button = UiKit.style_button(ui.button(ui.modal_footer, Lang.t("Остаться"), ui.close_modal), "tertiary", 18)
	stay.name = "StayInGame"
	stay.custom_minimum_size = Vector2(190, 52)
	var hide_game: Button = UiKit.style_button(ui.button(ui.modal_footer, Lang.t("Свернуть"), func():
		ui.close_modal()
		minimise()), "secondary", 18)
	hide_game.name = "MinimiseGame"
	hide_game.custom_minimum_size = Vector2(170, 52)
	var leave: Button = UiKit.style_button(ui.button(ui.modal_footer, Lang.t("Выйти из игры"), exit_game), "danger", 19)
	leave.name = "ConfirmExitGame"
	leave.custom_minimum_size = Vector2(190, 52)

## The same path as the window's close: every node hears the close request, then the game ends.
func exit_game() -> void:
	var tree := get_tree()
	tree.root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	tree.quit()
