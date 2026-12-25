shader_type spatial;
// Płomień pochodni, kominka i kosza w zamku: płaszczyzna obracana wokół pionu do kamery, kształt i ruch z szumu
// liczonego w shaderze (bez tekstury). UV: x w poprzek, y = 0 przy palenisku, 1 na czubku.
// COLOR.r = przesunięcie fazy (każdy język ognia rusza się inaczej). Siatki tworzy build_castle_scene.gd.
render_mode unshaded, cull_disabled, shadows_disabled, blend_mix, depth_draw_never, fog_disabled;

uniform vec3 core_color : source_color = vec3(1.0, 0.86, 0.52);
uniform vec3 mid_color : source_color = vec3(1.0, 0.47, 0.10);
uniform vec3 edge_color : source_color = vec3(0.62, 0.10, 0.02);
uniform float energy = 3.2;
uniform float speed = 1.25;

varying float phase;

void vertex() {
	phase = COLOR.r * 37.0 + MODEL_MATRIX[3].x * 1.7 + MODEL_MATRIX[3].z * 2.3;
	// UV2.x = odległość wierzchołka od osi języka; w siatce pasek stoi skośnie: (x, 0, 0.5 x) od osi.
	vec3 axis = VERTEX - vec3(UV2.x, 0.0, UV2.x * 0.5);
	vec3 world_axis = (MODEL_MATRIX * vec4(axis, 1.0)).xyz;
	vec3 to_cam = CAMERA_POSITION_WORLD - world_axis;
	vec2 flat_dir = normalize(to_cam.xz + vec2(0.0001));
	vec3 right = vec3(flat_dir.y, 0.0, -flat_dir.x);
	float size = length(MODEL_MATRIX[1].xyz);
	vec3 p = world_axis + right * UV2.x * size;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(p, 1.0)).xyz;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void fragment() {
	float t = TIME * speed + phase;
	float y = UV.y;
	float n = noise(vec2(UV.x * 3.0 + phase, y * 2.4 - t * 1.9)) * 0.65 + noise(vec2(UV.x * 7.0 - phase, y * 5.0 - t * 3.4)) * 0.35;
	// Im wyżej, tym bardziej płomień się wygina i strzępi.
	float x = (UV.x - 0.5) * 2.0 + (n - 0.5) * 0.95 * y + sin(t * 2.1) * 0.10 * y;
	float wide = mix(0.62, 0.90, smoothstep(0.0, 0.24, y)) * pow(max(1.0 - y, 0.0), 0.72);
	float body = 1.0 - abs(x) / max(wide, 0.001);
	float top = 1.0 - y + (n - 0.55) * 0.75;
	float heat = clamp(min(body * 1.5, top * 1.7), 0.0, 1.0);
	heat *= smoothstep(0.0, 0.07, y);
	vec3 c = mix(edge_color, mid_color, smoothstep(0.05, 0.42, heat));
	c = mix(c, core_color, smoothstep(0.45, 0.95, heat * (1.15 - 0.45 * y)));
	ALBEDO = c * energy * mix(0.45, 1.0, heat);
	ALPHA = smoothstep(0.02, 0.40, heat) * 0.94;
}
