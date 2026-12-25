extends GutTest

## Promienie słońca na world_map: shader, scena, strojenie od wysokości słońca i podpięcie do świata.


func _rays() -> SunRays:
	return (load("res://scenes/world/sun_rays.tscn") as PackedScene).instantiate() as SunRays


func test_shader_compiles_and_reads_only_depth() -> void:
	var shader := load("res://shaders/sun_rays.gdshader") as Shader
	var names: Array[String] = []
	for u: Dictionary in shader.get_shader_uniform_list():
		names.append(String(u["name"]))
	for key: String in ["sun_uv", "strength", "samples", "decay", "sun_radius", "ray_color"]:
		assert_true(names.has(key), "uniform " + key)
	assert_false(shader.code.contains("hint_screen_texture"), "bez kopii ekranu")


func test_low_sun_is_stronger_than_high_sun() -> void:
	var rays := _rays()
	assert_true(rays.elevation_factor(8.0) > rays.elevation_factor(35.0), "świt mocniej niż 35 stopni")
	assert_true(rays.elevation_factor(35.0) > rays.elevation_factor(70.0), "południe subtelnie")
	assert_almost_eq(rays.elevation_factor(-10.0), 0.0, 0.001, "pod horyzontem brak")
	rays.free()


func test_rays_only_when_looking_toward_sun() -> void:
	var rays := _rays()
	var to_sun := Vector3(0.43, 0.57, 0.69).normalized()
	var toward := Vector3(to_sun.x, 0.0, to_sun.z).normalized()
	assert_true(rays.ray_strength(toward, to_sun) > 0.1, "pod słońce")
	assert_almost_eq(rays.ray_strength(-toward, to_sun), 0.0, 0.001, "tyłem do słońca wyłączone")
	rays.free()


func test_world_map_gets_rays_and_fog() -> void:
	var world := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	for i in 5:
		await tree.process_frame
	var rays := world.sun_rays as SunRays
	assert_not_null(rays, "węzeł SunRays")
	assert_not_null(rays.sun, "słońce podpięte")
	assert_not_null(rays.forest_fog, "mgła w lesie")
	assert_not_null(rays.monastery_fog, "mgła w klasztorze")
	assert_not_null(rays.shafts, "snopy z okien")
	assert_not_null(rays.shafts.mesh, "słońce od zachodu daje snopy")
	rays.enabled = false
	assert_false(rays.forest_fog.visible or rays.overlay.visible, "wyłącznik")
	world.queue_free()
	await tree.process_frame


func test_window_shafts_follow_sun_and_stop_at_floor() -> void:
	var rays := _rays()
	rays._shaft_material = ShaderMaterial.new()
	var ray := Vector3(0.815, -0.574, 0.08).normalized()
	var mesh := rays.build_shafts(ray)
	var box := mesh.get_aabb()
	assert_true(box.position.y > -0.01, "snopy kończą się na posadzce")
	assert_true(box.end.x > rays.window_wall_x + 8.0, "snopy sięgają w głąb nawy")
	rays.free()


func test_environment_has_volumetric_fog() -> void:
	var env := load("res://data/world/world_map_environment.tres") as Environment
	assert_true(env.volumetric_fog_enabled, "mgła objętościowa")
