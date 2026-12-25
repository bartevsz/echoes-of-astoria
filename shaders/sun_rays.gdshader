shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;

// Promienie słońca w przestrzeni ekranu: z każdego piksela idziemy w stronę słońca i zbieramy "widoczne niebo przy
// słońcu" z samego bufora głębi (bez kopii ekranu). Drzewa, wieża, wiatrak i góry wycinają w nim smugi.
// Parametry ustawia scripts/world/sun_rays.gd (strojenie: scenes/world/sun_rays.tscn).

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec2 sun_uv = vec2(0.5, 0.2);
uniform vec3 ray_color : source_color = vec3(1.0, 0.82, 0.55);
uniform float strength = 0.4;
uniform float ray_length : hint_range(0.0, 1.0) = 0.85;
uniform float decay : hint_range(0.8, 1.0) = 0.955;
uniform float sun_radius : hint_range(0.05, 2.0) = 0.5;
uniform int samples : hint_range(8, 64) = 32;
// Ile poświaty zostaje na samym niebie (żeby tarcza się nie przepalała).
uniform float sky_amount : hint_range(0.0, 1.0) = 0.25;
// Bliska geometria nie tonie w poświacie: tyle smug zostaje tuż przed kamerą, pełne od far_distance.
uniform float near_amount : hint_range(0.0, 1.0) = 0.2;
uniform float far_distance : hint_range(5.0, 200.0) = 60.0;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

// Odwrócona głębia: niebo (nic nie narysowane) = 0.
float sky_at(vec2 uv) {
	return step(textureLod(depth_texture, uv, 0.0).r, 0.000001);
}

void fragment() {
	vec2 aspect = vec2(VIEWPORT_SIZE.x / VIEWPORT_SIZE.y, 1.0);
	vec2 step_uv = (sun_uv - SCREEN_UV) * ray_length / float(samples);
	float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	float weight = 1.0;
	float total = 0.0;
	float light = 0.0;
	for (int i = 0; i < samples; i++) {
		vec2 p = clamp(SCREEN_UV + step_uv * (float(i) + jitter), vec2(0.001), vec2(0.999));
		vec2 d = (p - sun_uv) * aspect;
		light += sky_at(p) * exp(-dot(d, d) / (sun_radius * sun_radius)) * weight;
		total += weight;
		weight *= decay;
	}
	float amount = light / total * strength;
	float raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	if (raw <= 0.000001) {
		amount *= sky_amount;
	} else {
		vec4 view_pos = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
		amount *= mix(near_amount, 1.0, smoothstep(3.0, far_distance, -view_pos.z / view_pos.w));
	}
	ALBEDO = ray_color * min(amount, 0.6);
}
