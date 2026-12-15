extends SceneTree
const Profile = preload("res://src/map_profile.gd")
const Shape = preload("res://src/river/river_shape.gd")
## Same synthetic cases as qa_tenerys.gd. Sample a full cycle at 20 Hz.
var folder := OS.get_environment("DRENOVAR_RIVER_CASES")
var count:=0
var fails:=0
var wet:=0
var measured:=0
func _initialize(): call_deferred("run")
func patrol(stage,row,build,level) -> void:
	var e:Dictionary=row.targets.filter(func(x): return int(x.level)==level)[0].duplicate(true)
	e.spawnedAt=0
	e.status="alive"
	stage.target=stage.point(e.position)
	stage.zoom=30
	stage.update_camera(0,true)
	var st={"armies":[],"encounters":[e]}
	var samples:=0
	var wetcenter:=0
	var wetedge:=0
	var minedge:=INF
	var minmesh:=INF
	var minat:Vector3
	var maxpush:=0.0
	var maxspeed:=0.0
	var maxgap:=0.0
	var last:=Vector3.INF
	for k in 401:
		stage.present_creatures(st,50.0*k,0.05)
		var beast=stage.creatures.get_node_or_null(str(e.id))
		if not beast or not beast.visible: continue
		var p:Vector3=beast.global_position
		var yaw:float=beast.rotation.y-stage.CREATURE_YAW
		var body:Vector2=stage.creature_body(e)
		if last!=Vector3.INF:maxspeed=maxf(maxspeed,Vector2(p.x-last.x,p.z-last.z).length()*20)
		last=p
		var marker:Vector3=stage.creature_markers[0].position
		maxpush=maxf(maxpush,Vector2(p.x-marker.x,p.z-marker.z).length())
		var my:float=stage.townsfolk.terrain_y(p.x,p.z)
		maxgap=maxf(maxgap,absf(p.y-my))
		if p.y<Shape.WATER_LEVEL or my<Shape.WATER_LEVEL:wetcenter+=1
		samples+=1
		var in_water:=false
		for i in 32:
			var off=Vector3(body.y*cos(TAU*i/32.),0,body.x*sin(TAU*i/32.)).rotated(Vector3.UP,yaw)
			var q=stage.ground_point(p+off)
			var y:float=stage.townsfolk.terrain_y(q.x,q.z)
			if y<minmesh: minmesh=y
			if q.y<minedge:
				minedge=q.y
				minat=q
			if y<Shape.WATER_LEVEL or q.y<Shape.WATER_LEVEL:in_water=true
		if in_water:wetedge+=1
	count+=1
	measured+=samples
	wet+=wetcenter
	if samples!=401 or wetcenter or wetedge or maxspeed>stage.FieldBeasts.CATCH_SPEED+0.01:fails+=1
	print(build," ",row.name," t",level," n=",samples," wet=",wetcenter," edge=",wetedge," min=",minat," mesh=%.3f speed=%.2f push=%.2f gap=%.3f"%[minmesh,maxspeed,maxpush,maxgap])
func run():
	root.size=Vector2i(1366,630)
	var stage_script=load("res://src/landscape.gd")
	for build in ["1035","1036"]:
		Profile.configure(build)
		var data:Dictionary=JSON.parse_string(FileAccess.get_file_as_string("res://assets/game.json"))
		if not folder.is_absolute_path() or not FileAccess.file_exists(folder.path_join("river-"+build+".json")):
			push_error("Generate both files using qa_tenerys_cases.mjs")
			quit(2)
			return
		var cases:Array=JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("river-"+build+".json")))
		var stage=stage_script.new()
		root.add_child(stage)
		var state:Dictionary=data.demo.duplicate(true)
		state.armies=[]
		await stage.setup(data,state,"city",{})
		while not stage.attach_townsfolk():await process_frame
		if OS.get_environment("DRENOVAR_RIVER_FOREST")=="1": await stage.attach_forest_world()
		for row in cases:
			if not str(row.name).ends_with("l2u4"):continue
			state.city=row.city
			state.encounters=row.targets
			stage.present(state)
			while not stage.town_plan_tasks.is_empty(): await process_frame
			for level in [1,2,3]:
				patrol(stage,row,build,level)
		stage.queue_free()
		await process_frame
		await process_frame
	print("PATROL_QA cases=",count," failed=",fails," root_wet=",wet,"/",measured)
	quit(0 if fails==0 and count==18 else 1)
