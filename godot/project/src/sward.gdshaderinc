// The raised town surface and the terrain sample exactly the same meadow in
// metres. Use the grass colour map itself for the fine blades and dry patches.
vec3 sward(vec3 grass_tex, vec4 climate, vec4 patches, vec2 p, float footprint) {
	float moisture = climate.r * 0.58 + climate.g * 0.25 + patches.r * 0.17;
	float hay = smoothstep(0.355, 0.69, moisture + 0.16 * (patches.g - 0.5));
	vec3 moss = vec3(0.74, 0.69, 0.54);
	vec3 straw = vec3(1.85, 1.02, 0.77);
	vec3 turf = grass_tex * mix(moss, straw, hay);
	float lightness = dot(turf, vec3(0.30, 0.59, 0.11));
	turf = mix(turf, vec3(lightness), 0.074);
	// Cooler hollows, sunny tufts and the occasional dry straw.
	float tuft = smoothstep(0.39, 0.63, 0.67 * patches.b + 0.33 * patches.r);
	turf *= 0.52 + patches.r * 0.26 + patches.b * 0.34 + 0.29 * tuft;

	// Small clusters on sunny ground, distributed independently of the six
	// metre tile. Fade subpixel flowers to avoid scintillation on camera moves.
	vec2 grid = p * 2.03;
	vec3 h = fract(floor(grid).xyx * vec3(0.1031, 0.1030, 0.0973));
	h += dot(h, h.yzx + 33.33);
	h = fract((h.xxy + h.yzz) * h.zyx);
	vec2 delta = fract(grid) - (0.2 + 0.6 * h.xy);
	float dist = length(delta) * 0.493;
	float flowers = smoothstep(0.455, 0.685, patches.r) * smoothstep(0.32, 0.595, patches.g);
	// Broaden the reconstruction filter on a distant meadow. Drop the
	// peak in proportion so a petal fades into the grass, not a white dot.
	float pixel = smoothstep(0.105, 0.29, footprint);
	float fleck = 1.0 - smoothstep(0.025, 0.093 + min(footprint, 0.27) * 0.39, dist);
	float focus = mix(1.0, 0.36, pixel) * (1.0 - smoothstep(0.32, 0.54, footprint));
	vec3 bloom = mix(vec3(0.64, 0.43, 0.06), vec3(0.71, 0.69, 0.54), step(0.43, h.x));
	return mix(turf, bloom, fleck * focus * step(h.z, flowers * 0.66));
}
