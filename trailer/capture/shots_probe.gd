extends Node
## Look and cost of graphics settings on this renderer: one framing, several settings, PNG each.
var d: Node
func _init(director: Node) -> void:
	d = director

func graphics() -> Node:
	return d.root.find_child("PcGraphics", true, false)

func grab(label: String) -> void:
	for i in 2:
		var t := Time.get_ticks_msec()
		await d.frames(1)
		d.log_line("LOOK %s frame %d: %d ms" % [label, i, Time.get_ticks_msec() - t])
	await RenderingServer.frame_post_draw
	d.root.get_texture().get_image().save_png(d.session.path_join("look_%s.png" % label))

func look() -> void:
	d.hud(false)
	var s: Node = d.stage()
	d.cam_set(s.target, 30.0)
	await d.frames(2)
	graphics().set_level("light")
	await grab("light")
	graphics().set_level("balanced")
	await grab("balanced")
	d.root.msaa_3d = Viewport.MSAA_DISABLED
	d.root.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA
	await grab("balanced_smaa")
	d.root.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	d.root.scaling_3d_scale = 0.77
	d.root.fsr_sharpness = 0.3
	await grab("balanced_smaa_fsr077")
	d.root.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	d.root.scaling_3d_scale = 1.0
	graphics().set_level("high")
	await grab("high")
