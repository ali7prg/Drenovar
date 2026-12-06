shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// The light of the claw marks (build 1035; round 3b), added over fx_claw.gdshader (next pass, the same
// parameters and the same curved slashes): their convex edge glows red, and the freshly torn stretch just behind
// each slash's tearing head burns hot pink-white for a moment.
uniform vec4 tint : source_color = vec4(0.75, 0.02, 0.07, 1.0);
uniform float progress = 0.0;
uniform float angle = 0.0;
uniform float size = 2.0;
uniform float streaks = 3.0;
uniform float flip = 0.0;
uniform float curve = 0.0;
uniform sampler2D streak : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	vec2 local = VERTEX.xy * size * vec2(1.0, curve > 0.5 ? 1.0 : 0.5);
	float c = cos(angle);
	float s = sin(angle);
	VERTEX.xy = vec2(c * local.x - s * local.y, s * local.x + c * local.y);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	vec2 q = vec2(p.x * (flip > 0.5 ? -1.0 : 1.0), -p.y * (curve > 0.5 ? 1.0 : 0.5));
	float t = clamp(progress, 0.0, 1.0);
	float fade = 1.0 - smoothstep(0.4, 1.0, t);
	bool round_mark = curve > 0.5;
	float radius = round_mark ? 0.7 : 1.45;
	vec2 centre = vec2(0.0, round_mark ? 0.0 : -radius);
	float span = round_mark ? 1.25 : 0.55;
	float widest = round_mark ? 0.15 : (streaks > 1.5 ? 0.12 : 0.13);
	vec2 d = q - centre;
	float rho = length(d);
	float s = atan(d.x, d.y) / span * 0.5 + 0.5;
	vec3 light = vec3(0.0);
	for (int k = 0; k < 3; k++) {
		float fk = float(k);
		if (fk >= streaks) {
			break;
		}
		float rk = radius + (streaks > 1.5 ? (fk - 1.0) * 0.27 : 0.0);
		float head = smoothstep(0.0, 0.28, t - fk * 0.05) * 1.2;
		float drawn = smoothstep(0.0, 0.04, head - s);
		float inarc = step(0.0, s) * step(s, 1.0);
		float w = widest * pow(max(sin(3.14159265 * clamp(s, 0.0, 1.0)), 0.0), 0.75) * mix(0.85, 1.0, fk * 0.5);
		float v = (rho - rk) / max(w, 0.0001);
		float band = (1.0 - smoothstep(0.7, 1.0, abs(v))) * inarc * drawn * step(0.0005, w);
		float rim = smoothstep(0.35, 0.75, v) * (1.0 - smoothstep(0.85, 1.0, v));
		float heat = exp(-max(head - s, 0.0) * 7.0) * (1.0 - smoothstep(0.25, 0.5, t));
		light += (vec3(0.9, 0.08, 0.05) * rim * 0.55 + vec3(1.0, 0.5, 0.42) * heat * 0.75) * band;
	}
	ALBEDO = clamp(light * fade, 0.0, 1.0);
	ALPHA = clamp(tint.a, 0.0, 1.0);
}
