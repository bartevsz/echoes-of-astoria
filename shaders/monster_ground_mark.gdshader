shader_type spatial;
render_mode blend_mix, depth_draw_never, depth_test_disabled, cull_front, shadows_disabled, diffuse_burley;

// Zapowiedź na ziemi (scripts/ai/monster_ground_mark.gd): topielec — wir mętnej wody, ghul — wzbity pył i cień.
// Pudło rzutuje obraz na teren z bufora głębi, więc krąg układa się na zboczu i nie wcina się w nie. Warstwy szumu
// kręcą się z różnymi prędkościami; brzeg jest miękki i poszarpany. Obszar rośnie od środka do pełnego promienia
// razem z zapowiedzią (progress), więc widać, ile czasu zostało. Kolory ciemne, bez poświaty.

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 deep_color : source_color = vec3(0.045, 0.055, 0.04);
uniform vec3 silt_color : source_color = vec3(0.17, 0.15, 0.1);
uniform vec3 foam_color : source_color = vec3(0.27, 0.27, 0.21);
// 1 = woda (wir, piana, połysk), 0 = pył i cień.
uniform float wet : hint_range(0.0, 1.0) = 1.0;
uniform float spin = 1.0;

instance uniform float progress : hint_range(0.0, 1.0) = 0.0;
instance uniform float fade : hint_range(0.0, 1.0) = 0.0;
instance uniform float age = 0.0;
instance uniform float mark_radius = 2.0;
instance uniform float half_height = 0.8;

float layer(vec2 p, float r, float turn, float twist, float scale, vec2 shift) {
	// środek kręci się szybciej niż brzeg; dwie fazy skręcenia mieszane, żeby obraz nie rozciągał się w nieskończoność
	float cycle = 2.4;
	float f = fract(age / cycle);
	float g = fract(age / cycle + 0.5);
	// pył prawie się nie skręca (inaczej wygląda jak wir wody)
	float swirl = mix(0.12, 1.0, wet);
	float base = age * turn + (1.0 - r) * twist * swirl;
	float a = base + (f - 0.5) * cycle * turn * (1.0 - r) * 1.6 * swirl;
	float b = base + (g - 0.5) * cycle * turn * (1.0 - r) * 1.6 * swirl;
	vec2 pa = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * p;
	vec2 pb = mat2(vec2(cos(b), sin(b)), vec2(-sin(b), cos(b))) * p;
	float na = textureLod(noise_tex, pa * scale + shift, 0.0).r;
	float nb = textureLod(noise_tex, pb * scale + shift + vec2(0.37, 0.19), 0.0).r;
	return mix(na, nb, abs(f * 2.0 - 1.0));
}

void fragment() {
	float raw = textureLod(depth_tex, SCREEN_UV, 0.0).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	v.xyz /= v.w;
	vec3 world = (INV_VIEW_MATRIX * vec4(v.xyz, 1.0)).xyz;
	vec3 local = world - MODEL_MATRIX[3].xyz;
	// normalna podłoża z sąsiednich punktów głębi: ściany i nogi postaci odpadają
	vec3 n_view = normalize(cross(dFdx(v.xyz), dFdy(v.xyz)));
	if (n_view.z < 0.0) {
		n_view = -n_view;
	}
	vec3 n_world = normalize((INV_VIEW_MATRIX * vec4(n_view, 0.0)).xyz);
	float keep = (1.0 - smoothstep(half_height * 0.75, half_height, abs(local.y))) * smoothstep(0.35, 0.6, abs(n_world.y));

	vec2 p = local.xz / max(mark_radius, 0.01);
	float r = length(p);
	float l1 = layer(p, min(r, 1.0), 1.1 * spin, 3.4, 0.42, vec2(0.0));
	float l2 = layer(p, min(r, 1.0), 1.9 * spin, 5.2, 0.85, vec2(0.41, 0.13));
	float l3 = layer(p, min(r, 1.0), 0.55 * spin, 2.0, 1.7, vec2(0.77, 0.52));
	float n = l1 * 0.5 + l2 * 0.32 + l3 * 0.18;

	// zasięg rośnie z zapowiedzią; zawsze widoczny jest też słaby zarys pełnego promienia
	float grown = mix(0.28, 1.0, progress);
	float ragged = (n - 0.5) * 0.34;
	float body = 1.0 - smoothstep(grown * 0.72, grown, r + ragged);
	float rim_all = smoothstep(0.80, 0.93, r + ragged * 0.45) * (1.0 - smoothstep(0.93, 1.0, r + ragged * 0.45));
	float front = smoothstep(grown - 0.2, grown - 0.05, r + ragged) * (1.0 - smoothstep(grown - 0.05, grown, r + ragged));

	float crest = smoothstep(0.53, 0.66, l2 * 0.55 + l1 * 0.45);
	float thread = smoothstep(0.50, 0.56, l1) * (1.0 - smoothstep(0.56, 0.63, l1));
	vec3 water = mix(deep_color, silt_color, smoothstep(0.34, 0.66, l1));
	float foam = clamp(thread * 0.55 + front * smoothstep(0.42, 0.6, l3) * 0.8 + crest * 0.25, 0.0, 1.0);
	water = mix(water, foam_color, foam * 0.75);
	vec3 dust = mix(deep_color, silt_color, smoothstep(0.38, 0.62, n));
	dust = mix(dust, foam_color, crest * 0.3);

	float a_wet = body * (0.62 + 0.3 * foam) + rim_all * 0.34 * smoothstep(0.38, 0.6, l3);
	// pył: ciemny cień pośrodku i kłęby na obrzeżu
	float shade = (1.0 - smoothstep(0.0, grown, r)) * 0.78;
	float puffs = body * smoothstep(0.42, 0.64, n) * 0.72;
	float a_dry = max(shade, puffs) + rim_all * 0.32 * smoothstep(0.4, 0.62, l3);

	float alpha = mix(a_dry, a_wet, wet) * keep * fade;
	if (alpha < 0.004) {
		discard;
	}
	ALBEDO = mix(dust, water, wet);
	ALPHA = clamp(alpha, 0.0, 0.94);
	ROUGHNESS = mix(1.0, mix(0.38, 0.85, foam), wet);
	SPECULAR = mix(0.05, 0.22, wet);
	// zmarszczki z różnic szumu, żeby woda łapała światło inaczej w każdej warstwie
	vec3 ripple = normalize(vec3((l2 - 0.5) * 0.7, 1.0, (l1 - l3) * 0.7));
	vec3 lit = normalize(mix(n_world * sign(n_world.y + 0.0001), ripple, 0.5 * wet));
	NORMAL = normalize((VIEW_MATRIX * vec4(lit, 0.0)).xyz);
	LIGHT_VERTEX = v.xyz;
	// odrobina własnej jasności, żeby zapowiedź była czytelna nocą
	EMISSION = ALBEDO * 0.09;
}
