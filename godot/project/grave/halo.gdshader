shader_type spatial;
render_mode blend_add, unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
// Keep the light shaft camera-facing even when the encounter frame rotates.
varying vec4 tint;
void vertex() {
	tint=COLOR;
	MODELVIEW_MATRIX=VIEW_MATRIX * mat4(
		vec4(INV_VIEW_MATRIX[0].xyz*length(MODEL_MATRIX[0].xyz),0.),
		vec4(INV_VIEW_MATRIX[1].xyz*length(MODEL_MATRIX[1].xyz),0.),
		INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	vec2 p=UV*2.-1.;
	float r2=dot(p,p);
	float edge=max(0.,1.-r2);
	float halo=edge*edge/(1.+11.*r2);
	ALBEDO=tint.rgb*2.1;
	ALPHA=tint.a*halo;
}
