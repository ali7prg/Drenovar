#include "res://src/sward.gdshaderinc"

uniform sampler2D grass : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D earth : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_texture : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D soil_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D soil_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_roughness : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool settlement = false;

varying vec3 terrain_position;
varying vec3 terrain_normal;

// Packed noise is sampled in metres. The same field crosses tile boundaries
// and extends into the adventure layer. No procedural sine hashes per pixel.
uniform sampler2D weather : filter_linear_mipmap, repeat_enable;

// Breaks the uniformly tiled lawn into lusher and drier patches (world space, so it never
// repeats with the texture) and takes the edge off the saturation. The patch fields are shared with detail mapping.
vec3 meadow_variation(vec3 grass_color, float clump, float n) {
	// Deep moss green to sun-dried olive: a darker, richer meadow than the raw texture.
	vec3 lush = vec3(0.62, 0.78, 0.60);
	vec3 dry = vec3(0.98, 0.90, 0.62);
	float patches = smoothstep(0.3, 0.75, n);
	vec3 varied = grass_color * mix(lush, dry, patches);
	// Small dark clumps break the lawn at close range.

	varied *= mix(0.86, 1.04, smoothstep(0.25, 0.8, clump));
	float luma = dot(varied, vec3(0.3, 0.59, 0.11));
	// Keep the meadow below the brightness of the worn limestone on Mobile.
#if CURRENT_RENDERER == RENDERER_MOBILE
	return mix(vec3(luma), varied, 0.82) * 0.72;
#else
	return mix(vec3(luma), varied, 0.82) * 0.80;
#endif
}

void vertex() {
	terrain_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	terrain_normal = NORMAL;
}

void fragment() {
	float exposed = 0.0;
	// Both maps tile the ground every six metres. Reuse the meadow fields to
	// bend the pattern gently. Keep colour, normal and roughness registered
	// across material transitions and tile boundaries.
	vec2 world = terrain_position.xz;
	vec4 climate = texture(weather, world / 117.0);
	vec4 grain = texture(weather, world / 8.73);
	float broad = climate.r;
	float local = climate.g;
	vec2 bend = vec2(2.40, 1.60) * (broad - 0.5) + vec2(0.68, -1.02) * (local - 0.5);
	vec2 detail_uv = (settlement ? world / 6.0 : UV) + bend / 6.0;
	vec3 tuft = texture(grass, detail_uv).rgb;
	vec3 land;
	float dirt = clamp(UV2.x + (grain.g - 0.5) * UV2.x * (1.0 - UV2.x) * 2.0, 0.0, 1.0);
	float stone_weight = UV2.y;
	// The original terrain GLBs carry baked loam on the building plateau
	// (up to 48% dirt). New streets and yards supply that wear themselves.
	// Taper out on the banks and slopes. Keep rock and soil in the valley.
	float yard = 0.0;
	if (settlement) {
		vec2 cell = abs(world + vec2(4.0, 0.0));
		yard = (1.0 - smoothstep(49.0, 63.0, max(cell.x, cell.y)))
			* smoothstep(1.25, 3.7, terrain_position.y) * smoothstep(0.84, 0.98, terrain_normal.y);
		dirt *= 1.0 - yard;
		stone_weight *= 1.0 - yard;
	}
	vec3 earth_tex = texture(earth, detail_uv).rgb;
	float bank = 0.0;
	if (settlement) {
		vec2 footprint = fwidth(world);
		land = sward(tuft, climate, grain, world, max(footprint.x, footprint.y));
		land = mix(land, earth_tex, dirt);
		land = mix(land, texture(rock, detail_uv).rgb, stone_weight);
		// The gorge is steeper than the painted bank. Project ledges down
		// both vertical planes so the texture keeps its size on a cliff.
		vec3 dp = dFdx(terrain_position);
		vec3 dq = dFdy(terrain_position);
		vec3 face = abs(normalize(cross(dp, dq)));
		vec3 slopes = abs(normalize(terrain_normal));
		// The river flows at -1.35 m. On its low slopes the grass gives
		// way to exposed rock well below the level of the bridge deck.
		float height = terrain_position.y + 1.35 + (grain.g - 0.5) * 0.51;
		float waterside = 1.0 - smoothstep(1.70, 3.70, height);
		float incline = mix(slopes.y, face.y, 0.56) + (grain.g - 0.5) * 0.13;
		float cut = 1.0 - smoothstep(0.34, 0.79, incline);
		bank = max(cut, waterside * (1.0 - smoothstep(0.66, 0.94, incline))) * (1.0 - yard);
		if (bank > 0.001) {
			vec2 weights = slopes.xz * slopes.xz + 0.15 * face.xz;
			weights /= max(0.001, weights.x + weights.y);
			vec3 p = (terrain_position + vec3(bend.x, 0.35 * local, bend.y)) / 4.7;
			vec3 shelf = textureGrad(rock, p.zy, dp.zy / 4.7, dq.zy / 4.7).rgb * weights.x
					+ textureGrad(rock, p.xy, dp.xy / 4.7, dq.xy / 4.7).rgb * weights.y;
			// Wavy beds of dark stone exposed by the current. The wet toe
			// keeps the original vertex tint of the waterline.
			float bedding = fract(terrain_position.y * 0.64 + 1.32 * broad + 0.42 * grain.g + shelf.g * 0.63);
			float cleft = 1.0 - smoothstep(0.01, 0.11 + 0.08 * local, min(bedding, 1.0 - bedding));
			shelf *= (0.79 + 0.47 * grain.r) * (1.0 - 0.37 * cleft + 0.11 * bedding);
			float wet_toe = 1.0 - smoothstep(0.24, 0.99, height + (shelf.r - 0.25) * 0.54);
			shelf *= mix(vec3(0.72, 0.76, 0.80), vec3(0.31, 0.40, 0.43), wet_toe);
			land = mix(land, shelf, bank);
			stone_weight = max(stone_weight, bank);
		}
	} else {
		land = meadow_variation(tuft, grain.r, broad * 0.65 + local * 0.35);
		vec3 axis = terrain_normal * terrain_normal;
		axis *= axis;
		axis /= max(0.001, axis.x + axis.y + axis.z);
		vec3 rock_position = terrain_position + vec3(bend.x, 0.0, bend.y);
		vec3 stone = texture(rock, rock_position.yz / 5.0).rgb * axis.x
			+ texture(rock, rock_position.xz / 5.0).rgb * axis.y
			+ texture(rock, rock_position.xy / 5.0).rgb * axis.z;
		vec3 tint = vec3(0.96 + 0.045 * sin(terrain_position.x * 0.19 + sin(terrain_position.z * 0.11)), 0.985, 0.96);
		land = mix(land * tint, earth_tex, dirt * 0.8);
		// Steep slopes show bare rock instead of stretched grass.
		// Geometric slope from screen derivatives: smooth vertex normals hide the river cliffs.
		vec3 facet = normalize(cross(dFdx(terrain_position), dFdy(terrain_position)));
		float steep = smoothstep(0.45, 0.72, 1.0 - abs(facet.y));
		exposed = max(UV2.y, steep);
		stone_weight = exposed;
		float bedding = sin(terrain_position.y * 2.1 + 2.5 * climate.g + grain.g);
		stone *= 0.86 + 0.22 * grain.g + 0.075 * bedding;
		land = mix(land, stone * vec3(0.79, 0.8, 0.84), exposed);
		// Keep the triplanar surface visible on the summits. Snow collects
		// on ledges and breaks up along the existing rock grain.
		float rock_luminance = dot(stone, vec3(0.3, 0.59, 0.11));
		float snow = smoothstep(24.5, 29.5, terrain_position.y + 2.5 * (rock_luminance - 0.35));
		snow *= smoothstep(0.28, 0.84, abs(terrain_normal.y));
		land = mix(land, vec3(0.79, 0.82, 0.8) * (0.85 + 0.35 * rock_luminance), snow);
		exposed = max(exposed, snow);
	}
	vec3 colour = land * mix(COLOR.rgb, vec3(1.0), yard);
#ifdef ADVENTURE
	float extent = max(abs(world.x), abs(world.y));
	float ring = smoothstep(56.5, 59.0, extent) * (1.0 - smoothstep(136.0, 157.0, extent));
	if (ring > 0.0) {
		colour = forest_detail(colour, tuft, world, ring, earth_tex, vec2(UV2.x, max(UV2.y, bank)), COLOR.rgb);
	}
#endif
	float damp = smoothstep(0.52, 0.84, climate.b + (grain.g - 0.5) * 0.42) * (0.28 + dirt * 0.65);
	float gravel = grain.a * max(dirt, stone_weight);
	colour *= (0.88 + 0.24 * grain.b) * (1.0 - 0.26 * damp);
	ALBEDO = mix(colour, colour.bgr * vec3(1.21, 1.14, 0.97), gravel * 0.57);
	AO = clamp(0.85 + 0.25 * grain.b - 0.1 * damp, 0.6, 1.0);
	AO_LIGHT_AFFECT = 0.25;
	// Only sample secondary layers where they can contribute. The gradient
	// is computed before the varying branches to keep mip selection valid.
	vec2 dx = dFdx(detail_uv);
	vec2 dy = dFdy(detail_uv);
	vec2 n = texture(normal_texture, detail_uv).rg;
	vec2 ar = texture(roughness_texture, detail_uv).rg;
	if (dirt > 0.001) {
		n = mix(n, textureGrad(soil_normal, detail_uv, dx, dy).rg, dirt);
		ar = mix(ar, textureGrad(soil_roughness, detail_uv, dx, dy).rg, dirt);
	}
	if (stone_weight > 0.001) {
		n = mix(n, textureGrad(stone_normal, detail_uv, dx, dy).rg, stone_weight);
		ar = mix(ar, vec2(1.0, textureGrad(stone_roughness, detail_uv, dx, dy).r), stone_weight);
	}
	NORMAL_MAP = vec3(n, 1.0);
	NORMAL_MAP_DEPTH = (settlement ? 0.66 : 0.48) + 0.18 * stone_weight - 0.46 * bank;
	AO *= ar.r;
	ROUGHNESS = clamp(ar.g - 0.25 * damp + (grain.b - 0.5) * 0.11, 0.38, 1.0);
}
