shader_type spatial;
render_mode depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Pływająca ryba (MultiMesh, FishSchool). Nos w stronę -Z, grzbiet +Y, początek w środku ciężkości.
// Kolor wierzchołka: R = okluzja, G = 1 na błonach płetw, B = odległość od nosa 0..1.
// INSTANCE_CUSTOM: x = faza uderzeń ogona [rad], y = wysiłek 0..1 (amplituda fali), z = wygięcie w zakręcie -1..1
// (dodatnie = skręt w lewo), w = odcień osobnika 0..1,
// ujemny, gdy ryba jest w powietrzu (wyskok) i nie potrzebuje rozjaśnienia pod wodą.
// Ryba jest nieprzezroczysta (ubytki alfy przez discard), bo woda jest przezroczysta i czyta bufor głębi:
// dzięki temu mętnieje razem z dnem, zależnie od głębokości.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform vec4 tint : source_color = vec4(1.0);
uniform float underwater_gain = 1.8;       // tafla przykrywa rybę w ponad połowie, to przywraca jej kontrast z dnem
uniform float body_length = 0.28;
uniform float wave_count = 0.95;          // ile fali mieści się na długości ciała
uniform float tail_amplitude = 0.11;      // wychylenie końca ogona w długościach ciała przy pełnym wysiłku
uniform float idle_amplitude = 0.35;      // jaka część zostaje przy najmniejszym wysiłku
uniform float head_amplitude = 0.10;      // wychylenie nosa jako ułamek wychylenia ogona
uniform float bend_max = 1.15;            // łuk ciała od nosa do ogona przy pełnym skręcie [rad]
uniform float bank_max = 0.45;            // przechył na bok przy pełnym skręcie [rad]
uniform float fin_flutter = 0.035;        // ruch błon płetw w długościach ciała
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform float shade_variation : hint_range(0.0, 0.5) = 0.16;
uniform float specular_level : hint_range(0.0, 1.0) = 0.35;

varying float v_shade;

// Wychylenie osi ciała w bok [długości ciała] w odległości b od nosa.
float spine(float b, float phase, float amp, float bend) {
	float envelope = head_amplitude + (1.0 - head_amplitude) * b * b;
	float wave = amp * envelope * sin(phase - b * wave_count * TAU);
	// Łuk skrętu: parabola wokół środka ciężkości (0,4 długości), nos i ogon po wewnętrznej stronie zakrętu.
	float c = b - 0.4;
	return wave - bend * bend_max * 0.5 * c * c;
}

void vertex() {
	float phase = INSTANCE_CUSTOM.x;
	float effort = INSTANCE_CUSTOM.y;
	float bend = INSTANCE_CUSTOM.z;
	float b = COLOR.b;
	float membrane = COLOR.g;
	float amp = tail_amplitude * mix(idle_amplitude, 1.0, effort);

	float off = spine(b, phase, amp, bend);
	float ahead = spine(b + 0.02, phase, amp, bend);
	float angle = atan((ahead - off) / 0.02);
	float s = sin(angle);
	float c = cos(angle);
	// Przekrój obraca się razem z osią, więc ciało nie ścina się na boki.
	mat3 turn = mat3(vec3(c, 0.0, -s), vec3(0.0, 1.0, 0.0), vec3(s, 0.0, c));

	vec3 v = VERTEX;
	// Błony: drobne falowanie, płetwy parzyste (z dala od osi) wiosłują mocniej przy staniu w miejscu.
	float side = sign(v.x);
	float paired = smoothstep(0.03, 0.09, abs(v.x) / body_length) * membrane;
	float flutter = sin(phase * 0.5 + b * 9.0 + v.y / body_length * 14.0);
	v.x += membrane * (1.0 - paired) * fin_flutter * body_length * flutter * (0.4 + 0.6 * effort);
	v.y += paired * fin_flutter * 1.6 * body_length * sin(phase * 0.7 + side * 0.8) * (1.0 - 0.6 * effort);

	vec3 section = turn * vec3(v.x, v.y, 0.0);
	vec3 pos = vec3(section.x + off * body_length, section.y, v.z + section.z);
	vec3 n = turn * NORMAL;
	vec3 t = turn * vec3(0.0, 0.0, 1.0);
	vec3 up = vec3(0.0, 1.0, 0.0);

	// Przechył do środka zakrętu wokół osi długiej.
	float roll = bend * bank_max * (0.35 + 0.65 * effort);
	float rs = sin(roll);
	float rc = cos(roll);
	mat3 bank = mat3(vec3(rc, rs, 0.0), vec3(-rs, rc, 0.0), vec3(0.0, 0.0, 1.0));
	VERTEX = bank * pos;
	NORMAL = normalize(bank * n);
	// UV to rzut z boku: U wzdłuż ciała (+Z), góra obrazu to grzbiet (+Y); styczne liczone wprost, wspólne dla obu boków.
	vec3 tt = bank * t;
	TANGENT = normalize(tt - NORMAL * dot(tt, NORMAL) + vec3(1e-5, 0.0, 0.0));
	vec3 uu = bank * up;
	uu -= NORMAL * dot(uu, NORMAL);
	uu -= TANGENT * dot(uu, TANGENT);
	BINORMAL = length(uu) > 0.01 ? normalize(uu) : cross(NORMAL, TANGENT);
	v_shade = 1.0 + (abs(INSTANCE_CUSTOM.w) - 0.5) * 2.0 * shade_variation;
	v_shade *= INSTANCE_CUSTOM.w < 0.0 ? 1.0 : underwater_gain;
}

float interleaved_noise(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	vec4 a = texture(albedo_tex, UV);
	// Alfa liczy się tylko na błonach płetw (G > 0,5), nigdy na ciele: grzbiet widziany z góry miałby inaczej
	// dziurę wzdłuż linii środka. Błony półprzezroczyste jako drobne sito, tło tekstury za płetwą znika.
	if (COLOR.g > 0.5 && a.a < mix(0.3, 0.8, interleaved_noise(FRAGCOORD.xy))) {
		discard;
	}
	ALBEDO = min(a.rgb * tint.rgb * v_shade, vec3(0.95));
	NORMAL_MAP = texture(normal_tex, UV).xyz;
	NORMAL_MAP_DEPTH = normal_strength;
	ROUGHNESS = texture(roughness_tex, UV).r;
	SPECULAR = specular_level;
	METALLIC = 0.0;
	AO = COLOR.r;
	AO_LIGHT_AFFECT = 0.5;
}
