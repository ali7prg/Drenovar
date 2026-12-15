shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
varying vec4 tint;
varying vec2 offset;
void vertex() {
	tint=COLOR;
	offset=fract(MODEL_MATRIX[0].xy*2.);
	MODELVIEW_MATRIX=VIEW_MATRIX * mat4(
		vec4(INV_VIEW_MATRIX[0].xyz*length(MODEL_MATRIX[0].xyz),0.),
		vec4(INV_VIEW_MATRIX[1].xyz*length(MODEL_MATRIX[1].xyz),0.),
		INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
float hash(vec2 p) {
	vec3 q = fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
float noise(vec2 p) {
	vec2 f=fract(p);
	f=f*f*(3.-2.*f);
	vec2 i=floor(p);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),
		mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.)),f.x),f.y);
}
void fragment() {
	vec2 p=UV*2.-1.;
	vec2 q=p*2.45+offset;
	float swirl=noise(q)*.6+noise(q*2.53)*.29+noise(q*6.8)*.11;
	float a=max(0.,1.-dot(p,p));
	ALBEDO=tint.rgb*(.54+swirl-.27*p.y);
	ALPHA=a*tint.a*smoothstep(.05,.88,swirl+.28*a);
}
