extends GutTest

## Testy zadania Z3.6 „Podstawowy HUD testowy” w scenie test_stage_1a.tscn:
## - sygnał hp_changed aktualizuje pasek HP i tekst liczby (aktualne / maksimum z data/hp_table.json),
## - sygnał stamina_changed(current, max) aktualizuje pasek i tekst staminy (aktualna / 100),
## - licznik combo pokazuje n po trafieniu z ComboTracker i ukrywa się przy n = 0 (po resecie / zmianie celu),
## - pasek ładowania ciężkiego ataku (0..1) pojawia się przy active = true i znika przy active = false.


func _load_test_stage() -> Node3D:
	var packed := load("res://scenes/test_stage_1a.tscn") as PackedScene
	assert_not_null(packed, "załadowano test_stage_1a.tscn")
	if packed == null:
		return null
	var stage := packed.instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	await tree.process_frame
	return stage


func test_hud_hp_changed_updates_bar_and_number_z3_6() -> void:
	var stage := await _load_test_stage()
	if stage == null:
		return
	var player := stage.get_node("Player") as PlayerController
	var hud := stage.get_node("BasicHUD") as BasicHUD
	assert_not_null(hud, "BasicHUD obecny w test_stage_1a.tscn")

	# Wartość startowa z data/hp_table.json dla poziomu 1 = 150 HP.
	var l1_max := HpScaling.hero_max_hp(player.hero_level)
	assert_almost_eq(hud.hp_bar.max_value, l1_max, 1e-5, "maksimum paska HP z hp_table.json")
	assert_almost_eq(hud.hp_bar.value, l1_max, 1e-5, "startowa wartość paska HP = 150")
	assert_eq(hud.hp_value_label.text, "150 / 150", "tekst startowy HP = 150 / 150")

	# Emisja sygnału hp_changed zmienia pasek i liczbę (również dla innego poziomu z tabeli, np. poz. 10 = 575 HP).
	var l10_max := HpScaling.hero_max_hp(10)
	player.hp_changed.emit(95.0, l1_max)
	assert_almost_eq(hud.hp_bar.value, 95.0, 1e-5, "pasek HP zaktualizowany do 95")
	assert_eq(hud.hp_value_label.text, "95 / 150", "etykieta HP = 95 / 150")

	player.hp_changed.emit(412.0, l10_max)
	assert_almost_eq(hud.hp_bar.max_value, 575.0, 1e-5, "maksimum paska HP = 575")
	assert_almost_eq(hud.hp_bar.value, 412.0, 1e-5, "wartość paska HP = 412")
	assert_eq(hud.hp_value_label.text, "412 / 575", "etykieta HP = 412 / 575")

	stage.queue_free()
	await tree.process_frame


func test_hud_stamina_changed_updates_bar_and_number_z3_6() -> void:
	var stage := await _load_test_stage()
	if stage == null:
		return
	var player := stage.get_node("Player") as PlayerController
	var hud := stage.get_node("BasicHUD") as BasicHUD

	assert_almost_eq(hud.stamina_bar.max_value, 100.0, 1e-5, "maksimum staminy = 100 na poziomie 1 (23.12)")
	assert_almost_eq(hud.stamina_bar.value, 100.0, 1e-5, "startowa stamina = 100")
	assert_eq(hud.stamina_value_label.text, "100 / 100", "etykieta startowa staminy = 100 / 100")

	player.stamina_changed.emit(64.0, 200.0)
	assert_almost_eq(hud.stamina_bar.value, 64.0, 1e-5, "pasek staminy zmieniony na 64")
	assert_eq(hud.stamina_value_label.text, "64 / 200", "etykieta staminy = 64 / 200")

	player.stamina_changed.emit(0.0, 200.0)
	assert_almost_eq(hud.stamina_bar.value, 0.0, 1e-5, "pasek staminy zmieniony na 0")
	assert_eq(hud.stamina_value_label.text, "0 / 200", "etykieta staminy = 0 / 200")

	stage.queue_free()
	await tree.process_frame


func test_hud_combo_shows_after_hit_and_hides_at_zero_z3_6() -> void:
	var stage := await _load_test_stage()
	if stage == null:
		return
	var player := stage.get_node("Player") as PlayerController
	var wc := player.get_node("MeleeWeaponController") as MeleeWeaponController
	var hud := stage.get_node("BasicHUD") as BasicHUD
	var heavy_dummy := stage.get_node("MannequinHeavy") as EnemyMannequin

	# Startowo n = 0 -> licznik combo ukryty.
	assert_eq(wc.combo_tracker.count, 0, "startowo combo n = 0")
	assert_false(hud.combo_container.visible, "licznik combo ukryty, gdy n = 0")

	# Trafienie wroga w scenie zwiększa ComboTracker.count -> HUD pokazuje n = 1, potem n = 2.
	player.global_position = Vector3(2.5, 0.05, 1.45)
	player.rotation = Vector3.ZERO
	heavy_dummy.global_position = Vector3(2.5, 0.05, 0.0)
	await tree.physics_frame

	assert_true(wc.try_start_light_attack(), "pierwszy cios do testu HUD combo")
	for _i in range(75):
		await tree.physics_frame
		if not wc.is_busy_attacking():
			break
	await tree.process_frame

	assert_true(hud.combo_container.visible, "licznik combo widoczny po trafieniu (n = 1)")
	assert_eq(hud.combo_value_label.text, "1", "HUD wyświetla n = 1")

	wc.combo_tracker.register_hit(heavy_dummy.enemy_id)
	await tree.process_frame
	assert_true(hud.combo_container.visible, "licznik combo widoczny przy n = 2")
	assert_eq(hud.combo_value_label.text, "2", "HUD wyświetla n = 2")

	# Zmiana celu: trafienie innego ID_ENEMY resetuje n do 1, a wyzerowanie celu (n = 0) chowa licznik combo.
	wc.combo_tracker.register_hit(999)
	await tree.process_frame
	assert_eq(hud.combo_value_label.text, "1", "inny wróg resetuje wyświetlane combo do 1")

	wc.combo_tracker.reset()
	await tree.process_frame
	assert_eq(wc.combo_tracker.count, 0, "ComboTracker wyzerowany do n = 0")
	assert_false(hud.combo_container.visible, "licznik combo chowa się przy n = 0")

	Engine.time_scale = 1.0
	stage.queue_free()
	await tree.process_frame


func test_hud_heavy_charge_bar_visibility_and_ratio_z3_6() -> void:
	var stage := await _load_test_stage()
	if stage == null:
		return
	var player := stage.get_node("Player") as PlayerController
	var wc := player.get_node("MeleeWeaponController") as MeleeWeaponController
	var hud := stage.get_node("BasicHUD") as BasicHUD

	assert_false(hud.charge_container.visible, "pasek ładowania domyślnie ukryty")
	assert_almost_eq(hud.charge_bar.min_value, 0.0, 1e-5, "zakres paska ładowania min = 0")
	assert_almost_eq(hud.charge_bar.max_value, 1.0, 1e-5, "zakres paska ładowania max = 1")

	wc.weapon_charge_changed.emit(true, 0.55)
	assert_true(hud.charge_container.visible, "pasek ładowania pojawia się przy active = true")
	assert_almost_eq(hud.charge_bar.value, 0.55, 1e-5, "pasek ładowania ustawia ratio = 0.55")

	wc.weapon_charge_changed.emit(false, 0.0)
	assert_false(hud.charge_container.visible, "pasek ładowania znika przy active = false")

	stage.queue_free()
	await tree.process_frame
