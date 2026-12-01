extends "res://src/main.gd"
## Trailer capture only (never shipped): the game's main node with a frame-locked clock.
##
## Movie Maker (--fixed-fps 60 --write-movie) advances the game by exactly 1/60 s per frame, but a CPU
## renderer needs seconds for one frame, and DRENOVAR presents marches and fights on the server clock
## (server_time() = wall clock + offset). With `virtual_ms` set, server_time() returns it instead; the
## director (director.gd) moves it by 1000/60 ms per rendered frame and moves the test realm's clock
## (trailer-server.mjs /trailer/clock) to the same value, so the recording shows the real pacing.
## Everything else — rules, server answers, presentation, models, animations, effects — is the build's own.

var virtual_ms := -1.0

func server_time() -> float:
	if virtual_ms >= 0.0:
		return virtual_ms
	return super()

func note_server_time(server_ms: float) -> void:
	if virtual_ms >= 0.0:
		return   # the realm answers in virtual time; the wall-clock offset is meaningless here
	super(server_ms)

## The camera operator frames fights itself (the game would otherwise pull the camera to zoom 36).
var camera_locked := false

func focus_fight(army_id: String, position: Vector3) -> void:
	if camera_locked:
		return
	super(army_id, position)
