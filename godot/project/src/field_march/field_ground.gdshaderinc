// Build 1035 field march: the body of the ground marks' shaders (field_ground.gdshader: on the ground, under the
// soldiers; field_ground_top.gdshader: over everything, like the march arrows, so a mark behind a tree crown
// is still seen).
// Build 1035 field march: marks drawn on the ground of the city map (src/field_march/field_ground.gd).
// One mesh per mark, laid on the terrain in the vertex shader from a few sampled heights (no mesh is
// rebuilt while a mark moves) and drawn a little towards the camera, so it lies on the grass while the
// soldiers standing on it still hide it.
//   mode 0  destination ring (Viking Rise «марш сюда»): bright disc, ring, slow pulse
//   mode 1  selection: white dashed circle round a standing army with a soft fill, turning slowly
//   mode 2  drag line: white dashes from the army to the finger
//   mode 3  the order on its way, before the server's route comes: the same dashes as mode 4, straight
//   mode 4  the route of a walking field army: round 3 (Viking Rise drag_1), a thin line of green dashes
//           along the server's route from the block's front edge (from_m) to the flag at its spot, on a strip
//           built for that route (world positions, UV.x metres); COLOR.a hides it inside the town and on the
//           wall band (field_ground.gd _route_strip), so it is never drawn over the palisade or a tower
// Discs (0, 1) use a 16x16 plane: UV over [center - radius, center + radius]^2, heights on a 9x9 grid.
// Lines (2, 3) use a 48-segment strip: UV.x along a -> b, UV.y across, 49 heights along.

uniform int mode = 0;
uniform vec3 center = vec3(0.0);
uniform float radius = 1.0;
uniform vec3 a = vec3(0.0);
uniform vec3 b = vec3(1.0, 0.0, 0.0);
uniform float width = 0.4;
uniform float heights[81];
uniform float lift = 0.08;
uniform float bias = 0.7;
uniform vec4 tint : source_color = vec4(0.30, 0.92, 0.42, 1.0);
uniform vec4 core : source_color = vec4(0.55, 1.0, 0.62, 1.0);
uniform float alpha = 1.0;
uniform float clock = 0.0;      // seconds (0 and still with less motion)
uniform float invalid = 0.0;    // 1: a cross in the disc (a spot the army cannot take)
uniform float dashes = 30.0;
uniform float from_m = 0.0;     // mode 4: metres of the route already walked
uniform float route_m = 1.0;    // mode 4: the route's length

varying vec2 local;
varying float length_m;
varying float mask;

float grid_height(vec2 uv) {
	vec2 g = clamp(uv, 0.0, 1.0) * 8.0;
	int ix = min(int(floor(g.x)), 7);
	int iz = min(int(floor(g.y)), 7);
	vec2 f = g - vec2(float(ix), float(iz));
	float h00 = heights[iz * 9 + ix];
	float h10 = heights[iz * 9 + ix + 1];
	float h01 = heights[(iz + 1) * 9 + ix];
	float h11 = heights[(iz + 1) * 9 + ix + 1];
	return mix(mix(h00, h10, f.x), mix(h01, h11, f.x), f.y);
}

void vertex() {
	vec3 w;
	mask = 1.0;
	if (mode == 4) {
		w = VERTEX + vec3(0.0, lift, 0.0);
		local = vec2(UV.x, UV.y * 2.0 - 1.0);
		length_m = route_m;
		mask = COLOR.a;
	} else if (mode <= 1) {
		vec2 p = UV * 2.0 - 1.0;
		local = p;
		length_m = radius;
		w = vec3(center.x + p.x * radius, grid_height(UV) + lift, center.z + p.y * radius);
	} else {
		float t = UV.x;
		float s = UV.y * 2.0 - 1.0;
		vec2 d = b.xz - a.xz;
		float l = max(length(d), 0.001);
		vec2 dir = d / l;
		vec2 across = vec2(-dir.y, dir.x);
		vec2 xz = mix(a.xz, b.xz, t) + across * s * width * 0.5;
		float fi = clamp(t, 0.0, 1.0) * 48.0;
		int i = min(int(floor(fi)), 47);
		float h = mix(heights[i], heights[i + 1], fi - float(i));
		w = vec3(xz.x, h + lift, xz.y);
		local = vec2(t * l, s);
		length_m = l;
	}
	vec4 view = VIEW_MATRIX * vec4(w, 1.0);
	view.z += bias;
	POSITION = PROJECTION_MATRIX * view;
}

void fragment() {
	float a_out = 0.0;
	vec3 colour = tint.rgb;
	if (mode == 0) {
		float r = length(local);
		// Viking Rise's marker: a bright disc in a darker ring, a soft glow round it.
		float disc = 1.0 - smoothstep(0.40, 0.46, r);
		float ring = smoothstep(0.56, 0.61, r) * (1.0 - smoothstep(0.80, 0.86, r));
		float glow = (1.0 - smoothstep(0.46, 1.0, r)) * 0.35;
		float pulse_r = 0.55 + fract(clock * 0.55) * 0.45;
		float pulse = (clock > 0.0) ? (1.0 - smoothstep(0.0, 0.05, abs(r - pulse_r))) * (1.0 - fract(clock * 0.55)) * 0.6 : 0.0;
		vec3 c = mix(tint.rgb, core.rgb, disc);
		float cross_mark = 0.0;
		if (invalid > 0.5) {
			vec2 q = abs(mat2(vec2(0.7071, -0.7071), vec2(0.7071, 0.7071)) * local);
			cross_mark = (1.0 - smoothstep(0.07, 0.1, min(q.x, q.y))) * (1.0 - smoothstep(0.30, 0.34, max(q.x, q.y)));
			c = mix(c, vec3(1.0), cross_mark);
		}
		colour = c;
		a_out = max(max(disc * 0.92, ring * 0.95), max(glow, pulse));
		a_out = max(a_out, cross_mark);
	} else if (mode == 1) {
		float r = length(local);
		float angle = atan(local.y, local.x) + clock * 0.35;
		float dash = step(0.42, fract(angle / 6.2831853 * dashes));
		float rim = smoothstep(0.86, 0.885, r) * (1.0 - smoothstep(0.965, 0.99, r));
		float fill = (1.0 - smoothstep(0.80, 0.87, r)) * mix(0.10, 0.26, smoothstep(0.15, 0.86, r));
		float gap = rim * (1.0 - dash) * 0.16;
		colour = (gap > rim * dash && gap > fill) ? vec3(0.04, 0.05, 0.04) : tint.rgb;
		a_out = max(rim * dash * 0.96, max(fill, gap));
	} else if (mode == 2) {
		float d = local.x;
		float dash = step(0.42, fract((d - clock * 1.2) / 1.25));
		float side = 1.0 - smoothstep(0.55, 1.0, abs(local.y));
		float ends = smoothstep(0.0, 0.8, d) * (1.0 - smoothstep(length_m - 0.4, length_m, d));
		a_out = dash * side * ends;
	} else {
		// 3 and 4: Viking Rise's thin green dashes, flowing slowly towards the flag (stopping short of its disc)
		float d = local.x;
		float start = (mode == 4) ? from_m : 0.0;
		float cell = fract((d - clock * 1.1) / 1.7);
		float dash = smoothstep(0.0, 0.06, cell) * (1.0 - smoothstep(0.46, 0.52, cell));
		float side = 1.0 - smoothstep(0.45, 1.0, abs(local.y));
		float ends = smoothstep(start, start + 0.5, d) * (1.0 - smoothstep(length_m - 1.5, length_m - 1.0, d));
		a_out = dash * side * ends * clamp(mask, 0.0, 1.0);
	}
	ALBEDO = colour;
	ALPHA = clamp(a_out * alpha * tint.a, 0.0, 1.0);
}
