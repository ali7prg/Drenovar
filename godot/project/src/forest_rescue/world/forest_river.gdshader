shader_type spatial;
render_mode cull_disabled;

// «Лес потерянных» river (world layer override of the city water strip, flag ON only).
// art/01 east river: deep blue-teal channel, lighter shallows along the banks, subtle flow
// streaks along the current and foam where the water meets the bank rocks.
// Bank geometry is analytic (same river as landscape.gd / ForestAtlas.river_center_analytic).

uniform sampler2D ripple_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 deep_color : source_color = vec3(0.16, 0.29, 0.34);
uniform vec3 mid_color : source_color = vec3(0.24, 0.40, 0.45);
uniform vec3 shallow_color : source_color = vec3(0.39, 0.55, 0.57);
uniform vec3 foam_color : source_color = vec3(0.86, 0.90, 0.88);
uniform vec4 bridge_rect = vec4(76.982, 18.0, 27.0, 4.0);   // shade under the deck (x, z, w, d)
uniform float flow_speed = 1.1;
uniform vec4 lake_circle = vec4(0.0, 0.0, 0.0, 0.0);   // atlas v2 reedy lake (x, z, semi-major, on): no bank foam/rim inside
uniform vec4 lake_shape = vec4(1.0, 1.0, 0.0, 0.0);    // (semi-minor / semi-major, cos rot, sin rot, -): an ellipse

varying vec3 world;

float river_center(float z) {
	float k = (z + 25.0) / 15.0;          // (GLSL pow() is undefined for a negative base)
	return z + 66.0 + 8.0 * sin(z * 0.068) + 3.5 * cos(z * 0.127 + 0.3) + 9.0 * exp(-k * k);
}

float half_width(float z) {
	return 4.3 + 0.65 * sin(z * 0.093 + 1.4) + 0.9;
}

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world.xz;
	float c = river_center(p.y);
	// river tangent (dx/dz) -> flow direction in xz
	float dc = (river_center(p.y + 0.5) - river_center(p.y - 0.5));
	vec2 flow = normalize(vec2(dc, 1.0));
	vec2 across = vec2(flow.y, -flow.x);
	float hw = half_width(p.y);
	float u = clamp(abs(p.x - c) / hw, 0.0, 1.6);            // 0 centre .. 1 wet edge
	vec2 q = vec2(dot(p, across), dot(p, flow));
	float t = TIME * flow_speed;
	float streak = texture(noise_tex, vec2(q.x / 3.5, (q.y - t) / 21.0)).r;
	float ripple = texture(noise_tex, vec2(q.x / 7.0 + 0.3, (q.y - t * 1.4) / 9.0)).g;
	float depth = 1.0 - smoothstep(0.25, 0.95, u + (ripple - 0.5) * 0.18);
	// the reedy lake shares this depth field (forest_water.gdshader takes the same max)
	vec2 lq = p - lake_circle.xy;
	vec2 lr = vec2(dot(lq, lake_shape.yz), dot(lq, vec2(-lake_shape.z, lake_shape.y)));
	float ld = length(vec2(lr.x, lr.y / max(lake_shape.x, 0.05))) / max(lake_circle.z, 0.01);
	depth = max(depth, lake_circle.w * smoothstep(0.0, 1.0, pow(clamp((1.0 - ld) / 0.55, 0.0, 1.0), 0.8)));
	vec3 col = mix(shallow_color, mix(mid_color, deep_color, smoothstep(0.35, 1.0, depth)), smoothstep(0.0, 0.45, depth));
	col *= 0.93 + 0.14 * streak;
	// foam where the water meets the bank / bank rocks, broken and drifting
	float foam_n = texture(noise_tex, vec2(q.x / 2.2, (q.y - t * 0.6) / 4.0)).b;
	float foam_patch = texture(noise_tex, vec2(p.x / 19.0, p.y / 23.0)).r;   // rocky stretches
	float in_lake = lake_circle.w * (1.0 - smoothstep(1.0 - 1.5 / max(lake_circle.z, 1.0), 1.0 + 1.0 / max(lake_circle.z, 1.0), ld));
	float foam = smoothstep(0.82, 0.97, u) * smoothstep(0.55, 0.85, foam_n) * smoothstep(0.42, 0.62, foam_patch) * (1.0 - in_lake);
	col = mix(col, foam_color, clamp(foam, 0.0, 0.7));
	// wet dark rim where the water laps the bank (none where the river opens into the lake)
	col *= 1.0 - 0.18 * smoothstep(0.9, 1.0, u) * (1.0 - in_lake);
	// shade under the bridge deck (soft)
	vec2 b0 = bridge_rect.xy;
	vec2 b1 = bridge_rect.xy + bridge_rect.zw;
	// (smoothstep needs edge0 < edge1 in GLSL: equal edges are undefined)
	vec2 inside = smoothstep(b0 - vec2(0.5, 1.5), b0 + vec2(0.5, 0.5), p) * (1.0 - smoothstep(b1 - vec2(0.5, 0.5), b1 + vec2(0.5, 1.5), p));
	col *= 1.0 - 0.35 * inside.x * inside.y;
	float cover = foam;
	vec2 movement = flow * t * -0.05;
	vec2 slope = texture(ripple_tex, p / 5.87 + movement).rg * 2.0 - 1.0;
	slope *= (0.24 + depth * 0.27) * (1.0 - cover);
	NORMAL = normalize(mat3(VIEW_MATRIX) * vec3(slope.x, 1.0, slope.y));
	float facing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = col * vec3(0.76, 0.72, 0.68);
	EMISSION = vec3(0.09, 0.135, 0.15) * facing * facing * (1.0 - cover);
	ROUGHNESS = mix(0.22, 0.72, cover);
	SPECULAR = 0.34;
}
