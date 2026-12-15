shader_type canvas_item;
render_mode unshaded;
// A single translucent pass below the UI. No scene texture copy or depth fetch.
uniform float silence;
uniform float rise;
uniform float pulse;
uniform float fall;
uniform float breach;
void fragment() {
	vec2 v = UV * 2.0 - 1.0;
	float r = dot(v,v);
	float edge = smoothstep(.13,1.82,r);
	vec3 cold = vec3(.024,.052,.072);
	vec3 shade = mix(cold,vec3(.12,.011,.024),silence*.43+rise*.29);
	shade = mix(shade,vec3(.99,.34,.04),breach*.68);
	shade = mix(shade,vec3(.23,.021,.023),pulse*.34);
	float a = edge * (.39+.26*silence+.12*fall+.13*pulse) + silence*.06;
	COLOR = vec4(shade,a);
}
