shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
varying vec4 tint;
void vertex() {
 tint=COLOR;
 MODELVIEW_MATRIX=VIEW_MATRIX * mat4(vec4(INV_VIEW_MATRIX[0].xyz*length(MODEL_MATRIX[0].xyz),0.),
 vec4(INV_VIEW_MATRIX[1].xyz*length(MODEL_MATRIX[1].xyz),0.), INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
 vec2 p=UV*2.-1.;
 float a=max(0.,1.-dot(p,p));
 float n=.77+.12*sin(p.x*14.+sin(13.*p.y))+.1*cos(p.y*24.+sin(19.*p.x));
 ALBEDO=tint.rgb;
 ALPHA=a*a*tint.a*n;
}
