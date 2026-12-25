shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Subtelne smugi dymu unoszące się z kominów wiosek i tawern (GPU, zero kosztu CPU).

uniform vec3 smoke_color : source_color = vec3(0.68, 0.70, 0.73);
uniform float opacity : hint_range(0.0, 0.5) = 0.24;
uniform float rise_speed = 0.24;

varying float v_seed;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.12);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

void vertex() {
	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_seed = fract(sin(dot(world_origin.xz, vec2(12.98, 78.23))) * 43758.5453);
	float h = clamp(1.0 - UV.y, 0.0, 1.0);
	// Dym lekko pochyla się z wiatrem i rozszerza ku górze.
	float sway = sin(TIME * 0.9 + h * 3.8 + v_seed * 6.283) * 0.28 * h;
	VERTEX.x += h * 0.85 + sway;
	VERTEX.z += h * 0.42 + cos(TIME * 0.7 + h * 3.1 + v_seed * 6.283) * 0.20 * h;
}

void fragment() {
	float h = clamp(1.0 - UV.y, 0.0, 1.0);
	float edge_x = 1.0 - smoothstep(0.15, 0.95, abs(UV.x * 2.0 - 1.0));
	float fade_y = smoothstep(0.0, 0.16, h) * (1.0 - smoothstep(0.45, 1.0, h));

	vec2 nuv = vec2(UV.x * 2.5 + v_seed * 5.0, h * 3.2 - TIME * rise_speed);
	float n = vnoise(nuv) * 0.65 + vnoise(nuv * 2.2 + vec2(1.7, 0.9)) * 0.35;
	float billow = smoothstep(0.32, 0.76, n);

	ALBEDO = smoke_color;
	ALPHA = edge_x * fade_y * billow * opacity;
}
