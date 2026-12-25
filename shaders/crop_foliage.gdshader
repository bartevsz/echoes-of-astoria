shader_type spatial;
render_mode cull_disabled;

// Rośliny uprawne (CropPlot): kolor z wierzchołków, wiatr, oświetlenie od góry po obu stronach liścia
// (bez czarnych sylwetek od strony „pleców”) i udawany ray tracing w łanie (vegetation_*.gdshaderinc).

#include "res://shaders/vegetation_lighting.gdshaderinc"

uniform float wind_speed = 1.65;
uniform float wind_strength = 0.07;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 vl = vl_vertex(VERTEX, origin, length(MODEL_MATRIX[1].xyz));
	v_h = vl.x;
	v_density = vl.y;
	v_tint = vl.z;
	float h = clamp(VERTEX.y / 0.85, 0.0, 1.0);
	float phase = (origin.x + VERTEX.x) * 0.27 + (origin.z + VERTEX.z) * 0.21 + TIME * wind_speed;
	float gust = sin(phase) * 0.65 + sin(phase * 2.13) * 0.35;
	VERTEX.x += gust * wind_strength * h * h;
	VERTEX.z += cos(phase * 0.85) * wind_strength * 0.55 * h * h;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	ALBEDO = COLOR.rgb * mix(0.88, 1.14, v_tint) * vl_albedo_shade(v_h, v_density);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
	AO = vl_ao(v_h, v_density);
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
}

#include "res://shaders/vegetation_light.gdshaderinc"
