shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;

// Build 1035 field march: a mark drawn over everything (the tapped spot, the destination ring, the drag line and
// the order's arrows), like the march arrows: a tree crown or a roof in front never hides it.
#include "res://src/field_march/field_ground.gdshaderinc"
