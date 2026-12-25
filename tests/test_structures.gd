extends GutTest

## Testy efektu mokrości terenu (Terrain3D color/roughness + woda) oraz źródeł światła
## (proste pochodnie i lampiony w wioskach, miastach, zamkach i jaskiniach).


func test_terrain_wetness_color_map_and_glossy_water() -> void:
	# 1. Mapa kolorów Terrain3D zawiera mokre obszary (kanał alfa < 0.30 = niska szorstkość / połysk).
	var bytes := FileAccess.get_file_as_bytes("res://data/terrain/terra_incognita_color.rgba8")
	assert_gt(float(bytes.size()), 0.0, "istnieje terra_incognita_color.rgba8")
	var total_px := bytes.size() / 4
	var wet_px := 0
	for i in range(0, total_px, 4):
		var alpha_byte := bytes[i * 4 + 3]
		if alpha_byte < 78: # < 0.306
			wet_px += 1
	var wet_ratio := float(wet_px) / maxf(float(total_px / 4), 1.0)
	assert_gt(wet_ratio, 0.10, "co najmniej 10% powierzchni ma wyraźną mokrość (a < 0.30)")

	# 2. Materiał wody ma niski parametr szorstkości (lśniąca tafla).
	var water_mat := load("res://materials/water.tres") as ShaderMaterial
	assert_not_null(water_mat, "załadowano materials/water.tres")
	if water_mat != null:
		assert_le(float(water_mat.get_shader_parameter("roughness_value")), 0.08, "tafla wody jest lśniąca (roughness <= 0.08)")


func test_villages_castles_and_caves_have_torches_and_lanterns() -> void:
	assert_true(ResourceLoader.exists("res://assets/models/structures/standing_torch.glb"), "model pochodni istnieje")
	assert_true(ResourceLoader.exists("res://assets/models/structures/village_lantern.glb"), "model lampionu istnieje")

	var packed := load("res://scenes/world/start_region.tscn") as PackedScene
	assert_not_null(packed, "załadowano start_region.tscn")
	if packed == null:
		return
	var world := packed.instantiate() as TerraIncognitaWorld
	tree.root.add_child(world)
	await tree.physics_frame
	await tree.process_frame

	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var locations := terrain.get_locations_root()
	assert_not_null(locations, "zapisane lokacje w scenie")
	assert_gt(float(world.find_children("Light_*", "Node3D", true, false).size()), 30.0, "pochodnie i lampiony w lokacjach")

	# Sprawdź, że każda lokacja typu town (wioska/miasto) ma co najmniej 3 źródła światła (lampiony/pochodnie).
	var towns_checked := 0
	for marker in locations.get_children():
		var ltype := String(marker.get_meta("type", ""))
		var lights_in_loc := 0
		for child in marker.get_children():
			if child.name.begins_with("Light_"):
				var omni := child.get_node_or_null("Light") as OmniLight3D
				if omni != null:
					lights_in_loc += 1
					assert_ge(child.global_position.y, terrain.data.sea_level - 0.5, "światło nie leży pod wodą")
		if ltype == "town":
			towns_checked += 1
			assert_ge(float(lights_in_loc), 3.0, "wioska/miasto %s ma lampiony i pochodnie" % marker.name)
		elif ltype == "castle":
			assert_ge(float(lights_in_loc), 2.0, "zamek %s ma pochodnie" % marker.name)
		elif ltype == "cave":
			assert_ge(float(lights_in_loc), 1.0, "jaskinia %s ma pochodnię przy wejściu" % marker.name)

	assert_gt(float(towns_checked), 0.0, "sprawdzono co najmniej jedną wioskę/miasto")

	world.queue_free()
	await tree.process_frame
