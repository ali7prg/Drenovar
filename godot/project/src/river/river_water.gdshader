shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;

// Build 1035 «широкая река как у Viking Rise»: the settlement river (river_water.gd builds the mesh).
// Opaque and painted (unshaded, like the forest kit: the colours read as painted after the city's grade),
// no screen-texture or depth reads, ~7 texture samples: cheap on mobile, one draw call.
//  * body: deep slate teal in the middle (distance from the bank + slow large pools), lighter mid
//    water, a sandy milky shallow where the ground lies under ~1 m of water (the beach bank), a dark
//    wet rim under a steep bank;
//  * small wind chop drifting slowly with the current: two layers of a tileable chop map at unrelated
//    scales and angles, broken up in gusts, lit by the kit's fixed painted light (no visible tiling);
//  * a sky sheen: facets turned to the camera and a lightening towards the far side of the view;
//  * sparse glints (the painted sun's specular on the ripples) and sparse whitecap flecks;
//  * a broken foam line where the water laps both banks, wider and milkier on the beach.
// Per vertex: UV2.x = metres from the nearest wet edge (< 0 under the bank), UV2.y = water depth,
// COLOR.rg = the current (xz), COLOR.b = beach of the nearest bank.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D ripple_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 deep_color : source_color = vec3(0.20, 0.27, 0.285);
uniform vec3 mid_color : source_color = vec3(0.265, 0.34, 0.345);
uniform vec3 shallow_color : source_color = vec3(0.36, 0.42, 0.40);
uniform vec3 milky_color : source_color = vec3(0.55, 0.57, 0.52);
uniform vec3 sand_color : source_color = vec3(0.56, 0.51, 0.41);
uniform vec3 rim_color : source_color = vec3(0.13, 0.15, 0.15);
uniform vec3 sky_color : source_color = vec3(0.62, 0.69, 0.71);
uniform vec3 foam_color : source_color = vec3(0.87, 0.9, 0.88);
uniform vec3 glint_color : source_color = vec3(1.0, 0.98, 0.92);
uniform vec3 light_dir = vec3(0.45, 0.74, 0.5);     // the kit's painted light (forest_painted)
uniform vec3 view_dir = vec3(0.555, 0.614, 0.555);  // the city camera (+x +y +z)
uniform float deep_at = 12.0;          // m from the bank where the water is deepest
uniform float flow_speed = 0.22;       // m/s: a calm current
uniform float ripple_scale = 6.1;      // m per tile of the chop map (layer A; layer B ×0.61)
uniform float ripple_strength = 0.62;
uniform float sheen_strength = 0.34;
uniform vec4 bridge_rect = vec4(0.0);   // forest layer: shade under the bridge deck (x, z, w, d)
uniform vec4 lake_circle = vec4(0.0);   // forest layer: the reedy lake (x, z, semi-major, on)
uniform vec4 lake_shape = vec4(1.0, 1.0, 0.0, 0.0);

varying vec3 world;
varying vec2 flow;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	flow = normalize(COLOR.rg * 2.0 - 1.0);
}

vec2 slope(vec4 s) {
	return s.rg * 2.0 - 1.0;
}

void fragment() {
	float d = UV2.x;
	float water_depth = UV2.y;
	float beach = COLOR.b;
	vec2 p = world.xz;
	float t = TIME * flow_speed;
	// slow large pools and finer patches (world space, unrelated scales: no repeat)
	float pool = texture(noise_tex, p / 61.0 + vec2(0.13, 0.71)).r;
	float patch = texture(noise_tex, p / 17.3 + vec2(0.61, 0.27)).r;
	float deep = smoothstep(0.0, deep_at, d + (pool - 0.5) * 3.0 + (patch - 0.5) * 1.2);
	// forest layer: inside the reedy lake (an ellipse across the channel) no bank rim or foam
	vec2 lq = p - lake_circle.xy;
	vec2 lr = vec2(dot(lq, lake_shape.yz), dot(lq, vec2(-lake_shape.z, lake_shape.y)));
	float ld = length(vec2(lr.x, lr.y / max(lake_shape.x, 0.05))) / max(lake_circle.z, 0.01);
	float in_lake = lake_circle.w * (1.0 - smoothstep(1.0 - 1.5 / max(lake_circle.z, 1.0), 1.0 + 1.0 / max(lake_circle.z, 1.0), ld));
	deep = max(deep, in_lake * 0.6);
	vec3 col = mix(shallow_color, mid_color, smoothstep(0.0, 0.33, deep));
	col = mix(col, deep_color, smoothstep(0.3, 1.0, deep));
	// the bed under shallow water: sandy and milky on the beach, a dark wet rim under a steep bank
	float shallow = 1.0 - smoothstep(0.1, 0.85 + 0.6 * beach + 0.3 * patch, water_depth);
	col = mix(col, mix(milky_color, sand_color, smoothstep(0.55, 1.0, shallow)), shallow * mix(0.35, 0.75, beach));
	col = mix(col, rim_color, (1.0 - smoothstep(-0.4, 0.9, d)) * (1.0 - beach) * 0.55 * (1.0 - in_lake));
	// small wind chop drifting calmly with the current: two layers of the chop map at unrelated scales and
	// angles (their sum never repeats in view), its strength broken up in patches (gusts) by the noise
	vec2 across = vec2(flow.y, -flow.x);
	vec2 a = vec2(dot(p, across), dot(p, flow) - t) / ripple_scale;
	vec2 pr = vec2(p.x * 0.42 - p.y * 0.91, p.x * 0.91 + p.y * 0.42);
	vec2 b = pr / (ripple_scale * 0.61) + vec2(0.37, 0.11) - flow * t * 0.55 / ripple_scale;
	float gust = 0.55 + 0.75 * texture(noise_tex, p / 9.3 + vec2(t * 0.013, 0.29)).r;
	vec2 g = (slope(texture(ripple_tex, a)) + slope(texture(ripple_tex, b)) * 0.85) * gust;
	float calm = mix(0.35, 1.0, smoothstep(0.0, 3.5, d));   // flatter at the bank
	vec3 n = normalize(vec3(-g.x * ripple_strength * calm, 1.0, -g.y * ripple_strength * calm));
	vec3 L = normalize(light_dir);
	vec3 V = normalize(view_dir);
	float lit = dot(n, L) - L.y;
	col *= 1.0 + 0.95 * lit;
	// sky sheen: facets turned towards the camera, and a fresnel-like lightening towards the far (upper)
	// side of the view (the screen position only, no screen read)
	float facing = 1.0 - clamp(dot(n, V), 0.0, 1.0);
	float far_side = 1.0 - smoothstep(0.05, 0.95, SCREEN_UV.y);
	float sheen = clamp(pow(facing, 3.0) * 2.4 + far_side * 0.55, 0.0, 1.0);
	col = mix(col, sky_color * 0.72, sheen * sheen_strength * (0.45 + 0.55 * deep));
	// sparse glints and whitecap flecks (more in the open water)
	vec3 H = normalize(L + V);
	float spec = pow(max(dot(n, H), 0.0), 420.0);
	col += glint_color * spec * 1.35 * (0.3 + 0.7 * deep);
	float fleck = texture(noise_tex, vec2(dot(p, across) / 1.9, (dot(p, flow) - t * 1.1) / 0.55)).r;
	float crest = clamp(dot(g, normalize(vec2(0.3, 1.0))) * 0.5 + 0.5, 0.0, 1.0);
	float caps = smoothstep(0.7, 0.8, fleck) * smoothstep(0.72, 0.86, crest) * smoothstep(0.15, 0.7, deep);
	col = mix(col, foam_color * 0.92, caps * 0.5);
	// foam: a broken line where the water laps the bank, a softer milky drift off it on the beach
	float fn = texture(noise_tex, vec2(dot(p, across) / 1.6, (dot(p, flow) - t * 0.8) / 3.1) + vec2(0.31, 0.5)).r;
	float reach = 0.35 + 0.45 * fn + 0.6 * beach;
	float line = (1.0 - smoothstep(0.0, reach, d)) * smoothstep(-0.45, 0.0, d);
	float drift = (1.0 - smoothstep(0.3, 2.4 + 2.0 * beach, d)) * smoothstep(0.46, 0.78, fn);
	col = mix(col, foam_color, clamp(line * (0.4 + 0.6 * fn) + drift * (0.22 + 0.18 * beach), 0.0, 0.85) * (1.0 - in_lake));
	// forest layer: shade under the bridge deck; no bank rim where the river opens into the lake
	vec2 b0 = bridge_rect.xy;
	vec2 b1 = bridge_rect.xy + bridge_rect.zw;
	vec2 inside = smoothstep(b0 - vec2(0.5, 1.5), b0 + vec2(0.5, 0.5), p) * (1.0 - smoothstep(b1 - vec2(0.5, 0.5), b1 + vec2(0.5, 1.5), p));
	col *= 1.0 - 0.35 * inside.x * inside.y * step(0.5, bridge_rect.z);
	ALBEDO = clamp(col, 0.0, 1.0);
}
