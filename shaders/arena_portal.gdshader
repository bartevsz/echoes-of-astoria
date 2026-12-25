shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;

// Wirujaca tafla portalu areny treningowej: fioletowo-turkusowy wir, jasniejszy przy brzegu i w srodku.
uniform vec4 color_a : source_color = vec4(0.35, 0.2, 1.0, 1.0);
uniform vec4 color_b : source_color = vec4(0.2, 0.9, 1.0, 1.0);
uniform float speed = 0.6;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float swirl = sin(a * 3.0 + r * 9.0 - TIME * speed * 6.0) * 0.5 + 0.5;
	float rings = sin(r * 18.0 - TIME * speed * 8.0) * 0.5 + 0.5;
	vec3 col = mix(color_a.rgb, color_b.rgb, swirl);
	float edge = smoothstep(1.0, 0.82, r);
	float core = smoothstep(0.35, 0.0, r);
	float glow = (0.35 + 0.5 * rings * swirl + 0.9 * core) * edge;
	ALBEDO = col * glow * 1.6;
	ALPHA = edge;
}
