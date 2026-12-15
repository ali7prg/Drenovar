shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, depth_test_default, cull_back, shadows_disabled, fog_disabled;

// «Лес потерянных» exploration fog, v6 "Viking Rise cloud deck" (build 1035): ONE terrain-following shell,
// no depth reads (the Mobile renderer gives transparent passes no depth texture), overdraw 1, no particles,
// all animation from uniforms (TIME × drift / churn speeds; reveal progress).
//
// Look (the owner's Viking Rise reference): a deck of a few big soft cloud masses (~30–80 m) lying over the
// unexplored forest — gradual sunlit cream-white and shaded blue-grey sides, broad soft troughs between them,
// puffs on their sunlit tops, faint detail only close up, no outline; at the explored edge it thins into
// translucent wisps on the unexplored side. Ground and trees share a final mask for both wisps and
// shadows, including on steep terrain. Deep inside the unknown forest the bank
// is opaque; the deck drifts slowly, the puffs breathe.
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
//    fog): the fog lies over the land like Viking Rise's and follows the server's cells exactly; anything
//    under the deck on that ray (a tree, a rock) is veiled exactly like the ground around it on screen. No
//    march, so nothing depends on the shell's facets: no seams, no outlines. The landing is a bracketed
//    search (stable on slopes steeper than the view). On a cliff or a gorge wall, and wherever the landing on
//    the ground and on the ground blurred over ~8 m (heightmap B) part, the coverage is the blurred
//    landing's: the bank spills softly over the edge instead of hanging down the wall as a sheet, and does
//    not jump at a silhouette.
//  * Light, one scale hierarchy (Viking Rise's): a height field of cloud masses (noise R+G, ~30–80 m, mip
//    2.5) carrying most of the light and shade, ~16 m Worley puffs clumped on the masses' tops (soft on their
//    shaded side, breathing with a slow 3D noise) and ~8 m detail that fades out as the camera zooms out
//    (from the ortho size: z ≤ ~40 m textured, z ≥ ~88 m the masses alone). Its normal lights sun-facing
//    sides warm-white and far sides cool; broad soft blue-grey troughs between the masses, a soft shadow
//    beyond a mass toward the sun's far side, sunlit puff crowns. Mapped on q, where the pixel's view ray
//    crosses y = 0 (the wisps too): world-fixed for the fixed camera, the same for every point of one ray
//    (continuous across silhouettes, the same for a tree as for the ground behind it), never smeared on
//    steep faces. Thin parts glow silver.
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
// Colours are sRGB inputs chosen through the inverse of the city FILMIC tonemap (+ contrast 1.1, saturation
// 0.9) so that on screen: lit puff tops ≈ #f0ece0, body ≈ #ced0d4, shaded flanks ≈ #a2aaba, hollows ≈ #7c879e,
// thin silver ≈ #eeebe4 (warm white with cool shadows: the reference's palette moved to summer).
//
// State texture (70×70, 4 m cells over [-140,140)², atlas ±112 + an always-fogged ring):
//   R/G = target/previous signed distance (0.5 + d/64, + inside explored ground),
//   B/A = target/previous deck limit (/height_range; ForestFog.fog_tops; also read by the CPU tree cull).
// Heightmap (2 m grid over [-140,140]): R fog floor (6 m-neighbourhood max of the ground), G the ground,
// B the ground blurred over ~8 m.
// Shared with forest_fog_receiver.gdshaderinc (fog_*): edge_cover_k, wisp_at, local_reveal, deck_reveal,
// deck_at — keep in step; ForestFog.edge_cover (GDScript) mirrors edge_cover for the CPU (QA, coverage_range).

uniform sampler2D state_tex : filter_linear, repeat_disable;
uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler3D noise3d : filter_linear, repeat_enable;
uniform sampler2D dome_tex : filter_linear_mipmap, repeat_enable;
uniform float puff_tile = 96.0;          // m per Worley tile of the mid puffs (~16 m); fine detail at /2.1 (~8 m)
uniform float mass_tile = 420.0;         // m per noise tile of the cloud masses (~30–80 m)
uniform vec4 domain = vec4(-140.0, -140.0, 280.0, 280.0);
uniform float height_range = 30.0;
uniform float height_lo = -4.0;
uniform float height_span = 40.0;
uniform float sdf_range = 64.0;
uniform float reveal_t = 1.0;
uniform float reveal_curl = 0.0;
uniform float drift_speed = 0.6;         // m/s of the deck (wind is unit length); 0 = reduced motion
uniform float churn_speed = 0.02;        // puff breathing (3D-noise depths / s); 0 = reduced motion
uniform vec2 wind = vec2(0.896, -0.443);   // toward screen-right, a little down (the city camera looks along −X−Z)
uniform float edge_out = 3.0;            // coverage ramp: 0 at sdf ≥ edge_out, then 1 − exp(−(x / edge_scale)^1.6)
uniform float edge_scale = 8.0;          //   with x = metres past edge_out into the fog (0.9 at ~13.5 m)
uniform float wisp_reach = 2.5;          // wind variation in the density profile, before clipping
uniform float town_half = -4.0;          // only enabled for a complete, server-visible settlement
#include "res://src/forest_rescue/world/forest_yard.gdshaderinc"
uniform float dim_strength = 0.0;        // explored but not in current sight
uniform vec4 sights[8];
uniform int sight_count = 0;
uniform vec3 light_dir = vec3(-0.355, 0.743, 0.567);   // toward the sun (ForestWorld: −stage.shadow_direction)
uniform vec3 view_dir = vec3(-0.5414, -0.5991, -0.5414);   // city camera: normalize(-(75, 83, 75))
uniform int quality = 1;                 // 1 full, 0 light (a PC on «light»): no breathing tap, one puff scale
uniform int debug_view = 0;              // QA: the fog's opacity as blue < 0.1, red < 0.5, yellow < 0.9, green (qa_fog_1035)
// sRGB inputs (see header)
uniform vec3 lit_color : source_color = vec3(0.814, 0.789, 0.721);
uniform vec3 body_color : source_color = vec3(0.645, 0.655, 0.673);
uniform vec3 shade_color : source_color = vec3(0.487, 0.515, 0.576);
uniform vec3 hollow_color : source_color = vec3(0.376, 0.409, 0.485);
uniform vec3 silver_color : source_color = vec3(0.801, 0.783, 0.743);
uniform vec3 shadow_color : source_color = vec3(0.070, 0.090, 0.130);
uniform float shadow_strength = 0.24;
uniform vec3 veil_color : source_color = vec3(0.012, 0.016, 0.02);   // explored dim: plain darkening

const float LOBES = 1.0;                 // a reveal's wisp lobes grow by this × reveal_curl
const float FRONT = 0.2;                 // … behind a front sharpened by this × opening
// Relief of the deck's top (metres; only its slopes are lit): one scale hierarchy, Viking Rise's — the
// masses carry most of the light and shade, the puffs sit clumped on their tops, the fine detail is faint
// and fades out as the camera zooms out.
const float MASS_H = 9.0;                // ~30–80 m cloud masses, broad soft troughs between them
const float PUFF_H = 2.4;                // ~16 m puffs (on a mass's top; ×0.12 in a trough, ×0.5 close up)
const float FINE_H = 1.2;                // ~8 m detail (zoom ≤ ~40 m; gone past ~88 m)

varying vec3 world;

vec2 state_uv(vec2 p) {
	return (p - domain.xy) / domain.zw;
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

// Coverage at p with the reveal's lobes and front (s = the state there, lt = its local reveal progress).
float cover_at(vec2 p, vec4 s, float lt, vec2 drift, vec2 push) {
	float opening = opening_of(s);
	float w = wisp_at(p - push, drift);
	return edge_cover_k(sdf_blend(s, lt), min(1.0, w * (1.0 + reveal_curl * LOBES)), 1.0 - FRONT * opening);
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
	vec4 s = texture(state_tex, state_uv(p));
	return max(mix(s.a, s.b, deck_reveal()) * height_range, 0.3);
}

// ---------------------------------------------------------------------------------------------------------

// The deck's relief at a view-projected point (see header): the cloud masses 0..1 (noise R+G, drifting
// slowest), the ~16 m puffs and the ~8 m detail (Worley caps, dome_tex R / G).
float mass_at(vec2 q, vec2 drift) {
	// mip 2.5 (~9 m texels): only the noise's large octaves, no small specks in the masses' light and shade
	vec4 m = textureLod(noise_tex, (q - drift * 0.55) / mass_tile + vec2(0.37, 0.11), 2.5);
	return smoothstep(0.26, 0.74, m.r * 0.6 + m.g * 0.4);
}

float puff_at(vec2 q, vec2 drift) {
	return textureLod(dome_tex, (q - drift * 0.85) / puff_tile, 1.8).r;
}

float fine_at(vec2 q, vec2 drift) {
	return textureLod(dome_tex, (q - drift * 1.05) / (puff_tile / 2.1) + vec2(0.31, 0.67), 1.3).g;
}

// The puffs' height over a point: clumped on the masses' tops, few in the troughs (more close up: `close`);
// `breath` (slow 3D noise) swells and shrinks them.
float puff_amp(float mass, float breath, float close) {
	return PUFF_H * mix(mix(0.12, 0.5, close), 1.0, smoothstep(0.3, 0.85, mass)) * (0.75 + 0.5 * breath);
}

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float deck = deck_at(world.xz);
	// The usual 6 m neighbourhood maximum can be several metres above a
	// sloping street. At low wall samples follow the real terrain instead.
	if (town_half > 0.0 && deck < 1.5) {
		float terrain = height_lo + textureLod(height_tex, height_uv(world.xz), 0.0).g * height_span;
		world.y = mix(terrain, world.y, smoothstep(0.3, 1.5, deck));
	}
	world.y += deck;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world, 1.0)).xyz;
}

void fragment() {
	float time = TIME;
	vec2 drift = wind * time * drift_speed;
	float churn = time * churn_speed;
	vec3 entry = world;
	vec4 s_in = texture(state_tex, state_uv(entry.xz));
	// how far inside explored ground this point is (both the previous and the target state)
	float sdf_lo = (min(s_in.r, s_in.g) - 0.5) * sdf_range;
	float reach = wisp_reach + edge_out + 8.0;            // wisps + cloud shadows reach this far over explored ground
	// Far inside explored ground, unless this pixel's view ray may still land in the fog: from a deck over a
	// cliff's top it can travel tens of metres down into a gorge (cutting the shell there left a saw-tooth
	// edge down the gorge wall). If the ray is under the ground `d` further along, it lands within `d` of
	// here, so its landing is explored at least sdf_lo − d = reach deep (the sdf is a distance).
	// (The landing is capped at 60 m along the ray, so past reach + 60·|view_dir.xz| no test is needed.)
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
	vec4 s_l = texture(state_tex, landing_uv);
	float local_t = local_reveal(surface.xz);
	float d_l = sdf_blend(s_l, local_t);
	// Apply to the final opacity AND shadow, after the cliff blend and wind.
	outside_town *= unexplored_weight(state_tex, landing_uv, d_l, local_t, sdf_range);
	if (outside_town <= 0.0 && debug_view == 0) {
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
		// over the land like Viking Rise's: a pixel shows the cloud over the ground it sees, so the edge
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
			vec4 s_blur = texture(state_tex, state_uv(land_blur));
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

		// ---- the deck's relief, mapped on q (see header): masses → puffs → detail --------------------------
		vec2 q = q_ray - push;
		float breath = 0.5;
		if (quality > 0) {
			breath = smoothstep(0.3, 0.7, texture(noise3d, vec3((q - drift * 0.5) / 64.0, churn_p)).r);
		}
		// the camera's zoom (ortho size, m): fine detail close up only, a far view is the masses alone
		float zoom_m = PROJECTION_MATRIX[3][3] > 0.5 ? 2.0 / PROJECTION_MATRIX[1][1] : 60.0;
		float fine_k = quality > 0 ? 1.0 - smoothstep(36.0, 88.0, zoom_m) : 0.0;
		float mid_k = 1.0 - 0.4 * smoothstep(60.0, 115.0, zoom_m);
		float close = 1.0 - smoothstep(30.0, 70.0, zoom_m);
		vec3 l = normalize(light_dir);
		vec2 lxz = normalize(l.xz);
		float m0 = mass_at(q, drift);
		float mx = mass_at(q + vec2(5.0, 0.0), drift);
		float mz = mass_at(q + vec2(0.0, 5.0), drift);
		float a0 = puff_at(q, drift);
		float ax = puff_at(q + vec2(2.0, 0.0), drift);
		float az = puff_at(q + vec2(0.0, 2.0), drift);
		vec2 grad = vec2(mx - m0, mz - m0) / 5.0 * MASS_H;
		// the puffs show on the masses' sunlit tops and flanks; on the shaded side they are soft
		float mass_lit = smoothstep(0.6, 0.85, dot(normalize(vec3(-grad.x, 1.0, -grad.y)), l));
		float amp = puff_amp(m0, breath, close) * mid_k * mix(0.45, 1.0, mass_lit);
		float on_top = smoothstep(0.35, 0.85, m0);
		grad += vec2(ax - a0, az - a0) / 2.0 * amp;
		if (fine_k > 0.0) {
			float f0 = fine_at(q, drift);
			float fx = fine_at(q + vec2(1.5, 0.0), drift);
			float fz = fine_at(q + vec2(0.0, 1.5), drift);
			grad += vec2(fx - f0, fz - f0) / 1.5 * FINE_H * fine_k * mix(0.6, 1.0, on_top);
		}
		// relief only where the cloud is thick enough to billow; the thin edge is a flat veil
		vec2 slope = -grad * smoothstep(0.25, 0.85, c_l);
		slope *= min(1.0, 1.1 / max(length(slope), 1e-4));
		vec3 n = normalize(vec3(slope.x, 1.0, slope.y));
		float ndl = dot(n, l);
		float lit = smoothstep(0.62, 0.97, ndl);
		float shaded = 1.0 - smoothstep(0.30, 0.74, ndl);
		vec3 col = mix(body_color, lit_color, lit);
		col = mix(col, shade_color, shaded * 0.75);
		float thick = smoothstep(0.3, 0.85, c_l);
		// broad soft troughs between the masses: cool blue-grey (wide, never specks)
		float trough = 1.0 - smoothstep(0.08, 0.55, m0);
		col = mix(col, hollow_color, trough * 0.36 * thick);
		// shallow dips between the puffs on a mass
		col = mix(col, shade_color, (1.0 - smoothstep(0.08, 0.5, a0)) * on_top * 0.12 * thick);
		// the soft shadow beyond a mass or puff (its neighbour toward the sun stands higher)
		vec2 qs = q + lxz * 7.0;
		float ms = mass_at(qs, drift);
		float rise = ms * MASS_H + puff_at(qs, drift) * puff_amp(ms, breath, close) * mid_k * mix(0.45, 1.0, mass_lit) - (m0 * MASS_H + a0 * amp);
		col = mix(col, shade_color * 0.96, smoothstep(0.4, 3.0, rise) * thick * 0.3);
		// sunlit puff crowns on the masses' tops
		col = mix(col, lit_color, smoothstep(0.5, 0.85, a0) * on_top * smoothstep(0.66, 0.95, ndl) * 0.5);
		cover_alpha = alpha;
		// silver lining: where the cloud thins it glows warm-white (light through thin vapour); the parting
		// edge of a reveal glows too
		float thin = 1.0 - smoothstep(0.2, 0.95, alpha);
		col = mix(col, silver_color, clamp(thin * (0.55 + 0.25 * w_l) + rim * 0.3, 0.0, 1.0));
		color = col;

		// ---- cloud shadows on the ground under thin fog / beside it; none on a reveal's opening until the
		// reveal ends (the opened ground never shows darker than its final state) -------------------------
		vec2 sp = surface.xz + lxz * 6.5;
		vec4 ss = texture(state_tex, state_uv(sp));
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
