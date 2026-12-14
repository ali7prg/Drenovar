shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

// The light of a lunging creature's smear (build 1035, round 2), added over fx_trail.gdshader (next pass, the
// same parameters): bright speed lines along its middle, strongest at the body.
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
	// bright speed lines along the smear
	float fibres = texture(streak, vec2(0.1 + along * 0.8, clamp(0.25 + across * 0.2, 0.005, 0.495))).a;
	float lines = pow(0.5 + 0.5 * sin(across * 23.0 + fibres * 4.0), 6.0);
	float side = exp(-across * across * 2.4);
	float body = smoothstep(0.15, 0.95, along);
	ALBEDO = clamp((tint.rgb * 0.45 + vec3(0.6, 0.3, 0.25) * lines) * side * body * strength, 0.0, 1.0);
	ALPHA = clamp(tint.a, 0.0, 1.0);
}
