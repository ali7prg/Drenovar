shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// The light of a creature's contact (build 1035, round 2), added over fx_burst.gdshader (next pass, the same
// parameters): mode 0 the flames' own light (the fire flipbook), a white-hot core with a soft halo (the glow the
// game's renderer does not bloom), sparks flying out as streaks along their velocity and falling under gravity,
// and three or four thin orange lightning crackles flickering for ~200 ms (the reference wolf's hit); mode 1 a
// flash disc with an expanding ring of rune marks (Velkor's runes, the red flash of a creature's death).
uniform vec4 tint : source_color = vec4(1.0, 0.62, 0.18, 1.0);
uniform float progress = 0.0;
uniform float size = 2.0;
uniform float seed = 0.0;
uniform int mode = 0;
// 1: the fire of a hit (flipbook flames, sparks, lightning); 0: an earth / wood impact (Kornelom), no flames
uniform float flame = 1.0;
uniform sampler2D fire : source_color, filter_linear_mipmap, repeat_disable;

void vertex() {
	VERTEX.xy *= size;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

float hash(float n) {
	return fract(sin(n * 12.9898 + seed * 78.233) * 43758.5453);
}

vec4 flipbook(sampler2D atlas, vec2 uv, float t) {
	float f = clamp(t, 0.0, 1.0) * 15.0;
	float f0 = floor(f);
	float f1 = min(f0 + 1.0, 15.0);
	vec2 a = (vec2(mod(f0, 4.0), floor(f0 / 4.0)) + uv) * 0.25;
	vec2 b = (vec2(mod(f1, 4.0), floor(f1 / 4.0)) + uv) * 0.25;
	return mix(texture(atlas, a), texture(atlas, b), f - f0);
}

float segment(vec2 p, vec2 a, vec2 b) {
	vec2 ab = b - a;
	float k = clamp(dot(p - a, ab) / max(dot(ab, ab), 1e-6), 0.0, 1.0);
	return length(p - a - ab * k);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float t = clamp(progress, 0.0, 1.0);
	vec3 light = vec3(0.0);
	if (mode == 0) {
		float turn = seed * 6.2831853;
		vec2 q = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * p;
		// the fire's disc fills the inner 85% of the quad, cut softly before its edge (the cell's border never smears)
		vec4 fire_px = flipbook(fire, clamp(q * 0.52 + 0.5, 0.01, 0.99), t * 1.1);
		fire_px.a *= 1.0 - smoothstep(0.72, 0.9, r);
		// only the hottest parts of the flames give off light (their yellow-white), the rest stays fire-coloured
		float heat = clamp((fire_px.g - 0.45) * 2.2, 0.0, 1.0);
		light += fire_px.rgb * fire_px.a * heat * 0.55 * flame;
		float edge = 1.0 - smoothstep(0.7, 1.0, r);
		float core = exp(-r * r * mix(26.0, 60.0, t)) * (1.0 - smoothstep(0.02, 0.35, t));
		float halo = exp(-r * 3.2) * (1.0 - smoothstep(0.1, 0.6, t)) * edge;
		light += vec3(1.0, 0.95, 0.85) * core * mix(0.45, 1.3, flame) + tint.rgb * halo * mix(0.12, 0.3, flame);
		// sparks: thrown out and up, falling under gravity (screen down is +y), drawn as streaks along their motion
		float sparks = 0.0;
		for (int i = 0; i < 10; i++) {
			float fi = float(i);
			float ang = hash(fi + 31.0) * 6.2831853;
			float speed = mix(0.8, 1.6, hash(fi + 57.0));
			vec2 v0 = vec2(cos(ang), sin(ang) - 0.55) * speed;
			float life = mix(0.55, 0.95, hash(fi + 77.0));
			float tt = t / life;
			if (tt < 1.0) {
				vec2 now = v0 * t + vec2(0.0, 1.6) * t * t;
				vec2 before = v0 * max(t - 0.06, 0.0) + vec2(0.0, 1.6) * max(t - 0.06, 0.0) * max(t - 0.06, 0.0);
				float d = segment(p, before * 0.85, now * 0.85);
				sparks += (1.0 - smoothstep(0.006, 0.022, d)) * (1.0 - smoothstep(0.6, 1.0, tt));
			}
		}
		light += vec3(1.0, 0.82, 0.45) * min(sparks, 1.0) * 1.3 * flame;
		// lightning: jagged bolts out of the star, re-jagged and flickering while they live
		float window = smoothstep(0.03, 0.07, t) * (1.0 - smoothstep(0.36, 0.46, t)) * flame;
		if (window > 0.0) {
			float tick = floor(t * 22.0);
			float bolts = 0.0;
			for (int k = 0; k < 4; k++) {
				float fk = float(k);
				float ang = (fk + hash(fk + 91.0) * 0.7) * 1.5708 + seed * 6.2831853;
				vec2 dir = vec2(cos(ang), sin(ang));
				vec2 nrm = vec2(-dir.y, dir.x);
				float along = dot(p, dir);
				float across = dot(p, nrm);
				float seg = along * 10.0 + fk * 3.7 + tick * 1.31;
				float i0 = floor(seg);
				float path = mix(hash(i0 + fk * 17.0) - 0.5, hash(i0 + 1.0 + fk * 17.0) - 0.5, fract(seg)) * 0.2;
				float on = smoothstep(0.18, 0.28, along) * (1.0 - smoothstep(0.78, 0.96, along));
				float lit = step(0.3, hash(fk * 5.0 + tick * 7.0));
				bolts += (1.0 - smoothstep(0.004, 0.02, abs(across - path))) * on * lit;
			}
			light += vec3(1.0, 0.6, 0.16) * min(bolts, 1.0) * window * 1.4;
		}
	} else {
		float flash = exp(-r * r * 4.0) * (1.0 - smoothstep(0.0, 0.7, t));
		float radius = mix(0.2, 0.95, sqrt(t));
		float ring = 1.0 - smoothstep(0.0, 0.05 + 0.04 * (1.0 - t), abs(r - radius));
		float marks = mode == 1 ? step(0.55, fract(a / 6.2831853 * 18.0 + seed)) * (1.0 - smoothstep(0.0, 0.09, abs(r - radius * 0.82))) : 0.0;
		float fade = 1.0 - smoothstep(0.55, 1.0, t);
		light = tint.rgb * (flash * 0.55 + (ring * 1.0 + marks * 0.8) * fade) + vec3(1.0) * ring * fade * 0.2;
	}
	ALBEDO = clamp(light, 0.0, 1.0);
	ALPHA = clamp(tint.a, 0.0, 1.0);
}
