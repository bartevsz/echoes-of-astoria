shader_type spatial;
// Słupy mostku: okorowane pale, słoje pionowo, czoło ze słojami, przy wodzie ciemne, mokre i omszone.
// COLOR.r = 1 na czole (górze i dole), UV2 = położenie względem osi słupa (jednostki modelu).
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D grain_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_m = 1.1;
uniform float rain_wet : hint_range(0.0, 1.0) = 0.7;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 moss_color : source_color = vec3(0.16, 0.2, 0.08);
uniform float water_above_origin = 0.07;

varying vec3 o_pos;
varying vec3 o_nrm;
varying vec3 v_world;
varying float over_water;
varying vec2 axis_off;

void vertex() {
	vec3 s = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	o_pos = VERTEX * s;
	o_nrm = NORMAL;
	axis_off = UV2 * s.xz;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	over_water = v_world.y - MODEL_MATRIX[3].y - water_above_origin;
}

float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.11, 0.17, 0.13));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
			mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void fragment() {
	vec3 n = normalize(o_nrm) * (FRONT_FACING ? 1.0 : -1.0);
	float cap = step(0.5, COLOR.r);
	vec2 w = pow(abs(n.xz), vec2(6.0)) + 1e-4;
	w /= w.x + w.y;
	vec2 ux = vec2(o_pos.y, o_pos.z) / tile_m;            // ściany ±x: słoje pionowo
	vec2 uz = vec2(o_pos.y, o_pos.x + 0.37) / tile_m;     // ściany ±z
	vec3 col = texture(grain_albedo, ux).rgb * w.x + texture(grain_albedo, uz).rgb * w.y;
	vec2 tx = texture(grain_normal, ux).xy * 2.0 - 1.0;
	vec2 tz = texture(grain_normal, uz).xy * 2.0 - 1.0;
	vec3 bump = vec3(0.0, tx.x, -tx.y) * w.x + vec3(-tz.y, tz.x, 0.0) * w.y;
	col *= 0.95 + 0.25 * smoothstep(0.55, 0.75, noise(o_pos * vec3(9.0, 1.3, 9.0)));    // pasy po korowaniu
	if (cap > 0.5) {
		float r = length(axis_off) + (noise(o_pos * 14.0) - 0.5) * 0.02;
		float ring = smoothstep(0.55, 1.0, sin(r * 290.0));
		float a = atan(axis_off.y, axis_off.x);
		float crack = smoothstep(0.93, 0.99, sin(a * 5.0 + noise(o_pos * 7.0) * 4.0)) * smoothstep(0.02, 0.1, r);
		col = vec3(0.115, 0.082, 0.052) * (1.0 - 0.45 * ring) * (1.0 - 0.7 * crack);
		bump = vec3(0.0);
	}
	float big = noise(o_pos * 2.2);
	float mid = noise(o_pos * 6.0 + 7.0);
	float fine = noise(o_pos * 30.0);
	col *= tint * (0.82 + 0.34 * big);
	float low = 1.0 - smoothstep(0.02, 0.6, over_water + (mid - 0.5) * 0.3);
	float moss = smoothstep(0.62, 0.8, big * 0.4 + mid * 0.35 + fine * 0.25 + low * 0.28 + cap * 0.08) * 0.85;
	col *= 1.0 - 0.55 * low;
	col = mix(col, moss_color * (0.6 + 0.8 * fine), moss);
	float up = normalize(MODEL_NORMAL_MATRIX * n).y;
	float drip = smoothstep(0.55, 0.82, noise(vec3((v_world.x - v_world.z) * 3.1, v_world.y * 0.4, 0.0)));
	float wet = max(low, rain_wet * clamp(smoothstep(0.3, 0.85, up) * smoothstep(0.2, 0.65, big) + drip * 0.55, 0.0, 1.0));
	ALBEDO = col * (1.0 - 0.16 * wet);
	ROUGHNESS = clamp(mix(0.92 - 0.34 * wet, 0.96, moss), 0.35, 1.0);
	SPECULAR = 0.38;
	NORMAL = normalize(mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX) * normalize(n + bump * 0.8));
}
