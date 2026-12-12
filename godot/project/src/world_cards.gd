extends RefCounted
## The world map's windows as premium cards (premium UI stage 4b, ui_premium/STAGE4B.md):
## a creature, a settlement, a free place, a march, the hunt list, the cities, the marches,
## the world directory and the map layers.
##
## Every window starts with a head card (src/kit_more.gd HeadCard: a portrait or a crest on
## an ink wash, the name, a line, a kokoshnik badge with the level), then chips (distance
## from the player's city, coordinates, rewards) and the facts; the main action (gather a
## party, attack, enter the city, confirm the move) is a primary button in the footer, as
## the march tests expect it there (modal_footer's first child).
## A march's travel time comes from the server's route quote in the march window: nothing
## here guesses it.
const Lang = preload("res://src/i18n/loc.gd")

const UiKit = preload("res://src/ui_kit.gd")
const KitMore = preload("res://src/kit_more.gd")
const CreatureVisuals = preload("res://src/creature_visuals.gd")
const ROMAN := ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI"]
const MATERIALS := {"claws":"когтей", "horns":"рогов", "fangs":"клыков", "scales":"чешуи", "antlers":"рогов", "bones":"костей",
	"armor_plates":"пластин", "heartwood":"сердцевины дуба"}

var panels
var ui
var last_open_usec := 0

func _init(owner_panels) -> void:
	panels = owner_panels
	ui = owner_panels.ui

func roman(level: int) -> String:
	return ROMAN[clampi(level, 1, 11) - 1]

## Coordinates as the map shows them.
func coordinates(position: Dictionary) -> String:
	return "%d : %d" % [roundi(float(position.get("x", 0)) + 150), roundi(float(position.get("z", 0)) + 120)]

## Distance from the player's city on the world map (map units), "" without a city.
func distance(position: Dictionary) -> String:
	for city: Dictionary in ui.state.get("world", {}).get("cities", []):
		if city.id == ui.player_id:
			var d := Vector2(float(position.get("x", 0)) - float(city.position.x), float(position.get("z", 0)) - float(city.position.z)).length()
			return Lang.t("%d от города") % roundi(d)
	return ""

func head(picture: Texture2D, title: String, subtitle: String, level := "", tint := Color("#6d7a5a")) -> KitMore.HeadCard:
	var card := KitMore.HeadCard.new()
	card.name = "WorldHead"
	card.picture = picture
	card.title = title
	card.subtitle = subtitle
	card.level = level
	card.tint = tint
	card.custom_minimum_size.y = 132
	ui.modal_body.add_child(card)
	return card

func chips(entries: Array) -> KitMore.ChipRow:
	var row := KitMore.ChipRow.new()
	row.name = "WorldChips"
	row.chips = entries.filter(func(entry): return not str(entry[1]).is_empty())
	ui.modal_body.add_child(row)
	return row

## A calm note: muted ink, or warm when it explains why an action is closed.
func note(text: String, warn := false) -> Label:
	var label: Label = UiKit.label(ui.modal_body, text, 16, UiKit.WARN if warn else UiKit.INK_MUTED)
	return label

func styled(control: Button, kind := "tertiary", height := 48.0) -> Button:
	UiKit.style_button(control, kind, 18)
	control.custom_minimum_size.y = height
	return control

## Secondary actions in a row that fills the width.
func actions() -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.name = "WorldActions"
	flow.add_theme_constant_override("h_separation", 10)
	flow.add_theme_constant_override("v_separation", 10)
	ui.modal_body.add_child(flow)
	return flow

func action(parent: Container, caption: String, callback: Callable, enabled := true, kind := "tertiary") -> Button:
	var control: Button = styled(ui.button(parent, caption, callback, enabled), kind)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.custom_minimum_size.x = 180
	return control

func creature_portrait(encounter: Dictionary) -> Texture2D:
	var species := str(encounter.get("species", encounter.spec.get("id", "velkor")))
	var portraits: Array = CreatureVisuals.entry(species).get("portraits", []) if CreatureVisuals.active(species) else []
	var path := str(portraits[clampi(int(encounter.level), 1, 3) - 1]) if portraits.size() == 3 else ""
	if not path.is_empty() and ResourceLoader.exists(path):
		return load(path)
	return ui.panel_texture("velkor%d.webp" % clampi(int(encounter.level), 1, 3))

# ------------------------------------------------------------------ creature

static func species_of(encounter: Dictionary) -> String:
	var spec: Variant = encounter.get("spec")
	return str(encounter.get("species", spec.get("id", "") if spec is Dictionary else ""))

func encounter(encounter: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	var city_hunt: bool = ui.map_name == "city"
	var spec: Dictionary = encounter.spec
	var level := int(spec.get("requiredHall", 1))
	var available: bool = encounter.status != "defeated" and int(encounter.hp) > 0
	ui.open_modal(spec.name if city_hunt else ui.encounter_title(encounter), "city_target" if city_hunt else "right",
		Lang.t("ДИКИЕ ЗЕМЛИ") if city_hunt else Lang.t("ДРЕНОВАР · ДИКИЕ ЗЕМЛИ"))
	var details: Container = ui.modal_body
	if city_hunt:
		# The live creature on the left of the city window (as before), in an ink-washed frame.
		var card := HBoxContainer.new()
		card.add_theme_constant_override("separation", 14)
		ui.modal_body.add_child(card)
		var frame := PanelContainer.new()
		frame.name = "CreatureFrame"
		frame.add_theme_stylebox_override("panel", UiKit.nine("kit_strip", Vector4(26, 14, 26, 14), Vector4(10, 10, 10, 10)))
		frame.custom_minimum_size.x = 150
		frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		card.add_child(frame)
		details = VBoxContainer.new()
		details.add_theme_constant_override("separation", 8)
		details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_child(details)
		var portrait := VBoxContainer.new()
		frame.add_child(portrait)
		var preview: Control = ui.create_unit_preview(portrait, 145)
		var species: String = encounter.get("species", spec.get("id", ""))
		if ui.data.creatureModels.has(species):
			var tier := clampi(int(encounter.level), 1, 3)
			var model: String = CreatureVisuals.model_path(species, tier, ui.data.creatureModels[species][tier - 1])
			ui.load_unit_preview.call_deferred(preview, {"preview":model, "drill":"idle", "creature":species, "level":tier}, 0.63)
		var badge: Label = UiKit.label(portrait, Lang.t("УРОВЕНЬ %s") % roman(int(encounter.level)), 15, UiKit.GOLD, UiKit.LABEL_FONT, false)
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	else:
		var where := coordinates(encounter.get("position", {}))
		head(creature_portrait(encounter), ui.encounter_title(encounter),
			Lang.t("Дикие земли · %s") % where, roman(int(encounter.level)), Color("#56624a"))
	var tiers := HBoxContainer.new()
	tiers.name = "Tiers"
	tiers.add_theme_constant_override("separation", 8)
	details.add_child(tiers)
	var tier_caption: Label = UiKit.label(tiers, Lang.t("Уровень"), 16, UiKit.INK_MUTED, UiKit.LABEL_FONT, false)
	tier_caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var encounters: Array = ui.state.get("encounters", []) if city_hunt else nearest_first(ui.state.world.encounters)
	# One button per level: this creature for its own level, the nearest lair for the others. Since
	# the world creatures (kornelom-world-v1: 12 oaks, 12 Velkors) a row of every lair (I II III I …)
	# grew wider than the screen and pushed the docked window, «Gather a squad» with it, off its edge.
	# World creatures carry their kind in spec.id (city creatures in "species"): a Velkor window
	# lists Velkors, a Rootbreaker window Rootbreakers.
	var by_level := {int(encounter.level): encounter}
	var kind := species_of(encounter)
	for other: Dictionary in encounters:
		if species_of(other) == kind and not by_level.has(int(other.level)):
			by_level[int(other.level)] = other
	var levels := by_level.keys()
	levels.sort()
	for level_key: int in levels:
		var other: Dictionary = by_level[level_key]
		var tier: Button = ui.button(tiers, roman(int(other.level)), ui.inspect_current_encounter.bind(other.id))
		tier.accessibility_name = ui.encounter_title(other)
		styled(tier, "primary" if other.id == encounter.id else "tertiary", 44)
		tier.custom_minimum_size.x = 58
	var health := KitMore.Card.new()
	health.name = "Health"
	health.icon = UiKit.tex("kit_emb_shield")
	health.icon_mode = "disc"
	health.title = Lang.t("Здоровье")
	health.bar = (float(encounter.hp) / float(maxi(1, int(spec.hp)))) if available else 0.0
	health.bar_green = true
	health.bar_text = "%d / %d" % [int(encounter.hp) if available else 0, int(spec.hp)]
	health.custom_minimum_size.y = 84
	details.add_child(health)
	var rewards: Dictionary = spec.get("rewards", {})
	var reward_chips: Array = []
	if not rewards.is_empty():
		reward_chips.append([ui.resource_icons.get("food"), Lang.t("+%d еды") % int(rewards.get("food", 0)), UiKit.GOLD])
		reward_chips.append([UiKit.tex("kit_emb_chest"), "%d %s" % [int(rewards.get("material", 0)), Lang.t(MATERIALS.get(spec.get("item", ""), "трофеев"))], UiKit.GOLD])
		reward_chips.append([UiKit.tex("kit_emb_up"), Lang.t("%d опыта") % int(spec.get("xp", 0)), UiKit.GOLD])
	if not city_hunt:
		reward_chips.append([UiKit.tex("kit_emb_march"), distance(encounter.get("position", {})), Color("#f6e2b8")])
	if not reward_chips.is_empty():
		var row := KitMore.ChipRow.new()
		row.name = "Rewards"
		row.chips = reward_chips.filter(func(entry): return not str(entry[1]).is_empty())
		details.add_child(row)
	if city_hunt:
		var dossier := VBoxContainer.new()
		var about_button: Button = styled(ui.button(details, Lang.t("О существе"), func(): dossier.visible = not dossier.visible), "tertiary", 44)
		about_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		about_button.custom_minimum_size.x = 180
		details.add_child(dossier)
		dossier.hide()
		UiKit.label(dossier, Lang.t("Мощь %d · Атака %d · Защита %d") % [int(spec.strength), int(spec.attack), int(spec.defense)], 16, UiKit.INK)
	else:
		var about := str(CreatureVisuals.entry(str(encounter.get("species", spec.get("id", "")))).get("description", ""))
		UiKit.label(details, about if not about.is_empty() else Lang.t("Рывком бьёт по передней линии. Копейщики могут принять удар, пока стрелки ведут огонь."), 16, UiKit.INK_MUTED)
	if encounter.status == "reserved":
		UiKit.label(details, Lang.t("Эту цель уже преследует другой отряд."), 16, UiKit.WARN)
	elif not available:
		if encounter.get("respawnAt", 0) > ui.server_time():
			var remaining: Label = UiKit.label(details, "", 16, UiKit.BRONZE, UiKit.LABEL_FONT)
			ui.bind_countdown(remaining, Lang.t("Возрождение через"), encounter.respawnAt)
		else:
			UiKit.label(details, Lang.t("Существо побеждено."), 16, UiKit.INK_MUTED)
	if ui.hall_level() < level:
		UiKit.label(details, Lang.t("Требуется ратуша уровня %d.") % level, 16, UiKit.WARN)
	elif ui.player_id.is_empty():
		UiKit.label(details, Lang.t("Войдите в аккаунт, чтобы отправить отряд."), 16, UiKit.WARN)
	var p: Vector3 = ui.stage.point(encounter.position)
	if available:
		for marker in ui.stage.creature_markers:
			if marker.id == encounter.id:
				p = marker.position
				break
		ui.stage.target = ui.stage.ground_point(p)
		ui.stage.zoom = minf(ui.stage.zoom, 42.0 if city_hunt else 85.0)
	ui.modal_footer.show()
	var attack: Button = ui.panel_action(ui.modal_footer, Lang.t("Атаковать") if city_hunt else Lang.t("Собрать отряд"),
		ui.compose_march.bind("city" if city_hunt else ui.world_kind(encounter), encounter.id, ui.encounter_title(encounter)),
		not ui.player_id.is_empty() and available and encounter.status == "alive" and ui.hall_level() >= level)
	attack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	attack.icon = UiKit.tex("kit_emb_sword")
	attack.expand_icon = true
	attack.add_theme_constant_override("icon_max_width", 30)
	last_open_usec = Time.get_ticks_usec() - started

## World hunts nearest to the player's town first: Древний Корнелом alone grows on 18 sites all
## over the map (server patch kornelom-world-v1). Distance to the lair (the first patrol point),
## so the order does not shift while a creature walks its patrol.
func nearest_first(encounters: Array) -> Array:
	var home := Vector2.ZERO
	var placed := false
	for city: Dictionary in ui.state.get("world", {}).get("cities", []):
		if city.id == ui.player_id and city.get("position") is Dictionary:
			home = Vector2(float(city.position.get("x", 0)), float(city.position.get("z", 0)))
			placed = true
	if not placed:
		return encounters
	var away := func(e: Dictionary) -> float:
		var patrol: Array = e.get("patrol", []) if e.get("patrol") is Array else []
		var p: Dictionary = patrol[0] if not patrol.is_empty() and patrol[0] is Dictionary else e.get("position", {})
		return home.distance_to(Vector2(float(p.get("x", 0)), float(p.get("z", 0))))
	var rows := encounters.duplicate()
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var da: float = away.call(a)
		var db: float = away.call(b)
		return da < db if not is_equal_approx(da, db) else str(a.id) < str(b.id))
	return rows

## The hunt list: a card per creature with its portrait, level, state and «Осмотреть».
func hunts(encounters: Array) -> void:
	var city_hunt: bool = ui.map_name == "city"
	for item: Dictionary in encounters:
		var status: String = {"alive":Lang.t("Доступен"), "reserved":Lang.t("Занят"), "defeated":Lang.t("Побеждён")}.get(item.status, str(item.status))
		var card := KitMore.Card.new()
		card.name = "Hunt_" + str(item.id)
		card.icon = creature_portrait(item) if not city_hunt or item.has("spec") else null
		card.icon_mode = "portrait"
		card.title = "%s · %s" % [item.spec.name, roman(int(item.level))]
		card.subtitle = status
		card.subtitle_colour = {"alive": UiKit.GOOD, "reserved": UiKit.WARN}.get(item.status, UiKit.INK_MUTED)
		card.plate = "dim" if item.status == "defeated" else "row"
		var facts: Array = []
		var rewards: Dictionary = item.spec.get("rewards", {})
		if not rewards.is_empty():
			facts.append([ui.resource_icons.get("food"), "+%d" % int(rewards.get("food", 0)), UiKit.GOOD])
			facts.append([UiKit.tex("kit_emb_up"), Lang.t("%d опыта") % int(item.spec.get("xp", 0)), UiKit.BRONZE])
		if not city_hunt:
			var away := distance(item.get("position", {}))
			if not away.is_empty():
				facts.append([UiKit.tex("kit_emb_march"), away, UiKit.INK])
		card.chips = facts
		card.custom_minimum_size.y = 100
		ui.modal_body.add_child(card)
		var open: Button = card.add_action(Lang.t("Открыть"), "secondary", Vector2(116, 46))
		open.accessibility_name = Lang.t("%s · ур. %d · %s") % [item.spec.name, int(item.level), status.to_lower()]
		open.pressed.connect(ui.inspect_current_encounter.bind(item.id))
	if encounters.is_empty():
		note(Lang.t("Здесь пока нет целей охоты."))

# ------------------------------------------------------------------ settlement

func settlement(item: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	var own: bool = item.id == ui.state.get("playerId", "")
	ui.open_modal(item.name, "right", Lang.t("ПОСЕЛЕНИЕ"))
	var crest := head(null, str(item.name), (Lang.t("Ваше поселение") if own else (Lang.t("Игрок · ") + str(item.nickname)) if item.get("nickname") is String and not str(item.nickname).is_empty() else Lang.t("Поселение")), roman(int(item.level)))
	crest.emblem = UiKit.tex("kit_emb_town" if own else "kit_emb_helm")
	crest.banner = panels.menu_view.banner_colour(str(item.id))
	var facts: Array = [[UiKit.tex("kit_emb_town"), Lang.t("Ратуша %d") % int(item.level)]]
	if item.has("wallLevel"):
		var wall := int(item.wallLevel)
		facts.append([UiKit.tex("kit_emb_wall"), (Lang.t("Стены %d") % wall) if wall > 0 else (Lang.t("Частокол") if int(item.level) >= 2 else Lang.t("Без стен"))])
	facts.append([UiKit.tex("kit_emb_aim"), coordinates(item.get("position", {}))])
	if not own:
		facts.append([UiKit.tex("kit_emb_march"), distance(item.get("position", {}))])
	chips(facts)
	if item.has("wallLevel"):
		var wall := int(item.wallLevel)
		note(Lang.t("Стены и ворота · уровень %d") % wall if wall > 0 else (Lang.t("Частокол без «Стен и ворот»") if int(item.level) >= 2 else Lang.t("Без стен")))
	var flow := actions()
	action(flow, Lang.t("Рассмотреть на карте"), ui.focus_minimap.bind(Vector2(item.position.x, item.position.z)))
	ui.modal_footer.show()
	if own:
		action(flow, Lang.t("Найти место для переселения"), ui.show_relocation)
		action(flow, Lang.t("К списку городов"), ui.show_world_cities)
		ui.panel_action(ui.modal_footer, Lang.t("Войти в город"), ui.show_scene.bind("city")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	elif item.get("pvp", false):
		var own_index: int = ui.state.world.cities.find_custom(func(city): return city.id == ui.player_id)
		var eligible: bool = own_index >= 0 and ui.state.world.cities[own_index].get("pvp", false)
		if own_index >= 0 and not eligible:
			note(Lang.t("Ваше поселение · ") + str(ui.state.world.cities[own_index].get("pvpReason", Lang.t("PvP закрыто"))), true)
		action(flow, Lang.t("К списку городов"), ui.show_world_cities)
		var march: Button = ui.panel_action(ui.modal_footer, Lang.t("Собрать отряд"), ui.compose_march.bind("pvp", item.id, item.name), eligible)
		march.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		march.icon = UiKit.tex("kit_emb_sword")
		march.expand_icon = true
		march.add_theme_constant_override("icon_max_width", 30)
	else:
		if item.get("pvpReason") is String:
			note(str(item.pvpReason))
		ui.modal_footer.hide()
		action(flow, Lang.t("К списку городов"), ui.show_world_cities)
	last_open_usec = Time.get_ticks_usec() - started

func cities() -> void:
	ui.open_modal(Lang.t("Города"), "right", Lang.t("ДРЕНОВАР · КАРТА МИРА"))
	for city: Dictionary in ui.state.world.cities:
		var own: bool = city.id == ui.player_id
		var card := KitMore.Card.new()
		card.name = "City_" + str(city.id)
		card.icon = UiKit.tex("kit_emb_town" if own else "kit_emb_helm")
		card.icon_mode = "disc"
		card.icon_tint = Color.WHITE
		card.title = str(city.name)
		card.subtitle = Lang.t("Ваш город") if own else (Lang.t("Игрок · ") + str(city.nickname) if city.get("nickname") is String and not str(city.nickname).is_empty() else Lang.t("Поселение"))
		card.subtitle_colour = UiKit.BRONZE if own else UiKit.INK_MUTED
		card.plate = "gold" if own else "row"
		card.chips = [[UiKit.tex("kit_emb_town"), Lang.t("Ратуша %d") % int(city.level), UiKit.INK]]
		if not own:
			var away := distance(city.get("position", {}))
			if not away.is_empty():
				card.chips.append([UiKit.tex("kit_emb_march"), away, UiKit.INK])
		card.custom_minimum_size.y = 100
		ui.modal_body.add_child(card)
		var open: Button = card.add_action(Lang.t("Открыть"), "secondary", Vector2(116, 46))
		open.accessibility_name = Lang.t("%s · ур. %d%s") % [city.name, int(city.level), Lang.t(" · ваш город") if own else ""]
		open.pressed.connect(ui.inspect_settlement.bind(city))
	if ui.state.world.cities.is_empty():
		note(Lang.t("На карте пока нет серверных поселений."))
	back_to_world()

func back_to_world() -> void:
	ui.modal_footer.show()
	styled(ui.button(ui.modal_footer, Lang.t("К общему миру"), ui.show_world_directory), "tertiary", 50).size_flags_horizontal = Control.SIZE_EXPAND_FILL

# ------------------------------------------------------------------ marches

func army(army: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	ui.open_modal(str(army.get("name", Lang.t("Поход"))), "right", Lang.t("ПОХОД"))
	var status: String = {"outbound":Lang.t("В пути"), "fighting":Lang.t("В бою"), "returning":Lang.t("Возвращается")}.get(army.status, str(army.status))
	var units: Dictionary = army.get("returnUnits", army.units) if army.status == "returning" else army.units
	var faces: Array = []
	var counts: Array = []
	var total := 0
	for id: String in units:
		if int(units[id]) <= 0:
			continue
		total += int(units[id])
		var face: Texture2D = ui.unit_portrait(id, true)
		if face != null and faces.size() < 3:
			faces.append(face)
		counts.append([face, "%s × %d" % [ui.unit_for_id(id).get("name", id), int(units[id])], UiKit.INK, ui.unit_portrait(id)])
	var top := head(null, str(army.get("name", Lang.t("Поход"))), Lang.t("%s · %d воинов") % [status, total], "", Color("#5a4a3a"))
	top.pictures = faces
	if faces.is_empty():
		top.emblem = UiKit.tex("kit_emb_march")
	for entry: Array in counts:
		var row := KitMore.Card.new()
		row.icon = entry[3] if entry[3] != null else entry[0]
		row.icon_mode = "figure"
		row.title = entry[1]
		row.custom_minimum_size.y = 84
		ui.modal_body.add_child(row)
	var finish: Variant = ui.march_finish(army)
	if finish != null:
		ui.countdown(Lang.t("До следующей фазы"), float(finish))
	var flow := actions()
	action(flow, Lang.t("Следить за отрядом"), ui.focus_army.bind(army))
	if finish != null and army.status in ["outbound", "returning"] and army.get("owner", ui.player_id) == ui.player_id and not ui.player_id.is_empty():
		action(flow, Lang.t("Ускорить марш"), ui.show_march_speedups.bind(army), true, "secondary")
	if ui.map_name == "city" and army.status == "outbound" and not ui.player_id.is_empty():
		action(flow, Lang.t("Отозвать отряд"), ui.command.bind({"kind":"recall", "armyId":army.id}), true, "danger")
	last_open_usec = Time.get_ticks_usec() - started

func marches() -> void:
	ui.open_modal(Lang.t("Походы"), "right", Lang.t("ДРЕНОВАР · КАРТА МИРА"))
	var any := false
	for march: Dictionary in ui.state.world.armies:
		if march.status == "returned":
			continue
		any = true
		var card := KitMore.Card.new()
		card.icon = UiKit.tex("kit_emb_march")
		card.icon_mode = "disc"
		card.title = str(march.get("name", Lang.t("Поход")))
		card.subtitle = {"outbound":Lang.t("В пути"), "fighting":Lang.t("В бою"), "returning":Lang.t("Возвращается")}.get(march.status, str(march.status))
		card.custom_minimum_size.y = 84
		ui.modal_body.add_child(card)
		var open: Button = card.add_action(Lang.t("Открыть"), "secondary", Vector2(116, 46))
		open.accessibility_name = str(march.get("name", Lang.t("Поход")))
		open.pressed.connect(ui.inspect_army.bind(march))
	if not any:
		note(Lang.t("На карте сейчас нет активных походов."))
	back_to_world()

# ------------------------------------------------------------------ directory

func directory() -> void:
	ui.open_modal(Lang.t("Общий мир"), "right", Lang.t("ДРЕНОВАР · КАРТА МИРА"))
	var own_city: bool = ui.state.world.cities.any(func(city): return city.id == ui.player_id)
	var reason: String = ui.state.world.get("relocationReason", "")
	var grid := GridContainer.new()
	grid.name = "WorldTiles"
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	grid.theme = KitMore.drawn_buttons_theme()
	ui.modal_body.add_child(grid)
	var armies: int = ui.state.world.armies.filter(func(a): return a.status != "returned").size()
	var alive: int = ui.state.world.encounters.filter(func(e): return e.status == "alive").size()
	for entry: Array in [[Lang.t("Мой город"), "kit_emb_town", ui.focus_own_city, own_city, ""],
			[Lang.t("Переселить город"), "kit_emb_move", ui.show_relocation, not ui.player_id.is_empty() and reason.is_empty(), ""],
			[Lang.t("Города"), "kit_emb_helm", ui.show_world_cities, true, str(ui.state.world.cities.size())],
			[Lang.t("Цели охоты"), "kit_emb_sword", ui.show_world_hunt, true, str(alive) if alive > 0 else ""],
			[Lang.t("Походы"), "kit_emb_march", ui.show_world_marches, true, str(armies) if armies > 0 else ""],
			[Lang.t("Окружение мира"), "kit_emb_tree", ui.show_environment_catalog, true, ""]]:
		var tile := KitMore.MenuTile.new().setup(entry[0], entry[1], "", entry[4], "bronze")
		tile.name = "World_" + str(entry[1]).trim_prefix("kit_emb_")
		tile.custom_minimum_size = Vector2(0, 104)
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tile.disabled = not entry[3]
		tile.pressed.connect(entry[2])
		grid.add_child(tile)
	if not reason.is_empty():
		note(reason, true)

## «Слои мира»: two premium switches on cards and the map's shortcuts.
func map_options() -> void:
	ui.open_modal(Lang.t("Слои мира"), "right", Lang.t("КАРТА МИРА"))
	for resources: bool in [true, false]:
		var card := KitMore.Card.new()
		card.icon = UiKit.tex("kit_emb_sheaf" if resources else "kit_emb_tree")
		card.icon_mode = "disc"
		card.title = Lang.t("Месторождения и угодья") if resources else Lang.t("Мелкие детали")
		card.subtitle = Lang.t("Где добывать камень, железо и еду") if resources else Lang.t("Кусты, камни и травы на карте")
		card.custom_minimum_size.y = 84
		ui.modal_body.add_child(card)
		var toggle := CheckButton.new()
		toggle.text = card.title
		toggle.name = "LayerResources" if resources else "LayerDetails"
		# The switch alone on the card (its caption is the card's title).
		toggle.add_theme_color_override("font_color", Color.TRANSPARENT)
		toggle.add_theme_color_override("font_pressed_color", Color.TRANSPARENT)
		toggle.add_theme_color_override("font_hover_color", Color.TRANSPARENT)
		toggle.add_theme_color_override("font_hover_pressed_color", Color.TRANSPARENT)
		toggle.add_theme_color_override("font_focus_color", Color.TRANSPARENT)
		toggle.add_theme_font_size_override("font_size", 1)
		toggle.button_pressed = ui.stage.resource_layer if resources else ui.stage.detail_layer
		toggle.toggled.connect(func(_enabled): ui.stage.toggle_scenery_layer(resources))
		card.add_child(toggle)
		toggle.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
		toggle.offset_left = -96
		toggle.offset_right = -18
		toggle.offset_top = -24
		toggle.offset_bottom = 24
	var flow := actions()
	action(flow, Lang.t("Найти своё поселение"), ui.focus_own_city)
	action(flow, Lang.t("Окружение мира"), ui.show_environment_catalog)

# ------------------------------------------------------------------ relocation

func world_plot(item: Dictionary) -> void:
	ui.open_modal(Lang.t("Свободное место"), "right", Lang.t("ПЕРЕСЕЛЕНИЕ"))
	var current: String = ui.state.city.get("worldSlotId", "")
	if not current.begins_with("slot-") or not current.trim_prefix("slot-").is_valid_int():
		return
	var reason: String = ui.state.world.get("relocationReason", "")
	var top := head(null, Lang.t("Свободное место"), Lang.t("Сюда можно перенести поселение"), "", Color("#3f6a4a"))
	top.emblem = UiKit.tex("kit_emb_move")
	top.banner = Color("#2f6b3a")
	if not reason.is_empty():
		note(reason, true)
		return
	var spot := {"x": item.get("x", 0), "z": item.get("z", 0)}
	chips([[UiKit.tex("kit_emb_aim"), coordinates(spot)], [UiKit.tex("kit_emb_march"), distance(spot)]])
	var order := {"kind":"relocateCity","slot":int(str(item.slot).trim_prefix("slot-")),"fromSlot":int(current.trim_prefix("slot-"))}
	var occupied: bool = ui.state.world.cities.any(func(city): return city.slot == item.slot)
	if occupied:
		note(Lang.t("Это место уже занято. Выберите другое."), true)
	var flow := actions()
	action(flow, Lang.t("Выбрать другое место"), ui.show_relocation)
	ui.modal_footer.show()
	ui.panel_action(ui.modal_footer, Lang.t("Подтвердить переселение"), ui.command.bind(order, ui.focus_own_city),
		not ui.player_id.is_empty() and not occupied).size_flags_horizontal = Control.SIZE_EXPAND_FILL

func relocation_list() -> void:
	ui.open_modal(Lang.t("Переселение"), "right", Lang.t("СВОБОДНЫЕ МЕСТА"))
	var origin: Vector3 = ui.stage.target
	for city: Dictionary in ui.state.world.cities:
		if city.id == ui.player_id:
			origin = ui.stage.point(city.position)
			break
	var sites: Array = ui.stage.empty_plots.duplicate()
	sites.sort_custom(func(a, b): return origin.distance_squared_to(a.position) < origin.distance_squared_to(b.position))
	if sites.is_empty():
		note(Lang.t("Свободных мест пока нет."))
	for site in sites:
		var card := KitMore.Card.new()
		card.icon = UiKit.tex("kit_emb_move")
		card.icon_mode = "disc"
		card.title = "%d : %d" % [roundi(site.position.x + 150), roundi(site.position.z + 120)]
		card.subtitle = Lang.t("%d от города") % roundi(Vector2(site.position.x - origin.x, site.position.z - origin.z).length())
		card.custom_minimum_size.y = 76
		ui.modal_body.add_child(card)
		var pick: Button = card.add_action(Lang.t("Выбрать"), "secondary", Vector2(130, 44))
		pick.accessibility_name = card.title
		pick.pressed.connect(func():
			ui.stage.target = site.position
			ui.stage.zoom = 85.0
			ui.inspect_world_plot(site.item))
