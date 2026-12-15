shader_type spatial;
render_mode cull_disabled;
uniform sampler2D garnet : source_color, filter_linear_mipmap;
uniform sampler2D glow : source_color, filter_linear_mipmap;
uniform float gain = 1.0;
uniform float pairs = 4.0;
void fragment() {
 float lit = smoothstep(0., .88, pairs - round(COLOR.r * 3.));
 vec3 stone = texture(garnet,UV).rgb;
 ALBEDO = stone * mix(.042, .84,lit);
 ROUGHNESS = .145;
 METALLIC = .21;
 float f = pow(1.-abs(dot(normalize(NORMAL),normalize(VIEW))), 2.0);
 EMISSION = (texture(glow,UV).rgb + vec3(.30,.001,.008)*f)*lit*gain;
}
