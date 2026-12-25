shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled;

// Kosmyki na sylwetce (kark, grzbiet, ogon, portki): karty widoczne tylko tam, gdzie powierzchnia
// jest prawie bokiem do oka, więc na wprost nie widać „doklejonych” płatków.
// UV = atlas kosmyków (v = 1 u nasady), UV2 = barwa z tekstury ciała, CUSTOM0.w = długość.

#include "res://shaders/fur_common.gdshaderinc"

uniform sampler2D tuft_tex : filter_linear_mipmap_anisotropic, repeat_disable;

varying vec3 v_normal;
varying vec3 v_dir;

void vertex() {
	float h = 1.0 - UV.y;
	float mane = CUSTOM1.z;
	float bristle = fur_state.x * mane;
	float len = CUSTOM0.w * fur_state.z;
	// zjeżenie unosi końce, mokre przyklepuje
	VERTEX += NORMAL * len * h * (0.7 * bristle - 0.25 * fur_state.y);
	VERTEX += fur_motion(VERTEX, len, h, MODEL_MATRIX);
	v_normal = normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_dir = normalize((MODELVIEW_MATRIX * vec4(TANGENT + NORMAL * (0.5 + bristle), 0.0)).xyz);
}

void fragment() {
	vec4 t = texture(tuft_tex, UV);
	float facing = abs(dot(normalize(v_normal), VIEW));
	float hide = smoothstep(0.14, 0.48, facing);
	// próg maleje z mipmapą, żeby kosmyk nie znikał i nie migotał z dalsza
	float lod = textureQueryLod(tuft_tex, UV).y;
	float cut = mix(0.42, 0.2, clamp(lod / 3.0, 0.0, 1.0)) + hide * 0.8 + (1.0 - fur_state.z) * 0.8;
	if (t.a < cut) {
		discard;
	}
	float h = 1.0 - UV.y;
	ALBEDO = fur_color(texture(albedo_tex, UV2).rgb, h * 0.7) * mix(0.65, 1.4, smoothstep(0.3, 0.95, t.r));
	NORMAL = normalize(v_normal);
	ROUGHNESS = mix(0.95, 0.82, fur_state.y);
	SPECULAR = 0.1;
	EMISSION = vec3(0.92, 0.12, 0.08) * flash_amount * 0.55;
	ALBEDO *= 1.0 - 0.6 * flash_amount;
}

void light() {
	fur_light(NORMAL, v_dir, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, 1.0 - UV.y, fur_state.y, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
