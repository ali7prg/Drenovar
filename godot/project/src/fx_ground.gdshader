shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

// Marks a creature's blow leaves on the ground (build 1035, the owner's Viking Rise reference). A flat
// quad on the ground, turned by the node toward the struck soldiers (+X) and scaled to metres:
//   mode 0  claw scratches: three torn red streaks with a blood-red haze (Tenerys), linger then fade;
//   mode 1  earth cracks: jagged cracks running out from the contact, glowing in `tint` (Kornelom's roots,
//           Kamneklyk's stomp), grow fast, then cool and fade;
//   mode 2  shockwave: a dust ring racing outward over a dust disc (Kornelom's slam);
//   mode 3  rune circle: a ring of glowing rune marks that turns and fades (Velkor).
uniform vec4 tint : source_color = vec4(0.8, 0.05, 0.05, 1.0);
uniform float progress = 0.0;
uniform float seed = 0.0;
uniform int mode = 0;

float hash(float n) {
	return fract(sin(n * 12.9898 + seed * 78.233) * 43758.5453);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float t = clamp(progress, 0.0, 1.0);
	float r = length(p);
	float a = atan(p.y, p.x);
	vec3 colour = tint.rgb;
	float alpha = 0.0;
	if (mode == 0) {
		float fade = smoothstep(0.0, 0.06, t) * (1.0 - smoothstep(0.35, 1.0, t));
		float haze = exp(-dot(p * vec2(0.9, 1.6), p * vec2(0.9, 1.6)) * 2.2) * 0.42;
		float marks = 0.0;
		for (int k = 0; k < 3; k++) {
			float fk = float(k);
			float centre = (fk - 1.0) * 0.32 + 0.12 * p.x * p.x + 0.05 * sin(p.x * 9.0 + fk * 2.1 + seed * 6.0);
			float span = clamp((p.x + 0.95) / 1.9, 0.0, 1.0);
			float width = 0.085 * pow(sin(3.14159 * span), 0.7);
			marks = max(marks, 1.0 - smoothstep(width * 0.4, width, abs(p.y - centre)));
		}
		colour = mix(vec3(0.42, 0.0, 0.01), tint.rgb, marks);
		alpha = max(haze, marks * 0.9) * fade;
	} else if (mode == 1) {
		float grow = smoothstep(0.0, 0.22, t);
		float fade = 1.0 - smoothstep(0.55, 1.0, t);
		float crack = 0.0;
		float glow = 0.0;
		for (int i = 0; i < 9; i++) {
			float fi = float(i);
			// most cracks run toward the struck soldiers (+X), a few fan out sideways
			float dir = (hash(fi) - 0.5) * (i < 5 ? 1.2 : 4.6);
			float reach = mix(0.55, 1.0, hash(fi + 13.0)) * grow;
			float jag = 0.16 * sin(r * (11.0 + 5.0 * hash(fi + 3.0)) + fi * 1.7) + 0.08 * sin(r * 29.0 + fi);
			float ang = dir + jag * r;
			float off = abs(sin(a - ang)) * r;
			float front = step(cos(a - ang), 0.0);
			float width = mix(0.075, 0.012, clamp(r / max(reach, 0.001), 0.0, 1.0));
			float inside = step(r, reach) * (1.0 - front);
			crack = max(crack, (1.0 - smoothstep(width * 0.45, width, off)) * inside);
			glow = max(glow, exp(-off / max(width * 2.2, 0.001)) * inside);
		}
		float scorch = exp(-r * r * 9.0) * 0.55 * grow;
		vec3 dark = vec3(0.1, 0.06, 0.03);
		float hot = 1.0 - smoothstep(0.15, 0.75, t);
		// the crack's core burns in `tint`, its edges are dark torn earth
		colour = mix(dark, tint.rgb, clamp(crack * hot * 1.3 + glow * hot * 0.5, 0.0, 1.0));
		alpha = clamp(max(max(crack, glow * 0.7), scorch) * fade, 0.0, 1.0);
	} else if (mode == 2) {
		float ease = 1.0 - pow(1.0 - t, 2.2);
		float radius = mix(0.12, 0.98, ease);
		float thick = mix(0.2, 0.07, t);
		float d = r - radius;
		// a dark wall of earth at the leading edge, pale dust rolling behind it
		float edge = 1.0 - smoothstep(0.0, thick * 0.45, abs(d - thick * 0.15));
		float dust = (1.0 - smoothstep(0.0, thick * 1.6, abs(d + thick * 0.6))) * step(d, thick * 0.3);
		float disc = step(r, radius) * (0.3 + 0.2 * sin(a * 7.0 + seed * 6.0)) * (1.0 - smoothstep(0.0, 0.6, t)) * smoothstep(0.0, 0.05, t);
		float fade = 1.0 - smoothstep(0.45, 1.0, t);
		vec3 earth = tint.rgb * 0.55;
		vec3 pale = mix(tint.rgb, vec3(0.95, 0.9, 0.8), 0.55);
		colour = mix(pale, earth, clamp(edge, 0.0, 1.0));
		alpha = clamp((max(edge * 0.95, dust * 0.65) + disc * 0.45) * fade, 0.0, 1.0);
	} else {
		float spin = a + t * 1.6;
		float fadein = smoothstep(0.0, 0.12, t);
		float fade = fadein * (1.0 - smoothstep(0.55, 1.0, t));
		float ring = 1.0 - smoothstep(0.0, 0.03, abs(r - 0.86));
		float inner = 1.0 - smoothstep(0.0, 0.02, abs(r - 0.6));
		float cell = fract(spin / 6.2831853 * 14.0);
		float rune = step(0.25, cell) * step(cell, 0.7) * (1.0 - smoothstep(0.0, 0.07, abs(r - 0.73)));
		rune *= step(0.5, fract(spin / 6.2831853 * 42.0 + 0.3)) * 0.4 + 0.6;
		float glow = exp(-abs(r - 0.73) * 9.0) * 0.4;
		colour = mix(tint.rgb, vec3(0.92, 1.0, 0.9), clamp(ring + inner * 0.5, 0.0, 1.0) * 0.5);
		alpha = clamp((ring + inner * 0.7 + rune + glow) * fade, 0.0, 1.0);
	}
	ALBEDO = colour;
	ALPHA = clamp(alpha * tint.a, 0.0, 1.0);
}
