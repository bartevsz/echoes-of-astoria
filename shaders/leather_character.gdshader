shader_type spatial;
// Skóra na postaciach, wariant z brudem (materials/leather/worn i character). UV siatki w METRACH.
// grime_amount > 0: błoto przy butach i ciemny brud ku dołom ubrania (wysokość w przestrzeni modelu,
// origin modelu u stóp). tint_amount > 0: odcień z koloru wierzchołków, jak w strojach przeciwników.
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 metres_per_tile = vec2(0.5);
uniform vec3 tex_mean = vec3(0.1, 0.05, 0.03); // średni kolor tekstury (liniowy)
uniform float tint_amount : hint_range(0.0, 1.0) = 0.0; // 0 = kolory atlasu, 1 = atlas * kolor wierzchołka
uniform float grime_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec3 grime_color : source_color = vec3(0.16, 0.12, 0.08);

varying vec3 model_pos;

void vertex() {
	model_pos = VERTEX;
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}

void fragment() {
	vec2 uv = UV / metres_per_tile;
	vec3 col = texture(albedo_tex, uv).rgb * mix(vec3(1.0), COLOR.rgb, tint_amount);
	float rough = texture(roughness_tex, uv).r;
	// Szum w UV (przyklejony do ubrania), wysokość z modelu.
	float big = noise(UV * 7.0);
	float fine = noise(UV * 29.0);
	float mud = (1.0 - smoothstep(0.08, 0.5, model_pos.y - (big - 0.5) * 0.25)) * grime_amount;
	float dirt = smoothstep(0.45, 0.8, big * 0.65 + fine * 0.35) * (1.0 - smoothstep(0.5, 1.15, model_pos.y)) * grime_amount;
	col *= 1.0 - dirt * 0.4;
	col = mix(col, grime_color * (0.7 + fine * 0.6), mud * 0.75);
	ALBEDO = col;
	ROUGHNESS = clamp(mix(rough, 0.95, max(mud, dirt)), 0.0, 1.0);
	NORMAL_MAP = texture(normal_tex, uv).rgb;
}
