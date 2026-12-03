#!/usr/bin/env python3
"""Writes the trailer's edit list (edl.json).

Clips are frame ranges of the recorded takes. The music fixes two points of the timeline: the
click on «March» (the battle theme enters) and the end card (its final chord), 16.48 s apart;
two filler clips (the drill yard before the hunt, the last wide look before the end card) take
up the slack so both land on the frame. The narrator's lines are placed against the clips they
describe, and their subtitle cues follow from the words' own times (voice.json).

  make_edl.py <takes-dir> <voice-dir> <out edl.json>
"""
import json, os, sys

FPS = 30
TAKES, VOICE, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
MUSIC = os.path.join(REPO, "godot/project/assets/audio/music")
BATTLE_SOURCE = os.environ.get("COMMODUS_SOURCE", "/opt/drenovar-cap/music/commodus_src.mp3")   # the track as published (its ending is not in the game's loop)

meta = {}
for name in sorted(os.listdir(TAKES)):
    path = os.path.join(TAKES, name, "takes.json")
    if os.path.exists(path):
        meta[name] = json.load(open(path))
take = lambda src, name, edge: next(t for t in meta[src]["takes"] if t["name"] == name)[edge]
mark = lambda src, label: next(m for m in meta[src]["marks"] if m["label"] == label)["frame"]

HIT = 52.0                    # the end card
ENTRY = HIT - 16.48           # the click on «March»
march_click = mark("hunt", "march_sent")
victory = mark("kill", "victory_opens")
map_click = mark("world", "map_pressed")
city_click = mark("worldcity", "city_pressed")
beast = take("open", "open_beast", "from")

clips = [
    # the forest: the canopy opens on the beast, the squad reaches it
    {"name": "reveal", "src": "open", "from": beast + 52, "to": beast + 75},
    {"name": "clash", "src": "open", "from": beast + 126, "to": beast + 179},
    {"name": "clash_whip", "src": "open", "from": beast + 180, "to": beast + 187, "zoom": [[0.5, 0.5, 1.0], [0.5, 0.36, 1.3]], "ease": "in"},
    {"name": "settlement", "src": "tree", "from": take("tree", "settlement", "from"), "to": take("tree", "settlement", "to"), "dissolve": 6},
    # the first tree
    {"name": "tree_click", "src": "tree2", "from": 96, "to": 190},
    {"name": "chop_close", "src": "tree2", "from": 262, "to": 321, "zoom": [[0.665, 0.50, 1.6], [0.665, 0.50, 1.72]], "ease": "linear"},
    {"name": "tree_falls", "src": "tree2", "from": 322, "to": 378},
    {"name": "claim", "src": "tree2", "from": 392, "to": 445},
    # what an upgrade gives
    {"name": "hall_ring", "src": "upgrade", "from": 114, "to": 168},
    {"name": "hall_window", "src": "upgrade", "from": 192, "to": 262},
    {"name": "hall_confirm", "src": "upgrade", "from": 292, "to": 346},
    {"name": "hall_site", "src": "upgrade", "from": 450, "to": 480},
    {"name": "hall_done", "src": "upgrade", "from": 594, "to": 633, "dissolve": 8},
    # from settlers to soldiers
    {"name": "barracks_ring", "src": "train", "from": 130, "to": 183},
    {"name": "barracks_window", "src": "train", "from": 204, "to": 296},
    {"name": "barracks_timer", "src": "train", "from": 418, "to": 452, "dissolve": 8},
    {"name": "parade", "src": "parade", "from": take("parade", "train_parade", "from") + 12, "fill_until": ENTRY - (march_click - 330) / FPS},
    # the first hunt
    {"name": "hunt_ui", "src": "hunt", "from": 330, "to": march_click + 5},
    {"name": "march", "src": "hunt", "from": 566, "to": 620},
    {"name": "hunt_clash", "src": "hunt", "from": 772, "to": 842},
    {"name": "pounce", "src": "kill", "from": 1104, "to": 1136},
    {"name": "beast_down", "src": "kill", "from": 1158, "to": 1196},
    {"name": "victory", "src": "kill", "from": victory - 2, "to": victory + 63, "zoom": [[0.5, 0.5, 1.0], [0.5, 0.5, 1.1]]},
    # what comes later
    {"name": "late_town", "src": "world", "from": map_click - 44, "to": map_click + 11},
    {"name": "world_map", "src": "world", "from": take("world", "world_map", "from") + 28, "to": take("world", "world_map", "from") + 110},
    {"name": "world_city", "src": "worldcity", "from": city_click - 26, "to": city_click + 25},
    {"name": "final_wide", "src": "world", "from": take("world", "final_wide", "from") + 44, "fill_until": HIT + 4 / FPS, "dissolve": 6},
    {"name": "end", "card": "end", "seconds": 8.0, "dissolve": 4, "drift": [0.15, 0.92], "emblem_at": 0.45, "emblem_in": 1.5,
     "emblem_width": 640, "emblem_center": [1235, 380],
     "credit": ["Music: “Woodland Fantasy” and “Defying Commodus” by Matthew Pablo", "matthewpablo.com  ·  CC BY 3.0  ·  edited"],
     "credit_size": 38, "credit_at": 2.6, "fade_out": 0.6},
]

# Lay the clips out; a filler clip runs until its target time.
at = 0
starts = {}
for c in clips:
    at -= c.get("dissolve", 0)
    if "fill_until" in c:
        c["to"] = c["from"] + int(round(c.pop("fill_until") * FPS)) - at - 1
    n = int(round(c["seconds"] * FPS)) if "card" in c else c["to"] - c["from"] + 1
    starts[c["name"]] = at / FPS
    at += n
total = at / FPS
click = starts["hunt_ui"] + (march_click - 330) / FPS
print("total %.2f s; «March» at %.2f (music entry %.2f); end card at %.2f (hit %.2f)" % (total, click, ENTRY, starts["end"], HIT))
for c in clips:
    if c["name"] in ("parade", "final_wide"):
        print("  filler %s: %d frames" % (c["name"], c["to"] - c["from"] + 1))

# The narrator: line -> (clip, seconds after the clip starts).
anchors = {
    "l1": ("clash", 1.0), "l2a": ("tree_click", 0.95), "l2b": ("chop_close", 1.3),
    "l3a": ("hall_ring", 0.05), "l3b": ("hall_window", 0.1), "l3c": ("hall_confirm", 0.3),
    "l4a": ("barracks_ring", 0.6), "l4b": ("parade", -0.25),
    "l5a": ("hunt_ui", 0.1), "l5b": ("hunt_ui", (march_click - 330) / FPS - 0.95),
    "l6": ("victory", -0.55), "l7": ("late_town", 0.25), "l8": ("end", 2.4),
}
# Cues that would sit on a button the player is about to press are moved clear of it.
CUE_Y = {"l5a": 735, "l6": 990}
spoken = json.load(open(os.path.join(VOICE, "voice.json")))
voice, subs = [], []
for line in spoken["lines"]:
    clip, offset = anchors[line["id"]]
    start = round(starts[clip] + offset, 3)
    voice.append({"id": line["id"], "file": line["file"], "at": start, "text": line["text"]})
    cues = line["cues"]
    for i, cue in enumerate(cues):
        # A cue stays a moment after its last word, never into the next cue.
        end = min(cue["end"] + 0.2, cues[i + 1]["start"] - 0.04) if i + 1 < len(cues) else cue["end"] + 0.35
        subs.append({"start": round(start + (cue["start"] if i else 0.0), 3), "end": round(start + end, 3), "text": cue["text"]})
        if line["id"] in CUE_Y:
            subs[-1]["y"] = CUE_Y[line["id"]]
for a, b in zip(voice, voice[1:]):
    length = next(l["seconds"] for l in spoken["lines"] if l["id"] == a["id"])
    if a["at"] + length > b["at"] - 0.12:
        print("  !! %s runs into %s by %.2f s" % (a["id"], b["id"], a["at"] + length - b["at"] + 0.12))
for a, b in zip(subs, subs[1:]):
    a["end"] = min(a["end"], b["start"] - 0.04)

K = 120.89 - HIT              # «Defying Commodus»: source time minus film time (final chord at 120.89 s)
edl = {
    "sources": {name: os.path.join(TAKES, name) for name in meta},
    "art": {"keep": os.path.join(REPO, "godot/project/assets/intro/keep-wide.png"),
            "emblem": os.path.join(REPO, "godot/project/assets/icons/drenovar_emblem.png"),
            "font": os.path.join(REPO, "godot/project/assets/ui/fonts/Philosopher-Bold.ttf")},
    "clips": clips, "voice": voice, "subtitles": subs,
    "music": [
        # «Woodland Fantasy» (the game's file) from its first full bar, out as the squad is sent.
        {"file": os.path.join(MUSIC, "city_woodland_fantasy.ogg"), "start": 2.46, "end": 2.46 + ENTRY - 0.1, "at": 0.0, "fade_in": 2.4, "fade_out": 2.4},
        # «Defying Commodus»: a bar of its quiet strings, the theme on the click, the last chord and its tail.
        {"file": BATTLE_SOURCE, "start": ENTRY + K - 1.7, "end": 129.6, "at": ENTRY - 1.7, "fade_in": 1.5, "fade_out": 1.6, "gain_db": -6.5},
    ],
    "levels": {"game_db": 5.0, "music_db": 1.0, "music_duck_db": -7.5, "game_duck_db": -3.0, "lufs": -15.0, "ceiling_db": -1.5},
    "automation": {
        "music": [[0, -9], [starts["clash_whip"], -9], [starts["settlement"] + 1.2, 0], [ENTRY - 0.3, 0], [ENTRY, 1.5], [starts["hunt_clash"] - 0.5, 1.5],
                  [starts["hunt_clash"], -1.0], [starts["victory"], -1.0], [starts["late_town"], 0], [HIT - 1.0, 0], [HIT, 1.0], [total, 1.0]],
        "game": [[0, 7], [voice[0]["at"] - 0.1, 7], [voice[0]["at"] + 0.15, -1], [starts["settlement"] + 0.8, 0],   # the beast is heard in the clear, then steps back for the first words
                 [ENTRY - 0.4, 0], [ENTRY, 3], [ENTRY + 0.9, 0],
                 [starts["hunt_clash"], 6], [starts["victory"], 6], [starts["late_town"], 0], [HIT - 0.2, 0], [HIT + 0.3, -60]],
    },
    "moments": {"march_click": round(click, 3), "end_card": starts["end"], "starts": starts},
}
json.dump(edl, open(OUT, "w"), indent=1, ensure_ascii=False)
print("clips %d, lines %d, cues %d" % (len(clips), len(voice), len(subs)))
