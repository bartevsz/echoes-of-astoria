// Funkcja light() dla roślin (włączać po vegetation_lighting.gdshaderinc).

void light() {
	vec3 up = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	float sun_up = dot(LIGHT, up);
	float shadow = 1.0;
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 sun_world = (INV_VIEW_MATRIX * vec4(LIGHT, 0.0)).xyz;
		// W oddali plamki uśredniamy, żeby nie migotały.
		float far_fade = smoothstep(35.0, 70.0, distance(v_world, INV_VIEW_MATRIX[3].xyz));
		float gap = mix(vl_gap(v_world, sun_world, v_h), 0.4, far_fade);
		shadow = vl_canopy_shadow(v_h, sun_up, gap, v_density);
	}
	float ao = vl_ao(v_h, v_density);
	float ndl = clamp((dot(NORMAL, LIGHT) + wrap) / (1.0 + wrap), 0.0, 1.0);
	vec3 radiance = LIGHT_COLOR * ATTENUATION / PI;

	vec3 direct = vec3(ndl * shadow);
	// Jedno "odbicie": dół bierze barwę gleby/trawy, góra lekko niebo.
	direct += (ground_bounce_color * ground_bounce * (1.0 - v_h) + sky_tint_color * sky_bounce * v_h) * ao * max(sun_up, 0.0);
	direct += translucency_color * vl_transmission(dot(VIEW, -LIGHT), v_h) * mix(0.3, 1.0, shadow);
	DIFFUSE_LIGHT += direct * radiance * (LIGHT_IS_DIRECTIONAL ? sun_gain : 1.0);

	// Woskowy połysk wzdłuż źdźbła (Kajiya–Kay), przycięty, bez przepaleń.
	if (LIGHT_IS_DIRECTIONAL) {
		vec3 lean = vec3(v_tint - 0.5, 1.6, fract(v_tint * 7.13) - 0.5);
		vec3 tangent = normalize((VIEW_MATRIX * vec4(lean, 0.0)).xyz);
		float th = dot(tangent, normalize(LIGHT + VIEW));
		float sheen = pow(max(1.0 - th * th, 0.0), sheen_power * 0.5) * max(sun_up, 0.0);
		SPECULAR_LIGHT += sheen_color * min(sheen * sheen_strength * v_h * v_h * shadow, 0.12) * radiance;
	}
}
