shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Płynnie przewijany shader spienionej kaskady wodnej (wodospad na wyspie Terra Incognita).

uniform vec3 water_color : source_color = vec3(0.14, 0.34, 0.44);
uniform vec3 foam_color : source_color = vec3(0.84, 0.91, 0.96);
uniform float scroll_speed : hint_range(0.1, 4.0) = 1.45;
uniform float foam_amount : hint_range(0.0, 1.0) = 0.58;
uniform float base_alpha : hint_range(0.1, 1.0) = 0.82;
uniform float streak_scale : hint_range(2.0, 24.0) = 9.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm_streaks(vec2 p) {
	float v = 0.0;
	v += 0.55 * value_noise(p);
	v += 0.30 * value_noise(p * 2.13 + vec2(1.7, 3.1));
	v += 0.15 * value_noise(p * 4.27 + vec2(5.2, 1.4));
	return v;
}

void fragment() {
	vec2 uv = UV;
	float t = TIME * scroll_speed;

	// Dwie warstwy spływających w dół spienionych strug (UV.y = 0 góra, UV.y = 1 dół).
	vec2 flow_a = vec2(uv.x * streak_scale, uv.y * 2.4 - t);
	vec2 flow_b = vec2(uv.x * streak_scale * 1.65 + 2.3, uv.y * 3.8 - t * 1.38);

	float n_a = fbm_streaks(flow_a);
	float n_b = fbm_streaks(flow_b);
	float streaks = mix(n_a, n_b, 0.45);

	// Silniejsza piana na grzbiecie (góra) i u podnóża rozbryzgu (dół).
	float top_foam = smoothstep(0.24, 0.0, uv.y) * 0.65;
	float bottom_mist = smoothstep(0.68, 1.0, uv.y) * 0.78;
	float foam_mask = clamp(smoothstep(1.0 - foam_amount, 0.92, streaks) + top_foam + bottom_mist, 0.0, 1.0);

	// Miękkie zanikanie na krawędziach bocznych oraz na samej górze i u dołu.
	float edge_x = smoothstep(0.0, 0.18, uv.x) * smoothstep(1.0, 0.82, uv.x);
	float edge_y = smoothstep(0.0, 0.07, uv.y) * smoothstep(1.0, 0.88, uv.y);
	float edge_fade = edge_x * edge_y;

	vec3 col = mix(water_color, foam_color, foam_mask);
	ALBEDO = col;
	ROUGHNESS = mix(0.10, 0.52, foam_mask);
	METALLIC = 0.05;
	SPECULAR = mix(0.85, 0.35, foam_mask);
	EMISSION = foam_color * (foam_mask * 0.12);
	ALPHA = clamp((base_alpha * (0.65 + 0.35 * streaks) + foam_mask * 0.25) * edge_fade, 0.0, 0.95);
}
