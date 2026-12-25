shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

// Shader terenu wyspy „Terra Incognita”: mieszanie 4 warstw PBR splatmapą
// (R = trawa, G = ściółka leśna, B = skała, A = piasek) z wyraźnym efektem mokrości
// (mokre brzegi, koryta rzek, deszczowe kałuże na równinach i wilgotne skały).

uniform sampler2D splat_map : filter_linear, repeat_disable;
uniform sampler2D water_map : filter_linear, repeat_disable;
uniform sampler2D grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec2 world_size = vec2(2048.0, 1151.0);
uniform float tile_meters = 6.0;
uniform float rock_tile_meters = 9.0;
uniform float normal_strength = 0.85;
uniform float snow_line = 118.0;
uniform float wetness_strength = 0.90;
uniform float puddle_threshold = 0.54;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec4 triplanar(sampler2D tex, vec3 wp, vec3 wn, float tile) {
	vec3 b = pow(abs(wn), vec3(4.0));
	b /= (b.x + b.y + b.z + 0.0001);
	vec4 x = texture(tex, wp.zy / tile);
	vec4 y = texture(tex, wp.xz / tile);
	vec4 z = texture(tex, wp.xy / tile);
	return x * b.x + y * b.y + z * b.z;
}

void fragment() {
	vec2 map_uv = v_world_pos.xz / world_size + 0.5;
	vec4 w = texture(splat_map, map_uv);
	float wsum = w.r + w.g + w.b + w.a + 0.0001;
	w /= wsum;

	vec2 uv = v_world_pos.xz / tile_meters;
	vec2 uv_far = v_world_pos.xz / (tile_meters * 7.3);
	float macro_mix = texture(grass_albedo, uv_far).g;
	float puddle_noise = texture(rock_albedo, v_world_pos.xz / 28.0).r;

	vec3 g_col = mix(texture(grass_albedo, uv).rgb, texture(grass_albedo, uv_far).rgb * 1.15, 0.35);
	vec3 f_col = mix(texture(forest_albedo, uv).rgb, texture(forest_albedo, uv_far).rgb * 1.2, 0.3);
	vec3 s_col = texture(sand_albedo, uv * 0.8).rgb;
	vec3 r_col = triplanar(rock_albedo, v_world_pos, v_world_normal, rock_tile_meters).rgb;

	vec3 albedo = g_col * w.r + f_col * w.g + r_col * w.b + s_col * w.a;
	albedo *= mix(0.88, 1.12, macro_mix);

	// Mokrość terenu: brzegi morza/jezior, otoczenie rzek (water_map), kałuże deszczowe na płaskim i wilgotne skały.
	float shore_wet = smoothstep(3.6, -0.2, v_world_pos.y);
	float w_c = texture(water_map, map_uv).r;
	float w_halo = max(
		max(texture(water_map, map_uv + vec2(0.004, 0.0)).r, texture(water_map, map_uv - vec2(0.004, 0.0)).r),
		max(texture(water_map, map_uv + vec2(0.0, 0.005)).r, texture(water_map, map_uv - vec2(0.0, 0.005)).r)
	);
	float river_wet = clamp(max(w_c, w_halo * 0.85) * 1.3, 0.0, 1.0);
	float flatness = smoothstep(0.85, 0.985, v_world_normal.y);
	float lowland = smoothstep(38.0, 6.0, v_world_pos.y);
	float puddle_mask = smoothstep(puddle_threshold, puddle_threshold + 0.14, puddle_noise * 0.65 + macro_mix * 0.35) * flatness * lowland;
	float rock_damp = w.b * 0.42;

	float snow = smoothstep(snow_line, snow_line + 14.0, v_world_pos.y) * smoothstep(0.55, 0.85, v_world_normal.y);
	float wet = clamp((max(max(shore_wet, river_wet), puddle_mask) + rock_damp + 0.18) * wetness_strength, 0.0, 1.0) * (1.0 - snow);

	// Mokre powierzchnie są wyraźnie ciemniejsze, gładkie i silnie odbijają światło słońca oraz pochodni.
	albedo *= mix(1.0, 0.48, wet);
	albedo = mix(albedo, vec3(0.82, 0.85, 0.90), snow);
	ALBEDO = albedo;

	vec3 n_g = texture(grass_normal, uv).xyz * 2.0 - 1.0;
	vec3 n_f = texture(forest_normal, uv).xyz * 2.0 - 1.0;
	vec3 n_s = texture(sand_normal, uv * 0.8).xyz * 2.0 - 1.0;
	vec3 n_r = triplanar(rock_normal, v_world_pos, v_world_normal, rock_tile_meters).xyz * 2.0 - 1.0;
	vec3 n_ts = n_g * w.r + n_f * w.g + n_r * w.b + n_s * w.a;

	// W stojących kałużach normalna wygładza się do lustra wody.
	float n_scale = normal_strength * mix(1.0, 0.22, puddle_mask * wetness_strength);
	vec3 wn = normalize(v_world_normal + (vec3(1.0, 0.0, 0.0) * n_ts.x + vec3(0.0, 0.0, 1.0) * n_ts.y) * n_scale);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	float rough = 0.84 * w.r + 0.88 * w.g + 0.74 * w.b + 0.90 * w.a;
	rough = mix(rough, 0.07, wet);
	ROUGHNESS = mix(rough, 0.55, snow);
	SPECULAR = mix(0.40, 0.88, wet);
}
