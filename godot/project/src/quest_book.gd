extends RefCounted
## The starter quests (build 1034, server quests-1034): titles, hints and icons in the player's
## language, and which quests the settlement screen shows. The server owns the list
## (state.v6.starter: id, title, reward, ready, claimed and, since quests-1034, claimable, kind,
## building, level, have, need, hall, chapter, go) and credits every reward
## ({kind: "starter71", objectiveId}). A 1033 server sends five goals that are claimed in order:
## its rows carry no «claimable», and only the first unclaimed finished goal is offered.
##
## Every quest teaches one thing: its hint says what to tap and why it helps.

const Lang = preload("res://src/i18n/loc.gd")
const UiKit = preload("res://src/ui_kit.gd")
const YardRule = preload("res://src/trees/yard_rule.gd")

## id: [title, hint, emblem]
const TEXT := {
	"wood": ["Посетите лагерь лесорубов", "Нажмите на лагерь лесорубов в поселении и выберите «Посетить лагерь». Лагерь даёт древесину каждый час.", "kit_emb_tree"],
	"tree": ["Срубите дерево", "Нажмите на дерево у края поселения — строитель срубит его, и вы получите древесину.", "kit_emb_tree"],
	"train": ["Обучите воинов", "Откройте казармы пехоты, выберите отряд и нажмите «Обучить». Воины охотятся и защищают поселение.", "kit_emb_inf"],
	"speed": ["Примените ускорение", "Ускорения сокращают стройку и обучение. Откройте очередь работ и нажмите «Ускорить».", "kit_emb_speed"],
	"army15": ["Соберите 15 воинов", "Обучайте отряды в казармах, пока в армии не будет 15 воинов.", "kit_emb_helm"],
	"hall": ["Улучшите ратушу до II", "Ратуша открывает новые здания и увеличивает склады. Откройте её и нажмите «Улучшить».", "kit_emb_town"],
	"build": ["Постройте каменоломню", "Камень нужен для старших зданий. Нажмите «Строить», выберите каменоломню и светящийся участок.", "kit_emb_craft"],
	"warehouse": ["Постройте склад", "Склад вмещает больше дерева, камня, железа и монет — запасы не пропадут.", "kit_emb_chest"],
	"granary": ["Постройте амбар", "Амбар вмещает больше еды для поселения и армии.", "kit_emb_sheaf"],
	"farm2": ["Улучшите ферму до II", "Ферма кормит жителей и воинов. Чем выше уровень, тем больше еды в час.", "kit_emb_sheaf"],
	"lumber2": ["Улучшите лагерь лесорубов до II", "Больше древесины каждый час: откройте лагерь лесорубов и нажмите «Улучшить».", "kit_emb_tree"],
	"hunt": ["Победите Тенериса", "Нажмите «Цели охоты», выберите Тенериса рядом с поселением и отправьте отряд. За победу — еда и трофеи.", "kit_emb_sword"],
	"house": ["Постройте жилой дом", "Жилой дом даёт новых работников: им нужны лагерь, ферма и шахты.", "kit_emb_town"],
	"market": ["Постройте рынок", "Рынок приносит монеты и меняет лишние ресурсы на нужные.", "kit_emb_trade"],
	"well": ["Постройте колодец", "Колодец поливает поля: фермы дают больше еды.", "kit_emb_sheaf"],
	"barracks2": ["Улучшите казармы пехоты до II", "Казармы второго уровня открывают новых воинов.", "kit_emb_inf"],
	"army40": ["Соберите 40 воинов", "Большая армия побеждает сильных зверей и защищает поселение. Обучайте отряды в казармах.", "kit_emb_helm"],
	"hall3": ["Улучшите ратушу до III", "В окне ратуши видно, какие здания нужны для улучшения. Ратуша III открывает железо и оборону.", "kit_emb_town"],
	"mine": ["Постройте железную шахту", "Железо нужно для сильных воинов и старших зданий.", "kit_emb_craft"],
	"watch": ["Постройте сторожевую башню", "Башня заранее предупреждает о нападении и усиливает защиту.", "kit_emb_shield"],
	"infirmary": ["Постройте лазарет", "Лазарет лечит раненых после боя — воины возвращаются в строй.", "kit_emb_heal"],
	"smith": ["Постройте кузницу", "Кузница усиливает атаку и защиту всех воинов.", "kit_emb_sword"],
	"warehouse2": ["Улучшите склад до II", "Больше места для запасов: старшие здания стоят дороже.", "kit_emb_chest"],
	"granary2": ["Улучшите амбар до II", "Больше места для еды: большой армии нужно много припасов.", "kit_emb_sheaf"],
	"house2": ["Улучшите жилой дом до II", "Ещё работники для новых зданий.", "kit_emb_town"],
	"sawmill": ["Постройте лесопилку", "Лесопилка увеличивает добычу древесины.", "kit_emb_tree"],
	"quarry3": ["Улучшите каменоломню до III", "Больше камня каждый час — он нужен для стен и ратуши.", "kit_emb_craft"],
	"barracks3": ["Улучшите казармы пехоты до III", "Казармы III открывают сильную пехоту и конюшню.", "kit_emb_inf"],
	"army100": ["Соберите 100 воинов", "Обучайте отряды, пока в армии не будет 100 воинов.", "kit_emb_helm"],
	"hall4": ["Улучшите ратушу до IV", "Ратуша IV даёт второго строителя, стены и стрельбище.", "kit_emb_town"],
	"walls": ["Постройте стены и ворота", "Стены защищают поселение от набегов. Повреждённые стены можно чинить.", "kit_emb_wall"],
	"archery": ["Постройте стрельбище", "На стрельбище обучают лучников — они бьют издалека.", "kit_emb_bow"],
	"house3": ["Улучшите жилой дом до III", "Больше работников для шахт и мастерских.", "kit_emb_town"],
	"mine3": ["Улучшите железную шахту до III", "Больше железа для ратуши V и сильных войск.", "kit_emb_craft"],
	"lumber4": ["Улучшите лагерь лесорубов до IV", "Ратуша V требует много древесины — запаситесь заранее.", "kit_emb_tree"],
	"quarry4": ["Улучшите каменоломню до IV", "Для ратуши V нужно много камня.", "kit_emb_craft"],
	"farm4": ["Улучшите ферму до IV", "Больше еды для большой армии.", "kit_emb_sheaf"],
	"warehouse4": ["Улучшите склад до IV", "Ратуша V стоит больше, чем вмещает маленький склад.", "kit_emb_chest"],
	"granary4": ["Улучшите амбар до IV", "Амбар IV нужен для ратуши V.", "kit_emb_sheaf"],
	"army250": ["Соберите 250 воинов", "Сильная армия — основа великого поселения.", "kit_emb_helm"],
	"hall5": ["Улучшите ратушу до V", "Главная цель: ратуша V открывает конюшню, академию и осадные машины.", "kit_emb_town"],
	"stable": ["Постройте конюшню", "В конюшне обучают всадников — самые быстрые отряды.", "kit_emb_horse"],
	"academy": ["Постройте военную академию", "Академия изучает улучшения для армии.", "kit_emb_book"],
	"siege": ["Постройте осадную мастерскую", "Мастерская строит тараны для штурма укреплений.", "kit_emb_ram"],
	"army500": ["Соберите 500 воинов", "Армия великого поселения. Обучайте отряды во всех казармах.", "kit_emb_helm"],
}

const CHAPTERS := ["Обустройство", "Растущее поселение", "Железо и оборона", "Стены и лучники", "Великое поселение"]
const ROMAN := ["I", "II", "III", "IV", "V"]
const RESOURCES := ["wood", "food", "stone", "iron", "coins"]

static func title(step: Dictionary) -> String:
	var id := str(step.get("id", ""))
	if TEXT.has(id):
		return Lang.t(TEXT[id][0])
	return Lang.t(str(step.get("title", id)))

static func hint(step: Dictionary) -> String:
	var id := str(step.get("id", ""))
	return Lang.t(TEXT[id][1]) if TEXT.has(id) else ""

static func emblem(step: Dictionary) -> Texture2D:
	var id := str(step.get("id", ""))
	return UiKit.tex(TEXT[id][2] if TEXT.has(id) else "kit_emb_award")

static func chapter_name(chapter: int) -> String:
	return Lang.t(CHAPTERS[clampi(chapter, 1, 5) - 1])

static func hall_of(state: Dictionary) -> int:
	var v6: Variant = state.get("v6")
	if v6 is Dictionary:
		for building: Dictionary in v6.get("buildings", []):
			if str(building.get("type", "")) == "B01":
				return int(building.get("level", 1))
	return 1

## The quest list with «claimable» and «locked» settled for any server. new_server: rows carry
## «claimable» (quests-1034); otherwise only the first unclaimed finished goal is claimable.
static func steps_of(state: Dictionary) -> Array:
	var v6: Variant = state.get("v6")
	if not v6 is Dictionary:
		return []
	var source: Variant = v6.get("starter")
	if not source is Array:
		return []
	var hall := hall_of(state)
	var out: Array = []
	var first_open := true
	for index in (source as Array).size():
		var raw: Variant = source[index]
		if not raw is Dictionary:
			continue
		var step: Dictionary = (raw as Dictionary).duplicate()
		var claimed := bool(step.get("claimed", false))
		var ready := bool(step.get("ready", false))
		if not step.has("claimable"):
			step.claimable = ready and not claimed and first_open
		if not claimed:
			first_open = false
		step.locked = not claimed and not ready and int(step.get("hall", 1)) > hall
		step.index = index
		if not step.has("chapter"):
			step.chapter = 1
		out.append(step)
	return out

## The quests the settlement screen shows: finished ones waiting for their reward first, then
## the next open ones in order, then what opens with the next Town Hall.
static func shown(steps: Array, count := 3) -> Array:
	var ready: Array = []
	var open: Array = []
	var locked: Array = []
	for step: Dictionary in steps:
		if step.get("claimed", false):
			continue
		if step.get("claimable", false):
			ready.append(step)
		elif step.get("locked", false):
			locked.append(step)
		else:
			open.append(step)
	return (ready + open + locked).slice(0, count)

static func claimed_count(steps: Array) -> int:
	return steps.filter(func(s): return s.get("claimed", false)).size()

static func claimable_count(steps: Array) -> int:
	return steps.filter(func(s): return s.get("claimable", false)).size()

## «1 / 2», «12 / 15» under a quest (or empty for a yes/no goal).
static func progress_text(step: Dictionary) -> String:
	var need := int(step.get("need", 1))
	if need <= 1:
		return ""
	return "%d / %d" % [mini(int(step.get("have", 0)), need), need]

static func progress_ratio(step: Dictionary) -> float:
	if step.get("ready", false) or step.get("claimed", false):
		return 1.0
	var need := maxi(1, int(step.get("need", 1)))
	return clampf(float(step.get("have", 0)) / need, 0.0, 1.0)

static func locked_line(step: Dictionary) -> String:
	return Lang.t("Откроется с ратушей %s") % ROMAN[clampi(int(step.get("hall", 1)), 1, 5) - 1]

## Go: the place where the quest is done (the building window, the placement of a new
## building on its glowing plots, the barracks, the hunt, the queues or a tree).
static func go(ui: Node, step: Dictionary) -> void:
	var panels: Variant = ui.get("v6_panels")
	if step.get("locked", false):
		ui.message.text = locked_line(step) + " · " + title(step)
		if panels != null:
			panels.inspect("B01")
		return
	var target := str(step.get("go", ""))
	var kind := str(step.get("kind", ""))
	var id := str(step.get("id", ""))
	# 1033 servers send no «go»: the five First Steps know their place.
	if target.is_empty():
		target = {"wood": "B06", "train": "B11", "hall": "B01", "build": "build:B07", "hunt": "hunt"}.get(id, "")
	if target.begins_with("build:"):
		target = target.trim_prefix("build:")
		kind = "building"
	ui.message.text = hint(step)
	match target:
		"tree":
			ui.close_modal()
			# felling-1035: from Town Hall III no tree is felled (the server counts the goal as done): no pointer to a tree
			if not YardRule.felling_open(ui.state.city, ui.data):
				ui.message.text = Lang.t("С ратуши III деревья больше не рубят.")
			return
		"hunt":
			ui.show_city_hunt()
			return
		"queues":
			if panels != null:
				panels.queues()
			return
		"":
			return
	if panels == null:
		return
	if target == "B11" and kind in ["trained", "army"]:
		panels.services("B11")
		return
	if kind == "building" and int(panels.building(target).get("level", 0)) == 0:
		# A new building: straight to its glowing plots when it can be built now.
		if await panels.load_catalogue() and panels.build.card_state(target).get("state", "") in ["build", "short"]:
			panels.build.begin_placement(target)
			return
	panels.inspect(target)
