// Top and width of the shipped evergreen, oak and leafy atlas frames.
// Leave at least twelve transparent texels for filtering at all four yaws.
vec2 crown_frame(float species) {
	return species < 0.5 ? vec2(0.19, 0.62) : (species < 1.5 ? vec2(0.17, 0.93) : vec2(0.04, 0.47));
}

// The same post-light response for the live meshes, their whole-tree fade,
// and the linear painted atlas. Species indices follow OwnerTrees.NAMES.
// Tint is a function of the trunk, never of the camera or a culling tile.
vec3 crown_tint(vec2 root, float species) {
	float seed = fract(dot(root, vec2(0.7548777, 0.5698403)));
	float grove = 0.5 + 0.25 * (sin(dot(root, vec2(0.115, -0.072))) + sin(dot(root, vec2(0.157, 0.21))));
	float warmth = mix(grove, seed, 0.38);
	vec3 cool = species < 0.5 ? vec3(0.65, 0.79, 0.90) : vec3(0.81, 0.91, 0.99);
	vec3 warm = species < 0.5 ? vec3(1.22, 1.01, 0.61) : vec3(1.20, 1.07, 0.68);
	return mix(cool, warm, warmth) * (0.80 + 0.42 * seed);
}

// h and side are measured in tree heights, with side positive to screen right.
// Lift the cool undersides gently. A contrast pivot at middle grey used to
// clip the darkest branches to black and made adjacent groves change abruptly.
vec3 crown_color(vec3 painted, vec3 tint, float species, float h, float side) {
	float top = smoothstep(0.04, 0.96, h - 0.58 * side);
	vec3 light = mix(vec3(0.58, 0.67, 0.87), vec3(1.24, 1.18, 0.93), top);
	vec3 c = painted * tint * light;
	// Follow the lit tips of individual boughs in the supplied textures.
	// The dark needles in their lee stay cool, even on the upper branches.
	float sun = smoothstep(0.15, 0.96, h - 0.84 * side);
	if (species < 0.5) {
		float needles = smoothstep(0.042, 0.116, painted.g);
		c *= mix(vec3(0.82, 0.81, 0.83), vec3(1.0), needles);
		c += vec3(0.175, 0.146, 0.044) * tint * needles * sun;
	} else {
		float leaves = smoothstep(0.104, 0.23, painted.g);
		c += vec3(0.133, 0.115, 0.034) * tint * leaves * sun;
	}
	if (species > 1.5) {
		// On the narrow deciduous model, isolate brown bark from green leaves.
		// Retain its dark fissures under a pale birch-like outer layer.
		float bark = 1.0 - smoothstep(0.025, 0.19, (painted.g - painted.r) / max(painted.r, 0.015));
		bark *= (1.0 - smoothstep(0.26, 0.60, h)) * (1.0 - smoothstep(0.044, 0.16, abs(side)));
		vec3 silver = vec3(1.0, 0.97, 0.86) * (0.080 + 0.45 * smoothstep(0.009, 0.050, painted.r));
		c = mix(c, silver * light, bark);
	}
	c = mix(vec3(dot(c, vec3(0.299, 0.587, 0.114))), c, 0.88);
	c += vec3(0.004, 0.005, 0.007) * (1.0 - smoothstep(0.0, 0.12, c.g));
#if CURRENT_RENDERER == RENDERER_MOBILE
	// Mobile uses a lower scene exposure and stronger contrast. Keep the
	// fine branches readable under the canopy without lighting the whole tree.
	c += vec3(0.009, 0.011, 0.013) * (1.0 - smoothstep(0.0, 0.17, c.g));
#endif
	// Separate the brightest sunlit needles from the cooler layer beneath.
	// Exclude bark and pale birch stems from this highlight boost.
	float foliage = smoothstep(0.0, 0.025, painted.g - painted.r);
	float gleam = smoothstep(0.085, 0.24, c.g);
#if CURRENT_RENDERER == RENDERER_FORWARD_PLUS
	vec3 bounce = mix(vec3(0.80, 0.84, 0.93), vec3(1.45, 1.365, 1.14), gleam);
#else
	vec3 bounce = mix(vec3(0.80, 0.84, 0.93), vec3(1.24, 1.20, 1.08), gleam);
#endif
	return c * mix(vec3(1.0), bounce, foliage);
}
