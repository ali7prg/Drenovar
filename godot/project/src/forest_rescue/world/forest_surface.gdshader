shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Solid kit, devices and keys. Preserve authored colour, vertex occlusion and
// the fog deck, but let the scene lights shade the material and its relief.
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D relief : hint_normal, filter_linear_mipmap_anisotropic;
uniform sampler2D surface_data : hint_default_white, filter_linear_mipmap;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool use_albedo_texture = true;
uniform bool albedo_uv2 = false;
uniform bool use_ao = false;
uniform bool grade_regions = false;
uniform float ao_floor = 0.42;
uniform float relief_depth = 0.0;
uniform float base_roughness = 0.85;
uniform float metal = 0.0;
uniform bool packed_metal = false;
uniform bool packed_ao = false;
uniform bool red_roughness = false;
uniform bool wear = false;
uniform float wet = 0.0;
uniform float limestone = 0.0;
uniform float limestone_base_y = -100.0;
uniform float albedo_contrast = 1.0;
uniform float albedo_gain = 1.0;
uniform float albedo_sat = 1.0;
uniform bool forest_outcrop = false;
varying vec3 world_pos;
varying float occlusion;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	occlusion = use_ao ? mix(ao_floor, 1.0, COLOR.a * COLOR.a) : 1.0;
	if (forest_outcrop) {
		occlusion *= mix(0.48, 1.0, smoothstep(-0.06, 1.28, VERTEX.y));
	}
	if (INSTANCE_CUSTOM.r > 0.5) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	vec2 uv = albedo_uv2 ? UV2 : UV;
	vec3 c = albedo_color.rgb;
	if (use_albedo_texture) {
		c *= texture(albedo_texture, uv).rgb;
	}
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	if (relief_depth > 0.0) {
		// The importer builds tangents for UV0. The lock and four seals
		// instead use UV1, including mirrored islands. A degenerate island
		// contributes no perturbation.
		vec2 slope = (texture(relief, uv).rg * 2.0 - 1.0) * relief_depth;
		if (albedo_uv2) {
			vec3 x = cross(dFdy(VERTEX), NORMAL);
			vec3 y = cross(NORMAL, dFdx(VERTEX));
			vec2 du = dFdx(uv);
			vec2 dv = dFdy(uv);
			vec3 t = x * du.x + y * dv.x;
			vec3 b = x * du.y + y * dv.y;
			float inv_len = inversesqrt(max(1e-16, max(dot(t,t), dot(b,b))));
			NORMAL = normalize(NORMAL + (slope.x * t - slope.y * b) * inv_len);
		} else {
			NORMAL = normalize(NORMAL + slope.x * TANGENT + slope.y * BINORMAL);
		}
	}
	vec3 orm = texture(surface_data, wear ? uv * 3.0 : uv).rgb;
	float roughness = red_roughness ? orm.r : orm.g;
	if (wear) {
		c *= 0.78 + 0.24 * orm.r;
		c = mix(c, c * vec3(1.25, 0.74, 0.47), metal * (1.0 - orm.b));
	}
	float lum = dot(c, vec3(0.299, 0.587, 0.114));
	c = mix(vec3(lum), c, albedo_sat * (grade_regions ? 0.89 : 1.0));
	c = max(c + (lum - 0.32) * (albedo_contrast - 1.0), vec3(0.0)) * albedo_gain;
	float foot = 1.0;
	if (forest_outcrop) {
		// The natural limestone atlas has golden moss on its upper faces.
		// Keep the fissures, relief and lichen separate from the pale stone.
		float moss = smoothstep(0.62, 0.93, c.g / max(c.r, 0.01))
			* smoothstep(0.19, 0.59, (c.g - c.b) / max(c.g, 0.01));
		vec3 rock = mix(vec3(lum) * vec3(0.97, 0.99, 1.02), c, 0.28);
		c = mix(rock, vec3(0.73, 0.84, 0.38) * lum, moss);
		roughness = max(roughness, 0.73);
	}
	if (limestone > 0.0) {
		float seam = sin(world_pos.y * 4.3 + 3.5 * lum + world_pos.x * 0.24);
		vec3 chalk = vec3(1.03, 0.94, 0.82) * (0.12 + 0.54 * lum + 0.033 * seam);
		c = mix(c, chalk, limestone);
		foot = mix(0.57, 1.0, smoothstep(0.0, 1.9, world_pos.y - limestone_base_y));
	}
	c *= mix(vec3(1.0), vec3(0.46, 0.53, 0.57), wet);
	vec3 fog = fog_receive(world_pos, TIME);
	float veil = max(fog.x, fog.y);
	AO = clamp(occlusion * foot * (packed_ao ? orm.r : 1.0), 0.0, 1.0);
	AO_LIGHT_AFFECT = 0.55;
	ALBEDO = c * ((1.0 - fog.z) * (1.0 - veil));
	METALLIC = packed_metal ? orm.b : metal;
	ROUGHNESS = mix(clamp(roughness * base_roughness + 0.06 * (0.38 - lum), 0.24, 0.97), 0.28, wet);
	SPECULAR = (forest_outcrop ? 0.21 : 0.39) * (1.0 - veil);
	EMISSION = fog_silhouette * veil;
}
