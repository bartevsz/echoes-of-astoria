shader_type canvas_item;
// Krew / szum przy obrażeniach (claude/hud.md, sekcja 3). Szum w odcieniach szarości generowany w kodzie:
// czerń jest przezroczysta, szarości i biel mają odpowiednią przezroczystość i są pokolorowane na czerwono.
// Ogólną siłę ustawia modulate.a węzła.

uniform sampler2D noise_tex : repeat_enable, filter_linear;
uniform vec3 tint = vec3(0.56, 0.02, 0.015);
uniform vec2 offset = vec2(0.0);

void fragment() {
	float strength = COLOR.a;
	float coarse = texture(noise_tex, UV * vec2(1.5, 1.0) + offset).r;
	float fine = texture(noise_tex, UV * vec2(5.0, 3.2) - offset.yx).r;
	float grey = smoothstep(0.34, 0.86, coarse * 0.72 + fine * 0.28);
	vec2 p = UV * 2.0 - 1.0;
	// Środek ekranu (celownik i cel) zostaje czytelny, plama zbiera się przy brzegach.
	float edge = smoothstep(0.28, 1.2, length(p * vec2(0.9, 1.0)));
	COLOR = vec4(tint * (0.45 + 0.75 * grey), clamp(grey * mix(0.1, 1.0, edge) + edge * edge * 0.25, 0.0, 1.0) * strength);
}
