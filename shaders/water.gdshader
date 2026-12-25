shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Woda wyspy „Terra Incognita”: kolor niebiesko-zielony ciemniejący z głębokością (bufor głębi),
// fresnel + odbicie nieba (niska szorstkość), dwie przesuwane warstwy proceduralnych fal w normalnych
// (bez tekstur, bez widocznego kafelkowania), piana na linii brzegu z różnicy głębokości.

uniform vec4 shallow_color : source_color = vec4(0.22, 0.30, 0.29, 0.42);
uniform vec4 deep_color : source_color = vec4(0.06, 0.1, 0.11, 0.95);
uniform float depth_fade_m = 4.0;
uniform float roughness_value : hint_range(0.0, 1.0) = 0.14;
uniform float wave_strength : hint_range(0.0, 2.0) = 0.3;
uniform float wave_scale_a = 0.09;
uniform float wave_scale_b = 0.31;
uniform vec2 wave_dir_a = vec2(0.7, 0.4);
uniform vec2 wave_dir_b = vec2(-0.35, 0.6);
uniform vec4 foam_color : source_color = vec4(0.88, 0.9, 0.9, 1.0);
uniform float foam_width_m = 1.1;
uniform float foam_strength : hint_range(0.0, 1.0) = 0.4;
uniform float foam_max_dist_m = 120.0;
uniform float fresnel_power = 5.0;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;

varying vec3 v_world;

// Gradientowy szum 2D (wartość + pochodne liczone różnicami) — bez tekstur.
vec2 hash2(vec2 p) {
	p = vec2(dot(p, vec2(127.1, 311.7)), dot(p, vec2(269.5, 183.3)));
	return -1.0 + 2.0 * fract(sin(p) * 43758.5453);
}

float gnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = dot(hash2(i), f);
	float b = dot(hash2(i + vec2(1.0, 0.0)), f - vec2(1.0, 0.0));
	float c = dot(hash2(i + vec2(0.0, 1.0)), f - vec2(0.0, 1.0));
	float d = dot(hash2(i + vec2(1.0, 1.0)), f - vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float wave_h(vec2 p, float t) {
	// Dwie warstwy w różnych skalach i kierunkach; obrót drugiej łamie powtarzalność.
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	float h = gnoise(p * wave_scale_a + wave_dir_a * t * 0.05);
	// Ostre grzbiety (1 - |szum|) dla drobnej warstwy — mniej „galaretowate” fale.
	h += 0.45 * (1.0 - abs(gnoise(rot * p * wave_scale_b + wave_dir_b * t * 0.09)) * 2.0);
	return h;
}

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Głębokość wody pod pikselem: odległość widokowa między powierzchnią a dnem.
	float depth_raw = texture(depth_tex, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, depth_raw, 1.0);
	vec4 view_bottom = INV_PROJECTION_MATRIX * ndc;
	view_bottom.xyz /= view_bottom.w;
	float water_depth = clamp(VERTEX.z - view_bottom.z, 0.0, 1000.0);
	float t = 1.0 - exp(-water_depth / depth_fade_m);
	vec4 col = mix(shallow_color, deep_color, t);

	// Normalne z fal (różnice skończone), słabsze w oddali, by uniknąć migotania.
	vec2 p = v_world.xz;
	float e = 0.5;
	float hx = wave_h(p + vec2(e, 0.0), TIME) - wave_h(p - vec2(e, 0.0), TIME);
	float hz = wave_h(p + vec2(0.0, e), TIME) - wave_h(p - vec2(0.0, e), TIME);
	float dist_fade = clamp(1.0 - length(VERTEX) / 400.0, 0.25, 1.0);
	vec3 wn = normalize(vec3(-hx * wave_strength * dist_fade * 4.0, 1.0, -hz * wave_strength * dist_fade * 4.0));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	// Piana: pas przy brzegu, rozbity szumem, żeby linia nie była równa.
	// Miękki pas piany: dwie skale szumu łamią brzeg, intensywność rośnie łagodnie ku linii wody.
	float foam_noise = gnoise(p * 0.6 + vec2(TIME * 0.12, 0.0)) * 0.5 + 0.5;
	float foam_fine = gnoise(p * 3.1 - vec2(0.0, TIME * 0.2)) * 0.5 + 0.5;
	float edge = water_depth / (foam_width_m * (0.5 + foam_noise));
	float foam = pow(clamp(1.0 - edge, 0.0, 1.0), 2.0) * smoothstep(0.25, 0.75, foam_fine + (1.0 - edge) * 0.4);
	foam *= foam_strength;
	foam *= step(0.001, water_depth);
	// Piana tylko w pobliżu kamery — dalej precyzja bufora głębi daje plamy.
	foam *= 1.0 - smoothstep(foam_max_dist_m * 0.6, foam_max_dist_m, length(VERTEX));

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), fresnel_power);
	ALBEDO = mix(col.rgb * (1.0 - fresnel * 0.6), foam_color.rgb, foam);
	// Przy samej linii brzegu woda zanika — brak twardej krawędzi przecięcia z terenem.
	float shore_fade = smoothstep(0.0, 0.25, water_depth);
	ALPHA = clamp(max(col.a + fresnel * 0.5, foam), 0.0, 0.98) * shore_fade;
	ROUGHNESS = mix(roughness_value, 0.7, foam);
	METALLIC = 0.0;
	SPECULAR = 0.5 + fresnel * 0.5;
}
