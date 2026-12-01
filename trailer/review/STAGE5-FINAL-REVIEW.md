# Stage 5 — final export (self-acceptance)

Checked file: `DRENOVAR_Trailer_master_1080p30.mp4` (from `final_v1_video.mkv` + `final_v1_mix.wav`, EDL `edl.json` as
written by `edit/build_edl.py`). Footage: the published Windows build `desktop-v0.6.0-b1032-pc4` (DRENOVAR 0.6.0, build
1032, revision pc4), `DRENOVAR.exe` + `DRENOVAR.pck` unmodified, Godot 4.6.3.stable.official.

## Technical
| Check | Result |
|---|---|
| Picture | H.264 High (CRF 13), 1920×1080, 30 fps constant, yuv420p, BT.709, 2600 frames = 86.667 s; full decode with no errors; 401,131,604 bytes (under the 400 MiB attachment limit), SSIM 0.97 against the 4:4:4 edit |
| Dropped/duplicated frames | none: every frame was rendered by the game's Movie Maker on a fixed 30 fps clock (no real-time capture). `freezedetect` (−60 dB, 0.6 s) finds only the planned holds: the two black pauses (02.57–03.53, 78.97–79.43) and the still UI windows (06.50 map, 08.93 «Send the squad», 35.80 Army window, 42.20/43.40 squad window), where only the pointer and buttons change |
| Sound | AAC-LC 48 kHz stereo 320 kb/s; −14.0 LUFS integrated, −1.0 dBTP, LRA 4.3 LU (reference 5.6) |
| A/V sync | game sound cross-correlated with the source takes in three clips (63.79 Forebear, 16.74 Tenerys in the town, 79.42 climax): offsets +9 / −11 / +14 ms, i.e. within half a frame — hits, bowstrings, footsteps and roars sit on their frames |
| Phone speaker | mono, 300 Hz–7 kHz, limited + Whisper on the final mix: 9/9 narrator lines, 100 % word accuracy (the name heard as «Draenovar» with all syllables) |
| Foreign windows / OS chrome | none: borderless 1920×1080 game window, no desktop, cursor only where the player clicks (B1, D) |
| English | titles «CHOOSE YOUR HUNT», «COMMAND YOUR SQUAD», «ENTER THE / FOREST OF THE LOST», «FACE THE FOREBEAR», end card «LANDS OF THE SEVEN BANNERS»; game UI in English (Woodland Velkor, Assembling the squad, Send the squad, Army and siege, Infantry barracks, Swordsman, Spearman); narrator script in §4 — read at full resolution, no errors |
| iPhone copy | `DRENOVAR_Trailer_iPhone.mp4`: HEVC Main (hvc1) two-pass from the master, 1920×1080, 2600 frames, full mix (AAC 160 kb/s, −14.1 LUFS), 28,264,268 bytes (< 30,000,000); SSIM 0.93 against the edit |

## Against the reference (timecodes of the final)
| Block | Final | Reference | Verdict |
|---|---|---|---|
| A1 cold open | 00.00–02.56, five shots of 0.47–0.70 s, a hit on the first frame and on every cut; every shot holds attacker and target (Forebear on the banner line, Tenerys in the ring of spears, the lane charge, knights on Velkor, the squad's hits flashing on the beast) | 00.00–02.60, five shots | match |
| A2 pause | 02.56–03.49 black, music stopped, game tail | 02.60–03.10 | match (0.93 s, on the beat) |
| A3 sign | 03.49–06.51 the test settlement inside its palisade, emblem fades in 03.70–06.40 | 03.10–06.45 | match |
| B1 decision | 06.51–09.77 map → Woodland Velkor hunt window → «Assembling the squad», «All available» → «Send the squad»; the cut lands on the press | 06.45–09.70 | match |
| B2 consequence | 09.77–12.09 the column leaves the gate, the march arrows point at the target | 09.70–12.05 | match |
| T1 | 12.09–13.95 «CHOOSE YOUR HUNT» over the darkened march | 12.05–13.92 | match |
| C variety | 13.95–32.09: Tenerys at the river crossing (wide), Velkor's antlers against the spears, the spears' answer, the forest guardian falling at the cage, knights riding in on Velkor, the volley → hits → Tenerys reacting, the Forebear's lane; 3 creatures, 3 biomes | 13.92–31.94 | match; T2 slot used as a real battle shot (no reward UI in a hunt) |
| T2 | 32.09–33.95 «COMMAND YOUR SQUAD» | 31.94–33.75 | match |
| D army | 33.95–53.95: the parade at the barracks, Army and siege window (spearmen, swordsmen, longbows, crossbowmen, knights), Swordsman and Spearman recruitment cards, the column, the fight, the composition («All available», 160/200) and the squad meeting the beast, the settlement and the glide out to the forest | 33.75–53.29, calm 42–53.5 | match; calm section 42.2–54 (music and game sound down) |
| T3 | 54.02–55.93 «ENTER THE / FOREST OF THE LOST» over the misty forest edge | 53.29–55.93 | match |
| E escalation | 55.93–61.47 forest guardian at the cage → the Forebear's arena | 55.93–61.49 | match |
| roar | 61.47–63.79 the Forebear close, roar hit 61.47 | 61.49–63.78 | match |
| F biggest | 63.79–70.77 six shots alternating wide/close and direction (arena wide, close jaw, lane, ring, wide) | 63.78–70.80 | match |
| T4 | 70.77–73.37 «FACE THE FOREBEAR» over the darkened arena | 70.80–73.37 | match |
| G rush | 73.37–78.95 seven shots of 0.42–1.28 s, then 0.47 s black before the decisive blow | 73.37–79.44 | match |
| H climax | 79.42–83.69 one held 4.27 s take: the Forebear's wind-up (ring telegraph), the squad's answer (hits flashing at the banners), the lunge, the outcome — the take runs out before the cut | 79.44–83.69, 4.24 s | match |
| I end card | 83.69–86.66 DRENOVAR emblem + «LANDS OF THE SEVEN BANNERS», «Drenovar.» at 84.35, fade to 86.6 | 83.69–86.66 | match; no Steam line (no public store page) |

Shot count 54 (reference 57), average shot 1.60 s (reference 1.52 s).

## Known compromises (accepted)
- Rendered on CPU (Mesa lavapipe under Wine 9.0): graphics level Balanced + SMAA + FSR 0.77 instead of High, 30 fps instead of 60
  (High cost 31–49 s per frame; the whole capture would not fit). See `CAPTURE.md`.
- The Forebear and the forest guardian are filmed from the build's own offline Forest of the Lost fixtures
  (`res://data/forest_rescue/game/fixtures`, shipped in the PCK); the town and world fights on a local test realm. The owner's
  settlement and the production server were never touched.
- 28.26–30.35: Velkor's name plate touches the top edge of the 2× punch-in for the last 0.6 s.
- Extra world hunts (Kornelom, Kamneklyk) were dropped to keep the capture within the session; variety comes from
  Velkor, Tenerys (town and forest), the forest guardian and the Forebear.
