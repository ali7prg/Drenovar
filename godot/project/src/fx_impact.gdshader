shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A heavy blow on the ground (build 1035, round 3b: Kornelom's slam and its roots bursting up among the soldiers,
// Kamneklyk's stomp), drawn on a camera-facing quad as the ground would show it: the circle on the ground squashed
// by the camera's tilt (`squash`), so it reads where the blow lands on a raft, a jetty or a bank as well as on open
// ground. First pass, the earth: dark cracks running out from the blow, a ring of dust racing outward with a
// thinner haze behind it, and (mode 2, the roots) clumps of dirt thrown up and falling back. fx_impact_glow.gdshader
// adds the light (the ring's lit rim and a brief warm flash on the ground; next pass, the same parameters).
// Mode 0 the slam (wide), 1 a stomp (the ring only, its far half fainter: the cracks are a ground mark, hidden under
// the boar where its body covers them), 2 the roots tearing up.
uniform vec4 tint : source_color = vec4(0.5, 0.42, 0.32, 0.9);
uniform float progress = 0.0;
uniform float size = 3.0;
uniform float seed = 0.0;
uniform float squash = 0.55;
uniform float warmth = 1.0;
uniform int mode = 0;


void vertex() {
	VERTEX.xy *= size;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

float hash(float n) {
	return fract(sin(n * 12.9898 + seed * 78.233) * 43758.5453);
}

float noise(float x) {
	float i = floor(x);
	return mix(hash(i), hash(i + 1.0), smoothstep(0.0, 1.0, fract(x)));
}

void fragment() {
	// +Y up, in quad half-widths; `e` the ground under it (the circle of radius 1 is the quad's width)
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec2 e = vec2(p.x, p.y / max(squash, 0.2));
	float r = length(e);
	float a = atan(e.y, e.x);
	float t = clamp(progress, 0.0, 1.0);
	vec3 pc = vec3(0.0);
	float pa = 0.0;
	// the dust ring: races out (fast, then slows), thinning; a fainter haze trails inside it
	float ease = 1.0 - pow(1.0 - t, 2.4);
	float reach = mode == 1 ? 0.82 : 1.0;
	float ring_r = mix(0.16, 0.92, ease) * reach;
	float thick = mix(0.24, 0.1, t);
	float wobble = (noise(a * 4.0 + seed * 13.0) - 0.5) * 0.1 + (noise(a * 11.0 + seed * 7.0) - 0.5) * 0.05;
	float dr = r - ring_r - wobble;
	float wall = exp(-dr * dr / (thick * thick * 0.35));
	float haze = step(dr, 0.0) * exp(dr / (thick * 1.6)) * 0.2 * noise(a * 6.0 + r * 9.0 + seed * 5.0);
	float dust = (wall * 0.95 + haze) * smoothstep(0.0, 0.04, t) * (1.0 - smoothstep(0.45, 1.0, t));
	dust *= mix(0.75, 1.0, noise(a * 9.0 + r * 6.0 + seed * 3.0));
	// a stomp lands under the boar's head: the far half of its ring (behind the body) is faint
	dust *= mode == 1 ? mix(1.0, 0.4, smoothstep(-0.1, 0.6, e.y / max(r, 0.01))) : 1.0;
	// the side away from the camera catches the light, the near side is in its own shadow
	// and across the wall: its inner side in shadow, its crest catching the light
	vec3 dust_colour = tint.rgb * mix(0.78, 1.1, smoothstep(-0.8, 0.8, e.y / max(r, 0.01))) * mix(0.7, 1.15, smoothstep(-thick, thick * 0.4, dr));
	// dark cracks running out from the blow (under the dust)
	float count = mode == 1 ? 7.0 : 10.0;
	float f = (a / TAU + 0.5) * count + seed * 5.0;
	float index = floor(f);
	float axis = (index + 0.5 + (hash(index + 2.0) - 0.5) * 0.5 - seed * 5.0) / count * TAU - 3.14159265;
	float jag = (noise(r * 14.0 + index * 4.1) - 0.5) * 0.11 * r + (noise(r * 37.0 + index * 9.3) - 0.5) * 0.025 * r;
	float off = abs(sin(a - axis) * r + jag);
	float grow = smoothstep(0.0, 0.12, t);
	float length_k = mix(0.36, 0.72, hash(index + 9.0)) * grow;
	float along = r / max(length_k, 0.001);
	float width = mix(0.034, 0.02, hash(index + 4.0)) * pow(max(1.0 - along, 0.0), 0.7) + 0.003;
	// (a stomp's cracks are on the ground itself, under the body: the depth-tested ground mark; the roots' open
	// round the soldiers standing on them, none at their feet)
	float crack = (mode == 1 ? 0.0 : 1.0) * (1.0 - smoothstep(width * 0.4, width, off)) * step(along, 1.0) * step(0.0, cos(a - axis))
		* smoothstep(mode == 2 ? 0.14 : 0.03, mode == 2 ? 0.22 : 0.08, r) * (1.0 - smoothstep(0.65, 1.0, t));
	float c_a = crack * 0.82;
	// torn earth: dark brown, its broken edge a little lighter
	pc = mix(vec3(0.13, 0.09, 0.06), vec3(0.3, 0.22, 0.15), smoothstep(width * 0.15, width * 0.7, off)) * c_a;
	pa = c_a;
	float d_a = clamp(dust * tint.a, 0.0, 1.0);
	pc = dust_colour * d_a + pc * (1.0 - d_a);
	pa = d_a + pa * (1.0 - d_a);
	if (mode == 2) {
		// clumps of dirt thrown up out of the torn ground, falling back
		float clumps = 0.0;
		for (int i = 0; i < 12; i++) {
			float fi = float(i);
			float ang = 1.5708 + (hash(fi + 31.0) - 0.5) * 2.4;
			float speed = mix(0.9, 1.6, hash(fi + 57.0));
			vec2 now = vec2(cos(ang), sin(ang)) * speed * t * 1.2 + vec2(0.0, -2.4) * t * t;
			float radius = mix(0.02, 0.05, hash(fi + 77.0)) * (1.0 - 0.4 * t);
			// ragged clods, not balls
			vec2 dd = p - now;
			float lumpy = radius * (0.8 + 0.35 * sin(atan(dd.y, dd.x) * 3.0 + fi * 2.1));
			clumps += 1.0 - smoothstep(lumpy * 0.6, lumpy, length(dd));
		}
		float c2 = clamp(clumps, 0.0, 1.0) * (1.0 - smoothstep(0.5, 0.85, t)) * smoothstep(0.0, 0.03, t);
		pc = vec3(0.27, 0.19, 0.12) * c2 + pc * (1.0 - c2);
		pa = c2 + pa * (1.0 - c2);
	}
	ALBEDO = pa > 0.001 ? clamp(pc / pa, 0.0, 1.0) : vec3(0.0);
	ALPHA = clamp(pa, 0.0, 1.0);
}
