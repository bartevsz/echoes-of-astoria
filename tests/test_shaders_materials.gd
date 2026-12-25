extends GutTest

## Testy shaderów, materiałów i środowisk (woda, hit flash, WorldEnvironment świata i areny).


func _uniform_names(shader: Shader) -> Array[String]:
	var names: Array[String] = []
	for u: Dictionary in shader.get_shader_uniform_list():
		names.append(String(u.get("name", "")))
	return names


func test_water_shader_and_material_load() -> void:
	var shader := load("res://shaders/water.gdshader") as Shader
	assert_not_null(shader, "shader wody wczytany")
	var mat := load("res://materials/water.tres") as ShaderMaterial
	assert_not_null(mat, "materiał wody wczytany")
	assert_eq(mat.shader, shader, "materiał używa shadera wody")
	var code := shader.code
	assert_true(code.contains("hint_depth_texture"), "woda czyta bufor głębi")
	assert_true(code.contains("ALPHA"), "woda jest przezroczysta")
	var names := _uniform_names(shader)
	assert_true(names.has("foam_width_m"), "parametr piany")
	assert_true(names.has("depth_fade_m"), "parametr absorpcji głębi")


func test_hit_flash_has_flash_amount() -> void:
	var shader := load("res://shaders/hit_flash.gdshader") as Shader
	assert_not_null(shader, "shader hit flash wczytany")
	assert_true(shader.code.contains("instance uniform float flash_amount"), "flash_amount jako instance uniform")
	assert_not_null(load("res://materials/hit_flash.tres") as ShaderMaterial, "materiał hit flash")


func test_environments_load() -> void:
	for path: String in ["res://environment/world_environment.tres", "res://environment/arena_environment.tres"]:
		var env := load(path) as Environment
		assert_not_null(env, path)
		if env != null:
			assert_eq(env.background_mode, Environment.BG_SKY, "tło niebo: " + path)
			assert_not_null(env.sky, "sky: " + path)
			assert_eq(env.reflected_light_source, Environment.REFLECTION_SOURCE_SKY, "odbicia z nieba: " + path)
			assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_ACES, "ACES: " + path)
			assert_true(env.ssao_enabled and env.fog_enabled and env.glow_enabled, "SSAO/mgła/glow: " + path)


func test_environments_share_swappable_sky() -> void:
	var sky := load("res://environment/sky_world.tres") as Sky
	assert_not_null(sky, "osobny zasób nieba")
	for path: String in ["res://environment/world_environment.tres", "res://environment/arena_environment.tres"]:
		var env := load(path) as Environment
		assert_eq(env.sky, sky, "środowisko używa wspólnego sky_world.tres: " + path)


func test_sky_shader_has_clouds_and_stars() -> void:
	var shader := load("res://shaders/sky_world.gdshader") as Shader
	assert_not_null(shader, "shader nieba wczytany")
	assert_eq(shader.get_mode(), Shader.MODE_SKY, "shader_type sky")
	var names := _uniform_names(shader)
	for u: String in ["cloud_coverage", "cloud_density", "star_intensity"]:
		assert_true(names.has(u), "uniform " + u)
	var sky := load("res://environment/sky_world.tres") as Sky
	assert_true(sky.sky_material is ShaderMaterial, "niebo używa shadera (do podmiany na Panorama)")


func test_wetness_mask_and_terrain_override() -> void:
	var mask := load("res://assets/textures/wetness_mask.png") as Texture2D
	assert_not_null(mask, "maska wilgoci wczytana")
	if mask != null:
		assert_ge(mask.get_width(), 2048, "maska ≥ 2048 px")
	var shader := load("res://shaders/terrain_wet.gdshader") as Shader
	assert_not_null(shader, "override shadera terenu")
	var names := _uniform_names(shader)
	for u: String in ["wetness_mask", "wetness_amount", "wetness_contrast", "wetness_scale_m", "wetness_shore_height_m"]:
		assert_true(names.has(u), "uniform " + u)


func test_riverbed_mask_derivative() -> void:
	var tex := load("res://assets/textures/riverbed_mask.png") as Texture2D
	assert_not_null(tex, "pochodna maski dna rzeki")
	var shader := load("res://shaders/terrain_wet.gdshader") as Shader
	var names := _uniform_names(shader)
	for u: String in ["riverbed_mask", "riverbed_tile_m", "riverbed_stone_layer"]:
		assert_true(names.has(u), "uniform " + u)
