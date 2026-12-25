extends GutTest

## Testy terenu wyspy „Terra Incognita” wygenerowanego z karty wyspy:
## dane (heightmapa, wymiary), zgodność POI z mapą, siatka, kolizja, woda i start gracza.


func _poi_height(data: TerrainData, id: String) -> float:
	var p := data.find_poi(id)
	var arr: Array = p.get("px", [0, 0])
	var xz := data.map_px_to_world(Vector2(float(arr[0]), float(arr[1])))
	return data.height_at_world(xz.x, xz.y)


func test_terrain_data_loads_with_expected_size_and_range() -> void:
	var data := TerrainData.new()
	assert_true(data.load_from_disk(), "dane terenu wczytane")
	assert_eq(data.width, 1024, "szerokość heightmapy")
	assert_eq(data.depth, 575, "głębokość heightmapy")
	assert_almost_eq(data.world_size_x, 2048.0, 1e-3, "szerokość świata 2048 m")
	assert_almost_eq(data.world_size_z / data.world_size_x, 736.0 / 1309.0, 1e-4, "proporcje świata zgodne z kartą")
	assert_almost_eq(data.height_max, 140.0, 0.01, "najwyższy punkt 140 m")
	assert_lt(data.height_min, -5.0, "dno morza poniżej poziomu wody")
	assert_eq(data.heights.size(), 1024 * 575, "liczba próbek heightmapy")


func test_sea_around_island_and_mountains_match_map() -> void:
	var data := TerrainData.new()
	data.load_from_disk()
	# Narożniki mapy to otwarte morze.
	assert_lt(data.height_px(5, 5), data.sea_level, "narożnik NW to morze")
	assert_lt(data.height_px(data.width - 6, data.depth - 6), data.sea_level, "narożnik SE to morze")
	# Pasma górskie z karty: Twierdza Orłów / Góry Smocze (NE) i Labirynt Jaskiń (S) są wysoko.
	assert_gt(_poi_height(data, "twierdza_orlow"), 25.0, "Twierdza Orłów w górach")
	assert_gt(_poi_height(data, "gory_smocze"), 40.0, "Góry Smocze wysoko")
	assert_gt(_poi_height(data, "labirynt_jaskin"), 25.0, "Labirynt Jaskiń w skałach")
	# Jezioro Lazurowe leży na poziomie wody lub niżej, a ruiny wieży na lądzie.
	assert_lt(_poi_height(data, "jezioro_lazurowe"), 1.0, "Jezioro Lazurowe przy poziomie wody")
	assert_gt(_poi_height(data, "ruiny_starej_wiezy"), 1.0, "Ruiny Starej Wieży na lądzie")


func test_poi_count_and_positions_inside_world() -> void:
	var data := TerrainData.new()
	data.load_from_disk()
	assert_ge(float(data.poi_list.size()), 40.0, "co najmniej 40 punktów z karty")
	var on_land := 0
	for p: Dictionary in data.poi_list:
		var pos := data.poi_world_position(p)
		assert_lt(absf(pos.x), data.world_size_x * 0.5, "POI %s w granicach X" % p["id"])
		assert_lt(absf(pos.z), data.world_size_z * 0.5, "POI %s w granicach Z" % p["id"])
		if _poi_height(data, String(p["id"])) > -1.0:
			on_land += 1
	assert_ge(float(on_land), float(data.poi_list.size()) * 0.9, "min. 90% POI leży na lądzie lub brzegu")
	assert_false(data.find_poi(data.spawn_poi_id).is_empty(), "istnieje punkt startowy")


func test_terrain_mesh_collision_water_and_markers() -> void:
	var terrain := TerraIncognitaTerrain.new()
	terrain.mesh_step = 8
	tree.root.add_child(terrain)
	await tree.physics_frame
	await tree.physics_frame

	assert_true(terrain.built, "teren zbudowany")
	# Teren to Terrain3D z heightmapą zgodną z TerrainData (zamiast dawnej siatki ArrayMesh).
	assert_not_null(terrain.terrain3d, "węzeł Terrain3D istnieje")
	if terrain.terrain3d != null:
		var t3d_data: Object = terrain.terrain3d.get("data")
		for p: Vector3 in [Vector3(0.0, 0.0, 0.0), Vector3(-500.0, 0.0, 100.0), Vector3(101.3, 0.0, 57.7)]:
			var h3: float = t3d_data.call("get_height", p)
			assert_almost_eq(h3, terrain.get_height_at(p.x, p.z), 0.5, "wysokość Terrain3D = heightmapa w %s" % str(p))
	assert_not_null(terrain.water_instance, "woda istnieje")
	assert_almost_eq(terrain.water_instance.position.y, 0.0, 1e-5, "woda na poziomie morza")
	assert_eq(terrain.poi_root.get_child_count(), terrain.data.poi_list.size(), "znacznik na każdy POI")

	# Kolizja: promień z góry na Ruiny Starej Wieży trafia w teren zgodny z heightmapą.
	var pos := terrain.get_poi_position("ruiny_starej_wiezy")
	var space := terrain.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(pos.x, 400.0, pos.z), Vector3(pos.x, -100.0, pos.z))
	var hit := space.intersect_ray(q)
	assert_false(hit.is_empty(), "promień trafił w kolizję terenu")
	if not hit.is_empty():
		var hit_y: float = (hit["position"] as Vector3).y
		assert_almost_eq(hit_y, terrain.get_height_at(pos.x, pos.z), 6.0, "kolizja zgodna z wysokością terenu (siatka 8x)")

	terrain.queue_free()
	await tree.process_frame


func test_world_scene_spawns_player_on_ground() -> void:
	var packed := load("res://scenes/world/start_region.tscn") as PackedScene
	assert_not_null(packed, "załadowano scenę świata")
	if packed == null:
		return
	var world := packed.instantiate() as TerraIncognitaWorld
	tree.root.add_child(world)
	await tree.physics_frame
	await tree.physics_frame

	var player := world.get_node("Player") as PlayerController
	var spawn := world.terrain.get_poi_position("przystan_rzeczna")
	assert_lt(Vector2(player.global_position.x, player.global_position.z).distance_to(Vector2(spawn.x, spawn.z)), 20.0, "gracz startuje przy Przystani Rzecznej")

	for _i in range(90):
		await tree.physics_frame
	assert_true(player.is_on_floor(), "gracz stoi na terenie")
	var ground := world.terrain.get_height_at(player.global_position.x, player.global_position.z)
	assert_lt(absf(player.global_position.y - ground), 8.0, "gracz na wysokości terenu")
	assert_gt(player.global_position.y, -5.0, "gracz nie wpadł pod teren")

	world.queue_free()
	await tree.process_frame


func test_fallback_arraymesh_terrain_without_terrain3d() -> void:
	# Zapasowa ścieżka (bez dodatku Terrain3D): siatka ArrayMesh + HeightMapShape3D.
	var terrain := TerraIncognitaTerrain.new()
	terrain.mesh_step = 8
	terrain.use_terrain3d = false
	terrain.spawn_dressing = false
	tree.root.add_child(terrain)
	await tree.physics_frame
	assert_not_null(terrain.mesh_instance, "siatka terenu istnieje")
	var mesh := terrain.mesh_instance.mesh as ArrayMesh
	assert_eq(mesh.get_surface_count(), 1, "jedna powierzchnia terenu")
	var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert_eq(verts.size(), terrain.grid_w * terrain.grid_d, "liczba wierzchołków = siatka")
	terrain.queue_free()
	await tree.process_frame
