shader_type spatial;
render_mode cull_disabled;

varying vec3 blade_colour;
varying float tip;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	tip = smoothstep(0.0, 0.28, VERTEX.y);
	float seed = fract(dot(origin.xz, vec2(0.213, 0.571)));
	// Deep roots soften into lighter straw only on green blades. Preserve
	// the white and golden flowers sharing the meadow batch.
	float leaf = smoothstep(0.03, 0.23, COLOR.g - COLOR.b) * (1.0 - smoothstep(0.02, 0.18, COLOR.r - COLOR.g));
	vec3 olive = mix(vec3(0.76, 0.85, 0.61), vec3(1.24, 1.03, 0.72), seed);
	blade_colour = mix(vec3(1.0), olive, leaf) * (0.47 + 0.56 * tip);
	float sway = sin(TIME * 1.7 + origin.x * 0.23 + origin.z * 0.37);
	VERTEX.x += sway * VERTEX.y * VERTEX.y * 0.2;
}

void fragment() {
	ALBEDO = COLOR.rgb * blade_colour;
	AO = 0.67 + 0.33 * tip;
	ROUGHNESS = 0.88;
	SPECULAR = 0.17;
}
