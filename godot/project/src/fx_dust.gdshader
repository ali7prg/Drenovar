shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

// Dust or smoke at the feet (a charge, a creature's lunge, its fall; build 1035 round 2): a billowing cloud from
// the flipbook of godot/tools/battle_fx/make_fx_atlases.py, its shading baked from the scene's sun side, swelling
// and thinning; camera-facing. It fades out toward the ground it stands on (`ground_y`) instead of cutting hard
// into it: the soft-particle look for this flat ground without reading the depth buffer (no depth copy on the
// phone's tile GPU).
uniform vec4 tint : source_color = vec4(0.72, 0.62, 0.46, 0.55);
uniform float progress = 0.0;
uniform float size = 1.4;
uniform float seed = 0.0;
uniform float ground_y = 0.0;
uniform sampler2D smoke : source_color, filter_linear_mipmap, repeat_disable;
varying float world_y;

void vertex() {
	VERTEX.xy *= size * vec2(1.6, 1.1);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	world_y = (INV_VIEW_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0))).y;
}

vec4 flipbook(sampler2D atlas, vec2 uv, float t) {
	float f = clamp(t, 0.0, 1.0) * 15.0;
	float f0 = floor(f);
	float f1 = min(f0 + 1.0, 15.0);
	vec2 a = (vec2(mod(f0, 4.0), floor(f0 / 4.0)) + uv) * 0.25;
	vec2 b = (vec2(mod(f1, 4.0), floor(f1 / 4.0)) + uv) * 0.25;
	return mix(texture(atlas, a), texture(atlas, b), f - f0);
}

void fragment() {
	vec2 uv = UV;
	// mirrored by the seed, so neighbouring puffs differ
	uv.x = seed > 0.5 ? 1.0 - uv.x : uv.x;
	vec4 cloud = flipbook(smoke, clamp(uv, 0.01, 0.99), progress);
	float soft = smoothstep(ground_y, ground_y + min(size * 0.15, 0.7), world_y);
	// round 3: lit from above, its underside in its own shadow
	float shade = mix(1.18, 0.46, smoothstep(0.2, 0.95, UV.y));
	ALBEDO = tint.rgb * cloud.rgb * 1.15 * shade;
	ALPHA = clamp(cloud.a * tint.a * 1.25 * soft, 0.0, 1.0);
}
