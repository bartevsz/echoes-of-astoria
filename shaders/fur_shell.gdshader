shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

// Powłoka futra: ta sama siatka odsunięta wzdłuż włosa o layer * długość; włosy wycinane szumem 3D
// w pozycji spoczynkowej (CUSTOM0), więc wzór nie pływa po skórze w animacji.
// CUSTOM0 = pozycja spoczynkowa + długość włosa; CUSTOM1 = kierunek włosa (styczna, bistyczna), grzywa.

#include "res://shaders/fur_common.gdshaderinc"

uniform float layer : hint_range(0.0, 1.0) = 0.1;
uniform float odd_layer = 0.0; // warstwy nieparzyste znikają płynnie przed przełączeniem na rzadszy zestaw
uniform sampler3D noise_tex : filter_linear_mipmap, repeat_enable;

varying vec3 v_rest;
varying vec3 v_dir;
varying float v_len;
varying float v_up; // normalna świata: grzbiet łapie światło nieba, brzuch jest w cieniu

void vertex() {
	v_rest = CUSTOM0.xyz;
	vec3 flow = TANGENT * CUSTOM1.x + BINORMAL * CUSTOM1.y;
	float mane = CUSTOM1.z;
	float bristle = fur_state.x * mane;
	float len = CUSTOM0.w * fur_state.z * (1.0 + 0.55 * bristle) * (1.0 - 0.3 * fur_state.y);
	float lean = mix(0.75, 0.2, bristle);
	vec3 off = NORMAL * len * layer * (1.0 - 0.3 * lean * layer) + flow * len * lean * layer * layer;
	off += fur_motion(VERTEX, len, layer, MODEL_MATRIX);
	v_len = len;
	v_up = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
	v_dir = normalize((MODELVIEW_MATRIX * vec4(NORMAL * (0.35 + 0.9 * bristle) + flow, 0.0)).xyz);
	VERTEX += off;
}

void fragment() {
	if (v_len < 0.0015) {
		discard;
	}
	// kępki wydłużone wzdłuż osi ciała (oś Z); druga, skośna próbka łamie równe rzędy
	vec3 q = v_rest * vec3(1.0, 0.85, 0.42);
	vec2 n = texture(noise_tex, q / 0.068).rg;
	vec2 m = texture(noise_tex, (q.zxy + vec3(q.y, q.z, q.x) * 0.37) / 0.113).rg;
	float footprint = length(fwidth(v_rest));
	float fine = 1.0 - smoothstep(0.0022, 0.0062, footprint);
	// krótka sierść gładka (mało kępek), długa zbita w kosmyki nierównej długości
	float clumpy = smoothstep(0.012, 0.045, v_len);
	float clump = mix(0.55, clamp(n.g * 0.65 + m.g * 0.6, 0.0, 1.0), clumpy);
	float near_cover = n.r * (0.55 + 0.6 * clump) + 0.16 * clump;
	// pasma ok. 1 x 3 cm wzdłuż ciała: widać je jeszcze z kilku metrów (dalej uśrednia je mipmapa)
	float streak = texture(noise_tex, v_rest * vec3(1.0, 0.8, 0.22) / 0.13).r;
	float cover = mix(clump * 0.74 + 0.42 * streak + 0.08, near_cover * (0.82 + 0.36 * streak), fine);
	float cut = layer * (0.7 + 0.32 * m.g) + 0.04 + odd_layer * fur_state.w + (1.0 - fur_state.z) * 0.75;
	if (cover < cut) {
		discard;
	}
	// jasne są tylko pojedyncze włosy, nie całe końce kępek
	float guard = smoothstep(0.82, 0.96, m.r) * smoothstep(0.35, 0.8, layer) * fine;
	float tip = mix(0.62, layer, 0.35 + 0.65 * fine);
	ALBEDO = fur_color(texture(albedo_tex, UV).rgb, tip) * (1.0 + 0.55 * guard) * (0.88 + 0.28 * streak * layer + 0.1 * streak)
			* (1.0 + 0.6 * max(v_up, 0.0) - 0.25 * max(-v_up, 0.0));
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = 0.6;
	ROUGHNESS = mix(0.95, 0.82, fur_state.y);
	SPECULAR = 0.1;
	EMISSION = vec3(0.92, 0.12, 0.08) * flash_amount * 0.55;
	ALBEDO *= 1.0 - 0.6 * flash_amount;
}

void light() {
	fur_light(NORMAL, v_dir, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, layer, fur_state.y, DIFFUSE_LIGHT, SPECULAR_LIGHT);
}
