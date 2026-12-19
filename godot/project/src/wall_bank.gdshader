shader_type spatial;
render_mode cull_back, depth_draw_opaque;
#include "res://src/sward.gdshaderinc"

// The rises beneath the rail fence share the meadow's scale, patches
// and flowers. Only the shoulders and trampled tops show loose earth.
uniform sampler2D turf : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D earth : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D weather : filter_linear_mipmap, repeat_enable;
varying vec3 world;
varying float crest;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	crest = VERTEX.y;
}

void fragment() {
	vec2 p = world.xz;
	vec4 climate = texture(weather, p / 117.0);
	vec4 tuft = texture(weather, p / 8.73);
	vec4 grit = texture(weather, p / 2.63);
	vec2 bend = vec2(2.40, 1.60) * (climate.r - 0.5) + vec2(0.68, -1.02) * (climate.g - 0.5);
	vec3 grass = sward(texture(turf, (p + bend) / 6.0).rgb, climate, tuft, p, length(fwidth(world)));
	vec3 loam = texture(earth, (p + vec2(-0.32, 0.68) * world.y) / 3.62).rgb;
	float bare = smoothstep(0.265, 0.603, crest + (grit.r - 0.5) * 0.55 + (tuft.b - 0.5) * 0.72);
	ALBEDO = mix(grass * vec3(1.07, 0.94, 0.82), loam * vec3(1.13, 1.06, 0.91), bare);
	AO = mix(0.55, 1.0, smoothstep(0.03, 0.45, crest));
	ROUGHNESS = 0.94;
	SPECULAR = 0.18;
}
