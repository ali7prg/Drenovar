extends SceneTree
## Build 1035: bakes the river's ripple normal map, res://assets/river/ripple_normal.res (256², RG8 slopes +
## mipmaps, zstd-compressed resource; loads without an import step). The height field is a sum of
## periodic waves with integer wave vectors (seamless by construction, no 8-bit height steps): small wind
## chop in all directions with a lean across the wind, tilted to the short waves. The slopes are analytic.
##   godot --headless --path godot/project -s src/river/tools/make_ripple_normal.gd

const SIZE := 256
const OUT := "res://assets/river/ripple_normal.res"
const WAVES := 180


func _initialize() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1035
	var waves: Array = []   # [kx, ky (cycles per tile), amplitude, phase]
	while waves.size() < WAVES:
		# small wind chop (wavelength 1/56..1/9 of the tile: ~8..55 cm on the river): wave vectors in all
		# directions with a lean across the wind, a spectrum tilted to the short waves, so the sum breaks up
		# into short crossing crests (no long coherent ridges, no "cloth")
		var k := rng.randf_range(9.0, 56.0)
		var angle := rng.randf_range(-1.1, 1.1) if rng.randf() < 0.55 else rng.randf_range(-PI, PI)
		var kx := roundf(sin(angle) * k)
		var ky := roundf(cos(angle) * k)
		if Vector2(kx, ky).length() < 8.5:
			continue
		waves.append([kx, ky, pow(Vector2(kx, ky).length(), -0.55) * rng.randf_range(0.4, 1.0), rng.randf() * TAU])
	var gx := PackedFloat32Array()
	var gy := PackedFloat32Array()
	gx.resize(SIZE * SIZE)
	gy.resize(SIZE * SIZE)
	var peak := 0.0
	for y in SIZE:
		for x in SIZE:
			var sx := 0.0
			var sy := 0.0
			for w: Array in waves:
				var kx: float = w[0]
				var ky: float = w[1]
				var arg: float = TAU * (kx * x + ky * y) / SIZE + float(w[3])
				var d: float = -sin(arg) * float(w[2]) * TAU
				sx += d * kx
				sy += d * ky
			gx[y * SIZE + x] = sx
			gy[y * SIZE + x] = sy
			peak = maxf(peak, maxf(absf(sx), absf(sy)))
	# normalised by 2.6 × the RMS slope (not the rare peak of 180 summed waves), clipped: a full-range chop
	var sum := 0.0
	for i in gx.size():
		sum += gx[i] * gx[i] + gy[i] * gy[i]
	var scale := 2.6 * sqrt(sum / (2.0 * gx.size()))
	var image := Image.create(SIZE, SIZE, false, Image.FORMAT_RG8)
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			image.set_pixel(x, y, Color(0.5 + 0.5 * clampf(gx[i] / scale, -1.0, 1.0), 0.5 + 0.5 * clampf(gy[i] / scale, -1.0, 1.0), 0.0))
	image.generate_mipmaps()
	var texture := ImageTexture.create_from_image(image)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT.get_base_dir()))
	var error := ResourceSaver.save(texture, OUT, ResourceSaver.FLAG_COMPRESS)
	print("RIPPLE_NORMAL %s %s (%d waves, peak slope %.2f, scale %.2f)" % [OUT, error_string(error), WAVES, peak, scale])
	quit(0 if error == OK else 1)
