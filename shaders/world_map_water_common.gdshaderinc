// Wspólny kod wody mapy world.blend. Włączany przez world_map_water.gdshader (z WATER_SSR: odbicia i załamanie
// liczone z ekranu) i world_map_water_basic.gdshader (lekki, bez odczytu ekranu). Obie wersje mają te same
// parametry, więc materiał można przełączać w pamięci (scripts/world/water_quality.gd).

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
uniform float shore_fade_m = 0.4;
uniform vec4 wet_color : source_color = vec4(0.05, 0.045, 0.035, 0.45);
uniform sampler2D depth_tex : hint_depth_texture, filter_linear;
#ifdef WATER_SSR
uniform sampler2D depth_near : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;
#endif

group_uniforms odbicia;
// Liczba kroków marszu; 0 wyłącza odbicia i załamanie dna.
uniform int ssr_steps : hint_range(0, 96) = 24;
uniform float ssr_strength : hint_range(0.0, 1.0) = 0.9;
uniform float ssr_max_distance : hint_range(5.0, 300.0) = 120.0;
// Ile nachylenia fal przenosi się na odbicie (1 = pełne, odbicie bardziej połamane).
uniform float ssr_distortion : hint_range(0.0, 1.0) = 0.25;
// Bliżej niż tyle od kamery nic się nie odbija: broń i ręce gracza.
uniform float ssr_min_distance = 1.6;
uniform float refraction_strength : hint_range(0.0, 0.2) = 0.05;
// Kopia parametrów nieba (sky_world.gdshader i energia tła) dla odbić poza ekranem.
uniform vec3 sky_top_color : source_color = vec3(0.33, 0.38, 0.44);
uniform vec3 sky_horizon_color : source_color = vec3(0.60, 0.57, 0.60);
uniform vec3 cloud_dark_color : source_color = vec3(0.24, 0.27, 0.32);
uniform vec3 cloud_light_color : source_color = vec3(0.78, 0.78, 0.80);
uniform float sky_energy = 0.75;
// Siła samego odbicia nieba w wariancie bez odczytu ekranu (world_map_water_basic.gdshader).
uniform float basic_reflection : hint_range(0.0, 1.0) = 0.35;
group_uniforms;
// 0 = tańsze fale (jedna warstwa), 1 = dwie warstwy i drobne zmarszczki.
uniform int wave_quality : hint_range(0, 1) = 1;
uniform float ripple_strength : hint_range(0.0, 1.0) = 0.2;
uniform float ripple_scale = 1.3;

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

// Ten sam szum z pochodnymi liczonymi wzorem: x = wartość, yz = d/dx, d/dz. Jedno wywołanie zamiast kilku próbek.
vec3 gnoise_d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec2 du = 6.0 * f * (1.0 - f);
	vec2 ga = hash2(i);
	vec2 gb = hash2(i + vec2(1.0, 0.0));
	vec2 gc = hash2(i + vec2(0.0, 1.0));
	vec2 gd = hash2(i + vec2(1.0, 1.0));
	float a = dot(ga, f);
	float b = dot(gb, f - vec2(1.0, 0.0));
	float c = dot(gc, f - vec2(0.0, 1.0));
	float d = dot(gd, f - vec2(1.0, 1.0));
	float k = a - b - c + d;
	float value = a + u.x * (b - a) + u.y * (c - a) + u.x * u.y * k;
	vec2 deriv = ga + u.x * (gb - ga) + u.y * (gc - ga) + u.x * u.y * (ga - gb - gc + gd)
			+ du * (u.yx * k + vec2(b, c) - a);
	return vec3(value, deriv);
}

// Nachylenie powierzchni (dh/dx, dh/dz); drobne zmarszczki tylko z bliska, żeby dal nie migotała.
vec2 wave_slope(vec2 p, float t, float dist) {
	if (wave_quality < 1) {
		return gnoise_d(p * wave_scale_b + wave_dir_b * t * 0.09).yz * wave_scale_b * 0.45;
	}
	// Dwie warstwy w różnych skalach i kierunkach; obrót drugiej łamie powtarzalność.
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	vec2 slope = gnoise_d(p * wave_scale_a + wave_dir_a * t * 0.05).yz * wave_scale_a;
	// Ostre grzbiety (1 - |szum|, wierzchołek lekko zaokrąglony) — mniej „galaretowate” fale.
	vec3 n = gnoise_d(rot * p * wave_scale_b + wave_dir_b * t * 0.09);
	slope -= 0.9 * n.x / sqrt(n.x * n.x + 0.004) * (n.yz * rot) * wave_scale_b;
	slope *= 0.7;
	float near_w = 1.0 - smoothstep(12.0, 45.0, dist);
	if (near_w > 0.0) {
		slope += gnoise_d(p * ripple_scale + vec2(t * 0.35, t * 0.22)).yz * ripple_scale * 0.12 * ripple_strength * 1.6 * near_w;
	}
	return slope;
}

#ifdef WATER_SSR
// Głębia widokowa (ujemne z) piksela ekranu; odwrócona głębia Forward+ (Vulkan i D3D12), niebo = bardzo daleko.
float scene_z(vec2 uv, mat4 inv_proj) {
	float raw = textureLod(depth_near, uv, 0.0).r;
	vec4 v = inv_proj * vec4(uv * 2.0 - 1.0, max(raw, 1e-7), 1.0);
	return v.z / v.w;
}

#endif

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash12(i), hash12(i + vec2(1.0, 0.0)), u.x),
			mix(hash12(i + vec2(0.0, 1.0)), hash12(i + vec2(1.0, 1.0)), u.x), u.y);
}

float cloud_fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return v;
}

// Niebo w kierunku `dir` (świat), bez tarczy słońca: w wodzie nie ma błysków.
vec3 sky_color(vec3 dir, float t, bool with_clouds) {
	vec3 col = mix(sky_horizon_color, sky_top_color, pow(clamp(dir.y, 0.0, 1.0), 0.35));
	if (with_clouds) {
		vec2 uv = dir.xz / (dir.y + 0.12) * 1.6 + vec2(0.04, 0.015) * t;
		float n = cloud_fbm(uv);
		float cloud = smoothstep(0.45, 0.8, n) * 0.85 * smoothstep(0.0, 0.18, dir.y);
		col = mix(col, mix(cloud_dark_color, cloud_light_color, 0.55), cloud);
	}
	return col * sky_energy;
}

#ifdef WATER_SSR
// Marsz w przestrzeni ekranu: rgb = trafiony kolor, a = pewność (0 = zostaje niebo).
vec4 trace_reflection(vec3 origin, vec3 dir, mat4 proj, mat4 inv_proj, vec2 viewport_px) {
	float reach = ssr_max_distance;
	// Promień ku kamerze kończy się przed jej płaszczyzną.
	if (dir.z > 0.0) {
		reach = min(reach, (-0.2 - origin.z) / dir.z);
	}
	vec3 end = origin + dir * reach;
	vec4 h0 = proj * vec4(origin, 1.0);
	vec4 h1 = proj * vec4(end, 1.0);
	vec2 uv0 = h0.xy / h0.w * 0.5 + 0.5;
	vec2 uv1 = h1.xy / h1.w * 0.5 + 0.5;
	float k0 = 1.0 / h0.w;
	float k1 = 1.0 / h1.w;
	// Kroki tylko na ekranie.
	vec2 d = uv1 - uv0;
	float s_max = 1.0;
	s_max = min(s_max, d.x > 1e-5 ? (1.0 - uv0.x) / d.x : (d.x < -1e-5 ? -uv0.x / d.x : 1.0));
	s_max = min(s_max, d.y > 1e-5 ? (1.0 - uv0.y) / d.y : (d.y < -1e-5 ? -uv0.y / d.y : 1.0));
	float prev_s = 0.0;
	float prev_z = origin.z;
	// Krótki na ekranie promień (dalsza woda) nie potrzebuje wszystkich kroków. Próbki co ok. 14 px; pominięte trafienia
	// domyka doprecyzowanie.
	int steps = min(ssr_steps, 5 + int(length(d * s_max * viewport_px) * 0.07));
	for (int i = 1; i <= steps; i++) {
		float f = float(i) / float(steps);
		float s = s_max * f * (0.35 + 0.65 * f);
		float ray_z = -1.0 / mix(k0, k1, s);
		float z = scene_z(mix(uv0, uv1, s), inv_proj);
		float behind = z - ray_z;
		float thick = abs(ray_z - prev_z) * 1.3 + 0.3 - 0.012 * ray_z;
		if (behind > 0.0 && behind < thick && z < -ssr_min_distance) {
			float a = prev_s;
			float b = s;
			for (int j = 0; j < 3; j++) {
				float m = 0.5 * (a + b);
				if (scene_z(mix(uv0, uv1, m), inv_proj) > -1.0 / mix(k0, k1, m)) {
					b = m;
				} else {
					a = m;
				}
			}
			vec2 uv = mix(uv0, uv1, b);
			// Po doprecyzowaniu trafienie musi nadal leżeć na powierzchni, nie za nią.
			float rest = scene_z(uv, inv_proj) + 1.0 / mix(k0, k1, b);
			float travelled = b * k1 / mix(k0, k1, b);
			float blur = 0.0012 + 0.004 * travelled;
			vec3 c = textureLod(screen_tex, uv + vec2(0.0, blur * 0.7), 0.0).rgb * 0.5
					+ textureLod(screen_tex, uv - vec2(0.0, blur * 0.7), 0.0).rgb * 0.5;
			vec2 edge = smoothstep(vec2(0.0), vec2(0.07, 0.1), uv) * smoothstep(vec2(0.0), vec2(0.07, 0.04), vec2(1.0) - uv);
			float conf = edge.x * edge.y;
			conf *= 1.0 - smoothstep(0.75, 1.0, travelled);
			conf *= 1.0 - smoothstep(thick * 0.5, thick, rest);
			conf *= 1.0 - smoothstep(0.35, 0.8, dir.z);
			return vec4(min(c, vec3(6.0)), conf);
		}
		prev_s = s;
		prev_z = ray_z;
	}
	return vec4(0.0);
}

#endif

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
	float cam_dist = length(VERTEX);
	vec2 slope = wave_slope(p, TIME, cam_dist) * wave_strength * clamp(1.0 - cam_dist / 400.0, 0.25, 1.0) * 4.0;
	vec3 wn = normalize(vec3(-slope.x, 1.0, -slope.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	// Piana: pas przy brzegu, rozbity szumem, żeby linia nie była równa.
	// Miękki pas piany: dwie skale szumu łamią brzeg, intensywność rośnie łagodnie ku linii wody.
	// Na głębokiej wodzie piana i poszarpanie brzegu nie mają wpływu, więc szumu się tam nie liczy.
	float foam_noise = 0.5;
	float foam_fine = 0.0;
	if (water_depth < 1.6 * max(foam_width_m, shore_fade_m)) {
		foam_noise = gnoise(p * 0.6 + vec2(TIME * 0.12, 0.0)) * 0.5 + 0.5;
		foam_fine = gnoise(p * 3.1 - vec2(0.0, TIME * 0.2)) * 0.5 + 0.5;
	}
	float edge = water_depth / (foam_width_m * (0.5 + foam_noise));
	float foam = pow(clamp(1.0 - edge, 0.0, 1.0), 2.0) * smoothstep(0.25, 0.75, foam_fine + (1.0 - edge) * 0.4);
	foam *= foam_strength;
	foam *= step(0.001, water_depth);
	// Piana tylko w pobliżu kamery — dalej precyzja bufora głębi daje plamy.
	foam *= 1.0 - smoothstep(foam_max_dist_m * 0.6, foam_max_dist_m, length(VERTEX));

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), fresnel_power);
	ALBEDO = mix(col.rgb * (1.0 - fresnel * 0.6), foam_color.rgb, foam);
	// Brzeg: im płycej, tym bardziej przezroczysto (poszarpane szumem); na samym styku ciemny pas mokrej ziemi.
	float shore_fade = smoothstep(0.0, shore_fade_m * (0.5 + foam_noise), water_depth);
	float wet_line = (1.0 - smoothstep(0.03, 0.22, water_depth)) * smoothstep(0.0, 0.03, water_depth) * wet_color.a;
	float water_alpha = clamp(max(col.a + fresnel * 0.3, foam), 0.0, 0.94) * shore_fade;
	ALPHA = max(water_alpha, wet_line);
	ALBEDO = mix(ALBEDO, wet_color.rgb, clamp(wet_line - water_alpha, 0.0, 1.0) / max(ALPHA, 0.001));
	// mokry pas przy brzegu: gładszy od wody i błota dalej, więc łapie odbicie nieba jako cienka, lśniąca krawędź
	float glint = wet_line * (1.0 - smoothstep(0.0, 0.5, water_alpha)) * (0.4 + 0.6 * foam_fine);
	ROUGHNESS = mix(mix(roughness_value, 0.8, foam), 0.08, glint);
	METALLIC = 0.0;
	SPECULAR = mix(0.3, 0.6, glint);

#ifdef WATER_SSR
	if (ssr_steps > 0) {
		// Odbicie: łagodniejsza normalna niż światło, żeby drzewa i mury zostały czytelne.
		vec3 rw = normalize(vec3(-slope.x * ssr_distortion, 1.0, -slope.y * ssr_distortion));
		vec3 rn = normalize((VIEW_MATRIX * vec4(rw, 0.0)).xyz);
		vec3 vw = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		vec3 dir_w = reflect(-vw, rw);
		dir_w.y = max(dir_w.y, 0.02);
		dir_w = normalize(dir_w);
		vec3 ray = normalize((VIEW_MATRIX * vec4(dir_w, 0.0)).xyz);

		float facing = clamp(dot(rn, VIEW), 0.0, 1.0);
		float reflectance = (0.02 + 0.98 * pow(1.0 - facing, 5.0)) * ssr_strength * (1.0 - foam);
		// Na mokrym pasie i samym styku odbicie zanika razem z wodą, linia brzegu zostaje.
		reflectance *= smoothstep(0.02, 0.35, water_depth);

		// Patrząc stromo w dół odbicia prawie nie widać: wtedy bez marszu.
		float march = smoothstep(0.045, 0.085, reflectance);
		vec4 hit = vec4(0.0);
		if (march > 0.0) {
			hit = trace_reflection(VERTEX, ray, PROJECTION_MATRIX, INV_PROJECTION_MATRIX, VIEWPORT_SIZE);
			hit.a *= march;
		}
		// Niebo tylko tam, gdzie promień nie trafił: z ekranu (kierunek w nieskończoności), poza nim liczone.
		vec3 sky = vec3(0.0);
		if (hit.a < 0.99) {
			float on_screen = 0.0;
			vec4 h = PROJECTION_MATRIX * vec4(ray, 0.0);
			if (h.w > 0.0) {
				vec2 uv_s = h.xy / h.w * 0.5 + 0.5;
				vec2 edge = smoothstep(vec2(0.0), vec2(0.08), uv_s) * smoothstep(vec2(0.0), vec2(0.08), vec2(1.0) - uv_s);
				on_screen = edge.x * edge.y;
				if (on_screen > 0.0 && textureLod(depth_near, uv_s, 0.0).r > 1e-6) {
					on_screen = 0.0;
				}
				if (on_screen > 0.0) {
					sky = textureLod(screen_tex, uv_s, 0.0).rgb * on_screen;
				}
			}
			if (on_screen < 1.0) {
				sky += sky_color(dir_w, TIME, reflectance > 0.07) * (1.0 - on_screen);
			}
		}
		vec3 mirrored = mix(sky, hit.rgb, hit.a);

		// Załamanie dna: tło z przesuniętego piksela, składane tu zamiast przez przezroczystość.
		vec2 shift = (NORMAL.xy - normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz).xy)
				* refraction_strength * clamp(water_depth, 0.0, 1.0) * clamp(6.0 / cam_dist, 0.15, 1.0);
		vec2 uv_r = clamp(SCREEN_UV + shift, vec2(0.001), vec2(0.999));
		// Nie ciągniemy w wodę kamieni, trzcin ani broni sprzed powierzchni.
		if (scene_z(uv_r, INV_PROJECTION_MATRIX) > VERTEX.z) {
			uv_r = SCREEN_UV;
		}
		float body = ALPHA;
		float mask = max(max(shore_fade, wet_line), 0.001);
		ALBEDO *= body / mask * (1.0 - reflectance);
		EMISSION = textureLod(screen_tex, uv_r, 0.0).rgb * clamp(1.0 - body / mask, 0.0, 1.0) * (1.0 - reflectance)
				+ mirrored * reflectance;
		ALPHA = mask;
	}
#else
	// Bez odczytu ekranu: tylko tani gradient nieba z udziałem z Fresnela (bez chmur i bez marszu).
	if (basic_reflection > 0.0) {
		vec3 rw = normalize(vec3(-slope.x * ssr_distortion, 1.0, -slope.y * ssr_distortion));
		vec3 vw = normalize((INV_VIEW_MATRIX * vec4(VIEW, 0.0)).xyz);
		float f = 1.0 - clamp(dot(rw, vw), 0.0, 1.0);
		float f2 = f * f;
		float reflectance = (0.02 + 0.98 * f2 * f2 * f) * basic_reflection * (1.0 - foam) * smoothstep(0.02, 0.35, water_depth);
		ALBEDO *= 1.0 - reflectance;
		EMISSION = sky_color(vec3(0.0, max(reflect(-vw, rw).y, 0.02), 0.0), 0.0, false) * reflectance;
	}
#endif
}
