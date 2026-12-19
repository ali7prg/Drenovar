extends SceneTree
## Settlement fog boundary regression. In addition to qa_fog_1035.gd, check
## the off-map woodland at the wider city zoom and the server confirmation.
## godot --headless --path godot/project -s /absolute/path/godot/tools/qa_settlement_fog.gd
## Omit --headless to also measure the shell's pixels with a real renderer.

const Fog = preload("res://src/forest_rescue/world/forest_fog.gd")
const Edge = preload("res://src/fog/edge_clouds.gd")
const CameraOffset := Vector3(75, 83, 75)
const SunAngles := Vector3(-43, -65, 0)

var fog: Fog
var checks := 0
var failures := 0


class Fence:
	var radii := PackedFloat32Array()
	var center := Vector2(-5, 0)
	var visible := true
	var gates: Array[int] = [18]

	func _init() -> void:
		radii.resize(144)
		radii.fill(53.0)

	func wall_point(i: int) -> Vector2:
		return center + Vector2.from_angle(i * TAU / radii.size()) * radii[i]


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)


func flat_ground(_x: float, _z: float) -> float:
	return 3.8


func check_visible_region(open: bool, label: String) -> void:
	check(fog.valley_open() == open, label + " valley flag")
	check(fog.shells.size() == 1, label + " single shell")
	var expected := Fog.VALLEY_HALF if open else 0.0
	check(is_equal_approx(fog.materials[0].get_shader_parameter("valley_half"), expected), label + " shell")
	check(is_equal_approx(fog.receivers[0].get_shader_parameter("fog_valley_half"), expected), label + " receiver")
	for p in [Vector2(131, 30), Vector2(10, -188), Vector2(-206, 26), Vector2(-48, 210)]:
		check((fog.coverage_range(p.x, p.y).y < 0.001) == open, label + " ground " + str(p))
		check(fog.tree_kept(p.x, p.y, 11.0) == open, label + " trees " + str(p))
	check(fog.coverage_range(242, 0).x > 0.98, label + " distant rim")


func check_gates() -> void:
	# A new road can move an opening without changing a single radius.
	var fence := Fence.new()
	var state := fog.state_image.get_data()
	for plan in [[18], [0, 54, 90, 126], [], [18]]:
		fence.gates.assign(plan)
		fog.set_yard(fence)
		var expected := PackedVector2Array()
		expected.resize(4)
		for i in plan.size():
			expected[i] = (fence.wall_point(plan[i]) - fence.center).normalized()
		for mat in [fog.materials[0], fog.receivers[0]]:
			check(mat.get_shader_parameter("fog_gate_dirs") == expected, "gate directions " + str(plan))
	check(state == fog.state_image.get_data(), "gate shift preserves both visibility and deck")


func check_light_inputs() -> void:
	var shell: ShaderMaterial = fog.materials[0]
	var leaves: ShaderMaterial = fog.receivers[0]
	for mat in [shell, leaves]:
		check(not mat.shader.get_shader_uniform_list().is_empty(), "shader parsed " + mat.shader.resource_path)
	fog.refresh_quality()
	for key in ["dome_tex", "noise3d", "body_color", "quality", "churn_speed"]:
		var value: Variant = shell.get_shader_parameter(key)
		check(value != null and value == leaves.get_shader_parameter(key), "shared cloud field " + key)
	check(shell.get_shader_parameter("noise_tex") == leaves.get_shader_parameter("fog_noise_tex"), "same billows on foliage")
	fog.set_reduced_motion(true)
	check(leaves.get_shader_parameter("churn_speed") == 0.0, "crown breathing stops with the shell")
	fog.set_reduced_motion(false)
	check(leaves.get_shader_parameter("churn_speed") == Fog.CHURN, "crown breathing restored")


func wait_target() -> void:
	var deadline := Time.get_ticks_msec() + 15000
	while fog.target_pending() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(not fog.target_pending(), "projection completed")


func image_at(target: Vector3, size: float, camera: Camera3D) -> Image:
	camera.size = size
	camera.position = target + CameraOffset * 1.24
	camera.look_at(target, Vector3.UP)
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func check_crown(camera: Camera3D, town: PackedByteArray) -> void:
	# A tree at the front gate can straddle the diagonal of the first
	# hidden cell. Isolate the receiver 3 m above a level, known floor.
	var probe := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(11, 11)
	probe.mesh = plane
	probe.position = Vector3(56, 6.8, 52)
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = """
shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"
varying vec3 world;
uniform bool local_light = false;
void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float close = fog_close(PROJECTION_MATRIX);
	float amount = fog_receive(world, 0.0, close).x;
	ALBEDO = local_light ? amount * fog_leaf_tint(world, amount, 0.0, close) : vec3(amount);
}
"""
	probe.material_override = mat
	root.add_child(probe)
	var previous := fog.receivers
	fog.set_receivers([mat])
	fog.visible = false
	var frame := await image_at(probe.position, 123.0, camera)
	var scale := Vector2(frame.get_size()) / root.get_visible_rect().size
	var left := Vector2i(camera.unproject_position(probe.position - Vector3.RIGHT) * scale)
	var right := Vector2i(camera.unproject_position(probe.position + Vector3.RIGHT) * scale)
	var near := frame.get_pixelv(left).r
	var far := frame.get_pixelv(right).r
	check(minf(near, far) > 0.60 and absf(near - far) < 0.20, "continuous bank across x=56 (%.3f %.3f)" % [near, far])
	mat.set_shader_parameter("local_light", true)
	# The low card cuts the fog deck by the gate. Below the deck the
	# receiver adds no light: the shell draws in front of it. Compare the
	# actual composite, then put all 25 samples above the deck and check
	# that the receiver alone reproduces the same light and shadow.
	for height in [4.4, 5.8]:
		probe.position = Vector3(50, height, 52)
		probe.visible = false
		fog.visible = true
		var from_shell := await image_at(probe.position, 123.0, camera)
		probe.visible = true
		var together := await image_at(probe.position, 123.0, camera)
		fog.visible = false
		var from_leaves := await image_at(probe.position, 123.0, camera)
		var lit := 0
		var error := 0.0
		for i in range(-2, 3):
			for j in range(-2, 3):
				var p := probe.position + Vector3(i, 0, j) * 0.5
				var at := Vector2i(camera.unproject_position(p) * scale)
				if from_leaves.get_pixelv(at).v > 0.02:
					lit += 1
				var reference := from_shell.get_pixelv(at)
				error = maxf(error, channel_error(together.get_pixelv(at), reference))
				if height == 5.8:
					error = maxf(error, channel_error(from_leaves.get_pixelv(at), reference))
		if height == 4.4:
			check(lit > 0 and lit < 25, "probe intersects the fog deck")
		else:
			check(lit == 25, "all upper samples exercise the foliage receiver")
		check(error < 0.03, "cloud colour on 25 rays at y=%.1f, error %.5f" % [height, error])
		print("FOG_CONTACT y=", height, " lit=", lit, " max_channel_delta=", error)
	probe.position = Vector3(56, 6.8, 52)
	mat.set_shader_parameter("local_light", false)
	var explored := town.duplicate()
	Fog.stamp_disc(explored, Vector2(58, 50), 24.0)
	fog.confirm_valley(explored, true)
	fog.set_target(explored, town, false)
	frame = await image_at(probe.position, 123.0, camera)
	check(maxf(frame.get_pixelv(left).r, frame.get_pixelv(right).r) < 0.02, "scouted bank clears on foliage")
	print("FOG_CROWN x55=", near, " x57=", far, " cleared=", frame.get_pixelv(right).r)
	fog.visible = true
	fog.set_receivers(previous)
	probe.free()


func channel_error(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


func check_pixels(town: PackedByteArray) -> void:
	# Isolate the shell against black. The pixels are used only for assertions.
	root.size = Vector2i(900, 600)
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.far = 500.0
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	camera.environment.background_color = Color.BLACK
	root.add_child(camera)
	camera.current = true
	var frame := await image_at(Vector3(7.45, 0, 2.15), 185, camera)
	var residual := 0
	for y in range(0, frame.get_height(), 2):
		for x in range(0, frame.get_width(), 2):
			if frame.get_pixel(x, y).v > 0.02:
				residual += 1
	check(residual == 0, "fully explored overview has no cloud pixels (%d)" % residual)
	fog.confirm_valley(town, false)
	fog.set_target(town, PackedByteArray(), false)
	fog.set_reduced_motion(true)
	var target := Vector3(-1, 0, 3.9)
	frame = await image_at(target, 123, camera)
	check(frame.get_pixel(25, 40).v > 0.1 and frame.get_pixel(840, 50).v > 0.1, "closed outer forest")
	check(frame.get_pixel(25, 40).r > frame.get_pixel(25, 40).b, "warm western scattering")
	check(frame.get_pixel(845, 540).b > frame.get_pixel(845, 540).r, "cool shaded bank")
	var fence := Fence.new()
	var leaking := 0
	var scaler := Vector2(frame.get_size()) / root.get_visible_rect().size
	for i in fence.radii.size():
		var p := fence.wall_point(i)
		var at := Vector2i(camera.unproject_position(Vector3(p.x, 3.8, p.y)) * scaler)
		if frame.get_pixelv(at).v > 0.02:
			leaking += 1
	check(leaking == 0, "mist crosses wall at %d samples" % leaking)
	var still := await image_at(target, 123, camera)
	check(frame.get_data() == still.get_data(), "reduced motion holds every cloud pixel")
	print("FOG_PIXELS rim_samples=", residual, " wall_samples=", leaking, " renderer=", RenderingServer.get_current_rendering_method())
	fence.visible = false
	fog.set_yard(fence)
	var clear := Vector3(40, 3.8, 0)
	var corner := Vector3(51, 3.8, 51)
	frame = await image_at(target, 123, camera)
	check(frame.get_pixelv(Vector2i(camera.unproject_position(clear) * scaler)).v < 0.02, "unwalled yard stays clear")
	check(frame.get_pixelv(Vector2i(camera.unproject_position(corner) * scaler)).v > 0.15, "rounded unwalled fringe")
	check(fog.coverage_range(51, 51) == Vector3.ZERO and fog.target_bits == town, "unwalled exploration unchanged")
	fence.visible = true
	fog.set_yard(fence)
	await check_crown(camera, town)


func run() -> void:
	fog = Fog.new()
	root.add_child(fog)
	fog.set_yard(Fence.new())
	fog.build(flat_ground, Basis.from_euler(SunAngles * PI / 180.0).z)
	var receiver := ShaderMaterial.new()
	receiver.shader = preload("res://src/forest_rescue/world/forest_impostor.gdshader")
	fog.set_receivers([receiver])
	var town := Fog.default_town_bits()
	var full := town.duplicate()
	full.fill(255)
	var partial := full.duplicate()
	partial[0] = 254
	var saved := partial.duplicate()
	fog.confirm_valley(full, false)
	fog.set_target(full, town, false)
	check_visible_region(false, "locked")
	fog.confirm_valley(PackedByteArray([255]), true)
	fog.set_target(full, town, false)
	check_visible_region(false, "malformed")
	fog.confirm_valley(partial, true)
	fog.set_target(full, town, false)
	check_visible_region(false, "temporary lead over last cell")
	fog.confirm_valley(full, true)
	fog.set_target(partial, town, false)
	check_visible_region(false, "held corridor")
	fog.set_target(full, town, true)
	await wait_target()
	fog.finish_now()
	check_visible_region(true, "confirmed full map")
	check(not fog.revealing and is_equal_approx(fog.reveal_t, 1.0), "release settled")
	fog.set_target(full, town, true)
	fog.confirm_valley(partial, true)
	fog.set_target(partial, town, false)
	await wait_target()
	check_visible_region(false, "newer partial supersedes queued full")
	check(partial == saved and fog.target_bits == saved, "source projection is unchanged")
	check(fog.coverage_range(-110, -110).x > 0.35, "remaining cell stays covered")
	fog.set_target_sdf(Edge.clear_sdf)
	check_visible_region(false, "city without the adventure")
	check(fog.coverage_range(-100, 60).z < 0.001, "legacy known land stays clear")
	fog.confirm_valley(full, true)
	fog.set_target(full, town, false)
	check_visible_region(true, "restore")
	check_gates()
	check_light_inputs()
	if DisplayServer.get_name() != "headless":
		await check_pixels(town)
	print("QA_SETTLEMENT_FOG checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)
