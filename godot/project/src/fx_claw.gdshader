shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// Claw rake (build 1035, the owner's Viking Rise reference): three crimson streaks with white-hot edges
// tear across the struck soldiers one after another and fade. Camera-facing quad, `angle` turns it in
// screen space; `streaks` 3 for a claw rake, 1 for a bite's crescent.
uniform vec4 tint : source_color = vec4(0.86, 0.05, 0.07, 1.0);
uniform float progress = 0.0;
uniform float angle = 0.0;
uniform float size = 2.0;
uniform float streaks = 3.0;
uniform float bend = 0.22;

void vertex() {
	vec2 local = VERTEX.xy * size * vec2(1.7, 1.0);
	float c = cos(angle);
	float s = sin(angle);
	VERTEX.xy = vec2(c * local.x - s * local.y, s * local.x + c * local.y);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float t = clamp(progress, 0.0, 1.0);
	float fade = 1.0 - smoothstep(0.45, 1.0, t);
	vec3 pc = vec3(0.0);
	float pa = 0.0;
	for (int k = 0; k < 3; k++) {
		float fk = float(k);
		if (fk >= streaks) {
			break;
		}
		float offset = streaks > 1.5 ? (fk - 1.0) * 0.36 : 0.0;
		float head = mix(-1.15, 1.25, smoothstep(0.0, 0.32, t - fk * 0.045));
		float x = p.x;
		float centre = offset + bend * (x * x - 0.35) - x * 0.08;
		float span = clamp((x + 1.0) * 0.5, 0.0, 1.0);
		float width = 0.15 * pow(sin(3.14159 * span), 0.8) * (1.0 + 0.25 * (1.0 - abs(offset) * 2.0));
		float d = abs(p.y - centre);
		float drawn = smoothstep(0.0, 0.08, head - x);
		// the freshly torn part burns brightest, the tail cools
		float heat = exp(-max(head - x, 0.0) * 1.6);
		float glow = exp(-d / max(width * 1.4, 0.001)) * 0.45;
		float body = 1.0 - smoothstep(width * 0.45, width, d);
		float core = 1.0 - smoothstep(width * 0.1, width * 0.32, d);
		float a_glow = glow * drawn * fade;
		pc = vec3(0.45, 0.0, 0.02) * a_glow + pc * (1.0 - a_glow);
		pa = a_glow + pa * (1.0 - a_glow);
		float a_body = body * drawn * fade;
		pc = tint.rgb * a_body + pc * (1.0 - a_body);
		pa = a_body + pa * (1.0 - a_body);
		float a_core = core * drawn * fade * (0.55 + 0.45 * heat);
		pc = vec3(1.0, 0.82, 0.8) * a_core + pc * (1.0 - a_core);
		pa = a_core + pa * (1.0 - a_core);
	}
	ALBEDO = pa > 0.001 ? clamp(pc / pa, 0.0, 1.0) : vec3(0.0);
	ALPHA = clamp(pa * tint.a, 0.0, 1.0);
}
