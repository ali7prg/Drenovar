shader_type spatial;
#define ADVENTURE

uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;   // RGBA tileable noise (ForestWorld)
uniform vec4 pads[16];               // camp pads: xz centre, radius, seed
uniform int pad_count = 0;
uniform vec3 pad_color : source_color = vec3(0.42, 0.33, 0.25);
uniform float detail_on = 1.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

vec3 forest_detail(vec3 albedo, vec3 grass_tex, vec2 p, float ring, vec3 earth_tex, vec2 uv2, vec3 tint) {
	float earth_w = uv2.x;
	float rock_w = uv2.y;
	float tint_l = dot(tint, vec3(0.299, 0.587, 0.114));
	float meadow = (1.0 - earth_w) * (1.0 - rock_w);
	// shaded floor under the pines (the ground bake darkens it): needles + moss, no flowers
	float pine_floor = 1.0 - smoothstep(0.42, 0.62, tint_l);
	vec4 n_lo = texture(detail_noise, p / 23.0);
	vec4 n_mid = texture(detail_noise, p / 7.3 + vec2(0.37, 0.11));
	vec4 n_hi = texture(detail_noise, p / 2.1 + vec2(0.71, 0.53));
	// Keep the town meadow across the ring boundary. Under pines replace
	// the flowers with a cooler bed of moss and needles.
	vec3 m = albedo;
	float patch = (n_lo.r - 0.5) * 0.9 + (n_mid.g - 0.5) * 0.55;
	// Bunches of close-cut grass between the footpaths. Use the
	// channels already sampled for soil and moss, including their mips.
	float tuft_mask = smoothstep(0.55, 0.81, n_mid.b * 0.46 + n_lo.g * 0.54);
	m *= 1.0 + 0.31 * patch;
	m *= mix(vec3(0.99, 1.0, 0.94), vec3(0.77, 0.907, 0.69), tuft_mask);
	m = mix(m, m * vec3(1.06, 1.0, 0.82), smoothstep(0.1, 0.4, patch));          // sunlit patches: warmer
	m = mix(m, m * vec3(0.86, 0.95, 0.9), 1.0 - smoothstep(-0.4, -0.1, patch));        // shaded patches: cooler
	float ang = n_lo.b * 1.7;
	vec2 sp = vec2(p.x + 0.41 * p.y, p.y - 0.41 * p.x) + ang * 0.18;
	float stroke = texture(detail_noise, sp * vec2(2.4, 0.42)).a;
	m *= 1.0 + 0.14 * (smoothstep(0.58, 0.82, stroke) - (1.0 - smoothstep(0.18, 0.42, stroke)));
	// moss patches (darker, greener)
	float moss = smoothstep(0.6, 0.74, n_mid.a) * (0.45 + 0.55 * pine_floor);
	m = mix(m, vec3(0.105, 0.13, 0.045) * tint * (0.85 + 0.3 * n_hi.r), moss * 0.55);
	// needles under the pines: fine reddish-brown strokes over a dark moss floor
	float needles = smoothstep(0.55, 0.8, texture(detail_noise, sp * vec2(5.5, 0.9)).r);
	vec3 floor_col = mix(grass_tex * vec3(0.97, 1.0, 0.76), vec3(0.18, 0.11, 0.06), needles * 0.6);
	m = mix(m, floor_col * tint, pine_floor);
	// Small stones pick up canopy shade and soil mottling like the surrounding ground.
	vec2 sc = floor(p / 2.3);
	vec2 sj = hash22(sc + 5.7);
	float sh = hash12(sc + 9.2);
	vec2 sd = p - (sc + 0.25 + 0.5 * sj) * 2.3;
	// Pale chips and the narrow dark contact under them. Preserve their
	// footprint across zoom changes with the same world-space pattern.
	float sr = 0.11 + 0.20 * hash12(sc + 1.9);
	float rock_d = length(sd * vec2(1.0, 1.35));
	float stone = step(sh, 0.09 + tuft_mask * 0.14) * meadow;
	float contact = 1.0 - smoothstep(sr * 0.93, sr + 0.16, rock_d);
	float surface = 1.0 - smoothstep(sr * 0.60, sr + 0.055, rock_d);
	vec3 scol = vec3(0.31, 0.295, 0.255) * tint * (0.67 + 0.70 * n_hi.g);
	m = mix(m * (1.0 - 0.39 * stone * contact), scol, surface * stone);
	vec3 out_col = mix(albedo, m, meadow);
	// All camps are inside ±106 m. Skip the pad loop on distant tiles.
	if (max(abs(p.x), abs(p.y)) > 124.0) {
		return mix(albedo, out_col, ring * detail_on);
	}
	// --- camp pads: crisp warm sand with a darker rim (art/01: every camp a focal point)
	for (int i = 0; i < 16; i++) {
		if (i >= pad_count) {
			break;
		}
		vec4 pd = pads[i];
		vec2 d = p - pd.xy;
		float radius = pd.z + 3.0;
		if (dot(d, d) > radius * radius) {
			continue;
		}
		float dist = length(d);
		float a = atan(d.y, d.x);
		float edge = pd.z + 0.72 * sin(a * 5.0 + pd.w) + 0.42 * sin(a * 9.0 + pd.w * 1.7);
		edge += (n_mid.r - 0.5) * 1.34 + (n_hi.g - 0.5) * 0.62;
		float pad = 1.0 - smoothstep(edge - 0.83, edge + 0.32, dist);
		float soil = dot(albedo, vec3(0.333));
		vec3 sand = mix(pad_color, earth_tex * vec3(0.81, 0.71, 0.59), 0.61);
		sand *= (0.86 + 1.03 * soil) * (0.79 + 0.42 * n_hi.g);
		sand = mix(sand, sand * vec3(0.78, 0.72, 0.66), smoothstep(0.62, 0.8, n_hi.b) * 0.5);   // trampled darker spots
		float rim = smoothstep(edge - 1.05, edge - 0.45, dist) * (1.0 - smoothstep(edge - 0.2, edge + 0.25, dist));
		out_col = mix(out_col, sand, pad);
		out_col *= 1.0 - 0.15 * rim;
	}
	return mix(albedo, out_col, ring * detail_on);
}

#include "res://src/terrain.gdshaderinc"
