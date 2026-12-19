// Shared by the original reveal and the I–V surface pass.
uniform float build_t = 1.0;
uniform int build_mode = 0;
uniform float build_top = 6.0;
uniform float drop = 0.9;

varying float shown;

float apply_build_clock(inout vec3 point, float scratch_time, vec2 upgrades) {
	float visibility;
	float key;
	bool leaving = build_mode == 2 || build_mode == 4;
	if (build_mode == 0) {
		key = scratch_time;
	} else if (build_mode == 1) {
		key = upgrades.x <= 0.0001 ? 9.0 : upgrades.x;
	} else if (build_mode == 2) {
		key = upgrades.y;
	} else if (build_mode == 3) {
		key = 0.06 + 0.86 * clamp(point.y / build_top, 0.0, 1.0);
	} else {
		key = 0.04 + 0.26 * (1.0 - clamp(point.y / build_top, 0.0, 1.0));
	}
	if (leaving) {
		visibility = build_t < key ? 1.0 : 0.0;
	} else {
		visibility = build_t >= key ? 1.0 : 0.0;
		float since = build_t - key;
		if (since >= 0.0 && since < 0.03) {
			float s = 1.0 - since / 0.03;
			point.y += drop * s * s;
		}
	}
	return visibility;
}
