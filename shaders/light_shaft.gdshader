shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_front, fog_disabled, shadows_disabled;

// Snop światła liczony marszem przez bryłę (bez widocznych krawędzi siatki): stożek (pochodnie, latarnie,
// żyrandole) albo skośny graniastosłup (okna). Siatka to sześcian x,z w [-1,1], y w [-1,0]; y = 0 przy źródle.
// Geometrię i postacie przed snopem uwzględnia głębia sceny. Parametry ustawia scripts/world/light_shafts.gd.

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform sampler3D dust_noise : repeat_enable, filter_linear;
uniform vec3 shaft_color : source_color = vec3(1.0, 0.7, 0.4);
uniform float strength = 0.1;
// Najjaśniejsze dodanie (liniowo): mało, żeby obraz nie szarzał i nie bielał.
uniform float peak = 0.2;
// Połówki przekroju przy źródle jako ułamek przekroju na końcu (x, z).
uniform vec2 half_start = vec2(0.1, 0.1);
// 0 = przekrój okrągły (stożek), 1 = prostokątny (okno).
uniform float rect : hint_range(0.0, 1.0) = 0.0;
uniform float beams = 1.0;
uniform float beam_contrast : hint_range(0.0, 1.0) = 0.7;
// Łagodne wejście od źródła (ułamek długości): bez jasnej kuli przy płomieniu.
uniform float fade_in = 0.16;
// Od tego ułamka długości snop gaśnie.
uniform float fade_out = 0.35;
uniform int steps : hint_range(4, 24) = 8;

varying vec3 v_local;
varying vec3 v_world;
// Kamera w układzie bryły: liczona raz na wierzchołek, nie na piksel.
varying flat vec3 v_origin;
varying flat vec3 v_axis;

void vertex() {
	v_local = VERTEX;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_axis = MODEL_MATRIX[1].xyz;
	v_origin = (inverse(MODEL_MATRIX) * vec4(INV_VIEW_MATRIX[3].xyz, 1.0)).xyz;
}

void fragment() {
	vec3 cam_world = INV_VIEW_MATRIX[3].xyz;
	float frag_dist = length(v_world - cam_world);
	vec3 origin = v_origin;
	// Kierunek na metr świata: t poniżej to metry.
	vec3 dir = (v_local - origin) / frag_dist;
	vec3 safe = mix(dir, vec3(1e-5), lessThan(abs(dir), vec3(1e-5)));
	vec3 a = (vec3(-1.0, -1.0, -1.0) - origin) / safe;
	vec3 b = (vec3(1.0, 0.0, 1.0) - origin) / safe;
	vec3 lo = min(a, b);
	vec3 hi = max(a, b);
	float t0 = max(max(lo.x, lo.y), max(lo.z, 0.25));
	float t1 = min(min(hi.x, hi.y), hi.z);
	float raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	t1 = min(t1, length(scene.xyz / scene.w));
	if (t1 <= t0) {
		discard;
	}
	float step_len = (t1 - t0) / float(steps);
	float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float acc = 0.0;
	for (int i = 0; i < steps; i++) {
		float t = t0 + step_len * (float(i) + jitter);
		vec3 p = origin + dir * t;
		float h = clamp(-p.y, 0.0, 1.0);
		vec2 q = p.xz / mix(half_start, vec2(1.0), h);
		vec2 q2 = q * q;
		float r_round = q2.x + q2.y;
		// Kwadraty: jasność i jej nachylenie schodzą do zera na brzegu, więc nie widać krawędzi bryły.
		float round_w = max(1.0 - r_round, 0.0);
		vec2 edge = max(1.0 - q2 * q2, vec2(0.0));
		float cross_w = mix(round_w * round_w, edge.x * edge.x * edge.y * edge.y, rect);
		if (cross_w <= 0.0) {
			continue;
		}
		// Pasma: na stożku po kącie (promienie od płomienia), w oknie w poprzek otworu (szprosy).
		vec2 bc = mix(q * inversesqrt(max(r_round, 1e-4)), q, rect) * beams * 0.11;
		float streak = textureLod(dust_noise, vec3(bc, TIME * 0.006), 0.0).r;
		streak = mix(1.0, smoothstep(0.36, 0.68, streak) * 1.8, beam_contrast);
		float along = smoothstep(0.02, fade_in, h) * (1.0 - smoothstep(fade_out, 1.0, h));
		float near_cam = smoothstep(0.25, 2.2, t);
		acc += cross_w * along * streak * near_cam * step_len;
	}
	// Pył: powolny ruch w świecie, jedna próbka w środku przejazdu.
	vec3 w = cam_world + (v_world - cam_world) * (0.5 * (t0 + t1) / frag_dist);
	acc *= 0.55 + 0.9 * textureLod(dust_noise, w * 0.21 + vec3(0.012, -0.018, 0.009) * TIME, 0.0).r;
	// Okno oglądane wzdłuż snopa daje płaską mgłę zamiast promieni, więc wtedy słabnie.
	float along_view = abs(dot(normalize(v_world - cam_world), normalize(v_axis)));
	acc *= 1.0 - 0.75 * rect * smoothstep(0.55, 0.95, along_view);
	// Nasycenie: nawet długi przejazd przez snop nie wypala obrazu.
	ALBEDO = shaft_color * (1.0 - exp(-acc * strength)) * peak;
}
