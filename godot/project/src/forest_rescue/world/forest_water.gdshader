shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled;

// Perched splash pool and southern reed pond. The wider reach below the
// bridge is rendered as part of the river. Alpha follows the irregular shore.
uniform sampler2D bed_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
#include "res://src/river/river_water_shared.gdshaderinc"
uniform vec3 murky_color : source_color = vec3(0.30, 0.38, 0.30);
uniform float murk = 0.0;            // 0 clear lake .. 1 marsh
uniform float depth_gain = 1.0;      // pass 4: big bodies reach the river's deep teal sooner
uniform float edge_soft = 0.16;      // pass 4: shoreline alpha ramp (marsh pools: soft, no decal edge)
uniform float lily_density = 0.0;    // 0 none .. 1 dense lily pads
uniform vec4 falls_point = vec4(0.0, 0.0, 0.0, 0.0);   // xz of the fall's foot, radius, strength
uniform vec4 outlet = vec4(0.0);                       // start and crest of the lower cascade, xz

varying vec3 world;
varying vec2 run;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 axis = outlet.zw - outlet.xy;
	axis /= max(length(axis), 0.01);
	vec2 d = world.xz - outlet.xy;
	run = vec2(dot(d, axis), dot(d, vec2(-axis.y, axis.x)));
}

void fragment() {
	vec2 p = world.xz;
	float inner = COLOR.a;                          // 1 deep inside .. 0 shore
	float ripple = texture(noise_tex, p / 6.0 + vec2(TIME * 0.015, TIME * 0.01)).g;
	float pool = texture(noise_tex, p / 21.0).r;
	float depth = smoothstep(0.0, 1.0, inner * depth_gain + (pool - 0.55) * 0.54 + (ripple - 0.5) * 0.19);
	vec3 col = river_tint(depth);
	float stones = texture(bed_tex, (p + 0.32 * ripple) / vec2(11.4, 8.6)).r;
	col = mix(col, murky_color, murk * (1.0 - depth * 0.58));
	col *= 1.0 + 0.57 * (0.51 - stones) * (1.0 - depth) + 0.39 * (ripple - 0.5);
	float density = lily_density * (1.4 - inner) * smoothstep(0.07, 0.32, inner);
	density *= smoothstep(0.21, 0.56, texture(noise_tex, p / 12.3).r);
	// The pond draws towards the outlet. Keep pads in the still water.
	vec2 channel = run;
	float current = 0.0;
	if (falls_point.w > 0.0) {
		channel.y -= 0.94 * (1.0 - smoothstep(-1.55, 0.74, channel.x));
		current = smoothstep(-2.0, 0.46, channel.x) * (1.0 - smoothstep(0.37, 1.64, abs(channel.y)));
		density *= 1.0 - smoothstep(0.07, 0.48, current);
	}
	float pixel = max(length(dFdx(p)), length(dFdy(p)));
	vec4 leaves = lily(p, density, pixel, col);
	col = leaves.rgb;
	float cover = leaves.a;
	vec2 slope = texture(ripple_tex, p / 14.6 + vec2(0.009, -0.007) * TIME).rg * 2.0 - 1.0;
	slope *= (0.21 + depth * 0.13) * (1.0 - cover);
	float foam = 0.0;
	if (falls_point.w > 0.0) {
		// The impact runs across the lip, with waves radiating out into the pool.
		vec2 v = p - falls_point.xy;
		vec2 axis = vec2(0.7071, 0.7071);
		vec2 q = vec2(dot(v, axis), dot(v, vec2(-axis.y, axis.x)));
		float dist = length(q * vec2(1.37, 0.68));
		float bubbles = texture(noise_tex, q / 1.97 + vec2(-0.35 * TIME, 0.06 * TIME)).r;
		float ring = cos((dist + (bubbles - 0.5) * 0.32 - TIME * 1.27) * 8.9);
		float faded = 1.0 - smoothstep(0.65, falls_point.z, dist);
		foam = faded * (0.32 + 0.47 * bubbles + 0.21 * ring) + 0.21 * faded * faded;
		// A travelling filament of bubbles carries the ring into the sheet.
		vec2 drift = vec2(channel.y * 0.49 + 0.07 * ripple, channel.x * 0.14 - TIME * 0.43);
		vec2 air = texture(noise_tex, drift).rg;
		float froth = smoothstep(0.38, 0.73, dot(air, vec2(0.61, 0.39)));
		foam = max(foam, current * (0.13 + 0.57 * froth));
		foam = clamp(foam, 0.0, 0.96) * falls_point.w;
		cover = max(cover, foam);
		col = mix(col, foam_color, foam);
		slope += (v / max(length(v), 0.01)) * ring * 0.22 * (1.0 - foam);
	}
	col *= 1.0 - 0.29 * (1.0 - smoothstep(0.0, 0.35, inner));
	NORMAL = normalize(mat3(VIEW_MATRIX) * vec3(slope.x, 1.0, slope.y));
	float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	ALBEDO = col * 0.92;
	EMISSION = vec3(0.28, 0.435, 0.51) * (0.012 + 0.32 * grazing * grazing * grazing) * (1.0 - cover)
		+ 0.12 * foam * foam_color;
	ROUGHNESS = mix(0.28, 0.75, cover);
	SPECULAR = 0.28;
	ALPHA = smoothstep(0.0, edge_soft, inner);
}
