shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_burley, specular_schlick_ggx;
// Wydeptana ścieżka nałożona na teren (scripts/tools/build_world_village_forest.gd). UV.x: -1..1 w poprzek,
// COLOR.r: zagłębienie / woda -> mokre błoto, COLOR.a: zanik na końcach. Tekstura w układzie świata.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float tile_m = 2.4;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// lekko ku kamerze, żeby teren (LOD, przekątne siatki) nie przebijał nakładki
	vec3 to_cam = CAMERA_POSITION_WORLD - world_pos;
	float d = length(to_cam);
	VERTEX += inverse(mat3(MODEL_MATRIX)) * (to_cam / max(d, 0.01)) * min(0.015 + d * 0.0025, 0.25);
}

void fragment() {
	vec2 uv = world_pos.xz / tile_m;
	float n = texture(noise_tex, world_pos.xz / 3.1).r;
	float n2 = texture(noise_tex, world_pos.xz / 0.9 + vec2(0.37, 0.61)).r;
	float edge = abs(UV.x) + (n - 0.5) * 0.9 + (n2 - 0.5) * 0.7;
	float a = (1.0 - smoothstep(0.42, 0.86, edge)) * (1.0 - smoothstep(0.86, 1.0, abs(UV.x)));
	float wet = clamp(COLOR.r + (texture(noise_tex, world_pos.xz / 7.0).r - 0.62) * 2.2 * COLOR.g, 0.0, 1.0);
	float puddle = smoothstep(0.6, 0.95, wet) * smoothstep(0.5, 0.62, n);
	vec3 col = texture(albedo_tex, uv).rgb;
	col *= mix(1.0, 0.8, 1.0 - smoothstep(0.0, 0.35, abs(abs(UV.x) - 0.3)));  // koleiny
	col = mix(col, col * vec3(0.55, 0.52, 0.5), wet);
	ALBEDO = mix(col, vec3(0.028, 0.024, 0.02), puddle);
	ROUGHNESS = mix(mix(0.93, 0.5, wet), 0.08, puddle);
	SPECULAR = mix(0.25, 0.5, wet);
	NORMAL_MAP = mix(texture(normal_tex, uv).rgb, vec3(0.5, 0.5, 1.0), puddle);
	ALPHA = a * COLOR.a * 0.96;
}
