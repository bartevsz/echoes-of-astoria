// Udawany ray tracing w łanie: tanie przybliżenia światła między źdźbłami (żadnych promieni, żadnych dodatkowych przebiegów).
// Wspólne dla crop_foliage.gdshader i foliage_wind.gdshader. Wartości strojone w materials/vegetation/*.tres.
// Te same wzory są odwzorowane w tests/test_vegetation_lighting.gd — zmieniaj razem.

group_uniforms vl_occlusion;
uniform float canopy_height : hint_range(0.1, 2.0) = 0.95; // wysokość łanu w przestrzeni modelu [m]
uniform float ao_base : hint_range(0.0, 1.0) = 0.42; // jasność światła rozproszonego u podstawy gęstej kępy
uniform float ao_curve : hint_range(0.25, 4.0) = 1.2;
// Część zasłonięcia wchodzi w barwę: SSAO bierze min(AO, SSAO), a światło nieba dominuje, więc samo AO ginie.
uniform float albedo_occlusion : hint_range(0.0, 1.0) = 0.6;
uniform float density : hint_range(0.0, 2.0) = 1.0;
uniform float contact_darkening : hint_range(0.0, 1.0) = 0.3;
uniform float contact_height : hint_range(0.01, 0.5) = 0.14; // ułamek wysokości łanu

group_uniforms vl_canopy_shadow;
uniform sampler2D gap_texture : repeat_enable, filter_linear, hint_default_white;
uniform float gap_tile_m : hint_range(0.5, 20.0) = 3.2;
uniform float shadow_extinction : hint_range(0.0, 4.0) = 1.1;
uniform float shadow_floor : hint_range(0.0, 1.0) = 0.15;
// Zasłonięcie także na wysokości kłosów (sąsiednie kłosy), żeby plamki było widać na wierzchu łanu.
uniform float tip_depth : hint_range(0.0, 1.0) = 0.3;
uniform float sun_gain : hint_range(0.5, 3.0) = 1.4; // wzmocnienie słońca na roślinach (kontrast plamek)
uniform float wrap : hint_range(0.0, 1.0) = 0.35;

group_uniforms vl_translucency;
uniform vec3 translucency_color : source_color = vec3(1.0, 0.85, 0.52);
uniform float translucency_strength : hint_range(0.0, 3.0) = 1.1;
uniform float translucency_power : hint_range(1.0, 16.0) = 4.0;

group_uniforms vl_bounce;
uniform vec3 ground_bounce_color : source_color = vec3(0.80, 0.55, 0.36);
uniform float ground_bounce : hint_range(0.0, 1.0) = 0.22;
uniform vec3 sky_tint_color : source_color = vec3(0.66, 0.78, 1.0);
uniform float sky_bounce : hint_range(0.0, 1.0) = 0.09;

group_uniforms vl_sheen;
uniform vec3 sheen_color : source_color = vec3(1.0, 0.92, 0.70);
uniform float sheen_strength : hint_range(0.0, 0.5) = 0.05;
uniform float sheen_power : hint_range(2.0, 128.0) = 28.0;
group_uniforms;

varying float v_h; // 0 = grunt, 1 = wierzchołki łanu
varying float v_density;
varying float v_tint;
varying vec3 v_world;

float vl_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

// Otoczenie: gładka krzywa od ao_base (dół) do 1 (kłosy); rzadka kępa zasłania słabiej.
float vl_ao(float h, float dens) {
	float t = pow(smoothstep(0.0, 1.0, h), ao_curve);
	float floor_ao = clamp(1.0 - (1.0 - ao_base) * dens, 0.0, 1.0);
	return mix(floor_ao, 1.0, t);
}

// Beer–Lambert: droga promienia słońca przez łan ~ (1 - h) / wzniesienie słońca; luki ją skracają.
float vl_canopy_shadow(float h, float sun_up, float gap, float dens) {
	float depth = (1.0 - h + tip_depth) / max(sun_up, 0.2);
	float t = exp(-shadow_extinction * dens * depth * (1.0 - 0.9 * gap));
	return mix(shadow_floor, 1.0, t);
}

// Prześwit: kamera patrzy przez źdźbło w stronę światła (v_dot_neg_l = dot(VIEW, -LIGHT)).
float vl_transmission(float v_dot_neg_l, float h) {
	float thin = mix(0.12, 1.0, smoothstep(0.15, 1.0, h));
	return pow(clamp(v_dot_neg_l, 0.0, 1.0), translucency_power) * thin * translucency_strength;
}

// x = wysokość w łanie, y = gęstość kępy (losowo ±20%, niższe na brzegu pola rzadsze), z = losowy odcień.
// (Varying można przypisać tylko w vertex(), stąd zwracany wektor.)
vec3 vl_vertex(vec3 local_pos, vec3 world_origin, float instance_scale) {
	float dens = density * mix(0.8, 1.2, vl_hash(world_origin.zx + 7.31)) * clamp(instance_scale, 0.55, 1.15);
	return vec3(clamp(local_pos.y / canopy_height, 0.0, 1.0), dens, vl_hash(world_origin.xz));
}

// Mnożnik albedo: kontakt z gruntem i część zasłonięcia w łanie.
float vl_albedo_shade(float h, float dens) {
	float contact = mix(1.0 - contact_darkening, 1.0, smoothstep(0.0, contact_height, h));
	return contact * mix(1.0, vl_ao(h, dens), albedo_occlusion);
}

// Lustrzane powtarzanie: maska nie jest bezszwowa.
float vl_noise(vec2 uv) {
	return textureLod(gap_texture, 1.0 - abs(fract(uv * 0.5) * 2.0 - 1.0), 0.0).r;
}

// Plamki światła rzutowane wzdłuż promienia słońca na płaszczyznę wierzchołków łanu.
float vl_gap(vec3 world_pos, vec3 sun_world, float h) {
	vec2 p = world_pos.xz + sun_world.xz / max(sun_world.y, 0.2) * (1.0 - h) * canopy_height;
	float n = vl_noise(p / gap_tile_m) * 0.65 + vl_noise(p / gap_tile_m * 3.7 + vec2(0.37, 0.61)) * 0.35;
	return smoothstep(0.12, 0.55, n);
}
