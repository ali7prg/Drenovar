// The unit-height owner's three opaque meshes. Match the diffuse light and
// height occlusion of the original atlas bake before applying crown colour.
#ifdef FADE
render_mode unshaded, cull_disabled, depth_draw_always, fog_disabled;
instance uniform float tree_opacity : hint_range(0.0, 1.0) = 1.0;
uniform sampler2D behind_tex : hint_screen_texture, filter_linear, repeat_disable;
#else
render_mode unshaded, cull_disabled, depth_draw_opaque;
#endif

#include "res://src/forest_rescue/world/forest_crown_color.gdshaderinc"
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float crown_species = 0.0;
uniform vec2 hue_cs = vec2(1.0, 0.0);
uniform float albedo_sat = 1.0;
uniform float albedo_gain = 1.0;
uniform float height_ao = 0.4;
uniform float painted_light_mix = 0.68;
uniform vec3 light_dir_world = vec3(-0.6, 0.68, 0.42);
uniform bool grade_regions = true;
varying vec3 world;
varying vec3 normal_world;
varying flat vec3 tint;
varying vec2 crown_position;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	tint = crown_tint(origin.xz, crown_species);
	normal_world = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float height = max(length(MODEL_MATRIX[1].xyz), 0.01);
	crown_position = vec2(VERTEX.y, dot(world.xz - origin.xz, vec2(0.707107, -0.707107)) / height);
	if (INSTANCE_CUSTOM.r > 0.5) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec3 c = texture(albedo_texture, UV).rgb;
	vec3 axis = vec3(0.57735027);
	c = c * hue_cs.x + cross(axis, c) * hue_cs.y + axis * dot(axis, c) * (1.0 - hue_cs.x);
	c = max(mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, albedo_sat), vec3(0.0)) * albedo_gain;
	float diffuse = clamp(dot(normalize(normal_world), light_dir_world) * 0.6 + 0.4, 0.0, 1.0);
	c *= mix(1.0, diffuse, painted_light_mix) * mix(1.0 - height_ao, 1.0, smoothstep(0.0, 0.55, crown_position.x));
	if (grade_regions) {
		c = crown_color(c, tint, crown_species, crown_position.x, crown_position.y);
	}
	vec3 fog = fog_receive(world, TIME, fog_close(PROJECTION_MATRIX));
	vec3 veil = fog_leaf_tint(world, fog.x, TIME, fog_close(PROJECTION_MATRIX));
	c = mix(c * (1.0 - fog.z), veil, max(fog.y, fog.x));
	c = forest_airlight(c, world);
#ifdef FADE
	ALBEDO = mix(textureLod(behind_tex, SCREEN_UV, 0.0).rgb, c, tree_opacity);
	ALPHA = 1.0;
#else
	ALBEDO = c;
#endif
}
