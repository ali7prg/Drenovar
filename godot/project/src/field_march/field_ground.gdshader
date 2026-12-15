shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

// Build 1035 field march: a mark lying on the ground (the selection circle): the soldiers standing on it hide it.
#include "res://src/field_march/field_ground.gdshaderinc"
