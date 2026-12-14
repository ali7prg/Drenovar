shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// The light of a heavy blow on the ground (build 1035, round 3b), added over fx_impact.gdshader (next pass, the same
// parameters): the dust ring's rim lit where it rises (brightest on the side away from the camera) and a warm flash
// on the ground under the blow for its first two or three frames, `warmth` strong (no fire, no star).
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
	vec2 p = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec2 e = vec2(p.x, p.y / max(squash, 0.2));
	float r = length(e);
	float a = atan(e.y, e.x);
	float t = clamp(progress, 0.0, 1.0);
	float ease = 1.0 - pow(1.0 - t, 2.4);
	float reach = mode == 1 ? 0.82 : 1.0;
	float ring_r = mix(0.16, 0.92, ease) * reach;
	float thick = mix(0.24, 0.1, t);
	float wobble = (noise(a * 4.0 + seed * 13.0) - 0.5) * 0.1 + (noise(a * 11.0 + seed * 7.0) - 0.5) * 0.05;
	float dr = r - ring_r - wobble;
	// the rim: the ring's outer crest, lit
	float rim = exp(-(dr - thick * 0.25) * (dr - thick * 0.25) / (thick * thick * 0.05));
	float far = smoothstep(-0.6, 0.9, e.y / max(r, 0.01));
	float rim_fade = smoothstep(0.0, 0.05, t) * (1.0 - smoothstep(0.35, 0.85, t));
	vec3 light = vec3(1.0, 0.84, 0.6) * rim * mix(0.12, 0.32, far) * rim_fade * (mode == 1 ? 1.0 - 0.5 * far : 1.0);
	// a brief warm flash on the ground under the blow
	float flash = exp(-r * r * 3.5) * (1.0 - smoothstep(0.0, 0.2, t)) * warmth;
	light += vec3(1.0, 0.66, 0.3) * flash * 0.7;
	ALBEDO = clamp(light, 0.0, 1.0);
	ALPHA = clamp(tint.a, 0.0, 1.0);
}
