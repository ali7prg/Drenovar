extends "qa_settlement_views.gd"
## From the repository root, with an isolated user directory, run both ru and en:
## DRENOVAR_LANGUAGE=ru DRENOVAR_PC=1 godot --headless --fixed-fps 30 --path godot/project \
##   -s "$PWD/godot/tools/qa_settlement_hud.gd"
## Uses the standard offline settlement projections with the actual game and HUD loops running.

const Area = preload("res://src/safe_area.gd")
var checks := 0
var failures := 0
var hud

func verify(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func inspect(tag: String, values: Dictionary, exact := true) -> void:
	var row: Rect2 = hud.bar.get_global_rect()
	var plate: Rect2 = hud.reward_strip.get_global_rect()
	var gap: float = hud.nav_left_edge() - row.end.x
	verify(hud.bar.is_visible_in_tree() and hud.reward_strip.is_visible_in_tree(), tag + " missing reward strip")
	verify(gap >= 11.5, tag + " navigation gap " + str(gap))
	verify(row.size.y == 84 and row.end.y <= root.get_visible_rect().size.y - Area.bottom(8), tag + " bar height")
	verify(row.position.x >= Area.left(52), tag + " left safe area")
	for button in game.nav_buttons.values():
		if button.is_visible_in_tree():
			verify(not row.intersects(button.get_global_rect()), tag + " overlaps navigation " + button.symbol)
	var right := row.position.x
	for part in [hud.task_card, hud.reward_strip, hud.route_button, hud.squad_button, hud.continue_button]:
		var box: Rect2 = part.get_global_rect()
		verify(row.encloses(box) and box.position.x >= right, tag + " bad position " + part.name)
		right = box.end.x
	verify(plate.encloses(hud.reward_caption.get_global_rect()) and hud.reward_caption.is_visible_in_tree(),
			tag + " hidden reward caption")
	var previous := plate.position.x
	for key in hud.STRIP_ORDER:
		var label: Label = hud.reward_amounts[key]
		var value := int(values.get(key, 0))
		var full: String = "+" + game.forest_game.content.format_amount(value) if value > 0 else "—"
		var rect := label.get_global_rect()
		verify(label.is_visible_in_tree() and plate.encloses(rect) and rect.position.x >= previous, tag + " label " + key)
		verify(rect.size.x >= label.get_combined_minimum_size().x, tag + " clipped number " + key)
		verify(label.text == full if exact else label.text == full or label.text == "+" + hud.UiKit.compact(value),
				tag + " incorrect reward " + key + " " + label.text)
		if value > 0:
			verify(label.accessibility_name == full and hud.reward_strip.tooltip_text.contains(full), tag + " inaccessible " + key)
		previous = rect.end.x
	print("ROW ", tag, " physical=", root.size, " logical=", root.get_visible_rect().size,
			" title=", hud.task_title.text, " width=", row.size.x, " gap=", gap, " wood=", hud.reward_amounts.wood.text)

func exercise() -> void:
	var old_area: Vector4 = Area.override
	root.size = Vector2i(1600, 900)
	prepare(5)
	overview(5)
	await settle_projection()
	enable_live()
	hud = game.forest_game.hud
	var content = game.forest_game.content
	var reward: Dictionary = content.final_reward()
	await frames(8)
	verify(hud.task_title.text == content.campaign.boss.displayName, "Expected the final campaign task")
	inspect("V", reward)
	show_ui(false)
	await frames(3)
	verify(not hud.bar.is_visible_in_tree(), "HUD still visible")
	show_ui(true)
	await frames(2)
	inspect("show", reward)
	for resolution in [Vector2i(1366, 630), Vector2i(2080, 770), Vector2i(1600, 900)]:
		root.size = resolution
		await frames(4)
		inspect("resize", reward)
	# Click the number itself. Caption and icon children must pass the click through.
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		event.position = hud.reward_amounts.wood.get_global_rect().get_center()
		root.push_input(event, true)
	await frames(3)
	verify(game.modal.visible and game.modal_title.text == content.text("hud.rewards"), "Reward click missed ledger")
	game.close_modal()
	await frames(4)
	inspect("ledger-closed", reward)
	# Simulated iPhone landscape insets on the standard 1366-unit canvas.
	root.size = Vector2i(1366, 630)
	Area.override = Vector4(76, 0, 76, 34)
	game.refresh_safe_area()
	await frames(4)
	inspect("insets", reward, false)
	var large := {"wood":123456789, "food":100000000, "iron":50000000, "stone":75000000, "coins":9999999}
	hud.set_reward(content.text("hud.rewardFor"), large)
	await frames(4)
	inspect("long", large, false)
	Area.override = Vector4(92, 0, 92, 34)
	game.refresh_safe_area()
	await frames(4)
	for key in large:
		large[key] = 987654321
	hud.set_task(hud.task_title.text, 0, 5)
	hud.set_reward(content.text("hud.rewardFor"), large)
	await frames(4)
	inspect("five-long", large, false)
	Area.override = old_area
	game.refresh_safe_area()
	game.forest_game.apply_guide(game.forest_game.guide())
	await frames(4)
	inspect("restore", reward)
	for level in [3, 4, 1]:
		prepare(level)
		overview(level)
		await settle_projection()
		await frames(8)
		if level == 1:
			verify(not hud.bar.is_visible_in_tree(), "Locked campaign appeared")
		else:
			inspect("level_%d" % level, reward if level == 4 else content.prologue_reward())
	print("QA_SETTLEMENT_HUD checks=", checks, " failures=", failures)
	result_code = 0 if failures == 0 else 1
