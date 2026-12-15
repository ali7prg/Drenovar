// Fog awareness for everything standing in the forest (painted kit trees, landmarks, impostors).
// Mirrors forest_fog.gdshader's cloud deck (same state/heightmap/noise textures, coverage ramp, wisps mapped
// on the view ray's q, reveal delay and deck; build 1035 «туман как в Viking Rise»):
// fog_receive(world) = vec3(fade into the cloud colour, unused, darkening (explored dim + cloud shadow)).
// The deck rises with the coverage (ForestFog.deck_height), so a tree standing in thick cloud is under it:
// the alpha-blended shell drawn over it veils it exactly like the ground around it on screen, and nothing
// here fades it (no flat card on the cloud). Only what stands out above the deck takes a veil here: at the
// deck's own surface it is the shell's alpha on the same view ray (no seam where a crown leaves the cloud),
// thinning over 3.5 m to a light haze of the cloud around. This file rebuilds the shell's surface exactly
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
uniform float fog_town_half = -4.0;
#include "res://src/forest_rescue/world/forest_yard.gdshaderinc"
uniform vec3 fog_light_dir = vec3(-0.355, 0.743, 0.567);
uniform vec3 fog_view_dir = vec3(-0.5414, -0.5991, -0.5414);   // the city camera (fixed)
uniform float fog_shadow_strength = 0.24;
uniform vec3 fog_silhouette : source_color = vec3(0.671, 0.676, 0.681);   // the cloud a crown is veiled toward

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
	vec4 s = texture(fog_state_tex, fog_uv(p));
	float deck = max(mix(s.a, s.b, smoothstep(0.6, 1.0, fog_reveal_t)) * fog_height_range, 0.3);   // deck_reveal()
	vec2 rg = texture(fog_height_tex, fog_height_uv(p)).rg;
	float floor_value = fog_town_half > 0.0 ? mix(rg.g, rg.r, smoothstep(0.3, 1.5, deck)) : rg.r;
	return fog_height_lo + floor_value * fog_height_span + deck;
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

// x = fade into the cloud colour, y = 0 (kept for the callers' max(y, x)), z = darkening: the explored dim
// (0..≈0.09, known forest away from the squad and the mare, plain darkening) and the cloud shadow.
vec3 fog_receive(vec3 p, float time) {
	if (!fog_enabled || fog_outside_town(p.xz) <= 0.0) {
		return vec3(0.0);
	}
	vec2 uv = fog_uv(p.xz);
	vec4 s = texture(fog_state_tex, uv);
	float local_t = fog_local_reveal(p.xz);
	float sdf = (mix(s.g, s.r, local_t) - 0.5) * fog_sdf_range;
	float uncharted = unexplored_weight(fog_state_tex, uv, sdf, local_t, fog_sdf_range);
	if (uncharted <= 0.0) return vec3(0.0);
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
	if (sdf >= fog_wisp_reach + fog_edge_out + 8.0) {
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
	vec2 lxz = normalize(fog_light_dir.xz);
	vec2 sp = p.xz + lxz * 6.5;
	vec4 ss = texture(fog_state_tex, fog_uv(sp));
	float sh = fog_edge_cover((mix(ss.g, ss.r, fog_local_reveal(sp)) - 0.5) * fog_sdf_range, w) * fog_shadow_strength;
	sh *= uncharted * fog_outside_town(p.xz) * (1.0 - clamp((s.r - s.g) * fog_sdf_range / 6.0, 0.0, 1.0) * (1.0 - fog_reveal_t));
	float darken = 1.0 - (1.0 - veil) * (1.0 - sh * (1.0 - cover));
	if (cover <= 0.002) {
		return vec3(0.0, 0.0, darken);
	}
	// below the shell's surface the shell itself veils this fragment (nothing to add here)
	float shell_y = fog_shell_y(p.xz);
	float above = smoothstep(shell_y - 0.5, shell_y + 0.25, p.y);
	if (above <= 0.0) {
		return vec3(0.0, 0.0, darken);
	}
	// at the surface: the shell's alpha on this view ray = the coverage of the ground the ray lands on
	float yt = max(p.y - (fog_height_lo + heights.g * fog_height_span), 0.0);
	vec2 land = p.xz + fog_view_dir.xz * (yt / -fog_view_dir.y);
	vec4 sl = texture(fog_state_tex, fog_uv(land));
	float t_land = fog_local_reveal(land);
	float d_land = (mix(sl.g, sl.r, t_land) - 0.5) * fog_sdf_range;
	float c_land = fog_cover_at(land, sl, t_land, w)
		* unexplored_weight(fog_state_tex, fog_uv(land), d_land, t_land, fog_sdf_range);
	// (the shell thins its edge into wisps the same way: forest_fog.gdshader tau)
	c_land = 1.0 - pow(1.0 - min(c_land, 0.9995), mix(0.6 + 0.8 * w, 1.0, c_land * c_land));
	// higher up it thins to a light haze of the cloud around this tree
	float rise = smoothstep(shell_y, shell_y + 3.5, p.y);
	float mist = mix(c_land, 0.4 * cover, rise);
	return vec3(mist * above, 0.0, darken);
}
