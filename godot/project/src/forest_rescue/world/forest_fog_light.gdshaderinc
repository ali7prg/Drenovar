// Shared by the terrain shell and the fragments of a crown above it.
// Sampling the same advected field on the same world ray avoids a flat
// silhouette wherever the depth test passes from one material to another.
uniform sampler3D noise3d : filter_linear, repeat_enable;
uniform sampler2D dome_tex : filter_linear_mipmap, repeat_enable;
uniform float churn_speed = 0.02;        // puff breathing (3D-noise depths / s); 0 = reduced motion
uniform int quality = 1;                 // 1 full, 0 light (a PC on «light»): no breathing tap, one puff scale
uniform vec3 lit_color : source_color = vec3(0.610, 0.637, 0.655);
uniform vec3 body_color : source_color = vec3(0.420, 0.474, 0.517);
uniform vec3 shade_color : source_color = vec3(0.318, 0.373, 0.418);
uniform vec3 hollow_color : source_color = vec3(0.243, 0.302, 0.360);
uniform vec3 silver_color : source_color = vec3(0.493, 0.526, 0.554);

// Project sunlight through an opening above the western ridge. Parallel
// lines in the plane perpendicular to the sun keep their bearing when
// the player pans and zooms. Moving water droplets modulate the shafts.
vec3 scattered_sun(sampler2D field, vec2 q, vec3 l, vec3 view_ray, float vapor, float drift, vec3 cold) {
	vec3 v = normalize(view_ray);
	vec3 side = normalize(cross(v, l));
	vec3 along = cross(side, v);
	float distance_up = dot(q, along.xz);
	float crosswind = dot(q - vec2(-109.0, 0.0), side.xz);
	float shaft_width = abs(crosswind);
	float light = smoothstep(24.0, 112.0, distance_up) * (1.0 - smoothstep(5.0, 79.0, shaft_width));
	light *= 1.0 - smoothstep(120.0, 200.0, distance_up);
	if (light < 0.001) return cold;
	vec2 path = vec2(crosswind / 39.5, distance_up / 560.0 - drift * 0.003);
	vec2 streak = textureLod(field, path + vec2(0.24, 0.85), 1.34).rg;
	float rays = smoothstep(0.385, 0.66, 0.44 * streak.x + 0.56 * streak.y);
	rays *= light * smoothstep(54.0, 104.0, distance_up) * (1.0 - smoothstep(4.0, 24.0, shaft_width));
	// Small hollows between the sunlit banks remain cool. Water droplets
	// in the denser curls are much brighter where they catch direct light.
	vec3 warm = cold * vec3(1.58, 1.13, 0.85) + vec3(0.270, 0.165, 0.096) * smoothstep(0.15, 0.70, vapor);
	return mix(cold, warm, light) + vec3(0.59, 0.361, 0.155) * rays;
}

// A displaced soft density field. Heights along the sunlight give
// self-shading without a screen-space derivative or a stack of quads.
vec3 cloud_light(sampler2D field, vec2 q, vec2 wind_dir, vec2 drift, float churn,
		float density, float close, vec3 l, vec3 view_ray) {
	vec4 base = textureLod(field, (q - drift * 0.44) / 154.0 + vec2(0.37, 0.33), 1.5);
	vec2 warped = q - drift * 0.82 + (base.rg - 0.5) * 9.0;
	vec2 along = normalize(wind_dir);
	vec2 across = vec2(-along.y, along.x);
	vec2 uv = vec2(dot(warped, along), dot(warped, across)) / vec2(113.0, 62.0);
	vec2 step_sun = vec2(dot(l.xz, along), dot(l.xz, across)) * vec2(0.062, 0.112);
	float billow_lod = mix(2.05, 1.53, close);
	vec4 billow = textureLod(field, uv, billow_lod);
	vec4 flank = textureLod(field, uv + step_sun, billow_lod);
	float shadow = dot(flank.rg - billow.rg, vec2(0.65, 0.35));
	float rolls = textureLod(dome_tex, (warped - drift * 0.16) / 105.0, 2.0).r;
	vec4 folds = textureLod(field, (q - drift * 1.27) / 48.0 + (base.gr - 0.5) * 0.19, mix(2.4, 1.3, close));
	float ripple = 0.0;
	if (quality > 0) {
		ripple = textureLod(noise3d, vec3((warped + drift * 0.22) / 49.0, churn), 0.0).r - 0.5;
		float fine = textureLod(field, (warped - drift * 0.46) / 19.0, mix(1.8, 0.9, close)).a;
		ripple += (fine - 0.5) * (0.38 + 0.37 * close);
	}
	float vapor = 0.24 * base.r + 0.35 * billow.r + 0.15 * billow.g + 0.15 * folds.g
		+ 0.11 * rolls + (0.095 + 0.020 * close) * ripple - 0.142 * shadow;
	vec3 low = mix(hollow_color, shade_color, smoothstep(0.08, 0.43, vapor));
	vec3 col = mix(low, body_color, smoothstep(0.26, 0.57, vapor));
	col = mix(col, lit_color, smoothstep(0.47, 0.82, vapor));
	col = mix(body_color, col, smoothstep(0.05, 0.72, density));
	return scattered_sun(field, q, l, view_ray, vapor, length(drift), col);
}


// The thin fringe scatters more light than the body of the cloud.
vec3 cloud_fringe(vec3 col, float density, float wisp, float rim) {
	float thin = 1.0 - smoothstep(0.2, 0.94, density);
	return mix(col, silver_color, clamp(thin * (0.34 + 0.18 * wisp) + rim * 0.3, 0.0, 1.0));
}
