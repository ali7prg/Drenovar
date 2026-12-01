# How the trailer footage is captured

**Build:** the published Windows archive `DRENOVAR-Windows-x64.zip` of release `desktop-v0.6.0-b1032-pc4`
(«DRENOVAR для ПК — сборка 1032 (pc4)», version 0.6.0, build 1032, commit `a62c680`), SHA-256
`f7f025ab7eedea130dd71fa90fa4d265d0d0e9f6e1baa821fa1e85abb677a437` (matches the release's `SHA256.txt`).
`DRENOVAR.exe` and `DRENOVAR.pck` are used byte-identical; Godot reports `v4.6.3.stable.official.7d41c59c4`,
Vulkan 1.4 Forward+.

## Runner
No Windows machine or GPU is available to this session, so the Windows build runs under **Wine 9.0** (Ubuntu 24.04)
on **Mesa lavapipe** (Vulkan on the CPU, 4 cores) inside an Xvfb screen.

Two Wine problems had to be fixed in the runner (not in the game):
- `wineserver` aborts with `free(): invalid pointer` when `/run/user/0` does not exist (Ubuntu's Wine patch) — the
  directory is created.
- The game's MinGW start-up code calls `VirtualProtect(addr, size, prot, NULL)`; Windows tolerates the NULL, Wine 9.0's
  `kernelbase.VirtualProtect` dereferences it and crashes. Wine's `kernelbase.dll` is patched with the same NULL check
  newer Wine releases have (4 bytes in the error path).

## Driving the game
The release template ignores `-s`, so the trailer director is started the standard Godot way for exported games: an
`override.cfg` placed next to the executable (window 1920×1080, main scene = `trailer_boot.tscn`). The director
(`capture/director.gd`) instantiates the game's own `res://main.tscn` and plays shots from `capture/shots_*.gd`:
clicks and keys go through `Input.parse_input_event` (the window's own input path, as the build's PC autopilot
does), the camera uses the game's own controls (`stage.target`, `zoom`, `world_yaw`), HUD hidden with the game's
`hud` layer for clean views.

**Test realm, owner's settlement untouched:** a local copy of the build's QA fixture server
(`capture/trailer-server.mjs`, from `godot/tools/qa-v6-1022-server.mjs`) runs the production V6 server code of
`drenovar-server` at the deployed commit `ad17447` (`/__health` deployCommit) against an in-memory SQLite realm
(Town Hall V, the fixture's 40 spearmen / 40 swordsmen / 40 longbowmen / 20 crossbowmen / 20 knights). Nothing is
sent to the production server.

**Frame-locked clock:** Movie Maker (`--write-movie`, `--fixed-fps`) renders every frame however long it takes, but
DRENOVAR presents marches and fights on the server clock (wall time). `trailer_main.gd` (a subclass of the game's
main script used only here) returns a virtual time from `server_time()`, and the director moves it — and the realm's
clock (`/trailer/clock`) — by exactly one frame per rendered frame. Walks are skipped by jumping both clocks; the
game's shown clock then catches up (1.6×) and recording starts only after it is back at its normal distance.

**Forest of the Lost:** the Forebear fight and the first guardian are played from the forest states shipped in the
build (`res://data/forest_rescue/game/fixtures/*.json`), offline, the way the build's own forest QA movies do; the forest
clock hook `client.manual_clock_ms` is driven per frame.

## Picture settings (why not «High»)
Measured on this CPU renderer at 1920×1080 (settlement view): Light ≈ 5 s/frame, Balanced ≈ 13 s, High ≈ 31–49 s
(MSAA 4× ≈ 17 s and SSAO ≈ 13 s of it). A 1:27 trailer needs thousands of frames, so High was not achievable.
Capture look: the game's **Balanced** level, SMAA instead of MSAA 2×, 3D drawn at 77 % with FSR 1.0 upscaling to a
1920×1080 frame (UI at full resolution) — ≈ 7–9 s per frame. **Frame rate: 30 fps**, every frame rendered (Movie
Maker, no dropped frames); 60 fps would have doubled the render time again.

## Sound
Movie Maker writes the game's own mix (48 kHz) frame-exactly with the picture; the game's music bus is muted
during capture (the trailer has its own score), so the takes carry the game's sound effects and ambience only.

## Files
- `/home/user/trailer_work/sessions/<session>/` — raw Movie Maker frames (pruned to the takes by `frame_keeper.py`)
- `/home/user/trailer_work/takes/<take>.mkv|.wav|.json` — source takes (H.264 CRF 8 4:4:4, 30 fps; game sound)
- `capture/run_session.sh` — one capture session; `capture/extract_takes.py` — frames → takes
