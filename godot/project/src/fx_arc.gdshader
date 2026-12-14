shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A heavy sweep of tusks or antlers (build 1035; round 3b: Kamneklyk's «Размах клыков», Velkor's strike and
// «Рогатый таран»): an energy crescent of light, one pass. A thin white-hot outer edge (added) with a saturated body
// in `tint` (emerald, gold-orange) under it that fades to nothing within a short band behind the edge: an arc band
// about a fifth of its radius wide, never a filled shape. Premultiplied: the body's colour replaces a little of what
// is under it, so it stays saturated on bright ground too, never darker than its own colour. The crescent's sharp head sweeps
// through the contact (local +X) over the first half of its life, its body tapering into a thin tail behind it,
// ragged along its length (the streak of godot/tools/battle_fx/make_fx_atlases.py). Camera-facing quad turned by
// `angle`; `flip` sweeps it the other way.
uniform vec4 tint : source_color = vec4(1.0, 0.6, 0.12, 1.0);
uniform float progress = 0.0;
uniform float angle = 0.0;
uniform float size = 2.0;
uniform float flip = 0.0;
uniform sampler2D streak : source_color, filter_linear_mipmap, repeat_disable;

// the crescent's outer edge (quad half-widths) and the longest stretch of it lit behind the head (radians)
const float EDGE = 0.76;
const float TAIL = 1.6;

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
	float head = mix(-1.25, 1.35, smoothstep(0.0, 0.5, t));
	float behind = head - a;
	// 1 at the head, 0 at the end of the tail
	float along = 1.0 - clamp(behind / TAIL, 0.0, 1.0);
	float on = step(0.0, behind) * step(behind, TAIL);
	// thickest a little behind the sharp head, thinning into the tail: at most ~0.19 of the radius
	float thick = 0.19 * smoothstep(0.0, 0.14, behind) * pow(along, 0.6);
	float inside = EDGE - r;
	vec4 tex = texture(streak, vec2(clamp(along * 0.9 + 0.05, 0.0, 1.0), clamp(0.25 + clamp(inside / max(thick, 0.01), 0.0, 1.0) * 0.24, 0.005, 0.495)));
	// the colour body under the edge, gone within its band
	// solid under the edge, thinning toward the inner side of the band, gone at its width
	float body = step(0.0, inside) * mix(1.0, 0.45, clamp(inside / max(thick, 0.004), 0.0, 1.0)) * (1.0 - smoothstep(thick * 0.6, thick, inside));
	body *= mix(0.6, 1.0, tex.a);
	// the white-hot edge, a few pixels wide, hottest near the head
	float edge = exp(-abs(inside) / 0.012) * smoothstep(0.0, 0.08, behind) * pow(along, 0.5);
	float fade = 1.0 - smoothstep(0.5, 1.0, t);
	float heat = along * along;
	// (never overdriven: its own saturated colour, the white only at the edge)
	vec3 colour = tint.rgb * (0.92 + 0.08 * heat);
	vec3 white = mix(vec3(1.0, 1.0, 0.96), tint.rgb, 0.15);
	float lit = edge * (0.8 + 0.6 * heat);
	vec3 light = (colour * min(body * 1.4, 1.0) * (1.0 - lit) + white * lit) * on * fade;
	ALBEDO = clamp(light, 0.0, 1.0) * tint.a;
	ALPHA = clamp(body * 0.85 * (1.0 - lit) * on * fade * tint.a, 0.0, 1.0);
}
