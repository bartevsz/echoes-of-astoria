shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Mroczna, lśniąca tafla wody dla morza, rzek i jezior wyspy Terra Incognita.

uniform vec3 deep_color : source_color = vec3(0.025, 0.075, 0.11);
uniform vec3 shallow_color : source_color = vec3(0.07, 0.18, 0.22);
uniform float ripple_scale = 0.16;
uniform float ripple_speed = 0.35;

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = v_world_pos.xz * ripple_scale;
	float t = TIME * ripple_speed;
	float w1 = sin(p.x * 1.7 + t * 1.4 + cos(p.y * 1.3 - t));
	float w2 = cos(p.y * 2.1 - t * 1.2 + sin(p.x * 1.5 + t * 0.8));
	float w3 = sin((p.x + p.y) * 3.1 + t * 1.9) * 0.5;
	vec3 wn = normalize(vec3((w1 + w3) * 0.055, 1.0, (w2 - w3) * 0.055));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.5);
	ALBEDO = mix(deep_color, shallow_color, clamp(fresnel * 1.35 + 0.15, 0.0, 1.0));
	ROUGHNESS = 0.04;
	METALLIC = 0.15;
	SPECULAR = 0.92;
	ALPHA = mix(0.80, 0.96, fresnel);
}
