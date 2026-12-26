// Wspólne słomy stogów: barwa, drżenie końcówek od wiatru i światło wzdłuż źdźbła (jak w futrze).
#include "res://shaders/strand_light.gdshaderinc"

uniform vec3 straw_color : source_color = vec3(0.7, 0.55, 0.25);
uniform float wind_speed = 2.1;
uniform float tip_sway_m = 0.007;

// Drżą tylko końce (h = 0..1 od nasady), bryła stogu stoi.
vec3 straw_tremble(vec3 vert, float h, mat4 model) {
	vec3 origin = model[3].xyz;
	float phase = TIME * wind_speed + origin.x * 0.31 + origin.z * 0.23;
	float gust = sin(phase * 0.37) * 0.5 + 0.5;
	float fine = dot(vert, vec3(17.0, 13.0, 19.0));
	return vec3(sin(phase + fine), 0.3 * sin(phase * 1.7 + fine * 1.3), cos(phase * 1.2 + fine * 0.7))
			* tip_sway_m * (0.35 + 0.65 * gust) * h * h;
}
