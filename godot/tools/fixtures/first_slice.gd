extends "res://src/landscape.gd"
## Force a yield on the first terrain tile even with a hot resource cache.
func setup_slice(_started: int) -> int:
	return await super.setup_slice(0)
