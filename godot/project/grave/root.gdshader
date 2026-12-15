shader_type spatial;
render_mode cull_disabled;
varying vec4 ember;
void vertex() { ember = COLOR; }
void fragment() {
	// The fork shares bark grain with the trunk but breaks its glowing seams.
	float v=UV.y;
	float u=UV.x+0.023*sin(15.*v)+0.017*sin(27.*v+UV.x*5.);
	float grain=.5+.5*sin(u*69.115+sin(v*9.)+.61*sin(u*25.13));
	float filaments=.5+.5*cos(17.*v+u*131.94+1.6*sin(5.*v+u*12.));
	float scar=smoothstep(.82,.98,grain)*(.28+.72*filaments);
	vec3 wood=mix(vec3(.028,.009,.004),vec3(.21,.076,.019),grain*.73+filaments*.27);
	ALBEDO=wood*(.55+.45*v);
	ROUGHNESS=.79;
	EMISSION=ember.rgb*scar*(.35+v)*3.7;
}
