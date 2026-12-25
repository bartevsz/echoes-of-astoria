shader_type spatial;
// Drewniany pomost mostku. UV z assets/import/bridge_wood_post_import.gd: x = droga po łuku, y = w poprzek
// (boki: y = głębokość pod nawierzchnią), w jednostkach modelu. COLOR.r: 0 wierzch, 0.5 spód, 1 boki i czoła.
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2D grain_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grain_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_m = 1.3;
uniform float plank_m = 0.24;
uniform float gap_m = 0.022;
uniform float rain_wet : hint_range(0.0, 1.0) = 0.7;
uniform vec3 tint : source_color = vec3(1.0);

varying vec2 m;        // metry
varying vec3 v_world;
varying float v_up;

void vertex() {
	float sz = length(MODEL_MATRIX[2].xyz);
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	m = UV * vec2(sz, COLOR.r > 0.75 ? sy : sx);
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_up = normalize(MODEL_NORMAL_MATRIX * NORMAL).y;
}

float hash(float p) {
	return fract(sin(p * 127.1 + 311.7) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash(i.x + i.y * 57.0);
	float b = hash(i.x + 1.0 + i.y * 57.0);
	float c = hash(i.x + (i.y + 1.0) * 57.0);
	float d = hash(i.x + 1.0 + (i.y + 1.0) * 57.0);
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void fragment() {
	float side = step(0.75, COLOR.r);
	float under = step(0.25, COLOR.r) * (1.0 - side);
	float idx = floor(m.x / plank_m);
	float f = m.x - idx * plank_m;        // 0..plank_m
	float h = hash(idx);
	float edge = min(f, plank_m - f);
	float aa = fwidth(m.x) + 0.002;
	float gap = 1.0 - smoothstep(gap_m * 0.5 - aa * 0.5, gap_m * 0.5 + aa, edge);

	vec2 guv;
	float tone;
	vec3 n_map;
	if (side < 0.5) {
		guv = vec2(m.y + h * 3.7, f + h * 7.3) / tile_m;          // słoje wzdłuż deski (w poprzek mostku)
		tone = 0.78 + 0.42 * h;
		vec3 g = texture(grain_normal, guv).xyz * 2.0 - 1.0;
		// faza na krawędziach deski
		float bevel = (1.0 - smoothstep(gap_m * 0.5, gap_m * 0.5 + 0.025, edge)) * (f < plank_m * 0.5 ? -1.0 : 1.0);
		n_map = vec3(g.y * 0.7 + bevel * 0.55, g.x * 0.7, 1.0);
	} else {
		// bok: u góry czoła desek, niżej dwie podłużne belki
		float ends = 1.0 - step(0.055, m.y);
		float beam = floor((m.x + 0.9 + step(0.14, m.y) * 1.2) / 2.3);
		float bh = hash(beam + step(0.14, m.y) * 19.0);
		guv = mix(vec2(m.x + bh * 5.0, m.y + bh * 3.0), vec2(m.y * 6.0 + h * 2.0, f * 3.0 + h), ends) / tile_m;
		tone = mix(0.66 + 0.2 * bh, 0.6 + 0.3 * h, ends);
		float seam = 1.0 - smoothstep(0.004, 0.012, min(abs(m.y - 0.055), abs(m.y - 0.14)));
		float joint = 1.0 - smoothstep(0.004, 0.01, abs(fract((m.x + 0.9 + step(0.14, m.y) * 1.2) / 2.3) - 0.5) * 2.3);
		gap = max(seam, mix(joint, gap, ends));
		vec3 g = texture(grain_normal, guv).xyz * 2.0 - 1.0;
		n_map = vec3(g.x * 0.7, g.y * 0.7, 1.0);
	}
	vec3 col = texture(grain_albedo, guv).rgb * tone * tint;
	col *= 0.88 + 0.24 * noise(v_world.xz * 1.7);
	col = mix(col, col * vec3(0.92, 0.98, 1.05), step(0.6, h));

	// gwoździe: po dwa przy każdym końcu deski
	float nail = 0.0;
	if (side < 0.5 && under < 0.5) {
		for (int k = 0; k < 4; k++) {
			float x = (k < 2) ? -0.93 : 1.03;
			float along = plank_m * ((k % 2 == 0) ? 0.28 : 0.72);
			vec2 d = vec2(m.y - x - (hash(idx + float(k)) - 0.5) * 0.03, f - along);
			nail = max(nail, 1.0 - smoothstep(0.012, 0.018, length(d)));
		}
		// wytarty środek przejścia
		col *= 1.0 + 0.14 * (1.0 - smoothstep(0.2, 0.75, abs(m.y - 0.05) + (noise(m * 3.0) - 0.5) * 0.3));
		// brud przy brzegach
		col *= 1.0 - 0.22 * smoothstep(0.75, 1.15, abs(m.y - 0.05));
	}
	// spód: ciemniejszy, z dwiema belkami nośnymi
	if (under > 0.5) {
		float stringer = 1.0 - smoothstep(0.1, 0.12, abs(abs(m.y - 0.05) - 0.65));
		gap *= 1.0 - stringer;
		col *= mix(0.55, 0.8, stringer);
	}
	col = mix(col, vec3(0.055, 0.047, 0.04), nail);
	col = mix(col, vec3(0.012, 0.01, 0.008), gap * 0.92);

	float big = noise(v_world.xz * 1.3 + v_world.y * 0.9);
	float wet = rain_wet * smoothstep(0.3, 0.85, v_up) * smoothstep(0.2, 0.65, big);
	ALBEDO = col * (1.0 - 0.16 * wet);
	ROUGHNESS = clamp(mix(0.93 - 0.32 * wet - nail * 0.3, 1.0, gap), 0.35, 1.0);
	METALLIC = nail * 0.4;
	SPECULAR = mix(0.35, 0.05, gap);
	NORMAL_MAP = normalize(n_map) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 1.0;
}
