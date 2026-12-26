shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

// Powłoka słomy na stogu: grube źdźbła ułożone wzdłuż stożka, wyżej coraz rzadsze (poszarpany brzeg).
// CUSTOM0 = pozycja spoczynkowa + grubość warstwy; TANGENT = kierunek źdźbła w dół zbocza.

#include "straw_common.gdshaderinc"

uniform float layer : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D strand_tex : filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 thatch_color : source_color = vec3(0.6, 0.45, 0.2);

varying vec3 v_rest;
varying vec3 v_dir;

void vertex() {
	v_rest = CUSTOM0.xyz;
	float len = CUSTOM0.w;
	VERTEX += NORMAL * (len * layer + 0.003) + TANGENT * len * 1.4 * layer * layer
			+ straw_tremble(v_rest, layer, MODEL_MATRIX);
	v_dir = normalize((MODELVIEW_MATRIX * vec4(TANGENT, 0.0)).xyz);
}

// x = obwód w powtórzeniach (12 na okrąg, więc szew się zgadza), y = w dół
vec2 straw_uv(vec3 p, float shift) {
	return vec2(atan(p.z, p.x) / TAU * 12.0 + shift, -p.y / 0.62 + shift * 1.7);
}

void fragment() {
	float band = step(0.5, v_rest.y) * step(v_rest.y, 1.22);
	vec2 s = texture(strand_tex, straw_uv(v_rest, band * 0.37)).rg;
	float lock = texture(strand_tex, straw_uv(v_rest, 0.71) * vec2(0.4167, 0.5)).r;
	float fine = 1.0 - smoothstep(0.006, 0.022, length(fwidth(v_rest)));
	if (layer > 0.0 && mix(0.34, s.g, fine) < 0.1 + layer * 0.72) {
		discard;
	}
	float shade = mix(1.0, 0.25 + 1.15 * s.r, fine) * (0.82 + 0.3 * lock);
	ALBEDO = mix(straw_color, thatch_color, band) * shade * mix(0.72, 1.16, layer);
	ROUGHNESS = 0.85;
	SPECULAR = 0.1;
}

void light() {
	strand_light(NORMAL, v_dir, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, 0.5 + 0.5 * layer, 20.0, 0.03, 0.06, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
