shader_type spatial;
render_mode blend_mix, unshaded, depth_draw_never, cull_back;

// Błysk przy trafieniu (Z3.5): czerwona nakładka (material_overlay) na modelu wroga na ~0,11 s.
// Sterowanie per-instancja: set_instance_shader_parameter("flash_amount", 0..1).

instance uniform float flash_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec4 flash_color : source_color = vec4(0.92, 0.12, 0.08, 0.90);

void fragment() {
	ALBEDO = flash_color.rgb;
	ALPHA = clamp(flash_amount, 0.0, 1.0) * flash_color.a;
}
