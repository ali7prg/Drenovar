shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_default, cull_back, shadows_disabled, fog_disabled;

// One terrain-following shell over unexplored forest, with ground mist just
// outside a built wall. No depth copies, ray marching or per-frame uploads.
// Both renderers sample the same world coordinates and sun direction.
//
// Model.
//  * Coverage (2D, the gameplay edge): cover = 1 − exp(−(x / edge_scale)^1.6),
//    x = edge_out − sdf + wisp·wisp_reach, sdf = signed distance to the explored edge (+ explored; state
//    R/G, reveal blend with a noise delay). Wind varies the density under the unexplored_weight mask.
//    ForestFog.coverage_range mirrors the settled coverage on the CPU.
//  * Deck (geometry): the shell's height above the fog floor grows with the coverage there
//    (ForestFog.deck_height: a 2.2 m layer of mist at the edge → 13.5 m where the cloud is thick), so every
//    tree standing in cloud past ~0.6 coverage is under the deck and veiled by it exactly like the ground.
//    Baked per cell by the CPU (state B/A, ForestFog.fog_tops): capped in front of explored ground and
//    never falling away from the camera faster than the view, so the shell never folds over itself (one
//    fragment per pixel). The receivers (forest_fog_receiver.gdshaderinc) rebuild this very surface (the
//    same 4 m triangles) for their trees.
//  * Alpha: the coverage of the ground point the pixel's view ray lands on (translucent edge, opaque deep
//    fog): coverage follows the server's cells exactly. Anything
//    under the deck on that ray (a tree, a rock) is veiled exactly like the ground around it on screen. No
//    march, so nothing depends on the shell's facets: no seams, no outlines. The landing is a bracketed
//    search (stable on slopes steeper than the view). On a cliff or a gorge wall, and wherever the landing on
//    the ground and on the ground blurred over ~8 m (heightmap B) part, the coverage is the blurred
//    landing's: the bank spills softly over the edge instead of hanging down the wall as a sheet, and does
//    not jump at a silhouette.
//  * Light: the wide rolling layer and a slower, colder undercurrent use
//    distinct advection rates. They meet in small billows along the wind.
//    The sun streams through the western ridge, projected in world space.
//
//  * Cloud shadows: the ground near the edge (under thin fog and beside it) is darkened by the coverage a
//    few metres toward the sun (same wisps, so the shadows drift with the cloud).
//  * Reveal (0.8 s per checkpoint): previous → target signed distance with a per-pixel delay (smooth value noise in full
//    precision: an 8-bit texture's steps showed as a crosshatch in the thin fog); the hole opens from its
//    middle behind a soft front with billowy lobes, the cloud rolls back into a brighter rim, its texture is
//    pushed outward and churns faster (not its wisps: pushed, they stretched into rings). The deck stays up
//    until the cloud has parted (deck_reveal), so a tree fades up with the coverage over it and never stands
//    out of unparted cloud; the coverage never drops below its final value (no mist coming back); no cloud
//    shadow on the opening until the reveal ends (never darker than final).
//  * Known ground remains clear after the party moves on, including at cell corners.
// State texture (70×70, 4 m cells over [-140,140)², atlas ±112 + an outer ring):
//   R/G = target/previous signed distance (0.5 + d/64, + inside explored ground),
//   B/A = target/previous deck limit (/height_range; ForestFog.fog_tops; also read by the CPU tree cull).
// Heightmap (2 m grid over [-140,140]): R fog floor (6 m-neighbourhood max of the ground), G the ground,
// B the ground blurred over ~8 m.
// Shared with forest_fog_receiver.gdshaderinc (fog_*): edge_cover_k, wisp_at, local_reveal, deck_reveal,
// deck_at — keep in step; ForestFog.edge_cover (GDScript) mirrors edge_cover for the CPU (QA, coverage_range).

uniform sampler2D state_tex : filter_linear, repeat_disable;
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 domain = vec4(-140.0, -140.0, 280.0, 280.0);
uniform float height_range = 30.0;
uniform float height_lo = -4.0;
uniform float height_span = 40.0;
uniform float sdf_range = 64.0;
uniform float reveal_t = 1.0;
uniform float reveal_curl = 0.0;
uniform float drift_speed = 0.6;         // m/s of the deck (wind is unit length); 0 = reduced motion
uniform vec2 wind = vec2(0.896, -0.443);   // toward screen-right, a little down (the city camera looks along −X−Z)
uniform float edge_out = 3.0;            // coverage ramp: 0 at sdf ≥ edge_out, then 1 − exp(−(x / edge_scale)^1.6)
uniform float edge_scale = 8.0;          //   with x = metres past edge_out into the fog (0.9 at ~13.5 m)
uniform float wisp_reach = 2.5;          // wind variation in the density profile, before clipping
uniform float valley_half = 0.0;
uniform float town_half = -4.0;          // only enabled for a complete, server-visible settlement
#include "res://src/forest_rescue/world/forest_yard.gdshaderinc"
#include "res://src/forest_rescue/world/forest_fog_light.gdshaderinc"
uniform float dim_strength = 0.0;        // explored but not in current sight
uniform vec4 sights[8];
uniform int sight_count = 0;
uniform vec3 light_dir = vec3(-0.662832, 0.681998, 0.309083);   // toward the sun (ForestWorld: −stage.shadow_direction)
uniform vec3 view_dir = vec3(-0.556871, -0.616271, -0.556871);   // city camera: normalize(-(75, 83, 75))
uniform int debug_view = 0;              // QA: the fog's opacity as blue < 0.1, red < 0.5, yellow < 0.9, green (qa_fog_1035)
// sRGB inputs (see header)
uniform vec3 shadow_color : source_color = vec3(0.070, 0.090, 0.130);
uniform float shadow_strength = 0.24;
uniform vec3 veil_color : source_color = vec3(0.012, 0.016, 0.02);   // explored dim: plain darkening

const float LOBES = 1.0;                 // a reveal's wisp lobes grow by this × reveal_curl
const float FRONT = 0.2;                 // … behind a front sharpened by this × opening
varying vec3 world;

vec2 state_uv(vec2 p) {
	return (p - domain.xy) / domain.zw;
}

vec4 sample_state(vec2 p) {
	return valley_state(texture(state_tex, state_uv(p)), p, valley_half, sdf_range, height_range);
}

// The height grid samples both endpoints, unlike the cell-centred state map.
// Keep its texels centred on the same ground the city and the wall use.
vec2 height_uv(vec2 p) {
	return (state_uv(p) * 140.0 + 0.5) / 141.0;
}

// The ground itself (the floor above is a 6 m-neighbourhood max): where a pixel's view ray lands.
float ground_true(vec2 p) {
	return height_lo + texture(height_tex, height_uv(p)).g * height_span;
}

// The ground blurred over ~8 m: where the ray lands instead on a cliff or a gorge wall.
float ground_blur(vec2 p) {
	return height_lo + texture(height_tex, height_uv(p)).b * height_span;
}

// How much of a cliff or a gorge wall p is (the ground far from its blur), 0..1.
float steep_at(vec2 p) {
	vec2 gb = texture(height_tex, height_uv(p)).gb;
	return smoothstep(1.2, 3.5, abs(gb.x - gb.y) * height_span);
}

// ---- shared fields (forest_fog_receiver.gdshaderinc mirrors these) ---------------------------------------

// Coverage of the edge ramp (0 clear … 1 opaque) for a signed distance and a wisp value in [0, 1].
float edge_cover(float sdf, float wisp) {
	float x = max(edge_out - sdf + wisp * wisp_reach, 0.0) / edge_scale;
	return 1.0 - exp(-pow(x, 1.6));
}

// The same ramp sharpened by `k` < 1 (a reveal's parting front; k = 1 is edge_cover).
float edge_cover_k(float sdf, float wisp, float k) {
	float x = max(edge_out - sdf + wisp * wisp_reach, 0.0) / (edge_scale * k);
	return 1.0 - exp(-pow(x, 1.6));
}

// Wind-blown wisps 0..1: soft streaks along the wind (moving with it) + drifting puffs.
float wisp_at(vec2 p, vec2 drift) {
	vec2 wn = normalize(wind);
	vec2 along = vec2(dot(p - drift * 1.25, wn), dot(p, vec2(-wn.y, wn.x)));
	float streak = texture(noise_tex, vec2(along.x / 31.0, along.y / 14.0) + vec2(0.13, 0.57)).r;
	float puff = texture(noise_tex, (p - drift * 0.9) / 17.0 + vec2(0.61, 0.21)).g;
	return smoothstep(0.30, 0.72, streak * 0.5 + puff * 0.5);
}

// Smooth value noise 0..1 in full float precision (integer hash, quintic fade).
float hash21(vec2 i) {
	uvec2 u = uvec2(ivec2(i) + ivec2(4096));
	uint h = (u.x * 73856093u) ^ (u.y * 19349663u);
	h ^= h >> 13u;
	h *= 1274126177u;
	h ^= h >> 16u;
	return float(h & 65535u) / 65535.0;
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x), mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0)), u.x), u.y);
}

// A reveal's per-point delay 0..1 (~4 m blobs, mostly mid-range: the parting starts over a short span). Computed, not read from the 8-bit noise texture: the delay
// moves the edge by up to the whole sdf range, so the texture's 1/255 steps showed as a fine crosshatch
// (its texel grid) in a reveal's thin fog.
float reveal_delay(vec2 p) {
	vec2 r = vec2(p.x * 0.8 - p.y * 0.6, p.x * 0.6 + p.y * 0.8);
	return value_noise(p / 6.0) * 0.65 + value_noise(r / 2.9 + vec2(17.3, 5.1)) * 0.35;
}

float local_reveal(vec2 p) {
	if (reveal_t >= 1.0) {
		return 1.0;
	}
	float delay = reveal_delay(p);
	return smoothstep(delay * 0.5, delay * 0.5 + 0.5, reveal_t);
}

float sdf_blend(vec4 s, float t) {
	return (mix(s.g, s.r, t) - 0.5) * sdf_range;
}

// The opening of a reveal at a state texel (the target clears faster than the previous state), 0..1.
float opening_of(vec4 s) {
	return clamp((s.r - s.g) * sdf_range / 12.0, 0.0, 1.0) * reveal_curl;
}

// The coverage of the ground at p seen through wisps w (a reveal's lobes and front): never clearer during a
// reveal than it will end (no mist coming back).
float cover_seen(vec4 s, float d, float w) {
	float c = edge_cover_k(d, min(1.0, w * (1.0 + reveal_curl * LOBES)), 1.0 - FRONT * opening_of(s));
	if (s.r > s.g) {
		c = max(c, edge_cover((s.r - 0.5) * sdf_range, w));
	}
	return c;
}

// A reveal keeps the previous (higher) deck until the cloud has parted, then lets it sink in one smooth
// step: one weight for the whole shell (a blend of two fold-free decks stays fold-free), so a tree is
// under the deck — veiled by the coverage itself, which thins with the per-pixel delay — until its cloud
// is gone, never a crown standing out of a cloud that has not parted yet.
float deck_reveal() {
	return smoothstep(0.6, 1.0, reveal_t);
}

// The deck above the fog floor at p (the shell's vertices; the receivers interpolate the same values): the
// CPU's deck limits (ForestFog.fog_tops: ForestFog.deck_height of the coverage, capped in front of explored ground,
// never falling away from the camera faster than the view).
float deck_at(vec2 p) {
	vec4 s = sample_state(p);
	return max(mix(s.a, s.b, deck_reveal()) * height_range, 0.3);
}

// ---------------------------------------------------------------------------------------------------------

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float deck = deck_at(world.xz);
	// The usual 6 m neighbourhood maximum can be several metres above a
	// sloping street. At low wall samples follow the real terrain instead.
	if (town_half > 0.0 && deck < 1.5) {
		float terrain = height_lo + textureLod(height_tex, height_uv(world.xz), 0.0).g * height_span;
		// Underwater samples describe the bed. A low fog triangle
		// must clear the surface as well, or it cuts steps in the river.
		world.y = max(1.3, mix(terrain, world.y, smoothstep(0.3, 1.5, deck)));
	}
	world.y = max(world.y + deck, 1.6);
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
}

void fragment() {
	float time = TIME;
	vec2 drift = wind * time * drift_speed;
	float churn = time * churn_speed;
	vec3 entry = world;
	// When the entire valley is visible the only bank is behind the
	// distant woodland. Skip the ground search over the explored map.
	if (valley_half > 0.0 && reveal_t >= 1.0 && debug_view == 0 && dim_strength <= 0.0 &&
			max(abs(entry.x), abs(entry.z)) < valley_half - 50.0) discard;
	vec4 s_in = sample_state(entry.xz);
	// how far inside explored ground this point is (both the previous and the target state)
	float sdf_lo = (min(s_in.r, s_in.g) - 0.5) * sdf_range;
	float reach = 22.0;            // widest reach of the ground mist
	// Far inside explored ground, unless this pixel's view ray may still land in the fog: from a deck over a
	// cliff's top it can travel tens of metres down into a gorge (cutting the shell there left a saw-tooth
	// edge down the gorge wall). If the ray is under the ground `d` further along, it lands within `d` of
	// here, so its landing is explored at least sdf_lo − d = reach deep (the sdf is a distance).
	// The landing is capped at 60 m along the ray. Farther inside no test is needed.
	float travel = 60.0 * length(view_dir.xz);
	bool far_clear = sdf_lo > reach + travel;
	if (sdf_lo > reach && !far_clear) {
		float d = sdf_lo - reach;
		vec3 ahead = entry + view_dir * (d / length(view_dir.xz));
		far_clear = ahead.y < ground_true(ahead.xz);
	}
	if (far_clear && dim_strength <= 0.0 && debug_view == 0) {
		discard;
	}
	// Where the view ray from the deck top meets the ground: step down by the height above the ground while
	// still above it (monotone), then regula falsi once the ground is bracketed. (The plain fixed-point step
	// overshoots on slopes steeper than the view, ~38°: on a gorge wall it jumped between the cliff's top and
	// foot — streaks down the wall.)
	float vy = -view_dir.y;
	float t_lo = 0.0;
	float h_lo = max(entry.y - ground_true(entry.xz), 0.0);
	float t_hi = -1.0;
	float h_hi = 0.0;
	float t_hit = h_lo / vy;
	for (int k = 0; k < 3; k++) {
		vec3 at = entry + view_dir * t_hit;
		float h = at.y - ground_true(at.xz);
		if (h >= 0.0) {
			t_lo = t_hit;
			h_lo = h;
		} else {
			t_hi = t_hit;
			h_hi = h;
		}
		t_hit = t_hi < 0.0 ? t_lo + h_lo / vy : t_lo + (t_hi - t_lo) * h_lo / max(h_lo - h_hi, 1e-4);
	}
	t_hit = min(t_hit, 60.0);
	vec3 surface = entry + view_dir * t_hit;
	// Clamp on the actual ground seen by the camera, never the raised deck or
	// the cliff blur. By the first outside cell centre the full ramp is restored.
	float town_edge = max(abs(surface.x), abs(surface.z));
	float outside_town = yard_outside(surface.xz, town_half);
	vec2 landing_uv = state_uv(surface.xz);
	vec4 s_l = sample_state(surface.xz);
	float local_t = local_reveal(surface.xz);
	float d_l = sdf_blend(s_l, local_t);
	// Apply to the final opacity AND shadow, after the cliff blend and wind.
	outside_town *= valley_half > 0.0 && town_edge > 140.0 ? smoothstep(0.0, 1.75, -d_l) :
		unexplored_weight(state_tex, landing_uv, d_l, local_t, sdf_range);
	float mist = bank_mist(surface.xz, town_half, d_l);
	if (outside_town <= 0.0 && mist <= 0.0 && debug_view == 0) {
		discard;
	}
	// where this pixel's view ray crosses y = 0: the same point for everything on the ray (see header)
	vec2 q_ray = entry.xz + view_dir.xz * (entry.y / vy);

	vec3 color = vec3(0.0);
	float alpha = 0.0;
	float cover_alpha = 0.0;
	if (!far_clear) {
		// reveal: where the target clears faster than the previous state the cloud texture is pushed away
		// from the opening (clouds rolling back) and churns faster
		float opening = opening_of(s_in);
		vec2 push = vec2(0.0);
		if (opening > 0.001) {
			vec2 e = vec2(2.0, 0.0);
			float gx = texture(state_tex, state_uv(entry.xz + e.xy)).r - texture(state_tex, state_uv(entry.xz - e.xy)).r;
			float gz = texture(state_tex, state_uv(entry.xz + e.yx)).r - texture(state_tex, state_uv(entry.xz - e.yx)).r;
			vec2 g = vec2(gx, gz);
			push = -g / max(length(g), 1e-4) * opening * 6.0;
		}
		float churn_p = churn + opening * 0.06;

		// ---- opacity: the coverage of the ground point this pixel looks at (the ray's landing). The fog lies
		// over the ground the camera sees, so the edge
		// follows the server's cells exactly, and anything under the deck on that ray (a tree, a rock) is
		// veiled exactly like the ground around it on screen. No march: nothing depends on the shell's
		// facets, there are no seams or outlines. ---------------------------------------------------------
		// the wisps are mapped on the ray's q too: never stretched down a steep slope, and the same for a tree
		// as for the ground behind it (forest_fog_receiver.gdshaderinc). Not pushed by a reveal: the push
		// fades out across the opening's rim, and a pushed wisp pattern stretched into rings there.
		float w_l = wisp_at(q_ray, drift);
		float c_l = cover_seen(s_l, d_l, w_l);
		// The same ray on the blurred ground (the bracketed search again, two steps: a blurred gorge wall is
		// still steeper than the view, but smooth).
		float b_lo = 0.0;
		float hb_lo = max(entry.y - ground_blur(entry.xz), 0.0);
		float b_hi = -1.0;
		float hb_hi = 0.0;
		float t_blur = hb_lo / vy;
		for (int k = 0; k < 2; k++) {
			vec3 at = entry + view_dir * t_blur;
			float h = at.y - ground_blur(at.xz);
			if (h >= 0.0) {
				b_lo = t_blur;
				hb_lo = h;
			} else {
				b_hi = t_blur;
				hb_hi = h;
			}
			t_blur = b_hi < 0.0 ? b_lo + hb_lo / vy : b_lo + (b_hi - b_lo) * hb_lo / max(hb_lo - hb_hi, 1e-4);
		}
		vec2 land_blur = (entry + view_dir * min(t_blur, 60.0)).xz;
		// On a cliff or a gorge wall the coverage is the one where the ray lands on the blurred ground: the
		// cloud bank spills softly over the edge (the true landing jumps from the cliff's top to its foot along
		// the cliff's silhouette, and stays on one cell all the way down a wall: a vertical sheet). Weighted
		// at both landings, and wherever the two landings part (any silhouette, a small ridge's too: on its
		// near side they agree), so the coverage does not jump at a silhouette either.
		float steep = max(max(steep_at(surface.xz), steep_at(land_blur)), smoothstep(1.5, 5.0, abs(t_hit - t_blur)));
		if (steep > 0.0) {
			vec4 s_blur = sample_state(land_blur);
			// A submerged river bed can land several metres beyond the
			// smoothed bank. Deep in unknown land retain the full cover.
			float edge_mix = steep * (1.0 - smoothstep(6.0, 11.0, -d_l));
			c_l = mix(c_l, cover_seen(s_blur, sdf_blend(s_blur, local_reveal(land_blur)), w_l), edge_mix);
		}
		c_l *= outside_town;
		// the cloud rolls back into a brighter rim ahead of the parting front
		float rim = opening * 4.0 * c_l * (1.0 - c_l);
		// thin parts break into wisps (full density once the cloud is thick)
		float tau = -log(1.0 - min(c_l, 0.9995)) * mix(0.6 + 0.8 * w_l, 1.0, c_l * c_l);
		alpha = 1.0 - exp(-tau);

		// The first layer is the exploration mask. The low silver mist
		// beyond a physical fence fades naturally on approach.
		cover_alpha = alpha;
		float close = fog_close(PROJECTION_MATRIX);
		alpha = mist_coverage(alpha, mist, w_l, surface.y, close);
		vec3 l = normalize(light_dir);
		vec2 lxz = normalize(l.xz);
		vec3 col = cloud_light(noise_tex, q_ray - push, wind, drift, churn_p, alpha, close, l, view_dir);
		color = cloud_fringe(col, alpha, w_l, rim);

		// ---- cloud shadows on the ground under thin fog / beside it; none on a reveal's opening until the
		// reveal ends (the opened ground never shows darker than its final state) -------------------------
		vec2 sp = surface.xz + lxz * 6.5;
		vec4 ss = sample_state(sp);
		float sh = edge_cover(sdf_blend(ss, local_reveal(sp)), w_l);
		float opened = clamp((s_l.r - s_l.g) * sdf_range / 6.0, 0.0, 1.0) * (1.0 - reveal_t);
		sh *= outside_town * shadow_strength * (1.0 - alpha) * (1.0 - opened);
		float total = 1.0 - (1.0 - alpha) * (1.0 - sh);
		color = (color * alpha + shadow_color * (1.0 - alpha) * sh) / max(total, 1e-4);
		alpha = total;
	}

	// ---- explored but not currently watched: ground-level dim (unchanged) --------------------------------
	if (dim_strength > 0.0) {
		vec4 s = s_l;
		float sight = 0.0;
		for (int i = 0; i < 8; i++) {
			if (i >= sight_count) break;
			vec4 c = sights[i];
			sight = max(sight, (1.0 - smoothstep(c.z, c.z * 1.4, distance(c.xy, surface.xz))) * c.w);
		}
		float outside = smoothstep(56.0, 66.0, town_edge);
		float explored = smoothstep(0.0, 3.0, sdf_blend(s, reveal_t));
		float veil = dim_strength * explored * outside * outside_town * (1.0 - sight);
		float total = 1.0 - (1.0 - alpha) * (1.0 - veil);
		color = (color * alpha + (1.0 - alpha) * veil * veil_color) / max(total, 1e-4);
		alpha = total;
	}
	if (debug_view != 0) {
		// QA: the fog's own opacity (no cloud shadow, no dim) in four saturated classes the tonemap cannot blur
		color = cover_alpha < 0.1 ? vec3(0.0, 0.0, 1.0) : (cover_alpha < 0.5 ? vec3(1.0, 0.0, 0.0)
			: (cover_alpha < 0.9 ? vec3(1.0, 1.0, 0.0) : vec3(0.0, 1.0, 0.0)));
		alpha = 1.0;
	}
	if (alpha < 0.003) {
		discard;
	}
	ALBEDO = color;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
