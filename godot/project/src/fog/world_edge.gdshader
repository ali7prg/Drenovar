shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

// Same warm tops and cool shade as the settlement's forest fog. Two scales of
// world-locked billows. Texture mipmaps soften small forms in the overview.
uniform sampler2D billows : filter_linear_mipmap, repeat_enable;
uniform sampler2D puffs : filter_linear_mipmap, repeat_enable;
uniform vec2 half_map;
uniform vec3 lit_color : source_color = vec3(0.814, 0.789, 0.721);
uniform vec3 body_color : source_color = vec3(0.645, 0.655, 0.673);
uniform vec3 shade_color : source_color = vec3(0.487, 0.515, 0.576);
varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float relief(vec2 p) {
	float mass = texture(billows, p / 330.0).r;
	float fine = texture(billows, p / 68.0).r;
	float puff = texture(puffs, (p + vec2(3.0, -5.0) * fine) / 108.0 + vec2(0.3, 0.7)).r;
	return mass + 0.17 * smoothstep(0.4, 0.98, puff) + 0.12 * fine;
}

void fragment() {
	vec2 p = world.xz;
	float h = relief(p);
	vec2 slope = vec2(h - relief(p + vec2(2.0, 0.0)), h - relief(p + vec2(0.0, 2.0))) * 4.0;
	vec3 n = normalize(vec3(slope.x, 1.0, slope.y));
	float sun = dot(n, vec3(-0.355, 0.743, 0.567));
	vec3 bank = mix(shade_color, body_color, smoothstep(0.26, 0.78, sun));
	bank = mix(bank, lit_color, smoothstep(0.63, 0.99, sun));
	ALBEDO = mix(bank, shade_color, 0.4 * (1.0 - smoothstep(0.2, 0.7, h)));

	// Broken, feathered inner rim, fully opaque before the terrain ends in every direction.
	vec2 remaining = half_map - abs(p);
	float wisp = texture(billows, p / 45.0).r;
	float reach = mix(4.25, 12.5, smoothstep(0.37, 0.82, h * 0.55 + wisp * 0.5));
	ALPHA = 1.0 - smoothstep(1.5, reach, min(remaining.x, remaining.y));
}
