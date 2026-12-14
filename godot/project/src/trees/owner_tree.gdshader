shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Build 1035: the owner's Tripo trees (src/trees/owner_trees.gd) in the 1021 city forest, on the world
// map and as the falling copy of a felled tree. Lit by the scene's sun (they take shadows), the Tripo
// atlas as albedo, no wind: the vertices never move. Unit-height meshes: VERTEX.y is the height share,
// used for a soft occlusion toward the trunk base / crown underside.
// Like forest.gdshader the tree clears (ordered dither) round a fight on screen and beside a marching
// column, so the soldiers between the trees stay in sight.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float albedo_gain = 1.0;
uniform float saturation = 1.0;
uniform float ao_low = 0.62;
global uniform vec4 battle_focus;
global uniform vec4 battle_focus_core;
global uniform sampler2D march_clear : filter_linear, repeat_disable;
global uniform vec4 march_clear_area;
varying vec3 tree_origin;
varying float height_share;

void vertex() {
	tree_origin = MODEL_MATRIX[3].xyz;
	height_share = clamp(VERTEX.y, 0.0, 1.0);
}

void fragment() {
	vec3 c = texture(albedo_tex, UV).rgb * albedo_gain;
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
	ALBEDO = c;
	ROUGHNESS = 0.92;
	SPECULAR = 0.2;
}
