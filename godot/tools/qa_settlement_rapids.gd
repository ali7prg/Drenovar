extends SceneTree
## Numeric checks for the river refinement. An optional --before=... argument
## accepts the bank script from pass5 for a seeded, transform-by-transform diff.
const Banks = preload("res://src/river/river_banks.gd")
const Bridge = preload("res://src/river/river_bridge.gd")
const Shape = preload("res://src/river/river_shape.gd")
const Water = preload("res://src/river/river_water.gd")
const Pools = preload("res://src/forest_rescue/world/forest_water.gd")
const Profile = preload("res://src/map_profile.gd")

class Walls extends RefCounted:
	var visible := false
	func surfaces()->Dictionary:
		return {}
	func batch(_node,_kind,_mesh,_mat,_xf):
		pass

class Stage extends Node3D:
	var walls := Walls.new()
	var data := {"cityDetails":{"mossy_rocks":"rocks","tall_reeds":"reeds"}}
	var scenery_material: Material
	var captures := {}
	func batch_model(_parent,kind,xf,_appearance,_layer):
		captures[kind] = xf.duplicate()

var errors := 0
var checks := 0


func test(ok: bool, label: String):
	print("OK " if ok else "FAIL ",label)
	checks += 1
	if not ok:
		errors += 1


func _initialize():
	call_deferred("run")


func check_placements(before: Script):
	var stage := Stage.new()
	root.add_child(stage)
	var count := Banks.build(stage)
	var rocks: Array = stage.captures.rocks
	var reeds: Array = stage.captures.reeds
	var overlap := 0
	for xf: Transform3D in rocks:
		if xf.origin.z < Banks.LANDING_Z and xf.origin.y > Banks.DECK_Y:
			overlap += 1
	test(count.rocks>25 and overlap==0, "city rocks=%d reeds=%d duplicates above cascade=%d"%[rocks.size(),reeds.size(),overlap])
	if before:
		var old := Stage.new()
		root.add_child(old)
		before.build(old)
		var missing := []
		var before_rocks: Array = old.captures.rocks
		for xf in before_rocks:
			if not rocks.has(xf):
				missing.append(xf.origin)
		print("delta ",missing)
		test(missing.size()==1 and missing[0].distance_to(Vector3(23.37742,6.22437,-60.8131))<0.0002,
			"sole removed placement is the occluding duplicate")
		test(rocks.size()+1==before_rocks.size() and reeds==old.captures.reeds,"other bank transforms and all reeds unchanged")
		old.free()
	stage.free()


func check_bridge():
	var node := Bridge.build(Vector3(90.482,1.1,20),StandardMaterial3D.new())
	var arrays := node.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var shade: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var min_side := 1.0
	var max_cap := 0.0
	for i in vertices.size():
		var h := vertices[i].y - Bridge.DECK_TOP
		if h > 1.55:
			max_cap = maxf(max_cap,shade[i].a)
		elif h > 0.35:
			min_side = minf(min_side,shade[i].a)
	test(max_cap >= 0.98 and min_side < 0.4, "handrail and upright caps separate from the deck")
	var cap_width := 0.0
	var pile_width := 0.0
	var min_margin := INF
	for v in vertices:
		if v.y>Bridge.DECK_TOP+0.001:
			min_margin = minf(min_margin,absf(v.z)-Bridge.HALF_WIDTH)
		if absf(v.x)>0.28 or v.z<1.55:
			continue
		if v.y>Bridge.DECK_TOP+1.28:
			cap_width = maxf(cap_width,2*absf(v.x))
		if absf(v.y-(Shape.WATER_LEVEL+.28))<0.0001:
			pile_width = maxf(pile_width,2*absf(v.x))
	var faces: int = arrays[Mesh.ARRAY_INDEX].size()/3
	test(node.mesh.get_surface_count()==1 and faces==3668,"bridge surface count 1, triangles=%d"%faces)
	test(cap_width>.35 and pile_width>.49 and min_margin>0.01,
		"middle cap=%.3f m pile foot=%.3f m deck margin=%.3f m"%[cap_width,pile_width,min_margin])
	node.free()


func check_wake():
	var image := Image.create(Water.WAKE_SIZE,Water.WAKE_SIZE,false,Image.FORMAT_RG8)
	var p := Vector2(43.5,-20)
	var r := 1.1
	Water._stamp_wake(image,p,r)
	var axis := Vector2(Shape.center(p.y+2.0)-Shape.center(p.y-2.0),4).normalized()
	var front := 0.0
	var rear := 0.0
	var left := 0.0
	var right := 0.0
	var used := image.get_used_rect()
	for y in range(used.position.y,used.end.y):
		for x in range(used.position.x,used.end.x):
			var q := Water.WAKE_ORIGIN+(Vector2(x,y)+Vector2(.5,.5))/Water.TEXELS_PER_M-p
			var v := image.get_pixel(x,y)
			if v.r < .035:
				continue
			front = minf(front,q.dot(axis))
			rear = maxf(rear,q.dot(axis))
			if q.cross(axis)<0:
				left+=v.r
			else:
				right+=v.r
	test(rear>2.45 and front<-.6 and rear<4.0,"wake extent downstream=%.3f m upstream=%.3f m"%[rear,-front])
	test(absf(left-right)>.5 and minf(left,right)>4.0,"asymmetric wake, integrated foam %.2f/%.2f"%[left,right])
	test(Pools.PLUME_RADIUS>4.5 and absf(Pools.TAIL.y-Banks.LANDING_Z)>Pools.PLUME_RADIUS+Banks.STAGE_WIDTH*.5,
		"plume radius=%.2f m crest centred above ferry"%Pools.PLUME_RADIUS)


func run():
	var before: Script
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--before="):
			before=load(arg.trim_prefix("--before="))
	for version in ["1036","1035"]:
		Profile.configure(version)
		print("PROFILE ",version)
		check_placements(before)
		check_bridge()
		check_wake()
	print("WATER4_QA checks=",checks," failed=",errors)
	quit(1 if errors else 0)
