shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

// The smear a lunging creature leaves along its path (build 1035, round 2: Tenerys' pounce, Velkor's charge,
// Kamneklyk's sweep): a ribbon from where the body was a moment ago (from_point) to where it is (to_point),
// `width` metres across, facing the camera: a deep smear in `tint`, densest at the body and gone toward the tail
// (fx_trail_glow.gdshader adds its light, next pass, the same parameters).
uniform vec3 from_point = vec3(0.0);
uniform vec3 to_point = vec3(1.0, 0.0, 0.0);
uniform float width = 1.0;
uniform vec4 tint : source_color = vec4(1.0, 0.15, 0.1, 1.0);
uniform float strength = 1.0;
uniform sampler2D streak : source_color, filter_linear_mipmap, repeat_disable;
varying float along;
varying float across;

void vertex() {
	float t = VERTEX.y + 0.5;
	vec4 va = VIEW_MATRIX * vec4(from_point, 1.0);
	vec4 vb = VIEW_MATRIX * vec4(to_point, 1.0);
	vec2 d = vb.xy - va.xy;
	vec2 dir = length(d) > 0.0001 ? normalize(d) : vec2(1.0, 0.0);
	vec4 v = mix(va, vb, t);
	v.xy += vec2(-dir.y, dir.x) * VERTEX.x * width;
	POSITION = PROJECTION_MATRIX * v;
	along = t;
	across = VERTEX.x * 2.0;
}

void fragment() {
	// a broad smear (wider than the body, so it shows beside it), streaked by the fibres of the energy streak of
	// make_fx_atlases.py, deep crimson, densest at the body and thinning out toward where the lunge began
	float fibres = texture(streak, vec2(0.1 + along * 0.8, clamp(0.25 + across * 0.2, 0.005, 0.495))).a;
	float side = exp(-across * across * 3.2);
	float body = smoothstep(0.0, 0.85, along);
	ALBEDO = tint.rgb * 0.62;
	ALPHA = clamp(side * (0.45 + 0.55 * fibres) * body * strength * 0.75 * tint.a, 0.0, 1.0);
}
