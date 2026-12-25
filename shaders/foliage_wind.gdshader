shader_type spatial;
render_mode cull_disabled;

// Lekki shader wiatru dla 3D trawy, polnych kwiatów, wrzosów, paproci i trzcin (MultiMeshInstance3D).
// Wierzchołki wyżej kołyszą się na wietrze; opcjonalny kolor wierzchołków barwi płatki kwiatów i źdźbła.

#include "res://shaders/vegetation_lighting.gdshaderinc"

uniform vec3 base_color : source_color = vec3(0.11, 0.16, 0.08);
uniform vec3 tip_color : source_color = vec3(0.24, 0.30, 0.14);
uniform float wind_speed = 1.65;
uniform float wind_strength = 0.11;
uniform float wetness = 0.45;
uniform float vertex_color_mix : hint_range(0.0, 1.0) = 0.0;
// Ile normalnej źdźbła przechylić ku górze (mniej czarnych „pleców”).
uniform float normal_up_mix : hint_range(0.0, 1.0) = 0.65;

varying float v_height_frac;
varying vec3 v_vcol;

void vertex() {
	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_height_frac = clamp(VERTEX.y / 0.85, 0.0, 1.0);
	vec3 vl = vl_vertex(VERTEX, world_origin, length(MODEL_MATRIX[1].xyz));
	v_h = vl.x;
	v_density = vl.y;
	v_tint = vl.z;
	float sway_mask = v_height_frac * v_height_frac;
	float phase = world_origin.x * 0.27 + world_origin.z * 0.21 + TIME * wind_speed;
	float gust = sin(phase) * 0.65 + sin(phase * 2.13 + world_origin.x * 0.09) * 0.35;
	VERTEX.x += gust * wind_strength * sway_mask;
	VERTEX.z += cos(phase * 0.85) * wind_strength * 0.55 * sway_mask;

	v_vcol = COLOR.rgb;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 grad_col = mix(base_color, tip_color, v_height_frac);
	vec3 col = mix(grad_col, v_vcol, vertex_color_mix);
	col *= mix(0.84, 1.18, v_tint);
	// Ciemniejsza, wilgotna podstawa u styku z gruntem; reszta cienia w AO i light().
	ALBEDO = col * vl_albedo_shade(v_h, v_density);
	AO = vl_ao(v_h, v_density);
	NORMAL = normalize(mix(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz, normal_up_mix));
	ROUGHNESS = mix(0.82, 0.36, wetness * (1.0 - v_height_frac * 0.4));
	SPECULAR = mix(0.24, 0.52, wetness);
}

#include "res://shaders/vegetation_light.gdshaderinc"
