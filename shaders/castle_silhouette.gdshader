shader_type spatial;
render_mode unshaded, fog_disabled, blend_mix, depth_draw_never, cull_back, shadows_disabled;

// Ciemniejsza sylwetka zamku z daleka pod słońce (CastleGrounds). Rysowana na gotowej, zamglonej bryle z tych samych
// trójkątów, więc nie zmienia mgły świata ani wyglądu z innych stron i z bliska.
uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 tint : source_color = vec3(0.13, 0.15, 0.19);
uniform float strength : hint_range(0.0, 1.0) = 0.5;
uniform float near_m = 45.0;
uniform float far_m = 85.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 ray = world_pos - CAMERA_POSITION_WORLD;
	float dist = length(ray);
	vec2 flat_ray = normalize(ray.xz);
	float toward = max(dot(flat_ray, normalize(sun_dir.xz)), 0.0);
	ALBEDO = tint;
	ALPHA = strength * smoothstep(near_m, far_m, dist) * toward * toward;
}
