shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Głazy world_map (assets/models/rocks): triplanar w układzie skały (tekstura nie „płynie” po przesunięciu),
// mech i porosty od góry, ziemia u podstawy (y = 0 modelu to linia gruntu), zimna wilgoć.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rough_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_m = 2.6;
uniform float normal_strength : hint_range(0.0, 2.0) = 1.0;
uniform vec3 moss_color : source_color = vec3(0.20, 0.25, 0.11);
uniform float moss_amount : hint_range(0.0, 1.0) = 0.75;
uniform vec3 dirt_color : source_color = vec3(0.17, 0.13, 0.09);
uniform float dirt_height_m : hint_range(0.0, 2.0) = 0.45;
uniform float wetness : hint_range(0.0, 1.0) = 0.6;

varying vec3 v_pos;
varying vec3 v_obj_n;
varying vec3 v_scale;

void vertex() {
	v_scale = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_pos = VERTEX * v_scale;
	v_obj_n = NORMAL / v_scale;
}

vec4 tri(sampler2D tex, vec3 p, vec3 w) {
	return texture(tex, p.zy) * w.x + texture(tex, p.xz) * w.y + texture(tex, p.xy) * w.z;
}

vec3 unpack(vec2 rg) {
	vec2 xy = (rg * 2.0 - 1.0) * normal_strength;
	return vec3(xy, sqrt(clamp(1.0 - dot(xy, xy), 0.0, 1.0)));
}

void fragment() {
	vec3 n = normalize(v_obj_n);
	vec3 w = pow(abs(n), vec3(5.0));
	w /= w.x + w.y + w.z;
	vec3 p = v_pos / tile_m;
	vec3 col = tri(albedo_tex, p, w).rgb;
	float rough = tri(rough_tex, p, w).r;
	// Normalne (blend „whiteout”) w układzie skały.
	vec3 tx = unpack(texture(normal_tex, p.zy).rg);
	vec3 ty = unpack(texture(normal_tex, p.xz).rg);
	vec3 tz = unpack(texture(normal_tex, p.xy).rg);
	tx = vec3(tx.xy + n.zy, tx.z * n.x);
	ty = vec3(ty.xy + n.xz, ty.z * n.y);
	tz = vec3(tz.xy + n.xy, tz.z * n.z);
	vec3 obj_n = normalize(tx.zyx * w.x + ty.xzy * w.y + tz.xyz * w.z);
	vec3 world_n = normalize(mat3(MODEL_MATRIX) * (obj_n / v_scale));

	// Albedo jest liniowe (śr. ok. 0,06), stąd mnożnik szumu.
	float blot = texture(albedo_tex, v_pos.xz * 0.21 + v_pos.y * 0.13).r * 12.0;
	float fine = texture(albedo_tex, v_pos.xz * 0.9 + v_pos.y * 0.7).g * 12.0;
	float base = 1.0 - smoothstep(0.0, dirt_height_m, v_pos.y + (blot - 0.7) * 0.35);
	float moss = smoothstep(0.78, 1.05, world_n.y + (blot - 0.75) * 0.7 + (fine - 0.75) * 0.35) * moss_amount;
	vec3 moss_col = moss_color * (0.55 + fine * 0.55);

	float wet = wetness * clamp(smoothstep(0.2, 0.9, world_n.y) * 0.6 + base * 0.8 + (0.8 - blot) * 0.5, 0.0, 1.0);
	col *= 1.0 - 0.22 * wet;
	rough = mix(rough, 0.55, wet * 0.7);
	col = mix(col, moss_col, moss);
	col = mix(col, dirt_color * (0.7 + fine * 0.45), base * 0.85);
	rough = mix(rough, 0.92, max(moss, base * 0.6));

	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.4;
	AO = mix(0.6, 1.0, smoothstep(-0.1, dirt_height_m * 1.8 + 0.01, v_pos.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
}
