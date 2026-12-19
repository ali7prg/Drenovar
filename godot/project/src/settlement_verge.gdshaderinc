// Only at the meeting of the old model's ground and the terrain beneath
// it. A separate variant keeps the additional samples off the buildings.
#include "res://src/sward.gdshaderinc"
uniform sampler2D weather : filter_linear_mipmap, repeat_enable;
uniform sampler2D shoulder : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 boundary;
uniform float half_width;
varying vec3 apron_local;
varying vec3 apron_world;

vec3 blend_verge(vec3 base, vec3 grain_rgb, vec2 face_uv) {
	vec2 p = apron_world.xz;
	float footprint = length(fwidth(apron_world));
	vec4 climate = texture(weather, p / 117.0);
	vec4 tuft = texture(weather, p / 8.73);
	vec4 chips = texture(weather, p / 2.45);
	float wear = dot(tuft.gb - 0.5, vec2(0.47, 0.64)) + (chips.g - 0.5) * 0.46;
	if (half_width == 0.0) {
		// The targets stand against an earthen bank. Leave exposed soil
		// near its foot and irregular patches under the turf on the slope.
		vec3 grass = sward(grain_rgb, climate, tuft, p, footprint);
		float runout = 1.0 - smoothstep(-0.21, 0.75, apron_local.y);
		float dry = smoothstep(0.05, 0.46, 0.44 * runout + wear + 0.28 * (chips.r - 0.5));
		vec3 soil = texture(shoulder, face_uv * 1.6).rgb;
		vec3 face = normalize(cross(dFdx(apron_world), dFdy(apron_world)));
		float slope = 0.62 + 0.38 * abs(face.y);
		return mix(grass * vec3(1.09, 0.88, 0.80), soil * vec3(0.93, 0.77, 0.66), dry) * slope;
	}
	vec2 pt = apron_local.xz;
	float margin;
	if (half_width < 0.0) {
		vec2 inset = min(pt - boundary.xy, boundary.zw - pt);
		margin = min(inset.x, inset.y) * 0.93;
	} else {
		vec2 seg = boundary.zw - boundary.xy;
		float along = dot(pt - boundary.xy, seg) / dot(seg, seg);
		float across = length(pt - boundary.xy - seg * along);
		float end = min(along, 1.0 - along) * length(seg);
		float radius = min(half_width, 1.2);
		margin = min((radius - across) / radius, end / (radius + 0.25)) * 0.88;
	}
	// Keep the apron at grade. Allow the lane, turf and ruts already
	// laid down by TownGround to show through its frayed shoulders.
	float edge = margin + 0.64 * wear - 0.15;
	if (edge < 0.0) {
		discard;
	}
	vec2 bend = vec2(2.40, 1.60) * (climate.r - 0.5) + vec2(0.68, -1.02) * (climate.g - 0.5);
	vec3 grass = sward(texture(shoulder, (p + bend) / 6.0).rgb, climate, tuft, p, footprint);
	vec3 soil = base * vec3(1.13, 1.03, 0.92) * (0.81 + 0.39 * tuft.r);
	return mix(grass, soil, smoothstep(-0.065, 0.44, edge));
}
