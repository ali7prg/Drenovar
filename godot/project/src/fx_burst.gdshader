shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A creature's contact (build 1035, the owner's Viking Rise reference): an orange-yellow starburst with
// sharp radial spikes, a white-hot core and sparks flying out (mode 0); a soft flash disc with an
// expanding ring of rune marks (mode 1: Velkor's rune flash, the red flash of a creature's death).
// Camera-facing quad; drawn over the fight like the reference's hit stars.
uniform vec4 tint : source_color = vec4(1.0, 0.62, 0.18, 1.0);
uniform float progress = 0.0;
uniform float size = 2.0;
uniform float seed = 0.0;
uniform int mode = 0;

void vertex() {
	VERTEX.xy *= size;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

float hash(float n) {
	return fract(sin(n * 12.9898 + seed * 78.233) * 43758.5453);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float t = clamp(progress, 0.0, 1.0);
	vec3 colour = vec3(0.0);
	float alpha = 0.0;
	if (mode == 0) {
		// Spikes: 13 sectors, each with its own length and a sharp taper to its tip.
		float sectors = 13.0;
		float f = a / 6.2831853 * sectors + seed * 7.0;
		float index = floor(f);
		float across = abs(fract(f) - 0.5) * 2.0;           // 0 on the spike's axis, 1 between spikes
		float reach = mix(0.45, 1.0, hash(index)) * (0.38 + 0.62 * smoothstep(0.0, 0.22, t));
		float along = r / max(reach, 0.001);
		float width = 0.42 * (1.0 - along);
		float spike = (1.0 - smoothstep(width * 0.55, width, across)) * step(along, 1.0) * smoothstep(0.04, 0.12, r);
		spike *= 1.0 - smoothstep(0.45, 0.9, t);
		// Warm haze around the contact.
		float haze = exp(-r * 2.6) * (1.0 - smoothstep(0.3, 1.0, t)) * 0.8 * (1.0 - smoothstep(0.7, 1.0, r));
		// White-hot core, strongest at the very contact.
		float core = exp(-r * r * mix(14.0, 40.0, t)) * (1.0 - smoothstep(0.05, 0.6, t));
		// Sparks: small hot dots thrown outward along their own rays.
		float sparks = 0.0;
		for (int i = 0; i < 9; i++) {
			float fi = float(i);
			float ang = hash(fi + 31.0) * 6.2831853;
			float speed = mix(0.55, 1.05, hash(fi + 57.0));
			vec2 at = vec2(cos(ang), sin(ang)) * (0.12 + t * speed);
			at.y -= t * t * 0.25;                             // they arc down a little
			float d = length(p - at);
			sparks += (1.0 - smoothstep(0.012, 0.035, d)) * (1.0 - smoothstep(0.55, 1.0, t));
		}
		sparks = min(sparks, 1.0);
		vec3 yellow = mix(vec3(1.0, 0.9, 0.38), tint.rgb, clamp(along * along, 0.0, 1.0));
		// Layers back to front, composited premultiplied: haze, spikes, sparks, core.
		vec3 pc = tint.rgb * haze;
		float pa = haze;
		float s = spike * 0.95;
		pc = yellow * s + pc * (1.0 - s);
		pa = s + pa * (1.0 - s);
		pc = vec3(1.0, 0.93, 0.62) * sparks + pc * (1.0 - sparks);
		pa = sparks + pa * (1.0 - sparks);
		pc = vec3(1.0, 0.97, 0.86) * core + pc * (1.0 - core);
		pa = core + pa * (1.0 - core);
		alpha = pa;
		colour = pa > 0.001 ? clamp(pc / pa, 0.0, 1.0) : vec3(0.0);
	} else {
		// Soft flash and an expanding ring of rune marks.
		float flash = exp(-r * r * 4.0) * (1.0 - smoothstep(0.0, 0.7, t));
		float radius = mix(0.2, 0.95, sqrt(t));
		float ring = 1.0 - smoothstep(0.0, 0.05 + 0.04 * (1.0 - t), abs(r - radius));
		float marks = step(0.55, fract(a / 6.2831853 * 18.0 + seed)) * (1.0 - smoothstep(0.0, 0.09, abs(r - radius * 0.82)));
		float fade = 1.0 - smoothstep(0.55, 1.0, t);
		alpha = clamp(flash * 0.75 + (ring * 0.9 + marks * 0.7) * fade, 0.0, 1.0);
		colour = mix(tint.rgb, vec3(1.0), clamp(flash * 0.6 + ring * 0.35, 0.0, 1.0));
	}
	ALBEDO = colour;
	ALPHA = clamp(alpha * tint.a, 0.0, 1.0);
}
