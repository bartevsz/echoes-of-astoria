shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Miękkie, sunące nisko nad ziemią i wodą pasma mgły (mokradła, jeziora, doliny rzek, górskie siodła).
// Zero twardych krawędzi dzięki miękkiej masce owalnej oraz zmiękczeniu w buforze głębi (soft particles).

uniform vec3 mist_color : source_color = vec3(0.76, 0.81, 0.87);
uniform float opacity : hint_range(0.0, 0.6) = 0.22;
uniform float drift_speed = 0.045;
uniform float soft_fade_m = 1.6;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear_mipmap;

varying float v_seed;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.55;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p *= 2.04;
		a *= 0.48;
	}
	return v;
}

void vertex() {
	vec3 world_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	v_seed = fract(sin(dot(world_origin.xz, vec2(17.13, 91.7))) * 43758.5453);
	// Delikatne falowanie pionowe płachty mgły na wietrze.
	VERTEX.y += sin(TIME * 0.45 + v_seed * 6.283 + UV.x * 3.1415) * 0.18;
}

void fragment() {
	vec2 centered = UV * 2.0 - 1.0;
	float radial = 1.0 - smoothstep(0.15, 1.0, length(centered));
	float edge_y = smoothstep(0.0, 0.35, UV.y) * (1.0 - smoothstep(0.55, 1.0, UV.y));

	vec2 flow_uv = UV * vec2(2.6, 1.8) + vec2(TIME * drift_speed + v_seed * 7.0, v_seed * 3.0);
	float wisps = smoothstep(0.28, 0.78, fbm(flow_uv));

	// Zmiękczenie przy zetknięciu z geometrią terenu, kamieniami i wodą.
	float raw_depth = texture(depth_tex, SCREEN_UV).r;
	vec4 upos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw_depth, 1.0);
	float scene_z = -(upos.xyz / upos.w).z;
	float frag_z = -VERTEX.z;
	float depth_fade = clamp((scene_z - frag_z) / max(soft_fade_m, 0.1), 0.0, 1.0);

	// Zanikanie przy bardzo małym dystansie od kamery, żeby mgła nie zasłaniała nagle widoku FPP.
	float near_fade = smoothstep(2.2, 7.5, frag_z);
	// Miękkie wygaszanie przy patrzeniu pod ostrym kątem.
	float view_fade = pow(abs(dot(NORMAL, VIEW)), 0.55);

	ALBEDO = mist_color;
	ALPHA = radial * edge_y * wisps * depth_fade * near_fade * view_fade * opacity;
}
