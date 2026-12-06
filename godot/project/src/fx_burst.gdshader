shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A creature's contact (build 1035, the owner's Viking Rise reference), first pass: the fire of the hit (a
// flipbook baked by godot/tools/battle_fx/make_fx_atlases.py) and the starburst's sharp spikes over it (mode 0),
// the dark rim of a rune ring (mode 1), so the hit keeps its body over bright grass and sand. Its light (the
// white-hot core, flames, sparks thrown under gravity, lightning, the rune and death flash) is added on top by
// fx_burst_glow.gdshader (next pass, the same parameters). Camera-facing quad.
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

// 4x4 flipbook, frames blended; the cell turned by the seed so no two hits look alike
vec4 flipbook(sampler2D atlas, vec2 uv, float t) {
	float f = clamp(t, 0.0, 1.0) * 15.0;
	float f0 = floor(f);
	float f1 = min(f0 + 1.0, 15.0);
	vec2 a = (vec2(mod(f0, 4.0), floor(f0 / 4.0)) + uv) * 0.25;
	vec2 b = (vec2(mod(f1, 4.0), floor(f1 / 4.0)) + uv) * 0.25;
	return mix(texture(atlas, a), texture(atlas, b), f - f0);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float t = clamp(progress, 0.0, 1.0);
	vec3 colour = vec3(0.0);
	float alpha = 0.0;
	if (mode == 0) {
		float turn = seed * 6.2831853;
		vec2 q = mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * p;
		// the fire fills the inner part of the quad, the spikes reach to its edge
		// the fire's disc fills the inner 85% of the quad, cut softly before its edge (the cell's border never smears)
		vec4 fire_px = flipbook(fire, clamp(q * 0.52 + 0.5, 0.01, 0.99), t * 1.1);
		fire_px.a *= 1.0 - smoothstep(0.72, 0.9, r);
		// Spikes: 13 sectors, each with its own length and a sharp taper to its tip.
		float f = a / 6.2831853 * 13.0 + seed * 7.0;
		float index = floor(f);
		float across = abs(fract(f) - 0.5) * 2.0;
		float reach = mix(0.45, 1.0, hash(index)) * (0.38 + 0.62 * smoothstep(0.0, 0.22, t));
		float along = r / max(reach, 0.001);
		float width = 0.42 * (1.0 - along);
		float spike = (1.0 - smoothstep(width * 0.55, width, across)) * step(along, 1.0) * smoothstep(0.04, 0.12, r);
		spike *= 1.0 - smoothstep(0.4, 0.8, t);
		vec3 hot = mix(min(tint.rgb * 1.25 + 0.15, vec3(1.0)), vec3(1.0, 0.88, 0.32), flame);
		vec3 yellow = mix(hot, tint.rgb, clamp(along * along, 0.0, 1.0));
		float fa = fire_px.a * 0.85 * flame;
		vec3 pc = fire_px.rgb * mix(vec3(1.0), tint.rgb * 1.4, 0.35) * fa;
		float pa = fa;
		float s = spike * 0.9;
		pc = yellow * s + pc * (1.0 - s);
		pa = s + pa * (1.0 - s);
		alpha = pa;
		colour = pa > 0.001 ? clamp(pc / pa, 0.0, 1.0) : vec3(0.0);
	} else {
		float radius = mix(0.2, 0.95, sqrt(t));
		float edge = 1.0 - smoothstep(0.03, 0.09, abs(r - radius - 0.03));
		colour = tint.rgb * 0.3;
		alpha = edge * 0.5 * (1.0 - smoothstep(0.55, 1.0, t));
	}
	ALBEDO = colour;
	ALPHA = clamp(alpha * tint.a, 0.0, 1.0);
}
