extends GutTest

## Udawany ray tracing w łanie: shadery, materiały i wzory z vegetation_lighting.gdshaderinc.
## Wzory są tu odwzorowane w GDScript (bez renderowania) — zmieniaj razem z shaderem.

const MATERIALS := ["wheat", "rye", "sprouts", "corn", "grass"]
const INC := "res://shaders/vegetation_lighting.gdshaderinc"


func _mat(id: String) -> ShaderMaterial:
	return load("res://materials/vegetation/%s.tres" % id) as ShaderMaterial


func _p(id: String, key: String) -> float:
	return float(_mat(id).get_shader_parameter(key))


func _ao(id: String, h: float, dens: float) -> float:
	var t := pow(smoothstep(0.0, 1.0, h), _p(id, "ao_curve"))
	return lerpf(clampf(1.0 - (1.0 - _p(id, "ao_base")) * dens, 0.0, 1.0), 1.0, t)


func _shadow(id: String, h: float, sun_up: float, gap: float, dens: float) -> float:
	var depth := (1.0 - h + _p(id, "tip_depth")) / maxf(sun_up, 0.2)
	return lerpf(_p(id, "shadow_floor"), 1.0, exp(-_p(id, "shadow_extinction") * dens * depth * (1.0 - 0.9 * gap)))


func _transmission(id: String, v_dot_neg_l: float, h: float) -> float:
	var thin := lerpf(0.12, 1.0, smoothstep(0.15, 1.0, h))
	return pow(clampf(v_dot_neg_l, 0.0, 1.0), _p(id, "translucency_power")) * thin * _p(id, "translucency_strength")


func test_shaders_compile_and_materials_load() -> void:
	for id: String in MATERIALS:
		var mat := _mat(id)
		assert_not_null(mat, id)
		# Lista uniformów jest pusta, gdy shader (z include) się nie skompiluje.
		var names: Array[String] = []
		for u: Dictionary in mat.shader.get_shader_uniform_list():
			names.append(String(u["name"]))
		for key: String in ["ao_base", "shadow_extinction", "translucency_strength", "ground_bounce", "sheen_strength", "gap_texture"]:
			assert_true(names.has(key), "%s: uniform %s" % [id, key])
		assert_not_null(mat.get_shader_parameter("gap_texture"), id + ": maska luk")


func test_parameters_in_range() -> void:
	for id: String in MATERIALS:
		var checked := 0
		for u: Dictionary in _mat(id).shader.get_shader_uniform_list():
			if int(u.get("hint", 0)) != PROPERTY_HINT_RANGE:
				continue
			var value: Variant = _mat(id).get_shader_parameter(u["name"])
			if value == null:
				continue
			var bounds := String(u["hint_string"]).split(",")
			assert_true(float(value) >= float(bounds[0]) and float(value) <= float(bounds[1]), "%s.%s = %s" % [id, u["name"], value])
			checked += 1
		assert_true(checked >= 15, "%s: sprawdzone zakresy (%d)" % [id, checked])
		assert_true(_p(id, "sheen_strength") <= 0.1, id + ": połysk subtelny")


func test_mirrored_formulas_match_shader_source() -> void:
	var code := FileAccess.get_file_as_string(INC)
	for line: String in ["float depth = (1.0 - h + tip_depth) / max(sun_up, 0.2);",
			"float t = exp(-shadow_extinction * dens * depth * (1.0 - 0.9 * gap));",
			"float t = pow(smoothstep(0.0, 1.0, h), ao_curve);",
			"float thin = mix(0.12, 1.0, smoothstep(0.15, 1.0, h));"]:
		assert_true(code.contains(line), "wzór w shaderze: " + line)


func test_occlusion_grows_toward_base_and_with_density() -> void:
	for id: String in MATERIALS:
		var prev := 0.0
		for i in 11:
			var a := _ao(id, i / 10.0, 1.0)
			assert_true(a >= prev, "%s: AO rośnie ku górze (h=%.1f)" % [id, i / 10.0])
			prev = a
		assert_almost_eq(prev, 1.0, 0.001, id + ": wierzchołek bez zasłonięcia")
		assert_true(_ao(id, 0.0, 1.2) < _ao(id, 0.0, 0.6), id + ": gęstsza kępa ciemniejsza u dołu")


func test_canopy_shadow_depends_on_height_sun_and_gaps() -> void:
	for id: String in MATERIALS:
		assert_true(_shadow(id, 1.0, 0.57, 1.0, 1.0) > 0.85, id + ": kłosy w luce prawie w pełnym słońcu")
		assert_true(_shadow(id, 0.2, 0.57, 0.0, 1.0) < _shadow(id, 0.7, 0.57, 0.0, 1.0), id + ": dół ciemniejszy")
		assert_true(_shadow(id, 0.2, 0.25, 0.0, 1.0) < _shadow(id, 0.2, 0.9, 0.0, 1.0), id + ": niskie słońce dłuższa droga")
		assert_true(_shadow(id, 0.2, 0.57, 1.0, 1.0) > _shadow(id, 0.2, 0.57, 0.0, 1.0), id + ": luka przepuszcza")
		assert_true(_shadow(id, 0.0, 0.2, 0.0, 2.0) >= _p(id, "shadow_floor"), id + ": bez czerni")


func test_translucency_rises_when_backlit() -> void:
	# VIEW: od źdźbła do kamery, LIGHT: od źdźbła do słońca.
	var view := Vector3(0.0, 0.2, 1.0).normalized()
	var behind := Vector3(0.0, 0.57, -0.82).normalized()  # słońce za źdźbłem
	var front := Vector3(0.0, 0.57, 0.82).normalized()  # słońce za kamerą
	for id: String in MATERIALS:
		assert_true(_transmission(id, view.dot(-behind), 0.9) > _transmission(id, view.dot(-front), 0.9) + 0.1, id + ": prześwit pod słońce")
		assert_true(_transmission(id, view.dot(-behind), 0.9) > _transmission(id, view.dot(-behind), 0.1), id + ": cienkie czubki mocniej")


func test_crop_meshes_use_group_materials() -> void:
	for pair: Array in [["wheat", "wheat"], ["wheat_far", "wheat"], ["rye", "rye"], ["sprouts", "sprouts"], ["corn", "corn"]]:
		var mesh := CropPlot.mesh_for(pair[0])
		assert_eq(mesh.surface_get_material(0), _mat(pair[1]), "materiał siatki " + String(pair[0]))
