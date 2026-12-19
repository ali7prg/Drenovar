shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_disabled, skip_vertex_transform;

// Only the live understory's leaf surfaces use this material. Bark, owner
// trees, rocks and the cloth cards on characters retain their own shaders.
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool use_albedo_texture = true;
uniform bool use_ao = true;
uniform float plant_height = 1.0;
uniform float flex = 0.05;
uniform float alpha_cut = 0.38;
uniform bool wind_on = true;
uniform bool wildflowers = false;
varying vec3 world;
varying vec3 shade;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float top = clamp(VERTEX.y / plant_height, 0.0, 1.0);
	float seed = fract(dot(root.xz, vec2(0.7548777, 0.5698403)));
	if (wind_on) {
		// A slow gust moves along the valley. The tips respond much more
		// than the rooted stems. Displacement scales with the model height.
		vec2 axis = vec2(0.896, -0.443);
		float gust = sin(TIME * 1.29 - dot(root.xz, axis) * 0.28);
		float flutter = sin(TIME * 2.64 + 6.283185 * seed + VERTEX.y);
		float bend = flex * top * max(world.y - root.y, 0.0) * (0.72 * gust + 0.28 * flutter);
		world.xz += axis * bend;
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	vec3 leaf = normalize(mat3(MODEL_MATRIX) * NORMAL);
	leaf.y = abs(leaf.y) + 0.86;
	NORMAL = normalize(mat3(VIEW_MATRIX) * leaf);
	float ao = use_ao ? mix(0.68, 1.0, COLOR.a) : 1.0;
	shade = mix(vec3(0.61, 0.79, 0.51), vec3(0.90, 0.94, 0.44), seed)
		* mix(0.50, 1.04, smoothstep(0.0, 0.83, top)) * ao;
}

void fragment() {
	vec4 c = albedo_color;
	if (use_albedo_texture) {
		c *= texture(albedo_texture, UV, -0.25);
	}
	ALPHA = c.a;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
	float l = dot(c.rgb, vec3(0.299, 0.587, 0.114));
	// Keep the painted veins and highlights while bringing the amber leaves
	// into the cooler range of the branch shadows and grassy verges.
	vec3 leaves = (mix(vec3(l), c.rgb, 0.26) + vec3(0.009)) * shade;
	if (wildflowers) {
		leaves = COLOR.rgb * mix(0.83, 1.14, shade.g);
	}
	vec3 fog = fog_receive(world, TIME);
	float veil = max(fog.x, fog.y);
	ALBEDO = leaves * (1.0 - fog.z) * (1.0 - veil);
	EMISSION = fog_silhouette * veil;
	ROUGHNESS = 0.89;
}
