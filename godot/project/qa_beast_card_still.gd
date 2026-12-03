extends SceneTree
## A creature card head on its own (src/beast_card.gd), every species, both modes (bursting out of
## the card; contained, as the forest site shows its guardian), for a quick look without the game:
##   xvfb-run -a godot --path godot/project --rendering-driver opengl3 -s qa_beast_card_still.gd -- --shots=/abs/dir
const BeastCard = preload("res://src/beast_card.gd")
const UiKit = preload("res://src/ui_kit.gd")

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var shots := "user://beast_card_still"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--shots="):
			shots = arg.trim_prefix("--shots=")
	DirAccess.make_dir_recursive_absolute(shots)
	root.size = Vector2i(1366, 630)
	var back := ColorRect.new()
	back.color = Color("#e9dcc0")
	back.size = Vector2(1366, 630)
	root.add_child(back)
	var x := 20.0
	for species in ["tenerys", "kamneklyk", "velkor", "kornelom"]:
		for contained in [false, true]:
			var card := BeastCard.new(species, 3 if contained else 1, "III" if contained else "I", "" if contained else "150 : 60 · 51")
			card.contained = contained
			card.pointer_gap = -1.0 if contained else 12.0
			card.size = Vector2(300, BeastCard.FRAME_HEIGHT)
			card.position = Vector2(x, 170 if not contained else 420)
			root.add_child(card)
		x += 335.0
	for i in 40:
		await process_frame
	root.get_texture().get_image().save_png(shots.path_join("cards.png"))
	print("QA_BEAST_CARD_STILL saved")
	quit(0)
