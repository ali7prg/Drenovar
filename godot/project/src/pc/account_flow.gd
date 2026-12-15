extends Node
## Accounts on a computer (the PC builds from 1033): the first launch as a guest, saving the settlement
## with an email address and a one-time code, signing in with a code, switching profiles, signing out.
## There is no Google sign-in in the PC build (the browser flow of 1033 pc1–pc4 is gone).
##
## First launch (no profile on this computer):
##   launch → the intro of DRENOVAR at once on the local first-launch settlement (nothing on the
##   server; no email, password or registration). From the first frame there are «Skip intro» and an
##   unobtrusive «Played before? Sign in»: a returning player enters an email, gets a code and opens
##   their settlement right away (the intro is skipped). After the intro, the window
##     «Save settlement»                — the server creates the guest (a game ID and one settlement,
##                                        POST /api/auth/guest: the temporary server session that keeps
##                                        the guest's actions), then the email → the code → the same
##                                        settlement becomes a permanent account of that address
##                                        (accounts-v1 link: buildings, resources and tasks unchanged);
##                                        a nickname is offered after the confirmation;
##     «Sign in to an existing account» — an email and a code; never creates anything;
##     «Later»                          — play as a guest (the server keeps the settlement; it opens
##                                        on this computer only until it is saved: Menu → Account).
##   Closing the game on that window brings it back at the next launch.
## An address that already belongs to another settlement: nothing is overwritten or merged; after the
## code the player opens that settlement, returns to the guest game or gives another address.
## Guest creation: the device key is generated and sealed in the vault (src/pc/account_vault.gd)
##   before the request leaves; the button turns busy at once and ignores more clicks; a lost answer
##   is repeated with the same key, also after a restart: the same game ID comes back.
## Later launches open the last active profile; a connection error offers «Try again» and never
## creates anything. Menu → Account: the address the settlement is saved with, «Switch account» (the
## profiles of this computer, «Sign in with another email») and «Sign out».
## Every answer of the server is tied to the profile it was asked for (main.gd send_request): an answer
## for the previous profile is dropped after a switch. Codes and addresses are never logged.

const Lang = preload("res://src/i18n/loc.gd")
const UiKit = preload("res://src/ui_kit.gd")
const KitMore = preload("res://src/kit_more.gd")
const SafeArea = preload("res://src/safe_area.gd")
const AccountVault = preload("res://src/pc/account_vault.gd")
const FIRST_STATE := "res://assets/first-launch-state.json"
const LOCAL_PLAYER := "first-launch"

var ui: Node                    # main.gd
var vault := AccountVault.new()
var info := {}                  # /api/auth/info accounts block
var first_launch := false       # no profile is open: the local first-launch settlement is on screen
var creating := false
var signing := false
var login_from_intro := false   # «Played before? Sign in» pressed during the intro
var email_state := {}           # {email, purpose, session, hint, resend_at}
var after_choice := Callable()
var intro_overlay: CanvasLayer
var intro_controls: CanvasLayer   # «Skip intro» and «Played before? Sign in» (loading and intro)

func _init(host: Node) -> void:
	ui = host
	name = "AccountFlow"
	process_mode = Node.PROCESS_MODE_ALWAYS

func _exit_tree() -> void:
	vault.finish()

# ------------------------------------------------------------------ launch

## Reads the vault on a worker thread (DPAPI on Windows) while the launch screen works.
func load_vault() -> void:
	var thread := Thread.new()
	thread.start(vault.load_now)
	while thread.is_alive():
		await get_tree().process_frame
	thread.wait_to_finish()
	if vault.data.has("pending_legacy") and pending_recovery().is_empty():
		vault.data.erase("pending_legacy")
		vault.changed = true
	if vault.migrated_from_1032 or vault.changed:
		var saved := await vault.save()
		if saved and vault.migrated_from_1032:
			ui.diagnostics.log_event("accounts_migrated", {"from": "session_store"}, Time.get_unix_time_from_system(), false)

## The local settlement of the first launch (a fresh settlement of the shared server, without any
## identity): the intro plays on it and the save window stands over it.
func first_launch_state() -> Dictionary:
	var parsed: Variant = JSON.parse_string(Lang.localize_json(FileAccess.get_file_as_string(FIRST_STATE)))
	if not parsed is Dictionary:
		return {}
	var game_state: Dictionary = parsed
	game_state.playerId = LOCAL_PLAYER
	game_state.serverTime = Time.get_unix_time_from_system() * 1000.0
	if game_state.get("adventure") is Dictionary:
		game_state.adventure.serverTime = game_state.serverTime
	return {"state": game_state, "offset": 0.0}

## main.gd _ready, after the launch screen: what the computer's accounts ask for.
func after_launch() -> void:
	if not vault.active().is_empty():
		ask_info()
		if vault.stage() == "choice" and is_guest(vault.active()):
			# The game was closed on the save window after the guest was made: it comes back over the
			# settlement once that is on screen.
			var deadline := Time.get_ticks_msec() + 60000
			while ui.restoring_session and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
			if not ui.modal.visible and str(ui.session) == vault.active():
				show_choice()
		return
	first_launch = true
	if not str(vault.data.get("pending_guest", "")).is_empty():
		# The guest was being created when the game closed: the same creation again (same key).
		show_choice()
		ensure_guest()
		return
	if vault.stage() in ["choice", "done"]:
		show_choice()
		return
	vault.set_stage("intro")
	vault.save()
	play_first_intro()

func ask_info() -> void:
	var answer: Dictionary = await ui.send_request("auth/info", null, false, 8.0)
	if answer.get("accounts") is Dictionary:
		info = answer.accounts

func method_on(kind: String) -> bool:
	# Unknown (no answer yet): offer it; the server says so if it is off.
	return info.is_empty() or bool(info.get(kind, false))

## A guest: a profile of this computer that no email (or the ChatGPT sign-in of 1032) opens elsewhere.
func is_guest(session: String) -> bool:
	var entry := vault.profile(session)
	if entry.is_empty():
		return false
	var methods: Array = entry.get("methods", [])
	return bool(entry.get("guest", true)) and methods.is_empty()

static func email_of(entry: Dictionary) -> String:
	for m in entry.get("methods", []):
		if m is Dictionary and str(m.get("kind", "")) == "email":
			return str(m.get("hint", ""))
	return ""

# ------------------------------------------------------------------ the intro (local)

func play_first_intro() -> void:
	show_intro_controls()
	show_intro_overlay()
	# The forest of the intro loads first (seconds on a graphics card; minutes on a computer without
	# one): «Skip intro» and «Played before? Sign in» stay on screen the whole time.
	var deadline := Time.get_ticks_msec() + 600000
	while is_instance_valid(intro_overlay) and Time.get_ticks_msec() < deadline:
		if ui.forest_game != null and ui.forest_game.world_ready() and not ui.scene_loading:
			break
		await get_tree().process_frame
	if not is_instance_valid(intro_overlay):
		return   # skipped or «Sign in» while loading
	close_intro_overlay()
	if ui.forest_game == null or not ui.forest_game.world_ready():
		intro_done(true)
		return
	ui.story_flow.play_intro()
	var intro: Node = ui.story_flow.intro
	if intro == null:
		intro_done(true)
		return
	# The intro's own «Skip» gives way to the one that has been on screen since the launch (the same
	# button through the loading and the intro: a press is never lost between the two).
	var own_skip: Variant = intro.get("skip_button")
	if own_skip is Button:
		(own_skip as Button).visible = false
		(own_skip as Button).name = "IntroOwnSkip"
	intro.finished.connect(func(skipped: bool): intro_done(skipped))

## «Skip intro» and «Played before? Sign in», from the first moment to the end of the intro: one layer
## above the loading screen and the intro. Up to 1033 pc7 the loading screen and the intro each had
## their own pair; a press while one replaced the other went to a button that was being freed (QA
## 1033 pc7: once no email window after «Played before? Sign in»).
func show_intro_controls() -> void:
	close_intro_controls()
	intro_controls = CanvasLayer.new()
	intro_controls.name = "FirstLaunchControls"
	intro_controls.layer = 32
	add_child(intro_controls)
	var skip := Button.new()
	skip.name = "SkipIntro"
	intro_controls.add_child(skip)
	skip_look(skip)
	skip.pressed.connect(skip_first_intro)
	already_played_button(intro_controls)

func close_intro_controls() -> void:
	if is_instance_valid(intro_controls):
		intro_controls.queue_free()
	intro_controls = null

## The loading screen of the intro's forest (opaque; the controls stand above it).
func show_intro_overlay() -> void:
	intro_overlay = CanvasLayer.new()
	intro_overlay.name = "FirstLaunchIntro"
	intro_overlay.layer = 31
	add_child(intro_overlay)
	var shade := ColorRect.new()
	shade.color = Color("#0b0805")
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	intro_overlay.add_child(shade)
	var title := Label.new()
	title.text = "DRENOVAR"
	title.add_theme_font_override("font", UiKit.TITLE_FONT)
	title.add_theme_font_size_override("font_size", 54)
	title.add_theme_color_override("font_color", UiKit.GOLD)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	title.offset_left = -400
	title.offset_right = 400
	title.offset_top = -70
	title.offset_bottom = 0
	shade.add_child(title)
	var line := Label.new()
	line.name = "IntroLoadingLine"
	line.text = Lang.t("Готовим вступление…")
	line.add_theme_font_override("font", UiKit.LABEL_FONT)
	line.add_theme_font_size_override("font_size", 20)
	line.add_theme_color_override("font_color", UiKit.GOLD_DIM)
	line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	line.offset_left = -400
	line.offset_right = 400
	line.offset_top = 10
	line.offset_bottom = 50
	shade.add_child(line)
	# The screen hides the whole city: its 3D pass stops (main.gd cover_city, as under a full-screen
	# window). On a computer without a graphics card the city drawn behind this screen took every
	# frame to seconds (QA 1033 pc7: 4–15 s frames, 88 s from «Skip intro» to the save window, the
	# forest not loaded after 3 min) and left the forest's worker threads no processor.
	ui.cover_city(true)

## `uncover`: the city is drawn again (the intro starts); a window that hides it opens instead after a
## skip or «Sign in», and decides itself (main.gd open_modal).
func close_intro_overlay(uncover := true) -> void:
	if is_instance_valid(intro_overlay):
		intro_overlay.queue_free()
		if uncover and not (ui.modal.visible and ui.modal_layout == "full"):
			ui.cover_city(false)
	intro_overlay = null

## «Skip intro» (the button or Esc), while the forest loads or during the intro: the save window at once.
func skip_first_intro() -> void:
	if not first_launch or login_from_intro or not is_instance_valid(intro_controls):
		return
	close_intro_controls()
	var intro: Node = ui.story_flow.intro
	if intro != null and is_instance_valid(intro) and bool(intro.get("running")) and intro.has_method("skip"):
		intro.call("skip")   # its «finished» brings the save window (intro_done)
		return
	close_intro_overlay(false)
	intro_done(true)

func skip_look(skip: Button) -> void:
	skip.text = Lang.t("Пропустить вступление") + "  ›"
	skip.flat = false
	skip.focus_mode = Control.FOCUS_ALL
	UiKit.style_button(skip, "secondary", 19)
	skip.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	skip.offset_left = -SafeArea.right(24) - 306
	skip.offset_right = -SafeArea.right(24)
	skip.offset_top = SafeArea.top(20)
	skip.offset_bottom = skip.offset_top + 52
	skip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	skip.shortcut = Shortcut.new()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	skip.shortcut.events = [esc]
	skip.shortcut_in_tooltip = false

## A quiet link in the top left corner: a returning player opens their settlement without the intro.
func already_played_button(parent: Node) -> Button:
	var button := Button.new()
	button.name = "AlreadyPlayed"
	button.text = Lang.t("Уже играл? Войти")
	button.flat = true
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.add_theme_font_override("font", UiKit.LABEL_FONT)
	button.add_theme_font_size_override("font_size", 18)
	button.add_theme_color_override("font_color", Color(0.97, 0.89, 0.68, 0.78))
	button.add_theme_color_override("font_hover_color", Color("#f7e2ad"))
	button.add_theme_color_override("font_focus_color", Color("#f7e2ad"))
	button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	button.offset_left = SafeArea.left(24)
	button.offset_top = SafeArea.top(24)
	button.offset_right = button.offset_left + 306
	button.offset_bottom = button.offset_top + 44
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.pressed.connect(already_played)
	parent.add_child(button)
	return button

func already_played() -> void:
	if not first_launch or login_from_intro:
		return
	login_from_intro = true
	close_intro_controls()
	close_intro_overlay(false)
	ui.story_flow.remember_local("intro")
	var intro: Node = ui.story_flow.intro
	if intro != null and is_instance_valid(intro) and intro.has_method("skip"):
		intro.call("skip")
	vault.set_stage("choice")
	vault.save()
	show_email("login")

func intro_done(_skipped: bool) -> void:
	close_intro_controls()
	close_intro_overlay(false)
	if not first_launch:
		return
	# The intro counts as seen on this computer (story_flow.gd local_seen): a new guest does not get
	# it a second time.
	ui.story_flow.remember_local("intro")
	if login_from_intro:
		return
	if vault.stage() != "done":
		vault.set_stage("choice")
		vault.save()
	show_choice()

# ------------------------------------------------------------------ the save window

func lock_window() -> void:
	ui.modal_required = true
	if is_instance_valid(ui.modal_close):
		ui.modal_close.hide()

## The ways on, as large buttons (title and a line under it), mouse and keyboard.
func choice_button(parent: Container, title: String, line: String, kind: String, emblem: String) -> Button:
	var button := Button.new()
	UiKit.style_button(button, kind, 24)
	button.custom_minimum_size = Vector2(0, 112)
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ring := UiKit.flat(Color.TRANSPARENT, UiKit.GOLD, 14, Vector2.ZERO, 3)
	ring.draw_center = false
	ring.expand_margin_left = 5
	ring.expand_margin_right = 5
	ring.expand_margin_top = 5
	ring.expand_margin_bottom = 5
	button.add_theme_stylebox_override("focus", ring)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 18)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 26
	row.offset_right = -26
	button.add_child(row)
	var icon := TextureRect.new()
	icon.texture = UiKit.tex(emblem)
	icon.custom_minimum_size = Vector2(56, 56)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(icon)
	var words := VBoxContainer.new()
	words.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.alignment = BoxContainer.ALIGNMENT_CENTER
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_theme_constant_override("separation", 4)
	row.add_child(words)
	# The kit's own ink for this plate (dark ink on gold, ivory on lapis), as its buttons have.
	var ink: Array = UiKit.BUTTON_TEXT.get(kind, UiKit.BUTTON_TEXT.tertiary)
	var colours: Color = ink[0]
	var head := Label.new()
	head.name = "Title"
	head.text = title
	head.add_theme_font_override("font", UiKit.LABEL_FONT)
	head.add_theme_font_size_override("font_size", 25)
	head.add_theme_color_override("font_color", colours)
	head.add_theme_color_override("font_outline_color", ink[1])
	head.add_theme_constant_override("outline_size", maxi(int(ink[2]), 2))
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(head)
	var sub := Label.new()
	sub.name = "Line"
	sub.text = line
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.add_theme_font_override("font", UiKit.BODY_FONT)
	sub.add_theme_font_size_override("font_size", 17)
	sub.add_theme_color_override("font_color", Color(colours, 0.88))
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	words.add_child(sub)
	button.text = ""
	button.tooltip_text = line
	button.accessibility_name = title
	parent.add_child(button)
	return button

## After the intro (and whenever no settlement is chosen yet): «Save settlement», «Sign in to an
## existing account» and a quiet «Later». Without a settlement of this computer (after «Sign out» or a
## key the server refused): «Sign in to an existing account» and «Start a new settlement».
func show_choice(status := "") -> void:
	# Which ways in the server offers (no identity is sent).
	if info.is_empty():
		ask_info()
	var menu = ui.v6_panels.menu_view
	var returning := vault.active().is_empty() and vault.stage() == "done"
	ui.open_modal(Lang.t("Вход в DRENOVAR") if returning else Lang.t("Сохраните поселение"), "full", Lang.t("DRENOVAR · АККАУНТ"))
	lock_window()
	menu.oak_column(menu.game_card())
	UiKit.section_header(ui.modal_body, Lang.t("Как продолжить") if returning else Lang.t("Вступление пройдено"))
	if not returning:
		UiKit.label(ui.modal_body, Lang.t("Сохраните поселение с адресом почты: оно откроется на любом устройстве по коду из письма, со всеми постройками, ресурсами и заданиями."), 18, UiKit.INK)
	var column := VBoxContainer.new()
	column.name = "AccountChoice"
	column.add_theme_constant_override("separation", 18)
	ui.modal_body.add_child(column)
	var first: Button
	var second: Button
	if returning:
		first = choice_button(column, Lang.t("Войти в существующий аккаунт"),
			Lang.t("Введите почту — пришлём код, и поселение откроется с сохранённого места."), "primary", "kit_emb_key")
		first.name = "SignInExisting"
		first.pressed.connect(show_email.bind("login"))
		second = choice_button(column, Lang.t("Начать новое поселение"),
			Lang.t("Гостевое поселение: сохранить его по почте можно в любой момент."), "secondary", "kit_emb_town")
		second.name = "StartNew"
		second.pressed.connect(start_new)
	else:
		first = choice_button(column, Lang.t("Сохранить поселение"),
			Lang.t("Укажите почту и введите код из письма. Пароль не нужен."), "primary", "kit_emb_town")
		first.name = "SaveSettlement"
		first.pressed.connect(save_settlement)
		second = choice_button(column, Lang.t("Войти в существующий аккаунт"),
			Lang.t("Уже играли? Откройте своё поселение по коду из письма."), "secondary", "kit_emb_key")
		second.name = "SignInExisting"
		second.pressed.connect(show_email.bind("login"))
	first.focus_neighbor_bottom = second.get_path()
	second.focus_neighbor_top = first.get_path()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	if not returning:
		var later: Button = menu.styled(ui.button(row, Lang.t("Позже — играть как гость"), play_later), "tertiary", 17, 46)
		later.name = "PlayLater"
		later.tooltip_text = Lang.t("Гостевое поселение хранится на сервере, но открывается только на этом устройстве, пока вы не сохраните его по почте (Меню → Аккаунт).")
		later.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	elif not vault.profiles().is_empty():
		var saved: Button = menu.styled(ui.button(row, Lang.t("Профили на этом устройстве"), show_switch), "tertiary", 17, 46)
		saved.name = "SavedProfiles"
		saved.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "ChoiceStatus"
	note.visible = not status.is_empty()
	if creating:
		set_busy(first, true, Lang.t("Готовим ваше поселение…"))
	focus_if_visible.call_deferred(first)

## A choice button turns busy (its title says what happens; the other ways wait too).
func set_busy(button: Button, on: bool, title := "") -> void:
	if not is_instance_valid(button):
		return
	button.disabled = on
	for other_name in ["SignInExisting", "SaveSettlement", "StartNew", "PlayLater", "SavedProfiles"]:
		var other: Button = ui.modal_body.find_child(other_name, true, false)
		if other != null and other != button:
			other.disabled = on
	var head: Label = button.find_child("Title", true, false)
	var sub: Label = button.find_child("Line", true, false)
	if head != null:
		if on:
			head.set_meta("idle", head.text)
			head.text = title
		elif head.has_meta("idle"):
			head.text = str(head.get_meta("idle"))
	if sub != null:
		if on:
			sub.set_meta("idle", sub.text)
			sub.text = Lang.t("Это займёт пару секунд. Окно можно не закрывать.")
		elif sub.has_meta("idle"):
			sub.text = str(sub.get_meta("idle"))

func choice_status(text: String) -> void:
	var note: Label = ui.modal_body.find_child("ChoiceStatus", true, false)
	if note != null:
		note.text = text
		note.visible = not text.is_empty()
	elif not text.is_empty():
		ui.message.text = text

func save_settlement() -> void:
	if creating:
		return
	if not await ensure_guest():
		return
	show_email("link")

func play_later() -> void:
	if creating:
		return
	if not await ensure_guest():
		return
	vault.set_stage("done")
	await vault.save()
	ui.modal_required = false
	ui.close_modal()
	ui.message.text = Lang.t("Сохранить поселение можно в любой момент: Меню → Аккаунт.")

func start_new() -> void:
	if creating:
		return
	vault.set_stage("choice")
	if not await ensure_guest():
		return
	show_choice()

# ------------------------------------------------------------------ the guest (the server session)

## The settlement of this computer for the save window: the one already open, or a new guest created
## by the server (a game ID and one settlement) and opened. True once it is on screen.
func ensure_guest() -> bool:
	if not vault.active().is_empty() and str(ui.session) == vault.active() and not first_launch:
		return true
	if creating:
		while creating:
			await get_tree().process_frame
		return not vault.active().is_empty() and str(ui.session) == vault.active()
	creating = true
	var button: Button = ui.modal_body.find_child("SaveSettlement", true, false)
	if button == null:
		button = ui.modal_body.find_child("StartNew", true, false)
	set_busy(button, true, Lang.t("Готовим ваше поселение…"))
	choice_status("")
	# The key of this creation, sealed before anything leaves (a repeat sends the same one).
	var key := str(vault.data.get("pending_guest", ""))
	if not AccountVault.SessionStore.is_device(key):
		key = AccountVault.new_session()
		vault.data.pending_guest = key
		vault.data.pending_guest_at = Time.get_unix_time_from_system()
		if not await vault.save():
			vault.data.pending_guest = ""
			creating = false
			set_busy(button, false)
			choice_status(Lang.t("Не удалось сохранить ключ аккаунта на этом устройстве: %s.") % vault.last_error)
			return false
	var answer: Dictionary = {}
	for attempt in 4:
		answer = await ui.send_request("auth/guest", {"lang": Lang.language}, true, 20.0, "guest-" + key.sha256_text().left(24), "", Callable(), PackedStringArray(), key)
		if not ui.transient_failure(answer):
			break
		await get_tree().create_timer([1.0, 2.0, 4.0, 4.0][attempt]).timeout
	if not answer.get("playerId") is String:
		creating = false
		set_busy(button, false)
		if answer.get("transportFailure", false) or int(answer.get("httpStatus", 0)) >= 500:
			choice_status(Lang.t("Нет связи с сервером. Ваш выбор сохранён — нажмите ещё раз, поселение будет тем же."))
		elif str(answer.get("code", "")) == "RATE_LIMITED":
			choice_status(Lang.t("С этой сети сегодня создано много поселений. Попробуйте позже или войдите в существующий аккаунт."))
		else:
			choice_status(ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил")))))
		return false
	vault.remember(key, {"playerId": answer.playerId, "guest": true})
	vault.set_active(key)
	vault.data.pending_guest = ""
	await vault.save()
	ui.diagnostics.log_event("guest_created", {"created": answer.get("created", false)}, Time.get_unix_time_from_system(), false)
	var opened := await open_profile(key)
	creating = false
	return opened

## Opens a profile of this computer: the game state of its key replaces what is on screen.
func open_profile(session: String) -> bool:
	first_launch = false
	login_from_intro = false
	ui.switch_session(session)
	ui.open_modal(Lang.t("Аккаунт"), "dialog")
	lock_window()
	UiKit.label(ui.modal_body, Lang.t("Открываем поселение…"), 20, UiKit.BRONZE).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var generation := int(ui.profile_generation)
	var ok: bool = await ui.load_switched_state()
	if generation != int(ui.profile_generation):
		return false
	if ok:
		refresh_profile_info(session)
	ui.close_modal()
	if not ok:
		show_reconnect()
	return ok

## The server's summary of the active profile into the saved list (nickname, settlement, world, address).
func refresh_profile_info(session := "") -> void:
	var key := session if not session.is_empty() else str(ui.session)
	if not AccountVault.SessionStore.is_device(key) or vault.profile(key).is_empty():
		return
	var generation := int(ui.profile_generation)
	var me: Dictionary = await ui.send_request("auth/me", null, false, 10.0, "", "", Callable(), PackedStringArray(), key)
	if generation != int(ui.profile_generation) or str(ui.session) != key or vault.profile(key).is_empty() or me.get("cancelled", false):
		return
	if me.get("playerId") is String:
		vault.remember(key, me)
	elif not str(ui.player_id).is_empty() and str(ui.state.get("playerId", "")) == str(ui.player_id) and ui.state.get("city") is Dictionary:
		vault.remember(key, {"playerId": str(ui.state.get("playerId", "")), "settlement": str(ui.state.city.get("name", ""))})
	if vault.changed:
		await vault.save()

## The active key reached the server but has no settlement there (a 1032 key that never joined a
## city): the sign-in window, never a new base by itself. The key stays in the saved list.
func no_settlement_for_active() -> void:
	vault.data.active = ""
	vault.set_stage("done")
	await vault.save()
	first_launch = true
	show_choice(Lang.t("У сохранённого ключа нет поселения на сервере. Войдите по почте или начните новое поселение."))

## A launch whose profile could not be reached: try again (never a new base).
func show_reconnect() -> void:
	ui.open_modal(Lang.t("Нет связи"), "dialog")
	lock_window()
	UiKit.label(ui.modal_body, Lang.t("Не удалось подключиться к поселению. Проверьте интернет и повторите — ваш профиль сохранён на этом устройстве."), 19, UiKit.INK)
	ui.modal_footer.show()
	var again: Button = ui.v6_panels.menu_view.styled(ui.button(ui.modal_footer, Lang.t("Повторить"), func():
		await open_profile(str(ui.session))), "primary", 19, 52)
	again.custom_minimum_size.x = 220
	if vault.profiles().size() > 1:
		var other: Button = ui.v6_panels.menu_view.styled(ui.button(ui.modal_footer, Lang.t("Сменить аккаунт"), show_switch), "secondary", 18, 52)
		other.name = "SwitchAccount"
	focus_if_visible.call_deferred(again)

func finish_after() -> void:
	if after_choice.is_valid():
		var next := after_choice
		after_choice = Callable()
		next.call()

## Where a cancelled or failed sign-in goes back to.
func back_to_start(text: String) -> void:
	if first_launch or vault.active().is_empty():
		show_choice(text)
	else:
		show_switch()
		if not text.is_empty():
			ui.message.text = text

# A separate, opt-in recovery screen for a previously migrated town.
# The normal login, guest creation and email linking never contact the old Site.
func recovery_available() -> bool:
	if ui.endpoint == ui.LIVE_SERVER and ui.OLD_SERVER == ui.OLD_SERVER_URL:
		return true
	# Isolated QA must use two local servers. Never send a Site session to a staging override.
	for origin: String in [ui.endpoint, ui.OLD_SERVER]:
		if not origin.begins_with("http://127.0.0.1:"):
			return false
		var port := origin.trim_prefix("http://127.0.0.1:")
		if not port.is_valid_int() or int(port) < 1 or int(port) > 65535 or port != str(int(port)):
			return false
	return true

func pending_recovery() -> Dictionary:
	var item: Variant = vault.data.get("pending_legacy")
	if not item is Dictionary or not recovery_available():
		return {}
	var key := str(item.get("key", ""))
	var proof := str(item.get("proof", ""))
	var ttl := float(item.get("until", 0)) - Time.get_unix_time_from_system()
	if item.get("server") != ui.endpoint or item.get("site") != ui.OLD_SERVER or item.get("active") != vault.active():
		return {}
	if not AccountVault.SessionStore.is_device(key) or not vault.profile(key).is_empty() or key == str(ui.session):
		return {}
	if ttl <= 0 or ttl > 300.0 or proof.length() != 64 or not proof.is_valid_hex_number(false):
		return {}
	return item

func recovery_button(parent: Container, id: String, title: String, action: Callable, kind := "secondary") -> Button:
	var menu = ui.v6_panels.menu_view
	var control: Button = menu.styled(ui.button(parent, title, action), kind, 18, 50)
	control.name = id
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return control

func show_recovery(status := "") -> void:
	if signing or creating or not recovery_available():
		return
	# If iOS closed the app during Safari, return here to resume with the sealed proof.
	ui.open_modal(Lang.t("Восстановление города"), "account")
	lock_window()
	var body: Container = ui.modal_body
	var item := pending_recovery()
	if item.is_empty():
		UiKit.label(body, Lang.t("Для города, который вы перенесли из старой веб-игры. Подтвердите прежний аккаунт ChatGPT в браузере. Другие города останутся на устройстве."), 18, UiKit.INK)
		recovery_button(body, "LegacyStart", Lang.t("Восстановить из веб-игры"), start_recovery, "primary")
	else:
		var plate := KitMore.CodePlate.new()
		plate.name = "LoginCode"
		plate.code = str(item.proof).sha256_text().left(8).to_upper()
		plate.accessibility_name = Lang.t("Код подтверждения: ") + plate.code
		body.add_child(plate)
		UiKit.label(body, Lang.t("В течение 5 минут введите эти 8 знаков только на сайте DRENOVAR. Нажмите «Разрешить вход», затем вернитесь в игру и проверьте вход."), 17, UiKit.INK)
		recovery_button(body, "LegacyBrowser", Lang.t("Открыть старую игру в браузере"), open_recovery_site, "primary")
		recovery_button(body, "LegacyCheck", Lang.t("Проверить вход"), check_recovery)
	recovery_button(body, "LegacyCancel", Lang.t("Назад"), cancel_recovery, "tertiary")
	var note := UiKit.label(body, status, 17, UiKit.WARN)
	note.name = "LegacyStatus"
	note.visible = not status.is_empty()

func cancel_recovery() -> void:
	if signing:
		return
	signing = true
	vault.data.erase("pending_legacy")
	await vault.save()
	signing = false
	show_email("login")

func start_recovery() -> void:
	if signing or creating or not recovery_available():
		return
	signing = true
	var generation := int(ui.profile_generation)
	vault.data.pending_legacy = {"server":ui.endpoint, "site":ui.OLD_SERVER, "active":vault.active(),
		"key":AccountVault.new_session(), "proof":Crypto.new().generate_random_bytes(32).hex_encode(),
		"until":Time.get_unix_time_from_system() + 300.0}
	var saved := await vault.save()
	signing = false
	if not saved:
		vault.data.erase("pending_legacy")
	if generation == int(ui.profile_generation):
		show_recovery("" if saved else Lang.t("Не удалось сохранить ключ на устройстве. Проверьте свободное место и повторите."))

func open_recovery_site() -> void:
	if signing:
		return
	var item := pending_recovery()
	if item.is_empty():
		show_recovery(Lang.t("Код истёк. Начните восстановление снова."))
		return
	if OS.shell_open(str(ui.OLD_SERVER) + "/api/native/approve?challenge=" + str(item.proof).sha256_text()) != OK:
		show_recovery(Lang.t("Не удалось открыть браузер. Повторите попытку."))

func recovery_current(item: Dictionary, generation: int) -> bool:
	return int(ui.profile_generation) == generation and pending_recovery().get("key") == item.key

func check_recovery() -> void:
	if signing or creating:
		return
	var item := pending_recovery()
	if item.is_empty():
		show_recovery(Lang.t("Код истёк. Начните восстановление снова."))
		return
	signing = true
	var generation := int(ui.profile_generation)
	var check: Button = ui.modal_body.find_child("LegacyCheck", true, false)
	if is_instance_valid(check):
		check.disabled = true
		check.text = Lang.t("Проверяем…")
	var error := await recover_profile(item, generation)
	signing = false
	if generation == int(ui.profile_generation) and is_instance_valid(check):
		show_recovery(error)

func recover_profile(item: Dictionary, generation: int) -> String:
	var retry := Lang.t("Не удалось проверить вход. Проверьте связь и повторите.")
	var expired := Lang.t("Код истёк. Начните восстановление снова.")
	var missing := Lang.t("Для этого аккаунта перенос не подтверждён. Проверьте, что в браузере открыт прежний аккаунт.")
	var key := str(item.key)
	# If the response was lost after the alias was committed, check that key first.
	# Do not consume a second browser confirmation or replace another local profile.
	var me := {}
	if item.get("importing", false):
		me = await ui.send_request("auth/me", null, true, 12.0, "", "", Callable(), PackedStringArray(), key)
		if not recovery_current(item, generation):
			return expired
		if not me.has("playerId") and int(me.get("httpStatus", 0)) != 404:
			return retry
	if not me.has("playerId"):
		var meta: Dictionary = await ui.send_request("auth/info", null, false, 10.0, "", "", Callable(), PackedStringArray(), key)
		if not recovery_current(item, generation):
			return expired
		if not meta.get("owner_login", false):
			return Lang.t("Сервер не подтвердил доступность восстановления. Повторите позже.")
		var exchange: Dictionary = await ui.send_request("native/exchange", {"proof": item.proof}, true, 15.0, "", ui.OLD_SERVER)
		if not recovery_current(item, generation):
			return expired
		if int(exchange.get("httpStatus", 0)) == 410:
			vault.data.erase("pending_legacy")
			await vault.save()
			return expired
		if exchange.get("pending", false):
			return Lang.t("Подтверждение ещё не получено. Завершите вход в браузере.")
		var prior := str(exchange.get("session", ""))
		if not AccountVault.SessionStore.valid(prior) or AccountVault.SessionStore.is_device(prior):
			return retry
		item.importing = true
		if not await vault.save() or not recovery_current(item, generation):
			return retry
		# Only the trusted production Worker verifies this short-lived Site session.
		# It is never written to the vault and never sent with the active town's key.
		var result: Dictionary = await ui.send_request("auth/import-old", {"oldSession": prior}, true, 45.0, "", "", Callable(), PackedStringArray(), key)
		if not recovery_current(item, generation):
			return expired
		if int(result.get("httpStatus", 0)) in [401,403,409] and not result.get("retryable",false):
			vault.data.erase("pending_legacy")
			await vault.save()
			return expired if result.get("oldLogin", false) else missing
		if not result.get("linked", false) or not result.get("sharedServer", false) or result.get("imported", true) or not result.get("playerId") is String or result.playerId.is_empty():
			return retry
		item.player = result.playerId
		if not await vault.save() or not recovery_current(item, generation):
			return retry
		me = await ui.send_request("auth/me", null, true, 12.0, "", "", Callable(), PackedStringArray(), key)
	if not recovery_current(item, generation):
		return expired
	if not me.get("playerId") is String or me.playerId.is_empty() or me.playerId != item.get("player",me.playerId) or me.get("guest", true):
		return retry
	var migrated := false
	for method in me.get("methods", []):
		if method is Dictionary and method.get("kind") == "chatgpt":
			migrated = true
	if not migrated:
		return missing
	var before := vault.data.duplicate(true)
	remember_verified(key, me)
	vault.set_active(key)
	vault.set_stage("done")
	vault.data.erase("pending_legacy")
	if not await vault.save():
		vault.data = before
		return Lang.t("Не удалось сохранить ключ на устройстве. Проверьте свободное место и повторите.")
	if generation != int(ui.profile_generation):
		return ""
	if await open_profile(key) and str(ui.session) == key and str(ui.player_id) == str(me.playerId) and ui.state.get("playerId") == me.playerId:
		show_recovered(me, key)
	return ""

# Only a server-confirmed, nonempty player ID can replace older device
# keys. Otherwise a second recovery could leave a second entry after sign-out.
func remember_verified(key: String, profile: Dictionary) -> void:
	var id := str(profile.playerId) if profile.get("playerId") is String else ""
	if not id.is_empty():
		for entry: Dictionary in vault.profiles().duplicate():
			if entry.get("session", "") != key and entry.get("playerId") == id:
				vault.forget_profile(str(entry.session))
	vault.remember(key, profile)

func show_recovered(me: Dictionary, key: String) -> void:
	ui.open_modal(Lang.t("Город восстановлен"), "account")
	var buildings: Array = ui.state.get("v6", {}).get("buildings", [])
	var level_five := 0
	for building in buildings:
		if int(building.get("level",0)) == 5:
			level_five += 1
	UiKit.label(ui.modal_body, describe(me), 21, UiKit.BRONZE)
	UiKit.label(ui.modal_body, Lang.t("Ратуша") + " " + str(int(me.get("hall",1))) + "   ·   " + Lang.t("Зданий уровня V") + " " + str(level_five), 18, UiKit.INK)
	if email_of(me).is_empty():
		UiKit.label(ui.modal_body, Lang.t("Убедитесь, что это ваш город. Для входа на новом устройстве привяжите почту и подтвердите её кодом из письма."), 17, UiKit.INK)
		recovery_button(ui.modal_body, "RecoveryEmail", Lang.t("Привязать Gmail или другую почту"), func():
			if key == str(ui.session) and key == vault.active() and me.playerId == str(ui.player_id) and me.playerId == ui.state.get("playerId"):
				show_email("link"), "primary")
	else:
		UiKit.label(ui.modal_body, Lang.t("Почта уже привязана") + " · " + email_of(me), 17, UiKit.INK)
	recovery_button(ui.modal_body, "RecoveryClose", Lang.t("Закрыть"), ui.close_modal, "tertiary")

## main.gd after the ChatGPT restore linked the fresh key to the 1032 base.
func chatgpt_restored(session: String) -> void:
	vault.set_active(session)
	vault.set_stage("done")
	await vault.save()
	await open_profile(session)

# ------------------------------------------------------------------ e-mail and the code

## purpose "link": save the open settlement with this address; "login": open the settlement of an address.
func show_email(purpose: String, email := "", status := "") -> void:
	if waiting_for_town():
		show_reconnect()
		return
	if signing:
		return
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Сохранение поселения") if purpose == "link" else Lang.t("Вход по почте"), "account")
	if first_launch:
		lock_window()
	email_state = {"purpose": purpose, "session": AccountVault.new_session() if purpose == "login" else str(ui.session), "email": email}
	UiKit.label(ui.modal_body, Lang.t("Укажите адрес почты — мы пришлём код из 6 цифр. Подойдёт почта любого сервиса.") if purpose == "link"
		else Lang.t("Введите адрес почты, с которым сохранено ваше поселение: мы пришлём код из 6 цифр."), 18, UiKit.INK)
	var field := LineEdit.new()
	field.name = "EmailField"
	field.placeholder_text = "name@example.com"
	field.text = email
	field.custom_minimum_size = Vector2(0, 54)
	field.add_theme_font_size_override("font_size", 20)
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	field.text_submitted.connect(func(text: String): send_code(text))
	ui.modal_body.add_child(field)
	var send: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Получить код"), func(): send_code(field.text)), "primary", 20, 54)
	send.name = "SendCode"
	if purpose == "login":
		var ways := HBoxContainer.new()
		ways.add_theme_constant_override("separation", 10)
		ui.modal_body.add_child(ways)
		recovery_button(ways, "EnterPair", Lang.t("Ввести код подключения"), show_pair)
		if recovery_available():
			recovery_button(ways, "LegacyRecovery", Lang.t("Нет доступа к старой игре?"), show_recovery, "tertiary")
	var back: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Назад"), func(): email_back(purpose)), "tertiary", 18, 48)
	back.name = "EmailBack"
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "EmailStatus"
	note.visible = not status.is_empty()
	if ui.pc_profile != null:
		focus_if_visible.call_deferred(field)

## A device code is a one-time way to bring a settlement from a previous installation.
## Never alias the key of an existing profile, even when the player has a guest open.
func show_pair(status := "") -> void:
	if signing or creating:
		return
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Код подключения"), "account")
	lock_window()
	UiKit.label(ui.modal_body, Lang.t("В старой игре откройте «Меню → Аккаунт → Получить код подключения». Введите здесь 16 знаков в течение 10 минут. Другие профили останутся на устройстве."), 17, UiKit.INK)
	var field := LineEdit.new()
	field.name = "PairInput"
	field.placeholder_text = "XXXX XXXX XXXX XXXX"
	field.max_length = 24
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.custom_minimum_size = Vector2(0, 54)
	field.add_theme_font_size_override("font_size", 22)
	field.text_submitted.connect(accept_pair)
	ui.modal_body.add_child(field)
	var go: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Открыть мой город"), func(): accept_pair(field.text)), "primary", 20, 54)
	go.name = "PairAccept"
	var back: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Назад"), func(): show_email("login")), "tertiary", 18, 48)
	back.name = "PairBack"
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "EmailStatus"
	note.visible = not status.is_empty()
	if ui.pc_profile != null:
		focus_if_visible.call_deferred(field)

func accept_pair(text: String) -> void:
	if signing or creating:
		return
	var code := text.strip_edges().replace(" ", "").replace("-", "").to_upper()
	if code.length() != 16 or code.begins_with("+") or not code.is_valid_hex_number(false):
		email_status(Lang.t("Введите 16 знаков кода подключения. Допустимы цифры и буквы A–F."))
		return
	var go: Button = ui.modal_body.find_child("PairAccept", true, false)
	if go == null:
		return
	signing = true
	go.disabled = true
	go.text = Lang.t("Проверяем…")
	ui.modal_body.find_child("PairBack", true, false).disabled = true
	var field: LineEdit = ui.modal_body.find_child("PairInput", true, false)
	field.release_focus()
	field.editable = false
	var generation := int(ui.profile_generation)
	var failure := await pair_profile(code, generation)
	signing = false
	if not failure.is_empty() and generation == int(ui.profile_generation) and is_instance_valid(go):
		show_pair(failure)

func pair_profile(code: String, generation: int) -> String:
	# The server accepts a retry for the same key if the first answer was lost.
	# Seal the key before sending. Store only the digest of the short-lived code.
	var digest := code.sha256_text()
	var key := str(vault.data.get("pending_pair", ""))
	if digest != vault.data.get("pair_digest", "") or not AccountVault.SessionStore.is_device(key) or not vault.profile(key).is_empty() or key == str(ui.session):
		key = AccountVault.new_session()
	vault.data.pending_pair = key
	vault.data.pair_digest = digest
	if not await vault.save():
		return Lang.t("Не удалось сохранить ключ на устройстве. Проверьте свободное место и повторите.")
	if generation != int(ui.profile_generation):
		return ""
	var answer: Dictionary = await ui.send_request("pair/accept", {"code": code}, true, 20.0, "", "", Callable(), PackedStringArray(), key)
	if generation != int(ui.profile_generation) or answer.get("cancelled", false):
		return ""
	if not answer.get("paired", false) or not answer.get("playerId") is String or str(answer.playerId).is_empty():
		if int(answer.get("httpStatus", 0)) == 409 and not answer.get("retryable", false):
			return Lang.t("Код неверен, истёк или уже использован. Получите новый код в старой игре.")
		return Lang.t("Не удалось подключиться. Проверьте связь и повторите ввод того же кода.")
	var before := vault.data.duplicate(true)
	# A revoked link may have the right player ID but no longer open the city.
	# Use the confirmed key. Keep an independent login inside the sealed record until sign-out.
	var previous: Dictionary = {}
	for entry: Dictionary in vault.profiles():
		if str(entry.get("playerId", "")) == str(answer.playerId):
			previous = entry
			vault.forget_profile(str(entry.session))
			break
	var paired := vault.remember(key, {"playerId": answer.playerId, "guest": false})
	paired.paired = true
	if not previous.is_empty():
		if not previous.get("paired", false):
			paired.previous_session = str(previous.session)
		elif previous.has("previous_session"):
			paired.previous_session = str(previous.previous_session)
	vault.data.erase("pending_pair")
	vault.data.erase("pair_digest")
	vault.set_active(key)
	vault.set_stage("done")
	if not await vault.save():
		vault.data = before
		return Lang.t("Не удалось сохранить ключ на устройстве. Проверьте свободное место и повторите.")
	if generation == int(ui.profile_generation):
		await open_profile(key)
	return ""

func email_back(purpose: String) -> void:
	if signing:
		return
	if purpose == "login":
		back_to_start("")
	elif vault.stage() == "choice":
		show_choice()
	else:
		ui.close_modal()
		finish_after()

func email_status(text: String) -> void:
	var note: Label = ui.modal_body.find_child("EmailStatus", true, false)
	if note != null:
		note.text = text
		note.visible = not text.is_empty()
	else:
		ui.message.text = text

func send_code(email: String) -> void:
	if signing:
		return
	email = email.strip_edges().to_lower()
	if not email.contains("@") or not email.contains(".") or email.length() < 6 or email.contains(" "):
		email_status(Lang.t("Введите корректный адрес почты."))
		return
	signing = true
	var generation := int(ui.profile_generation)
	var window := int(ui.modal_generation)
	var button: Button = ui.modal_body.find_child("SendCode", true, false)
	if button == null:
		button = ui.modal_body.find_child("ResendCode", true, false)
	if button != null:
		button.disabled = true
		button.text = Lang.t("Отправляем…")
	var answer: Dictionary = await ui.send_request("auth/email/send", {"email": email, "purpose": email_state.purpose, "lang": Lang.language}, true, 25.0,
		"", "", Callable(), PackedStringArray(), str(email_state.session))
	signing = false
	if generation != int(ui.profile_generation) or window != int(ui.modal_generation) or answer.get("cancelled", false):
		return
	if answer.get("sent", false):
		email_state.email = email
		email_state.hint = str(answer.get("hint", email))
		email_state.resend_at = Time.get_ticks_msec() + int(float(answer.get("resendIn", 60)) * 1000.0)
		email_state.expires_at = Time.get_ticks_msec() + int(float(answer.get("expiresIn", 600)) * 1000.0)
		show_code_entry(Lang.t("Новый код отправлен. Прежний код больше не действует.") if answer.has("resent") or email_state.get("sent_once", false) else "")
		email_state.sent_once = true
		return
	if str(answer.get("code", "")) == "RESEND_TOO_SOON" and email_state.get("sent_once", false):
		email_state.resend_at = Time.get_ticks_msec() + int(float(answer.get("retryAfter", 60)) * 1000.0)
		show_code_entry(email_error(answer))
		return
	if is_instance_valid(button):
		button.disabled = false
		button.text = Lang.t("Получить код")
	email_status(email_error(answer))

func email_error(answer: Dictionary) -> String:
	match str(answer.get("code", "")):
		"EMAIL_INVALID":
			return Lang.t("Введите корректный адрес почты.")
		"EMAIL_NOT_CONFIGURED":
			return Lang.t("Отправка писем на сервере сейчас недоступна. Попробуйте позже.")
		"RESEND_TOO_SOON":
			return Lang.t("Код уже отправлен. Новый можно запросить через %d с.") % int(answer.get("retryAfter", 60))
		"RATE_LIMITED":
			return Lang.t("Слишком много кодов за час. Попробуйте позже.")
		"EMAIL_SEND_FAILED":
			return Lang.t("Письмо не отправилось. Проверьте адрес и попробуйте ещё раз.")
		"NO_ACCOUNT":
			return Lang.t("На этом устройстве нет открытого поселения для сохранения.")
	if answer.get("transportFailure", false):
		return Lang.t("Нет связи с сервером. Проверьте интернет и повторите.")
	return ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил"))))

## The code window: where it was sent (and «Change address»), the six digits, the resend countdown.
func show_code_entry(status := "") -> void:
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Код из письма"), "account")
	if first_launch:
		lock_window()
	var purpose := str(email_state.purpose)
	UiKit.label(ui.modal_body, Lang.t("Код отправлен на адрес:"), 18, UiKit.INK)
	var to_row := HBoxContainer.new()
	to_row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(to_row)
	var to: Label = UiKit.label(to_row, str(email_state.email), 21, UiKit.BRONZE, UiKit.LABEL_FONT, false)
	to.name = "CodeRecipient"
	to.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	to.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var change: Button = menu.styled(ui.button(to_row, Lang.t("Изменить адрес"), func(): show_email(purpose, str(email_state.email))), "tertiary", 16, 42)
	change.name = "ChangeEmail"
	UiKit.label(ui.modal_body, Lang.t("Введите 6 цифр из письма. Код действует 10 минут и подходит один раз. Письма нет — проверьте папку «Спам»."), 16, UiKit.INK_MUTED)
	var field := LineEdit.new()
	field.name = "CodeField"
	field.placeholder_text = "000000"
	field.max_length = 7
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.custom_minimum_size = Vector2(0, 62)
	field.add_theme_font_size_override("font_size", 30)
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	ui.modal_body.add_child(field)
	var go: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Подтвердить") if purpose == "link" else Lang.t("Войти"), func(): verify_code(field.text)), "primary", 20, 54)
	go.name = "VerifyCode"
	field.text_submitted.connect(func(text: String): verify_code(text))
	field.text_changed.connect(func(text: String):
		var digits := ""
		for c in text:
			if c in "0123456789":
				digits += c
		if digits.length() == 6 and not signing:
			verify_code(digits))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	var again: Button = menu.styled(ui.button(row, Lang.t("Отправить код ещё раз"), func(): send_code(str(email_state.email))), "tertiary", 17, 48)
	again.name = "ResendCode"
	again.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var back: Button = menu.styled(ui.button(row, Lang.t("Отмена"), func(): email_back(purpose)), "tertiary", 17, 48)
	back.name = "CodeCancel"
	back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "EmailStatus"
	note.visible = not status.is_empty()
	# The resend waits for its minute: the button counts down.
	var tick := Timer.new()
	tick.wait_time = 0.5
	tick.autostart = true
	again.add_child(tick)
	var update := func() -> void:
		if not is_instance_valid(again):
			return
		var left := int(ceil((int(email_state.get("resend_at", 0)) - Time.get_ticks_msec()) / 1000.0))
		again.disabled = left > 0 or signing
		again.text = (Lang.t("Отправить ещё раз через %d с") % left) if left > 0 else Lang.t("Отправить код ещё раз")
	tick.timeout.connect(update)
	update.call()
	if ui.pc_profile != null:
		focus_if_visible.call_deferred(field)

func verify_code(code: String) -> void:
	if signing:
		return
	var digits := ""
	for c in code:
		if c in "0123456789":
			digits += c
	if digits.length() != 6:
		email_status(Lang.t("Введите 6 цифр из письма."))
		return
	signing = true
	var generation := int(ui.profile_generation)
	var window := int(ui.modal_generation)
	var button: Button = ui.modal_body.find_child("VerifyCode", true, false)
	if button != null:
		button.disabled = true
		button.text = Lang.t("Проверяем…")
	var answer: Dictionary = {}
	for attempt in 3:
		if generation != int(ui.profile_generation) or window != int(ui.modal_generation):
			break
		answer = await ui.send_request("auth/email/verify", {"email": email_state.email, "code": digits, "purpose": email_state.purpose}, true, 20.0,
			"", "", Callable(), PackedStringArray(), str(email_state.session))
		if not ui.transient_failure(answer):
			break
		await get_tree().create_timer(1.5).timeout
	signing = false
	if generation != int(ui.profile_generation) or window != int(ui.modal_generation) or answer.get("cancelled", false):
		return
	match str(answer.get("code", "")):
		"CODE_INVALID":
			show_code_entry(Lang.t("Неверный код. Осталось попыток: %d.") % int(answer.get("attemptsLeft", 0)) if answer.get("attemptsLeft") != null else Lang.t("Введите 6 цифр из письма."))
			return
		"CODE_EXPIRED":
			show_code_entry(Lang.t("Этот код больше не действует: истёк срок или уже отправлен новый. Запросите код ещё раз."))
			return
		"TOO_MANY_ATTEMPTS":
			show_code_entry(Lang.t("Слишком много неверных попыток. Запросите новый код."))
			return
	if answer.get("transportFailure", false):
		show_code_entry(Lang.t("Нет связи с сервером. Код ещё действует — нажмите «%s» снова.") % (Lang.t("Подтвердить") if email_state.purpose == "link" else Lang.t("Войти")))
		return
	await signed_in(answer, str(email_state.session), str(email_state.purpose))

# ------------------------------------------------------------------ the outcome of a code

func signed_in(answer: Dictionary, session: String, purpose: String) -> void:
	match str(answer.get("code", "")):
		"PROFILE_NOT_FOUND":
			show_email("login", str(email_state.email), Lang.t("С адресом %s не связано ни одно поселение. Проверьте адрес или вернитесь и начните новое поселение.") % str(email_state.email))
			return
		"LOGIN_IN_USE":
			show_conflict(answer)
			return
	if purpose == "link":
		if session != str(ui.session) or vault.profile(session).is_empty():
			return
		if answer.get("linked", false):
			if answer.get("profile") is Dictionary:
				vault.remember(session, answer.profile)
			vault.set_stage("done")
			await vault.save()
			ui.diagnostics.log_event("settlement_saved", {}, Time.get_unix_time_from_system(), false)
			show_saved(answer.get("profile", {}) if answer.get("profile") is Dictionary else {})
		else:
			show_code_entry(email_error(answer))
		return
	if answer.get("signedIn", false) and answer.get("profile") is Dictionary:
		var before := vault.data.duplicate(true)
		remember_verified(session, answer.profile)
		vault.set_active(session)
		vault.set_stage("done")
		vault.data.pending_guest = ""
		if not await vault.save():
			vault.data = before
			back_to_start(Lang.t("Не удалось сохранить ключ на устройстве. Проверьте свободное место и повторите."))
			return
		ui.diagnostics.log_event("signed_in", {"via": "email"}, Time.get_unix_time_from_system(), false)
		if await open_profile(session):
			ui.message.text = Lang.t("Вы вошли: %s") % describe(answer.profile)
		return
	back_to_start(email_error(answer))

## The settlement is saved with the address; then the nickname, if the player has none yet.
func show_saved(profile: Dictionary) -> void:
	var menu = ui.v6_panels.menu_view
	ui.modal_required = false
	ui.open_modal(Lang.t("Поселение сохранено"), "account")
	var settlement := str(profile.get("settlement", ""))
	var line := Lang.t("Поселение «%s» сохранено за адресом:") % settlement if not settlement.is_empty() else Lang.t("Поселение сохранено за адресом:")
	var saved: Label = UiKit.label(ui.modal_body, line, 19, UiKit.GOOD)
	saved.name = "SavedLine"
	var address: Label = UiKit.label(ui.modal_body, str(email_state.get("email", "")), 21, UiKit.BRONZE, UiKit.LABEL_FONT, false)
	address.name = "SavedAddress"
	address.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	UiKit.label(ui.modal_body, Lang.t("На другом устройстве или после переустановки нажмите «Войти в существующий аккаунт» и введите код из письма."), 17, UiKit.INK_MUTED)
	var nick := str(profile.get("nickname", "")) if profile.get("nickname") != null else ""
	if nick.is_empty():
		UiKit.section_header(ui.modal_body, Lang.t("Имя в мире"))
		UiKit.label(ui.modal_body, Lang.t("Как вас будут видеть другие игроки? Имя можно поменять позже: Меню → Аккаунт → Имена и поселения."), 17, UiKit.INK)
		var field := LineEdit.new()
		field.name = "NicknameField"
		field.placeholder_text = Lang.t("Имя игрока")
		field.max_length = 30
		field.custom_minimum_size = Vector2(0, 52)
		field.add_theme_font_size_override("font_size", 20)
		ui.modal_body.add_child(field)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		ui.modal_body.add_child(row)
		var keep: Button = menu.styled(ui.button(row, Lang.t("Сохранить имя"), func(): save_nickname(field.text)), "primary", 19, 52)
		keep.name = "NicknameSave"
		keep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var later: Button = menu.styled(ui.button(row, Lang.t("Позже"), saved_done), "tertiary", 18, 52)
		later.name = "NicknameLater"
		later.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		field.text_submitted.connect(func(text: String): save_nickname(text))
		var note: Label = UiKit.label(ui.modal_body, "", 17, UiKit.WARN)
		note.name = "NicknameStatus"
		note.hide()
		if ui.pc_profile != null:
			focus_if_visible.call_deferred(field)
	else:
		ui.modal_footer.show()
		var ok: Button = menu.styled(ui.button(ui.modal_footer, Lang.t("Готово"), saved_done), "primary", 19, 52)
		ok.name = "SavedDone"
		ok.custom_minimum_size.x = 220
		focus_if_visible.call_deferred(ok)

func saved_done() -> void:
	ui.close_modal()
	finish_after()

func save_nickname(text: String) -> void:
	var nick := text.strip_edges()
	var note: Label = ui.modal_body.find_child("NicknameStatus", true, false)
	if nick.is_empty() or nick.length() > 30:
		if note != null:
			note.text = Lang.t("Имя — от 1 до 30 символов.")
			note.show()
		return
	var button: Button = ui.modal_body.find_child("NicknameSave", true, false)
	if button != null:
		button.disabled = true
		button.text = Lang.t("Сохраняем…")
	var accepted: bool = await ui.command({"kind": "editNames", "nickname": nick}, func(): pass)
	if accepted:
		await refresh_profile_info()
		ui.message.text = Lang.t("Имя сохранено: %s") % nick
		saved_done()
		return
	# The server's reason (a name already taken): the same window, the field keeps the text.
	if not ui.modal_body.find_child("NicknameField", true, false):
		show_saved(vault.profile(str(ui.session)))
	note = ui.modal_body.find_child("NicknameStatus", true, false)
	button = ui.modal_body.find_child("NicknameSave", true, false)
	var field: LineEdit = ui.modal_body.find_child("NicknameField", true, false)
	if field != null:
		field.text = nick
	if button != null:
		button.disabled = false
		button.text = Lang.t("Сохранить имя")
	if note != null:
		note.text = ui.calm_error(str(ui.last_command_error))
		note.show()

## The address belongs to another settlement: nothing is overwritten or merged. Open that settlement,
## go back to the guest game, or give another address.
func show_conflict(answer: Dictionary) -> void:
	var other: Dictionary = answer.get("other", {}) if answer.get("other") is Dictionary else {}
	ui.modal_required = false
	ui.open_modal(Lang.t("Адрес уже используется"), "account")
	UiKit.label(ui.modal_body, Lang.t("Адрес %s уже привязан к другому поселению: %s.") % [str(email_state.get("email", "")), describe(other)], 19, UiKit.INK)
	UiKit.label(ui.modal_body, Lang.t("Поселения не объединяются и ничего не перезаписывается. Откройте то поселение или вернитесь к гостевой игре и укажите другую почту."), 17, UiKit.INK_MUTED)
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	var menu = ui.v6_panels.menu_view
	var go: Button = menu.styled(ui.button(row, Lang.t("Открыть то поселение"), func(): switch_with_ticket(str(answer.get("switchTicket", "")))), "primary", 19, 54)
	go.name = "ConflictOpen"
	var other_email: Button = menu.styled(ui.button(row, Lang.t("Указать другую почту"), func(): show_email("link")), "secondary", 19, 54)
	other_email.name = "ConflictOtherEmail"
	var stay: Button = menu.styled(ui.button(row, Lang.t("Вернуться к гостевой игре"), func():
		vault.set_stage("done")
		vault.save()
		ui.close_modal()
		finish_after()), "tertiary", 18, 50)
	stay.name = "ConflictStay"
	focus_if_visible.call_deferred(go)

func switch_with_ticket(ticket: String) -> void:
	if signing or ticket.is_empty():
		return
	signing = true
	var generation := int(ui.profile_generation)
	var window := int(ui.modal_generation)
	var fresh := AccountVault.new_session()
	var answer: Dictionary = await ui.send_request("auth/switch", {"ticket": ticket}, true, 15.0, "", "", Callable(), PackedStringArray(), fresh)
	signing = false
	if generation != int(ui.profile_generation) or window != int(ui.modal_generation) or answer.get("cancelled", false):
		return
	if answer.get("signedIn", false) and answer.get("profile") is Dictionary:
		await signed_in(answer, fresh, "login")
		return
	link_result(ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил")))))

func link_result(text: String, success := false) -> void:
	ui.open_modal(Lang.t("Аккаунт"), "dialog")
	UiKit.label(ui.modal_body, text, 19, UiKit.GOOD if success else UiKit.INK)
	ui.modal_footer.show()
	var ok: Button = ui.v6_panels.menu_view.styled(ui.button(ui.modal_footer, Lang.t("Готово"), func():
		ui.close_modal()
		finish_after()), "primary", 19, 52)
	ok.custom_minimum_size.x = 220
	focus_if_visible.call_deferred(ok)

static func describe(profile: Dictionary) -> String:
	var parts := PackedStringArray()
	var nick := str(profile.get("nickname", "")) if profile.get("nickname") != null else ""
	parts.append(nick if not nick.is_empty() else Lang.t("без имени"))
	if not str(profile.get("settlement", "")).is_empty():
		parts.append("«%s»" % str(profile.settlement))
	var world: Variant = profile.get("world")
	var world_name := str(world.get("name", "")) if world is Dictionary else str(world if world != null else "")
	if not world_name.is_empty():
		parts.append(Lang.t("мир %s") % world_name)
	return " · ".join(parts)

# ------------------------------------------------------------------ Menu → Account → Switch account

## With a new device key and no state yet, the scene underneath can still be the old town.
## Allow retrying or selecting a saved device key. Do not offer actions on the old town.
func waiting_for_town() -> bool:
	return not first_launch and not vault.active().is_empty() and str(ui.player_id).is_empty()

func show_switch() -> void:
	var reconnect := waiting_for_town()
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Сменить аккаунт"), "full", Lang.t("ПРОФИЛИ НА ЭТОМ УСТРОЙСТВЕ"))
	if first_launch or vault.active().is_empty() or str(ui.player_id).is_empty():
		lock_window()
	menu.oak_column(menu.settlement_card() if not str(ui.player_id).is_empty() and str(ui.player_id) != LOCAL_PLAYER else menu.game_card())
	UiKit.section_header(ui.modal_body, Lang.t("Профили на этом устройстве"))
	var ordered: Array = vault.profiles().duplicate()
	ordered.sort_custom(func(a, b): return float(a.get("used", 0)) > float(b.get("used", 0)))
	for entry: Dictionary in ordered:
		var card := KitMore.Card.new()
		card.title = str(entry.get("nickname", "")) if not str(entry.get("nickname", "")).is_empty() else Lang.t("Игрок без имени")
		var parts := PackedStringArray()
		if not str(entry.get("settlement", "")).is_empty():
			parts.append("«%s»" % str(entry.settlement))
		if not str(entry.get("world", "")).is_empty():
			parts.append(Lang.t("мир %s") % str(entry.world))
		parts.append(ways_text(entry))
		card.subtitle = " · ".join(parts)
		card.icon = UiKit.tex("kit_emb_helm" if not is_guest(str(entry.get("session", ""))) else "kit_emb_town")
		card.icon_mode = "disc"
		card.custom_minimum_size.y = 88
		ui.modal_body.add_child(card)
		if entry.get("session", "") == str(ui.session) and not first_launch:
			card.ribbon = Lang.t("Текущий")
			card.plate = "gold"
		else:
			var open: Button = card.add_action(Lang.t("Открыть"), "secondary", Vector2(170, 48))
			open.name = "OpenProfile"
			var select := switch_saved.bind(str(entry.session))
			open.pressed.connect(select if reconnect else leave_then.bind(select))
	if not reconnect:
		var another: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Войти в другой аккаунт"), leave_then.bind(show_email.bind("login"))), "primary", 20, 54)
		another.name = "SignInAnother"
		var transfer: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Ввести код подключения"), leave_then.bind(show_pair)), "secondary", 18, 48)
		transfer.name = "EnterPair"
	var back: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Назад"), func():
		if first_launch or vault.active().is_empty():
			show_choice()
		elif waiting_for_town():
			show_reconnect()
		else:
			ui.show_account()), "tertiary", 18, 48)
	back.name = "SwitchBack"

func ways_text(entry: Dictionary) -> String:
	var kinds := PackedStringArray()
	for m in entry.get("methods", []):
		if m is Dictionary:
			var kind := str(m.get("kind", ""))
			if kind == "email":
				kinds.append(str(m.get("hint", Lang.t("почта"))) if not str(m.get("hint", "")).is_empty() else Lang.t("почта"))
	if not kinds.is_empty():
		return ", ".join(kinds)
	return Lang.t("гость, не сохранено") if is_guest(str(entry.get("session", ""))) else Lang.t("Почта не привязана")

## Before leaving an unsaved guest: offer to save it (skippable); it stays in the list either way.
func leave_then(next: Callable) -> void:
	if signing:
		return
	if not first_launch and is_guest(str(ui.session)):
		after_choice = next
		ui.open_modal(Lang.t("Поселение не сохранено"), "account")
		UiKit.label(ui.modal_body, Lang.t("Гостевое поселение открывается только на этом устройстве. Сохранить его по почте, прежде чем перейти?"), 19, UiKit.INK)
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		ui.modal_body.add_child(row)
		var menu = ui.v6_panels.menu_view
		var save: Button = menu.styled(ui.button(row, Lang.t("Сохранить поселение"), func(): show_email("link")), "primary", 20, 54)
		save.name = "OfferSave"
		var skip: Button = menu.styled(ui.button(row, Lang.t("Перейти без сохранения"), func():
			ui.close_modal()
			finish_after()), "tertiary", 19, 50)
		skip.name = "OfferSkip"
		focus_if_visible.call_deferred(save)
		return
	next.call()

func switch_saved(session: String) -> void:
	if signing:
		return
	if session == str(ui.session) and not first_launch and not waiting_for_town():
		ui.close_modal()
		return
	signing = true
	var before := vault.data.duplicate(true)
	vault.set_active(session)
	vault.set_stage("done")
	var saved := await vault.save()
	signing = false
	if not saved:
		vault.data = before
		ui.message.text = Lang.t("Не удалось сохранить ключ на устройстве. Проверьте свободное место и повторите.")
		return
	await open_profile(session)

# ------------------------------------------------------------------ Menu → Account

## The address the settlement is saved with (or «Save settlement»), «Switch account» and «Sign out».
func account_section(parent: Container) -> void:
	var menu = ui.v6_panels.menu_view
	var entry := vault.profile(str(ui.session))
	UiKit.section_header(parent, Lang.t("Вход и сохранение"))
	var email := email_of(entry)
	var line := ""
	if not email.is_empty():
		line = Lang.t("Поселение сохранено за адресом %s. На другом устройстве войдите по коду из письма.") % email
	elif is_guest(str(ui.session)):
		line = Lang.t("Поселение ещё не сохранено: оно открывается только на этом устройстве. Сохраните его по почте — пароль не нужен.")
	else:
		line = Lang.t("Почта не привязана. Привяжите её, чтобы входить в это поселение по коду из письма.")
	var text: Label = UiKit.label(parent, line, 17, UiKit.INK_MUTED)
	text.name = "AccountSaveLine"
	if email.is_empty():
		var save: Button = menu.styled(ui.button(parent, Lang.t("Сохранить поселение") if is_guest(str(ui.session)) else Lang.t("Привязать Gmail или другую почту"), func(): show_email("link")), "primary", 19, 52)
		save.name = "AccountSave"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var switch: Button = menu.styled(ui.button(row, Lang.t("Сменить аккаунт"), show_switch), "secondary", 19, 52)
	switch.name = "SwitchAccount"
	switch.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var out: Button = menu.styled(ui.button(row, Lang.t("Выйти из аккаунта"), ask_sign_out), "tertiary", 18, 52)
	out.name = "SignOut"
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh_profile_info()

func ask_sign_out() -> void:
	var menu = ui.v6_panels.menu_view
	var entry := vault.profile(str(ui.session))
	var email := email_of(entry)
	ui.open_modal(Lang.t("Выйти из аккаунта?"), "account")
	if is_guest(str(ui.session)):
		UiKit.label(ui.modal_body, Lang.t("Это гостевое поселение не сохранено. После выхода вернуться в него будет нельзя."), 19, UiKit.WARN)
	elif not email.is_empty():
		UiKit.label(ui.modal_body, Lang.t("На этом устройстве вход будет закрыт. Вернуться можно в любой момент по коду, который придёт на %s.") % email, 19, UiKit.INK)
	else:
		UiKit.label(ui.modal_body, Lang.t("Почта не привязана. Перед выходом сохраните поселение по почте, чтобы не потерять доступ."), 19, UiKit.WARN)
	ui.modal_footer.show()
	var cancel: Button = menu.styled(ui.button(ui.modal_footer, Lang.t("Отмена"), ui.show_account), "tertiary", 18, 52)
	cancel.name = "SignOutCancel"
	cancel.custom_minimum_size.x = 170
	if email.is_empty():
		var save: Button = menu.styled(ui.button(ui.modal_footer, Lang.t("Сначала сохранить"), func(): show_email("link")), "primary", 18, 52)
		save.name = "SignOutSave"
		save.custom_minimum_size.x = 210
		if not is_guest(str(ui.session)):
			return
	var go: Button = menu.styled(ui.button(ui.modal_footer, Lang.t("Выйти"), sign_out), "danger", 19, 52)
	go.name = "SignOutConfirm"
	go.custom_minimum_size.x = 170

## The key of this profile leaves this computer; the settlement stays on the server. The start window
## follows (sign in with a code or a new settlement); the other saved profiles stay.
func sign_out() -> void:
	if signing:
		return
	signing = true
	var before := vault.data.duplicate(true)
	var key := str(ui.session)
	vault.forget_profile(key)
	vault.data.active = ""
	vault.set_stage("done")
	var saved := await vault.save()
	signing = false
	if not saved:
		vault.data = before
		ui.show_account()
		ui.message.text = Lang.t("Выход не сохранён. Проверьте свободное место и повторите.")
		return
	ui.diagnostics.log_event("signed_out", {}, Time.get_unix_time_from_system(), false)
	ui.switch_session("")
	ui.restoring_session = false
	first_launch = true
	ui.show_cached_state(first_launch_state())
	show_choice()

## A rapid second click can replace the entire form before idle time.
## Never focus a control in a detached, hidden or retired window.
func focus_if_visible(control: Control) -> void:
	if is_instance_valid(control) and control.is_inside_tree() and not control.is_queued_for_deletion() and control.is_visible_in_tree():
		control.grab_focus()
