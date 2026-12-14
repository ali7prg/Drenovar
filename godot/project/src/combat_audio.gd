extends Node3D

# Bounded spatial voice pool. Marker consumers pass an immutable event/phase key;
# duplicates, reconnect history and contacts >300ms late never replay audio.
# Build 1024: recorded sounds (assets/audio/sfx/combat, voice; CREDITS.md) on the SFX and Voice
# buses, 2–6 variations each with pitch and level variation, per-family voice limits, and
# attenuation scaled to the camera's visible area (see Sound.view_extent).
# Build 1035: every hunted creature has its own voice (assets/audio/sfx/creature/<species>/), driven by
# its own animation (creature_clip, called by landscape.present_creatures).
const LIMIT := 8
const CreatureVisuals := preload("res://src/creature_visuals.gd")
const Bank := preload("res://src/audio/sound_bank.gd")
## family -> sound stem (src/audio/sound_bank.gd)
const STEMS := {"foot": "combat/foot", "hoof": "combat/hoof", "bow": "combat/bow", "crossbow": "combat/crossbow",
	"javelin": "combat/javelin", "flesh": "combat/flesh", "armor": "combat/armor", "wood": "combat/wood", "fall": "combat/fall",
	"clash": "combat/clash", "shield": "combat/shield", "swing": "combat/swing", "arrow_hit": "combat/arrow_hit",
	"creature_hurt": "combat/creature_hurt", "creature_death": "combat/creature_death", "creature_roar": "combat/creature_roar",
	"horn": "combat/horn", "war_cry": "voice/war_cry", "soldier_hurt": "voice/soldier_hurt", "soldier_death": "voice/soldier_death",
	"chop": "city/axe", "tree_fall": "city/tree_fall", "deep_roar": "forest/roar", "howl": "forest/howl", "growl": "forest/growl"}
## The creatures' own voices: family "<species>_<role>" -> stem "creature/<species>/<role>" (registered in
## _ready for the stems the bank has).
const CREATURE_ROLES := {"tenerys": ["roar", "attack", "bite", "whoosh", "special", "hurt", "death", "fall"],
	"kamneklyk": ["roar", "attack", "impact", "whoosh", "special", "scrape", "hurt", "death", "fall"],
	"velkor": ["roar", "attack", "impact", "whoosh", "special", "hurt", "death", "fall"],
	"kornelom": ["roar", "attack", "impact", "whoosh", "roots", "special", "hurt", "death", "fall"]}
## A creature with its own voice (creatures-v2 species id): family -> family for the sounds at the creature
## (soldiers' blows on it, and the fight-opening roar). Древний Корнелом is wood: blows chop and knock.
const VOICES := {"kornelom": {"creature_roar": "kornelom_roar", "creature_hurt": "kornelom_hurt", "creature_death": "kornelom_death",
		"flesh": "chop", "clash": "wood", "fall": "kornelom_fall"},
	"tenerys": {"creature_roar": "tenerys_roar", "creature_hurt": "tenerys_hurt", "creature_death": "tenerys_death", "fall": "tenerys_fall"},
	"kamneklyk": {"creature_roar": "kamneklyk_roar", "creature_hurt": "kamneklyk_hurt", "creature_death": "kamneklyk_death",
		"fall": "kamneklyk_fall"},
	"velkor": {"creature_roar": "velkor_roar", "creature_hurt": "velkor_hurt", "creature_death": "velkor_death", "fall": "velkor_fall"}}
## Which sound role a creature's clip voices at each of its manifest events
## (assets/creatures-v2/<species>/clip_manifest.json; "begin" = the clip's first frame).
const CLIP_SOUNDS := {
	"tenerys": {"howl": {"sound": "roar"}, "attack_bite": {"windup": "attack", "contact": "bite"},
		"attack_claw": {"windup": "attack", "whoosh": "whoosh", "contact": "bite"},
		"attack_pounce": {"windup": "special", "takeoff": "whoosh", "contact": "bite"},
		"hit": {"hit": "hurt"}, "death": {"begin": "death", "ground_contact": "fall"}},
	"kamneklyk": {"roar": {"sound": "roar"}, "attack_tusk": {"windup": "attack", "contact": "impact"},
		"attack_charge": {"scrape": "scrape", "launch": "special", "contact": "impact", "brake": "scrape"},
		"attack_stomp": {"windup": "attack", "contact": "impact"},
		"hit": {"hit": "hurt"}, "death": {"begin": "death", "ground_contact": "fall"}},
	"velkor": {"roar": {"sound": "roar"}, "attack_antler_sweep": {"windup": "attack", "whoosh": "whoosh", "contact": "impact"},
		"attack_charge": {"windup": "special", "launch": "whoosh", "contact": "impact"},
		"hit": {"hit": "hurt"}, "death": {"begin": "death", "ground_contact": "fall"}},
	"kornelom": {"roar": {"sound": "roar"}, "attack_slam": {"windup": "attack", "whoosh": "whoosh", "contact": "impact"},
		"attack_roots": {"windup": "attack", "roots_tear": "roots", "shockwave": "special"},
		"hit": {"hit": "hurt"}, "death": {"begin": "death", "ground_contact": "fall"}}}
## Камнеклык's special (tusk sweep) plays the same clip as its plain strike: it opens with the charge squeal.
const SPECIAL_WINDUP := {"kamneklyk": "special"}
const ROLE_PRIORITY := {"roar": 3, "death": 3, "fall": 3, "bite": 2, "impact": 2, "special": 2, "attack": 2, "roots": 2,
	"hurt": 2, "whoosh": 1, "scrape": 1}
## Actor meta: this creature's clips voice it (consume() then leaves its death and hurt cries to the clips).
const VOICED := &"creature_voice"
var voices: Array[AudioStreamPlayer3D] = []
var samples := {}
var seen := {}
var order: Array[String] = []
var trace: Array = []
var enabled := true
var pending: Array = []    # [due msec, id, family, position, priority]: cues that wait for their moment

func _ready() -> void:
	for family in STEMS:
		samples[family] = STEMS[family]
	for species in CREATURE_ROLES:
		for role in CREATURE_ROLES[species]:
			var stem := "creature/%s/%s" % [species, role]
			if Bank.VARIANTS.has(stem):
				samples["%s_%s" % [species, role]] = stem
	for i in LIMIT:
		var voice := AudioStreamPlayer3D.new()
		voice.bus = &"SFX"
		voice.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
		voice.attenuation_filter_db = -8.0
		voice.attenuation_filter_cutoff_hz = 7000.0
		voice.panning_strength = 0.7
		add_child(voice)
		voices.append(voice)

func sound() -> Node:
	return get_node_or_null("/root/Sound")

func sample(family: String) -> AudioStream:
	var hub := sound()
	if hub == null:
		return null
	var path: String = hub.pick(samples[family])
	if path.is_empty():
		return null
	# Still on the loader thread only right after launch: then this one file is finished now.
	return hub.stream_now(path)

func cue(id: String, family: String, at: Vector3, priority: int, lateness := 0.0) -> void:
	if seen.has(id):return
	seen[id]=true;order.append(id)
	if order.size()>512:seen.erase(order.pop_front())
	if not enabled or lateness>300.0 or not samples.has(family):return
	var hub := sound()
	var stem: String = samples[family]
	var bus := "Voice" if stem.begins_with("voice/") else "SFX"
	if hub != null and not hub.audible(bus.to_lower()):return
	# A creature's own voice keeps its cooldown (Sound.MIN_GAP): a hurt cry is not repeated on every blow.
	var now := Time.get_ticks_msec() / 1000.0
	if hub != null and stem.begins_with("creature/") and now - float(hub.last_start.get(stem, -100.0)) < float(hub.MIN_GAP.get(stem, 0.0)):return
	var same := 0
	for voice in voices:
		if voice.playing and voice.get_meta("family","")==family:same+=1
	var limit := int(hub.LIMIT.get(stem,3)) if hub != null else 3
	if same>=limit and priority<3:return
	var selected: AudioStreamPlayer3D
	for voice in voices:
		if not voice.playing:selected=voice;break
	if selected==null:
		for voice in voices:
			if int(voice.get_meta("priority",0))<priority:
				selected=voice;break
	if selected==null:return
	var value := sample(family)
	if value==null:return
	var extent: float = hub.view_extent() if hub != null else 60.0
	selected.stop();selected.global_position=at;selected.stream=value
	selected.bus=StringName(bus)
	selected.attenuation_model=AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	selected.unit_size=extent*0.55;selected.max_distance=extent*3.2
	selected.volume_db=(float(hub.LEVEL.get(stem,-6.0)) if hub != null else -8.0)+randf_range(-1.5,1.0)
	selected.pitch_scale=1.0+randf_range(-0.05,0.05)
	selected.set_meta("priority",priority);selected.set_meta("family",family);selected.play()
	if hub != null:
		hub.counts[stem]=int(hub.counts.get(stem,0))+1
		if stem.begins_with("creature/"):hub.last_start[stem]=now
		if hub.DUCK.has(stem):hub.duck(hub.DUCK[stem][0],hub.DUCK[stem][1])
	trace.append({"id":id,"family":family,"priority":priority,"lateness_ms":lateness})
	if trace.size()>512:trace.pop_front()

func _process(_delta: float) -> void:
	if pending.is_empty():
		return
	var now := Time.get_ticks_msec()
	for row in pending.duplicate():
		if now >= int(row[0]):
			pending.erase(row)
			cue(row[1], row[2], row[3], row[4], float(now - int(row[0])))

## A cue at its moment `delay_s` from now (the roar of a fight-opening clip at its «sound» event).
func later(id: String, family: String, at: Vector3, priority: int, delay_s: float) -> void:
	if seen.has(id) or pending.size() >= 64:
		return
	pending.append([Time.get_ticks_msec() + int(delay_s * 1000.0), id, family, at, priority])

## The family a voiced creature uses for `family` (its own when the bank has it).
func voiced_family(voice: Dictionary, family: String) -> String:
	var own: String = voice.get(family, family)
	return own if samples.has(own) else family

## Build 1035: the creature's own animation drives its voice. landscape.present_creatures calls this every
## frame for a creatures-v2 actor driven by combat v0.1.0, with its logical clip (attack_a, attack_b, roar,
## hit_*, death), the clip time in seconds on the server's battle clock, the fight (army id) and the server
## time in ms the clip is anchored to (the strike's contact, the hit, the killing blow). Each manifest event
## the clip passes is cued once under a stable id (fight + anchor + clip + event), so a reconnect, a replay or
## a second presenter never repeats it, and an event passed more than 300 ms ago (a creature that has just
## come into view) stays silent. Nothing here changes timing, damage or server data.
func creature_clip(actor: Node3D, species: String, army_id: String, anchor_ms: float, clip: StringName, time_s: float,
		at: Vector3, special := false) -> void:
	var table: Dictionary = CLIP_SOUNDS.get(species, {})
	if table.is_empty() or army_id.is_empty() or time_s < 0.0 or is_inf(time_s) or is_nan(time_s):
		return
	var short := CreatureVisuals.short_name(species, String(clip))
	var roles: Dictionary = table.get(short, {})
	if roles.is_empty():
		return
	if actor != null and not actor.has_meta(VOICED):
		actor.set_meta(VOICED, species)
	var row := CreatureVisuals.clip_row(species, short)
	var fps := float(row.get("fps", 30.0))
	var events: Array = [{"event": "begin", "frame": 0}] + Array(row.get("events", []))
	for index in events.size():
		var event: Dictionary = events[index]
		var name := str(event.get("event", ""))
		if not roles.has(name):
			continue
		var late := (time_s - float(event.get("time", float(event.get("frame", 0)) / fps))) * 1000.0
		if late < 0.0 or late > 300.0:
			continue
		var role: String = roles[name]
		if role == "attack" and special:
			role = SPECIAL_WINDUP.get(species, role)
		var family := "%s_%s" % [species, role]
		if not samples.has(family):
			continue
		var id := "fight/%s/roar" % army_id if role == "roar" else "cv/%s/%d/%s/%s%d" % [army_id, int(anchor_ms), short, name, index]
		# Two hits in three cry out (and Sound.MIN_GAP spaces the cries): every blow is still heard (consume).
		if role == "hurt" and posmod(id.hash(), 3) == 0:
			continue
		cue(id, family, at, int(ROLE_PRIORITY.get(role, 2)), late)

## Seconds from the start of the species' roar clip to its «sound» event (0 for a creature without a voice).
func roar_delay(species: String) -> float:
	if not samples.has("%s_roar" % species):
		return 0.0
	var short := CreatureVisuals.short_name(species, "roar")
	var row := CreatureVisuals.clip_row(species, short)
	for event in row.get("events", []):
		if str(event.get("event", "")) == "sound":
			return float(event.get("time", float(event.get("frame", 0)) / float(row.get("fps", 30.0))))
	return 0.0

func consume(stage: Node3D) -> void:
	for marker in stage.combat_view.markers:
		var e: Dictionary=marker.event
		var position: Vector3=stage.target
		var actor:=stage.creatures.get_node_or_null(NodePath(str(marker.target))) as Node3D
		if actor!=null:position=actor.global_position
		var voice: Dictionary=VOICES.get(CreatureVisuals.species_of(actor),{})
		# A creature whose clips voice it (creature_clip) cries out with its hit and death clips.
		var voiced: bool=actor!=null and actor.has_meta(VOICED)
		var unit: String=str(e.get("unitId",""))
		var key: String=marker.id+"/"+marker.phase
		var roll:=posmod(key.hash(),12)
		if marker.phase=="release":
			cue(key,{"ENG-03":"bow","ENG-04":"crossbow"}.get(unit,"bow"),position,2,marker.lateness)
		elif e.kind=="soldier_attack":
			# Soldiers strike the creature: arrows land, blades clash and cut.
			var family:="arrow_hit" if unit in ["ENG-03","ENG-04"] else "flesh" if unit=="ENG-01" else "clash" if roll%3!=0 else "flesh"
			if float(e.get("creatureHP",1))<=0:
				if voiced:
					# The killing blow lands; the death clip voices the death cry and the fall.
					cue(key,voiced_family(voice,family),position,3,marker.lateness)
					continue
				cue(key,voiced_family(voice,"creature_death"),position,3,marker.lateness)
				cue(key+"/fall",voiced_family(voice,"fall"),position,3,marker.lateness)
				continue
			cue(key,voiced_family(voice,family),position,2,marker.lateness)
			if unit=="ENG-06":cue(key+"/b",voiced_family(voice,"flesh"),position,2,marker.lateness)
			if roll%4==0 and not voiced:cue(key+"/hurt",voiced_family(voice,"creature_hurt"),position,2,marker.lateness)
		else:
			# The creature strikes a soldier: shield, armour or a body.
			var member:="%s:%d"%[unit,int(e.get("index",0))]
			position=stage.army_routes.get(marker.army_id,{}).get("member_at",{}).get(member,position)
			if float(e.get("hp",1))<=0:
				cue(key,"fall",position,3,marker.lateness)
				cue(key+"/voice","soldier_death",position,3,marker.lateness)
				continue
			var family:="shield" if unit=="ENG-02" else "armor" if unit=="ENG-06" else "wood" if roll%2==0 else "flesh"
			cue(key,family,position,2,marker.lateness)
			if roll%3==0:cue(key+"/voice","soldier_hurt",position,1,marker.lateness)

## The army reaches the creature: its roar and the soldiers' war cry (once per fight). A creature with its own
## voice roars `delay_s` later, when its roar clip opens its mouth (the clip's «sound» event, roar_delay).
func fight_begins(army_id: String, at: Vector3, species := "", delay_s := 0.0) -> void:
	var roar := voiced_family(VOICES.get(species, {}), "creature_roar")
	if delay_s > 0.0:
		later("fight/%s/roar"%army_id,roar,at,3,delay_s)
	else:
		cue("fight/%s/roar"%army_id,roar,at,3)
	cue("fight/%s/cry"%army_id,"war_cry",at+Vector3(2,0,2),2)
