shader_type spatial;
render_mode blend_mix, cull_back, depth_draw_opaque, diffuse_burley, specular_schlick_ggx;

// Ciało gracza widziane z FPP: to, co leży blisko obiektywu (ręce, tułów), dostaje ściśniętą głębię
// (jak broń, patrz scripts/combat/viewmodel.gd), więc nie przenika przez ściany i wozy.
// Dalsze części (nogi) zachowują zwykłą głębię, żeby nie rysowały się na świecie przed stopami.
// Tekstury są opcjonalne (domyślne nie zmieniają wyglądu); postać gracza podpina je w
// scripts/player/player_appearance.gd. Kolor wierzchołków (liniowy) mnoży albedo.
// UV2 (atlas siatki, wypalony z rzeźby): paint = odcień i przetarcia, sculpt = normalna (RG) + okluzja (B).

uniform vec4 albedo : source_color = vec4(1.0);
uniform float roughness = 0.5;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D metallic_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 uv_scale = vec2(1.0);
uniform sampler2D paint_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D sculpt_tex : hint_default_white, filter_linear_mipmap_anisotropic;
uniform float sculpt = 0.0;
// Dolna granica wypalonej okluzji (głowa: styk żuchwy z szyją inaczej wychodzi jako czarna, postrzępiona linia).
uniform float ao_min = 0.0;
// Spody (żuchwa, styk z szyją) cieniowane jak ściany mniej pochylone w dół: niebo świata daje od dołu prawie czerń.
uniform float under_lift = 0.0;
// Nakładka na UV2 (tylko głowa gracza): oczy i brwi, assets/textures/player/build_player_eyes.py.
uniform sampler2D face_tex : source_color, hint_default_transparent, filter_linear_mipmap_anisotropic;
uniform float z_scale = 0.1;
uniform float near_dist = 0.95;
uniform float far_dist = 1.2;

void vertex() {
	UV *= uv_scale;
	float d = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	Z_CLIP_SCALE = mix(z_scale, 1.0, smoothstep(near_dist, far_dist, d));
}

void fragment() {
	ALBEDO = albedo.rgb * texture(albedo_tex, UV).rgb * COLOR.rgb;
	if (sculpt > 0.0) {
		// Baza styczna dla UV2 z pochodnych ekranowych (działa też na siatkach skórowanych i lustrzanych).
		vec3 data = texture(sculpt_tex, UV2).rgb;
		vec3 dp1 = dFdx(VERTEX);
		vec3 dp2 = dFdy(VERTEX);
		vec2 d1 = dFdx(UV2);
		vec2 d2 = dFdy(UV2);
		vec3 r1 = cross(dp2, NORMAL);
		vec3 r2 = cross(NORMAL, dp1);
		float side = sign(dot(dp1, r1));
		vec3 t = (r1 * d1.x + r2 * d2.x) * side;
		vec3 b = (r1 * d1.y + r2 * d2.y) * side;
		float scale = inversesqrt(max(max(dot(t, t), dot(b, b)), 1e-20));
		vec2 n = (data.rg * 2.0 - 1.0) * sculpt;
		// Wypiek z Blendera: +G wzdłuż V w górę, czyli przeciwnie do V w Godocie.
		NORMAL = normalize(t * scale * n.x - b * scale * n.y + NORMAL * sqrt(max(1.0 - dot(n, n), 0.05)));
		float occlusion = max(data.b, ao_min);
		ALBEDO *= mix(1.0, occlusion, 0.6);
		AO = occlusion;
		AO_LIGHT_AFFECT = 0.4;
	}
	ALBEDO *= texture(paint_tex, UV2).rgb;
	vec4 face = texture(face_tex, UV2);
	ALBEDO = mix(ALBEDO, face.rgb, face.a);
	if (under_lift > 0.0) {
		vec3 world_normal = normalize(mat3(INV_VIEW_MATRIX) * NORMAL);
		world_normal.y = mix(world_normal.y, max(world_normal.y, 0.0), under_lift);
		NORMAL = normalize(mat3(VIEW_MATRIX) * world_normal);
	}
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	ROUGHNESS = clamp(roughness * texture(roughness_tex, UV).r, 0.0, 1.0);
	METALLIC = metallic * texture(metallic_tex, UV).r;
	SPECULAR = specular;
}
