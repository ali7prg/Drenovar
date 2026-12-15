extends "res://src/main.gd"
var attempts := 0
var result := {}
signal answer

func _ready() -> void:
	set_process(false)
	set_process_input(false)
	set_process_unhandled_input(false)
	# The normal startup attaches these children. This transport test never builds a map.
	for item in [hud, api, old_api, action_ring, story_flow]:
		if item is Node and item.get_parent() == null:
			item.free()
	modal_body = VBoxContainer.new()
	add_child(modal_body)

func request(_path: String, _payload: Variant = null, _idempotency_key := "") -> Dictionary:
	attempts += 1
	return {"httpStatus":503, "transportFailure":true}

func send_request(_path: String, _payload: Variant = null, _foreground := true, _timeout_seconds := 12.0, _idempotency_key := "", _host := "", _is_current := Callable(), _extra_headers := PackedStringArray(), _session_override := "") -> Dictionary:
	await answer
	return result
