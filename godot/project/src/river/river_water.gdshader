shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, shadows_disabled;

// UV: metres across and along the current. UV2: shore distance and ground depth.
// COLOR.rg: world flow direction. COLOR.b: sandy flood plain on the far bank.
#include "res://src/river/river_water_shared.gdshaderinc"

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D bed_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D current_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D wake_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec3 wake_domain = vec3(0.0);
uniform vec3 sand_color : source_color = vec3(0.53, 0.466, 0.335);
uniform vec3 rim_color : source_color = vec3(0.085, 0.145, 0.135);
uniform vec3 sky_color : source_color = vec3(0.57, 0.69, 0.74);
uniform float flow_speed = 1.75; // metres/s along the centreline
uniform vec4 impact = vec4(0.0); // xz and widening radius of the lower cascade
uniform vec4 bridge_rect = vec4(0.0);
uniform vec4 lake_circle = vec4(0.0);
uniform vec4 lake_shape = vec4(1.0, 1.0, 0.0, 0.0);

varying vec2 world;
varying vec2 flow;
varying float deep_axis;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	flow = normalize(COLOR.rg * 2.0 - 1.0);
	// Remove the across-stream shear from the UVs. All vertices in a
	// section then agree on the bend of the deeper, faster current.
	float arc = UV.y - (0.43 / 0.74) * UV.x;
	deep_axis = 0.32 * sin(0.117 * arc) + 0.12 * sin(0.064 * arc + 0.93);
	// Low swells in the deep channel. The waterline, shallows and the
	// submerged skirt keep the exact elevation of the gameplay surface.
	float swell_depth = smoothstep(1.2, 3.9, UV2.x) * smoothstep(0.55, 1.32, UV2.y);
	float travel = UV.y - TIME * flow_speed;
	VERTEX.y += swell_depth * (0.036 * sin(travel * 0.91 + 0.27 * UV.x)
		+ 0.018 * sin(travel * 1.36 - 0.49 * UV.x));
}

// Find the nearest trestle on the upstream or downstream edge of the bridge.
// The span, pile spacing and offsets correspond to river_bridge.gd.
float pile_wake(vec2 p, vec2 dir, vec2 across) {
	vec2 q = p - (bridge_rect.xy + 0.5 * bridge_rect.zw);
	q.y -= sign(q.y) * 2.02;
	float origin_x = q.x - q.y * dir.x / max(dir.y, 0.05);
	q.x -= clamp(round(origin_x / 5.4), -2.0, 2.0) * 5.4;
	float along = dot(q, dir);
	float dist = along < 0.0 ? length(q) : abs(dot(q, across)) - 0.12 * along;
	return (1.0 - smoothstep(0.0, 0.22, abs(dist - 0.31))) * (1.0 - smoothstep(0.0, 2.6, along));
}

void fragment() {
	vec2 p = world;
	vec2 dir = normalize(flow);
	vec2 across = vec2(dir.y, -dir.x);
	float d = UV2.x;
	float beach = COLOR.b;
	float t = TIME * flow_speed;
	vec2 q = vec2(UV.x - deep_axis * 1.2, UV.y - t);
	float pool = texture(noise_tex, p / 47.2 + vec2(0.13, 0.71)).r;
	float patch = texture(noise_tex, p / 13.7 + vec2(0.61, 0.27)).r;
	// Displace each thread sideways with the curvature of the bed.
	// Upstream and downstream meshes use the same continuous arc length.
	q += vec2(0.34 * (patch - 0.5), 0.85 * (pool - 0.5));
	float drift = texture(noise_tex, q / vec2(8.5, 21.3)).r;
	float froth = texture(noise_tex, q / vec2(4.2, 4.7) + vec2(0.31, 0.5)).r;
	// The two scales remain legible across the full zoom range. Turn their
	// slopes back into world space so the short wave crests follow each bend.
	vec2 swell = texture(ripple_tex, q / vec2(58.5, 29.8)).rg * 2.0 - 1.0;
	vec2 chop = texture(ripple_tex, (q + vec2(0.14 * q.y, 0.29 * t)) / vec2(6.8, 4.4)).rg * 2.0 - 1.0;
	vec2 g = (swell * vec2(0.17, 0.245) + chop * 0.106) * (0.55 + drift);
	vec2 slope = (g.x * across + g.y * dir) * mix(0.39, 1.0, smoothstep(0.0, 2.6, d));
	// The reedy reach is part of the channel. Its quiet margins use the same
	// moving normal field and submerged gravel as the faster central flow.
	vec2 lq = p - lake_circle.xy;
	vec2 lr = vec2(dot(lq, lake_shape.yz), dot(lq, vec2(-lake_shape.z, lake_shape.y)));
	float ld = lake_circle.z - length(vec2(lr.x, lr.y / max(lake_shape.x, 0.05)));
	float lake = lake_circle.w * smoothstep(-2.1, 4.3, ld + 3.4 * (patch - 0.5));
	float bank_dist = max(d, (ld * 0.58 + 0.2) * lake_circle.w);
	// Normalised position between the banks. Keep the dark lane off
	// the shallow stone shelves and break its contours with pool noise.
	float lane = UV.x / (abs(UV.x) + max(0.23, bank_dist));
	float bend = lane - deep_axis + (patch - 0.5) * 0.32;
	float current = (1.0 - smoothstep(0.09, 0.56, abs(bend))) * smoothstep(0.35, 2.3, bank_dist);
	float bed_depth = max(UV2.y, 1.12 * lake);
	float depth = smoothstep(0.0, 1.65, bed_depth) * 0.53 + smoothstep(0.0, 7.5, bank_dist) * 0.28;
	depth += (pool - 0.48) * 0.66 + (patch - 0.5) * 0.47;
	depth += (0.06 + 0.067 * swell.y) * smoothstep(1.0, 3.5, d);
	depth += (current - 0.34) * 0.25;
	vec3 col = river_tint(depth) * vec3(0.88, 1.12, 1.22) * (1.0 - current * 0.285);
	vec2 bed = p + 0.23 * slope + vec2(patch * 0.64, pool * 1.2);
	float pebble = texture(bed_tex, bed / vec2(15.2, 11.3)).r;
	float gravel = texture(bed_tex, bed.yx / 3.17).r;
	float clear = 1.0 - smoothstep(0.26, 1.08, depth);
	col *= 1.0 + clear * ((0.52 - pebble) * 0.87 + (0.52 - gravel) * 0.45);
	// A slow layer against the banks and a faster current in open water.
	// Blend two transported fields. Scaling time by a local depth instead
	// would stretch the wavelets further apart every second.
	vec2 uv = (q + vec2((drift - 0.5) * 0.29, (froth - 0.5) * 0.15)) / vec2(14.0, 25.0);
	vec2 streaks = texture(current_tex, uv).rg;
#if CURRENT_RENDERER == RENDERER_FORWARD_PLUS
	vec2 slow = texture(current_tex, vec2(-uv.x, uv.y + (t * 0.40 + 4.0) / 25.0)).rg;
	float swift = smoothstep(0.43, 3.8, d) * (1.0 - 0.65 * lake);
	streaks = mix(slow, streaks, swift);
#endif
	float sparkle = streaks.r * smoothstep(0.32, 0.71, drift + 0.23 * swell.y);
	float filament = streaks.g * smoothstep(0.33, 0.76, froth + 0.14 * chop.x);
	col *= (0.83 + 0.34 * drift);
	col += vec3(0.086, 0.131, 0.148) * sparkle * (0.54 + 0.46 * (1.0 - current));
	col += vec3(0.024, 0.055, 0.052) * filament;
	col = mix(col, sand_color, clear * (0.13 + 0.52 * beach) * (1.0 - pebble));
	float wet = (1.0 - smoothstep(-0.21, 0.85, d + (patch - 0.5) * 0.42)) * (1.0 - lake);
	col = mix(col, rim_color, wet * (0.86 - 0.44 * beach));
	// Shallow, sheltered eddies carry scattered pads. Keep the ferry and deck clear.
	float bank = smoothstep(0.65, 1.9, bank_dist) * (1.0 - smoothstep(5.6, 9.0, bank_dist));
	float shelter = bank * smoothstep(0.55, 0.64, 0.81 * pool + 0.19 * patch);
	shelter *= smoothstep(-68.0, -51.0, p.y) * (1.0 - 0.82 * smoothstep(42.0, 57.0, p.y));
	shelter *= smoothstep(3.0, 6.0, abs(p.y + 54.0)) * smoothstep(2.3, 4.1, abs(p.y - 20.0));
	float pixel = max(length(dFdx(p)), length(dFdy(p)));
	// Broad pads in sheltered clumps. The little still pools keep their scale.
	vec4 leaves = lily(p * 0.798, 0.94 * smoothstep(0.22, 0.78, shelter), pixel * 0.798, col);
	col = leaves.rgb;
	// Static obstacle field, advected streaks and a subdued, broken shore line.
	vec2 wake = texture(wake_tex, (p - wake_domain.xy + 0.57 * slope + 0.31 * (drift - 0.5)) * wake_domain.z).rg;
	float deck = 0.0;
	if (bridge_rect.z > 0.5 && abs(p.y - bridge_rect.y) < 8.0) {
		wake.r = max(wake.r, pile_wake(p + 0.16 * slope, dir, across));
		vec2 a = bridge_rect.xy;
		vec2 b = a + bridge_rect.zw;
		vec2 inside = smoothstep(a - vec2(0.6, 1.2), a + 0.5, p) * (1.0 - smoothstep(b - 0.5, b + vec2(0.6, 1.4), p));
		deck = inside.x * inside.y;
	}
	float edge = 1.0 - smoothstep(0.0, 0.53, abs(bank_dist - 0.59 + (drift - 0.5) * 1.07));
	float aerated = smoothstep(0.25, 0.72, froth + 0.32 * (drift - 0.5));
	float foam = edge * aerated * (0.43 - 0.18 * beach);
	float crest = smoothstep(0.085, 0.65, wake.r);
	foam = max(foam, crest * (0.13 + 0.82 * aerated) * (0.58 + 0.42 * drift));
	float tumble = smoothstep(0.43, 0.72, patch) * (1.0 - smoothstep(0.9, 4.7, bank_dist));
	float lace = filament * min(1.0, tumble * 0.81 + wake.r + 0.057);
	foam = max(foam, lace + 0.27 * sparkle * tumble);
	float whitecap = smoothstep(0.44, 0.81, swell.y) * smoothstep(0.50, 0.76, drift);
	foam = max(foam, whitecap * (0.067 + 0.26 * tumble)) * (1.0 - leaves.a);
	// The falling water fans out from the eastern lip, curling into the
	// current before the ferry. Restrict the spreading rings to the pool.
	vec2 hit = p - impact.xy;
	if (impact.w > 0.0 && dot(hit, hit) < 10.0 * impact.z * impact.z) {
		vec2 fan = vec2(dot(hit, dir) - 0.49, dot(hit, across) + 0.74);
		float dist = length(fan * vec2(0.73, 0.94)) + (drift - 0.5) * 1.1;
		float ring = 0.5 + 0.5 * cos(5.6 * dist - 7.0 * TIME);
		float plume = 1.0 - smoothstep(0.65, impact.z, dist);
		float edge_ring = 1.0 - smoothstep(0.51 * impact.z, 1.16 * impact.z, dist);
		// The plume turns downstream as the air escapes from the water.
		float tail = length(vec2(fan.x * 0.37, fan.y + 0.24 * fan.x + 0.88 * (patch - 0.5)));
		float bubble_trail = smoothstep(0.0, 2.4, fan.x) * (1.0 - smoothstep(0.73, impact.z, tail));
		foam = max(foam, plume * (0.25 + 0.56 * aerated) + edge_ring * ring * 0.155);
		foam = max(foam, bubble_trail * (0.12 * aerated + 0.85 * filament + 0.41 * sparkle));
		slope += 0.24 * ring * edge_ring * hit / max(length(hit), 0.1);
	}
	// Soft skylight loss at the banks keeps a tower's angular shadow
	// from being stamped over an entire patch of moving water.
	float sky = mix(COLOR.a, smoothstep(0.0, 8.0, bank_dist), 0.68 * lake);
	float shade = (0.55 + 0.45 * sky) * (1.0 - 0.38 * deck) * (1.0 - 0.50 * wake.g);
	float cover = max(foam, leaves.a);
	col = mix(col * shade, foam_color * (1.0 - deck * 0.27), foam);
	vec3 n = normalize(vec3(-slope.x * (1.0 - cover), 1.0, -slope.y * (1.0 - cover)));
	NORMAL = normalize(mat3(VIEW_MATRIX) * n);
	float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	// Wide patches of reflected sky break into short flashes as the
	// crests turn towards the viewer. Both fields already move downstream.
	float flash = smoothstep(0.105, 0.316, dot(slope, vec2(0.69, 0.72)) + 0.055 * (drift - 0.5));
	float sheen = 0.004 + 0.21 * grazing * grazing * grazing + flash * (0.046 + 0.086 * froth);
	ALBEDO = col * 0.92;
	ROUGHNESS = mix(0.38, 0.78, cover);
	SPECULAR = 0.145;
	EMISSION = sky_color * sheen * (1.0 - cover) * shade + foam_color * foam * 0.073;
}
