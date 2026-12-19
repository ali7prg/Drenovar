shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back;

// UV.x follows the bend of the existing atlas strip in metres from its
// centre. Both wheels share the same wander, including on the bridge ramps.
uniform sampler2D path_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D path_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D path_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 tint = vec3(1.11, 1.00, 1.02);
uniform vec3 grass_edge : source_color = vec3(0.41, 0.41, 0.21);
uniform float uv_scale = 0.35;

varying vec3 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = world.xz * uv_scale;
	vec3 soil = texture(path_albedo, uv).rgb * tint * COLOR.rgb;
	vec4 n = texture(noise_tex, world.xz / 5.5);
	vec4 weather = texture(noise_tex, world.xz / 28.9);
	vec4 fine = texture(noise_tex, world.xz / 2.3);
	float wander = 0.46 * (weather.r - 0.5) + 0.19 * (n.r - 0.5) + 0.07 * (fine.g - 0.5);
	// Where carts leave the trail the two marks dwindle into one trampled
	// footpath. Vary loss of detail on each side at a different scale.
	float track = UV.x + wander;
	float across = abs(track);
	float twin = smoothstep(0.24, 0.51, weather.g);
	float groove = abs(across - (0.07 + 0.41 * twin));
	float footprint = fwidth(UV.x);
	float rut = 1.0 - smoothstep(0.042, 0.196 + 0.29 * footprint, groove);
	rut *= smoothstep(0.09, 0.55, mix(weather.a, n.a, smoothstep(-0.26, 0.26, track)));
	float centre = 1.0 - smoothstep(0.11, 0.64, across);
	float edge = min(COLOR.a, 1.29 - (1.25 - 0.79 * twin) * across)
		+ (n.g - 0.5) * 0.74 + (fine.b - 0.5) * 0.66;
	float shoulder = 1.0 - smoothstep(0.15, 1.04, edge + (fine.g - 0.5) * 0.45);
	float grassy = max(shoulder * 0.8, centre * twin * 0.26);
	float damp = smoothstep(0.55, 0.84, n.a) * (1.0 - grassy);
	soil *= (0.59 + 0.35 * fine.r + 0.37 * fine.a + 0.96 * rut + 0.13 * centre) * (1.0 - 0.21 * damp);
	soil = mix(soil, vec3(0.42, 0.37, 0.29), smoothstep(0.62, 0.84, fine.b));
	vec3 grass = grass_edge * (0.59 + 0.46 * n.b);
	ALBEDO = mix(soil, grass, grassy);
	vec2 slope = texture(path_normal, uv).rg * 2.0 - 1.0;
	NORMAL = normalize(NORMAL + mat3(VIEW_MATRIX) * vec3(slope.x, 0.0, slope.y) * 0.74);
	AO = 0.81 + 0.19 * n.b;
	ROUGHNESS = max(0.53, texture(path_roughness, uv).r - 0.16 * damp - 0.09 * rut);
	SPECULAR = 0.22;
	ALPHA = smoothstep(0.13, 0.87, edge) * smoothstep(0.0, 0.37, COLOR.a) * (0.98 - grassy * 0.29);
}
