shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Rekwizyty o płaskim kolorze stojące pod gołym niebem: detal z assets/textures/world_detail (triplanar w układzie
// modelu) i deszcz zależny od kierunku: wierzchy i pionowe zacieki mokre i lśniące, spody suche.
uniform vec3 albedo_color : source_color = vec3(0.5);
uniform bool use_vertex_color = false;
uniform float metallic_value = 0.0;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.9;
uniform float specular_value : hint_range(0.0, 1.0) = 0.45;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_m = 1.0;
uniform float normal_scale = 0.9;
uniform float rain_wet : hint_range(0.0, 1.0) = 0.7;

varying vec3 v_pos;
varying vec3 v_nrm;
varying vec3 v_world;
varying float v_up;

void vertex() {
	v_pos = VERTEX / tile_m;
	v_nrm = NORMAL;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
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
	vec3 n = normalize(v_nrm);
	vec3 w = pow(abs(n), vec3(4.0));
	w /= w.x + w.y + w.z;
	float rough = texture(rough_tex, v_pos.zy).r * w.x + texture(rough_tex, v_pos.xz).r * w.y + texture(rough_tex, v_pos.xy).r * w.z;
	vec2 a = texture(normal_tex, v_pos.zy).xy * 2.0 - 1.0;
	vec2 b = texture(normal_tex, v_pos.xz).xy * 2.0 - 1.0;
	vec2 c = texture(normal_tex, v_pos.xy).xy * 2.0 - 1.0;
	vec3 bump = vec3(0.0, a.y, a.x) * w.x + vec3(b.x, 0.0, b.y) * w.y + vec3(c.x, c.y, 0.0) * w.z;
	vec3 obj_n = normalize(n + bump * normal_scale) * (FRONT_FACING ? 1.0 : -1.0);   // płaty dwustronne (płótno, źdźbła)
	NORMAL = normalize((VIEW_MATRIX * vec4(MODEL_NORMAL_MATRIX * obj_n, 0.0)).xyz);

	float big = noise(v_world.xz * 1.3 + v_world.y * 0.9);
	float drip = smoothstep(0.55, 0.82, noise(vec2((v_world.x - v_world.z) * 3.1, v_world.y * 0.4)));
	float sheltered = smoothstep(0.1, 0.55, -v_up);
	float wet = rain_wet * clamp(smoothstep(0.3, 0.85, v_up) * smoothstep(0.2, 0.65, big) + drip * 0.55, 0.0, 1.0) * (1.0 - sheltered);
	vec3 col = albedo_color;
	if (use_vertex_color) {
		col *= COLOR.rgb;
	}
	ALBEDO = col * (1.0 - 0.16 * wet);
	ROUGHNESS = clamp(rough * roughness_value - 0.32 * wet, 0.3, 1.0);
	METALLIC = metallic_value;
	SPECULAR = specular_value;
}
