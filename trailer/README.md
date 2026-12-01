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
| `music/` | `score.py` + `cues.json`: the original score, composed in code against the cut |
| `audio/` | `vo.py` + `vo.json`: the in-character voice track (battle calls placed like the reference's barks, the game's own voice lines); `phone_check.py`: intelligibility on a phone-speaker simulation |

Rebuild the trailer from the source takes:

```
python3 edit/build_edl.py edl.json
python3 music/score.py music/cues.json <music_dir>
python3 audio/vo.py audio/vo.json <kokoro.onnx> <voices.npz> <vo_dir> [<godot/project of the build, for the game's voice files>]
python3 edit/titles.py <titles_dir> <game assets/ui> <game assets/icons/drenovar_emblem.png>
python3 edit/assemble.py edl.json <takes_dir> <titles_dir> <music_dir>/music.wav <vo_dir>/vo.wav <out_prefix>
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
- Score: original, composed for this trailer (`music/score.py`); orchestral samples from the MuseScore General SoundFont
  (MIT licence), impacts, braams and risers synthesised in code.
- Voice: the game's own voice files (Danko, the orc warden, the soldiers' war cries, all in the published build) and new
  battle calls for Ostap in his game voice (Kokoro-82M, Apache-2.0, voice `bm_lewis`, the voice of his story lines); the
  calls are written for this trailer.
- Type: Noto Serif (SIL Open Font License), the game's own title face; emblem: the game's `drenovar_emblem.png`.
