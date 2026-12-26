shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, diffuse_burley, specular_disabled;

// Kręgi na wodzie wokół potwora (scripts/ai/monster_water_fx.gd): dwa rozchodzące się grzbiety fali z ciemną
// doliną, zanikające z wiekiem. To ostrzeżenie przed atakiem: ma być czytelne także na wodzie z odbiciami.
// Kontrast robi ciemny pierścień i matowy grzbiet; bez błysków i bez własnej poświaty.

uniform vec3 crest_color : source_color = vec3(0.44, 0.48, 0.46);
uniform vec3 trough_color : source_color = vec3(0.006, 0.012, 0.015);

instance uniform float life : hint_range(0.0, 1.0) = 1.0;
instance uniform float strength : hint_range(0.0, 1.0) = 1.0;
instance uniform float seed = 0.0;

float band(float r, float at, float width) {
	return exp(-pow((r - at) / width, 2.0));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	r += (sin(a * 3.0 + seed) * 0.02 + sin(a * 7.0 - seed * 1.7) * 0.012) * life;
	float front = mix(0.1, 0.92, 1.0 - pow(1.0 - life, 2.0));
	float w = mix(0.05, 0.035, life);
	float crest = band(r, front, w) + 0.6 * band(r, front * 0.68, w) + 0.35 * band(r, front * 0.4, w);
	// Dolina szersza od grzbietu i po obu jego stronach z przodu: jasna linia zawsze leży na ciemnym tle.
	float trough = band(r, front - w * 1.9, w * 1.4) + 0.6 * band(r, front * 0.68 - w * 1.9, w * 1.4)
			+ 0.5 * band(r, front + w * 1.7, w);
	float broken = 0.65 + 0.35 * sin(a * 5.0 + seed * 3.0 + life * 2.0);
	float out_fade = pow(1.0 - life, 1.4) * strength * (1.0 - smoothstep(0.92, 1.0, r));
	ALBEDO = mix(trough_color, crest_color, clamp(crest * 1.3 - trough * 0.5, 0.0, 1.0));
	ALPHA = clamp((crest * 0.6 * broken + trough * 0.72) * out_fade, 0.0, 0.88);
	ROUGHNESS = 1.0;
}
