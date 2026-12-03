# Gameplay trailer capture

Tools that record the one-minute gameplay trailer from the released PC build, frame by frame
(a software rasterizer draws a 1080p frame in seconds, so nothing is captured in real time).

- `vclock.c` — frame clock (LD_PRELOAD): the game's clocks advance one frame per drawn frame.
- `server.mjs` — capture realm: the V6 server code of a local `drenovar-server` checkout over an
  in-memory realm, on the same frame clock. Synthetic settlement only; no hosted database.
- `director.gd` — loaded into the released game as an autoload (through `override.cfg`): plays with
  a drawn pointer through the window's own input path, moves the camera, writes `takes.json`.
- `run.sh <scene> <out-dir> [WxH] [graphics]` — one recording run (`HEADLESS=1` for a rehearsal).
- `scenes/` — the scenes of the trailer; `scenes/common.gd` plays the off-camera parts of a session
  through the game's own commands.
- `edit/` — assembly: `build.py` (picture, subtitles, end card), `mix.py` (music, voice, levels).

Build: `desktop-v0.6.0-b1034-pc2`, Linux archive (commit 612fa94d).
