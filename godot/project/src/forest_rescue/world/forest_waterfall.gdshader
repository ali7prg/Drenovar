shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled, cull_disabled;

// Both cascades carry travel time, not height, down each sheet.
// Negative time is the approach from the rocky spring to the upper lip.
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 water_color : source_color = vec3(0.13, 0.34, 0.36);
uniform vec3 streak_color : source_color = vec3(0.86, 0.936, 0.942);
uniform vec3 foam_color : source_color = vec3(0.91, 0.96, 0.97);
uniform float width_m = 2.4;
uniform float height_m = 5.0;
uniform float seed = 0.0;
uniform bool outlet = false;
varying float travel;
varying float falling;

void vertex() {
	float lip = outlet ? 0.25 : 0.0;
	float flight = (UV.y - lip) / (1.0 - lip);
	falling = max(0.0, flight);
	float seconds = sqrt(2.0 * height_m / 9.81);
	travel = (outlet && flight < 0.0 ? flight * 2.3 : flight * seconds) - TIME;
	// Thin threads flutter in the air. Keep the approach, crest and
	// impact attached to their surfaces, including the lower outlet.
	float loose = smoothstep(0.1, 0.63, falling) * (1.0 - smoothstep(0.83, 1.0, falling));
	float gust = sin(7.5 * travel + seed * 24.0 + 3.5 * UV.x);
	float flutter = sin(16.0 * travel + seed * 2.0 + 8.5 * UV.x);
	VERTEX.xz += loose * vec2(0.06 * gust, 0.035 * flutter + 0.029 * gust);
}

void fragment() {
	float fall = falling * falling;
	float k = UV.x * width_m + seed;
	// Permanent grooves define the channels. The narrow streaks and air
	// pockets travel at the speed of the water, not of the wind.
	float groove = texture(noise_tex, vec2(k / 2.68, 0.27 + seed + 0.049 * UV.y)).r;
	k += (groove - 0.5) * 0.29 * fall + (seed - 0.4) * UV.y * 0.25;
	float sheet = texture(noise_tex, vec2(k / 3.25 + 0.06 * groove, travel * 0.41)).r;
	float thread = texture(noise_tex, vec2(k / 1.19 + seed, travel * 0.55)).r;
	float spray = texture(noise_tex, vec2(k / 1.84, travel * 1.04)).r;
	float pocket = smoothstep(0.29, 0.74, groove * 0.56 + sheet * 0.44);
	float streak = smoothstep(0.30, 0.73, sheet * 0.34 + thread * 0.37 + groove * 0.29);
	float foot = smoothstep(0.53, 1.0, fall);
	float lip = smoothstep(-0.09, 0.37, UV.y - (outlet ? 0.25 : 0.0));
	float crest = 1.0 - smoothstep(0.015, 0.14, abs(UV.y - (outlet ? 0.25 : 0.0)));
	float curl = smoothstep(0.55, 0.77, spray * 0.67 + thread * 0.33);
	float veil = (0.04 + 0.89 * streak) * (0.26 + 0.74 * lip);
	veil += (0.35 * crest + 0.18 * lip + 0.32 * (1.0 - lip)) * curl + 0.12 * fall;
	vec3 col = mix(water_color, streak_color, min(1.0, veil));
	col = mix(col, foam_color, foot * (0.21 + 0.65 * spray));
	float edge = COLOR.a + (thread - 0.5) * 0.61 * lip - 0.09 * fall;
	float side = smoothstep(0.015, 0.56, edge);
	float air = (0.39 + 0.51 * streak + 0.06 * spray) * (0.55 + 0.45 * pocket);
	float alpha = mix(0.85, air, lip);
	if (outlet) {
		alpha = mix(alpha, 0.91, 0.42);
		col = mix(col, streak_color, 0.10 + 0.11 * pocket);
	}
	alpha = mix(alpha, 0.62 + 0.31 * spray, foot);
	if (outlet) {
		// Near the plunge the backing changes abruptly from a dark rock
		// to bright whitewater. Air trapped in the lowermost sheet masks
		// that edge without hiding the moving threads on the way down.
		float air_mix = smoothstep(0.28, 0.69, fall + 0.23 * (spray - 0.5));
		alpha = mix(alpha, 0.984, air_mix);
		col = mix(col, foam_color, air_mix * (0.12 + 0.30 * curl));
	}
	ALBEDO = col;
	// The last spray dissolves into the foam at staggered heights.
	float foot_edge = 1.0 - 0.81 * smoothstep(0.937, 1.013, falling + 0.069 * (spray - 0.48));
	ALPHA = foot_edge * alpha * side * smoothstep(outlet ? 0.0 : -0.87, outlet ? 0.09 : -0.76, UV.y);
}
