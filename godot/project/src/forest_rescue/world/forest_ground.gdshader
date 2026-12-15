shader_type spatial;
#define ADVENTURE

uniform sampler2D detail_noise : filter_linear_mipmap, repeat_enable;   // RGBA tileable noise (ForestWorld)
uniform vec4 pads[16];               // camp pads: xz centre, radius, seed
uniform int pad_count = 0;
uniform vec3 meadow_mul = vec3(0.59, 0.57, 0.41);   // art/01 meadow (H≈49-58, S≈.5-.57, V≈.49-.56; pad_metrics / forest_metrics_v3)
uniform vec3 pad_color : source_color = vec3(0.42, 0.33, 0.25);
uniform vec3 meadow_grade = vec3(0.90, 0.86, 0.88);   // linear; ≈ sRGB x(0.93, 0.86, 0.90)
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
	// --- meadow: art/01 warm yellow-green with light / dark patches and grass strokes
	vec3 m = grass_tex * tint * meadow_mul;
	float patch = (n_lo.r - 0.5) * 0.9 + (n_mid.g - 0.5) * 0.55;
	m *= 1.0 + 0.2 * patch;
	m = mix(m, m * vec3(1.06, 1.0, 0.82), smoothstep(0.1, 0.4, patch));          // sunlit patches: warmer
	m = mix(m, m * vec3(0.86, 0.95, 0.9), 1.0 - smoothstep(-0.4, -0.1, patch));        // shaded patches: cooler
	float ang = n_lo.b * 1.7;
	vec2 sp = vec2(p.x + 0.41 * p.y, p.y - 0.41 * p.x) + ang * 0.18;
	float stroke = texture(detail_noise, sp * vec2(2.4, 0.42)).a;
	m *= 1.0 + 0.14 * (smoothstep(0.58, 0.82, stroke) - (1.0 - smoothstep(0.18, 0.42, stroke)));
	// moss patches (darker, greener)
	float moss = smoothstep(0.6, 0.74, n_mid.a) * (0.45 + 0.55 * pine_floor);
	m = mix(m, vec3(0.13, 0.19, 0.07) * (0.85 + 0.3 * n_hi.r), moss * 0.55);
	// flower patches: sparse specks in clusters (white, yellow, pale violet), sunny meadow only
	vec2 cell = floor(p / 0.62);
	vec2 jit = hash22(cell);
	float h = hash12(cell + 17.3);
	float cluster = smoothstep(0.56, 0.78, n_lo.g);
	float flower_d = length(p - (cell + 0.2 + 0.6 * jit) * 0.62);
	float flower = step(h, 0.22 * cluster) * (1.0 - smoothstep(0.025, 0.075, flower_d)) * (1.0 - pine_floor);
	float hc = hash12(cell + 3.1);
	vec3 fcol = hc < 0.42 ? vec3(0.92, 0.9, 0.8) : (hc < 0.78 ? vec3(0.95, 0.78, 0.22) : vec3(0.72, 0.6, 0.86));
	m = mix(m, fcol, flower * 0.59);
	// needles under the pines: fine reddish-brown strokes over a dark moss floor
	float needles = smoothstep(0.55, 0.8, texture(detail_noise, sp * vec2(5.5, 0.9)).r);
	vec3 floor_col = mix(tint * grass_tex * vec3(0.62, 0.7, 0.62), vec3(0.2, 0.13, 0.08), needles * 0.45);
	m = mix(m, floor_col, pine_floor * 0.75);
	// scattered stones (lit top-left, shaded bottom-right)
	vec2 sc = floor(p / 2.3);
	vec2 sj = hash22(sc + 5.7);
	float sh = hash12(sc + 9.2);
	vec2 sd = p - (sc + 0.25 + 0.5 * sj) * 2.3;
	float sr = 0.14 + 0.2 * hash12(sc + 1.9);
	float stone = step(sh, 0.07) * (1.0 - smoothstep(sr * 0.85, sr, length(sd * vec2(1.0, 1.35))));
	vec3 scol = vec3(0.6, 0.58, 0.52) * (0.85 + 0.3 * clamp(dot(normalize(sd + vec2(0.001)), vec2(-0.7, -0.7)), -1.0, 1.0));
	m = mix(m, scol, stone * meadow);
	vec3 out_col = mix(albedo, m, meadow);
	// pass 4: art/01 meadow grade on every yellow-green ground texel of the ring (grass, soil-blended
	// meadow; not trails / sand / rocks): hue toward ~50-55, value down a little (forest_metrics_v3)
	float greenish = smoothstep(0.015, 0.07, out_col.g - out_col.b) * smoothstep(-0.05, 0.01, out_col.g - out_col.r * 0.9);
	out_col = mix(out_col, out_col * meadow_grade, greenish * (1.0 - rock_w));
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
		float edge = pd.z + 0.75 * sin(a * 5.0 + pd.w) + 0.45 * sin(a * 9.0 + pd.w * 1.7) + (n_mid.r - 0.5) * 0.8;
		float pad = 1.0 - smoothstep(edge - 0.35, edge + 0.1, dist);
		float soil = dot(albedo, vec3(0.333));
		vec3 sand = mix(pad_color, earth_tex * vec3(0.81, 0.71, 0.59), 0.61);
		sand *= (0.56 + 1.34 * soil) * (0.79 + 0.42 * n_hi.g);
		sand = mix(sand, sand * vec3(0.78, 0.72, 0.66), smoothstep(0.62, 0.8, n_hi.b) * 0.5);   // trampled darker spots
		float rim = smoothstep(edge - 1.05, edge - 0.45, dist) * (1.0 - smoothstep(edge - 0.2, edge + 0.25, dist));
		out_col = mix(out_col, sand, pad);
		out_col *= 1.0 - 0.15 * rim;
	}
	return mix(albedo, out_col, ring * detail_on);
}

#include "res://src/terrain.gdshaderinc"
