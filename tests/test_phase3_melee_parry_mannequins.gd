extends GutTest

## Testy Fazy 3 (Z3.2, Z3.3, Z3.4, Z3.5):
## - hitboxy aktywne wyłącznie w oknach animacji, trafienie zgłasza ID_ENEMY i liczy cache + C_n (Z3.2),
## - ładowanie RMB: < 0.45 s zwrot staminy i brak ciosu (O3), >= 0.45 s daje 1.5*(A*B) + C_n (O8),
##   spadek staminy do 0 wyzwala ciężki atak automatycznie,
## - sztylet: jeden, w prawej dłoni (W4), seria 4 ciosów RMB zwiększa combo n o 4 kroki (O2, O10),
## - topór: ciężki atak odtwarza Axe_Heavy_Overhead (O1),
## - moment zamachu przed ciosem wroga nie daje kontry (W3),
## - trzy kategorie wagi manekinów (lekki z trafieniem innego wroga i pasywnym lotem B6, średni ślizg, ciężki stagger — Z3.4),
## - hitstop i prosty feedback VFX/SFX (Z3.5).


func _advance_physics_frames(count: int) -> void:
	for _i in range(count):
		await tree.physics_frame


## W3 (24.12): zamach zaczęty w dowolnej chwili przed ciosem wroga nie daje kontry ani nietykalności.
func test_attack_timing_never_counters_on_physics_frames() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await _advance_physics_frames(2)
	var player := stage.get_node("Player") as PlayerController
	var wc := player.get_node("MeleeWeaponController") as MeleeWeaponController
	var enemy := stage.get_node("MannequinMedium") as EnemyMannequin
	# Poza zasięgiem broni gracza: jedyne obrażenia manekina mogłyby pochodzić z automatycznej kontry.
	player.global_position = Vector3(0.0, 0.05, 6.0)
	enemy.global_position = Vector3(0.0, 0.05, 0.0)
	await _advance_physics_frames(1)
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	var scale := player.progression.incoming_damage_scale(&"physical")
	for lead in [22, 15, 12, 9, 4]:
		player.current_hp = player.max_hp
		player.stamina.reset()
		var enemy_hp := enemy.current_hp
		assert_true(enemy.start_telegraphed_attack(player, 24.0 * dt, 20.0), "start telegrafu")
		await _advance_physics_frames(24 - lead)
		assert_true(wc.try_start_light_attack(), "zamach %d klatek przed ciosem wroga" % lead)
		await _advance_physics_frames(lead + 2)
		assert_almost_eq(player.current_hp, player.max_hp - 20.0 * scale, 1e-3, "%d klatek: zwykłe obrażenia" % lead)
		assert_almost_eq(player.brief_invulnerability_timer, 0.0, 1e-6, "%d klatek: brak nietykalności" % lead)
		assert_almost_eq(enemy.current_hp, enemy_hp, 1e-4, "%d klatek: brak kontry" % lead)
		await _advance_physics_frames(80)
	Engine.time_scale = 1.0
	stage.queue_free()
	await tree.process_frame


func test_hitboxes_only_in_anim_windows_heavy_charge_and_weapons_z3_2() -> void:
	var stage_packed := load("res://scenes/test_stage_1a.tscn") as PackedScene
	var stage := stage_packed.instantiate() as Node3D
	tree.root.add_child(stage)
	await _advance_physics_frames(2)

	var player := stage.get_node("Player") as PlayerController
	var wc := player.get_node("MeleeWeaponController") as MeleeWeaponController
	var heavy_dummy := stage.get_node("MannequinHeavy") as EnemyMannequin

	# Ustaw gracza tuż przed ciężkim manekinem (2143 HP, brak odrzutu z miejsca).
	player.global_position = Vector3(2.5, 0.05, 1.45)
	player.rotation = Vector3.ZERO
	heavy_dummy.global_position = Vector3(2.5, 0.05, 0.0)
	await _advance_physics_frames(2)

	# 1) Miecz 2H (domyślnie A0 = 150.0, B10): poza atakiem hitbox jest nieaktywny!
	assert_eq(wc.equipped_weapon_id, WeaponDatabase.SWORD_2H, "start z mieczem 2H")
	assert_false(wc.hitbox_active, "hitbox wyłączony poza oknem animacji")
	var recalcs_initial := wc.damage_cache.recalc_count
	var hp_start := heavy_dummy.current_hp

	# Lekki atak LMB: tuż po starcie (klatka 0, progres 0.0 < 0.30) hitbox nadal wyłączony!
	assert_true(wc.try_start_light_attack(), "start lekkiego ciosu mieczem 2H")
	assert_false(wc.hitbox_active, "hitbox nieaktywny w fazie zamachu przed oknem 0.30")
	assert_almost_eq(heavy_dummy.current_hp, hp_start, 1e-4, "brak obrażeń przed oknem trafienia")

	# Przesuń animację i fizykę przez okno trafienia [0.30..0.66] aż do końca ciosu.
	var saw_active_window := false
	for _i in range(75):
		await tree.physics_frame
		if wc.hitbox_active:
			saw_active_window = true
		if not wc.is_busy_attacking():
			break

	assert_true(saw_active_window, "hitbox włączył się w oknie animacji")
	assert_false(wc.hitbox_active, "hitbox wyłączył się po zakończeniu okna animacji")
	var expected_light_1 := CombatFormulas.hit_damage(150.0, player.progression.get_attribute(CharacterProgression.ATTR_STR), player.progression.get_weapon_skill(), 0.9, 1, false)
	assert_almost_eq(hp_start - heavy_dummy.current_hp, expected_light_1, 0.01, "obrażenia LMB = A*B + C_1 dla A0=150")
	assert_eq(wc.combo_tracker.last_target_id, heavy_dummy.enemy_id, "trafienie zgłosiło ID_ENEMY (103)")
	assert_eq(wc.combo_tracker.count, 1, "licznik combo n = 1")
	assert_eq(wc.damage_cache.recalc_count, recalcs_initial, "zwykły cios nie przeliczył cache (Z1.2)")

	# 2) Ciężki atak RMB toporem: puszczenie przed 0.45 s nic nie robi i zwraca staminę (O3),
	#    a po >= 0.45 s wykonuje Axe_Heavy_Overhead (O1) z obrażeniami 1.5*(A*B) + C_2 (O8).
	assert_true(wc.equip_weapon(WeaponDatabase.AXE), "zmiana broni na topór")
	player.stamina.reset()
	assert_true(wc.try_begin_heavy_charge(), "start ładowania topora")
	wc._tick_heavy_charge(0.25) # < 0.45 s
	assert_lt(player.stamina.current, StaminaSystem.MAX_STAMINA, "stamina pobierana podczas ładowania")
	assert_false(wc.release_heavy_charge(), "puszczenie przed 0.45 s anuluje cios")
	assert_almost_eq(player.stamina.current, StaminaSystem.MAX_STAMINA, 1e-4, "stamina zwrócona po puszczeniu < 0.45 s (O3)")

	var hp_before_axe := heavy_dummy.current_hp
	assert_true(wc.try_begin_heavy_charge(), "ponowny start ładowania topora")
	wc._tick_heavy_charge(0.50) # >= 0.45 s
	assert_true(wc.release_heavy_charge(), "puszczenie po 0.50 s wyzwala ciężki cios")
	# Warianty ciężkiego ataku (anim_map.json attack_variants) mają nazwy Axe_Heavy_Overhead[_0N].
	assert_true(player.body_animator.get_current_clip().begins_with("Axe_Heavy_Overhead"), "topór RMB gra zamaszysty cios od góry (O1): %s" % player.body_animator.get_current_clip())

	for _i in range(60):
		await tree.physics_frame
		if not wc.is_busy_attacking():
			break

	var expected_axe_heavy_n2 := CombatFormulas.hit_damage(213.5, player.progression.get_attribute(CharacterProgression.ATTR_STR), player.progression.get_weapon_skill(), 0.85, 2, true)
	assert_almost_eq(hp_before_axe - heavy_dummy.current_hp, expected_axe_heavy_n2, 0.02, "ciężki cios topora = 1.5*(A*B) + C_2 (O8)")
	assert_eq(wc.combo_tracker.count, 2, "ciężki cios liczy się jako 1 krok combo (n=2)")

	# 3) Sztylet: jeden, w prawej dłoni (W4, 24.12), a RMB wykonuje 4 ciosy i zwiększa n o 4 (O2, O10).
	assert_true(wc.equip_weapon(WeaponDatabase.DAGGER), "założenie sztyletu")
	assert_not_null(player.body_animator.get_right_hand_socket().get_node_or_null("RightWeaponModel"), "sztylet w prawej dłoni")
	assert_null(player.body_animator.get_left_hand_socket().get_node_or_null("LeftWeaponModel"), "lewa dłoń pusta")

	player.stamina.reset()
	var combo_before_flurry := wc.combo_tracker.count
	assert_true(wc.try_start_dagger_flurry(), "start serii 4 ciosów RMB sztyletu")
	for _i in range(60):
		await tree.physics_frame
		if not wc.is_busy_attacking():
			break
	assert_eq(wc.combo_tracker.count, combo_before_flurry + 4, "seria RMB sztyletu zwiększa combo o 4 kroki (O10)")

	Engine.time_scale = 1.0
	stage.queue_free()
	await tree.process_frame


func test_three_mannequin_weight_reactions_and_airborne_passive_z3_4() -> void:
	var stage_packed := load("res://scenes/test_stage_1a.tscn") as PackedScene
	var stage := stage_packed.instantiate() as Node3D
	tree.root.add_child(stage)
	await _advance_physics_frames(2)

	var light_m := stage.get_node("MannequinLight") as EnemyMannequin
	var med_m := stage.get_node("MannequinMedium") as EnemyMannequin
	var heavy_m := stage.get_node("MannequinHeavy") as EnemyMannequin

	# Ustaw średniego manekina tuż za lekkim, aby odrzucony lekki manekin w niego uderzył (sekcja 3.7).
	light_m.global_position = Vector3(-2.5, 0.05, 0.0)
	med_m.global_position = Vector3(-2.5, 0.05, -1.1)
	heavy_m.global_position = Vector3(2.5, 0.05, 0.0)
	await _advance_physics_frames(2)

	var med_hp_before := med_m.current_hp
	var heavy_pos_before := heavy_m.global_position

	# 1) Lekki: daleki odrzut w -Z, w locie pasywny (B6), po drodze trafia średniego manekina!
	var r_light := light_m.take_hit(30.0, 1, true, Vector3(0.0, 0.0, -1.0))
	assert_eq(r_light["reaction"], &"knockback_far", "lekki manekin: daleki odrzut")
	assert_true(light_m.is_airborne_knockback, "lekki manekin w locie")
	assert_false(light_m.can_deal_attack_damage(), "wróg w locie jest pasywny i nie zadaje obrażeń (B6)")

	await _advance_physics_frames(14)
	assert_gt(float(light_m.collateral_hits_dealt), 0.0, "odrzucony lekki manekin trafił innego wroga")
	assert_lt(med_m.current_hp, med_hp_before, "trafiony drugi manekin otrzymał obrażenia od zderzenia")

	# 2) Średni: ślizga się po podłożu bez wybicia w powietrze.
	med_m.global_position = Vector3(0.0, 0.05, 0.0)
	await _advance_physics_frames(2)
	var med_z_before := med_m.global_position.z
	var r_med := med_m.take_hit(40.0, 1, false, Vector3(0.0, 0.0, -1.0))
	assert_eq(r_med["reaction"], &"slide", "średni manekin: ślizg")
	assert_false(med_m.is_airborne_knockback, "średni manekin nie wylatuje w powietrze")
	await _advance_physics_frames(10)
	assert_lt(med_m.global_position.z, med_z_before - 0.15, "średni manekin prześlizgnął się po ziemi")

	# 3) Ciężki / boss: stagger i otwarcie na cios (brak przesunięcia).
	var r_heavy := heavy_m.take_hit(50.0, 1, true, Vector3(0.0, 0.0, -1.0))
	assert_eq(r_heavy["reaction"], &"stagger_open", "ciężki manekin: stagger i otwarcie")
	assert_true(heavy_m.is_stagger_open, "ciężki manekin ma aktywne otwarcie na cios")
	await _advance_physics_frames(5)
	assert_almost_eq(heavy_m.global_position.x, heavy_pos_before.x, 0.02, "ciężki manekin nie jest odrzucany")
	assert_almost_eq(heavy_m.global_position.z, heavy_pos_before.z, 0.02, "ciężki manekin stoi w miejscu podczas staggeru")

	Engine.time_scale = 1.0
	stage.queue_free()
	await tree.process_frame


func test_distinct_armored_enemy_models_and_pbr_weapon_details() -> void:
	for tex in [
		"res://assets/textures/forged_steel_albedo.png",
		"res://assets/textures/forged_steel_normal.png",
		"res://assets/textures/forged_steel_roughness.png",
		"res://assets/textures/blackened_iron_albedo.png",
		"res://assets/textures/tarnished_bronze_albedo.png",
		"res://assets/textures/stitched_leather_normal.png",
		"res://assets/textures/dark_ash_wood_normal.png",
		"res://assets/textures/chainmail_iron_normal.png",
	]:
		assert_true(ResourceLoader.exists(tex), "istnieje tekstura PBR %s" % tex)

	var stage_packed := load("res://scenes/test_stage_1a.tscn") as PackedScene
	var stage := stage_packed.instantiate() as Node3D
	tree.root.add_child(stage)
	await _advance_physics_frames(2)

	var light_m := stage.get_node("MannequinLight") as EnemyMannequin
	var med_m := stage.get_node("MannequinMedium") as EnemyMannequin
	var heavy_m := stage.get_node("MannequinHeavy") as EnemyMannequin

	# 23.12: manekiny noszą stroje archetypów (łotr, bandyta, zbir) zamiast dawnych enemy_light/medium/heavy.glb.
	var meshes: Array = []
	for m: EnemyMannequin in [light_m, med_m, heavy_m]:
		var body := m.find_child("EnemyBody", true, false) as MeshInstance3D
		assert_not_null(body, "manekin w stroju przeciwnika")
		if body != null:
			assert_false(body.mesh in meshes, "każda kategoria ma inny strój")
			meshes.append(body.mesh)

	stage.queue_free()
	await tree.process_frame
