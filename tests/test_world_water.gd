extends GutTest

## Woda mapy: odbicia ekranowe tylko w jej shaderze i parametry jakości dla menu grafiki.

const SHADER := "res://shaders/world_map_water.gdshader"
const MATERIAL := "res://data/world/world_map_water.tres"
const BASIC := "res://shaders/world_map_water_basic.gdshader"
const COMMON := "res://shaders/world_map_water_common.gdshaderinc"
const Quality := preload("res://scripts/world/water_quality.gd")


## Kod pliku razem ze wspólną częścią (Shader.code nie rozwija #include).
func _code(path: String) -> String:
	return (load(path) as Shader).code + FileAccess.get_file_as_string(COMMON)


func _uniforms(path := SHADER) -> Array[String]:
	var names: Array[String] = []
	for u: Dictionary in (load(path) as Shader).get_shader_uniform_list():
		names.append(String(u["name"]))
	return names


func test_shader_compiles_with_quality_uniforms() -> void:
	var names := _uniforms()
	for key: String in ["ssr_steps", "ssr_strength", "ssr_max_distance", "wave_quality"]:
		assert_true(names.has(key), "uniform " + key)
	var code := _code(SHADER)
	assert_true(code.contains("hint_screen_texture") and code.contains("hint_depth_texture"), "marsz po ekranie")
	assert_true(code.contains("if (ssr_steps > 0)"), "0 kroków omija odbicia")
	assert_true(code.contains("specular_disabled"), "bez błysków świateł i bez odbić z SDFGI")


func test_material_sets_quality_and_draws_before_other_transparent() -> void:
	var mat := load(MATERIAL) as ShaderMaterial
	assert_true(int(mat.get_shader_parameter("ssr_steps")) > 0)
	assert_true(float(mat.get_shader_parameter("ssr_max_distance")) > 0.0)
	assert_true(mat.get_shader_parameter("ssr_strength") != null)
	assert_true(mat.get_shader_parameter("wave_quality") != null)
	# Woda czyta kopię ekranu: kręgi potworów muszą być rysowane po niej.
	assert_true(mat.render_priority < 0, "woda przed kręgami")


func test_environment_keeps_ssr_off() -> void:
	for path: String in ["res://data/world/world_map_environment.tres", "res://data/world/fort_castle_environment.tres"]:
		assert_false((load(path) as Environment).ssr_enabled, path)


func test_reflected_sky_matches_world_sky() -> void:
	var sky := (load("res://shaders/sky_world.gdshader") as Shader).code
	var water := _code(SHADER)
	for line: String in ["uniform vec3 sky_top_color : source_color = vec3(0.33, 0.38, 0.44);",
			"uniform vec3 sky_horizon_color : source_color = vec3(0.60, 0.57, 0.60);",
			"uniform vec3 cloud_dark_color : source_color = vec3(0.24, 0.27, 0.32);",
			"uniform vec3 cloud_light_color : source_color = vec3(0.78, 0.78, 0.80);"]:
		assert_true(sky.contains(line), "niebo: " + line)
		assert_true(water.contains(line), "woda: " + line)


func test_basic_water_has_same_uniforms_and_no_screen_read() -> void:
	var full := _uniforms()
	var basic := _uniforms(BASIC)
	for key: String in full:
		if key != "screen_tex" and key != "depth_near":
			assert_true(basic.has(key), "uniform " + key)
	assert_false(basic.has("screen_tex"))
	assert_false((load(BASIC) as Shader).code.contains("#define WATER_SSR"))
	assert_true((load(SHADER) as Shader).code.contains("#define WATER_SSR"))


func test_quality_swaps_shader_in_memory_and_keeps_params() -> void:
	var mat := load(MATERIAL) as ShaderMaterial
	var steps: int = mat.get_shader_parameter("ssr_steps")
	assert_true(Quality.apply(0) == mat, "ten sam materiał")
	assert_eq(mat.shader.resource_path, BASIC)
	assert_eq(int(mat.get_shader_parameter("ssr_steps")), steps)
	Quality.apply(16)
	assert_eq(mat.shader.resource_path, SHADER)
