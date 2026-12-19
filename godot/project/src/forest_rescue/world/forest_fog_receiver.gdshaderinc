// Fog awareness for everything standing in the forest (painted kit trees, landmarks, impostors).
// Mirrors forest_fog.gdshader's cloud deck (same state/heightmap/noise textures, coverage ramp, wisps mapped
// on the view ray's q, reveal delay and deck; build 1035 «туман как в Viking Rise»):
// fog_receive(world) = vec3(fade into the cloud colour, unused, darkening (explored dim + cloud shadow)).
// The deck rises with the coverage (ForestFog.deck_height), so a tree standing in thick cloud is under it:
// the alpha-blended shell drawn over it veils it exactly like the ground around it on screen, and nothing
// here fades it (no flat card on the cloud). Only what stands out above the deck takes a veil here: at the
// deck's own surface it is the shell's alpha on the same view ray (no seam where a crown leaves the cloud),
// thinning over 5.5 m to a light haze of the cloud around. This file rebuilds the shell's surface exactly
// (its 4 m triangles: deck at the three corners, interpolated as the GPU does). Trees on or near explored
// ground take the same cloud shadows as the ground. Instances deeper in fog than ForestWorld.FOG_BAND, and
// those in dense cloud just in front of explored ground (their crowns would be veiled like that ground),
// are culled on the CPU (ForestFog.tree_kept). Revealed cells far from any fog receive nothing.
// Not part of the impostor bake signature (that hashes forest_painted.gdshaderinc's own text, which only
// #includes this file). ForestFog pushes these uniforms (fog_enabled false = no fog, e.g. legacy/tests).

uniform bool fog_enabled = false;
uniform sampler2D fog_state_tex : filter_linear, repeat_disable;
uniform sampler2D fog_height_tex : filter_linear, repeat_disable;
uniform sampler2D fog_noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec4 fog_domain = vec4(-140.0, -140.0, 280.0, 280.0);
uniform float fog_height_range = 30.0;
uniform float fog_height_lo = -4.0;
uniform float fog_height_span = 40.0;
uniform float fog_sdf_range = 64.0;
// iPhone hot path: the reveal / dim / sight values are project-wide global uniforms (project.godot
// [shader_globals]) set once per change by ForestFog, not on every receiver material each frame
global uniform float fog_reveal_t;
uniform float fog_drift_speed = 0.6;
uniform vec2 fog_wind = vec2(0.896, -0.443);
uniform float fog_edge_out = 3.0;
uniform float fog_edge_scale = 8.0;
uniform float fog_wisp_reach = 2.5;
uniform float fog_valley_half = 0.0;
uniform float fog_town_half = -4.0;
#include "res://src/forest_rescue/world/forest_yard.gdshaderinc"
#include "res://src/forest_rescue/world/forest_fog_light.gdshaderinc"
uniform vec3 fog_light_dir = vec3(-0.662832, 0.681998, 0.309083);
uniform vec3 fog_view_dir = vec3(-0.556871, -0.616271, -0.556871);   // the city camera (fixed)
uniform float fog_shadow_strength = 0.24;
uniform vec3 fog_silhouette : source_color = vec3(0.441, 0.487, 0.525);   // the cloud a crown is veiled toward

const float FOG_LOBES = 1.0;             // forest_fog.gdshader LOBES / FRONT
const float FOG_FRONT = 0.2;
const float FOG_SHELL_CELL = 4.0;        // ForestFog.make_shell_arrays: 4 m quads inside ±144 m

global uniform float fog_reveal_curl;
global uniform float fog_dim_strength;
global uniform vec4 fog_sight_0;
global uniform vec4 fog_sight_1;
global uniform vec4 fog_sight_2;
global uniform vec4 fog_sight_3;
global uniform vec4 fog_sight_4;
global uniform vec4 fog_sight_5;
global uniform vec4 fog_sight_6;
global uniform vec4 fog_sight_7;
global uniform int fog_sight_count;

vec2 fog_uv(vec2 p) {
	return (p - fog_domain.xy) / fog_domain.zw;
}

vec4 fog_state(vec2 p) {
	return valley_state(texture(fog_state_tex, fog_uv(p)), p, fog_valley_half, fog_sdf_range, fog_height_range);
}

vec2 fog_height_uv(vec2 p) {
	return (fog_uv(p) * 140.0 + 0.5) / 141.0;
}

// Same as forest_fog.gdshader edge_cover / edge_cover_k / wisp_at / local_reveal / deck_at.
float fog_edge_cover(float sdf, float wisp) {
	float x = max(fog_edge_out - sdf + wisp * fog_wisp_reach, 0.0) / fog_edge_scale;
	return 1.0 - exp(-pow(x, 1.6));
}

float fog_edge_cover_k(float sdf, float wisp, float k) {
	float x = max(fog_edge_out - sdf + wisp * fog_wisp_reach, 0.0) / (fog_edge_scale * k);
	return 1.0 - exp(-pow(x, 1.6));
}

float fog_wisp_at(vec2 p, vec2 drift) {
	vec2 wn = normalize(fog_wind);
	vec2 along = vec2(dot(p - drift * 1.25, wn), dot(p, vec2(-wn.y, wn.x)));
	float streak = texture(fog_noise_tex, vec2(along.x / 31.0, along.y / 14.0) + vec2(0.13, 0.57)).r;
	float puff = texture(fog_noise_tex, (p - drift * 0.9) / 17.0 + vec2(0.61, 0.21)).g;
	return smoothstep(0.30, 0.72, streak * 0.5 + puff * 0.5);
}

float fog_hash21(vec2 i) {
	uvec2 u = uvec2(ivec2(i) + ivec2(4096));
	uint h = (u.x * 73856093u) ^ (u.y * 19349663u);
	h ^= h >> 13u;
	h *= 1274126177u;
	h ^= h >> 16u;
	return float(h & 65535u) / 65535.0;
}

float fog_value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	return mix(mix(fog_hash21(i), fog_hash21(i + vec2(1.0, 0.0)), u.x), mix(fog_hash21(i + vec2(0.0, 1.0)), fog_hash21(i + vec2(1.0)), u.x), u.y);
}

float fog_local_reveal(vec2 p) {
	if (fog_reveal_t >= 1.0) {
		return 1.0;
	}
	vec2 r = vec2(p.x * 0.8 - p.y * 0.6, p.x * 0.6 + p.y * 0.8);
	float delay = fog_value_noise(p / 6.0) * 0.65 + fog_value_noise(r / 2.9 + vec2(17.3, 5.1)) * 0.35;   // forest_fog.gdshader reveal_delay
	return smoothstep(delay * 0.5, delay * 0.5 + 0.5, fog_reveal_t);
}

float fog_outside_town(vec2 p) {
	return yard_outside(p, fog_town_half);
}

// Coverage at p with a reveal's lobes and front (s = the state there, lt = its local reveal progress,
// w = the wisps on this fragment's view ray: fog_wisp_at(its q)).
float fog_cover_at(vec2 p, vec4 s, float lt, float w) {
	float opening = clamp((s.r - s.g) * fog_sdf_range / 12.0, 0.0, 1.0) * fog_reveal_curl;
	return fog_outside_town(p) * fog_edge_cover_k((mix(s.g, s.r, lt) - 0.5) * fog_sdf_range, min(1.0, w * (1.0 + fog_reveal_curl * FOG_LOBES)),
		1.0 - FOG_FRONT * opening);
}

// The shell's vertex at a grid corner: its absolute height (fog floor + deck).
float fog_shell_corner(vec2 p) {
	vec4 s = fog_state(p);
	float deck = max(mix(s.a, s.b, smoothstep(0.6, 1.0, fog_reveal_t)) * fog_height_range, 0.3);   // deck_reveal()
	vec2 rg = texture(fog_height_tex, fog_height_uv(p)).rg;
	float floor_value = fog_town_half > 0.0 ? mix(rg.g, rg.r, smoothstep(0.3, 1.5, deck)) : rg.r;
	float floor_y = fog_height_lo + floor_value * fog_height_span;
	if (fog_town_half > 0.0 && deck < 1.5) floor_y = max(1.3, floor_y);
	return max(floor_y + deck, 1.6);
}

// The shell's surface height over p: the triangle of its 4 m grid holding p, interpolated like the GPU does.
float fog_shell_y(vec2 p) {
	vec2 g = p / FOG_SHELL_CELL;
	vec2 c0 = floor(g);
	vec2 f = g - c0;
	vec2 a = c0 * FOG_SHELL_CELL;
	// Beside the town use the same centre and two corners as the actual
	// shell. The two diagonals give the barycentric weights for the corners.
	vec2 mid = a + 0.5 * FOG_SHELL_CELL;
	if (max(abs(mid.x), abs(mid.y)) < 80.0) {
		float k = f.x + f.y - 1.0;
		float l = f.x - f.y;
		vec2 v1 = k < 0.0 ? a : a + FOG_SHELL_CELL;
		vec2 v2 = a + (l < 0.0 ? vec2(0.0, FOG_SHELL_CELL) : vec2(FOG_SHELL_CELL, 0.0));
		return fog_shell_corner(mid) * (1.0 - abs(k) - abs(l))
			+ fog_shell_corner(v1) * abs(k) + fog_shell_corner(v2) * abs(l);
	}
	float h10 = fog_shell_corner(a + vec2(FOG_SHELL_CELL, 0.0));
	float h01 = fog_shell_corner(a + vec2(0.0, FOG_SHELL_CELL));
	if (f.x + f.y < 1.0) {
		float h00 = fog_shell_corner(a);
		return h00 + (h10 - h00) * f.x + (h01 - h00) * f.y;
	}
	float h11 = fog_shell_corner(a + vec2(FOG_SHELL_CELL));
	return h11 + (h01 - h11) * (1.0 - f.x) + (h10 - h11) * (1.0 - f.y);
}

// Reconstruct the colour on the very same world ray as the shell.
// Most foliage is either clear or under the deck and skips this work.
vec3 fog_leaf_tint(vec3 p, float density, float time, float close) {
	if (density < 0.003 || !fog_enabled) return fog_silhouette;
	vec2 q = p.xz + fog_view_dir.xz * (p.y / -fog_view_dir.y);
	vec2 drift = fog_wind * time * fog_drift_speed;
	float opening = 0.0;
	vec2 push = vec2(0.0);
	if (fog_reveal_curl > 0.001) {
		vec4 s = fog_state(p.xz);
		opening = clamp((s.r - s.g) * fog_sdf_range / 12.0, 0.0, 1.0) * fog_reveal_curl;
		if (opening > 0.001) {
			vec2 e = vec2(2.0, 0.0);
			vec2 g = vec2(fog_state(p.xz + e.xy).r - fog_state(p.xz - e.xy).r,
				fog_state(p.xz + e.yx).r - fog_state(p.xz - e.yx).r);
			push = -g / max(length(g), 0.0001) * opening * 6.0;
		}
	}
	vec3 col = cloud_light(fog_noise_tex, q - push, fog_wind, drift, time * churn_speed + opening * 0.06,
		density, close, normalize(fog_light_dir), fog_view_dir);
	if (density >= 0.94 && opening <= 0.001) return col;
	return cloud_fringe(col, density, fog_wisp_at(q, drift), opening * 4.0 * density * (1.0 - density));
}

// After the last real cell clears, only the distant sunlit crowns take
// this faint, additive light. No material over the valley or the water.
// The bright bands follow the scene's sun across both tree LODs.
vec3 forest_airlight(vec3 lit, vec3 p) {
	if (!fog_enabled || fog_valley_half <= 0.0 || p.x > -85.0) return lit;
	vec3 v = normalize(fog_view_dir);
	vec3 side = normalize(cross(v, fog_light_dir));
	float upstream = dot(p, cross(side, v));
	float across = dot(p - vec3(-173.0, 0.0, 0.0), side);
	float band = smoothstep(90.0, 156.0, upstream) * (1.0 - smoothstep(159.0, 198.0, upstream));
	band *= (1.0 - smoothstep(5.0, 33.0, abs(across))) * smoothstep(85.0, 114.0, -p.x);
	if (band <= 0.001) return lit;
	vec2 path = vec2(across / 43.0, upstream / 680.0);
	vec2 streak = textureLod(fog_noise_tex, path + vec2(0.24, 0.85), 1.15).rg;
	float rays = smoothstep(0.375, 0.67, 0.44 * streak.x + 0.56 * streak.y);
	return lit + vec3(0.129, 0.079, 0.036) * band * (0.09 + 0.91 * rays) * fog_reveal_t;
}

// x = fade into the cloud colour, y = 0 (kept for the callers' max(y, x)), z = darkening: the explored dim
// (0..≈0.09, known forest away from the squad and the mare, plain darkening) and the cloud shadow.
vec3 fog_receive(vec3 p, float time, float close) {
	if (!fog_enabled || (fog_valley_half > 0.0 && fog_reveal_t >= 1.0 && fog_dim_strength <= 0.0
			&& max(abs(p.x), abs(p.z)) < fog_valley_half - 4.0)) {
		return vec3(0.0);
	}
	vec2 uv = fog_uv(p.xz);
	vec4 s = fog_state(p.xz);
	float local_t = fog_local_reveal(p.xz);
	float sdf = (mix(s.g, s.r, local_t) - 0.5) * fog_sdf_range;
	float uncharted = fog_valley_half > 0.0 && max(abs(p.x), abs(p.z)) > 140.0 ?
		smoothstep(0.0, 1.75, -sdf) : unexplored_weight(fog_state_tex, uv, sdf, local_t, fog_sdf_range);
	float bank = bank_mist(p.xz, fog_town_half, sdf);
	if (bank <= 0.0 && (uncharted <= 0.0 || fog_outside_town(p.xz) <= 0.0)) return vec3(0.0);
	vec2 heights = texture(fog_height_tex, fog_height_uv(p.xz)).rg;
	float floor_y = fog_height_lo + heights.r * fog_height_span;
	float veil = 0.0;
	if (fog_dim_strength > 0.0 && sdf > 0.0) {
		float sight = 0.0;
		vec4 fog_sights[8] = vec4[8](fog_sight_0, fog_sight_1, fog_sight_2, fog_sight_3, fog_sight_4, fog_sight_5, fog_sight_6, fog_sight_7);
		for (int i = 0; i < 8; i++) {
			if (i >= fog_sight_count) break;
			vec4 c = fog_sights[i];
			sight = max(sight, (1.0 - smoothstep(c.z, c.z * 1.4, distance(c.xy, p.xz))) * c.w);
		}
		float outside = smoothstep(56.0, 66.0, max(abs(p.x), abs(p.z)));
		veil = fog_dim_strength * smoothstep(0.0, 3.0, sdf) * outside * (1.0 - sight) * smoothstep(0.6, 1.6, p.y - floor_y);
	}
	if (bank <= 0.0 && sdf >= fog_wisp_reach + fog_edge_out + 8.0) {
		return vec3(0.0, 0.0, veil);
	}
	vec2 drift = fog_wind * time * fog_drift_speed;
	// the wisps are mapped where this fragment's view ray crosses y = 0, as the shell maps them (the same
	// for this tree as for the ground behind it on screen; never stretched down a slope)
	vec2 q_ray = p.xz + fog_view_dir.xz * (p.y / -fog_view_dir.y);
	float w = fog_wisp_at(q_ray, drift);
	float cover = fog_cover_at(p.xz, s, local_t, w) * uncharted;
	// cloud shadow: the coverage a few metres toward the sun (as the shell's ground shadow; none on a
	// reveal's opening until it ends)
	float sh = 0.0;
	if (uncharted > 0.0) {
		vec2 sp = p.xz + normalize(fog_light_dir.xz) * 6.5;
		vec4 ss = fog_state(sp);
		sh = fog_edge_cover((mix(ss.g, ss.r, fog_local_reveal(sp)) - 0.5) * fog_sdf_range, w) * fog_shadow_strength;
		sh *= uncharted * fog_outside_town(p.xz) * (1.0 - clamp((s.r - s.g) * fog_sdf_range / 6.0, 0.0, 1.0) * (1.0 - fog_reveal_t));
	}
	float darken = 1.0 - (1.0 - veil) * (1.0 - sh * (1.0 - cover));
	if (cover <= 0.002 && bank <= 0.002) {
		return vec3(0.0, 0.0, darken);
	}
	// below the shell's surface the shell itself veils this fragment (nothing to add here)
	float shell_y = fog_shell_y(p.xz);
	float above = smoothstep(shell_y - 0.16, shell_y + 0.015, p.y);
	if (above <= 0.0) {
		return vec3(0.0, 0.0, darken);
	}
	// at the surface: the shell's alpha on this view ray = the coverage of the ground the ray lands on
	float base_y = fog_height_lo + heights.g * fog_height_span;
	vec2 slope = fog_view_dir.xz / -fog_view_dir.y;
	vec2 land = p.xz + slope * max(p.y - base_y, 0.0);
	// Refine on the bank. A sloping shore can be several metres away
	// from the ground under the foot of a tall tree.
	float land_y = fog_height_lo + texture(fog_height_tex, fog_height_uv(land)).g * fog_height_span;
	float correction = max(p.y - land_y, 0.0) / max(p.y - base_y, 0.01);
	land = mix(p.xz, land, min(correction, 1.5));
	vec4 sl = fog_state(land);
	float t_land = fog_local_reveal(land);
	float d_land = (mix(sl.g, sl.r, t_land) - 0.5) * fog_sdf_range;
	float c_land = fog_cover_at(land, sl, t_land, w)
		* unexplored_weight(fog_state_tex, fog_uv(land), d_land, t_land, fog_sdf_range);
	// (the shell thins its edge into wisps the same way: forest_fog.gdshader tau)
	c_land = 1.0 - pow(1.0 - min(c_land, 0.9995), mix(0.6 + 0.8 * w, 1.0, c_land * c_land));
	// A crown intersects the real mesh, including where the first hidden
	// cell cuts across a group of trees. Use the same composite opacity on
	// both sides of that cell, then let the higher foliage catch sunlight.
	c_land = mist_coverage(c_land, bank_mist(land, fog_town_half, d_land), w, land_y, close);
	float local_haze = mist_coverage(cover, bank, w, base_y, close);
	float rise = smoothstep(shell_y, shell_y + 5.5, p.y) * smoothstep(1.2, 5.4, p.y - base_y);
	float mist = mix(c_land, 0.41 * max(local_haze, c_land), rise);
	return vec3(mist * above, 0.0, darken);
}

// Existing materials that do not pass the camera projection.
vec3 fog_receive(vec3 p, float time) {
	return fog_receive(p, time, 0.0);
}
