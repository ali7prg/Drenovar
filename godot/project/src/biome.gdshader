shader_type spatial;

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

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash2(i), hash2(i + vec2(1.0, 0.0)), u.x), mix(hash2(i + vec2(0.0, 1.0)), hash2(i + vec2(1.0, 1.0)), u.x), u.y);
}

// Breaks the uniformly tiled lawn into lusher and drier patches (world space, so it never
// repeats with the texture) and takes the edge off the saturation. The patch fields are shared with detail mapping.
vec3 meadow_variation(vec3 grass_color, vec2 world, float n) {
	// Deep moss green to sun-dried olive: a darker, richer meadow than the raw texture.
	vec3 lush = vec3(0.62, 0.78, 0.60);
	vec3 dry = vec3(0.98, 0.90, 0.62);
	float patches = smoothstep(0.3, 0.75, n);
	vec3 varied = grass_color * mix(lush, dry, patches);
	// Small dark clumps break the lawn at close range.
	float clump = value_noise(world * 0.9 + 3.0);
	varied *= mix(0.86, 1.04, smoothstep(0.25, 0.8, clump));
	float luma = dot(varied, vec3(0.3, 0.59, 0.11));
	return mix(vec3(luma), varied, 0.82) * 0.80;
}

void vertex() {
	terrain_position = VERTEX;
	terrain_normal = NORMAL;
}

void fragment() {
	float exposed = 0.0;
	// Both maps tile the ground every six metres. Reuse the meadow fields to
	// bend the pattern gently. Keep colour, normal and roughness registered
	// across material transitions and tile boundaries.
	vec2 world = terrain_position.xz;
	float broad = value_noise(world * 0.035);
	float local = value_noise(world * 0.12 + 17.0);
	vec2 bend = vec2(2.40, 1.60) * (broad - 0.5) + vec2(0.68, -1.02) * (local - 0.5);
	vec2 detail_uv = UV + bend / 6.0;
	vec3 land = meadow_variation(texture(grass, detail_uv).rgb, world, broad * 0.65 + local * 0.35);
	if (settlement) {
		land = mix(land, texture(earth, detail_uv).rgb, UV2.x);
		land = mix(land, texture(rock, detail_uv).rgb, UV2.y);
	} else {
		vec3 axis = pow(abs(normalize(terrain_normal)), vec3(4.0));
		axis /= max(0.001, axis.x + axis.y + axis.z);
		vec3 rock_position = terrain_position + vec3(bend.x, 0.0, bend.y);
		vec3 stone = texture(rock, rock_position.yz / 5.0).rgb * axis.x
			+ texture(rock, rock_position.xz / 5.0).rgb * axis.y
			+ texture(rock, rock_position.xy / 5.0).rgb * axis.z;
		vec3 tint = vec3(0.96 + 0.045 * sin(terrain_position.x * 0.19 + sin(terrain_position.z * 0.11)), 0.985, 0.96);
		land = mix(land * tint, texture(earth, detail_uv * 0.85).rgb, UV2.x * 0.8);
		// Steep slopes show bare rock instead of stretched grass.
		// Geometric slope from screen derivatives: smooth vertex normals hide the river cliffs.
		vec3 facet = normalize(cross(dFdx(terrain_position), dFdy(terrain_position)));
		float steep = smoothstep(0.45, 0.72, 1.0 - abs(facet.y));
		exposed = max(UV2.y, steep);
		land = mix(land, stone * vec3(0.78, 0.8, 0.82), exposed);
		// Keep the triplanar surface visible on the summits. Snow collects
		// on ledges and breaks up along the existing rock grain.
		float grain = dot(stone, vec3(0.3, 0.59, 0.11));
		float snow = smoothstep(24.5, 29.5, terrain_position.y + 2.5 * (grain - 0.35));
		snow *= smoothstep(0.28, 0.84, abs(terrain_normal.y));
		land = mix(land, vec3(0.79, 0.82, 0.8) * (0.85 + 0.35 * grain), snow);
		exposed = max(exposed, snow);
	}
	ALBEDO = land * COLOR.rgb;
	NORMAL_MAP = texture(normal_texture, detail_uv).rgb;
	NORMAL_MAP_DEPTH = settlement ? 0.51 : mix(0.24, 0.04, exposed);
	ROUGHNESS = mix(texture(roughness_texture, detail_uv).r, 0.86, exposed);
	if (settlement) {
		vec3 detail = mix(NORMAL_MAP * 2.0 - 1.0, texture(soil_normal, detail_uv).rgb * 2.0 - 1.0, UV2.x);
		detail = mix(detail, texture(stone_normal, detail_uv).rgb * 2.0 - 1.0, UV2.y);
		NORMAL_MAP = normalize(detail) * 0.5 + 0.5;
		ROUGHNESS = mix(ROUGHNESS, texture(soil_roughness, detail_uv).r, UV2.x);
		ROUGHNESS = mix(ROUGHNESS, texture(stone_roughness, detail_uv).r, UV2.y);
	}
}
