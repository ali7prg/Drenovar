shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// The red line from a fighting creature's badge down to the troop it fights (build 1035, the owner's Viking
// Rise reference). A quad stretched in clip space between two world points, a constant `width` on screen
// (a share of the viewport height); it starts `drop` below the first point (under the creature's name).
uniform vec3 from_point = vec3(0.0);
uniform vec3 to_point = vec3(0.0, -1.0, 0.0);
uniform float width = 0.004;
uniform float drop = 0.0;
uniform vec4 tint : source_color = vec4(0.95, 0.2, 0.16, 0.85);
varying float along;
varying float across;

void vertex() {
	float t = VERTEX.y + 0.5;
	vec4 ca = PROJECTION_MATRIX * VIEW_MATRIX * vec4(from_point, 1.0);
	vec4 cb = PROJECTION_MATRIX * VIEW_MATRIX * vec4(to_point, 1.0);
	ca.y -= drop * 2.0 * ca.w * sign(PROJECTION_MATRIX[1][1]);
	vec2 na = ca.xy / ca.w;
	vec2 nb = cb.xy / cb.w;
	vec2 dir = (nb - na) * VIEWPORT_SIZE;
	dir = length(dir) > 0.0001 ? normalize(dir) : vec2(0.0, 1.0);
	vec2 perp = vec2(-dir.y, dir.x) * vec2(VIEWPORT_SIZE.y / VIEWPORT_SIZE.x, 1.0);
	vec4 c = mix(ca, cb, t);
	c.xy += perp * VERTEX.x * width * 2.0 * c.w;
	POSITION = c;
	along = t;
	across = VERTEX.x * 2.0;
}

void fragment() {
	float side = abs(across);
	float ends = smoothstep(0.0, 0.03, along) * (1.0 - smoothstep(0.9, 1.0, along));
	ALBEDO = mix(tint.rgb, vec3(0.25, 0.02, 0.02), smoothstep(0.35, 0.95, side));
	ALPHA = clamp(tint.a * (1.0 - smoothstep(0.75, 1.0, side)) * ends, 0.0, 1.0);
}
