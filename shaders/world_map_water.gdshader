shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_disabled;

// Woda mapy world.blend (kopia water.gdshader, której inne sceny nie zmieniamy): powierzchnia zanika wraz z
// głębokością przy brzegu (linię wody wyznacza przecięcie z terenem, nie obrys siatki), ciemny mokry pas i delikatna
// piana na styku, bez bezpośrednich odblasków słońca i świateł (specular_disabled).
// Odbicia liczy sam shader i dodaje je w EMISSION (udział z Fresnela). Odbić silnika użyć się nie da: SDFGI
// nadpisuje je rozmytą poświatą (także RADIANCE). Promień idzie po buforze głębi (SSR tylko na wodzie, SSR
// w Environment zostaje wyłączone); chybiony płynnie przechodzi w niebo (z ekranu, a poza nim liczone jak
// w sky_world.gdshader). Jakość: ssr_steps (0 = wyłączone), ssr_strength, ssr_max_distance, wave_quality.

#define WATER_SSR
#include "res://shaders/world_map_water_common.gdshaderinc"
