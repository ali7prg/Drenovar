extends RefCounted

# Set once from the server handshake, before loading the city and its worker threads.
# Standalone tools and offline QA use the current map.
static var legacy: bool = false

static func configure(build: String) -> bool:
	match build:
		"1034", "1035":
			legacy = true
		"1036":
			legacy = false
		_:
			return false
	return true
