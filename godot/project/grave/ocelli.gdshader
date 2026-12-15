shader_type spatial;
render_mode cull_disabled;
uniform sampler2D garnet : source_color, filter_linear_mipmap;
uniform sampler2D glow : source_color, filter_linear_mipmap;
uniform float gain = 1.0;
uniform float pairs = 4.0;
void fragment() {
	float lit = smoothstep(0., .88, pairs - round(COLOR.r * 3.));
	vec3 stone = texture(garnet,UV).rgb;
	vec3 n=normalize(NORMAL);
	float f=pow(1.-clamp(abs(dot(n,normalize(VIEW))),0.,1.),2.);
	float glint=pow(max(dot(n,normalize(vec3(-.36,.49,.8))),0.),18.);
	ALBEDO = stone * mix(.026, .48,lit);
	ROUGHNESS = .105;
	METALLIC = .32;
	EMISSION = (texture(glow,UV).rgb*vec3(.86,.28,.39)+vec3(.53,.002,.017)*f)*lit*gain
		+vec3(1.,.68,.61)*glint*(.07+.94*lit);
}
