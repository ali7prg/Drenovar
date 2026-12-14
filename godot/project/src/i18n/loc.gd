extends Node
## DRENOVAR languages (build 1032), autoload «Loc»: English (the default) and Russian.
##
## The texts of the code and of the game data are written in Russian (the source language). English
## comes from res://data/i18n/en.json, a table «Russian source → English» registered with the
## TranslationServer, so tr() in the code and the Controls' own automatic translation show English.
## Texts that arrive from the server (the building catalogue, errors, the forest campaign, reports)
## are translated as they arrive: localize_json() rewrites every Russian string value of a JSON answer
## (on the API worker thread, not on a frame) by the table, then by the patterns of
## res://data/i18n/en.patterns.json (a composed message: the fixed words translated, the names in it
## looked up again), then part by part (« · », «: », new lines). Object keys are never changed.
##
## The choice lives on the device (user://language.cfg). A change reloads the game scene: every
## window, caption and server text is built again in the new language. Russian shows the source
## texts as they are (no table is registered).

const LANGUAGES := ["en", "ru"]
const NAMES := {"en": "English", "ru": "Русский"}
const DEFAULT := "en"
const SETTINGS_PATH := "user://language.cfg"
const TABLE_PATH := "res://data/i18n/en.json"
const PATTERNS_PATH := "res://data/i18n/en.patterns.json"
## The story layer (build 1025: the intro, the Town Hall chapters, the quest journal) is written in
## English; its Russian comes from this table (English source → Russian), read by en().
const RU_TABLE_PATH := "res://data/i18n/ru.json"
## Separators a composed text is split on when neither the table nor a pattern knows it whole.
const SPLITS := ["\n", " · ", " — ", " | ", ": ", "; ", ", ", " / "]

static var language := DEFAULT
static var table: Dictionary = {}          # Russian source -> English
static var patterns: Array = []            # [RegEx, template]; {1} a captured part, {1t} it translated
static var missing: Dictionary = {}        # QA: Russian texts met without an English entry
static var ru_table: Dictionary = {}       # English source -> Russian (the story layer)
static var translation: Translation
static var _cyrillic: RegEx
static var _json_string: RegEx
static var _mutex := Mutex.new()
static var _ready_once := false

func _init() -> void:
	name = "Loc"
	setup()

## Loads the saved choice and the English table (once; safe to call again).
static func setup() -> void:
	if _ready_once:
		return
	_ready_once = true
	_cyrillic = RegEx.create_from_string("[\\x{0400}-\\x{04FF}]")
	# From a Cyrillic letter to the closing quote of its JSON string (escapes kept whole): one match
	# per Russian string, and the scan rejects every other position on its first character (3.5 MB of
	# game data in tens of milliseconds); the opening quote is found backwards from the letter.
	_json_string = RegEx.create_from_string("[\\x{0400}-\\x{04FF}](?:[^\"\\\\]|\\\\.)*\"")
	var saved := ConfigFile.new()
	if saved.load(SETTINGS_PATH) == OK:
		var chosen := str(saved.get_value("settings", "language", DEFAULT))
		language = chosen if chosen in LANGUAGES else DEFAULT
	var forced := OS.get_environment("DRENOVAR_LANGUAGE")
	if forced in LANGUAGES:
		language = forced
	_load_table()
	apply()

static func _load_table() -> void:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(TABLE_PATH)) if FileAccess.file_exists(TABLE_PATH) else null
	table = parsed if parsed is Dictionary else {}
	var reverse: Variant = JSON.parse_string(FileAccess.get_file_as_string(RU_TABLE_PATH)) if FileAccess.file_exists(RU_TABLE_PATH) else null
	ru_table = reverse if reverse is Dictionary else {}
	patterns.clear()
	var list: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATTERNS_PATH)) if FileAccess.file_exists(PATTERNS_PATH) else null
	if list is Array:
		for entry: Variant in list:
			if entry is Array and (entry as Array).size() == 2:
				var expression := RegEx.create_from_string("^(?:" + str(entry[0]) + ")$")
				if expression != null and expression.is_valid():
					patterns.append([expression, str(entry[1])])
				else:
					push_warning("Loc: bad pattern " + str(entry[0]))
	translation = Translation.new()
	translation.locale = "en"
	for source: String in table:
		translation.add_message(source, str(table[source]))

## Registers (English) or removes (Russian) the table and sets the TranslationServer's locale.
static func apply() -> void:
	if translation != null:
		TranslationServer.remove_translation(translation)
		if language == "en":
			TranslationServer.add_translation(translation)
	TranslationServer.set_locale(language)

static func english() -> bool:
	if not _ready_once:
		setup()
	return language == "en"

## The saved language; the game reloads its scene to show it everywhere (see v6_menu.gd).
static func choose(code: String) -> void:
	if not code in LANGUAGES:
		return
	language = code
	var saved := ConfigFile.new()
	saved.load(SETTINGS_PATH)
	saved.set_value("settings", "language", code)
	saved.save(SETTINGS_PATH)
	apply()

## A text of the code in the current language (also from static functions and worker threads).
static func t(source: String) -> String:
	if not _ready_once:
		setup()
	if language != "en" or source.is_empty():
		return source
	var found: Variant = table.get(source)
	return str(found) if found != null else source

## A text written in English (the story layer) in the current language.
static func en(source: String) -> String:
	if not _ready_once:
		setup()
	if language != "ru":
		return source
	var found: Variant = ru_table.get(source)
	return str(found) if found != null else source

## A text of the code in a given language (the language window asks in the language chosen).
static func t_for(code: String, source: String) -> String:
	if not _ready_once:
		setup()
	if code != "en":
		return source
	var found: Variant = table.get(source)
	return str(found) if found != null else source

## Any text (the server's, a composed one): the table, the patterns, then part by part.
static func text(source: String) -> String:
	if not _ready_once:
		setup()
	if language != "en" or source.is_empty():
		return source
	var found: Variant = table.get(source)
	if found != null:
		return str(found)
	if _cyrillic == null or _cyrillic.search(source) == null:
		return source
	var result := _compose(source, 0)
	if _cyrillic.search(result) != null:
		_mutex.lock()
		if missing.size() < 4000:
			missing[source] = true
		_mutex.unlock()
	return result

static func _compose(source: String, depth: int) -> String:
	var found: Variant = table.get(source)
	if found != null:
		return str(found)
	if depth > 4 or _cyrillic.search(source) == null:
		return source
	# Surrounding blanks and closing punctuation are kept as they are.
	var core := source.strip_edges()
	var tail := ""
	while core.length() > 1 and core[core.length() - 1] in ".!?…:":
		tail = core[core.length() - 1] + tail
		core = core.substr(0, core.length() - 1)
	if core != source:
		var lead := source.substr(0, source.find(core)) if source.find(core) >= 0 else ""
		var inner: Variant = table.get(core)
		if inner != null:
			return lead + str(inner) + tail + source.substr(lead.length() + core.length() + tail.length())
	for pattern: Array in patterns:
		var matched: RegExMatch = (pattern[0] as RegEx).search(source)
		if matched != null:
			return _fill(str(pattern[1]), matched, depth)
	for separator: String in SPLITS:
		if source.contains(separator):
			var parts := source.split(separator)
			var out := PackedStringArray()
			for part in parts:
				out.append(_compose(part, depth + 1))
			return separator.join(out)
	return source

static func _fill(template: String, matched: RegExMatch, depth: int) -> String:
	var out := template
	for index in range(matched.get_group_count(), 0, -1):
		var part := matched.get_string(index)
		out = out.replace("{%dt}" % index, _compose(part, depth + 1))
		out = out.replace("{%d}" % index, part)
	return out

## A JSON document with its Russian string values translated (object keys and other text untouched).
## Runs on the API worker thread for every server answer, and on the game data as it loads.
static func localize_json(document: String) -> String:
	if not _ready_once:
		setup()
	if language != "en" or _cyrillic.search(document) == null:
		return document
	var pieces := PackedStringArray()
	var at := 0
	for matched: RegExMatch in _json_string.search_all(document):
		var close := matched.get_end()          # just after the closing quote
		var open := _opening_quote(document, matched.get_start())
		if open < at:
			continue
		# A key (the next non-blank character is a colon) keeps its text.
		var after := close
		while after < document.length() and document[after] in " \t\r\n":
			after += 1
		if after < document.length() and document[after] == ":":
			continue
		var value: Variant = JSON.parse_string(document.substr(open, close - open))
		if not value is String:
			continue
		var translated := text(value)
		if translated == value:
			continue
		pieces.append(document.substr(at, open - at))
		pieces.append(JSON.stringify(translated))
		at = close
	if at == 0:
		return document
	pieces.append(document.substr(at))
	return "".join(pieces)

## The unescaped quote that opens the JSON string holding position `inside`.
static func _opening_quote(document: String, inside: int) -> int:
	var quote := document.rfind("\"", inside)
	while quote > 0:
		var slashes := 0
		while quote - 1 - slashes >= 0 and document.unicode_at(quote - 1 - slashes) == 92:
			slashes += 1
		if slashes % 2 == 0:
			return quote
		quote = document.rfind("\"", quote - 1)
	return quote

## A parsed value (Dictionary / Array / String) with its Russian strings translated (keys untouched).
static func localize(value: Variant) -> Variant:
	if language != "en":
		return value
	if value is String:
		return text(value)
	if value is Array:
		var list: Array = value
		for index in list.size():
			list[index] = localize(list[index])
		return list
	if value is Dictionary:
		var map: Dictionary = value
		for key: Variant in map.keys():
			map[key] = localize(map[key])
		return map
	return value

## A quotation in the language's marks: “…” in English, «…» in Russian.
static func quote(words: String) -> String:
	return ("“%s”" if english() else "«%s»") % words

## «%d warriors» in the current language: English one/other, Russian one/few/many.
static func plural(count: int, one: String, few: String, many: String) -> String:
	if language == "en":
		return t(one) if absi(count) == 1 else t(many)
	var n := absi(count) % 100
	if n >= 11 and n <= 14:
		return many
	match n % 10:
		1: return one
		2, 3, 4: return few
	return many
