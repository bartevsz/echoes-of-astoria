shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled;

// Kępki źdźbeł na dolnych brzegach strzechy i przy ziemi oraz pojedyncze sterczące źdźbła.
// UV = atlas kępek (v = 0 u nasady); UV.x < 0 = pojedyncze źdźbło bez tekstury. UV2.x = 0..1 od nasady.

#include "straw_common.gdshaderinc"

uniform sampler2D card_tex : filter_linear_mipmap_anisotropic, repeat_disable;

varying vec3 v_dir;

void vertex() {
	VERTEX += straw_tremble(CUSTOM0.xyz, UV2.x, MODEL_MATRIX);
	v_dir = normalize((MODELVIEW_MATRIX * vec4(TANGENT, 0.0)).xyz);
}

void fragment() {
	float shade = 0.95;
	if (UV.x >= 0.0) {
		vec4 t = texture(card_tex, UV);
		float lod = textureQueryLod(card_tex, UV).y;
		if (t.a < mix(0.5, 0.2, clamp(lod / 3.0, 0.0, 1.0))) {
			discard;
		}
		shade = 0.25 + 1.15 * t.r;
	}
	ALBEDO = COLOR.rgb * shade * mix(0.8, 1.15, UV2.x); // COLOR = barwa warstwy (liniowa)
	// obie strony świecą jak wierzch kępki, bez czarnych kart od spodu
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	ROUGHNESS = 0.85;
	SPECULAR = 0.1;
}

void light() {
	strand_light(NORMAL, v_dir, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, 0.8, 20.0, 0.03, 0.06, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
