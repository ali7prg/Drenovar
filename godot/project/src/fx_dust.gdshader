shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

// Dust puff at the feet: a soft, lumpy cloud that swells and thins. Camera-facing.
uniform vec4 tint : source_color = vec4(0.72, 0.62, 0.46, 0.55);
uniform float progress = 0.0;
uniform float size = 1.4;
uniform float seed = 0.0;
// Stone chips thrown out of the cloud (build 1035: Kamneklyk's tusks and stomp), 0 = plain dust.
uniform float chips = 0.0;

void vertex() {
	VERTEX.xy *= size * vec2(1.6, 0.9);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float a = atan(p.y, p.x);
	// Lumpy outline: a few lobes turned by the seed.
	float lobes = 0.82 + 0.12 * sin(a * 3.0 + seed * 6.28) + 0.08 * sin(a * 5.0 - seed * 4.1);
	float r = length(p) / lobes;
	float cloud = 1.0 - smoothstep(0.35, 1.0, r);
	float thin = (1.0 - progress) * smoothstep(0.0, 0.15, progress);
	vec3 colour = tint.rgb * (0.85 + 0.15 * (1.0 - r));
	float alpha = tint.a * cloud * thin;
	if (chips > 0.0) {
		float stones = 0.0;
		for (int i = 0; i < 8; i++) {
			float fi = float(i);
			float h1 = fract(sin(fi * 12.9898 + seed * 78.233) * 43758.5453);
			float h2 = fract(sin(fi * 39.3468 + seed * 11.135) * 24634.6345);
			vec2 velocity = vec2((h1 - 0.5) * 1.6, 0.9 + h2 * 0.9);
			vec2 at = vec2(0.0, -0.35) + velocity * progress - vec2(0.0, 2.1 * progress * progress);
			vec2 d = abs(p - at) * vec2(1.0, 1.75);
			stones = max(stones, 1.0 - smoothstep(0.035, 0.055, max(d.x + d.y * 0.6, d.y)));
		}
		stones *= chips * (1.0 - smoothstep(0.7, 1.0, progress));
		colour = mix(colour, vec3(0.28, 0.25, 0.22), stones);
		alpha = max(alpha, stones);
	}
	ALBEDO = colour;
	ALPHA = alpha;
}
