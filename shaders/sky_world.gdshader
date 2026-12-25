shader_type sky;
render_mode use_half_res_pass;

// Tymczasowe niebo świata (do podmiany na PanoramaSkyMaterial / HDRI): zachmurzony gradient,
// proceduralne chmury fbm oświetlane od słońca (LIGHT0) i delikatnie migoczące gwiazdy.
// Gwiazdy pomijane w przebiegu radiance (AT_CUBEMAP_PASS) — nie szumią w odbiciach stali.

uniform vec3 sky_top_color : source_color = vec3(0.33, 0.38, 0.44);
uniform vec3 sky_horizon_color : source_color = vec3(0.60, 0.57, 0.60);
uniform vec3 ground_color : source_color = vec3(0.10, 0.11, 0.12);
uniform float sky_curve = 0.35;
uniform float sky_energy = 1.0;
uniform vec3 sun_color_tint : source_color = vec3(0.95, 0.92, 0.88);
uniform float sun_disc_size = 0.0008;
uniform float sun_glow = 0.35;

uniform vec3 cloud_dark_color : source_color = vec3(0.24, 0.27, 0.32);
uniform vec3 cloud_light_color : source_color = vec3(0.78, 0.78, 0.80);
uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.55;
uniform float cloud_density : hint_range(0.0, 1.0) = 0.85;
uniform float cloud_scale = 1.6;
uniform vec2 cloud_wind = vec2(0.004, 0.0015);

uniform float star_intensity : hint_range(0.0, 2.0) = 0.22;
uniform float star_density : hint_range(0.0, 1.0) = 0.03;
uniform float star_scale = 220.0;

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

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 5; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 dir = EYEDIR;
	float up = clamp(dir.y, 0.0, 1.0);
	vec3 col = mix(sky_horizon_color, sky_top_color, pow(up, sky_curve));
	if (dir.y < 0.0) {
		col = mix(sky_horizon_color, ground_color, clamp(pow(-dir.y, 0.4), 0.0, 1.0));
	}

	vec3 sun_dir = LIGHT0_DIRECTION;
	float sun_dot = max(dot(dir, sun_dir), 0.0);
	vec3 sun_col = LIGHT0_COLOR * sun_color_tint * LIGHT0_ENERGY;
	bool has_sun = LIGHT0_ENABLED;

	// Chmury: rzut na płaszczyznę nad obserwatorem (bliżej horyzontu = dalej i gęściej).
	float cloud = 0.0;
	if (dir.y > 0.0) {
		vec2 uv = dir.xz / (dir.y + 0.12) * cloud_scale;
		vec2 wind = cloud_wind * TIME;
		float n = fbm(uv + wind * 10.0);
		cloud = smoothstep(1.0 - cloud_coverage, 1.0 - cloud_coverage + 0.35, n) * cloud_density;
		// Oświetlenie: próbka przesunięta ku słońcu — gęstsza = ciemniejszy spód chmury.
		float n_sun = fbm(uv + wind * 10.0 + sun_dir.xz * 0.25);
		float lit = clamp(0.55 + (n - n_sun) * 3.0, 0.0, 1.0);
		vec3 ccol = mix(cloud_dark_color, cloud_light_color, lit);
		if (has_sun) {
			ccol += sun_col * pow(sun_dot, 8.0) * 0.25 * (1.0 - cloud);
		}
		// Wygaszanie chmur przy horyzoncie w mgłę nieba.
		float horizon_fade = smoothstep(0.0, 0.18, dir.y);
		cloud *= horizon_fade;
		col = mix(col, ccol, cloud);
	}

	// Stłumione słońce: mała tarcza + szeroka poświata, zasłaniane przez chmury.
	if (has_sun) {
		float disc = smoothstep(1.0 - sun_disc_size, 1.0 - sun_disc_size * 0.6, sun_dot);
		col += sun_col * (disc * 1.2 + pow(sun_dot, 24.0) * sun_glow) * (1.0 - cloud * 0.85);
	}

	// Gwiazdy: tylko w widoku (nie w radiance), mocniej w zenicie, znikają pod chmurami.
	if (!AT_CUBEMAP_PASS && dir.y > 0.0 && star_intensity > 0.0) {
		vec2 suv = vec2(atan(dir.x, dir.z), acos(clamp(dir.y, -1.0, 1.0))) * star_scale;
		vec2 cell = floor(suv);
		float h = hash12(cell);
		if (h < star_density) {
			vec2 c = fract(suv) - vec2(hash12(cell + 7.1), hash12(cell + 3.7)) * 0.6 - 0.2;
			float s = smoothstep(0.09, 0.0, length(c));
			float twinkle = 0.75 + 0.25 * sin(TIME * (1.5 + h * 40.0) + h * 100.0);
			float zenith = smoothstep(0.1, 0.7, dir.y);
			col += vec3(0.85, 0.88, 1.0) * s * twinkle * zenith * (1.0 - cloud) * star_intensity * 3.0;
		}
	}

	COLOR = col * sky_energy;
}
