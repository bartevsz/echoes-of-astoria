shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, cull_back;

// Skała jaskini J-17: triplanarne tekstury PBR w przestrzeni świata — ściany = warstwowana skała klifowa
// (terrain_cliff_rock), dno = spękany łupek z płatami błota, mech przy wylocie. Kolory wierzchołków z generatora:
// R = mokrość (ciemniejszy kolor + połysk, zacieki na ścianach), G = mech, B = zasłonięcie (AO z pola SDF).

uniform sampler2D wall_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D wall_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D floor_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D floor_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D wall_roughness : hint_roughness_gray, filter_linear_mipmap, repeat_enable;
uniform sampler2D wall2_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D wall2_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform float wall2_scale = 0.3;
uniform float wall2_amount = 0.5;
uniform sampler2D mud_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D moss_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform float mud_scale = 0.25;
uniform float mud_amount = 1.0;
uniform float wall_scale = 0.22;
uniform float floor_scale = 0.32;
uniform float moss_scale = 0.28;
uniform vec3 wall_tint : source_color = vec3(0.78, 0.78, 0.80);
uniform vec3 floor_tint : source_color = vec3(0.70, 0.68, 0.66);
uniform float use_vertex_color = 1.0;
uniform float base_wetness = 0.45;
uniform float base_moss = 0.0;
uniform float moss_amount = 1.0;
uniform float wet_darken = 0.55;
uniform float wet_roughness = 0.10;
uniform float normal_strength = 1.0;
uniform float ao_strength = 0.85;

varying vec3 v_wpos;
varying vec3 v_wnrm;

void vertex() {
	v_wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wnrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 tri_weights(vec3 n) {
	vec3 w = pow(abs(n), vec3(4.0));
	return w / max(w.x + w.y + w.z, 1e-4);
}

vec4 tri_sample(sampler2D tex, vec3 p, vec3 w, float s) {
	return texture(tex, p.zy * s) * w.x + texture(tex, p.xz * s) * w.y + texture(tex, p.xy * s) * w.z;
}

// Normalna z mapy (RGB, OpenGL) zmieszana triplanarnie metodą „whiteout”, wynik w przestrzeni świata.
vec3 unpack_n(vec4 t) {
	vec2 xy = t.xy * 2.0 - 1.0;
	return vec3(xy, sqrt(max(0.0, 1.0 - dot(xy, xy))));
}

vec3 tri_normal(sampler2D tex, vec3 p, vec3 n, vec3 w, float s, float strength) {
	vec3 tx = unpack_n(texture(tex, p.zy * s));
	vec3 ty = unpack_n(texture(tex, p.xz * s));
	vec3 tz = unpack_n(texture(tex, p.xy * s));
	tx.xy *= strength;
	ty.xy *= strength;
	tz.xy *= strength;
	vec3 nx = vec3(tx.xy + n.zy, abs(tx.z) * n.x);
	vec3 ny = vec3(ty.xy + n.xz, abs(ty.z) * n.y);
	vec3 nz = vec3(tz.xy + n.xy, abs(tz.z) * n.z);
	return normalize(nx.zyx * w.x + ny.xzy * w.y + nz.xyz * w.z);
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float vnoise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(hash13(i), hash13(i + vec3(1, 0, 0)), f.x), mix(hash13(i + vec3(0, 1, 0)), hash13(i + vec3(1, 1, 0)), f.x), f.y),
		mix(mix(hash13(i + vec3(0, 0, 1)), hash13(i + vec3(1, 0, 1)), f.x), mix(hash13(i + vec3(0, 1, 1)), hash13(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

void fragment() {
	vec3 n = normalize(v_wnrm);
	vec3 w = tri_weights(n);
	vec4 vc = mix(vec4(base_wetness, base_moss, 1.0, 1.0), COLOR, use_vertex_color);
	float up = clamp(n.y, 0.0, 1.0);

	vec4 wall = tri_sample(wall_albedo, v_wpos, w, wall_scale);
	vec4 flo = tri_sample(floor_albedo, v_wpos, w, floor_scale);
	// Dno tam, gdzie powierzchnia patrzy w górę; mieszanie z wysokością tekstur (alfa = wysokość).
	float floor_mask = smoothstep(0.55, 0.85, up + (flo.a - 0.5) * 0.35);
	float wall_rough = tri_sample(wall_roughness, v_wpos, w, wall_scale).r;
	// Druga skała ścian (spękany łupek) w płatach — przełamuje regularne warstwy.
	float w2 = smoothstep(0.45, 0.7, vnoise(v_wpos * 0.16) * 0.7 + vnoise(v_wpos * 0.6) * 0.3) * wall2_amount;
	vec4 wall2 = tri_sample(wall2_albedo, v_wpos, w, wall2_scale);
	wall.rgb = mix(wall.rgb, wall2.rgb * 1.1, w2);
	vec3 alb = mix(wall.rgb * wall_tint, flo.rgb * floor_tint, floor_mask);
	float rough = mix(wall_rough, 0.82, floor_mask);
	// Płaty błota na dnie (szum + mokrość z generatora).
	float mud_n = vnoise(v_wpos * 0.35) * 0.65 + vnoise(v_wpos * 1.3) * 0.35;
	float mud = floor_mask * smoothstep(0.5, 0.75, mud_n + vc.r * 0.35) * mud_amount;
	vec3 mud_c = tri_sample(mud_albedo, v_wpos, w, mud_scale).rgb * vec3(0.8, 0.72, 0.62);
	alb = mix(alb, mud_c, mud);

	// Mech (wylot jaskini, górne płaszczyzny) — rozmyty mip tekstury, bez drobnych kropek porostów.
	float moss = clamp(vc.g * moss_amount * (0.55 + 0.6 * up), 0.0, 1.0);
	vec3 moss_c = mix(vec3(0.085, 0.11, 0.06), vec3(0.15, 0.17, 0.09), vnoise(v_wpos * 1.7));
	float moss_mask = smoothstep(0.35, 0.65, moss + (vnoise(v_wpos * 0.9) - 0.5) * 0.5);
	alb = mix(alb, moss_c * vec3(0.75, 0.85, 0.7), moss_mask);

	// Mokrość: ciemniejszy kolor i połysk; na ścianach pionowe zacieki z szumu rozciągniętego w Y.
	float streak = smoothstep(0.55, 0.85, vnoise(vec3(v_wpos.x * 3.1, v_wpos.y * 0.22, v_wpos.z * 3.1)));
	float wet = clamp(vc.r * mix(0.8, 0.55, floor_mask) + streak * (1.0 - up) * 0.45 + mud * 0.3, 0.0, 1.0) * (1.0 - moss_mask * 0.6);
	// Kałuże w zagłębieniach dna (nisko w wysokości tekstury).
	float puddle = floor_mask * smoothstep(0.42, 0.25, flo.a) * smoothstep(0.45, 0.8, vc.r);
	wet = max(wet, puddle);
	alb *= mix(1.0, wet_darken, wet);
	rough = mix(rough, wet_roughness, wet);

	float ao = mix(1.0, vc.b, ao_strength);
	vec3 nwall = normalize(mix(tri_normal(wall_normal, v_wpos, n, w, wall_scale, normal_strength),
		tri_normal(wall2_normal, v_wpos, n, w, wall2_scale, normal_strength), w2));
	vec3 nw = mix(
		nwall,
		tri_normal(floor_normal, v_wpos, n, w, floor_scale, normal_strength * mix(1.0, 0.35, puddle)),
		floor_mask);
	NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	ALBEDO = alb * mix(0.55, 1.0, ao);
	ROUGHNESS = rough;
	SPECULAR = mix(0.45, 0.6, wet);
	AO = ao;
	AO_LIGHT_AFFECT = 0.35;
}
