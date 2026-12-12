extends RefCounted
## Route «buttons» of the PC autopilot (src/pc/pc_autoplay.gd): every window the player can open
## from the HUD, the buildings and the world map, and every button in it, clicked with the mouse.
##
## For each window it checks the layout once: every button and every caption inside the screen and
## inside the window's own frame, no captions over each other, no caption cut short, no tiny text.
## For each button: the pointer over its middle reaches it (nothing covers it), the click presses
## it, something visible answers (a window, a page, a switch, the map, a request to the server), how
## long that took, how long the server's answer took, and whether the game showed an error.
## A window is reached again for every button (reset, then the same clicks from its root), so each
## button is pressed in the state the player sees it in. Depth: three clicks from a root.

const Lang = preload("res://src/i18n/loc.gd")

## Buttons that leave the test (sign out, a browser, another language, a new settlement, the intro
## film): their captions in the game's source language.
const SKIP_TEXTS := ["Выйти из аккаунта", "Выйти из приложения", "Начать вход", "Открыть страницу входа",
	"Основать поселение", "Подключить веб-версию", "Вступление", "Получить новый код", "Скопировать код",
	"Скопировать ссылку", "Скопировать замер", "Проверить вход", "Открыть действующую веб-версию",
	"Открыть основной город в браузере", "Открыть сборки DRENOVAR"]
const SKIP_NAMES := ["ConfirmLanguage"]
const MAX_DEPTH := 3
const MAX_CLICKS := 520
## A click with no request must show its answer within this time; a request must come back within
## SLOW_REQUEST_MS on the test realm (the production line's code, in memory).
const SLOW_REACTION_MS := 250.0
const SLOW_REQUEST_MS := 1500.0
const SMALL_FONT := 12

var ap: Node
var ui: Node
var skip_texts: Array = []
var seen := {}
var explored := {}
var audited := {}
var rows: Array = []
var layout: Array = []
var clicks := 0

func _init(autoplay: Node) -> void:
	ap = autoplay
	ui = autoplay.ui
	for text: String in SKIP_TEXTS:
		skip_texts.append(Lang.t(text))

# ------------------------------------------------------------------ roots

func roots() -> Array:
	var only := OS.get_environment("DRENOVAR_AUDIT_ROOTS")
	var list: Array = []
	for root: Dictionary in all_roots():
		var wanted := only.is_empty()
		for token: String in only.split(",", false):
			wanted = wanted or str(root.name).contains(token)
		if wanted:
			list.append(root)
	return list

func all_roots() -> Array:
	var list: Array = []
	for key: String in ["build", "army", "reports", "menu"]:
		list.append({"name": "hud " + key, "scene": "city", "kind": "nav", "key": key})
	list.append({"name": "profile", "scene": "city", "kind": "profile"})
	for key: String in ui.resource_buttons:
		list.append({"name": "resource " + key, "scene": "city", "kind": "resource", "key": key})
	list.append({"name": "first steps", "scene": "city", "kind": "goals"})
	var types := {}
	for marker: Dictionary in ui.stage.place_markers:
		var kind := str(marker.get("kind", ""))
		var item: Variant = marker.get("item")
		var type := str(item.get("type", "")) if item is Dictionary else ""
		if kind == "wall" and not types.has("wall"):
			types["wall"] = true
			list.append({"name": "walls", "scene": "city", "kind": "marker", "marker_kind": "wall", "type": ""})
		elif kind == "building" and not type.is_empty() and not types.has(type):
			types[type] = true
			list.append({"name": "building " + type, "scene": "city", "kind": "marker", "marker_kind": "building", "type": type})
	list.append({"name": "world menu", "scene": "world", "kind": "nav", "key": "menu"})
	list.append({"name": "world army", "scene": "world", "kind": "nav", "key": "army"})
	list.append({"name": "world creature", "scene": "world", "kind": "creature"})
	list.append({"name": "world settlement", "scene": "world", "kind": "settlement"})
	return list

func ensure_scene(scene_name: String) -> bool:
	if ui.map_name == scene_name and is_instance_valid(ui.stage) and not ui.scene_loading:
		return true
	await ap.until(func(): return not ui.scene_loading, 600.0)
	if ui.map_name != scene_name:
		ui.show_scene(scene_name)
	return await ap.until(func(): return ui.map_name == scene_name and is_instance_valid(ui.stage) and not ui.scene_loading, 600.0)

func reset() -> void:
	await ap.until(func(): return not ui.busy and not ui.command_in_progress, 30.0)
	if ui.modal.visible or ui.relocation_pins.visible:
		ui.close_modal()   # also leaves the relocation choice on the world map
	ui.action_ring.close()
	ui.cancel_placement()
	await ap.frames(2)

## Opens a root the way a player does (a click on the HUD, on a building, on a creature).
func open_root(root: Dictionary) -> bool:
	await reset()
	if not await ensure_scene(str(root.scene)):
		return false
	# The forest's intro (it plays once, when the forest is ready) holds the map: follow it first.
	if root.scene == "city":
		await ap.settle_intro()
		await reset()
	match str(root.kind):
		"nav":
			await click_plain(ui.nav_buttons.get(root.key))
		"profile":
			await click_plain(ui.profile_button)
		"resource":
			await click_plain(ui.resource_buttons.get(root.key))
		"goals":
			var goal := first_story_button()
			if goal == null:
				return false
			await click_plain(goal)
		"marker":
			var marker := {}
			for m: Dictionary in ui.stage.place_markers:
				var item: Variant = m.get("item")
				if str(m.get("kind", "")) == root.marker_kind and (root.type == "" or (item is Dictionary and str(item.get("type", "")) == root.type)):
					marker = m
					break
			if marker.is_empty():
				return false
			await click_world(marker.position)
		"creature":
			if ui.stage.creature_markers.is_empty():
				return false
			await click_world(ui.stage.creature_markers[0].position)
		"settlement":
			var marker := {}
			for m: Dictionary in ui.stage.place_markers:
				if str(m.get("kind", "")) == "settlement":
					marker = m
					break
			if marker.is_empty():
				return false
			await click_world(marker.position)
	await settle()
	return not window_now().is_empty()

func click_world(position: Vector3) -> void:
	ui.stage.target = position
	await ap.seconds(0.5)
	# The camera glides to its target: click once the point stands still on the screen.
	var at: Vector2 = ui.stage.camera.unproject_position(position)
	for i in 90:
		await ap.frames(2)
		var now: Vector2 = ui.stage.camera.unproject_position(position)
		var still := now.distance_to(at) < 0.5
		at = now
		if still:
			break
	await ap.click(at)
	if not await ap.until(func(): return ui.modal.visible or ui.action_ring.is_open(), 6.0):
		var game: Node = ui.forest_game
		ap.note("buttons: a click on the map at %s opened nothing: over ui %s, under %s, zoom %.1f, placing %s, forest intro %s" % [
			str(at.round()), ui.pointer_over_ui(at), ap.describe_at(at), ui.stage.zoom, not ui.placing.is_empty(),
			str(game != null and (game.intro.presenting() or game.story_presenting()))])

## The top-left story card of the settlement (First steps) or its arrow.
func first_story_button() -> BaseButton:
	var flow: Node = ui.story_flow
	if flow == null:
		return null
	for node in flow.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if b.is_visible_in_tree() and not b.disabled:
			return b
	for node in ui.hud_outer.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if b.is_visible_in_tree() and not b.disabled and not b in ui.nav_buttons.values() and b != ui.profile_button and \
				not b in ui.resource_buttons.values():
			return b
	return null

## Waits for a window to stand still: no scene loading, its open animation over, no request.
func settle() -> void:
	await ap.until(func(): return not ui.scene_loading, 600.0)
	await ap.until(func(): return not ui.modal.visible or ui.modal.scale.is_equal_approx(Vector2.ONE), 2.0)
	await ap.until(func(): return not ui.busy, 20.0)
	# Until the screen stops changing (a strip sliding away, a window replacing another).
	var last := ""
	var still := 0
	var deadline := Time.get_ticks_msec() + 2500
	while still < 6 and Time.get_ticks_msec() < deadline:
		await ap.frames(1)
		var now := signature(false) + str(window_now().get("id", ""))
		still = still + 1 if now == last else 0
		last = now
	await ap.frames(2)

# ------------------------------------------------------------------ what is on screen

func window_now() -> Dictionary:
	var win := {}
	if ui.modal.visible:
		win = {"kind": "window", "title": "window «%s»" % ui.modal_title.text, "root": ui.modal}
	elif ui.action_ring.is_open():
		win = {"kind": "ring", "title": "ring «%s»" % ui.action_ring.plate.text, "root": ui.action_ring}
	else:
		return {}
	# The same title can hold different pages (a building's information or its training): a
	# window is its title and the kinds of buttons on it.
	var kinds := {}
	for b: BaseButton in buttons_in(win.root):
		kinds[family(label_of(b))] = true
	var names := kinds.keys()
	names.sort()
	win["id"] = "%s/%08x" % [win.title, hash(names) & 0xffffffff]
	return win

## A caption with its numbers taken out: «Plot 12 · at the forest edge» and «Plot 13 · …» are
## one kind of button.
static func family(label: String) -> String:
	var regex := RegEx.create_from_string("[0-9]+")
	return regex.sub(label, "#", true)

func buttons_in(root: Node) -> Array:
	var found: Array = []
	for node in root.find_children("*", "BaseButton", true, false):
		var b := node as BaseButton
		if b.is_visible_in_tree() and b.mouse_filter != Control.MOUSE_FILTER_IGNORE and b.size.x >= 4.0 and b.size.y >= 4.0:
			found.append(b)
	return found

static func label_of(b: BaseButton) -> String:
	var text := str(b.get("text")) if b.get("text") != null else ""
	if text.strip_edges().is_empty():
		text = b.tooltip_text
	if text.strip_edges().is_empty():
		text = b.accessibility_name
	if text.strip_edges().is_empty() and not str(b.name).begins_with("@"):
		text = str(b.name)
	if text.strip_edges().is_empty():
		var icon: Variant = b.get("icon")
		if icon is Texture2D and not (icon as Texture2D).resource_path.is_empty():
			text = (icon as Texture2D).resource_path.get_file()
	if text.strip_edges().is_empty():
		text = "<%s>" % b.get_class()
	return text.strip_edges().replace("\n", " ").left(48)

## Caption + ordinal among the same captions: stable while the window is rebuilt (node names are not).
func keyed(root: Node) -> Array:
	var counts := {}
	var list: Array = []
	for b: BaseButton in buttons_in(root):
		var label := label_of(b)
		var n: int = counts.get(label, 0)
		counts[label] = n + 1
		list.append({"key": "%s#%d" % [label, n], "button": b})
	return list

func find_button(key: String) -> BaseButton:
	var win := window_now()
	if win.is_empty():
		return null
	for entry: Dictionary in keyed(win.root):
		if entry.key == key:
			return entry.button
	return null

func skipped(b: BaseButton) -> bool:
	if str(b.name) in SKIP_NAMES:
		return true
	var label := label_of(b)
	for text: String in skip_texts:
		if label == text or label.begins_with(text):
			return true
	return false

## What the player would notice changing: windows, the ring, the map, switches, captions, values.
func signature(with_texts: bool) -> String:
	var parts: Array = [ui.map_name, ui.scene_loading, ui.modal.visible, ui.modal_title.text, ui.modal_generation,
		ui.action_ring.is_open(), ui.action_ring.subject_id, ui.placing.is_empty(), ui.message.text, ui.modal_status.visible,
		ui.dimmer.visible, AudioServer.is_bus_mute(0), ui.stage.target.snapped(Vector3.ONE * 0.5) if is_instance_valid(ui.stage) else 0,
		snappedf(ui.stage.zoom, 0.5) if is_instance_valid(ui.stage) else 0]
	var win := window_now()
	if not win.is_empty():
		var h := 0
		for node in (win.root as Node).find_children("*", "Control", true, false):
			var c := node as Control
			if not c.is_visible_in_tree():
				continue
			# Captions without their numbers when the window counts down by itself (timers).
			var text: Variant = c.get("text")
			var shown: String = "" if text == null else (str(text) if with_texts else family(str(text)))
			if c is BaseButton:
				# The instance too: a page that is rebuilt (a category of cards) counts as an answer.
				h = hash([h, c.get_instance_id(), (c as BaseButton).button_pressed, (c as BaseButton).disabled, shown])
			elif c is Range:
				h = hash([h, (c as Range).value])
			elif c is Label:
				h = hash([h, shown])
			elif c is ScrollContainer:
				h = hash([h, (c as ScrollContainer).scroll_vertical, (c as ScrollContainer).scroll_horizontal])
			# Controls that draw their own state (a selected queue lane, a chosen card).
			for state: String in ["selected", "active", "current", "chosen", "lit"]:
				var value: Variant = c.get(state)
				if value is bool:
					h = hash([h, value])
		parts.append(h)
	return str(parts)

# ------------------------------------------------------------------ the crawl

func run() -> void:
	ap.note("buttons: every window, every button")
	# The forest's intro plays once the forest is ready and holds the map while it plays: the crawl
	# starts after it, as a player's second minute would.
	# DRENOVAR_AUDIT_FOREST=0: a realm without the forest adventure (nothing to wait for).
	if OS.get_environment("DRENOVAR_AUDIT_FOREST") != "0":
		await ap.until(func(): return ap.forest_ready() or ap.intro_seen, 600.0)
	await ap.seconds(2.0)
	await ap.settle_intro()
	# Every frame of the crawl is timed; a frame over 50 ms is kept with what the game was doing
	# (report «hitches», main.gd probes).
	ap.begin_segment("buttons")
	var replay := OS.get_environment("DRENOVAR_AUDIT_WINDOWS")
	if not replay.is_empty():
		await layout_pass(replay)
		return
	var queue: Array = []
	for root: Dictionary in roots():
		queue.append({"root": root, "path": []})
	var reached := {}
	while not queue.is_empty() and clicks < MAX_CLICKS:
		var item: Dictionary = queue.pop_front()
		var root: Dictionary = item.root
		var path: Array = item.path
		if not await open_root(root):
			if path.is_empty():
				rows.append({"root": root.name, "path": [], "result": "root not open"})
				ap.note("buttons: root %s did not open a window" % root.name)
			continue
		var lost := false
		for key: String in path:
			var b := find_button(key)
			if b == null:
				lost = true
				break
			await click_plain(b)
			await settle()
		var win := window_now()
		if lost or win.is_empty():
			rows.append({"root": root.name, "path": path, "result": "not reached again"})
			continue
		if not reached.has(win.id):
			reached[win.id] = {"root": root.name, "path": path, "title": win.title}
		await audit_layout(win)
		if path.size() >= MAX_DEPTH:
			continue
		# The next button of this window that was not pressed yet (two of a kind at most: one plot
		# of a list of thirty answers like the others).
		var next: Dictionary = {}
		var left := 0
		var per_kind := {}
		for entry: Dictionary in keyed(win.root):
			var kind: String = family(label_of(entry.button))
			per_kind[kind] = int(per_kind.get(kind, 0)) + 1
			if per_kind[kind] > 2:
				continue
			var id: String = win.id + "|" + entry.key
			if seen.has(id):
				continue
			if next.is_empty():
				next = entry
				seen[id] = true
			else:
				left += 1
		if next.is_empty():
			continue
		if left > 0:
			queue.push_front(item)   # the rest of this window after this button
		var b: BaseButton = next.button
		if skipped(b) or b.disabled:
			rows.append({"root": root.name, "path": path, "window": win.title, "button": next.key,
				"result": "skipped" if not b.disabled else "disabled"})
			continue
		var row := await measure_click(b, next.key, win.title, root.name, path)
		rows.append(row)
		clicks += 1
		var after := window_now()
		if not after.is_empty() and after.id != win.id and not explored.has(after.id) and not reached.has(after.id):
			explored[after.id] = true
			queue.append({"root": root, "path": path + [next.key]})
	await reset()
	await ensure_scene("city")
	summarize(reached)

## A plain click on a control (used to reach windows; not measured).
func click_plain(control: Control) -> void:
	if control == null or not control.is_visible_in_tree():
		return
	await into_view(control)
	if not is_instance_valid(control):
		return
	await ap.click(control.get_global_transform_with_canvas() * (control.size * 0.5))

## Scrolls a control into its list with the wheel, as a player would, and waits for it to stand still.
func into_view(control: Control) -> void:
	var scroller := control.get_parent()
	while scroller != null and not scroller is ScrollContainer:
		scroller = scroller.get_parent()
	if scroller is ScrollContainer:
		var list := scroller as ScrollContainer
		for i in 40:
			if not is_instance_valid(control):
				return
			var view: Rect2 = list.get_global_rect()
			var rect := control.get_global_rect()
			var mid := rect.get_center()
			if view.grow(-4.0).has_point(mid):
				break
			var down := mid.y > view.get_center().y if list.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED else mid.x > view.get_center().x
			var before := Vector2(list.scroll_horizontal, list.scroll_vertical)
			if list.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
				# A horizontal strip: the wheel turns it too (build_strip.gd, ScrollContainer with shift).
				await ap.wheel(view.get_center(), not down, 1)
			else:
				await ap.wheel(view.get_center(), not down, 1)
			await ap.frames(2)
			if Vector2(list.scroll_horizontal, list.scroll_vertical) == before:
				break
	# A card strip (build_strip.gd Swipe, group «panel_swipe»): the wheel over it, a card per notch.
	var strip := control.get_parent()
	while strip != null and not (strip is Control and (strip as Control).is_in_group("panel_swipe")):
		strip = strip.get_parent()
	if strip is Control:
		for i in 24:
			if not is_instance_valid(control):
				return
			var band: Rect2 = (strip as Control).get_global_rect().grow_individual(-8.0, 0.0, -70.0, 0.0)
			var mid := control.get_global_rect().get_center()
			if band.has_point(Vector2(mid.x, band.get_center().y)):
				break
			await ap.wheel(band.get_center(), mid.x < band.position.x, 1)
			await ap.seconds(0.35)
	var last := Vector2.INF
	var still := 0
	var deadline := Time.get_ticks_msec() + 2500
	while Time.get_ticks_msec() < deadline and is_instance_valid(control):
		var at := control.get_global_transform_with_canvas() * (control.size * 0.5)
		still = still + 1 if at.distance_to(last) < 0.5 else 0
		last = at
		if still >= 3:
			break
		await ap.frames(1)

func measure_click(b: BaseButton, key: String, title: String, root_name: String, path: Array) -> Dictionary:
	var row := {"root": root_name, "path": path, "window": title, "button": key}
	await into_view(b)
	if not is_instance_valid(b) or not b.is_visible_in_tree():
		row.result = "gone before the click"
		return row
	var at: Vector2 = b.get_global_transform_with_canvas() * (b.size * 0.5)
	var view := ap.get_viewport().get_visible_rect()
	if not view.has_point(at):
		row.result = "off screen"
		row.at = str(at.round())
		return row
	await ap.move_to(at, 3)
	await ap.frames(1)
	var under: Control = ap.get_viewport().gui_get_hovered_control()
	row.reachable = under == b or (under != null and b.is_ancestor_of(under))
	if not row.reachable:
		row.covered_by = (str(under.get_path()).get_file() + " " + under.get_class() + " " + str(under.get_global_rect())) if under != null else "nothing"
		row.at = str(at.round())
		row.rect = str(b.get_global_rect())
	# A window whose captions change by themselves (a timer) is compared without its captions.
	var calm := signature(true)
	await ap.frames(2)
	var with_texts := calm == signature(true)
	var before := signature(with_texts)
	var generation: int = ui.request_generation
	# A form with an empty text field (a connection code): the server's «enter the code» is the
	# answer a player gets there, not a failure.
	var empty_field := false
	var win := window_now()
	if not win.is_empty():
		for node in (win.root as Node).find_children("*", "LineEdit", true, false):
			if (node as LineEdit).is_visible_in_tree() and (node as LineEdit).text.strip_edges().is_empty():
				empty_field = true
	var error_before: String = ui.message.text if ui.message_tone == "warn" else ""
	var fired := {"at": 0}
	var spy := func():
		if fired.at == 0:
			fired.at = Time.get_ticks_usec()
	b.pressed.connect(spy)
	var start := Time.get_ticks_usec()
	ap.button_event(MOUSE_BUTTON_LEFT, true)
	await ap.frames(1)
	ap.button_event(MOUSE_BUTTON_LEFT, false)
	var reacted := 0
	var requested := false
	var worst_frame := 0.0
	var last_frame := Time.get_ticks_usec()
	var deadline := start + 2500000
	while Time.get_ticks_usec() < deadline:
		await ap.frames(1)
		var now := Time.get_ticks_usec()
		worst_frame = maxf(worst_frame, (now - last_frame) / 1000.0)
		last_frame = now
		requested = requested or ui.request_generation != generation
		if reacted == 0 and (requested or signature(with_texts) != before):
			reacted = now
		if reacted != 0 and not requested and now - reacted > 150000:
			break
		if requested and not ui.busy and not ui.command_in_progress:
			break
	if requested:
		await ap.until(func(): return not ui.busy and not ui.command_in_progress, 25.0)
		row.request_ms = snappedf((Time.get_ticks_usec() - start) / 1000.0, 0.1)
		row.server_ms = snappedf(float(ui.last_command_ms), 0.1)
	if is_instance_valid(b) and b.pressed.is_connected(spy):
		b.pressed.disconnect(spy)
	row.pressed = fired.at != 0
	row.press_ms = snappedf((fired.at - start) / 1000.0, 0.1) if fired.at != 0 else -1.0
	row.reaction_ms = snappedf((reacted - start) / 1000.0, 0.1) if reacted != 0 else -1.0
	row.worst_frame_ms = snappedf(worst_frame, 0.1)
	var error_now: String = ui.message.text if ui.message_tone == "warn" else ""
	if not error_now.is_empty() and error_now != error_before:
		row.error = error_now
	elif ui.modal.visible and ui.modal_status.visible and ui.modal_status.text != Lang.t("Отправляем…"):
		row.status = ui.modal_status.text
	var after := window_now()
	row.after = after.get("title", ui.map_name)
	if not row.reachable:
		row.result = "covered"
	elif not row.pressed:
		row.result = "not pressed"
	elif row.has("error") and empty_field:
		row.result = "asks for input"
	elif row.has("error"):
		row.result = "error"
	elif reacted == 0 or (not requested and row.reaction_ms > 1000.0):
		# Nothing within a second: a change after that is the window's own refresh (a state poll).
		row.result = "no visible answer"
	elif requested and row.request_ms > SLOW_REQUEST_MS:
		row.result = "slow request"
	elif not requested and row.reaction_ms > SLOW_REACTION_MS:
		row.result = "slow"
	else:
		row.result = "ok"
	print("AUTOPLAY_BUTTON %-9s %s › %s → %s (%s ms%s)" % [row.result, title, key, row.after, row.reaction_ms,
		", request %s ms" % row.request_ms if requested else ""])
	return row

# ------------------------------------------------------------------ layout at several window sizes

## Rendered runs: every window the crawl reached (its report's "windows": root and clicks) is opened
## again and checked at each window size of DRENOVAR_AUDIT_SIZES (default: 1920x1080 16:9,
## 2560x1080 21:9, 1680x1050 16:10, 1280x720), with a screenshot of each.
func layout_pass(report_path: String) -> void:
	var file := FileAccess.open(report_path, FileAccess.READ)
	var parsed: Variant = JSON.parse_string(file.get_as_text()) if file != null else null
	if not parsed is Dictionary or not parsed.get("windows") is Dictionary:
		ap.check(false, "the windows of an earlier crawl (%s)" % report_path)
		return
	var sizes: Array = []
	for text: String in OS.get_environment("DRENOVAR_AUDIT_SIZES").split(",", false):
		var parts := text.split("x")
		if parts.size() == 2:
			sizes.append(Vector2i(int(parts[0]), int(parts[1])))
	if sizes.is_empty():
		sizes = [Vector2i(1920, 1080), Vector2i(2560, 1080), Vector2i(1680, 1050), Vector2i(1280, 720)]
	var window := ap.get_window()
	if ui.pc_profile != null:
		ui.pc_profile.set_fullscreen(false)
	var by_root := {}
	for root: Dictionary in all_roots():
		by_root[root.name] = root
	var windows: Dictionary = parsed.windows
	var checked := 0
	for window_id: String in windows:
		var entry: Dictionary = windows[window_id]
		var title: String = entry.get("title", window_id)
		if not by_root.has(entry.root):
			continue
		window.size = sizes[0]
		await ap.seconds(0.8)
		if not await open_root(by_root[entry.root]):
			continue
		var lost := false
		for key: String in entry.path:
			var b := find_button(key)
			if b == null:
				lost = true
				break
			await click_plain(b)
			await settle()
		var win := window_now()
		if lost or win.is_empty() or win.id != window_id:
			ap.note("layout: %s not reached again" % title)
			continue
		for size: Vector2i in sizes:
			window.size = size
			await ap.seconds(1.0)
			win = window_now()
			if win.is_empty():
				break
			var canvas := ap.get_viewport().get_visible_rect().size
			await audit_layout(win, "%s @%dx%d (canvas %dx%d)" % [window_id, size.x, size.y, canvas.x, canvas.y])
		checked += 1
	window.size = sizes[0]
	ap.report["layout"] = layout
	ap.note("layout: %d windows at %d sizes, %d problems" % [checked, sizes.size(), layout.size()])
	ap.check(checked >= windows.size() * 0.8, "layout pass reached %d of %d windows" % [checked, windows.size()])
	ap.check(layout.is_empty(), "every window fits at every size: %d layout problems" % layout.size())
	await reset()

# ------------------------------------------------------------------ layout

func audit_layout(win: Dictionary, label := "") -> void:
	var title: String = win.title if label.is_empty() else label
	var key: String = win.get("id", win.title) if label.is_empty() else label
	if audited.has(key):
		return
	audited[key] = true
	var view := Rect2(Vector2.ZERO, ap.get_viewport().get_visible_rect().size).grow(1.0)
	var frame: Rect2 = (win.root as Control).get_global_rect().grow(2.0) if win.kind == "window" else view
	var texts: Array = []
	var smallest := 99
	for node in (win.root as Node).find_children("*", "Control", true, false):
		var c := node as Control
		if not c.is_visible_in_tree() or c.size.x < 1.0 or c.size.y < 1.0 or c.modulate.a < 0.05:
			continue
		var text := ""
		if c is Label:
			text = (c as Label).text
		elif c is Button:
			text = (c as Button).text
		# A caption in a transparent colour is not shown (a button that draws its own text, a toggle
		# with a separate label): only the drawn text counts.
		var textual := not text.strip_edges().is_empty() and c.get_theme_color("font_color").a > 0.05 and c.self_modulate.a > 0.05
		if not textual and not c is BaseButton:
			continue
		var rect := c.get_global_rect()
		var clip := clip_of(c)
		if clip.size != Vector2.ZERO and not clip.intersects(rect):
			continue   # scrolled out of its list
		if clip.size == Vector2.ZERO:
			if not view.encloses(rect):
				problem(title, c, "outside the screen %s" % str(rect))
			elif not frame.encloses(rect):
				problem(title, c, "outside the window %s, window %s" % [str(rect), str(frame)])
		if textual:
			texts.append([c, rect.intersection(clip) if clip.size != Vector2.ZERO else rect])
			var size: int = c.get_theme_font_size("font_size")
			smallest = mini(smallest, size)
			if size < SMALL_FONT:
				problem(title, c, "small text (%d)" % size)
			if cut_short(c, text):
				problem(title, c, "caption cut short")
	# Overlaps of what is visible: a row half scrolled out of its list is cut at the list's edge.
	for i in texts.size():
		for j in range(i + 1, texts.size()):
			var a: Control = texts[i][0]
			var b: Control = texts[j][0]
			var ra: Rect2 = texts[i][1]
			var rb: Rect2 = texts[j][1]
			if a.is_ancestor_of(b) or b.is_ancestor_of(a):
				continue
			var overlap := ra.intersection(rb)
			var smaller := minf(ra.get_area(), rb.get_area())
			# A caption beside a button: the button's rect also holds its picture and padding, so only
			# a caption mostly inside it counts.
			if (a is Label) != (b is Label):
				smaller = (ra if a is Label else rb).get_area() * 1.4
			if smaller > 0.0 and overlap.get_area() > 0.35 * smaller:
				problem(title, a, "overlaps «%s»" % label_text(b))
	if not ap.headless():
		await ap.shot("ui-" + title.validate_filename().left(48))

func label_text(c: Control) -> String:
	return str(c.get("text")).strip_edges().replace("\n", " ").left(32)

## The rect of the nearest list (ScrollContainer) holding `c`, or an empty rect.
func clip_of(c: Control) -> Rect2:
	var parent := c.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			return (parent as ScrollContainer).get_global_rect()
		parent = parent.get_parent()
	return Rect2()

func cut_short(c: Control, text: String) -> bool:
	var font: Font = c.get_theme_font("font")
	var size: int = c.get_theme_font_size("font_size")
	if font == null:
		return false
	if c is Label:
		var label := c as Label
		if label.autowrap_mode != TextServer.AUTOWRAP_OFF or (label.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and not label.clip_text):
			return false
		var shown := text.to_upper() if label.uppercase else text
		var widest := 0.0
		for line in shown.split("\n"):
			widest = maxf(widest, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
		return widest > label.size.x + 2.0
	if c is Button:
		var button := c as Button
		if button.autowrap_mode != TextServer.AUTOWRAP_OFF or (button.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and not button.clip_text):
			return false
		var room := button.size.x - 8.0
		if button.icon != null and not button.expand_icon:
			room -= button.icon.get_width() + button.get_theme_constant("h_separation")
		return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > room + 2.0
	return false

func problem(title: String, c: Control, what: String) -> void:
	var entry := {"window": title, "control": "%s %s «%s»" % [c.get_class(), str(c.name).left(24), label_text(c)], "problem": what}
	layout.append(entry)
	print("AUTOPLAY_LAYOUT %s › %s: %s" % [title, entry.control, what])

# ------------------------------------------------------------------ summary

func summarize(reached: Dictionary) -> void:
	var counts := {}
	var reactions := PackedFloat32Array()
	var requests := PackedFloat32Array()
	for row: Dictionary in rows:
		var result := str(row.get("result", ""))
		counts[result] = int(counts.get(result, 0)) + 1
		if result in ["ok", "slow", "slow request"] and float(row.get("reaction_ms", -1.0)) >= 0.0 and not row.has("request_ms"):
			reactions.append(float(row.reaction_ms))
		if row.has("request_ms"):
			requests.append(float(row.request_ms))
	ap.report["windows"] = reached
	ap.report["buttons"] = rows
	ap.report["layout"] = layout
	ap.report["buttons_summary"] = {"windows": reached.size(), "clicked": clicks, "results": counts,
		"reaction": ap.frame_stats(reactions), "request": ap.frame_stats(requests)}
	ap.note("buttons: %d windows, %d clicks: %s" % [reached.size(), clicks, str(counts)])
	ap.check(reached.size() >= 20, "the crawl reached %d windows" % reached.size())
	ap.check(int(counts.get("covered", 0)) == 0, "every button can be reached by the mouse (%d covered)" % int(counts.get("covered", 0)))
	ap.check(int(counts.get("not pressed", 0)) == 0, "every click presses its button (%d not)" % int(counts.get("not pressed", 0)))
	ap.check(int(counts.get("error", 0)) == 0, "no button ends in an error (%d)" % int(counts.get("error", 0)))
	ap.check(int(counts.get("slow", 0)) + int(counts.get("slow request", 0)) == 0,
		"every button answers within %d ms, every request within %d ms" % [SLOW_REACTION_MS, SLOW_REQUEST_MS])
	ap.check(layout.is_empty(), "every window fits: %d layout problems" % layout.size())
