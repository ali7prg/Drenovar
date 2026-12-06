shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// The light of a tusk or antler sweep (build 1035, round 2), added over fx_arc.gdshader (next pass, the same
// parameters): a bold arc with a white-hot leading edge and a glowing ragged trail in `tint`, sweeping through the
// contact in about a third of a second.
uniform vec4 tint : source_color = vec4(1.0, 0.85, 0.55, 1.0);
uniform float progress = 0.0;
uniform float angle = 0.0;
uniform float size = 2.0;
uniform float flip = 0.0;
uniform sampler2D streak : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	vec2 local = VERTEX.xy * size;
	float c = cos(angle);
	float s = sin(angle);
	VERTEX.xy = vec2(c * local.x - s * local.y, s * local.x + c * local.y);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	p.y *= flip > 0.5 ? -1.0 : 1.0;
	float t = clamp(progress, 0.0, 1.0);
	float r = length(p);
	float a = atan(p.y, p.x);
	// the head sweeps through the contact (local +X, angle 0) over the first ~55% of the effect's life, the
	// crescent behind it stays a moment, then fades
	float head = mix(-1.25, 1.35, smoothstep(0.0, 0.55, t));
	float behind = head - a;
	float along = 1.0 - clamp(behind / 1.8, 0.0, 1.0);
	float v = (r - 0.7) / 0.42;
	vec4 tex = texture(streak, vec2(clamp(along * 0.9 + 0.05, 0.0, 1.0), clamp(0.25 + v * 0.25, 0.005, 0.495)));
	float on = step(0.0, behind) * step(behind, 1.8);
	float fade = 1.0 - smoothstep(0.55, 1.0, t);
	float heat = along * along;
	vec3 light = tint.rgb * tex.a * (0.45 + 0.8 * heat) + vec3(1.0, 0.97, 0.9) * tex.r * (0.5 + 1.1 * heat);
	ALBEDO = clamp(light * on * fade, 0.0, 1.0);
	ALPHA = clamp(tint.a, 0.0, 1.0);
}
