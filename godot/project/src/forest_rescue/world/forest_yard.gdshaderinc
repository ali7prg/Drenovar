// The square is permanently visible. Outlying parts of the physical settlement
// use the same cyclic polar interpolation as CityWalls.radius_at. The last texel
// repeats the first. RG holds metres and fractional metres, without sRGB conversion.
uniform sampler2D fog_yard_tex : filter_linear, repeat_disable;
uniform vec4 fog_yard_info = vec4(0.0); // centre, outer bound, sample count
float yard_outside(vec2 p, float half_extent) {
	float outside = smoothstep(half_extent, half_extent + 2.0, max(abs(p.x), abs(p.y)));
	vec2 d = p - fog_yard_info.xy;
	if (half_extent > 0.0 && outside > 0.0 && fog_yard_info.w > 0.0 &&
			dot(d, d) < fog_yard_info.z * fog_yard_info.z) {
		float f = fract(atan(d.y, d.x) / 6.28318530718) * fog_yard_info.w;
		vec2 uv = vec2((f + 0.5) / (fog_yard_info.w + 1.0), 0.5);
		float radius = dot(textureLod(fog_yard_tex, uv, 0.0).rg, vec2(255.0, 1.0));
		outside *= smoothstep(0.35, 1.75, length(d) - radius);
	}
	return outside;
}

// The filtered distance can be negative inside the corner of an open cell.
// Within one cell of the frontier, measure the distance to the four nearest
// squares as well. A clear square contributes zero throughout its footprint.
// Wind and cliff blur can then feather only *outside* that footprint.
float cloud_depth(sampler2D field, ivec2 cell, float phase, float span) {
	vec2 pair = texelFetch(field, cell, 0).rg;
	return max(0.0, (0.5 - mix(pair.g, pair.r, phase)) * span);
}

float unexplored_weight(sampler2D field, vec2 uv, float d, float phase, float span) {
	if (d >= 0.0) return 0.0;
	const float cell_m = 4.0;
	if (d <= -cell_m && phase >= 1.0) return 1.0;
	ivec2 last = textureSize(field, 0) - ivec2(1);
	vec2 at = uv * vec2(last + ivec2(1));
	ivec2 cell = clamp(ivec2(floor(at)), ivec2(0), last);
	vec2 offset = fract(at) - 0.5;
	ivec2 near_cell = clamp(cell + ivec2(sign(offset)), ivec2(0), last);
	vec2 edge = (0.5 - abs(offset)) * cell_m;
	float depth = min(-d, cloud_depth(field, cell, phase, span));
	depth = min(depth, edge.x + cloud_depth(field, ivec2(near_cell.x, cell.y), phase, span));
	depth = min(depth, edge.y + cloud_depth(field, ivec2(cell.x, near_cell.y), phase, span));
	depth = min(depth, length(edge) + cloud_depth(field, near_cell, phase, span));
	return smoothstep(0.0, 1.75, depth);
}
