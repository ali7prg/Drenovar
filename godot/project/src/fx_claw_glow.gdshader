shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// The light of a claw rake (build 1035, round 2), added over fx_claw.gdshader (next pass, the same parameters):
// the streaks' hot cores burn crimson to pink-white, brightest where freshly torn, so they glow over bright ground.
uniform vec4 tint : source_color = vec4(0.86, 0.05, 0.07, 1.0);
uniform float progress = 0.0;
uniform float angle = 0.0;
uniform float size = 2.0;
uniform float streaks = 3.0;
uniform float bend = 0.22;
uniform sampler2D streak : source_color, filter_linear_mipmap, repeat_disable;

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
	vec3 light = vec3(0.0);
	for (int k = 0; k < 3; k++) {
		float fk = float(k);
		if (fk >= streaks) {
			break;
		}
		float offset = streaks > 1.5 ? (fk - 1.0) * 0.36 : 0.0;
		float head = mix(-1.15, 1.25, smoothstep(0.0, 0.32, t - fk * 0.045));
		float x = p.x;
		float centre = offset + bend * (x * x - 0.35) - x * 0.08;
		float half_w = 0.17 * (1.0 + 0.25 * (1.0 - abs(offset) * 2.0));
		float v = (p.y - centre) / half_w;
		float drawn = smoothstep(0.0, 0.08, head - x) * fade;
		float heat = exp(-max(head - x, 0.0) * 1.6);
		vec4 tex = texture(streak, vec2(clamp((x + 1.0) * 0.5, 0.0, 1.0), clamp(0.25 + v * 0.25, 0.005, 0.495)));
		light += tint.rgb * tex.a * drawn * (0.35 + 0.5 * heat) + vec3(1.0, 0.72, 0.72) * tex.r * drawn * (0.45 + 0.6 * heat);
	}
	ALBEDO = clamp(light, 0.0, 1.0);
	ALPHA = clamp(tint.a, 0.0, 1.0);
}
