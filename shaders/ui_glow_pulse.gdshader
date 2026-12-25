shader_type canvas_item;
render_mode blend_mix;

// Spokojne „płynięcie energii” po złotych konturach drzew perków .
// strength = 0 wyłącza zmiany jasności (opcja ograniczenia błysków).
uniform float strength : hint_range(0.0, 1.0) = 1.0;
varying vec2 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float wave = sin(local_pos.y * 0.011 + sin(local_pos.x * 0.008) * 2.2 + TIME * 1.5);
	float crest = pow(max(wave, 0.0), 6.0);
	// tylko przygaszanie poza grzbietem fali: rozjaśnianie przesuwałoby barwę złota w żółć
	COLOR.rgb *= 1.0 - strength * 0.09 * (1.0 - crest);
}
