shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Build 1035: far cards and overview silhouettes of the owner's trees (assets/trees/owner/owner_cards.png,
// rendered from the Tripo models by godot/art/trees/build_owner_trees.py: the albedo seen from the side
// and from the world camera's tilt). Alpha tested, lit as the ground under them (the card's own normal
// would turn it dark when the sun is behind it). No wind. Same clearing round fights and marching
// columns as owner_tree.gdshader / forest.gdshader.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform float cutoff = 0.45;
// per species row of the sheet (0 evergreen, 1 oak, 2 leafy): the same tone as the lit meshes
// per-channel tint per row, measured against the lit LOD3 meshes of the same species in the world map's
// light (qa_trees_1035 world_cards_pairs; the flat card albedo alone read olive: too little blue)
uniform vec3 tint_evergreen = vec3(0.575, 0.605, 0.685);
uniform vec3 tint_oak = vec3(0.54, 0.535, 0.71);
uniform vec3 tint_leafy = vec3(0.51, 0.51, 0.685);
uniform vec3 row_saturation = vec3(0.95, 0.9, 0.9);
// the cards carry the flat albedo (no self-shadow): a soft occlusion toward the bottom of each cell
uniform float card_ao = 0.42;
global uniform vec4 battle_focus;
global uniform vec4 battle_focus_core;
global uniform sampler2D march_clear : filter_linear, repeat_disable;
global uniform vec4 march_clear_area;
varying vec3 tree_origin;
varying flat vec3 leaf_tint;

void vertex() {
	tree_origin = MODEL_MATRIX[3].xyz;
	float seed = fract(dot(tree_origin.xz, vec2(0.7548777, 0.5698403)));
	leaf_tint = mix(vec3(0.76, 0.88, 0.87), vec3(1.08, 1.01, 0.82), seed);
}

void fragment() {
	vec4 texel = texture(albedo_tex, UV);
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
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	int row = clamp(int(UV.y * 3.0), 0, 2);
	float down = clamp(UV.y * 3.0 - float(row), 0.0, 1.0);
	vec3 tint = row == 0 ? tint_evergreen : (row == 1 ? tint_oak : tint_leafy);
	vec3 c = texel.rgb * tint * mix(1.0, 1.0 - card_ao, smoothstep(0.15, 1.0, down));
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	ALBEDO = leaf_tint * max(mix(vec3(l), c, row_saturation[row]), vec3(0.0));
	ALPHA = texel.a;
	ALPHA_SCISSOR_THRESHOLD = cutoff;
	ROUGHNESS = 0.95;
	SPECULAR = 0.15;
}
