shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_default, skip_vertex_transform, cull_disabled, shadows_disabled, fog_disabled;

// A translucent contribution to dense cloud. Never sample the scene or its
// depth, replace the opaque shell, change a mask, or write to the z buffer.
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float grid = 4.0;
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"
#include "res://src/forest_rescue/world/forest_crown_color.gdshaderinc"

varying vec3 world;
varying vec2 leaf;
varying flat vec4 tint_species;
varying flat vec3 stand;

// Remove the stand before the corresponding ground becomes visible. The
// two channels are the next and previous exploration distance fields.
float deep_cloud(vec2 p) {
	vec2 s = fog_state(p).rg;
	float d = (0.5 - mix(s.y, s.x, fog_reveal_t)) * fog_sdf_range;
	return smoothstep(4.0, 11.0, d) * fog_outside_town(p);
}

void vertex() {
	float cell = INSTANCE_CUSTOM.a;
	float species = floor(cell * 0.25);
	vec2 root = INSTANCE_CUSTOM.rg;
	tint_species = vec4(crown_tint(root, species), species);
	float y = INSTANCE_CUSTOM.b;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float height = max(0.01, length(MODEL_MATRIX[2].xyz));
	float span = max(0.01, length(MODEL_MATRIX[1].xyz));
	// Project a full crown and a soft foot, omitting the empty border
	// around the baked views. All three species fade out before the cut.
	// Keep at least twelve empty texels on the top and both sides of
	// every 320 px view for filtering. See verify_atlas_trim in canopy QA.
	vec2 frame = crown_frame(species);
	float top = frame.x;
	float across = frame.y;
	float k = mix(top, 0.5 + 0.24 * height / span, 0.5 - VERTEX.y);
	float side = VERTEX.x * across;
	UV = (vec2(mod(cell, grid), floor(cell / grid)) + vec2(0.5 + side, k)) / grid;
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	world = origin + right * side * length(MODEL_MATRIX[0].xyz) + up * (0.5 - k) * span;
	leaf = vec2(0.5 + (0.5 - k) * span / height, dot(world.xz - root, right.xz) / height);
	float density = fract(dot(root, vec2(0.374221, -0.69237)));
	stand = vec3(y, density, 0.0);
	if (fog_enabled && fog_valley_half <= 0.0) {
		// Vertex-stage explicit LOD keeps the opacity identical over a card.
		vec2 s = textureLod(fog_state_tex, fog_uv(root), 0.0).rg;
		float d = (0.5 - mix(s.y, s.x, fog_reveal_t)) * fog_sdf_range;
		stand.z = smoothstep(4.0, 11.0, d) * fog_outside_town(root);
	}
	if (stand.z <= 0.0) {
		world = origin;
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec4 c = texture(atlas, UV, -0.35);
	if (c.a < 0.09) {
		discard;
	}
	vec2 ray = fog_view_dir.xz / max(-fog_view_dir.y, 0.3);
	vec2 land = world.xz + ray * (world.y - stand.x);
	float base = fog_height_lo + texture(fog_height_tex, fog_height_uv(land)).g * fog_height_span;
	land = world.xz + ray * (world.y - base);
	float hidden = stand.z * deep_cloud(land);
	float billow = texture(fog_noise_tex, (land - fog_wind * TIME * fog_drift_speed) / 21.0).r;
	float summit = smoothstep(0.27 + 0.12 * billow, 0.79, leaf.x);
	vec3 lit = crown_color(c.rgb, tint_species.rgb, tint_species.a, leaf.x, leaf.y);
	float haze = mix(0.19, 0.06, summit);
	ALBEDO = mix(lit * vec3(0.79, 0.86, 0.92), fog_silhouette, haze);
	ALPHA = c.a * hidden * summit * (0.56 + 0.24 * stand.y) * (1.04 - 0.32 * billow);
}
