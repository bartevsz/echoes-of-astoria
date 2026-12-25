// Ruch włosów dokładany do dzisiejszego materiału stroju (HairMesh.material_for wstawia to do kopii jego shadera).
// COLOR.a = udział w bujaniu: 0 u nasady i poza włosami, 1 na końcówkach. Wygląd (fragment) bez zmian.
// Sterowanie: scripts/vfx/hair_sim.gd (keep_out() = HairSim.constrain).

instance uniform vec3 hair_sway = vec3(0.0);
instance uniform vec4 hair_head = vec4(0.0, 1.7, 0.0, 0.6); // punkt w głowie i zasięg ograniczenia
instance uniform vec4 hair_torso = vec4(0.0, 1.0, 0.0, 0.6); // dolny koniec osi tułowia i zasięg
instance uniform vec3 hair_neck = vec3(0.0, 1.55, 0.0);

vec3 keep_out(vec3 rest, vec3 moved, vec3 a, vec3 b, float r) {
	vec3 ab = b - a;
	float len2 = max(dot(ab, ab), 0.000001);
	vec3 c0 = a + ab * clamp(dot(rest - a, ab) / len2, 0.0, 1.0);
	vec3 c1 = a + ab * clamp(dot(moved - a, ab) / len2, 0.0, 1.0);
	float limit = min(length(rest - c0), r);
	float d = length(moved - c1);
	return d < limit && d > 0.00001 ? c1 + (moved - c1) * (limit / d) : moved;
}

vec3 hair_motion(vec3 rest, float w, mat4 model, float time) {
	mat3 to_local = inverse(mat3(model));
	float phase = model[3].x * 0.27 + model[3].z * 0.21 + time * 1.65;
	vec3 wind = to_local * vec3(sin(phase) * 0.6 + sin(phase * 2.3 + rest.y * 5.0) * 0.4, 0.0, cos(phase * 0.85) * 0.55);
	vec3 moved = rest + (hair_sway + wind * 0.012) * w * w;
	moved = keep_out(rest, moved, hair_head.xyz, hair_head.xyz, hair_head.w);
	return keep_out(rest, moved, hair_torso.xyz, hair_neck, hair_torso.w);
}
