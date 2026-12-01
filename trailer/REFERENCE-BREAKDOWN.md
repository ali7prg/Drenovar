# Reference breakdown — ScreenRecording_30MB.mp4

Source: 888×496, 59.94 fps HEVC, AAC 44.1 kHz stereo, 86.66 s. Integrated loudness −13.8 LUFS, LRA 5.6 LU.
Music: steady pulse ≈ 129 BPM (beat ≈ 0.465 s), 57 picture cuts, average shot 1.52 s.
Voice: no narrator — in-character battle barks (Whisper transcript below). Titles: 6 cards over darkened gameplay, pixel/blackletter face, glitch-in.

Method: two passes. Pass 1 — whole clip at 2 fps contact sheets plus audio (transcript, loudness per 0.5 s).
Pass 2 — scene-change detection (ffmpeg `scdet`, threshold 6 on a 320 px proxy), 6 fps sheets for 0–3.6 s and
4 fps for 77.5–84 s, onset/beat tracking (librosa) and low-band hits (<200 Hz).

## Blocks, cuts and what they do

| # | Ref TC | Cuts (s) | Frame function | Audio | DRENOVAR equivalent (what we film) |
|---|---|---|---|---|---|
| A1 | 00:00.00–00:02.60 | 0.57 · 1.02 · 1.47 · 2.09 | Cold open: 5 fast battle shots (0.45–0.6 s each), each a different army/biome/VFX | 0.0–0.3 silence, hit on first frame of picture, loud (−15 dB) | Beast charges the front rank, troops take the hit: world-map hunt and forest guardian fights, 4–5 shots ≤0.6 s, attacker and target in one frame |
| A2 | 00:02.60–00:03.10 | fade to black | Pause after the blow | drop to −40 dB at 3.0 s (the only near-silence) | 0.5 s black, music cut, game sound tail |
| A3 | 00:03.10–00:06.45 | (5.65 background cut under logo) | Hero establishing shot (castle) + studio logo held 3 s | soft hit at 3.5, pad | DRENOVAR sign: game's own logo over a settlement/key-art establishing shot |
| B1 | 00:06.45–00:09.70 | 7.13 | Player decision in menus: faction → hero → mission “START” | first bark 7.8 s (“To arms!”) | Settlement → Army / “Gather squad” window, troop choice, “March” |
| B2 | 00:09.70–00:12.05 | 11.13 | Consequence: hero on the field, first contact | build −17 dB | Troops leave / squad walks to the target on the map |
| T1 | 00:12.05–00:13.92 | | Title 1 “Control The Chaos...” glitch-in over darkened battle | big hit 12.1–12.8 | Title 1 over dimmed gameplay |
| C | 00:13.92–00:31.94 | 15.19 · 16.74 · 18.93 · (T2 19.18–20.85) · 22.70 · 25.85 · 28.23 · 30.39 | Battle variety: wide clash, single readable attack, troop response; reward/level-up UI inserts (18.0, 24.5–28.2); title 2 “With Real-time Strategy” | barks; dips 23.0–24.5 and 29.5–30.0 | Wide clash · Velkor horn sweep · spearmen/knights answer · archers: order → arrow release → target reaction; one UI insert (battle report) |
| T3 | 00:31.94–00:33.75 | | Title 3 “Shape Your Army” | hit 32.0 | Title 3 |
| D | 00:33.75–00:53.29 | 35.59 · 37.36 · 38.36 · 39.19 · 40.65 · 42.19 · 46.16 · 49.29 · 50.10 · 51.17 · 52.94 | Army in motion (pike formations, cavalry), objective capture “CONQUERED!”, reward chest UI, army-management screen with unit cards, map node select “Play” | calm section 42–53.5 (−20…−29 dB), barks 36.9, 43.5, 47.0 | Troop types moving (spearmen, archers, knights), barracks/recruitment, a real squad-composition choice, its result in the field; world map target pick |
| T4 | 00:54.03–00:55.93 | | Title 4 “Battle 100's Of Enemies” | hit 54.0, loud again | Title 4 |
| E | 00:55.93–01:01.49 | 56.90 · 57.63 · 60.77 | Larger fights, more enemies | −13…−15 dB | Escalation: forest skirmish → biggest fight in the build |
| T5 | 01:01.49–01:03.78 | | Title 5 “Adapt To Survive” | | (slot kept as a breath; title or UI beat) |
| F | 01:03.78–01:10.80 | 64.72 · 65.69 · 66.52 · 67.44 · 68.54 | Fastest montage of the biggest VFX, alternating scale and direction | dips 64.5–66 | Biggest battle, alternating wide/close and direction |
| T6 | 01:10.80–01:13.37 | | Title 6 “Lead Your Troops To Victory!” (last title) | hit 70.5 | Last title |
| G | 01:13.37–01:19.44 | 74.05 · 75.35 · 76.09 · 77.06 · 77.61 · 78.56 · 79.00 | Pre-climax rush, 0.45–1.3 s shots | barks 71.9, 77.5; dips 73.5–75 and 80.5–81 | Fast cuts, then a short musical pause |
| H | 01:19.44–01:23.69 | — | **Strongest shot**: one 4.24 s held take — dragon boss vs. the army, boss attacks, troops answer | final barks 77.5–83.4, accent 83.5 | Climax: strongest enemy wind-up, squad's answer, outcome — one held take |
| I | 01:23.69–01:26.66 | | End card: game logo + “Wishlist Now / Steam” + partner logos, ~3 s | fade 84.5–86.6 | DRENOVAR logo card (no Steam line: no public store page) |

## Music arc
Hit on picture start → hard stop at 2.6–3.1 → logo sting 3.5 → build 6.5–12 → hits on each title (12.1, 19.2, 32.0, 54.0, 70.5)
→ calm, lower section 42–53.5 (rewards and army management) → re-entry at 54.0 → dips before big beats (64.5, 73.5, 80.5)
→ final accent 83.5 on the cut to the logo → fade-out 84.5–86.6.

## Voice (Whisper small, word timestamps)
7.80–11.94 “To arms! Be prepared for anything!” · 14.44–16.58 “…not a single step!” · 20.54–25.30 “Come on, you maggots! Yes!”
· 27.54–29.42 “Right there, bones!” · 30.48–31.92 “Witness my power!” · 36.90–38.70 “Hold the line!” · 43.48–45.92 “Behold our reward!”
· 47.02–50.48 “Time to rest my mind and sharpen my resolve.” · 56.62–59.76 · 71.86–75.44 “Take that, you fiends!” · 77.50–80.24 “I smell your fear!”
· 81.32–83.42 · 85.30–86.34.
Speech-free stretches: 0–7.8 (cold open + logo), 32–36.9, 38.7–43.5, 50.5–56.6, 59.8–71.9, 75.4–77.5.

## Strongest frame
01:19.44–01:23.69, single held take, boss and army in one wide frame; it is allowed to play out before the cut to the end card.

## Shot mapping to DRENOVAR (capture plan, build 1032 pc4)

What the build offers (code-checked): world-map hunts (Velkor `attack_antler_sweep`/`attack_charge`, Rootbreaker `attack_slam`/`attack_roots`,
Stonefang `attack_tusk`, Tenerys `attack_bite`/`attack_pounce`; every 3rd creature blow is the special one; up to 24 troop models per army;
longbowmen and crossbowmen loose visible arrows/bolts; shield swordsmen slash), the Forest of the Lost (12 guardian sites; the Forebear
`ancient_maw` boss: hunt → fury → last stand, `jaw_arc`, `tail_sweep`, `lane_charge`, `stomp_waves`, `lf_boss_death`), the settlement
(parade ground, trainees, townsfolk), recruitment windows with the 3D soldier showcase (B11/B12/B13), the Army window and the squad
window (“All available”, “Send squad”). HUD: `ui.hud` hides every 2D layer; 3D battle numbers and health bars stay (game look).

| Ref block | Ref TC | DRENOVAR take(s) |
|---|---|---|
| A1 cold open | 00:00.00–00:02.56 | 5 × ≤0.6 s: Velkor charge into the spear line · Forebear jaw arc · Stonefang tusk on shields · Rootbreaker roots · Tenerys pounce under arrows |
| A2 pause | 00:02.56–00:03.49 | black, music stop |
| A3 sign | 00:03.49–00:06.51 | settlement establishing shot, HUD off, slow push; DRENOVAR emblem (`res://assets/icons/drenovar_emblem.png`) |
| B1 decision | 00:06.51–00:09.77 | world map: click a creature → hunt window → “Gather squad” → troop window → “All available” → “Send squad” |
| B2 result | 00:09.77–00:12.09 | the army marches out over the world map toward the creature |
| T1 | 00:12.09–00:13.95 | title 1 over the dimmed march/first contact |
| C battle | 00:13.95–00:32.09 | wide hunt clash · Velkor antler sweep (readable, single) · spear/shield answer · order → arrow release → hit reaction · knights; slot T2 = battle result window |
| T3 | 00:32.09–00:33.95 | title 2 |
| D army | 00:33.95–00:53.95 | troop types in motion (parade/training/march), recruitment showcase, squad window choice, its result in the field |
| T4 | 00:54.02–00:55.93 | title 3 over the Forest of the Lost |
| E escalation | 00:55.93–01:01.47 | forest guardian skirmish → wider fights |
| T5 slot | 01:01.47–01:03.80 | the boss reveal beat (game's own boss text/roar) |
| F biggest | 01:03.80–01:10.77 | Forebear fight: alternating wide/close, phases |
| T6 | 01:10.77–01:13.37 | title 4 (last) |
| G rush | 01:13.37–01:18.95 | fast cuts, then 0.47 s pause |
| H climax | 01:19.42–01:23.69 | one held take: Forebear wind-up → squad answer → outcome |
| I end card | 01:23.69–01:26.66 | DRENOVAR emblem card, no Steam line (no public store page) |
