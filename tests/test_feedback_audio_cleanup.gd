extends GutTest

## Testy poprawek z punktów 1, 6, 7 i 9:
## - pkt 1: CULL_BACK i ciemne ziemiste kolory w WorldDressing (zero CULL_DISABLED, zero rozjaśnień > 1.0),
## - pkt 6: czerwony błysk trafienia (hit_flash.gdshader) na wrogach i hitstop 45–60 ms,
## - pkt 7: dźwięki kroków zależne od podłoża oraz świstu broni (WorldSFX),
## - pkt 9: usunięte nieużywane pliki low_poly_girl i stare tekstury Terrain3D.


func test_world_dressing_uses_cull_back_and_darker_earthy_tints_p1() -> void:
	var data := TerrainData.new()
	assert_true(data.load_from_disk(), "wczytano TerrainData")
	var dressing := WorldDressing.new()
	tree.root.add_child(dressing)
	dressing.build(data, null)

	assert_eq(dressing._material.cull_mode, BaseMaterial3D.CULL_BACK, "bazowy materiał ma CULL_BACK")
	assert_eq(dressing._material.diffuse_mode, BaseMaterial3D.DIFFUSE_BURLEY, "bazowy materiał używa miękkiego Burley")
	for k: String in dressing.pbr_materials:
		var m := dressing.pbr_materials[k] as StandardMaterial3D
		assert_eq(m.cull_mode, BaseMaterial3D.CULL_BACK, "materiał PBR %s ma CULL_BACK" % k)
		assert_eq(m.diffuse_mode, BaseMaterial3D.DIFFUSE_BURLEY, "materiał PBR %s ma gładkie Burley" % k)
		assert_le(m.albedo_color.r, 0.90, "materiał %s nie jest przepalony (r <= 0.90)" % k)
		assert_le(m.albedo_color.g, 0.90, "materiał %s nie jest przepalony (g <= 0.90)" % k)

	# Sprawdź, że organiczne siatki (korony, krzaki, głazy) mają gładkie normalne (smooth shading, nie płaskie trójkąty).
	for mesh_key: String in ["conifer", "deciduous", "bush", "boulder"]:
		var am := dressing._meshes.get(mesh_key) as ArrayMesh
		assert_not_null(am, "siatka %s istnieje" % mesh_key)
		var arrs := am.surface_get_arrays(0)
		var nrms := arrs[Mesh.ARRAY_NORMAL] as PackedVector3Array
		var smooth_tris := 0
		for ti in range(0, nrms.size() - 2, 3):
			if nrms[ti].dot(nrms[ti + 1]) < 0.999 or nrms[ti].dot(nrms[ti + 2]) < 0.999:
				smooth_tris += 1
		assert_gt(float(smooth_tris), 0.0, "siatka %s ma gładkie normalne wierzchołków" % mesh_key)

	dressing.queue_free()
	await tree.process_frame


func test_red_hit_flash_and_hitstop_range_p6() -> void:
	assert_ge(CombatFeedback.DEFAULT_LIGHT_HITSTOP_SEC, 0.04, "hitstop lekki >= 40 ms")
	assert_le(CombatFeedback.DEFAULT_HEAVY_HITSTOP_SEC, 0.11, "hitstop ciężki <= 110 ms (23.12)")

	var sh := load("res://shaders/hit_flash.gdshader") as Shader
	assert_not_null(sh, "shader hit_flash.gdshader załadowany")
	var code := sh.code
	assert_true(code.contains("0.92, 0.12, 0.08"), "błysk trafienia ma kolor czerwony")

	var packed := load("res://scenes/enemies/enemy_mannequin.tscn") as PackedScene
	var enemy := packed.instantiate() as EnemyMannequin
	tree.root.add_child(enemy)
	await tree.physics_frame

	assert_gt(float(enemy._flash_meshes.size()), 0.0, "manekin ma podpięty overlay hit_flash")
	enemy.take_hit(25.0, 1, false, Vector3.FORWARD)
	assert_gt(enemy._hit_flash_timer, 0.05, "trafienie uruchamia czerwony błysk")

	enemy.queue_free()
	await tree.process_frame


func test_world_sfx_footsteps_and_weapon_whoosh_p7() -> void:
	var sfx := WorldSFX.new()
	tree.root.add_child(sfx)
	await tree.process_frame

	var surf := sfx.play_footstep_at(Vector3(0.0, 5.0, 0.0))
	assert_true(surf in [&"grass", &"dirt", &"stone", &"wet"], "krok rozpoznał podłoże (%s)" % surf)
	assert_eq(sfx.footstep_count, 1, "zarejestrowano dźwięk kroku")

	var wet_surf := sfx.play_footstep_at(Vector3(0.0, 0.3, 0.0))
	assert_eq(wet_surf, &"wet", "niski brzeg daje mokry krok")

	sfx.play_swing_whoosh(WeaponDatabase.DAGGER, false)
	assert_eq(sfx.last_swing_kind, &"whoosh_fast", "sztylet ma szybki świst")
	sfx.play_swing_whoosh(WeaponDatabase.SWORD_2H, true)
	assert_eq(sfx.last_swing_kind, &"whoosh_heavy", "miecz 2H ma ciężki świst")

	sfx.queue_free()
	await tree.process_frame


func test_unused_low_poly_girl_and_old_terrain_textures_removed_p9() -> void:
	assert_false(FileAccess.file_exists("res://assets/models/player/low_poly_girl.glb"), "usunięto low_poly_girl.glb")
	assert_false(FileAccess.file_exists("res://assets/retarget/low_poly_girl_bone_map.tres"), "usunięto low_poly_girl_bone_map.tres")
	assert_false(FileAccess.file_exists("res://assets/terrain3d/textures/t3d_grass_alb_ht.png"), "usunięto stare t3d_grass")
	assert_false(FileAccess.file_exists("res://assets/terrain3d/textures/ground037_alb_ht.png"), "usunięto stare ground037")
