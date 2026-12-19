shader_type spatial;
render_mode cull_back, depth_draw_opaque;

#include "res://src/sward.gdshaderinc"

// The walking mask is fixed. The wear map holds distance across cartways
// and footpaths, plus soot and stone chips. Traffic separates work yards
// and the main roads from quieter lanes.
uniform sampler2D mask : filter_linear, repeat_disable;
uniform sampler2D wear : filter_linear, repeat_disable;
uniform sampler2D traffic : filter_linear, repeat_disable;
uniform float town_level = 1.0;
uniform vec2 gate_end = vec2(256.0);
uniform vec4 area = vec4(-64.0, -64.0, 128.0, 128.0);
uniform vec4 square;
uniform bool has_docks = false;
uniform sampler2D weather : filter_linear_mipmap, repeat_enable;
uniform sampler2D sward_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sward_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D earth_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D soil_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world.xz;
	vec2 uv = (p - area.xy) / area.zw;
	vec4 m = texture(mask, uv);
	vec4 weathering = texture(weather, p / 25.1 + vec2(0.2, 0.73));
	vec2 drift = 0.77 * (weathering.rg - 0.5);
	vec4 w = texture(wear, uv + drift / area.zw);
	vec2 use_map = texture(traffic, uv + drift * 1.7 / area.zw).rg;
	vec2 step_size = fwidth(p);
	float footprint = max(step_size.x, step_size.y);
	vec4 grain = texture(weather, p / 8.73);
	// The packed display mask and the water face share the same curve.
	float bank = 0.0;
	if (has_docks && m.a < 1.0) {
		float rim = m.a - 1.8 * (0.20 * (grain.g - 0.5) + 0.14 * (grain.b - 0.5));
		if (rim < 0.5) {
			discard;
		}
		bank = 1.0 - smoothstep(0.5, 0.85, rim);
	}
	// The coarse mesh has a one-metre margin. Let the soft shoulders
	// feather into it. Respect the market's own lawn inside its fence.
	float outside = 1.0 - max(m.r, m.g);
	float reach = max(max(w.r, w.g), max(use_map.r, max(w.b, w.a)));
	float lawn = m.b * outside;
	reach = mix(reach, max(w.r, w.g), lawn);
	if (outside > 0.5 && reach < 0.15) {
		discard;
	}

	// A single sward continues across the boundary of the raised yard.
	vec4 climate = texture(weather, p / 117.0);
	vec2 bend = vec2(2.40, 1.60) * (climate.r - 0.5) + vec2(0.68, -1.02) * (climate.g - 0.5);
	vec2 grass_uv = (p + bend) / 6.0;
	vec3 grass = sward(texture(sward_tex, grass_uv).rgb, climate, grain, p, footprint);

	// Sand between the wheel grooves, a grass ridge on quieter stretches
	// and interrupted, narrower tracks in the residential lanes.
	vec4 fines = texture(weather, p / 3.34 + vec2(0.39, 0.63));
	float avenue = smoothstep(0.24, 0.58, use_map.g);
	// The last cart length beyond the gate blends into the forest trail.
	float approach = 1.0 - smoothstep(1.1, 5.6, distance(p, gate_end));
	float gravel = step(1.5, town_level) * (1.0 - approach);
	float age = (town_level - 1.0) * 0.25;
	float disturbance = 0.51 * weathering.g + 0.49 * grain.r;
	float pressure = smoothstep(0.23, 0.69, disturbance);
	float fray = dot(grain.gb - 0.5, vec2(0.46, 0.62)) + 0.23 * (weathering.r - 0.5);
	float across = w.r + 0.085 * (grain.g - 0.5);
	float groove = abs(across - mix(0.69, 0.74, avenue) - 0.063 * approach);
	float rut = 1.0 - smoothstep(0.017, 0.109 + 0.18 * footprint, groove);
	rut *= (0.54 + 0.46 * grain.r) * mix(0.43, 1.0, avenue);
	float lip = (1.0 - smoothstep(0.0, 0.065, abs(groove - 0.12))) * (1.0 - smoothstep(0.06, 0.2, footprint));
	float cart = smoothstep(0.38, 0.87, across + 0.165 * avenue + fray + 0.025 * age);
	float foot = smoothstep(0.25, 0.89, w.g + fray);
	float ridge = smoothstep(0.78, 0.96, across) * (1.0 - foot);
	cart *= mix(0.35 + 0.65 * pressure, 1.0, avenue);
	cart *= 1.0 - ridge * (0.17 + 0.34 * weathering.r) * (1.0 - 0.55 * age);
	float trodden = max(cart, foot * (0.53 + 0.47 * pressure));

	// Trampled grass between the porch and the work yard. The square
	// starts rounded, with courses of setts spreading as the hall grows.
	vec2 delta = abs(p - square.xy);
	vec2 corner = max(vec2(0.0), delta - square.zw + vec2(1.9));
	float plaza = step(0.01, square.z) * smoothstep(-0.96, 1.33, 1.9 - length(corner) + 2.0 * fray);
	// Flatten grass beyond the working face of a shed, leaving clumps of
	// turf where the loam is still damp. Do not outline the plot itself.
	float yard = smoothstep(0.055, 0.72, use_map.r + fray * 1.17) * smoothstep(0.03, 0.28, use_map.r);
	float floor_wear = yard * (0.36 + pressure * 0.54);
	float apron = m.g * m.b * max(foot, yard * age);
	float paving = max(plaza * (0.32 + 0.56 * age), apron * 0.67) * smoothstep(0.16, 0.69, grain.r + 0.31 * fines.g);
	float ash = smoothstep(0.06, 0.76, w.b + 0.45 * fray);
	float chips = smoothstep(0.06, 0.83, w.a + 0.48 * fray);
	float working = max(chips, ash);
	float bare = max(max(trodden, plaza), max(working, floor_wear));
	bare *= max(plaza, smoothstep(0.15, 0.39, reach));
	float verge = 4.0 * bare * (1.0 - bare);
	float straw = max(verge, max(ridge, yard));
	grass *= mix(vec3(1.0), vec3(1.42, 0.87, 0.68), straw);

	vec2 dirt_uv = (p + 0.29 * bend) / 4.3;
	vec2 rock_uv = p * 0.41;
	vec3 soil = texture(earth_tex, dirt_uv).rgb;
	vec3 rock = texture(stone_tex, rock_uv).rgb;
	vec3 earth = soil * vec3(1.32, 1.12, 1.07) * (0.69 + 0.55 * grain.r);
	// Pale fines and crushed stone enter the main streets from level II.
	// Their shoulders and the paths through a yard retain some warm loam.
	float bed = gravel * max(max(smoothstep(0.11, 0.82, cart) * (0.76 + avenue * 0.24), 0.46 * foot), plaza);
	vec3 grit = rock * vec3(0.66, 0.63, 0.57) * (0.36 + 0.75 * grain.b + 0.41 * fines.b);
	earth = mix(earth, grit, bed * (0.94 - 0.36 * age));
	earth *= 1.0 + (0.52 + 0.23 * age) * rut - 0.18 * lip - 0.11 * ridge - 0.11 * floor_wear;
	earth *= mix(vec3(1.0), vec3(0.38, 0.42, 0.46), ash * (0.44 + 0.56 * fines.b));
	// Coarse fragments stand out in the crushed rock. Vary size, colour
	// and location per cell. Their contrast fades before they are subpixel.
	vec2 chip_grid = p * 3.1;
	vec3 h = fract(floor(chip_grid).xyx * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yzx + 33.33);
	h = fract((h.xxy + h.yzz) * h.zyx);
	vec2 offset = fract(chip_grid) - (0.22 + 0.56 * h.xy);
	float depth = length(offset * vec2(1.0, 1.31));
	float cluster = 1.0 - smoothstep(0.08, 0.26 + footprint * 0.64, depth);
	float fleck = cluster * (1.0 - smoothstep(0.14, 0.34, footprint)) * (0.3 + 0.7 * h.z);
	float pebbles = clamp(fines.a * (verge * 0.74 + chips + bed * 0.66)
		+ grain.a * (chips + 0.54 * bed)
		+ fleck * (chips * 0.74 + bed * (1.46 - 0.87 * age) + yard * step(0.76, h.z) * 0.77), 0.0, 1.0);
	earth = mix(earth, rock * vec3(1.61, 1.46, 1.32), pebbles);

	// Weathered, slightly irregular courses. Filter subpixel bevels into the
	// average stone colour so a distant street cannot develop a moire pattern.
	vec2 size = vec2(0.44, 0.29);
	vec2 s = (p + (grain.gb - 0.5) * 0.047) / size;
	s.x += mod(floor(s.y), 2.0) * 0.5;
	vec2 f = fract(s);
	vec2 gap = min(f, 1.0 - f) * size;
	float resolved = 1.0 - smoothstep(0.038, 0.145, footprint);
	float joint = mix(0.78, smoothstep(0.006, 0.037, min(gap.x, gap.y)), resolved);
	float shade = fract(dot(floor(s), vec2(0.429, 0.747)));
	vec3 setts = rock * vec3(1.05, 0.93, 0.77) * (0.49 + 0.51 * joint) * (1.0 + (shade - 0.5) * 0.23 * resolved);
	vec3 color = mix(grass, mix(earth, setts, paving), bare);

	color = mix(color, mix(soil, rock, fines.a * 0.72) * vec3(0.58, 0.57, 0.51), bank);

	vec2 grass_n = texture(sward_normal, grass_uv).rg;
	vec2 soil_n = texture(soil_normal, dirt_uv).rg;
	vec2 stone_n = texture(stone_normal, rock_uv).rg;
	vec2 relief = mix(grass_n, mix(soil_n, stone_n, max(pebbles, paving)), bare) - 0.5;
	vec2 bevel = (f - 0.5) * step(gap, gap.yx) * (1.0 - joint) * resolved;
	vec2 slope = relief * 1.32 + bevel * paving * 0.57;
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * vec3(slope.x, 0.0, slope.y));
	float damp = smoothstep(0.52, 0.84, climate.b + (grain.g - 0.5) * 0.42) * (0.28 + bare * 0.44);
	ALBEDO = color * (0.88 + 0.24 * grain.b) * (1.0 - damp * 0.26);
	AO = (1.0 - paving * 0.35 * (1.0 - joint)) * (0.91 + 0.09 * grain.b - 0.11 * lip);
	ROUGHNESS = 0.97 - 0.18 * paving - 0.18 * damp - 0.09 * rut;
	SPECULAR = 0.21;
}
