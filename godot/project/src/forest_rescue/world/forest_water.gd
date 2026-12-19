extends Node3D
## Atlas v2 still water and the waterfall (art/01 signature features; client visuals only, the
## atlas wet bounds stay the movement truth for the server):
##   * the reedy lake: the river widening south of the bridge (atlas river.features.lake), at
##     river level, gentle marshy banks, seamless with the river channel (same depth field);
##   * the waterfall: a limestone outcrop (kit moss rock v1, stacked) on the east plateau below the
##     arena, next to the waterfall junction (lf_junction_waterfall), whose face looks at the city
##     camera; the fall drops ~5 m into a perched lily pond. (The atlas pond mark (15,-70) lies in
##     the river gorge under the arena floor patch, where a fall is edge-on or hidden for the fixed
##     camera; the visual pond sits on the plateau rim 8 m east of it, inside the junction's reveal.)
##   * a shallow reed pond among the south pines below glade 07.
## The terrain carves every body (ForestTerrain.water_bodies, see bodies()); the layout builder
## keeps trunks out and rings the shores with reeds.

const RiverBanks = preload("res://src/river/river_banks.gd")
const ForestTerrain = preload("res://src/forest_rescue/world/forest_terrain.gd")
const WATER_SHADER = preload("res://src/forest_rescue/world/forest_water.gdshader")
const Cascade = preload("res://src/forest_rescue/world/forest_cascade.gd")
const FALLS_SHADER = preload("res://src/forest_rescue/world/forest_waterfall.gdshader")

const POND_CENTER := Vector2(23.0, -64.3)
const POND_RADIUS := 3.4
## Outcrop rocks [x, z, yaw°, scale]: kit lf_env_moss_rock v1 (limestone, 9.3 × 6.5 × 5.8 m).
const OUTCROP := [
	[19.3, -68.1, 228.0, Vector3(0.64, 1.12, 0.52)],
	[17.2, -65.2, 132.0, Vector3(0.4, 0.7, 0.38)],
	[22.2, -70.0, 32.0, Vector3(0.36, 0.62, 0.34)],
	[25.4, -61.6, 300.0, Vector3(0.18, 0.22, 0.18)],
	[20.0, -61.4, 75.0, Vector3(0.16, 0.2, 0.17)],
]
const ROCK_HEIGHT := 5.76               # moss rock v1 LOD0 top (model space)
## The fall: lip on the outcrop's south-east face, facing the camera (+X +Z).
const FALLS_LIP := Vector2(20.7, -66.6)
const FALLS_FACING := Vector2(0.7071, 0.7071)
const FALLS_THROW := 1.60
const FALLS_FOOT := FALLS_LIP + FALLS_FACING * FALLS_THROW
## [offset across lip, width, lip height offset, projection from rock, noise seed].
## Leave small gaps over the lip. The fans meet in the plunge pool.
const FALLS_STREAMS := [[-1.35, 0.84, -0.29, 0.12, 0.13], [0.11, 1.90, 0.14, 0.0, 0.47], [1.74, 1.20, -0.68, 0.21, 0.81]]
## The four shallow lobes share one shore and water level, clear of the two
## routes that skirt the pines to the north and east.
const MARSH_CENTER := Vector2(68.45, 102.65)
## The sheet begins in the pool, crosses its shallow lip, then falls freely.
## The heel and fan meet the channel upstream of the two landing stages.
const OUTLET_HEAD := Vector2(21.55, -63.43)
const OUTLET_LIP := Vector2(19.45, -62.75)
const OUTLET_WIDTH := 3.65
const OUTLET_THROAT := 0.79
const OUTLET_ROLL := 0.25
const TAIL := Vector2(16.8, -60.7)
const PLUME_RADIUS := 4.82

var atlas: RefCounted
var items: Array = []        # [{node, center, radius}] or [{node, stones}]
var _bank_grid := PackedFloat32Array()
var _banks_current := false
var falls_top := 0.0
var _river_material: ShaderMaterial
var _outlet: MeshInstance3D


## The lower impact shears into a short oval in the river current.
## Open just this part of the reed bed, leaving the rest of the bank intact.
static func in_outlet_spray(xz: Vector2) -> bool:
	var d := xz - TAIL
	var q := Vector2(d.dot(FALLS_FACING) / 2.58, d.cross(FALLS_FACING) / 1.52)
	return q.length_squared() <= 1.0


## Water bodies for the terrain carve, the layout builder and the meshes.
## {id, kind, center: Vector2, radius, level, depth, bank (rise per m beyond the shore), noise,
##  seed, perched (dam the rim where the ground lies lower), lily, murk, river}
static func bodies(forest_atlas: RefCounted) -> Array:
	var out: Array = []
	for feature in forest_atlas.water_features:
		if feature.id == "lake":
			out.append({"id": "lake", "kind": "lake", "center": feature.center, "radius": feature.radius,
				"minor": float(feature.get("minor", feature.radius)), "rot": float(feature.get("rot", 0.0)),
				"level": forest_atlas.WATER_LEVEL, "depth": 1.1, "bank": 0.42, "noise": 0.13, "seed": 1.7,
				"perched": false, "lily": 0.22, "murk": 0.06, "river": 1.0, "depth_gain": 2.4, "edge_soft": 0.18})
	out.append({"id": "pond", "kind": "pond", "center": POND_CENTER, "radius": POND_RADIUS,
		"level": ForestTerrain.base_height(POND_CENTER.x, POND_CENTER.y) - 0.42, "depth": 0.7, "bank": 1.1,
		"noise": 0.12, "seed": 4.1, "perched": true, "lily": 0.42, "murk": 0.12, "river": 0.0})
	out.append({"id": "marsh_0", "kind": "marsh", "center": MARSH_CENTER,
		"radius": 9.85, "minor": 5.15, "rot": -0.15,
		"level": ForestTerrain.base_height(MARSH_CENTER.x, MARSH_CENTER.y) - 0.25,
		"depth": 0.52, "bank": 0.47, "noise": 0.18, "seed": 2.3,
		"perched": true, "lily": 0.48, "murk": 0.26, "river": 0.0, "depth_gain": 0.96, "edge_soft": 0.29,
		"murky_color": Color(0.25, 0.36, 0.20)})
	return out


static func shore_radius(body: Dictionary, angle: float) -> float:
	return ForestTerrain.shore_radius(body, angle)


func build(forest_atlas: RefCounted, height_fn: Callable, noise: Texture2D, shore := {}, next_frame := Callable()) -> bool:
	atlas = forest_atlas
	for child in get_children():
		child.free()
	items.clear()
	_banks_current = false
	var water_bodies := bodies(atlas)
	var started := Time.get_ticks_usec()
	for body in water_bodies:
		if body.kind != "lake":
			_build_body(body, noise)
		if body.kind == "marsh":
			_marsh_shore(body, height_fn)
		if next_frame.is_valid() and Time.get_ticks_usec() - started > 4000:
			if not await next_frame.call():
				return false
			started = Time.get_ticks_usec()
	_build_falls(height_fn, noise)
	if next_frame.is_valid() and not await next_frame.call():
		return false
	var parent := get_parent()
	var stage := parent.get("stage") as Node if parent != null else null
	var river := stage.get_node_or_null("River1035") as MeshInstance3D if stage != null else null
	_river_material = river.material_override as ShaderMaterial if river != null else null
	if shore.is_empty():
		var rocks: Array = river.get_meta("bank_rocks", []) if river != null else []
		RiverBanks.prepare_cliffs(atlas, height_fn, rocks, shore)
	for i in shore.reaches.size():
		var stones: Array = shore.reaches[i]
		var node := RiverBanks.rock_batch(stones, i)
		add_child(node)
		items.append({"node": node, "stones": stones})
	var face := RiverBanks.ferry_cut(atlas, height_fn)
	if face != null:
		add_child(face)
		var box := face.get_aabb()
		items.append({"node": face, "center": Vector2(box.get_center().x, box.get_center().z),
			"radius": 0.5 * Vector2(box.size.x, box.size.z).length(), "rock_face": true})
	if river != null:
		RiverBanks.RiverWater.set_rocks(river, shore.rocks, shore.wake)
	if MIST_ENABLED:
		_build_mist(noise)
	return true


## Leave open windows across the reed beds towards the trail. Place each root
## on the finished ground and skip any bank too close to the public path.
func _marsh_shore(body: Dictionary, height_fn: Callable) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 48126
	var stones := []
	var reeds := []
	for i in 48:
		var a := TAU * (i + rng.randf() * 0.5) / 48.0
		var radius := shore_radius(body, a)
		var p: Vector2 = body.center + Vector2.from_angle(a) * radius
		if float(atlas.nearest_route(p.x, p.y).get("distance", INF)) < 3.25:
			continue
		if cos(a * 3.0 - 0.5) > 0.74 and i % 2 == 0:
			var r := rng.randf_range(0.67, 1.44)
			RiverBanks._rock(atlas, height_fn, stones, p, Vector2(r, r * 0.86), body.level + r * 0.87, a)
		elif sin(a * 5.0) > -0.32:
			for k in 3:
				var q: Vector2 = body.center + Vector2.from_angle(a + k * 0.045) * (radius - rng.randf_range(0.0, 0.64))
				var y: float = height_fn.call(q.x, q.y)
				reeds.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(0.8, 1.5)), Vector3(q.x, y - 0.07, q.y)))
	var rocks := RiverBanks.rock_batch(stones, 20)
	add_child(rocks)
	items.append({"node": rocks, "stones": stones})
	var rushes := RiverBanks.rushes(reeds)
	add_child(rushes)
	items.append({"node": rushes, "center": body.center, "radius": float(body.radius) * 1.21})


func _build_body(body: Dictionary, noise: Texture2D) -> void:
	var rings := [0.0, 0.3, 0.55, 0.75, 0.88, 0.96, 1.0, 1.05]
	var steps := 64 if body.kind == "marsh" else 28
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var y: float = body.level
	var c: Vector2 = body.center
	vertices.append(Vector3(c.x, y, c.y))
	colors.append(Color(1, 1, 1, 1))
	for ring in range(1, rings.size()):
		for k in steps:
			var angle := TAU * k / steps
			var r := shore_radius(body, angle) * float(rings[ring])
			vertices.append(Vector3(c.x + cos(angle) * r, y, c.y + sin(angle) * r))
			var f: float = rings[ring]
			colors.append(Color(1, 1, 1, pow(clampf((1.0 - f) / 0.55, 0.0, 1.0), 0.8)))
	for k in steps:
		indices.append_array(PackedInt32Array([0, 1 + (k + 1) % steps, 1 + k]))
	for ring in range(1, rings.size() - 1):
		var a0 := 1 + (ring - 1) * steps
		var b0 := 1 + ring * steps
		for k in steps:
			var k1 := (k + 1) % steps
			indices.append_array(PackedInt32Array([a0 + k, a0 + k1, b0 + k, a0 + k1, b0 + k1, b0 + k]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3.UP)
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := ShaderMaterial.new()
	material.shader = WATER_SHADER
	material.render_priority = -3
	material.set_shader_parameter("noise_tex", noise)
	material.set_shader_parameter("ripple_tex", preload("res://src/river/river_water.gd").ripple_texture())
	material.set_shader_parameter("murk", float(body.murk))
	material.set_shader_parameter("lily_density", float(body.lily))
	material.set_shader_parameter("bed_tex", preload("res://src/river/river_water.gd").bed_texture())
	material.set_shader_parameter("depth_gain", float(body.get("depth_gain", 1.0)))
	material.set_shader_parameter("edge_soft", float(body.get("edge_soft", 0.16)))
	if body.has("murky_color"):
		material.set_shader_parameter("murky_color", body.murky_color)
	if body.kind == "pond":
		material.set_shader_parameter("falls_point", Vector4(FALLS_FOOT.x, FALLS_FOOT.y, 2.65, 1.0))
		material.set_shader_parameter("outlet", Vector4(OUTLET_HEAD.x, OUTLET_HEAD.y, OUTLET_LIP.x, OUTLET_LIP.y))
	var node := MeshInstance3D.new()
	node.name = "Water_" + String(body.id)
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	items.append({"node": node, "center": c, "radius": float(body.radius) * 1.2})


## Three rock lips feed streaked sheets. Each reaches the same line in the
## pond as the surface foam, with a soft plume of rising spray in front.
func _build_falls(height_fn: Callable, noise: Texture2D) -> void:
	var main: Array = OUTCROP[0]
	var base_y: float = height_fn.call(float(main[0]), float(main[1])) - 0.2
	falls_top = base_y + ROCK_HEIGHT * (main[3] as Vector3).y * 0.88
	var pond_level: float = ForestTerrain.base_height(POND_CENTER.x, POND_CENTER.y) - 0.42
	var bottom := pond_level + 0.02
	var across := Vector2(-FALLS_FACING.y, FALLS_FACING.x)
	for i in FALLS_STREAMS.size():
		var spec: Array = FALLS_STREAMS[i]
		var lip: Vector2 = FALLS_LIP + across * float(spec[0])
		_add_curtain("Waterfall%d" % i, lip, falls_top + float(spec[2]), bottom, float(spec[1]),
			0.08 + float(spec[3]), noise, float(spec[4]))
	# The outflow rolls over the lower limestone shelf towards the actual river.
	# The upper contact point stays on the pond. The bank itself is unchanged.
	_add_curtain("WaterfallOutlet", OUTLET_HEAD, bottom, float(atlas.WATER_LEVEL) - 0.06, OUTLET_WIDTH, 0.0, noise, 0.64, true)
	_outlet = get_node("WaterfallOutlet")
	Cascade.shelf(self, items, FALLS_LIP, FALLS_FACING, FALLS_STREAMS.size(), falls_top, bottom)
	Cascade.spray(self, items, FALLS_FOOT, bottom, false)
	Cascade.spray(self, items, TAIL, float(atlas.WATER_LEVEL), true)
	# foam and spray at the foot
	var plume := MeshInstance3D.new()
	plume.name = "WaterfallSpray"
	var quad := QuadMesh.new()
	quad.size = Vector2(7.4, 2.3)
	plume.mesh = quad
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled, cull_disabled;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float n = texture(noise_tex, UV * vec2(1.5, 1.0) + vec2(TIME * 0.07, TIME * 0.64)).r;
	float n2 = texture(noise_tex, UV * vec2(3.0, 2.0) + vec2(-TIME * 0.19, TIME * 0.91)).g;
	p.y -= (n - 0.5) * (0.18 + 0.23 * n2);
	float body = 1.0 - smoothstep(0.24, 1.0, length(p * vec2(1.0, 1.17)) + 0.39 * (n - 0.5));
	ALBEDO = vec3(0.71, 0.86, 0.9);
	ALPHA = body * (0.14 + 0.43 * n2);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	material.render_priority = 3
	material.set_shader_parameter("noise_tex", noise)
	plume.material_override = material
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var foot := FALLS_FOOT + FALLS_FACING * 0.35
	plume.position = Vector3(foot.x, bottom + 0.62, foot.y)
	add_child(plume)
	items.append({"node": plume, "center": foot, "radius": 3.0})
	var spray := plume.duplicate() as MeshInstance3D
	spray.name = "WaterfallTailSpray"
	var fan := QuadMesh.new()
	fan.size = Vector2(9.3, 3.56)
	spray.mesh = fan
	spray.position = Vector3(TAIL.x, float(atlas.WATER_LEVEL) + 0.76, TAIL.y)
	add_child(spray)
	items.append({"node": spray, "center": TAIL, "radius": PLUME_RADIUS})


## Roll the pool's surface over the west shoulder of the ledge. The first
## four rows follow the pool surface. The far edge spills first, the core
## bends over the high bed and gravity accelerates the sheet into the river.
## The section turns with the lip so the near and far edges never cross.
static func _outlet_row(vertices: PackedVector3Array, cols: int, v: float, top: float, bottom: float) -> void:
	var draw := minf(v / OUTLET_ROLL, 1.0)
	var t := maxf(0.0, (v - OUTLET_ROLL) / (1.0 - OUTLET_ROLL))
	var center := OUTLET_HEAD.lerp(OUTLET_LIP, draw).lerp(TAIL, t)
	var across := Vector2(0.72, 0.69).lerp(Vector2(0.78, 0.62), draw)
	across = across.lerp(Vector2(1.0, -0.32), t).normalized()
	var width := OUTLET_WIDTH * (lerpf(1.0, OUTLET_THROAT, draw) + 0.135 * t * t)
	var roll := sin(PI * v)
	var drawdown := smoothstep(0.13, 0.36, v) * (1.0 - t)
	var y := lerpf(top, bottom, t * t) + 0.085 * roll * (1.0 - t)
	for i in cols + 1:
		var u := float(i) / cols
		var core := sin(PI * u)
		var seam := sin(4.4 * u + 0.62) * core
		var p := center + across * ((u - 0.5) * width)
		p += Vector2(-0.17, 0.09) * seam * roll
		p.x += (0.5 * core * draw - 1.36 * t) * (1.0 - t)
		var drop := lerpf(0.26, 0.04, u) * drawdown
		vertices.append(Vector3(p.x, y - drop, p.y))


func _add_curtain(node_name: String, lip: Vector2, top: float, bottom: float, width: float, out0: float, noise: Texture2D, seed: float, outlet := false) -> void:
	var across := Vector2(-FALLS_FACING.y, FALLS_FACING.x)
	var rows := 16
	var cols := 12 if outlet else 8
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for j in rows + 1:
		# Rows are equal time intervals. Gravity increases the fall distance
		# quadratically while the forward velocity stays nearly constant.
		var v := float(j) / rows
		if outlet:
			_outlet_row(vertices, cols, v, top, bottom)
		else:
			var out := lerpf(out0, FALLS_THROW, v)
			var y := lerpf(top, bottom, v * v)
			# Unevenly scalloped upper lip, contracting ribbons and a widening fan.
			var w := width * (1.45 - 0.61 * smoothstep(0.0, 0.55, v) + 0.385 * v * v)
			# At the foot only the submerged part of the fan stays wet.
			w += (0.19 + 0.26 * v) * (1.0 - smoothstep(0.55, 1.0, v))
			for i in cols + 1:
				var u := float(i) / cols
				var bulge := (0.14 * sin(u * PI) + 0.039 * sin(u * TAU * 3.0 + seed * TAU)) * (1.0 - v)
				# Water slips sideways over each shoulder of the rock. The
				# ribbons spread at different rates before they meet the pool.
				var bend := 0.25 * sin(v * PI) * (seed - 0.3 + 0.18 * sin(11.0 * u + 2.1 * v))
				bend += (seed - 0.44) * (1.0 - v)
				bulge += sin(u * 4.7 + seed * 6.0) * 0.2 * sin(PI * v)
				var offset := (u - 0.5) * w + bend
				var p := lip + FALLS_FACING * (out + bulge) + across * offset
				vertices.append(Vector3(p.x, y, p.y))
		for i in cols + 1:
			var u := float(i) / cols
			uvs.append(Vector2(u, v))
			colors.append(Color(1, 1, 1, 1.0 - pow(absf(u * 2.0 - 1.0), 3.0)))
	for j in rows:
		for i in cols:
			var a := j * (cols + 1) + i
			var b := a + cols + 1
			indices.append_array(PackedInt32Array([a, a + 1, b, a + 1, b + 1, b]))
	if not outlet:
		Cascade.feed(vertices, uvs, colors, indices, cols, FALLS_LIP, FALLS_FACING, falls_top)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var normals := PackedVector3Array()
	normals.resize(vertices.size())
	normals.fill(Vector3(FALLS_FACING.x, 0.0, FALLS_FACING.y))
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := ShaderMaterial.new()
	material.shader = FALLS_SHADER
	material.render_priority = 2
	material.set_shader_parameter("noise_tex", noise)
	material.set_shader_parameter("width_m", width)
	material.set_shader_parameter("outlet", outlet)
	material.set_shader_parameter("height_m", maxf(1.0, top - bottom))
	material.set_shader_parameter("seed", seed)
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	# Reveal the sheet at its source, keeping the existing fog cells.
	var source := lip.lerp(OUTLET_LIP, 0.5) if outlet else lip
	var span := width * OUTLET_THROAT if outlet else width
	items.append({"node": node, "center": source, "radius": 3.0 + span * 0.5})


## Pass 4 (art/01: thin blue ground mist over the marsh pools, the lake and along the river): low drifting
## wisps (alpha <= 0.22) lying just above the water, kept off the trails and the bridge, so they never
## veil a trail, a camp or a unit; distinct from the opaque fog of war (thin, translucent, at water level).
## Off (pass 4 review): at the game camera the wisps read as the same pale blue-grey cloud as the fog of
## war and lighten the lake away from the river's deep teal, so per the mist rule they are skipped.
const MIST_ENABLED := false
const MIST_ALPHA := 0.1
static var _mist_material: ShaderMaterial


func _build_mist(noise: Texture2D) -> void:
	if _mist_material == null:
		_mist_material = ShaderMaterial.new()
		var shader := Shader.new()
		shader.code = """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled, cull_disabled, fog_disabled;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float max_alpha = 0.22;
varying vec3 wpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float body = 1.0 - smoothstep(0.35, 1.0, length(p * vec2(1.0, 1.25)));
	float n = texture(noise_tex, wpos.xz / 17.0 + vec2(TIME * 0.012, TIME * 0.007)).r;
	float n2 = texture(noise_tex, wpos.xz / 6.5 + vec2(-TIME * 0.02, TIME * 0.015)).a;
	ALBEDO = vec3(0.62, 0.72, 0.8);
	ALPHA = clamp(body * smoothstep(0.35, 0.75, n * 0.7 + n2 * 0.45), 0.0, 1.0) * max_alpha;
}
"""
		_mist_material.shader = shader
		_mist_material.render_priority = 4
		_mist_material.set_shader_parameter("noise_tex", noise)
		_mist_material.set_shader_parameter("max_alpha", MIST_ALPHA)
	var spots: Array = []          # [centre Vector2, y, size Vector2, yaw]
	for body in bodies(atlas):
		if body.kind == "marsh":
			spots.append([body.center, float(body.level) + 0.55, Vector2(body.radius * 2.6, body.radius * 1.9), 0.3])
		elif body.kind == "lake":
			var rot := float(body.get("rot", 0.0))
			spots.append([body.center, float(body.level) + 0.7, Vector2(body.radius * 1.6, float(body.get("minor", body.radius)) * 1.4), -rot])
	var z := -98.0
	while z <= 104.0:
		var r: Vector3 = atlas.river_at(z)
		var c := Vector2(r.x, z)
		var deck: Rect2 = atlas.bridge_deck_rect()
		var hit: Dictionary = atlas.nearest_route(c.x, c.y, false)
		if not deck.grow(10.0).has_point(c) and float(hit.get("distance", 99.0)) > 5.0:
			var ahead: Vector3 = atlas.river_at(z + 4.0)
			var yaw := atan2(ahead.x - r.x, 4.0)
			spots.append([c, atlas.WATER_LEVEL + 0.75, Vector2(5.5, 13.0), yaw])
		z += 13.0
	for spot in spots:
		var node := MeshInstance3D.new()
		node.name = "Mist"
		var quad := QuadMesh.new()
		quad.size = spot[2]
		quad.orientation = PlaneMesh.FACE_Y
		node.mesh = quad
		node.material_override = _mist_material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.position = Vector3(spot[0].x, float(spot[1]), spot[0].y)
		node.rotation.y = float(spot[3])
		add_child(node)
		items.append({"node": node, "center": spot[0], "radius": maxf(spot[2].x, spot[2].y) * 0.5})


## Outcrop rock instances for the canopy: [[x, z, yaw (rad), scale Vector3]].
static func outcrop_rocks() -> Array:
	var out: Array = []
	for rock in OUTCROP:
		out.append([float(rock[0]), float(rock[1]), deg_to_rad(float(rock[2])), rock[3]])
	return out


## Hidden under unexplored fog like every other forest visual (visible_fn: x, z, radius -> bool).
## A single open cell in a long reach must not expose the other bank.
## ForestFog replaces its signed-distance grid on each applied reveal.
## Repack the batches only then, never on an ordinary camera pan.
func _filter_bank(item: Dictionary, fog: Node, visible_fn: Callable) -> void:
	var mm: MultiMesh = item.node.multimesh
	var count := 0
	for stone: Transform3D in item.stones:
		var p := stone.origin
		if fog != null:
			if fog.sdf_at(p.x, p.z) < 0.0:
				continue
		elif visible_fn.is_valid() and not visible_fn.call(p.x, p.z, 0.0):
			continue
		RiverBanks.place_rock(mm, count, stone)
		count += 1
	mm.visible_instance_count = count
	item.node.visible = count > 0


func update_view(visible_fn: Callable) -> void:
	var world := visible_fn.get_object() if visible_fn.is_valid() else null
	var fog: Node = world.get("fog") if world != null and "fog" in world else null
	var refresh := not _banks_current or fog == null or not is_same(_bank_grid, fog.sdf_grid)
	for item in items:
		if item.has("stones"):
			if refresh:
				_filter_bank(item, fog, visible_fn)
		elif item.has("rock_face") and fog != null:
			item.node.visible = fog.sdf_at(item.center.x, item.center.y) >= item.radius
		else:
			item.node.visible = visible_fn.call(item.center.x, item.center.y, item.radius) if visible_fn.is_valid() else true
	_banks_current = fog != null
	if _banks_current:
		_bank_grid = fog.sdf_grid
	if _river_material != null and is_instance_valid(_outlet):
		_river_material.set_shader_parameter("impact", Vector4(TAIL.x, TAIL.y, PLUME_RADIUS, float(_outlet.visible)))
