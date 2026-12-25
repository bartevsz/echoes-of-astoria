extends GutTest

## Testy regresyjne błędów wykrytych podczas bugtestingu walki:
## 1. (parry i kontra usunięte 24.12: test_combat_rules.gd)
## 2. Kuszą nie blokuje się ciosów wręcz.
## 3. Lity mur blokuje ciosy bronią białą (brak cięcia przez ściany).
## 4. Unik przerywa aktywny zamach/hitbox, a skok nie nadpisuje animacji ładowania ciężkiego ciosu.
## 5. Śmierć i odrodzenie czyszczą zoom kuszy, combo oraz blokują zmianę broni po śmierci.
## 6. Bełt przelatuje przez martwego manekina zamiast wbijać się w powietrze.


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "CombatBugtestArena"
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120.0, 1.0, 120.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	await _frames(2)
	return {"root": root, "player": player}


func _cleanup(a: Dictionary) -> void:
	Engine.time_scale = 1.0
	(a["root"] as Node).queue_free()
	await tree.process_frame


func test_crossbow_does_not_block_melee() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	wc.select_weapon_slot(4)  # kusza
	await _frames(2)

	assert_true(wc.fire_ranged(), "strzał z kuszy")
	assert_false(wc.can_block(), "kuszą nie blokuje się ciosów wręcz")
	var hp_before := p.current_hp
	assert_true(p.receive_enemy_attack(18.0, null), "cios wchodzi")
	# Budowa gracza (od 22.12: 0,7% redukcji na poziom zdolności) zmniejsza otrzymane obrażenia.
	assert_almost_eq(p.current_hp, hp_before - 18.0 * p.progression.incoming_damage_scale(&"physical"), 1e-4, "gracz otrzymał normalne obrażenia")

	await _cleanup(a)


func test_melee_attacks_blocked_by_solid_wall() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as EnemyCombatant
	(a["root"] as Node).add_child(e)
	e.reset_for_spawn(Vector3(0.0, 0.05, -1.7), PI, WeaponDatabase.SWORD_1H, 1, 99)
	e.set_physics_process(false)
	(e.weapon_controller as Node).set_physics_process(false)

	# Lity mur między graczem (z=0) a wrogiem (z=-1.7).
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6.0, 3.0, 0.4)
	col.shape = box
	wall.add_child(col)
	(a["root"] as Node).add_child(wall)
	wall.global_position = Vector3(0.0, 1.5, -0.85)
	await _frames(3)

	var hp_start := e.current_hp
	assert_true(wc.try_start_light_attack(), "zamach przed murem")
	for _i in 75:
		await tree.physics_frame
		if not wc.is_busy_attacking():
			break
	assert_almost_eq(e.current_hp, hp_start, 1e-4, "mur całkowicie zablokował cios bronią białą")

	# Usunięcie muru: teraz ten sam zamach trafia czysto.
	wall.queue_free()
	await _frames(3)
	p.stamina.reset()
	assert_true(wc.try_start_light_attack(), "zamach bez muru")
	for _i in 75:
		await tree.physics_frame
		if not wc.is_busy_attacking():
			break
	assert_lt(e.current_hp, hp_start, "bez muru cios trafia wroga")

	await _cleanup(a)


func test_dodge_cancels_swing_and_jump_preserves_heavy_charge() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var inp := AiCombatInput.new()
	p.combat_input = inp
	var wc := p.weapon_controller as MeleeWeaponController
	await _frames(2)

	# 1) Unik podczas aktywnego zamachu natychmiast przerywa zamach i wyłącza hitbox.
	assert_true(wc.try_start_light_attack(), "start lekkiego zamachu")
	assert_true(wc.is_busy_attacking(), "zamach aktywny")
	inp.begin_frame()
	inp.tap(&"dodge")
	await _frames(1)
	inp.begin_frame()
	await _frames(1)
	assert_true(p.locomotion.is_evading(), "unik uruchomiony")
	assert_false(wc.is_busy_attacking(), "unik natychmiast anulował zamach")
	assert_false(wc.hitbox_active, "unik natychmiast wyłączył hitbox")
	assert_false(wc.try_begin_heavy_charge(), "podczas uniku nie można rozpocząć ładowania")
	for _i in 35:
		inp.begin_frame()
		await tree.physics_frame
	assert_false(p.locomotion.is_evading(), "unik zakończony")

	# 2) Skok podczas ładowania ciężkiego ataku nie nadpisuje animacji ładowania.
	p.stamina.reset()
	assert_true(wc.try_begin_heavy_charge(), "start ładowania ciężkiego ataku")
	var charge_clip := p.body_animator.get_current_clip()
	inp.begin_frame()
	inp.press(&"attack_heavy")
	inp.tap(&"jump")
	await _frames(1)
	inp.begin_frame()
	await _frames(2)
	assert_true(wc.is_charging_heavy(), "ładowanie nadal trwa mimo skoku")
	assert_eq(p.body_animator.get_current_clip(), charge_clip, "skok nie nadpisał klipu ładowania")

	await _cleanup(a)


func test_death_and_revive_reset_crossbow_zoom_combo_and_block_weapon_swap() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var inp := AiCombatInput.new()
	p.combat_input = inp
	var wc := p.weapon_controller as MeleeWeaponController
	var base_fov := p.fpp_camera.camera.fov
	wc.select_weapon_slot(4)  # kusza
	inp.press(&"attack_heavy")
	for _i in 25:
		inp.begin_frame()
		await tree.physics_frame
	assert_lt(p.fpp_camera.camera.fov, base_fov - 10.0, "celowanie przybliżyło kamerę")
	wc.combo_tracker.register_hit(777)
	wc.combo_tracker.register_hit(777)
	assert_eq(wc.combo_tracker.count, 2, "combo = 2 przed śmiercią")

	# Śmierć podczas celowania: zoom wraca do base_fov, zmiana broni zablokowana.
	p.take_hit(9999.0, 2, false, Vector3.BACK, null, false)
	assert_true(p.is_dead, "gracz poległ")
	assert_almost_eq(wc.aim_weight, 0.0, 1e-4, "aim_weight wyzerowany po śmierci")
	assert_almost_eq(p.fpp_camera.camera.fov, base_fov, 0.2, "FOV kamery wrócił do normy po śmierci")
	assert_false(wc.equip_weapon(WeaponDatabase.DAGGER), "martwy gracz nie może zmienić broni")

	# Odrodzenie: combo wyzerowane, kusza naładowana, zmiana broni znów działa.
	wc.bolt_loaded = false
	p.revive()
	assert_false(p.is_dead, "gracz odrodzony")
	assert_eq(wc.combo_tracker.count, 0, "combo wyzerowane po odrodzeniu")
	assert_true(wc.bolt_loaded, "kusza przeładowana po odrodzeniu")
	assert_true(wc.equip_weapon(WeaponDatabase.DAGGER), "odrodzony gracz może zmienić broń")

	await _cleanup(a)


func test_bolt_passes_through_dead_mannequin_without_sticking_in_air() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var m := (load("res://scenes/enemies/enemy_mannequin.tscn") as PackedScene).instantiate() as EnemyMannequin
	(a["root"] as Node).add_child(m)
	m.global_position = Vector3(0.0, 0.05, -5.0)
	# Mur za manekinem na z = -10.
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(8.0, 4.0, 0.5)
	col.shape = box
	wall.add_child(col)
	(a["root"] as Node).add_child(wall)
	wall.global_position = Vector3(0.0, 2.0, -10.0)
	await _frames(2)

	# Zabij manekina i strzel przez jego ciało w mur.
	m.take_hit(99999.0, 1, false, Vector3.FORWARD)
	assert_true(m.is_dead, "manekin martwy")
	var wc := p.weapon_controller as MeleeWeaponController
	wc.select_weapon_slot(4)
	await _frames(2)
	wc.aim_weight = 1.0
	assert_true(wc.fire_ranged(), "strzał przez martwego manekina")
	var sys := BoltProjectiles.get_or_create(wc)
	for _i in 45:
		await tree.physics_frame
		if sys != null and sys.world_hits > 0:
			break
	assert_eq(sys.world_hits, 1, "bełt wbił się dopiero w mur")
	assert_almost_eq(sys.last_stuck_position.z, -9.75, 0.15, "bełt przeleciał przez martwego manekina aż do muru")

	await _cleanup(a)
