shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque, skip_vertex_transform;

// INSTANCE_CUSTOM.rg = trunk x/z, b = shown, a = atlas cell. The atlas
// contains four yaws of each species, in OwnerTrees.NAMES order. The third
// basis vector carries tree height, the first two hold the projection size.
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float grid = 8.0;
uniform float alpha_cut = 0.5;
uniform bool trim_cards = false;
uniform bool grade_on = true;

#include "res://src/forest_rescue/world/forest_crown_color.gdshaderinc"
#include "res://src/forest_rescue/world/forest_fog_receiver.gdshaderinc"

varying flat vec4 tint_species;
varying vec2 crown_position;
varying vec3 world;

void vertex() {
	float cell = INSTANCE_CUSTOM.a;
	vec2 root = INSTANCE_CUSTOM.rg;
	float species = floor(cell * 0.25);
	tint_species = vec4(crown_tint(root, species), species);
	// Keep the same mapping through the bottom of the trunk. Move both
	// the edge of the plane and the corresponding UV by the same amount.
	// This also saves discarded fragments when the plane faces the sun.
	if (trim_cards && species < 2.5) {
		vec2 frame = crown_frame(species);
		VERTEX.x *= frame.y;
		VERTEX.y = 0.5 - mix(frame.x, 0.925, UV.y);
		UV = vec2(0.5 + VERTEX.x, 0.5 - VERTEX.y);
	}
	UV = (vec2(mod(cell, grid), floor(cell / grid)) + mix(vec2(0.002), vec2(0.998), UV)) / grid;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float w = length(MODEL_MATRIX[0].xyz);
	float h = length(MODEL_MATRIX[1].xyz);
	float height = max(length(MODEL_MATRIX[2].xyz), 0.01);
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	vec3 view = INV_VIEW_MATRIX[2].xyz;
	world = origin + right * VERTEX.x * w + up * VERTEX.y * h;
	// Recover height along the camera ray for the colour gradient only.
	// The depth plane must stay above the ground where the lowest branches
	// project in front of the foot, or the terrain cuts the canopy in half.
	float depth = dot(world.xz - root, view.xz) / max(dot(view.xz, view.xz), 0.20);
	crown_position = vec2(0.5 + (world.y - origin.y - view.y * depth) / height, dot(world.xz - root, right.xz) / height);
	if (INSTANCE_CUSTOM.b < 0.5) {
		world = origin; // whole-tree fade copy is active
	}
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	vec4 c = texture(atlas, UV, -0.55);
	if (c.a < alpha_cut) {
		discard;
	}
	if (grade_on) {
		c.rgb = crown_color(c.rgb, tint_species.rgb, tint_species.a, crown_position.x, crown_position.y);
	}
	vec3 fog = fog_receive(world, TIME, fog_close(PROJECTION_MATRIX));
	vec3 veil = fog_leaf_tint(world, fog.x, TIME, fog_close(PROJECTION_MATRIX));
	vec3 color = mix(c.rgb * (1.0 - fog.z), veil, max(fog.y, fog.x));
	ALBEDO = forest_airlight(color, world);
}
