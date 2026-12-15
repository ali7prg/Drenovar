shader_type spatial;
render_mode cull_disabled;

varying vec3 blade_colour;
varying float tip;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	tip = smoothstep(0.0, 0.28, VERTEX.y);
	float seed = fract(dot(origin.xz, vec2(0.213, 0.571)));
	blade_colour = mix(vec3(0.64, 0.8, 0.61), vec3(1.1, 1.02, 0.69), seed) * (0.55 + 0.45 * tip);
	float sway = sin(TIME * 1.7 + origin.x * 0.23 + origin.z * 0.37);
	VERTEX.x += sway * VERTEX.y * VERTEX.y * 0.2;
}

void fragment() {
	ALBEDO = COLOR.rgb * blade_colour;
	AO = 0.67 + 0.33 * tip;
	ROUGHNESS = 0.88;
	SPECULAR = 0.17;
}
