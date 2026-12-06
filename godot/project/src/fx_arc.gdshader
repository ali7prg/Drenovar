shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A heavy sweep of tusks or antlers (build 1035, round 2: Kamneklyk, Velkor), first pass: the arc's body (the
// ragged energy streak of godot/tools/battle_fx/make_fx_atlases.py bent round the arc) in a deeper shade, so it
// reads over bright ground; fx_arc_glow.gdshader adds its light (next pass, the same parameters). Camera-facing
// quad turned by `angle` so the arc sweeps through the contact (local +X); `flip` sweeps it the other way.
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
	// the crescent's body: a deeper shade of its colour, solid enough to frame the light over grass, sand and the
	// fire of the hit (the glow pass lights its core)
	ALBEDO = tint.rgb * vec3(0.62, 0.5, 0.42);
	ALPHA = clamp(tex.a * on * fade * (0.5 + 0.35 * along) * tint.a, 0.0, 1.0);
}
