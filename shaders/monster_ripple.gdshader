shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, diffuse_burley;

// Kręgi na wodzie wokół potwora (scripts/ai/monster_water_fx.gd): dwa rozchodzące się grzbiety fali z ciemną
// doliną, zanikające z wiekiem. Grzbiet łapie światło nieba przez normalną, bez własnej poświaty.

uniform vec3 crest_color : source_color = vec3(0.46, 0.5, 0.48);
uniform vec3 trough_color : source_color = vec3(0.02, 0.035, 0.04);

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
	float trough = band(r, front - w * 2.0, w) + 0.6 * band(r, front * 0.68 - w * 2.0, w);
	float broken = 0.65 + 0.35 * sin(a * 5.0 + seed * 3.0 + life * 2.0);
	float out_fade = pow(1.0 - life, 1.4) * strength * (1.0 - smoothstep(0.92, 1.0, r));
	ALBEDO = mix(trough_color, crest_color, clamp(crest - trough * 0.5, 0.0, 1.0));
	ALPHA = clamp((crest * 0.42 * broken + trough * 0.4) * out_fade, 0.0, 0.8);
	ROUGHNESS = 0.18;
	SPECULAR = 0.4;
}
