extends SceneTree
var out: String
var folder: String
var ui: Node
class Pointer extends Control:
	var held := false
	func _draw() -> void:
		if held:
			draw_circle(Vector2.ZERO,17,Color(0.95,0.71,0.28,0.36))
			draw_arc(Vector2.ZERO,17,0,TAU,48,Color("#ffe2a1"),2,true)
		var p:=PackedVector2Array([Vector2.ZERO,Vector2(0,21),Vector2(5,16),Vector2(9,25),Vector2(13,23),Vector2(9,14),Vector2(17,14)])
		draw_colored_polygon(p,Color.WHITE)
		p.append(Vector2.ZERO)
		draw_polyline(p,Color("#252a25"),1.8,true)

func _initialize():
	call_deferred("run")

func run():
	var args=OS.get_cmdline_user_args()
	folder=args[0];out=args[1]
	DirAccess.make_dir_recursive_absolute(out)
	root.mode=Window.MODE_WINDOWED
	root.content_scale_mode=Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size=Vector2i(1280,720);root.size=Vector2i(1280,720)
	RenderingServer.directional_shadow_atlas_set_size(1024,true)
	var lang=load("res://src/i18n/loc.gd")
	lang.setup();lang.choose("en")
	var fixture=JSON.parse_string(lang.localize_json(FileAccess.get_file_as_string(folder.path_join("preview-fixture.json"))))
	# Attach the shipped main script after the node's ready notification so capture
	# can initialize the actual HUD against the offline preview fixture.
	ui=Node.new();root.add_child(ui);ui.set_script(load("res://src/main.gd"))
	ui.set_process(false);ui.set_process_input(false)
	ui.data=JSON.parse_string(lang.localize_json(FileAccess.get_file_as_string("res://assets/game.json")))
	var art=JSON.parse_string(FileAccess.get_file_as_string("res://assets/city/architecture-v6/manifest.json"))
	for t in art.levels:
		if not ui.data.levelModels.has(t):ui.data.levelModels[t]={}
		ui.data.levelModels[t].merge(art.levels[t],false)
	ui.state=ui.data.demo.duplicate(true)
	ui.state.v6=fixture.v6;ui.state.economy_version=fixture.catalogue.economy_version
	ui.v6_panels.catalogue=fixture.catalogue
	ui.add_child(ui.hud);ui.build_ui()
	root.msaa_3d=Viewport.MSAA_DISABLED
	root.screen_space_aa=Viewport.SCREEN_SPACE_AA_DISABLED
	await ui.v6_panels.inspect("B01")
	var stage=ui.modal_hero.get_node_or_null("BuildingStage")
	if not is_instance_valid(stage):
		printerr("No native upgrade stage");quit(2);return
	for n in 180:
		await process_frame
		if stage.viewport:stage.viewport.msaa_3d=Viewport.MSAA_DISABLED
		if stage.models_placed>=2 and n>12:break
	if stage.models_placed!=2:
		root.get_texture().get_image().save_jpg(out.path_join("problem.jpg"));printerr("Missing models ",stage.models_placed," path ",stage.paths," vis ",stage.is_visible_in_tree()," proc ",stage.is_processing()," size ",stage.size," lv ",stage.levels," modal ",ui.modal.visible," hud ",ui.hud.visible);quit(3);return
	var rect:Rect2=stage.get_global_rect()
	var anchor=rect.position+rect.size*Vector2(.67,.53)
	var dx=minf(rect.size.x*.23,230)
	var overlay=CanvasLayer.new();overlay.layer=95;root.add_child(overlay)
	var cursor=Pointer.new();cursor.mouse_filter=Control.MOUSE_FILTER_IGNORE;overlay.add_child(cursor)
	var prev:Vector2=anchor
	var initial=stage.spin;var end_right=0.0;var end_left=0.0
	print("CAPTURE START OS=",OS.get_name()," levels=",stage.levels," models=",stage.models_placed," rect=",rect," anchor=",anchor)
	for i in 128:
		var pos:Vector2=anchor
		if i>=20 and i<60:pos.x+=dx*smoothstep(0.,1.,float(i-20)/39.)
		elif i>=60 and i<72:pos.x+=dx
		elif i>=72 and i<109:pos.x+=dx*(1.-1.6*smoothstep(0.,1.,float(i-72)/36.))
		elif i>=109:pos.x-=dx*.6
		var held:bool=(i>=20 and i<61) or (i>=72 and i<110)
		var motion=InputEventMouseMotion.new()
		motion.position=pos;motion.global_position=pos;motion.relative=pos-prev
		motion.button_mask=MOUSE_BUTTON_MASK_LEFT if held else 0
		root.push_input(motion,true)
		if i in [20,61,72,110]:
			var click=InputEventMouseButton.new()
			click.button_index=MOUSE_BUTTON_LEFT;click.pressed=held;click.position=pos;click.global_position=pos
			click.button_mask=MOUSE_BUTTON_MASK_LEFT if held else 0
			root.push_input(click,true)
		cursor.position=pos;cursor.held=held;cursor.queue_redraw();prev=pos
		await process_frame
		await RenderingServer.frame_post_draw
		if i==60:end_right=stage.spin
		if i==109:end_left=stage.spin
		root.get_texture().get_image().save_jpg(out.path_join("frame-%03d.jpg"%i),.93)
	print("DRAG_RESULT ",initial," ",end_right," ",end_left)
	var passed=absf(end_right-initial)>.4 and absf(end_left-end_right)>.7
	if passed:
		var f=FileAccess.open(out.path_join("verified.txt"),FileAccess.WRITE)
		f.store_line("%s | %s | Two models | Mouse drag, right and left: %.3f %.3f %.3f"%[OS.get_name(),ui.modal_title.text,initial,end_right,end_left])
		f.close()
	quit(0 if passed else 4)
