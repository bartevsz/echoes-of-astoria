// Światło włókna (futro i włosy): rozproszone z lekkim zawinięciem, połysk wzdłuż włosa i matowy brzeg pod światło.
void strand_light(vec3 n, vec3 t, vec3 view, vec3 light, vec3 color, float att, float h, float expo, float spec_k, float edge_k,
		inout vec3 diffuse, inout vec3 spec) {
	float ndl = dot(n, light);
	float wrap = clamp((ndl + 0.25) / 1.25, 0.0, 1.0);
	diffuse += color * att * wrap / PI;
	vec3 hv = normalize(view + light);
	float th = dot(t, hv);
	float s = pow(max(1.0 - th * th, 0.0), expo);
	spec += color * att * s * clamp(ndl, 0.0, 1.0) * h * spec_k;
	// pod światło: cienki odblask na końcach włosów przy krawędzi (tylko od słońca zza postaci)
	float edge = 1.0 - clamp(abs(dot(n, view)), 0.0, 1.0);
	float behind = clamp(dot(-view, light), 0.0, 1.0);
	spec += color * att * edge * edge * behind * h * clamp(ndl + 0.5, 0.0, 1.0) * edge_k;
}
