# DRENOVAR — gameplay trailer (PC build 1032 pc4)

A 1:27 gameplay trailer cut to the rhythm of the director's reference (ScreenRecording_30MB.mp4), filmed in the published
Windows build `desktop-v0.6.0-b1032-pc4` (DRENOVAR 0.6.0, build 1032, revision pc4, commit `a62c680`).

| Folder | What |
|---|---|
| `REFERENCE-BREAKDOWN.md` | stage 1: the reference's cuts, titles, music accents, pauses, strongest shot, and the DRENOVAR shot for each block |
| `CAPTURE.md` | stage 2: how the Windows build was run and filmed (Wine + lavapipe, override.cfg director, test realm, frame-locked clock), picture settings and why |
| `capture/` | director and shot scripts run inside the release exe, the trailer test-realm server, take extraction |
| `review/` | stage-by-stage self-acceptance: every take and cut checked against the reference, with timecodes and fixes |
| `edit/` | `build_edl.py` (the cut, block by block), `assemble.py` (picture + mix), `titles.py` (titles, sign, end card), `deliver.sh` (master + iPhone copy) |
| `music/` | v4: `arrange.py` + `arrangement.json` fit the licensed track «Simulacra» (Scott Buckley, CC BY 4.0) to the cut — time-stretched onto the 129 BPM grid, its own sections laid under the trailer's blocks, the reference's stops; `score.py` + `cues.json` make the hits layer on the cuts and titles (and the original score of v1–v3) |
| `audio/` | `vo.py` + `vo.json`: the in-character voice track (battle calls placed like the reference's barks) with `cb_tts.py` (Chatterbox, cloned from the characters' own lines in `refs/`); `sfx_design.py` + `sfx.json`: the battle sound-design layer (reinforcement of the game's own sound events + hand-placed cues), `fetch_sfx.py` / `sfx_sources.json`: the CC0 Freesound library it draws on; `phone_check.py`: intelligibility on a phone-speaker simulation |

Rebuild the trailer from the source takes:

```
python3 edit/build_edl.py edl.json
python3 music/score.py music/cues_em.json <score_dir>       # hits layer for v4: <score_dir>/stem_fx.wav (cues.json with the hits in E minor)
python3 music/arrange.py music/arrangement.json Simulacra.mp3 <score_dir>/stem_fx.wav <music_dir>
python3 audio/fetch_sfx.py <sfx_lib>
python3 audio/sfx_design.py audio/sfx.json edl.json <takes_dir> <sfx_lib> <godot/project of the build> <fx.wav>
python3 audio/vo.py audio/vo.json <kokoro.onnx> <voices.npz> <vo_dir> [<godot/project of the build>]   # set chatterbox_dir in vo.json
python3 edit/titles.py <titles_dir> <game assets/ui> <game assets/icons/drenovar_emblem.png>
python3 edit/assemble.py edl.json <takes_dir> <titles_dir> <music_dir>/music.wav <vo_dir>/vo.wav <out_prefix> --fx=<fx.wav>
edit/deliver.sh <out_prefix> <out_dir>
```

## Deliverables and sources
The finished videos and the media of the edit are too large for git; they were handed to the owner as files (not
published), each under the 400 MiB attachment limit:
- `DRENOVAR_Trailer_master_1080p30.mp4`: master, 1920×1080, 30 fps, H.264 High two-pass ≈36 Mb/s (largest that fits 400 MiB), AAC 320 kb/s, −14 LUFS.
- `DRENOVAR_Trailer_iPhone.mp4`: the whole trailer in HEVC (hvc1), under 30,000,000 bytes.
- `DRENOVAR_Trailer_takes_part1…4.tar`: all 17 extracted takes, used and rejected (`<take>.mkv` 4:4:4 CRF 8 at 30 fps,
  `<take>.wav` the take's game sound, `<take>.json` its source session and frame range); unpack all four into one folder
  to get the `takes_dir` for `assemble.py`.
- `DRENOVAR_Trailer_edit_media.tar`: `edl.json` (same as `edit/build_edl.py` writes), rendered titles (`titles/`),
  score (`music/music.wav`, `score.mid`, orchestra and effects stems), voice (`narrator/vo.wav`, per-line files, timing),
  final mix and its stems (`mix/final_mix.wav`, `music.wav`, `game_sound.wav`, `narrator.wav` = the voice track).

`review/STAGE5-FINAL-REVIEW.md` holds the acceptance of the first final export against the reference, `review/STAGE6-V2-REVIEW.md` the
changes of version 2 (voices placed like the reference's barks, six title cards, finishing grade).

## Rights
- Picture and game sound: DRENOVAR itself (the build's own models, effects, UI and sound effects; the game's music bus was
  muted during capture).
- Music (v4): «Simulacra» by Scott Buckley, CC BY 4.0. Credit required wherever the trailer is published (for YouTube in
  the video description): `'Simulacra' by Scott Buckley - released under CC-BY 4.0. www.scottbuckley.com.au`. Where no
  credit can be shown (some ad placements) a paid licence from the composer is needed. Hits, braams and risers on the
  cuts: synthesised in code (`music/score.py`).
- Score of v1–v3: original, composed for this trailer (`music/score.py`); orchestral samples from the MuseScore General
  SoundFont (MIT licence).
- Voice (v3): Ostap, Danko and the orc warden spoken with Chatterbox (Resemble AI, MIT licence; ONNX export
  onnx-community/chatterbox-ONNX), each cloned from that character's own lines in the published build (`audio/refs/`);
  the soldiers' war cries are the build's own files; the lines are written for this trailer (Danko's and the warden's
  are their game lines).
- Battle sound design: the build's own CC0 sound files and CC0 sounds from Freesound (`audio/sfx_sources.json` lists every
  file with author and page; CC0 needs no attribution).
- Type: Noto Serif (SIL Open Font License), the game's own title face; emblem: the game's `drenovar_emblem.png`.
