shader_type spatial;
// Stojąca woda w cysternie. Pod ziemią nie ma czego odbić (sondy powstają przy zgaszonych światłach), więc zwykły
// materiał wygląda jak czarna dziura. Tu dwie warstwy drobnej fali łapią błysk pochodni, a słaby udawany odblask
// sklepienia rysuje taflę i jej ruch.
render_mode cull_back, shadows_disabled;

uniform sampler2D normal_map : hint_normal, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 deep_color : source_color = vec3(0.035, 0.10, 0.11);
uniform vec3 glint_color : source_color = vec3(0.30, 0.45, 0.50);
uniform float glint_energy = 0.55;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = world_pos.xz;
	vec3 a = texture(normal_map, uv * 0.31 + vec2(TIME * 0.008, TIME * 0.005)).xyz;
	vec3 b = texture(normal_map, uv * 0.53 - vec2(TIME * 0.006, -TIME * 0.009)).xyz;
	vec2 wave = (a.xy + b.xy - 1.0);
	NORMAL_MAP = vec3(wave * 0.5 + 0.5, 1.0);
	NORMAL_MAP_DEPTH = 0.6;
	ALBEDO = deep_color;
	ROUGHNESS = 0.08;
	SPECULAR = 0.7;
	// Wąskie jasne pasy tam, gdzie obie fale pochylają się w jedną stronę; mocniejsze przy patrzeniu pod kątem.
	float band = 1.0 - smoothstep(0.0, 0.09, abs(wave.x + wave.y * 0.6 - 0.06));
	float grazing = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	EMISSION = glint_color * glint_energy * (band * (0.12 + 0.3 * grazing) + 0.10 * grazing) + deep_color * 0.04;
}
