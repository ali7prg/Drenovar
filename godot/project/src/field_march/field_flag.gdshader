// Build 1035 field march, round 3 (R3.5, Viking Rise drag_1): the small green flag that stands on the disc at
// an army's spot (and at the spot of an order on its way). A quad turned to the camera about the vertical
// (field_ground.gd flag), drawn with the depth test so the wall, its towers and the trees hide it like any
// thing standing there. A pole, a pennant that flutters a little (still with less motion), a dark rim.
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float clock = 0.0;
uniform float alpha = 1.0;
// round 4: the cloth is the bright green of the disc and the dashes (field_ground.gd ARROW_GREEN), as in drag_1
uniform vec4 tint : source_color = vec4(0.42, 0.96, 0.50, 1.0);
uniform vec4 light : source_color = vec4(0.52, 1.0, 0.58, 1.0);
uniform vec4 rim : source_color = vec4(0.03, 0.16, 0.06, 1.0);

void vertex() {
	// Upright billboard (BaseMaterial3D's Y billboard), lifted a little towards the camera.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(normalize(cross(vec3(0.0, 1.0, 0.0), INV_VIEW_MATRIX[2].xyz)) * length(MODEL_MATRIX[0].xyz), 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(normalize(cross(INV_VIEW_MATRIX[0].xyz, vec3(0.0, 1.0, 0.0))) * length(MODEL_MATRIX[2].xyz), 0.0),
		MODEL_MATRIX[3]);
	MODELVIEW_NORMAL_MATRIX = mat3(MODELVIEW_MATRIX);
}

// Signed distance to a box (centre c, half size h).
float box(vec2 p, vec2 c, vec2 h) {
	vec2 d = abs(p - c) - h;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

void fragment() {
	vec2 p = vec2(UV.x, UV.y);  // y down
	float wave = sin(p.x * 9.0 - clock * 5.0) * 0.022 * smoothstep(0.3, 0.9, p.x);
	// pole: from the ground (y = 1) to the top knob
	float pole = box(p, vec2(0.26, 0.55), vec2(0.032, 0.43));
	float knob = length(p - vec2(0.26, 0.11)) - 0.055;
	// pennant: from the pole to a swallow tail, fluttering
	vec2 q = p - vec2(0.0, wave);
	float cloth = box(q, vec2(0.55, 0.32), vec2(0.27, 0.15));
	float notch = length((q - vec2(0.86, 0.32)) * vec2(1.0, 1.6)) - 0.11;
	cloth = max(cloth, -notch);
	float body = min(min(pole, knob), cloth);
	float edge = 0.028;
	float inside = 1.0 - smoothstep(-0.004, 0.004, body);
	float outline = 1.0 - smoothstep(edge - 0.004, edge + 0.004, body);
	vec3 fill = mix(light.rgb, tint.rgb, smoothstep(0.18, 0.46, q.y));
	fill = (pole < 0.0 || knob < 0.0) ? vec3(0.92, 0.98, 0.92) : fill;
	ALBEDO = mix(rim.rgb, fill, inside);
	ALPHA = clamp(max(inside * 0.96, outline * 0.85) * alpha, 0.0, 1.0);
}
