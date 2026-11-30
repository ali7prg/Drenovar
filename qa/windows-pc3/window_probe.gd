extends SceneTree
var ui: Node
var dir := ""
func _initialize() -> void:
    root.disable_3d = true
    dir = OS.get_environment("QA_PROBE")
    run.call_deferred()

func run() -> void:
    ui = load("res://main.tscn").instantiate()
    ui.endpoint = "http://127.0.0.1:9"
    root.add_child(ui)
    var deadline := Time.get_ticks_msec()+90000
    while (not ui.launch_done or not is_instance_valid(ui.stage) or ui.scene_loading) and Time.get_ticks_msec()<deadline:
        await process_frame
    ui.close_modal()
    if OS.get_environment("QA_PHASE") == "restore":
        print("PROBE_RESTORED ",root.position," size=",root.size," mode=",root.mode)
        quit()
        return
    ui.pc_profile.set_fullscreen(false)
    for i in 5: await process_frame
    root.size=Vector2i(1024,600)
    for i in 8: await process_frame
    report("ready")
    var prev := ""
    while true:
        await process_frame
        var cmd := FileAccess.get_file_as_string(dir+"/cmd").strip_edges() if FileAccess.file_exists(dir+"/cmd") else ""
        if cmd == prev: continue
        prev=cmd
        if cmd=="world":
            ui.show_scene("world")
            while ui.scene_loading: await process_frame
            ui.close_modal()
            ui.stage.zoom=76.0
        for i in 5: await process_frame
        report(cmd)

func report(id: String) -> void:
    var cfg:=ConfigFile.new()
    cfg.load("user://pc_display.cfg")
    var d={"point":id,"map":ui.map_name,"zoom":ui.stage.zoom,"target_x":ui.stage.target.x,"target_z":ui.stage.target.z,"modal":ui.modal.visible,"window":str(root.position),"size":str(root.size),"saved":str(cfg.get_value("window","position",Vector2i(-1,-1))),"focus":root.has_focus()}
    var f:=FileAccess.open(dir+"/"+id+".json",FileAccess.WRITE)
    f.store_string(JSON.stringify(d))
    print("PROBE ",JSON.stringify(d))
