extends Node
## Accounts on a computer (accounts-v1, the PC builds from 1033): the first launch, the choice after the
## intro, the guest, sign-in with Google or a code by email, linking them, and switching profiles.
##
## First launch (no profile on this computer):
##   launch → the intro of DRENOVAR at once (the local first-launch settlement, nothing on the server;
##   «Skip intro» from the first frame) → the choice window:
##     «Continue on this account» — the server creates the game ID, a guest profile and one settlement
##       (POST /api/auth/guest), then offers «Link Google», «Link email» or «Play without linking»;
##     «Sign in to an existing account» — Google or a code by email (or the old ChatGPT sign-in for a
##       settlement of 1032 whose key is lost); success opens that game ID, anything else returns here.
##   Until a choice is made nothing reaches the server that could create an ID, a profile or a
##   settlement. Closing the game on the choice window brings it back at the next launch.
## Guest creation: the device key is generated and sealed in the vault (src/pc/account_vault.gd)
##   before the request leaves; the button turns into «Creating…» at once and ignores more clicks; a
##   lost answer is repeated with the same key, also after a restart: the same game ID comes back.
## Later launches open the last active profile; a connection error offers «Try again» and never
##   creates anything. «Menu → Account → Switch account» lists the profiles of this computer.
## Every answer of the server is tied to the profile it was asked for (main.gd send_request): an answer
## for the previous profile is dropped after a switch.

const Lang = preload("res://src/i18n/loc.gd")
const UiKit = preload("res://src/ui_kit.gd")
const KitMore = preload("res://src/kit_more.gd")
const AccountVault = preload("res://src/pc/account_vault.gd")
const BrowserReturn = preload("res://src/pc/browser_return.gd")
const FIRST_STATE := "res://assets/first-launch-state.json"
const LOCAL_PLAYER := "first-launch"
const GOOGLE_POLL_SECONDS := 3.0
const GOOGLE_WAIT_SECONDS := 600.0

var ui: Node                    # main.gd
var vault := AccountVault.new()
var browser: BrowserReturn
var info := {}                  # /api/auth/info accounts block
var first_launch := false       # the local first-launch settlement is on screen
var creating := false
var signing := false
var google_nonce := ""
var google_purpose := ""
var google_session := ""
var google_generation := 0
var email_state := {}           # {email, purpose, session, hint, resend_at}
var after_choice := Callable()
var intro_overlay: CanvasLayer

func _init(host: Node) -> void:
	ui = host
	name = "AccountFlow"
	process_mode = Node.PROCESS_MODE_ALWAYS

func _exit_tree() -> void:
	vault.finish()
	browser.close()

func _ready() -> void:
	browser = BrowserReturn.new()
	add_child(browser)
	browser.returned.connect(on_browser_returned)

# ------------------------------------------------------------------ launch

## Reads the vault on a worker thread (DPAPI on Windows) while the launch screen works.
func load_vault() -> void:
	var thread := Thread.new()
	thread.start(vault.load_now)
	while thread.is_alive():
		await get_tree().process_frame
	thread.wait_to_finish()
	if vault.migrated_from_1032:
		ui.diagnostics.log_event("accounts_migrated", {"from": "1032"}, Time.get_unix_time_from_system(), false)
	if vault.migrated_from_1032 or vault.changed:
		await vault.save()

## The local settlement of the first launch (a fresh settlement of the shared server, without any
## identity): the intro plays on it and the choice window stands over it.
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
		return
	first_launch = true
	if not str(vault.data.get("pending_guest", "")).is_empty():
		# «Continue» was pressed and the game closed before the answer: the same creation again.
		show_choice()
		continue_here()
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

# ------------------------------------------------------------------ the intro (local)

func play_first_intro() -> void:
	show_intro_overlay()
	# The forest of the intro loads first (seconds on a graphics card; minutes on a computer without
	# one): «Skip intro» stays on screen the whole time.
	var deadline := Time.get_ticks_msec() + 600000
	while is_instance_valid(intro_overlay) and Time.get_ticks_msec() < deadline:
		if ui.forest_game != null and ui.forest_game.world_ready() and not ui.scene_loading:
			break
		await get_tree().process_frame
	if not is_instance_valid(intro_overlay):
		return   # skipped while loading
	close_intro_overlay()
	if ui.forest_game == null or not ui.forest_game.world_ready():
		intro_done(true)
		return
	ui.story_flow.play_intro()
	var intro: Node = ui.story_flow.intro
	if intro == null:
		intro_done(true)
		return
	style_skip(intro)
	intro.finished.connect(func(skipped: bool): intro_done(skipped))

## «Skip intro» from the first moment: over the loading of the forest, before the intro can start.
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
	var skip := Button.new()
	skip.name = "SkipIntro"
	shade.add_child(skip)
	skip_look(skip)
	skip.pressed.connect(func():
		close_intro_overlay()
		intro_done(true))

func close_intro_overlay() -> void:
	if is_instance_valid(intro_overlay):
		intro_overlay.queue_free()
	intro_overlay = null

## The intro's own skip, as the same well visible «Skip intro» (top right; Esc too).
func style_skip(intro: Node) -> void:
	var skip: Variant = intro.get("skip_button")
	if skip is Button:
		skip_look(skip)

func skip_look(skip: Button) -> void:
	skip.text = Lang.t("Пропустить вступление") + "  ›"
	skip.flat = false
	skip.focus_mode = Control.FOCUS_ALL
	UiKit.style_button(skip, "secondary", 19)
	skip.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	skip.offset_left = -330
	skip.offset_right = -24
	skip.offset_top = 20
	skip.offset_bottom = 72
	skip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	skip.shortcut = Shortcut.new()
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	skip.shortcut.events = [esc]
	skip.shortcut_in_tooltip = false

func intro_done(_skipped: bool) -> void:
	if not first_launch:
		return
	# The intro counts as seen on this computer (story_flow.gd local_seen): a new guest does not get
	# it a second time.
	ui.story_flow.remember_local("intro")
	if vault.stage() != "done":
		vault.set_stage("choice")
		vault.save()
	show_choice()

# ------------------------------------------------------------------ the choice

func lock_window() -> void:
	ui.modal_required = true
	if is_instance_valid(ui.modal_close):
		ui.modal_close.hide()

## The two ways in, as two large buttons (title and a line under it), mouse and keyboard.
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

func show_choice(status := "") -> void:
	# Which ways in the server offers (no identity is sent): asked once the choice is on screen, so
	# the launch and the intro send nothing at all.
	if info.is_empty():
		ask_info()
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Добро пожаловать"), "full", Lang.t("DRENOVAR · АККАУНТ"))
	lock_window()
	menu.oak_column(menu.game_card())
	UiKit.section_header(ui.modal_body, Lang.t("Как продолжить"))
	var column := VBoxContainer.new()
	column.name = "AccountChoice"
	column.add_theme_constant_override("separation", 18)
	ui.modal_body.add_child(column)
	var here := choice_button(column, Lang.t("Продолжить на этом аккаунте"),
		Lang.t("Начать со своего поселения. Привязать Google или почту можно позже."), "primary", "kit_emb_town")
	here.name = "ContinueHere"
	here.pressed.connect(continue_here)
	var existing := choice_button(column, Lang.t("Войти в существующий аккаунт"),
		Lang.t("Открыть своё поселение и продолжить с сохранённого места."), "secondary", "kit_emb_key")
	existing.name = "SignInExisting"
	existing.pressed.connect(show_sign_in.bind("login"))
	here.focus_neighbor_bottom = existing.get_path()
	existing.focus_neighbor_top = here.get_path()
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "ChoiceStatus"
	note.visible = not status.is_empty()
	if creating:
		set_creating(here, true)
	here.grab_focus.call_deferred()

func set_creating(button: Button, on: bool) -> void:
	if not is_instance_valid(button):
		return
	button.disabled = on
	# The other way in waits too: one choice at a time.
	var other: Button = ui.modal_body.find_child("SignInExisting", true, false)
	if other != null:
		other.disabled = on
	var head: Label = button.find_child("Title", true, false)
	var sub: Label = button.find_child("Line", true, false)
	if head != null:
		head.text = Lang.t("Создаём ваше поселение…") if on else Lang.t("Продолжить на этом аккаунте")
	if sub != null:
		sub.text = Lang.t("Это займёт пару секунд. Окно можно не закрывать.") if on else Lang.t("Начать со своего поселения. Привязать Google или почту можно позже.")

func choice_status(text: String) -> void:
	var note: Label = ui.modal_body.find_child("ChoiceStatus", true, false)
	if note != null:
		note.text = text
		note.visible = not text.is_empty()

# ------------------------------------------------------------------ «Continue on this account»

func continue_here() -> void:
	if creating:
		return
	creating = true
	var button: Button = ui.modal_body.find_child("ContinueHere", true, false)
	set_creating(button, true)
	choice_status("")
	# The key of this creation, sealed before anything leaves (a repeat sends the same one).
	var key := str(vault.data.get("pending_guest", ""))
	if not AccountVault.SessionStore.is_device(key):
		key = AccountVault.new_session()
		vault.data.pending_guest = key
		vault.data.pending_guest_at = Time.get_unix_time_from_system()
		if not await vault.save():
			creating = false
			set_creating(button, false)
			choice_status(Lang.t("Не удалось сохранить ключ аккаунта на этом компьютере: %s.") % vault.last_error)
			return
	var answer: Dictionary = {}
	for attempt in 4:
		answer = await ui.send_request("auth/guest", {"lang": Lang.language}, true, 20.0, "guest-" + key.sha256_text().left(24), "", Callable(), PackedStringArray(), key)
		if not ui.transient_failure(answer):
			break
		await get_tree().create_timer([1.0, 2.0, 4.0, 4.0][attempt]).timeout
	creating = false
	if not answer.get("playerId") is String:
		set_creating(button, false)
		if answer.get("transportFailure", false) or int(answer.get("httpStatus", 0)) >= 500:
			choice_status(Lang.t("Нет связи с сервером. Ваш выбор сохранён — нажмите ещё раз, поселение будет тем же."))
		elif str(answer.get("code", "")) == "RATE_LIMITED":
			choice_status(Lang.t("С этой сети сегодня создано много поселений. Попробуйте позже или войдите в существующий аккаунт."))
		else:
			choice_status(ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил")))))
		return
	vault.remember(key, {"playerId": answer.playerId, "guest": true})
	vault.set_active(key)
	vault.data.pending_guest = ""
	vault.set_stage("done")
	await vault.save()
	ui.diagnostics.log_event("guest_created", {"created": answer.get("created", false)}, Time.get_unix_time_from_system(), false)
	await open_profile(key)
	show_link_offer(true)

## Opens a profile of this computer: the game state of its key replaces what is on screen.
func open_profile(session: String) -> bool:
	first_launch = false
	ui.switch_session(session)
	ui.open_modal(Lang.t("Аккаунт"), "dialog")
	lock_window()
	UiKit.label(ui.modal_body, Lang.t("Открываем поселение…"), 20, UiKit.BRONZE).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var ok: bool = await ui.load_switched_state()
	refresh_profile_info(session)
	ui.close_modal()
	if not ok:
		show_reconnect()
	return ok

## The server's summary of the active profile into the saved list (nickname, settlement, world, ways in).
func refresh_profile_info(session := "") -> void:
	var key := session if not session.is_empty() else str(ui.session)
	if not AccountVault.SessionStore.is_device(key):
		return
	var me: Dictionary = await ui.send_request("auth/me", null, false, 10.0, "", "", Callable(), PackedStringArray(), key)
	if me.get("playerId") is String:
		vault.remember(key, me)
	elif ui.state.get("city") is Dictionary and str(ui.session) == key:
		vault.remember(key, {"playerId": str(ui.state.get("playerId", "")), "settlement": str(ui.state.city.get("name", ""))})
	if vault.changed:
		await vault.save()

## The active key reached the server but has no settlement there (a 1032 key that never joined a
## city): the choice window, never a new base by itself. The key stays in the saved list.
func no_settlement_for_active() -> void:
	vault.data.active = ""
	await vault.save()
	first_launch = true
	show_choice(Lang.t("У сохранённого ключа нет поселения на сервере. Продолжите гостем или войдите в свой аккаунт."))

## A launch whose profile could not be reached: try again (never a new base).
func show_reconnect() -> void:
	ui.open_modal(Lang.t("Нет связи"), "dialog")
	UiKit.label(ui.modal_body, Lang.t("Не удалось подключиться к поселению. Проверьте интернет и повторите — ваш профиль сохранён на этом компьютере."), 19, UiKit.INK)
	ui.modal_footer.show()
	var again: Button = ui.v6_panels.menu_view.styled(ui.button(ui.modal_footer, Lang.t("Повторить"), func():
		ui.close_modal()
		var ok: bool = await ui.load_switched_state()
		if not ok:
			show_reconnect()), "primary", 19, 52)
	again.custom_minimum_size.x = 220
	again.grab_focus.call_deferred()

# ------------------------------------------------------------------ after the guest: linking

func show_link_offer(new_guest: bool, after := Callable()) -> void:
	after_choice = after
	ui.open_modal(Lang.t("Сохраните доступ"), "dialog")
	UiKit.label(ui.modal_body, Lang.t("Поселение создано. Привяжите Google или почту, чтобы открыть его и с другого компьютера. Это можно сделать и позже: Меню → Аккаунт.") if new_guest
		else Lang.t("Гостевой профиль без привязки откроется только на этом компьютере. Привязать Google или почту?"), 19, UiKit.INK)
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	var google: Button = ui.v6_panels.menu_view.styled(ui.button(row, Lang.t("Привязать Google"), start_google.bind("link")), "primary", 20, 54)
	google.name = "LinkGoogle"
	var mail: Button = ui.v6_panels.menu_view.styled(ui.button(row, Lang.t("Привязать почту"), show_email.bind("link")), "secondary", 20, 54)
	mail.name = "LinkEmail"
	var later: Button = ui.v6_panels.menu_view.styled(ui.button(row, Lang.t("Играть без привязки") if new_guest else Lang.t("Пропустить"), func():
		ui.close_modal()
		finish_after()), "tertiary", 19, 50)
	later.name = "LinkLater"
	for b: Button in [google, mail, later]:
		b.focus_mode = Control.FOCUS_ALL
	google.grab_focus.call_deferred()

func finish_after() -> void:
	if after_choice.is_valid():
		var next := after_choice
		after_choice = Callable()
		next.call()

# ------------------------------------------------------------------ sign in (an existing account)

## purpose "login": choose Google or a code; "switch": the same, from «Switch account».
func show_sign_in(purpose := "login") -> void:
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Вход в аккаунт"), "dialog")
	if first_launch:
		lock_window()
	UiKit.label(ui.modal_body, Lang.t("Откройте своё поселение: войдите тем способом, который привязан к аккаунту."), 18, UiKit.INK)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(column)
	var google: Button = menu.styled(ui.button(column, Lang.t("Войти через Google"), start_google.bind("login")), "primary", 20, 56)
	google.name = "SignInGoogle"
	var mail: Button = menu.styled(ui.button(column, Lang.t("Войти по коду из письма"), show_email.bind("login")), "secondary", 20, 56)
	mail.name = "SignInEmail"
	if ui.OLD_SERVER_URL != "" and ui.endpoint == ui.LIVE_SERVER:
		var old: Button = menu.styled(ui.button(column, Lang.t("Восстановить поселение версии 1032 через ChatGPT"), restore_with_chatgpt), "tertiary", 17, 48)
		old.name = "RestoreChatGPT"
		old.tooltip_text = Lang.t("Для владельца поселения, созданного до сборки 1033, если ключ на этом компьютере не сохранился.")
	var back: Button = menu.styled(ui.button(column, Lang.t("Назад"), back_from_sign_in), "tertiary", 18, 48)
	back.name = "SignInBack"
	for b in column.get_children():
		(b as Button).focus_mode = Control.FOCUS_ALL
	var status: Label = UiKit.label(ui.modal_body, "", 17, UiKit.WARN)
	status.name = "SignInStatus"
	status.hide()
	google.grab_focus.call_deferred()

func back_from_sign_in() -> void:
	cancel_google()
	if first_launch or vault.active().is_empty():
		show_choice()
	else:
		ui.close_modal()

func sign_in_status(text: String) -> void:
	for name in ["SignInStatus", "EmailStatus", "ChoiceStatus"]:
		var note: Label = ui.modal_body.find_child(name, true, false)
		if note != null:
			note.text = text
			note.visible = not text.is_empty()
			return
	ui.message.text = text

## Where a failed or cancelled sign-in goes back to.
func back_to_start(text: String) -> void:
	if first_launch or vault.active().is_empty():
		show_choice(text)
	else:
		show_sign_in("switch")
		sign_in_status(text)

## The old way for a 1032 owner without a key on this computer: the ChatGPT confirmation of 1032
## (main.gd begin_main_login → import-old) on a fresh key, which becomes a profile of this computer.
func restore_with_chatgpt() -> void:
	var fresh := AccountVault.new_session()
	vault.remember(fresh, {"guest": false})
	await vault.save()
	ui.chatgpt_restore_session = fresh
	ui.close_modal()
	ui.modal_required = false
	await ui.begin_main_login()

## main.gd after the ChatGPT restore linked the fresh key to the 1032 base.
func chatgpt_restored(session: String) -> void:
	vault.set_active(session)
	vault.set_stage("done")
	await vault.save()
	await open_profile(session)
	show_link_offer(false)

# ------------------------------------------------------------------ Google

func start_google(purpose: String) -> void:
	if signing:
		return
	if not method_on("google"):
		sign_in_status(Lang.t("Вход через Google на сервере ещё не подключён. Выберите вход по коду из письма."))
		return
	google_purpose = purpose
	google_generation += 1
	var generation := google_generation
	google_nonce = Crypto.new().generate_random_bytes(32).hex_encode()
	# Sign-in: a fresh key of this computer (it opens the found game ID); link: the active profile's.
	google_session = AccountVault.new_session() if purpose == "login" else str(ui.session)
	var port := browser.open()
	browser.lang = Lang.language
	# The browser opens the server itself (QA through a local forwarder: --auth-browser=<server>).
	var base: String = str(ui.auth_browser_base) if not str(ui.auth_browser_base).is_empty() else str(ui.endpoint)
	var url := base + "/auth/google/start?n=%s&p=%d&l=%s" % [google_nonce.sha256_text(), port, Lang.language]
	show_google_wait(url)
	if OS.shell_open(url) != OK:
		sign_in_status(Lang.t("Не удалось открыть браузер. Скопируйте ссылку и откройте её вручную."))
	# The server is asked every few seconds too: the return to 127.0.0.1 may be blocked.
	var deadline := Time.get_ticks_msec() + int(GOOGLE_WAIT_SECONDS * 1000.0)
	while generation == google_generation and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(GOOGLE_POLL_SECONDS).timeout
		if generation != google_generation:
			return
		if await finish_google(generation):
			return
	if generation == google_generation:
		cancel_google()
		back_to_start(Lang.t("Время входа через Google истекло. Начните заново."))

func show_google_wait(url: String) -> void:
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Вход через Google") if google_purpose == "login" else Lang.t("Привязка Google"), "dialog")
	if first_launch:
		lock_window()
	UiKit.label(ui.modal_body, Lang.t("В браузере выберите аккаунт Google и подтвердите вход. Затем вернитесь сюда — игра продолжит сама."), 19, UiKit.INK)
	var wait: Label = UiKit.label(ui.modal_body, Lang.t("Ждём подтверждения в браузере…"), 18, UiKit.BRONZE)
	wait.name = "GoogleWaiting"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	var again: Button = menu.styled(ui.button(row, Lang.t("Открыть браузер снова"), func(): OS.shell_open(url)), "secondary", 18, 50)
	again.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var copy: Button = menu.styled(ui.button(row, Lang.t("Скопировать ссылку"), func():
		DisplayServer.clipboard_set(url)
		ui.message.text = Lang.t("Ссылка скопирована")), "tertiary", 18, 50)
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cancel: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Отмена"), func():
		cancel_google()
		if google_purpose == "login":
			back_to_start("")
		else:
			ui.close_modal()
			finish_after()), "tertiary", 18, 48)
	cancel.name = "GoogleCancel"
	var status: Label = UiKit.label(ui.modal_body, "", 17, UiKit.WARN)
	status.name = "SignInStatus"
	status.hide()

func cancel_google() -> void:
	google_generation += 1
	browser.close()

func on_browser_returned(result: String) -> void:
	if result == "cancelled":
		cancel_google()
		if google_purpose == "login":
			back_to_start(Lang.t("Вход через Google отменён."))
		else:
			link_result(Lang.t("Привязка Google отменена."))
		return
	await finish_google(google_generation)

## Asks the server for the result of the browser part; true once the sign-in is over (either way).
## The browser's return while a poll is on its way asks again right after it (not 3 s later).
var finish_again := false

func finish_google(generation: int) -> bool:
	if generation != google_generation:
		return false
	if signing:
		finish_again = true
		return false
	signing = true
	var answer: Dictionary = await ui.send_request("auth/google/finish", {"nonce": google_nonce, "purpose": google_purpose}, true, 15.0,
		"", "", Callable(), PackedStringArray(), google_session)
	signing = false
	if generation != google_generation:
		return true
	if int(answer.get("httpStatus", 0)) == 0 and answer.get("pending", false):
		if finish_again:
			finish_again = false
			return await finish_google(generation)
		return false
	if answer.get("transportFailure", false):
		return false
	cancel_google()
	await signed_in(answer, "google", google_session, google_purpose)
	return true

# ------------------------------------------------------------------ e-mail code

func show_email(purpose: String, email := "", status := "") -> void:
	if not method_on("email"):
		sign_in_status(Lang.t("Вход по почте на сервере ещё не подключён. Выберите вход через Google."))
		return
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Вход по коду из письма") if purpose == "login" else Lang.t("Привязка почты"), "dialog")
	if first_launch:
		lock_window()
	email_state = {"purpose": purpose, "session": AccountVault.new_session() if purpose == "login" else str(ui.session), "email": email}
	UiKit.label(ui.modal_body, Lang.t("Введите адрес почты: мы пришлём код из 6 цифр.") if purpose == "login"
		else Lang.t("Введите адрес почты, которую нужно привязать: мы пришлём код из 6 цифр."), 18, UiKit.INK)
	var field := LineEdit.new()
	field.name = "EmailField"
	field.placeholder_text = "name@example.com"
	field.text = email
	field.custom_minimum_size = Vector2(0, 54)
	field.add_theme_font_size_override("font_size", 20)
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_EMAIL_ADDRESS
	ui.modal_body.add_child(field)
	var send: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Получить код"), func(): send_code(field.text)), "primary", 20, 54)
	send.name = "SendCode"
	var back: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Назад"), func():
		if purpose == "login":
			show_sign_in()
		else:
			ui.close_modal()
			finish_after()), "tertiary", 18, 48)
	back.name = "EmailBack"
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "EmailStatus"
	note.visible = not status.is_empty()
	field.grab_focus.call_deferred()

func send_code(email: String) -> void:
	if signing:
		return
	email = email.strip_edges().to_lower()
	if not email.contains("@") or not email.contains(".") or email.length() < 6:
		sign_in_status(Lang.t("Введите корректный адрес почты."))
		return
	signing = true
	var button: Button = ui.modal_body.find_child("SendCode", true, false)
	if button != null:
		button.disabled = true
		button.text = Lang.t("Отправляем…")
	var answer: Dictionary = await ui.send_request("auth/email/send", {"email": email, "purpose": email_state.purpose, "lang": Lang.language}, true, 25.0,
		"", "", Callable(), PackedStringArray(), str(email_state.session))
	signing = false
	if answer.get("sent", false):
		email_state.email = email
		email_state.hint = str(answer.get("hint", email))
		email_state.resend_at = Time.get_ticks_msec() + int(float(answer.get("resendIn", 60)) * 1000.0)
		show_code_entry()
		return
	if is_instance_valid(button):
		button.disabled = false
		button.text = Lang.t("Получить код")
	sign_in_status(email_error(answer))

func email_error(answer: Dictionary) -> String:
	match str(answer.get("code", "")):
		"EMAIL_INVALID":
			return Lang.t("Введите корректный адрес почты.")
		"EMAIL_NOT_CONFIGURED":
			return Lang.t("Вход по почте на сервере ещё не подключён. Выберите вход через Google.")
		"RESEND_TOO_SOON":
			return Lang.t("Код уже отправлен. Новый можно запросить через %d с.") % int(answer.get("retryAfter", 60))
		"RATE_LIMITED":
			return Lang.t("Слишком много кодов за час. Попробуйте позже.")
		"EMAIL_SEND_FAILED":
			return Lang.t("Письмо не отправилось. Проверьте адрес и попробуйте ещё раз.")
		"NO_ACCOUNT":
			return Lang.t("На этом компьютере нет открытого поселения для привязки.")
	if answer.get("transportFailure", false):
		return Lang.t("Нет связи с сервером. Проверьте интернет и повторите.")
	return ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил"))))

func show_code_entry(status := "") -> void:
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Код из письма"), "dialog")
	if first_launch:
		lock_window()
	UiKit.label(ui.modal_body, Lang.t("Мы отправили код на %s. Введите 6 цифр из письма — код действует 10 минут.") % str(email_state.get("hint", email_state.email)), 18, UiKit.INK)
	var field := LineEdit.new()
	field.name = "CodeField"
	field.placeholder_text = "000000"
	field.max_length = 7
	field.alignment = HORIZONTAL_ALIGNMENT_CENTER
	field.custom_minimum_size = Vector2(0, 62)
	field.add_theme_font_size_override("font_size", 30)
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	ui.modal_body.add_child(field)
	var go: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Войти") if email_state.purpose == "login" else Lang.t("Привязать"), func(): verify_code(field.text)), "primary", 20, 54)
	go.name = "VerifyCode"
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
	var other: Button = menu.styled(ui.button(row, Lang.t("Другой адрес"), func(): show_email(str(email_state.purpose), str(email_state.email))), "tertiary", 17, 48)
	other.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var back: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Отмена"), func():
		if email_state.purpose == "login":
			back_to_start("")
		else:
			ui.close_modal()
			finish_after()), "tertiary", 18, 48)
	back.name = "CodeCancel"
	var note: Label = UiKit.label(ui.modal_body, status, 17, UiKit.WARN)
	note.name = "EmailStatus"
	note.visible = not status.is_empty()
	# The resend waits for its minute: the button counts down.
	var tick := Timer.new()
	tick.wait_time = 0.5
	tick.autostart = true
	again.add_child(tick)
	var update := func() -> void:
		var left := int(ceil((int(email_state.get("resend_at", 0)) - Time.get_ticks_msec()) / 1000.0))
		again.disabled = left > 0
		again.text = (Lang.t("Отправить ещё раз через %d с") % left) if left > 0 else Lang.t("Отправить код ещё раз")
	tick.timeout.connect(update)
	update.call()
	field.grab_focus.call_deferred()

func verify_code(code: String) -> void:
	if signing:
		return
	var digits := ""
	for c in code:
		if c in "0123456789":
			digits += c
	if digits.length() != 6:
		sign_in_status(Lang.t("Введите 6 цифр из письма."))
		return
	signing = true
	var button: Button = ui.modal_body.find_child("VerifyCode", true, false)
	if button != null:
		button.disabled = true
		button.text = Lang.t("Проверяем…")
	var answer: Dictionary = {}
	for attempt in 3:
		answer = await ui.send_request("auth/email/verify", {"email": email_state.email, "code": digits, "purpose": email_state.purpose}, true, 20.0,
			"", "", Callable(), PackedStringArray(), str(email_state.session))
		if not ui.transient_failure(answer):
			break
		await get_tree().create_timer(1.5).timeout
	signing = false
	match str(answer.get("code", "")):
		"CODE_INVALID":
			show_code_entry(Lang.t("Неверный код. Осталось попыток: %d.") % int(answer.get("attemptsLeft", 0)) if answer.get("attemptsLeft") != null else Lang.t("Введите 6 цифр из письма."))
			return
		"CODE_EXPIRED":
			show_code_entry(Lang.t("Срок действия кода истёк. Запросите новый код."))
			return
		"TOO_MANY_ATTEMPTS":
			show_code_entry(Lang.t("Слишком много неверных попыток. Запросите новый код."))
			return
	if answer.get("transportFailure", false):
		show_code_entry(Lang.t("Нет связи с сервером. Код ещё действует — нажмите «Войти» снова."))
		return
	await signed_in(answer, "email", str(email_state.session), str(email_state.purpose))

# ------------------------------------------------------------------ the outcome of a sign-in or a link

func method_name(kind: String) -> String:
	return Lang.t("аккаунт Google") if kind == "google" else Lang.t("адрес почты")

func signed_in(answer: Dictionary, kind: String, session: String, purpose: String) -> void:
	if answer.get("cancelled", false):
		if purpose == "login":
			back_to_start(Lang.t("Вход через Google отменён."))
		else:
			link_result(Lang.t("Привязка Google отменена."))
		return
	match str(answer.get("code", "")):
		"PROFILE_NOT_FOUND":
			back_to_start(Lang.t("К этому аккаунту Google не привязан ни один профиль DRENOVAR.") if kind == "google"
				else Lang.t("С этой почтой не связан ни один профиль DRENOVAR."))
			return
		"GOOGLE_NOT_CONFIGURED":
			back_to_start(Lang.t("Вход через Google на сервере ещё не подключён. Выберите вход по коду из письма."))
			return
		"GOOGLE_FAILED":
			back_to_start(Lang.t("Google не подтвердил вход. Попробуйте ещё раз."))
			return
		"LOGIN_IN_USE":
			show_conflict(answer, kind)
			return
	if purpose == "link":
		if answer.get("linked", false):
			if answer.get("profile") is Dictionary:
				vault.remember(str(ui.session), answer.profile)
				await vault.save()
			link_result(Lang.t("Google привязан. Это поселение теперь открывается на любом компьютере через Google.") if kind == "google"
				else Lang.t("Почта привязана. Это поселение теперь открывается на любом компьютере по коду из письма."), true)
		else:
			link_result(email_error(answer))
		return
	if answer.get("signedIn", false) and answer.get("profile") is Dictionary:
		vault.remember(session, answer.profile)
		vault.set_active(session)
		vault.set_stage("done")
		vault.data.pending_guest = ""
		await vault.save()
		await open_profile(session)
		return
	back_to_start(email_error(answer) if kind == "email" else ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил")))))

func link_result(text: String, success := false) -> void:
	ui.open_modal(Lang.t("Аккаунт"), "dialog")
	UiKit.label(ui.modal_body, text, 19, UiKit.GOOD if success else UiKit.INK)
	ui.modal_footer.show()
	var ok: Button = ui.v6_panels.menu_view.styled(ui.button(ui.modal_footer, Lang.t("Готово"), func():
		ui.close_modal()
		finish_after()), "primary", 19, 52)
	ok.custom_minimum_size.x = 220
	ok.grab_focus.call_deferred()

## The method belongs to another profile: say whose, then sign in there explicitly or stay.
func show_conflict(answer: Dictionary, kind: String) -> void:
	var other: Dictionary = answer.get("other", {}) if answer.get("other") is Dictionary else {}
	var who := describe(other)
	ui.open_modal(Lang.t("Уже используется"), "dialog")
	UiKit.label(ui.modal_body, Lang.t("Этот %s уже привязан к другому профилю: %s.") % [method_name(kind), who], 19, UiKit.INK)
	UiKit.label(ui.modal_body, Lang.t("Можно войти в тот профиль (текущий останется в списке «Сменить аккаунт») или остаться здесь."), 17, UiKit.INK_MUTED)
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	ui.modal_body.add_child(row)
	var go: Button = ui.v6_panels.menu_view.styled(ui.button(row, Lang.t("Войти в тот профиль"), func(): switch_with_ticket(str(answer.get("switchTicket", "")))), "primary", 19, 54)
	go.name = "ConflictSwitch"
	var stay: Button = ui.v6_panels.menu_view.styled(ui.button(row, Lang.t("Остаться в текущем"), func():
		ui.close_modal()
		finish_after()), "tertiary", 18, 50)
	stay.name = "ConflictStay"
	go.grab_focus.call_deferred()

func switch_with_ticket(ticket: String) -> void:
	if signing or ticket.is_empty():
		return
	signing = true
	var fresh := AccountVault.new_session()
	var answer: Dictionary = await ui.send_request("auth/switch", {"ticket": ticket}, true, 15.0, "", "", Callable(), PackedStringArray(), fresh)
	signing = false
	if answer.get("signedIn", false) and answer.get("profile") is Dictionary:
		vault.remember(fresh, answer.profile)
		vault.set_active(fresh)
		await vault.save()
		await open_profile(fresh)
		return
	link_result(ui.calm_error(str(answer.get("error", Lang.t("Сервер не ответил")))))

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

func show_switch() -> void:
	var menu = ui.v6_panels.menu_view
	ui.open_modal(Lang.t("Сменить аккаунт"), "full", Lang.t("ПРОФИЛИ НА ЭТОМ КОМПЬЮТЕРЕ"))
	menu.oak_column(menu.settlement_card() if not str(ui.player_id).is_empty() else menu.game_card())
	UiKit.section_header(ui.modal_body, Lang.t("Профили на этом компьютере"))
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
		card.icon = UiKit.tex("kit_emb_helm" if not entry.get("guest", true) else "kit_emb_town")
		card.icon_mode = "disc"
		card.custom_minimum_size.y = 88
		ui.modal_body.add_child(card)
		if entry.get("session", "") == str(ui.session):
			card.ribbon = Lang.t("Текущий")
			card.plate = "gold"
		else:
			var open: Button = card.add_action(Lang.t("Открыть"), "secondary", Vector2(170, 48))
			open.name = "OpenProfile"
			open.pressed.connect(leave_then.bind(switch_saved.bind(str(entry.session))))
	var another: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Войти в другой аккаунт"), leave_then.bind(show_sign_in.bind("switch"))), "primary", 20, 54)
	another.name = "SignInAnother"
	var back: Button = menu.styled(ui.button(ui.modal_body, Lang.t("Назад"), ui.show_account), "tertiary", 18, 48)
	back.name = "SwitchBack"

func ways_text(entry: Dictionary) -> String:
	var kinds := PackedStringArray()
	for m in entry.get("methods", []):
		if m is Dictionary:
			kinds.append({"google": "Google", "email": Lang.t("почта"), "chatgpt": "ChatGPT"}.get(str(m.get("kind", "")), str(m.get("kind", ""))))
	return Lang.t("гость, без привязки") if kinds.is_empty() else ", ".join(kinds)

## Before leaving an unlinked guest: offer to link it (skippable); it stays in the list either way.
func leave_then(next: Callable) -> void:
	var current := vault.profile(str(ui.session))
	if not current.is_empty() and current.get("guest", true) and (current.get("methods", []) as Array).is_empty():
		show_link_offer(false, next)
		return
	next.call()

func switch_saved(session: String) -> void:
	if session == str(ui.session):
		ui.close_modal()
		return
	vault.set_active(session)
	await vault.save()
	await open_profile(session)

## Menu → Account: the active profile's ways in (and linking them) and «Switch account».
func account_section(parent: Container) -> void:
	var menu = ui.v6_panels.menu_view
	var entry := vault.profile(str(ui.session))
	UiKit.section_header(parent, Lang.t("Способы входа"))
	var linked: Array = entry.get("methods", [])
	var line := Lang.t("Привязано: %s.") % ways_text(entry) if not linked.is_empty() else Lang.t("Ничего не привязано: это гостевой профиль этого компьютера. Привяжите Google или почту, чтобы открыть поселение на другом компьютере.")
	UiKit.label(parent, line, 17, UiKit.INK_MUTED)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	parent.add_child(row)
	var kinds: Array = linked.map(func(m): return str(m.get("kind", "")) if m is Dictionary else "")
	if not "google" in kinds:
		var g: Button = menu.styled(ui.button(row, Lang.t("Привязать Google"), start_google.bind("link")), "secondary", 18, 50)
		g.name = "AccountLinkGoogle"
		g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not "email" in kinds:
		var m: Button = menu.styled(ui.button(row, Lang.t("Привязать почту"), show_email.bind("link")), "secondary", 18, 50)
		m.name = "AccountLinkEmail"
		m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var switch: Button = menu.styled(ui.button(parent, Lang.t("Сменить аккаунт"), show_switch), "primary", 20, 54)
	switch.name = "SwitchAccount"
	refresh_profile_info()
