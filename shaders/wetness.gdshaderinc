// Wspólna wilgoć sterowana maską (assets/textures/wetness_mask.png, generator assets/blender/wetness_mask.py).
// Semantyka maski: CZARNY = pełna wilgoć, BIAŁY = sucho. wet = 1 - maska (kontrast/próg z uniformów).
// Próbkowanie w przestrzeni świata (XZ / skala) + druga, obrócona próbka w innej skali (brak widocznej powtarzalności).

uniform sampler2D wetness_mask : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float wetness_amount : hint_range(0.0, 1.0) = 0.55;
// Warstwy roślinne (bit = ID tekstury Terrain3D): trawa 0, ściółka 1, mech 9 -> bez kałuż, tylko lekka wilgoć.
uniform uint wetness_veg_layers = 515u;
uniform float wetness_threshold : hint_range(0.0, 1.0) = 0.6;
uniform float wetness_contrast : hint_range(0.5, 6.0) = 1.3;
uniform float wetness_scale_m = 90.0;
uniform float wetness_darken : hint_range(0.0, 1.0) = 0.12;
uniform float wetness_saturate : hint_range(0.0, 1.0) = 0.15;
uniform float wetness_rough_drop : hint_range(0.0, 1.0) = 0.3;
uniform float wetness_min_rough : hint_range(0.0, 1.0) = 0.45;
uniform float wetness_puddle_rough : hint_range(0.0, 1.0) = 0.45;
uniform float wetness_water_level = 0.0;
uniform float wetness_shore_height_m = 2.25;
uniform float wetness_shore_noise_m = 0.75;
uniform float wetness_dry_min_rough : hint_range(0.0, 1.0) = 0.85;
uniform float wetness_shore_amount : hint_range(0.0, 1.0) = 1.0;

// Wilgoć brzegu: pełna przy linii wody, gładko (smoothstep) zanika do ok. 1,5–3 m nad wodą;
// granica łamana maską (wysokość strefy ± wetness_shore_noise_m), żeby nie była prostą linią.
float wetness_shore(vec3 world_pos) {
	float m = texture(wetness_mask, world_pos.xz / (wetness_scale_m * 0.3)).r;
	float h = max(wetness_shore_height_m + (m - 0.5) * 2.0 * wetness_shore_noise_m, 0.2);
	return (1.0 - smoothstep(0.0, h, world_pos.y - wetness_water_level)) * wetness_shore_amount;
}

float wetness_factor(vec2 world_xz) {
	float m1 = texture(wetness_mask, world_xz / wetness_scale_m).r;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	float m2 = texture(wetness_mask, rot * world_xz / (wetness_scale_m * 0.41) + vec2(0.37, 0.71)).r;
	float m = m1 * 0.7 + m2 * 0.3;
	float wet = clamp((1.0 - m - wetness_threshold) * wetness_contrast + 0.5, 0.0, 1.0);
	return wet * wetness_amount;
}

// Suche miejsca (wet = 0) zostają bez zmian (poza matowym minimum).
// veg = udział warstw roślinnych: bez kałuż, przyciemnienie ≤ 0,08, spadek szorstkości ≤ 0,2 (min 0,55).
// flatness = normalna świata .y (1 = płasko); woda nie stoi na stromej skale, więc kałuże tylko na płaskim.
void wetness_apply(float wet, float veg, float flatness, inout vec3 albedo, inout float roughness) {
	// Sucho = mat (≥ wetness_dry_min_rough), bez refleksów.
	roughness = max(roughness, wetness_dry_min_rough);
	float g = dot(albedo, vec3(0.299, 0.587, 0.114));
	float sat = wetness_saturate * mix(1.0, 0.5, veg);
	albedo = mix(albedo, vec3(g) + (albedo - vec3(g)) * (1.0 + sat), wet);
	albedo *= 1.0 - mix(wetness_darken, min(wetness_darken, 0.08), veg) * wet;
	float drop = mix(wetness_rough_drop, min(wetness_rough_drop, 0.2), veg);
	float floor_r = mix(wetness_min_rough, 0.55, veg);
	roughness = max(roughness - drop * wet, floor_r);
	// Kałuże tylko poza roślinnością: szerokie, miękkie przejście, szorstkość ≥ 0,45.
	float puddle = smoothstep(0.7, 1.0, wet) * (1.0 - veg) * smoothstep(0.86, 0.98, flatness);
	roughness = mix(roughness, max(wetness_puddle_rough, wetness_min_rough), puddle);
}
