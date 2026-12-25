shader_type spatial;
// Siatka środkowa drzew i krzewów: kolory wierzchołków jak model, szorstkość i odblask jak jego materiały.
render_mode cull_back;

#include "res://shaders/veg_lod.gdshaderinc"

void vertex() {
	float d = distance(MAIN_CAM_INV_VIEW_MATRIX[3].xyz, (MODEL_MATRIX * vec4(center, 1.0)).xyz);
	// Poza zasięgiem cała instancja zapada się w punkt (bliżej rysuje ją model, dalej impostor).
	if (d < near_end - margin || d >= far_begin) {
		VERTEX = center;
	}
}

void fragment() {
	ALBEDO = mix(pow((COLOR.rgb + vec3(0.055)) / 1.055, vec3(2.4)), COLOR.rgb / 12.92, lessThan(COLOR.rgb, vec3(0.04045)));
	ROUGHNESS = 0.8;
	SPECULAR = 0.35;
}
