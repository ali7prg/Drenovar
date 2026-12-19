shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled, cull_disabled;

// Each droplet leaves and returns to the physical water surface. The
// billboard is stretched in the direction of its projected velocity.
varying float opacity;

void vertex() {
	vec4 seed = INSTANCE_CUSTOM;
	float vy = 1.85 + 3.35 * seed.g * seed.g;
	float lifetime = 2.0 * vy / 9.81;
	float phase = fract(TIME / lifetime + seed.r);
	float age = phase * lifetime;
	float angle = seed.b * 6.2831853;
	vec3 speed = vec3(cos(angle) * (1.13 + seed.a), vy, sin(angle) * (1.13 + seed.a));
	vec3 p = MODEL_MATRIX[3].xyz + age * (speed - vec3(0.0, 4.905 * age, 0.0));
	vec4 view_pos = VIEW_MATRIX * vec4(p, 1.0);
	vec2 motion = (mat3(VIEW_MATRIX) * (speed - vec3(0.0, 9.81 * age, 0.0))).xy;
	vec2 dir = motion / max(0.001, length(motion));
	float distant = 1.0 - smoothstep(0.015, 0.06, PROJECTION_MATRIX[1][1]);
	float size = (0.051 + seed.a * 0.065) * (1.0 + distant * 1.15);
	view_pos.xy += dir * VERTEX.y * (size + length(motion) * 0.021)
		+ vec2(-dir.y, dir.x) * size * VERTEX.x;
	POSITION = PROJECTION_MATRIX * view_pos;
	opacity = (0.57 + 0.37 * seed.a) * smoothstep(0.01, 0.19, phase)
		* (1.0 - smoothstep(0.67, 0.99, phase)) * (1.0 - 0.48 * distant);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	ALBEDO = vec3(0.69, 0.842, 0.88);
	ALPHA = (1.0 - smoothstep(0.05, 1.0, dot(p, p))) * opacity;
}
