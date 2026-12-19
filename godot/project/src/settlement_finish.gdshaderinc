// Face-aligned maps for the original unindexed building surfaces. The clock
// lives in COLOR.a / UV2. The finished material never displaces a vertex.
uniform sampler2D grain : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bump : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D orm : filter_linear_mipmap, repeat_enable;
uniform sampler2D ambient_map : filter_nearest, repeat_disable;
uniform int surface_offset = 0;
uniform vec4 tint : source_color = vec4(1.0);
uniform float courses = 0.0;
uniform float repeats = 0.4;
uniform float relief = 0.6;
uniform float reflection = 0.25;
uniform float metal = 0.0;
varying float sky;
#ifdef SETTLEMENT_VERGE
#include "res://src/settlement_verge.gdshaderinc"
#endif

#ifdef SETTLEMENT_CONSTRUCTION
#include "res://src/build_clock.gdshaderinc"
#endif

void vertex() {
	// A local orthonormal basis follows the pitch of a roof or the face
	// of a wall. No overlapping projections at the hips or gable ends.
	vec3 n = normalize(NORMAL);
	vec3 t = cross(abs(n.y) < 0.998 ? vec3(0., 1., 0.) : vec3(0., 0., -1.), n);
	TANGENT = normalize(t);
	BINORMAL = cross(TANGENT, n);
	UV = vec2(dot(VERTEX, TANGENT), dot(VERTEX, BINORMAL)) * repeats;
#ifdef SETTLEMENT_VERGE
	apron_local = VERTEX;
	apron_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (half_width == 0.0) {
		// The berm uses the scale of the adjoining turf, not a single bush.
		UV /= repeats * 5.3;
	}
#endif
	int pos = surface_offset + VERTEX_ID;
	sky = texelFetch(ambient_map, ivec2(pos % 2048, pos / 2048), 0).r;
#ifdef SETTLEMENT_CONSTRUCTION
	shown = apply_build_clock(VERTEX, COLOR.a, UV2);
#endif
}

void fragment() {
#ifdef SETTLEMENT_CONSTRUCTION
	if (shown < 0.5) {
		discard;
	}
#endif
	vec3 texel = texture(grain, UV).rgb;
	vec3 detail = texture(orm, UV).rgb;
	// Darker lap edges reveal the original overlapping shakes. Diffuse
	// visibility softens eaves and window reveals without baking in a sun.
	vec3 timber = max(vec3(0.15), mix(COLOR.rgb, 1.0 + (COLOR.rgb - 1.0) * 2.1, courses));
	float contact = mix(0.50, 1.0, smoothstep(0.0, 0.90, sky));
	ALBEDO = texel * tint.rgb * timber;
	AO = contact * detail.r;
	AO_LIGHT_AFFECT = 0.54;
	ROUGHNESS = detail.g;
	METALLIC = metal * detail.b;
	SPECULAR = reflection;
	NORMAL_MAP = texture(bump, UV).rgb;
	NORMAL_MAP_DEPTH = relief;
#ifdef SETTLEMENT_VERGE
	if (half_width < -1.5) {
		// Keep the original water under the jetty. The narrow wet
		// margin is covered by the bank on the painted town ground.
		vec2 q = (apron_local.xz - boundary.xy) / boundary.zw;
		vec4 edge = texture(weather, apron_world.xz / 8.73);
		float d = length(q) - 0.20 * (edge.g - 0.5) - 0.14 * (edge.b - 0.5);
		// Levels III–V share this finish with a washbasin on the deck.
		if (apron_local.y < 0.1 && d > 1.098) {
			discard;
		}
		vec2 wind = vec2(0.019, 0.034) * TIME;
		vec2 ripple = texture(bump, UV * 0.47 - wind).rg - 0.5;
		ripple += 0.56 * (texture(bump, UV * 0.91 + wind.yx).gr - 0.5);
		float shoal = smoothstep(0.36, 1.07, d + 0.44 * ripple.y);
		vec3 depth = mix(vec3(0.014, 0.051, 0.061), vec3(0.041, 0.134, 0.107), shoal);
		vec3 bed = texel * vec3(0.62, 0.72, 0.55);
		float sparkle = smoothstep(0.118, 0.234, dot(ripple, vec2(0.73, 0.53)));
		ALBEDO = mix(depth * (0.70 + 0.55 * edge.r), bed, smoothstep(0.68, 1.15, d) * 0.85);
		ALBEDO += vec3(0.09, 0.13, 0.14) * sparkle;
		NORMAL_MAP = vec3(ripple + 0.5, 1.0);
		ROUGHNESS = 0.29 + 0.23 * shoal;
	} else {
		ALBEDO = blend_verge(ALBEDO, texel, UV);
	}
#endif
}
