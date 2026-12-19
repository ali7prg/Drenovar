// Shared by the flowing channel and still pools. Keep the lake mouth in the same colour space.
uniform vec3 deep_color : source_color = vec3(0.066, 0.204, 0.222);
uniform vec3 mid_color : source_color = vec3(0.126, 0.361, 0.343);
uniform vec3 shallow_color : source_color = vec3(0.32, 0.49, 0.426);
uniform vec3 foam_color : source_color = vec3(0.83, 0.91, 0.92);
uniform vec3 pad_color : source_color = vec3(0.191, 0.294, 0.122);
uniform vec3 pad_light : source_color = vec3(0.624, 0.636, 0.219);
uniform vec3 flower_color : source_color = vec3(0.995, 0.93, 0.75);

vec3 river_tint(float depth) {
	vec3 c = mix(shallow_color, mid_color, smoothstep(0.0, 0.48, depth));
	return mix(c, deep_color, smoothstep(0.45, 1.0, depth));
}

vec3 pad_seed(vec2 cell) {
	vec3 h = fract(cell.xyx * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yxz + 33.33);
	return fract((h.xxy + h.yzz) * h.zyx);
}

// Radius + half a pixel and the small offset of the shadow all fit within one
// jittered cell. One candidate per fragment, including at the edge of a cluster.
vec4 lily(vec2 p, float density, float pixel, vec3 water) {
	vec2 q = p / 1.47;
	vec2 cell = floor(q);
	vec3 seed = pad_seed(cell);
	if (seed.z >= density || pixel >= 0.78) {
		return vec4(water, 0.0);
	}
	float aa = clamp(0.38 * pixel, 0.008, 0.105);
	float fade = 1.0 - smoothstep(0.39, 0.78, pixel);
	vec2 d = (fract(q) - 0.39 - 0.22 * seed.xy) * 1.47;
	vec3 shape = pad_seed(cell + 15.26);
	vec2 axis = normalize(shape.xy - vec2(0.5001));
	float radius = mix(0.209, 0.372, shape.z);
	// Tethered to a stem. The surface can rock the blade by a few
	// centimetres, never far enough to jump to a neighbouring cell.
	d -= axis * (0.023 * sin(2.83 * TIME + 9.21 * shape.y + cell.y));
	vec2 local = vec2(dot(d, axis), dot(d, vec2(axis.y, -axis.x)));
	local.y *= 1.09 + shape.x * 0.15;
	float dist = length(local);
	vec2 radial = local / max(dist, 0.001);
	float lobes = radial.y * (4.0 * radial.x * radial.x - 1.0);
	float ribs = 2.0 * lobes * radial.x * (4.0 * radial.x * radial.x - 3.0);
	radius *= 1.0 + 0.07 * lobes - 0.043 * abs(ribs);
	float cut = abs(local.y - lobes * 0.013) - local.x * (0.14 + 0.12 * shape.x);
	float disk = 1.0 - smoothstep(radius - aa, radius + aa, dist);
	float pad = disk * smoothstep(-aa, aa, cut);
	float shadow = 1.0 - smoothstep(radius - aa, radius + aa, length(d - vec2(0.062, 0.023)));
	float edge = smoothstep(0.77, 1.0, dist / radius);
	float vein = (1.0 - smoothstep(0.05, 0.34, abs(ribs))) * (1.0 - smoothstep(0.023, 0.084, pixel));
	float sun = dot(d, vec2(-0.84, 0.54)) / radius;
	float tone = 0.10 + seed.y * 0.54 + 0.17 * sun + 0.145 * vein + edge * 0.18;
	vec3 leaf = mix(pad_color, pad_light, clamp(tone, 0.0, 1.0));
	leaf *= 0.73 + 0.27 * smoothstep(0.0, 0.56, dist / radius);
	float flower = step(0.86, shape.x) * (1.0 - smoothstep(0.064 - aa, 0.08 + aa, dist));
	vec3 c = mix(water * (1.0 - shadow * 0.42), leaf, pad);
	return vec4(mix(water, mix(c, flower_color, flower), fade), max(pad, flower) * fade);
}
