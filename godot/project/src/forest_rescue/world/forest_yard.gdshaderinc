// The square is permanently visible. Outlying parts of the physical settlement
// use the same cyclic polar interpolation as CityWalls.radius_at. The last texel
// repeats the first. RG holds metres and fractional metres, without sRGB conversion.
uniform sampler2D fog_yard_tex : filter_linear, repeat_disable;
uniform vec4 fog_yard_info = vec4(0.0); // centre, outer bound, sample count
float yard_outside(vec2 p, float half_extent) {
	float outside = smoothstep(half_extent, half_extent + 2.0, max(abs(p.x), abs(p.y)));
	vec2 d = p - fog_yard_info.xy;
	if (half_extent > 0.0 && outside > 0.0 && fog_yard_info.w > 0.0 &&
			dot(d, d) < fog_yard_info.z * fog_yard_info.z) {
		float f = fract(atan(d.y, d.x) / 6.28318530718) * fog_yard_info.w;
		vec2 uv = vec2((f + 0.5) / (fog_yard_info.w + 1.0), 0.5);
		float radius = dot(textureLod(fog_yard_tex, uv, 0.0).rg, vec2(255.0, 1.0));
		outside *= smoothstep(0.35, 1.75, length(d) - radius);
	}
	return outside;
}
