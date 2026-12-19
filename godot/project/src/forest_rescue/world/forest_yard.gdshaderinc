// The square is permanently visible. Outlying parts of the physical settlement
// use the same cyclic polar interpolation as CityWalls.radius_at. The last texel
// repeats the first. RG holds metres and fractional metres, without sRGB conversion.
uniform sampler2D fog_yard_tex : filter_linear, repeat_disable;
uniform vec4 fog_yard_info = vec4(0.0); // centre, outer bound, sample count
uniform vec2 fog_gate_dirs[4]; // outward normals from the wall plan, unused slots are zero

// Orthographic span is identical for the shell and the tree materials.
// Vulkan can reverse the sign of the vertical projection scale.
float fog_close(mat4 projection) {
	float zoom_m = projection[3][3] > 0.5 ? 2.0 / abs(projection[1][1]) : 60.0;
	return 1.0 - smoothstep(32.0, 103.0, zoom_m);
}

float wall_distance(vec2 d) {
	float f = fract(atan(d.y, d.x) / 6.28318530718) * fog_yard_info.w;
	vec2 uv = vec2((f + 0.5) / (fog_yard_info.w + 1.0), 0.5);
	float radius = dot(textureLod(fog_yard_tex, uv, 0.0).rg, vec2(255.0, 1.0));
	return length(d) - radius;
}

float yard_outside(vec2 p, float half_extent) {
	float outside = smoothstep(half_extent, half_extent + 2.0, max(abs(p.x), abs(p.y)));
	vec2 d = p - fog_yard_info.xy;
	if (half_extent > 0.0 && outside > 0.0 && fog_yard_info.w > 0.0 &&
			dot(d, d) < fog_yard_info.z * fog_yard_info.z) {
		// Leave room for a coarse pixel spanning the line of the parapet.
		outside *= smoothstep(0.60, 1.75, wall_distance(d));
	}
	return outside;
}

// Decorative ground mist in the land between the settlement and the
// exploration boundary. It carries no information about objectives.
// A discovered route moves the bank away and clears the air in that sector.
float bank_mist(vec2 p, float half_extent, float sdf) {
	if (half_extent <= 0.0 || sdf <= -22.0 || sdf >= 22.0) {
		return 0.0;
	}
	// The low layer overlaps the exploration front all the way to full
	// opacity. A newly charted path pushes the bank out along its length.
	float rim = half_extent - max(abs(p.x), abs(p.y));
	float surveyed = smoothstep(2.0, 10.0, sdf - rim);
	float bank = smoothstep(-22.0, -15.0, sdf) * (1.0 - smoothstep(12.0, 22.0, sdf)) * (1.0 - surveyed);
	if (bank <= 0.0) return 0.0;
	if (fog_yard_info.w <= 0.0) {
		// With no palisade, let a low, rounded fringe soften the four
		// corners of the starting square. The central clearing stays dry.
		float radius = mix(length(p), half_extent - rim, 0.15);
		return 0.84 * bank * smoothstep(47.0, 66.0, radius);
	}
	vec2 d = p - fog_yard_info.xy;
	if (dot(d, d) < 16.0) return 0.0;
	float gap = wall_distance(d);
	// The short, dry approach outside each real gate stays visible through
	// the thin layer. The exploration mask is unaffected by this opening.
	vec2 dir = normalize(d);
	float toward_gate = max(max(dot(dir, fog_gate_dirs[0]), dot(dir, fog_gate_dirs[1])),
		max(dot(dir, fog_gate_dirs[2]), dot(dir, fog_gate_dirs[3])));
	float lane = smoothstep(0.985, 0.999, toward_gate);
	float outside = smoothstep(0.75 + 1.8 * lane, 13.7 + 5.5 * lane, gap);
	return outside * bank;
}

// Both the shell and a crown leaving it must see the same transmission
// on a given ray. In particular the decorative bank spans the boundary
// between already charted ground and the first hidden cell.
float mist_coverage(float cover, float bank, float wisp, float floor_y, float close) {
	float near_water = 1.0 - smoothstep(-1.5, 0.8, floor_y);
	float ground_mist = bank * mix(0.997, 0.46, close);
	ground_mist *= 1.0 - (1.0 - wisp) * (1.0 - bank) * 0.48;
	ground_mist *= 1.0 - 0.39 * near_water * (1.0 - bank);
	return 1.0 - (1.0 - cover) * (1.0 - ground_mist);
}

// The extra forest is scenery, outside the 56×56 server map. With every
// cell explored the last row of the texture extends clear to this new rim.
// The previous reveal channels still describe the bank where it was.
vec4 valley_state(vec4 raw, vec2 p, float half_extent, float sdf_span, float cap_span) {
	if (half_extent > 0.0) {
		float edge = max(abs(p.x), abs(p.y)) - half_extent;
		float amount = max(0.5 - edge / sdf_span, 0.0);
		float cap = mix(0.3, 13.5, smoothstep(-8.0, 16.0, edge)) / cap_span;
		raw.rg = min(raw.rg, vec2(amount));
		raw.ba = max(raw.ba, vec2(cap));
	}
	return raw;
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
