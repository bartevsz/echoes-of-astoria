extends GutTest

## Testy tekstur PBR środowiska (assets/textures/terrain_v2/), 13 warstw Terrain3D,
## pokrycia biomów w mapie kontrolnej (terra_incognita_control.r32) oraz materiałów PBR w WorldDressing.

const EXPECTED_TEXTURES := [
	# 13 warstw Terrain3D
	"damp_meadow_grass",
	"forest_needles",
	"cliff_slate",
	"damp_shore_sand",
	"muddy_road_dirt",
	"coastal_cliff",
	"alpine_crag",
	"river_pebbles",
	"wetland_peat",
	"moss_lichen",
	"cobblestone",
	"volcanic_obsidian",
	"barrow_runestone",
	# 5 tekstur architektury i pni WorldDressing
	"castle_stone",
	"hamlet_timber",
	"dark_thatch",
	"roof_slate",
	"dark_oak_bark",
]


func test_all_pbr_textures_exist_and_load() -> void:
	for tex_name: String in EXPECTED_TEXTURES:
		var alb_path := "res://assets/textures/terrain_v2/%s_alb_ht.png" % tex_name
		var nrm_path := "res://assets/textures/terrain_v2/%s_nrm_rgh.png" % tex_name
		assert_true(ResourceLoader.exists(alb_path), "istnieje %s" % alb_path)
		assert_true(ResourceLoader.exists(nrm_path), "istnieje %s" % nrm_path)
		var alb := load(alb_path) as Texture2D
		var nrm := load(nrm_path) as Texture2D
		assert_not_null(alb, "załadowano %s" % alb_path)
		assert_not_null(nrm, "załadowano %s" % nrm_path)
		if alb != null:
			assert_eq(alb.get_width(), 1024, "%s szerokość 1024" % tex_name)
			assert_eq(alb.get_height(), 1024, "%s wysokość 1024" % tex_name)


func test_control_map_covers_all_13_layers() -> void:
	var bytes := FileAccess.get_file_as_bytes("res://data/terrain/terra_incognita_control.r32")
	assert_gt(float(bytes.size()), 0.0, "istnieje terra_incognita_control.r32")
	var counts: Array[int] = []
	counts.resize(13)
	counts.fill(0)
	var spb := StreamPeerBuffer.new()
	spb.big_endian = false
	spb.data_array = bytes
	var total_px := bytes.size() / 4
	# Próbkowanie całej mapy (co 1 piksel w prostym dekodowaniu uint32 LE)
	for i in range(total_px):
		var word := spb.get_u32()
		var base_id := int((word >> 27) & 0x1F)
		if base_id < 13:
			counts[base_id] += 1
	for id in range(13):
		assert_gt(float(counts[id]), 100.0, "warstwa Terrain3D ID %d pokrywa obszar na mapie (px=%d)" % [id, counts[id]])


func test_terrain3d_loads_13_layers_and_world_dressing_uses_pbr_materials() -> void:
	assert_eq(TerraIncognitaTerrain.TEXTURE_IDS.size(), 13, "TerraIncognitaTerrain ma 13 warstw tekstur")
	for proj_id: int in [2, 5, 6, 9, 11]:
		assert_true(proj_id in TerraIncognitaTerrain.PROJECTED_TEXTURES, "warstwa %d w PROJECTED_TEXTURES" % proj_id)

	var terrain := TerraIncognitaTerrain.new()
	terrain.build_collision = false
	terrain.build_water = false
	terrain.spawn_poi_markers = false
	tree.root.add_child(terrain)
	await tree.physics_frame

	assert_not_null(terrain.terrain3d, "Terrain3D utworzony")
	if terrain.terrain3d != null:
		var assets: Resource = terrain.terrain3d.get("assets")
		assert_not_null(assets, "Terrain3DAssets istnieje")
		if assets != null:
			var tex_list: Array = assets.get("texture_list")
			assert_eq(tex_list.size(), 13, "Terrain3D załadował 13 tekstur")
			for i in range(tex_list.size()):
				var ta: Resource = tex_list[i]
				assert_not_null(ta, "asset tekstury Terrain3D #%d != null" % i)
				if ta != null:
					assert_not_null(ta.get("albedo_texture"), "warstwa #%d ma albedo_texture" % i)
					assert_not_null(ta.get("normal_texture"), "warstwa #%d ma normal_texture" % i)
					assert_gt(float(ta.get("detiling_rotation")), 0.0, "warstwa #%d ma detiling_rotation > 0" % i)
					assert_gt(float(ta.get("detiling_shift")), 0.0, "warstwa #%d ma detiling_shift > 0" % i)

	var dressing := terrain.dressing
	assert_not_null(dressing, "WorldDressing utworzony")
	if dressing != null:
		for mat_key: String in ["castle_stone", "hamlet_timber", "dark_thatch", "roof_slate", "dark_oak_bark", "volcanic_obsidian"]:
			var mat := dressing.pbr_materials.get(mat_key, null) as StandardMaterial3D
			assert_not_null(mat, "WorldDressing ma materiał PBR %s" % mat_key)
			if mat != null:
				assert_true(mat.uv1_triplanar, "%s ma uv1_triplanar" % mat_key)
				assert_true(mat.uv1_world_triplanar, "%s ma uv1_world_triplanar" % mat_key)
				assert_not_null(mat.albedo_texture, "%s ma albedo_texture" % mat_key)
				assert_true(mat.normal_enabled and mat.normal_texture != null, "%s ma normal_texture" % mat_key)

		# Sprawdź, że zabudowa zamku i miasta używa wielowarstwowych, szczegółowych materiałów PBR.
		var castle_mi := dressing.locations_root.get_node_or_null("Z-02/Placeholder_B17") as MeshInstance3D
		assert_not_null(castle_mi, "zamek Z-02 (zastępnik B17) ma siatkę")
		if castle_mi != null and castle_mi.mesh != null:
			assert_ge(float(castle_mi.mesh.get_surface_count()), 4.0, "zamek ma rozbudowane powierzchnie PBR (mur, dach, żelazo, okna, drewno)")
			var smat := castle_mi.mesh.surface_get_material(0) as StandardMaterial3D
			assert_true(smat != null and smat.albedo_texture != null, "mur zamku ma teksturę PBR")

		var town_mi := dressing.locations_root.get_node_or_null("M-03/Placeholder_B17") as MeshInstance3D
		assert_not_null(town_mi, "miasto M-03 ma siatkę")
		if town_mi != null and town_mi.mesh != null:
			assert_ge(float(town_mi.mesh.get_surface_count()), 5.0, "miasto ma szczegółowe materiały PBR (kamień, ściany, mur pruski, dachy, okna)")

	terrain.queue_free()
	await tree.process_frame
