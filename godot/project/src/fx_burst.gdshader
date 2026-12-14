shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A creature's contact (build 1035; round 3b after the reference wolf's hit, wolf_b t=6.33): light, one pass,
// premultiplied: the white core, the lightning and the sparks are only added; the gold rays and halo add their light
// and replace a little of what is under them with their own colour, so they stay gold to orange on bright forest
// sand too (pure addition washes them white there) and are never darker than their own colour.
// Mode 0, the hit star: a small pure white-hot core with a white bloom for its first two or three frames, a gold to
// orange halo round it, rays of uneven length and width (three or four long dominant spikes among many short ones,
// tapering to sharp bright tips) that carry the fade, orange lightning crackling round the contact and sparks
// thrown out under gravity; saturated gold (#FFD24A) to orange (#FF8A1E), tinted green for Velkor.
// `flame` 0 is an earth / wood impact: dusty rays in `tint`, no lightning or sparks.
// Mode 1: a flash with an expanding ring of rune marks; mode 2: a flash with a ring (a creature's death).
// Camera-facing quad, `size` metres across.
uniform vec4 tint : source_color = vec4(1.0, 0.62, 0.18, 1.0);
uniform float progress = 0.0;
uniform float size = 2.0;
uniform float seed = 0.0;
uniform int mode = 0;
// 1: the fire of a hit (lightning, sparks); 0: an earth / wood impact
uniform float flame = 1.0;

const float RAYS = 18.0;

void vertex() {
	VERTEX.xy *= size;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

float hash(float n) {
	return fract(sin(n * 12.9898 + seed * 78.233) * 43758.5453);
}

float segment(vec2 p, vec2 a, vec2 b) {
	vec2 ab = b - a;
	float k = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
	return length(p - a - ab * k);
}

// One ray of the star (sector `index` of RAYS): x its body, y its bright centre line, z how far along it this
// point is (0 at the core, 1 at the tip). Three or four sectors, unevenly spaced, carry the long dominant spikes.
vec3 ray(float r, float a, float index, float t) {
	float i = mod(index, RAYS);
	float rel = mod(i - floor(seed * RAYS), RAYS);
	bool dominant = rel == 0.0 || rel == 5.0 || rel == 10.0 || (rel == 14.0 && hash(91.0) > 0.4);
	float axis = (i + 0.5 + (hash(i + 3.0) - 0.5) * 0.6) / RAYS * TAU;
	float da = mod(a - axis + 3.14159265, TAU) - 3.14159265;
	float len = dominant ? mix(0.82, 1.0, hash(i + 11.0)) : mix(0.18, 0.5, hash(i + 11.0));
	len *= mix(0.55, 1.0, smoothstep(0.0, 0.1, t));
	float along = cos(da) * r / max(len, 0.001);
	float off = abs(sin(da)) * r;
	float root = dominant ? mix(0.05, 0.066, hash(i + 7.0)) : mix(0.016, 0.034, hash(i + 7.0));
	float w = root * pow(max(1.0 - along, 0.0), 0.85) + 0.0025;
	float inside = step(0.0, along) * step(along, 1.0) * step(abs(da), 1.4) * smoothstep(0.02, 0.06, r);
	float body = (1.0 - smoothstep(w * 0.3, w, off)) * inside;
	float line = (1.0 - smoothstep(0.0, max(w * 0.35, 0.003), off)) * inside;
	float strength = dominant ? 1.0 : 0.72;
	return vec3(body * strength, line * strength, along);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	if (a < 0.0) {
		a += TAU;
	}
	float t = clamp(progress, 0.0, 1.0);
	vec3 light = vec3(0.0);
	// how much of the ground under it the gold covers (premultiplied alpha)
	float cover = 0.0;
	if (mode == 0) {
		// the colours: saturated gold to orange (green-gold for Velkor's green tint), dusty tint for earth
		bool warm = tint.r >= tint.g;
		vec3 gold = warm ? vec3(1.0, 0.824, 0.29) : mix(vec3(1.0, 0.824, 0.29), tint.rgb, 0.75);
		vec3 orange = warm ? vec3(1.0, 0.541, 0.118) : tint.rgb * 0.85;
		gold = mix(tint.rgb, gold, flame);
		orange = mix(tint.rgb * 0.8, orange, flame);
		float edge = 1.0 - smoothstep(0.8, 1.0, r);
		// the white-hot core: full for the first ~10% (two or three frames of a hit), gone by ~19%
		float hot = 1.0 - smoothstep(0.1, 0.19, t);
		float core = exp(-r * r * 140.0) * hot;
		float bloom = exp(-r * r * 45.0) * (1.0 - smoothstep(0.04, 0.2, t));
		light += vec3(1.0) * core * 3.0 + vec3(1.0, 0.97, 0.88) * bloom * 0.75 * mix(0.6, 1.0, flame);
		// the halo: gold at the core turning orange outward, gone in a third of the effect
		float halo = exp(-r * 6.0) * (1.0 - smoothstep(0.05, 0.36, t)) * edge;
		light += mix(gold, orange, smoothstep(0.04, 0.3, r)) * halo * 0.75;
		cover = max(cover, halo * 0.35);
		// the rays: the sector here and both neighbours (a wide root can cross into the next sector)
		float f = a / TAU * RAYS;
		float sector = floor(f);
		float fade = 1.0 - smoothstep(0.22, 0.72, t);
		vec3 rays = vec3(0.0);
		float body = 0.0;
		for (int k = -1; k <= 1; k++) {
			vec3 one = ray(r, a, sector + float(k) + RAYS, t);
			float along = clamp(one.z, 0.0, 1.0);
			vec3 colour = mix(vec3(1.0, 0.96, 0.8), gold, smoothstep(0.0, 0.22, along));
			colour = mix(colour, orange, smoothstep(0.3, 0.85, along));
			// bright to the tip: the line stays hot all the way out
			rays = max(rays, colour * (one.x * (1.25 - 0.45 * along) + one.y * 0.9));
			body = max(body, one.x);
		}
		light += rays * fade;
		cover = max(cover, body * fade * 0.7);
		// an ember at the heart once the white core is gone, so the rays meet in light, not in a hole
		light += gold * exp(-r * r * 260.0) * (1.0 - hot) * (1.0 - smoothstep(0.2, 0.6, t)) * 1.2;
		// orange lightning crackling round the contact, re-jagged every tick, from the second frame to half its life
		float window = smoothstep(0.02, 0.06, t) * (1.0 - smoothstep(0.32, 0.52, t)) * flame;
		if (window > 0.0) {
			float tick = floor(t * 24.0);
			float bolts = 0.0;
			float cores = 0.0;
			for (int k = 0; k < 5; k++) {
				float fk = float(k);
				float centre_a = (fk + hash(fk * 13.0 + 5.0) * 0.6) / 5.0 * TAU;
				float span = 0.45 + hash(fk + 41.0) * 0.6;
				float sda = mod(a - centre_a + 3.14159265, TAU) - 3.14159265;
				float da = abs(sda);
				float on = 1.0 - smoothstep(span * 0.4, span * 0.5, da);
				// each bolt runs outward a little along its length (a broken spiral, not a ring)
				float base_r = mix(0.14, 0.4, hash(fk + 23.0)) * mix(0.85, 1.2, smoothstep(0.0, 0.5, t)) + sda * 0.09;
				float seg = a * 7.0 + fk * 3.1 + tick * 1.7;
				float i0 = floor(seg);
				float jag = mix(hash(i0 + fk * 19.0), hash(i0 + 1.0 + fk * 19.0), fract(seg)) - 0.5;
				float d = abs(r - base_r - jag * 0.08);
				float lit = step(0.3, hash(fk * 3.0 + tick * 5.0)) * on;
				bolts += (1.0 - smoothstep(0.003, 0.012, d)) * lit;
				cores += (1.0 - smoothstep(0.0, 0.004, d)) * lit;
			}
			light += (vec3(1.0, 0.5, 0.12) * min(bolts, 1.0) * 1.4 + vec3(1.0, 0.9, 0.7) * min(cores, 1.0) * 0.8) * window;
		}
		// sparks: thrown out and up, falling under gravity, drawn as streaks along their motion
		float sparks = 0.0;
		for (int i = 0; i < 10; i++) {
			float fi = float(i);
			float ang = hash(fi + 31.0) * TAU;
			float speed = mix(0.8, 1.6, hash(fi + 57.0));
			vec2 v0 = vec2(cos(ang), sin(ang) - 0.55) * speed;
			float life = mix(0.55, 0.95, hash(fi + 77.0));
			float tt = t / life;
			if (tt < 1.0) {
				vec2 now = v0 * t + vec2(0.0, 1.6) * t * t;
				float tb = max(t - 0.06, 0.0);
				vec2 before = v0 * tb + vec2(0.0, 1.6) * tb * tb;
				float d = segment(p, before * 0.85, now * 0.85);
				sparks += (1.0 - smoothstep(0.003, 0.01, d)) * (1.0 - smoothstep(0.6, 1.0, tt));
			}
		}
		light += gold * min(sparks, 1.0) * 1.2 * flame;
	} else {
		float flash = exp(-r * r * 4.0) * (1.0 - smoothstep(0.0, 0.7, t));
		float radius = mix(0.2, 0.95, sqrt(t));
		float ring = 1.0 - smoothstep(0.0, 0.05 + 0.04 * (1.0 - t), abs(r - radius));
		float marks = mode == 1 ? step(0.55, fract(a / TAU * 18.0 + seed)) * (1.0 - smoothstep(0.0, 0.09, abs(r - radius * 0.82))) : 0.0;
		float fade = 1.0 - smoothstep(0.55, 1.0, t);
		light = tint.rgb * (flash * 0.55 + (ring * 1.0 + marks * 0.8) * fade) + vec3(1.0) * ring * fade * 0.2;
	}
	ALBEDO = clamp(light, 0.0, 1.0) * tint.a;
	ALPHA = clamp(cover * tint.a, 0.0, 1.0);
}
