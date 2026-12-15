shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Build 1035: the owner's Tripo trees (src/trees/owner_trees.gd) in the 1021 city forest, on the world
// map and as the falling copy of a felled tree. Lit by the scene's sun (they take shadows), the Tripo
// atlas as albedo, no wind: the vertices never move. Unit-height meshes: VERTEX.y is the height share,
// used for a soft occlusion toward the trunk base / crown underside.
// Like forest.gdshader the tree clears (ordered dither) round a fight on screen and beside a marching
// column, so the soldiers between the trees stay in sight.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec2 hue_cs = vec2(1.0, 0.0);
uniform float albedo_gain = 1.0;
uniform float saturation = 1.0;
uniform float ao_low = 0.62;
global uniform vec4 battle_focus;
global uniform vec4 battle_focus_core;
global uniform sampler2D march_clear : filter_linear, repeat_disable;
global uniform vec4 march_clear_area;
varying vec3 tree_origin;
varying flat vec3 leaf_tint;
varying float height_share;

void vertex() {
	tree_origin = MODEL_MATRIX[3].xyz;
	float seed = fract(dot(tree_origin.xz, vec2(0.7548777, 0.5698403)));
	leaf_tint = mix(vec3(0.78, 0.88, 0.91), vec3(1.02, 1.04, 0.84), seed);
	height_share = clamp(VERTEX.y, 0.0, 1.0);
	// Smooth broad facets toward the crown envelope, retaining branch relief.
	vec3 radial = vec3(VERTEX.x, VERTEX.y * 0.55 - 0.18, VERTEX.z);
	NORMAL = normalize(NORMAL + radial * (1.55 * smoothstep(0.14, 0.54, VERTEX.y)));
}

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb * albedo_gain;
	// The settlement hue rotation, precomputed once for the species.
	vec3 axis = vec3(0.57735027);
	c = c * hue_cs.x + cross(axis, c) * hue_cs.y + axis * dot(axis, c) * (1.0 - hue_cs.x);
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	c = max(mix(vec3(l), c, saturation), vec3(0.0));
	c *= mix(ao_low, 1.0, smoothstep(0.0, 0.55, height_share));
	float keep = 1.0;
	if (battle_focus.w > 0.0) {
		float distance_xz = length(tree_origin.xz - battle_focus.xz);
		keep = smoothstep(battle_focus.w * 0.55, battle_focus.w, distance_xz);
		if (battle_focus_core.w > 0.0) {
			float core_xz = length(tree_origin.xz - battle_focus_core.xz);
			keep = min(keep, smoothstep(battle_focus_core.w, battle_focus_core.w * 1.3, core_xz));
		}
	}
	if (march_clear_area.w > 0.0) {
		vec2 uv = (tree_origin.xz - march_clear_area.xy) / march_clear_area.z;
		if (uv.x > 0.0 && uv.y > 0.0 && uv.x < 1.0 && uv.y < 1.0) {
			keep = min(keep, 1.0 - texture(march_clear, uv).r);
		}
	}
	float pattern = fract(dot(floor(FRAGCOORD.xy), vec2(0.7548777, 0.5698403)));
	if (keep < 0.999 && keep <= pattern) {
		discard;
	}
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	ALBEDO = c * leaf_tint * vec3(0.62, 0.76, 0.63);
	AO = 0.74 + 0.26 * smoothstep(0.05, 0.67, height_share);
	ROUGHNESS = clamp(0.92 - l * 0.43, 0.67, 0.94);
	SPECULAR = 0.2;
}
