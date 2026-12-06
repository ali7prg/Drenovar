shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// Claw marks (build 1035; round 3b after the reference wolf, wolf_b t=6.33-6.67). First pass: their deep crimson
// body (blood-red pigment, so it shows on bright ground too) with a brighter red outer edge; fx_claw_glow.gdshader
// adds the light of the freshly torn edge (next pass, the same parameters).
//   curve 0: `streaks` 3, a claw rake: three parallel curved slashes (arcs of one circle, the outer one longest),
//            each a crescent tapering to both ends, torn one after another; `streaks` 1, a bite's single crescent;
//   curve 1: «Кровавый прыжок»: one broad crescent sweeping round a point (the struck soldiers) on the side
//            local +Y points to.
// The convex side faces local +Y; `angle` turns the camera-facing quad, `flip` mirrors the sweep. The streak of
// godot/tools/battle_fx/make_fx_atlases.py frays them along their length.
uniform vec4 tint : source_color = vec4(0.75, 0.02, 0.07, 1.0);
uniform float progress = 0.0;
uniform float angle = 0.0;
uniform float size = 2.0;
uniform float streaks = 3.0;
uniform float flip = 0.0;
uniform float curve = 0.0;
uniform sampler2D streak : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	// a rake's slashes are wide and low: half the quad's height is enough
	vec2 local = VERTEX.xy * size * vec2(1.0, curve > 0.5 ? 1.0 : 0.5);
	float c = cos(angle);
	float s = sin(angle);
	VERTEX.xy = vec2(c * local.x - s * local.y, s * local.x + c * local.y);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	// +Y up, in quad half-widths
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
	// 0..1 along the mark (from -span to +span round the centre, 0 at local +Y)
	float s = atan(d.x, d.y) / span * 0.5 + 0.5;
	vec3 pc = vec3(0.0);
	float pa = 0.0;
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
		vec4 tex = texture(streak, vec2(clamp(s, 0.0, 1.0), clamp(0.25 + clamp(v, -1.0, 1.0) * 0.24, 0.005, 0.495)));
		float band = (1.0 - smoothstep(0.7, 1.0, abs(v))) * inarc * drawn * step(0.0005, w) * mix(0.65, 1.0, tex.a);
		// deep crimson inside, the tint across the middle, a brighter red rim on the convex edge
		vec3 body = mix(vec3(0.3, 0.0, 0.025), tint.rgb, smoothstep(-1.0, 0.3, v));
		body = mix(body, vec3(1.0, 0.16, 0.12), smoothstep(0.45, 0.8, v));
		float a_body = band * fade;
		pc = body * a_body + pc * (1.0 - a_body);
		pa = a_body + pa * (1.0 - a_body);
	}
	ALBEDO = pa > 0.001 ? clamp(pc / pa, 0.0, 1.0) : vec3(0.0);
	ALPHA = clamp(pa * 0.94 * tint.a, 0.0, 1.0);
}
