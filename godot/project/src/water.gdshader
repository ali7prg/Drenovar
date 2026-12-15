shader_type spatial;
render_mode cull_disabled;

// Depth-tinted water with moving ripples and shore foam.
// Depth is approximated from the distance to the shore (no screen depth copy, which
// is costly on the mobile renderer); the city river strip uses its distance to the banks (UV2.x).

uniform vec4 water_color : source_color = vec4(0.19, 0.43, 0.46, 1.0);
uniform vec4 deep_color : source_color = vec4(0.07, 0.15, 0.19, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.2, 0.29, 0.26, 1.0);
uniform vec4 foam_color : source_color = vec4(0.82, 0.86, 0.84, 1.0);
// World map: metres from the nearest shore (precomputed, 0..12.75 m in 8 bits).
uniform sampler2D shore_map : filter_linear, repeat_disable;
uniform bool use_shore_map = false;
uniform vec2 height_origin = vec2(-150.0, -120.0);
uniform vec2 height_extent = vec2(300.0, 240.0);
uniform float strip_depth = 2.4;
varying vec2 water_position;

uniform sampler2D ripple_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D weather : filter_linear_mipmap, repeat_enable;

void vertex() {
	water_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 p = water_position;
	float depth;
	if (use_shore_map) {
		float shore = texture(shore_map, (p - height_origin) / height_extent).r * 12.75;
		depth = max(0.0, shore - 0.5) * 0.95;
	} else {
		depth = (1.0 - abs(UV2.x * 2.0 - 1.0)) * strip_depth;
	}
	float t = TIME;
	vec2 current = vec2(0.024, -0.015) * t;
	vec2 a = texture(ripple_tex, p / 7.5 + current).rg * 2.0 - 1.0;
	vec2 b = texture(ripple_tex, p.yx / 4.3 - current * 0.57).gr * 2.0 - 1.0;
	vec2 slope = (a + b * 0.73) * (0.17 + 0.28 * smoothstep(0.0, 2.2, depth));
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * vec3(slope.x, 0.0, slope.y));
	float shallow = 1.0 - smoothstep(0.0, 2.6, depth);
	vec3 body = mix(deep_color.rgb, shallow_color.rgb, shallow * shallow);
	// Keep a little of the per-scene tint so city and world waters stay distinct.
	body = mix(body, water_color.rgb * 0.55, 0.18);
	// Broken foam line along the shore, drifting slowly.
	float foam_noise = texture(weather, p / 7.37 + current * 0.6).g;
	float foam_band = 1.0 - smoothstep(0.0, 0.32, depth);
	float foam = smoothstep(0.45, 0.75, foam_noise + foam_band * 0.26) * foam_band;
	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALBEDO = mix(body, foam_color.rgb, foam * 0.38);
	ROUGHNESS = mix(0.22, 0.6, foam);
	SPECULAR = 0.34;
	EMISSION = vec3(0.14, 0.21, 0.25) * (0.035 + fresnel) * (1.0 - foam);
}
