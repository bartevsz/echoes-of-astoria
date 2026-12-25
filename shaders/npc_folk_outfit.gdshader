shader_type spatial;
// Kopia enemy_outfit.gdshader z tablicą 64 warstw dla postaci z data/npc_villagers.json "folk".
// Cały strój w JEDNEJ powierzchni (jeden draw call): skóry, tkaniny, twarz, metal i frędzle są
// warstwami tablic tekstur z assets/textures/fabric/build_fabric_library.py. Numer warstwy siedzi w UV2.y
// (EnemyAppearance), UV są w metrach (twarz i frędzle: 0..1). Kolor wierzchołka to barwa, odcień i zużycie.
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform sampler2DArray albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
// xy: 1 / metry na kafel, z: metaliczność, w: rozjaśnienie (kolor wierzchołka mieści się w 0..1).
uniform vec4 layers[64];
uniform float normal_depth = 1.3;

varying flat float layer;

void vertex() {
	layer = floor(UV2.y + 0.5);
}

void fragment() {
	vec4 p = layers[int(layer)];
	vec3 uvw = vec3(UV * p.xy, layer);
	vec4 t = texture(albedo_tex, uvw);
	ALBEDO = t.rgb * COLOR.rgb * p.w;
	METALLIC = p.z;
	ROUGHNESS = texture(roughness_tex, uvw).r;
	NORMAL_MAP = texture(normal_tex, uvw).rgb;
	NORMAL_MAP_DEPTH = normal_depth;
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
}
