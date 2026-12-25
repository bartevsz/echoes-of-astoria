shader_type spatial;
// Wspólne zużycie budynków (opcjonalne): mech na płaszczyznach ku górze i u podstawy, wilgoć przy ziemi,
// sadza/zacieki wyżej. Jedna rodzina dla wszystkich materiałów z materials/buildings/worn/.
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 metres_per_tile = vec2(2.0);
uniform bool triplanar = false;
uniform float metallic_value = 0.0;
uniform float moss_amount : hint_range(0.0, 1.0) = 0.5;
uniform float damp_amount : hint_range(0.0, 1.0) = 0.7;
uniform float soot_amount : hint_range(0.0, 1.0) = 0.35;
uniform float rain_wet : hint_range(0.0, 1.0) = 0.6;   // zimny deszcz: płaszczyzny ku niebu i pionowe zacieki
uniform float damp_height = 1.1;     // metry nad podstawą
uniform float soot_start = 2.5;      // metry nad podstawą
uniform bool ground_from_origin = true;
uniform float ground_y = 0.0;        // używane, gdy ground_from_origin = false
uniform vec3 moss_color : source_color = vec3(0.23, 0.27, 0.14);
uniform vec3 soot_color : source_color = vec3(0.08, 0.07, 0.065);

varying vec3 w_pos;
varying vec3 w_nrm;
varying float base_y;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	base_y = ground_from_origin ? MODEL_MATRIX[3].y : ground_y;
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
	vec2 uv = UV * uv_scale;
	if (triplanar) {
		// Dominująca oś (bez mieszania 3 próbek): tanio, wystarcza dla prostopadłościennych brył.
		vec3 a = abs(w_nrm);
		vec2 p = a.y > max(a.x, a.z) ? w_pos.xz : (a.x > a.z ? vec2(-w_pos.z * sign(w_nrm.x), -w_pos.y) : vec2(w_pos.x * sign(w_nrm.z), -w_pos.y));
		uv = p / metres_per_tile;
	}
	vec3 col = texture(albedo_tex, uv).rgb;
	float rough = texture(roughness_tex, uv).r;
	float lum = dot(col, vec3(0.299, 0.587, 0.114));
	float h = w_pos.y - base_y;
	float big = noise(w_pos.xz * 0.9 + w_pos.y * 0.7);
	float fine = noise(w_pos.xz * 5.0 + vec2(w_pos.y * 4.0, -w_pos.y * 3.0));
	float n = big * 0.7 + fine * 0.3;

	float low = 1.0 - smoothstep(0.0, damp_height, h - (big - 0.5) * 0.7);
	float up = smoothstep(0.35, 0.9, w_nrm.y);
	float moss = smoothstep(0.48, 0.70, n + up * 0.18 + low * 0.2 - lum * 0.25) * max(up, low) * moss_amount;
	float streak = noise(vec2((w_pos.x + w_pos.z) * 3.0, w_pos.y * 0.35));
	float soot = smoothstep(0.5, 0.85, streak * 0.6 + big * 0.4) * smoothstep(soot_start, soot_start + 2.0, h) * soot_amount;
	float damp = low * damp_amount;

	// wilgoć po deszczu rozkłada się nierówno: daszki, gzymsy i zacieki mokre, spody (w_nrm.y < 0) suche
	float drip = smoothstep(0.55, 0.8, noise(vec2((w_pos.x - w_pos.z) * 1.7, w_pos.y * 0.22)));
	float sheltered = smoothstep(0.1, 0.6, -w_nrm.y);
	float rain = rain_wet * clamp(up * smoothstep(0.3, 0.7, big) + drip * 0.7 + fine * 0.15, 0.0, 1.0) * (1.0 - sheltered);

	col *= 1.0 - damp * 0.38;
	col *= 1.0 - rain * 0.14;
	col = mix(col, soot_color, soot);
	col = mix(col, moss_color * (0.6 + lum * 1.4), moss);
	ALBEDO = col;
	ROUGHNESS = clamp(mix(rough - damp * 0.18 - rain * 0.28, 0.95, moss), 0.3, 1.0);
	SPECULAR = 0.45;
	METALLIC = metallic_value * (1.0 - moss) * (1.0 - soot);
	NORMAL_MAP = texture(normal_tex, uv).rgb;
}
