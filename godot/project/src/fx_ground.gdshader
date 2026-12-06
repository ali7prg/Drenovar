shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, shadows_disabled, diffuse_lambert, specular_disabled;

// Marks a creature's blow leaves on the ground (build 1035, the owner's Viking Rise reference; round 2: textured
// and lit by the scene like the ground under them). A flat quad laid on the terrain's slope, turned toward the
// struck soldiers (+X) and scaled to metres; the masks come from godot/tools/battle_fx/make_fx_atlases.py
// (fx_ground.png: left half cracks, right half claw gouges; R torn earth, G hot core, B raised lip, A mark):
//   mode 0  claw gouges: three torn furrows, their cores burning crimson at first, cooling to dark scars (Tenerys);
//   mode 1  earth cracks: jagged cracks running out from the contact, glowing in `tint` (Kornelom's roots,
//           Kamneklyk's stomp), grow fast, then cool and fade;
//   mode 2  shockwave: a wall of earth racing outward with dust rolling behind it (slam, stomp, sweep);
//   mode 3  rune circle: a ring of glowing rune marks that turns and fades (Velkor).
uniform vec4 tint : source_color = vec4(0.8, 0.05, 0.05, 1.0);
uniform float progress = 0.0;
uniform float seed = 0.0;
uniform int mode = 0;
uniform sampler2D marks : filter_linear_mipmap, repeat_disable;

const vec3 EARTH = vec3(0.09, 0.065, 0.045);

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float t = clamp(progress, 0.0, 1.0);
	float r = length(p);
	float a = atan(p.y, p.x);
	vec3 albedo = EARTH;
	vec3 glow = vec3(0.0);
	float alpha = 0.0;
	ROUGHNESS = 1.0;
	if (mode == 0) {
		float fade = smoothstep(0.0, 0.05, t) * (1.0 - smoothstep(0.45, 1.0, t));
		vec4 m = texture(marks, vec2(0.5 + clamp(UV.x, 0.0, 1.0) * 0.5, clamp(UV.y, 0.0, 1.0)));
		float hot = 1.0 - smoothstep(0.05, 0.4, t);
		albedo = mix(mix(vec3(0.42, 0.36, 0.28), EARTH, m.r), tint.rgb * 0.35, m.g * 0.6);
		glow = tint.rgb * m.g * (0.25 + 1.1 * hot);
		alpha = m.a * fade;
	} else if (mode == 1) {
		float grow = smoothstep(0.0, 0.22, t);
		float fade = 1.0 - smoothstep(0.55, 1.0, t);
		// the cracks open from the centre outward
		vec2 uv = vec2(clamp(UV.x, 0.0, 1.0) * 0.5, clamp(UV.y, 0.0, 1.0));
		vec4 m = texture(marks, uv);
		// a blurred read of the same cracks (a coarser mip) is the heat haze around the glowing lines
		vec4 haze = textureLod(marks, uv, 3.0);
		float opened = 1.0 - smoothstep(grow * 0.95, grow * 0.95 + 0.08, r);
		float hot = 1.0 - smoothstep(0.12, 0.7, t);
		albedo = mix(EARTH, tint.rgb * 0.3, m.g);
		glow = tint.rgb * (m.g * 2.6 + haze.g * 2.2) * hot;
		alpha = max(m.a, haze.g * 1.4 * hot) * opened * fade;
	} else if (mode == 2) {
		float ease = 1.0 - pow(1.0 - t, 2.2);
		float radius = mix(0.12, 0.98, ease);
		float thick = mix(0.2, 0.07, t);
		float d = r - radius;
		float n = 0.75 + 0.25 * sin(a * 9.0 + seed * 6.0) * sin(a * 4.0 - seed * 3.0);
		float wall = (1.0 - smoothstep(0.0, thick * 0.45, abs(d - thick * 0.15))) * n;
		float dust = (1.0 - smoothstep(0.0, thick * 1.6, abs(d + thick * 0.6))) * step(d, thick * 0.3);
		float disc = step(r, radius) * (0.3 + 0.2 * n) * (1.0 - smoothstep(0.0, 0.6, t)) * smoothstep(0.0, 0.05, t);
		float fade = 1.0 - smoothstep(0.45, 1.0, t);
		// a dark wall of thrown earth, mid-brown dust behind it: reads on pale sand as on grass
		albedo = mix(tint.rgb * 0.95, tint.rgb * 0.38, clamp(wall, 0.0, 1.0));
		alpha = clamp((max(wall * 0.95, dust * 0.7) + disc * 0.45) * fade, 0.0, 1.0);
	} else {
		float spin = a + t * 1.6;
		float fade = smoothstep(0.0, 0.12, t) * (1.0 - smoothstep(0.55, 1.0, t));
		float ring = 1.0 - smoothstep(0.0, 0.03, abs(r - 0.86));
		float inner = 1.0 - smoothstep(0.0, 0.02, abs(r - 0.6));
		float cell = fract(spin / 6.2831853 * 14.0);
		float rune = step(0.25, cell) * step(cell, 0.7) * (1.0 - smoothstep(0.0, 0.07, abs(r - 0.73)));
		rune *= step(0.5, fract(spin / 6.2831853 * 42.0 + 0.3)) * 0.4 + 0.6;
		float halo = exp(-abs(r - 0.73) * 9.0) * 0.4;
		albedo = tint.rgb * 0.2;
		glow = mix(tint.rgb, vec3(0.92, 1.0, 0.9), clamp(ring + inner * 0.5, 0.0, 1.0) * 0.5) * 1.4;
		alpha = clamp((ring + inner * 0.7 + rune + halo) * fade, 0.0, 1.0);
	}
	ALBEDO = albedo;
	EMISSION = glow;
	ALPHA = clamp(alpha * tint.a, 0.0, 1.0);
}
