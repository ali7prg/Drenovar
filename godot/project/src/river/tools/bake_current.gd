extends SceneTree
## Two periodically wrapped masks for light on the river. Red holds short,
## bowed wave crests, green holds threads of air caught in the current.
## Coordinates are metres along the channel, independent of the camera.
## godot --headless --path godot/project -s src/river/tools/bake_current.gd
const DIM := 512
const WIDTH := 14.0
const LENGTH := 25.0
const PATH := "res://assets/river/current.res"

var field := Image.create(DIM, DIM, false, Image.FORMAT_RG8)
var rng := RandomNumberGenerator.new()


func fleck(center: Vector2, radius: Vector2, angle: float, bend: float, strength: float, air: bool) -> void:
	var axis := Vector2.from_angle(angle)
	var side := axis.orthogonal()
	var span := axis.abs() * radius.x + side.abs() * radius.y * (1.0 + absf(bend))
	var scale := Vector2(DIM / WIDTH, DIM / LENGTH)
	var lo := Vector2i(((center - span) * scale).floor())
	var hi := Vector2i(((center + span) * scale).ceil())
	for y in range(lo.y, hi.y):
		for x in range(lo.x, hi.x):
			var d := (Vector2(x, y) + Vector2(0.5, 0.5)) / scale - center
			var u := d.dot(axis) / radius.x
			var v := d.dot(side) / radius.y - bend * (1.0 - u * u)
			var norm := u * u + v * v
			if norm > 1.0:
				continue
			var texel := Vector2i(posmod(x, DIM), posmod(y, DIM))
			var old := field.get_pixelv(texel)
			var weight := (1.0 - smoothstep(0.04, 1.0, norm)) * strength
			if air:
				old.g = maxf(old.g, weight)
			else:
				old.r = maxf(old.r, weight)
			field.set_pixelv(texel, old)


func _initialize() -> void:
	rng.seed = 103625
	# The light breaks into small groups of parallel glints with a short
	# dark interval between neighbouring wave fronts.
	for group in 210:
		var c := Vector2(rng.randf() * WIDTH, rng.randf() * LENGTH)
		var angle := rng.randf_range(-0.45, 0.58)
		var gain := rng.randf_range(0.38, 1.0)
		for i in rng.randi_range(2, 5):
			var radius := Vector2(rng.randf_range(0.12, 0.65), rng.randf_range(0.05, 0.155))
			fleck(c, radius, angle + rng.randf_range(-0.18, 0.18), rng.randf_range(-0.85, 0.32),
				gain * rng.randf_range(0.45, 1.0), false)
			c += Vector2(rng.randf_range(-0.37, 0.37), rng.randf_range(0.10, 0.34)).rotated(angle)
	# Trails of unequal bubbles align with the flow, breaking up downstream.
	for group in 155:
		var c := Vector2(rng.randf() * WIDTH, rng.randf() * LENGTH)
		var a := PI * 0.5 + rng.randf_range(-0.23, 0.23)
		var radii := Vector2(rng.randf_range(0.38, 1.84), rng.randf_range(0.073, 0.26))
		var bend := rng.randf_range(-1.0, 1.0)
		var gain := rng.randf_range(0.57, 1.0)
		fleck(c, radii, a, bend, gain * 0.75, true)
		for i in rng.randi_range(4, 11):
			var u := rng.randf_range(-1.27, 1.33)
			var q := c + Vector2(u * radii.x, radii.y * (bend * (1.0 - u * u) + rng.randfn(0, 0.8))).rotated(a)
			var r := rng.randf_range(0.032, 0.127)
			fleck(q, Vector2(r * rng.randf_range(1.1, 2.6), r), a, 0, gain, true)
	field.generate_mipmaps()
	var err := ResourceSaver.save(ImageTexture.create_from_image(field), PATH, ResourceSaver.FLAG_COMPRESS)
	print("CURRENT ", error_string(err), " ", field.get_size(), " levels=", field.get_mipmap_count() + 1)
	quit(int(err != OK))
