shader_type spatial;
// Impostor drzewa lub krzewu: kwadrat obracany do kamery w układzie rośliny (skala i obrót instancji zostają),
// widok z atlasu wg azymutu i elewacji, normalne z atlasu (układ obiektu), więc słońce, niebo i mgła działają
// jak na modelu.
render_mode cull_disabled;

#include "res://shaders/veg_lod.gdshaderinc"

uniform sampler2D albedo_atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D normal_atlas : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform float radius;

const float AZIMUTHS = 8.0;
const float ROWS = 3.0;
const float ELEVATION_STEP = 0.5235988;

varying flat vec2 cell;
varying flat mat3 object_to_view;

void vertex() {
	vec3 eye = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	float d = distance(eye, (MODEL_MATRIX * vec4(center, 1.0)).xyz);
	vec3 dir = normalize((inverse(MODEL_MATRIX) * vec4(eye, 1.0)).xyz - center);
	float az = atan(dir.x, dir.z);
	float el = clamp(asin(dir.y), 0.0, ELEVATION_STEP * (ROWS - 1.0));
	cell = vec2(mod(floor(az / TAU * AZIMUTHS + 0.5), AZIMUTHS), floor(el / ELEVATION_STEP + 0.5));
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), dir));
	vec3 up = cross(dir, right);
	mat3 basis = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX);
	object_to_view = mat3(normalize(basis[0]), normalize(basis[1]), normalize(basis[2]));
	VERTEX = center + (right * VERTEX.x + up * VERTEX.y) * radius;
	NORMAL = dir;
	if (d < far_begin) {
		VERTEX = center;
	}
}

void fragment() {
	vec2 uv = (cell + clamp(UV, vec2(0.006), vec2(0.994))) / vec2(AZIMUTHS, ROWS);
	vec4 albedo = texture(albedo_atlas, uv);
	ALPHA = albedo.a;
	ALPHA_SCISSOR_THRESHOLD = 0.45;
	ALBEDO = albedo.rgb;
	NORMAL = normalize(object_to_view * (texture(normal_atlas, uv).rgb * 2.0 - 1.0));
	ROUGHNESS = 0.8;
	SPECULAR = 0.35;
}
