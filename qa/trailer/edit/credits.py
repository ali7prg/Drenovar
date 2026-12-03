#!/usr/bin/env python3
"""Credits of the trailer's sound: only what is heard in the cut.

The director logged every sound the game played with its movie frame (takes.json «sounds»); the
edit list says which frames of which take are in the film. Each sound file is looked up in the
game's audio_manifest.json (file -> source key) and CREDITS.md (source key -> title, author, link,
licence). Ambient beds are added by scene (the game plays them without a log entry).

  credits.py <edl.json> <out.txt>
"""
import json, os, re, sys

edl = json.load(open(sys.argv[1]))
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
AUDIO = os.path.join(REPO, "godot/project/assets/audio")
manifest = json.load(open(os.path.join(AUDIO, "audio_manifest.json")))
sources = {}
for line in open(os.path.join(AUDIO, "CREDITS.md"), encoding="utf8"):
    cells = [c.strip() for c in line.strip().strip("|").split("|")]
    if len(cells) >= 6 and re.fullmatch(r"[a-z0-9_]+", cells[0]):
        sources[cells[0]] = {"title": cells[1], "author": cells[2], "url": cells[3], "licence": cells[4]}

FIGHT = ["forest/howl", "voice/war_cry", "combat/flesh", "forest/growl", "combat/creature_death", "combat/fall", "combat/wood",
         "voice/soldier_hurt", "voice/soldier_death"]
used = {}        # manifest path -> what it is heard as
def add(path, what):
    if path in manifest:
        used.setdefault(path, set()).add(what)

for clip in edl["clips"]:
    if "card" in clip:
        continue
    meta = json.load(open(os.path.join(edl["sources"][clip["src"]], "takes.json")))
    for s in meta.get("sounds", []):
        if clip["from"] <= s["frame"] <= clip["to"] and s.get("bus") != "Music":      # the Music bus is muted in the recordings
            folder = "sfx/" + s["stem"].rsplit("/", 1)[0]
            add("%s/%s" % (folder, s["file"]), s["stem"])
    world = clip["name"].startswith("world")
    for bed in (["ambient/world_wind.ogg", "ambient/city_birds.ogg"] if world else ["ambient/city_birds.ogg", "ambient/city_market.ogg"]):
        add(bed, "ambience")
    # Fight and march sounds are placed by the battle's own timeline (src/combat_audio.gd) and are
    # not in the log by file: for a squad of Spearmen against Tenerys the game draws on these
    # families, so every recorded variation of them is credited.
    fight = clip["name"] in ("clash", "clash_whip", "hunt_clash", "pounce", "beast_down")
    if fight:
        add("ambient/battle_din.ogg", "battle ambience")
    stems = (FIGHT if fight else []) + (["combat/foot"] if fight or clip["name"] == "march" else [])
    for stem in stems:
        for path in manifest:
            if re.fullmatch(r"sfx/%s_\d+\.ogg" % re.escape(stem), path):
                add(path, stem)

by_source = {}
for path, what in used.items():
    entry = manifest[path]
    for key in entry.get("lic_all", [entry["lic"]]):
        by_source.setdefault(key, {"files": [], "what": set()})
        by_source[key]["files"].append(path)
        by_source[key]["what"] |= what

out = []
out.append("DRENOVAR — Gameplay Explainer (EN): music and sound credits")
out.append("")
out.append("FOR THE VIDEO DESCRIPTION")
out.append("")
out.append("Music:")
out.append("“Woodland Fantasy” by Matthew Pablo — https://www.matthewpablo.com/")
out.append("Source: https://opengameart.org/content/woodland-fantasy")
out.append("“Defying Commodus” by Matthew Pablo — https://www.matthewpablo.com/")
out.append("Source: https://opengameart.org/content/defying-commodus")
out.append("Both licensed under Creative Commons Attribution 3.0 (CC BY 3.0): https://creativecommons.org/licenses/by/3.0/")
out.append("Changes: both tracks were excerpted, edited to picture, crossfaded and mixed under narration and game sound.")
out.append("")
out.append("SHORT CREDIT (shown on the end card)")
out.append("")
out.append("Music: “Woodland Fantasy” and “Defying Commodus” by Matthew Pablo · matthewpablo.com · CC BY 3.0 · edited")
out.append("")
out.append("SOUND EFFECTS (from the game's sound bank; all CC0 1.0, credit given as a courtesy)")
out.append("Interface, axe, hammer and horn sounds are listed by the file that played; fight and march sounds are placed by the")
out.append("game from the battle's timeline, so every recorded variation of the families used in this fight is listed.")
out.append("")
for key in sorted(by_source, key=lambda k: sources.get(k, {}).get("title", k).lower()):
    src = sources.get(key)
    if src is None:
        out.append("- %s (not found in CREDITS.md)" % key)
        continue
    author = re.sub(r"\s*\((?:https?://|www\.)[^)]*\)", "", src["author"])
    out.append("- “%s” by %s — %s — %s  [%s]" % (src["title"], author, src["url"], src["licence"], ", ".join(sorted(by_source[key]["what"]))))
out.append("")
out.append("NARRATION")
out.append("")
out.append("Synthesised with Kokoro-82M (hexgrad), voice “bm_george”, run locally; model and voices are released under the Apache License 2.0.")
out.append("")
out.append("PICTURE")
out.append("")
out.append("All gameplay recorded from DRENOVAR desktop-v0.6.0-b1034-pc2 (commit 612fa94d). End card: the game's own illustration and emblem.")
open(sys.argv[2], "w", encoding="utf8").write("\n".join(out) + "\n")
non_cc0 = [k for k in by_source if sources.get(k, {}).get("licence") != "CC0 1.0"]
print("%d sound files from %d sources; sources that need attribution beyond the music: %s" % (len(used), len(by_source), non_cc0 or "none"))
