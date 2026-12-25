// Wspólny ruch i oświetlenie futra (powłoki i kosmyki na sylwetce). Sterowanie: scripts/vfx/fur_coat.gd.
instance uniform vec3 fur_sway = vec3(0.0); // ugięcie z bezwładności w układzie siatki (ułamek długości włosa)
instance uniform vec3 fur_omega = vec3(0.0); // opóźnienie obrotu ciała (rad)
instance uniform vec4 fur_state = vec4(0.0, 0.0, 1.0, 0.0); // zjeżenie, wilgoć, skala długości, wygaszanie warstw
instance uniform float flash_amount : hint_range(0.0, 1.0) = 0.0;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap;
uniform float tip_tint = 1.25;
uniform float root_tint = 0.7;
uniform float wind_speed = 1.65;
uniform float wind_strength = 0.16;
uniform vec3 pivot = vec3(0.0, 0.6, 0.0);

// Przesunięcie końca włosa (układ siatki) dla włosa długości len na wysokości h (0..1).
vec3 fur_motion(vec3 vert, float len, float h, mat4 model) {
	mat3 to_local = inverse(mat3(model));
	vec3 origin = model[3].xyz;
	float phase = origin.x * 0.27 + origin.z * 0.21 + TIME * wind_speed;
	float gust = sin(phase) * 0.6 + sin(phase * 2.3 + dot(vert, vec3(7.0, 5.0, 6.0))) * 0.4;
	vec3 wind = vec3(gust, 0.0, cos(phase * 0.85) * 0.55) * wind_strength;
	vec3 d = to_local * (wind + vec3(0.0, -0.28, 0.0)) + fur_sway + cross(fur_omega, vert - pivot);
	float l = length(d);
	d *= l > 0.85 ? 0.85 / l : 1.0;
	// mokra sierść klei się i prawie nie rusza
	return d * len * h * h * (1.0 - 0.7 * fur_state.y);
}

vec3 fur_color(vec3 base, float h) {
	vec3 c = base * mix(root_tint, tip_tint, h);
	return c * (1.0 - 0.35 * fur_state.y);
}

// Światło: rozproszone z lekkim zawinięciem + słaby połysk wzdłuż włosa (bez poświaty na krawędziach).
void fur_light(vec3 n, vec3 t, vec3 view, vec3 light, vec3 color, float att, float h, float wet, inout vec3 diffuse, inout vec3 spec) {
	float ndl = dot(n, light);
	float wrap = clamp((ndl + 0.25) / 1.25, 0.0, 1.0);
	diffuse += color * att * wrap / PI;
	vec3 hv = normalize(view + light);
	float th = dot(t, hv);
	float s = pow(max(1.0 - th * th, 0.0), mix(24.0, 36.0, wet));
	spec += color * att * s * clamp(ndl, 0.0, 1.0) * h * mix(0.012, 0.016, wet);
	// pod światło: cienki, matowy odblask na końcach włosów przy krawędzi (tylko od słońca zza zwierzęcia)
	float edge = 1.0 - clamp(abs(dot(n, view)), 0.0, 1.0);
	float behind = clamp(dot(-view, light), 0.0, 1.0);
	spec += color * att * edge * edge * behind * h * clamp(ndl + 0.5, 0.0, 1.0) * 0.13;
}
