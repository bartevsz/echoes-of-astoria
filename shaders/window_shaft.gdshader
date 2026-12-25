shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

// Snop światła z okna (udawany: szyby klasztoru są nieprzezroczystą dekoracją na pełnej ścianie, więc słońce
// nie wpada naprawdę). Graniastosłup wzdłuż kierunku słońca; miękkie brzegi, zanik z długością i przy geometrii.
// UV.y: 0 przy oknie, 1 na końcu snopa.

uniform sampler2D depth_texture : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec3 shaft_color : source_color = vec3(1.0, 0.82, 0.55);
uniform float strength = 0.12;
uniform float edge_softness : hint_range(0.5, 6.0) = 2.0;
uniform float soft_depth : hint_range(0.05, 3.0) = 0.6;

varying vec3 v_world;

void vertex() {
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float raw = textureLod(depth_texture, SCREEN_UV, 0.0).r;
	vec4 scene = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	float behind = VERTEX.z - scene.z / scene.w;
	float facing = pow(abs(dot(normalize(NORMAL), VIEW)), edge_softness);
	float along = smoothstep(0.0, 0.08, UV.y) * (1.0 - smoothstep(0.45, 1.0, UV.y));
	// Leniwe smugi pyłu.
	float dust = 0.82 + 0.18 * sin(v_world.x * 2.3 + v_world.z * 3.1 + TIME * 0.25) * sin(v_world.y * 4.7 - TIME * 0.17);
	float near_camera = smoothstep(0.3, 2.5, -VERTEX.z);
	ALBEDO = shaft_color * strength * facing * along * dust * near_camera * clamp(behind / soft_depth, 0.0, 1.0);
}
