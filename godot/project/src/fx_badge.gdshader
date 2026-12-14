shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_test_disabled, depth_draw_never, shadows_disabled;

// A hunted creature's badge over the fight (build 1035, the owner's Viking Rise reference): its head in a
// shield with a red rim, its health in a vertical bar to the left (the part just lost in pale), its level
// in gold diamonds to the right. Drawn at a constant size on screen (a share of the viewport height) at
// any zoom, on the perspective world map and the orthographic city alike; its bottom stands `lift` above
// the anchor (the creature's top, where the red name sits).
uniform sampler2D head : source_color, filter_linear_mipmap, repeat_disable;
uniform float ratio = 1.0;
uniform float recent = 1.0;
uniform vec4 fill : source_color = vec4(0.86, 0.22, 0.14, 1.0);
uniform float height = 0.085;
uniform float lift = 0.03;
uniform float level = 1.0;
uniform float flash = 0.0;
uniform float fade = 1.0;
varying vec2 q;

const float ASPECT = 1.46;

void vertex() {
	q = VERTEX.xy * vec2(ASPECT, 1.0);
	vec4 c = PROJECTION_MATRIX * VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0);
	// screen up in clip space: the renderers flip Y in the projection (Vulkan, and OpenGL into a render target)
	float up = sign(PROJECTION_MATRIX[1][1]);
	vec2 offset = vec2(q.x * VIEWPORT_SIZE.y / VIEWPORT_SIZE.x, (q.y + 0.5) * up) * height * 2.0 + vec2(0.0, lift * 2.0 * up);
	POSITION = c + vec4(offset * c.w, 0.0, 0.0);
}

float shield(vec2 p) {
	vec2 v[7] = vec2[7](vec2(-0.36, 0.46), vec2(0.36, 0.46), vec2(0.43, 0.39), vec2(0.43, -0.13), vec2(0.0, -0.47),
		vec2(-0.43, -0.13), vec2(-0.43, 0.39));
	float d = dot(p - v[0], p - v[0]);
	float s = 1.0;
	for (int i = 0; i < 7; i++) {
		int j = i == 0 ? 6 : i - 1;
		vec2 e = v[j] - v[i];
		vec2 w = p - v[i];
		vec2 b = w - e * clamp(dot(w, e) / dot(e, e), 0.0, 1.0);
		d = min(d, dot(b, b));
		bool c1 = p.y >= v[i].y;
		bool c2 = p.y < v[j].y;
		bool c3 = e.x * w.y > e.y * w.x;
		if ((c1 && c2 && c3) || (!c1 && !c2 && !c3)) {
			s = -s;
		}
	}
	return s * sqrt(d);
}

float box(vec2 p, vec2 centre, vec2 half_size) {
	vec2 d = abs(p - centre) - half_size;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

void layer(inout vec3 pc, inout float pa, vec3 colour, float alpha) {
	pc = colour * alpha + pc * (1.0 - alpha);
	pa = alpha + pa * (1.0 - alpha);
}

void fragment() {
	float aa = max(fwidth(q.y), 0.0005) * 1.2;
	vec3 pc = vec3(0.0);
	float pa = 0.0;
	// drop shadow, then the shield: head art inside a dark line and the red rim
	float shadow = shield(q - vec2(0.012, -0.03));
	layer(pc, pa, vec3(0.0), 0.45 * (1.0 - smoothstep(-0.01, 0.05, shadow)));
	float d = shield(q);
	vec2 uv = vec2(0.5 + q.x * 1.06, 0.5 - q.y * 1.02);
	vec3 art = texture(head, uv).rgb;
	// dark and high-contrast like a game portrait: a gentle S-curve, a little darker, a darker edge
	art = mix(art, art * art * (3.0 - 2.0 * art), 0.6) * 0.9;
	art *= mix(0.45, 1.0, smoothstep(0.0, 0.14, -d));
	// a blow landing: at most a light veil (landscape caps `flash` at 0.35 and spaces the flashes)
	art = mix(art, vec3(1.0, 0.9, 0.85), clamp(flash, 0.0, 0.35));
	layer(pc, pa, art, 1.0 - smoothstep(-aa, 0.0, d));
	float rim = 0.045;
	float band = (1.0 - smoothstep(-aa, 0.0, d)) * smoothstep(-rim - aa, -rim, d);
	vec3 red = mix(vec3(0.78, 0.16, 0.14), vec3(1.0, 0.52, 0.46), clamp(q.y + 0.5, 0.0, 1.0));
	red = mix(red, vec3(1.0, 0.92, 0.85), flash * 0.6);
	layer(pc, pa, red, band);
	float outline = (1.0 - smoothstep(0.016, 0.016 + aa, d)) * smoothstep(-aa, 0.0, d);
	layer(pc, pa, vec3(0.1, 0.02, 0.02), outline);
	// health: vertical bar left of the shield, drained from the top
	vec2 bar_c = vec2(-0.645, 0.13);
	vec2 bar_h = vec2(0.05, 0.29);
	float frame = box(q, bar_c, bar_h + 0.018);
	layer(pc, pa, vec3(0.06, 0.04, 0.03), (1.0 - smoothstep(-aa, 0.0, frame)) * 0.92);
	float inner = box(q, bar_c, bar_h);
	float level_y = clamp((q.y - (bar_c.y - bar_h.y)) / (bar_h.y * 2.0), 0.0, 1.0);
	vec3 bar = vec3(0.14, 0.11, 0.1);
	if (level_y < ratio) {
		bar = fill.rgb * (0.75 + 0.5 * level_y) + vec3(0.25, 0.12, 0.05) * (1.0 - abs(q.x - bar_c.x) / bar_h.x);
	} else if (level_y < recent) {
		bar = vec3(1.0, 0.84, 0.62);
	}
	layer(pc, pa, clamp(bar, 0.0, 1.0), 1.0 - smoothstep(-aa, 0.0, inner));
	// level: gold diamonds right of the shield, lit from the bottom
	for (int i = 0; i < 3; i++) {
		vec2 c = vec2(0.615, -0.04 + float(i) * 0.175);
		float r = abs(q.x - c.x) + abs(q.y - c.y);
		float lit = step(float(i) + 0.5, level);
		vec3 gem = mix(vec3(0.24, 0.21, 0.2), mix(vec3(0.85, 0.5, 0.12), vec3(1.0, 0.88, 0.45), clamp((q.y - c.y) * 8.0 + 0.5, 0.0, 1.0)), lit);
		layer(pc, pa, vec3(0.07, 0.04, 0.03), 1.0 - smoothstep(0.085, 0.085 + aa, r));
		layer(pc, pa, gem, 1.0 - smoothstep(0.06, 0.06 + aa, r));
	}
	ALBEDO = pa > 0.001 ? clamp(pc / pa, 0.0, 1.0) : vec3(0.0);
	ALPHA = clamp(pa * fade, 0.0, 1.0);
}
