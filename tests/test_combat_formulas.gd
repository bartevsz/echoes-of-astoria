extends GutTest

## Testy Fazy 1 (Z1.1–Z1.5, Z1.7): wzory walki z system-walki.md, cache, combo,
## baza broni, skala HP z skala-hp.csv -> hp_table.json oraz progresja cech.


func test_skill_classes_s1_to_s5() -> void:
	assert_eq(CombatFormulas.skill_class(0), 1, "U=0 -> S1")
	assert_eq(CombatFormulas.skill_class(25), 1, "U=25 -> S1")
	assert_eq(CombatFormulas.skill_class(26), 2, "U=26 -> S2")
	assert_eq(CombatFormulas.skill_class(50), 2, "U=50 -> S2")
	assert_eq(CombatFormulas.skill_class(51), 3, "U=51 -> S3")
	assert_eq(CombatFormulas.skill_class(75), 3, "U=75 -> S3")
	assert_eq(CombatFormulas.skill_class(76), 4, "U=76 -> S4")
	assert_eq(CombatFormulas.skill_class(89), 4, "U=89 -> S4")
	assert_eq(CombatFormulas.skill_class(90), 5, "U=90 -> S5")
	assert_eq(CombatFormulas.skill_class(100), 5, "U=100 -> S5")


func test_weapons_database_and_separate_1h_2h_skills_z1_4() -> void:
	var expected := {
		WeaponDatabase.DAGGER: [1, "1H", 2.0, 36.0, 135.0, 85.5, false, false],
		WeaponDatabase.SWORD_1H: [2, "1H", 1.1, 100.0, 149.0, 124.5, false, false],
		WeaponDatabase.SWORD_2H: [3, "2H", 0.9, 150.0, 199.0, 174.5, true, false],
		WeaponDatabase.AXE: [4, "2H", 0.85, 164.0, 263.0, 213.5, true, false],
	}
	for id: StringName in expected:
		var d := WeaponDatabase.get_def(id)
		var e: Array = expected[id]
		assert_eq(int(d["id"]), int(e[0]), "%s id" % id)
		assert_eq(String(d["category"]), String(e[1]), "%s category" % id)
		assert_almost_eq(float(d["attack_speed"]), float(e[2]), 1e-6, "%s AS" % id)
		assert_almost_eq(float(d["a0_min"]), float(e[3]), 1e-6, "%s a0_min" % id)
		assert_almost_eq(float(d["a0_max"]), float(e[4]), 1e-6, "%s a0_max" % id)
		assert_almost_eq(float(d["a0_mid"]), float(e[5]), 1e-6, "%s a0_mid" % id)
		assert_eq(bool(d["two_handed"]), bool(e[6]), "%s 2H" % id)
		assert_eq(bool(d["dual_wield"]), bool(e[7]), "%s dual" % id)

	# B10: domyślne A0 miecza 2H = 150.0.
	assert_almost_eq(WeaponDatabase.get_default_a0(WeaponDatabase.SWORD_2H), 150.0, 1e-6, "sword_2h B10 default 150")

	# Walidacja zakresu U (0–100) osobno dla 1H i 2H.
	assert_true(WeaponDatabase.is_valid_skill(0), "U=0 poprawne")
	assert_true(WeaponDatabase.is_valid_skill(100), "U=100 poprawne")
	assert_false(WeaponDatabase.is_valid_skill(-1), "U=-1 odrzucone")
	assert_false(WeaponDatabase.is_valid_skill(101), "U=101 odrzucone")
	assert_true(WeaponDatabase.validate_skill_pair(80, 15), "para U 1H/2H poprawna")
	assert_false(WeaponDatabase.validate_skill_pair(120, 15), "para U 120/15 odrzucona")
	assert_eq(WeaponDatabase.select_skill_for_weapon(WeaponDatabase.DAGGER, 75, 20), 75, "sztylet bierze U_1H")
	assert_eq(WeaponDatabase.select_skill_for_weapon(WeaponDatabase.AXE, 75, 20), 20, "topór bierze U_2H")


func test_section4_class_comparison_and_s5_s3_ttk_z1_1() -> void:
	# Tabela z system-walki.md sekcja 4: S1 (U=25), S3 (U=75), S5 (U=100) przy STR=10.
	assert_almost_eq(CombatFormulas.base_damage(85.5, 10, 25), 103.31, 0.01, "Sztylet S1 A*B")
	assert_almost_eq(CombatFormulas.combo_k(25, 2.0), 0.707, 0.001, "Sztylet S1 K")
	assert_almost_eq(CombatFormulas.base_damage(124.5, 10, 50), 166.65, 0.01, "Miecz 1H S2 A*B")
	assert_almost_eq(CombatFormulas.combo_k(50, 1.1), 1.907, 0.001, "Miecz 1H S2 K")
	assert_almost_eq(CombatFormulas.base_damage(174.5, 10, 89), 269.02, 0.01, "Miecz 2H S4 A*B")
	assert_almost_eq(CombatFormulas.combo_k(89, 0.9), 4.216, 0.001, "Miecz 2H S4 K")
	assert_almost_eq(CombatFormulas.base_damage(213.5, 10, 100), 341.38, 0.01, "Topór S5 A*B")
	assert_almost_eq(CombatFormulas.combo_k(100, 0.85), 5.423, 0.001, "Topór S5 K")

	# Klasa S5 (U=100) przeciwko HP 1000: ciosy i TTK.
	assert_eq(CombatFormulas.hits_to_kill(85.5, 10, 100, 2.0, 1000.0), 7, "Sztylet S5 hits")
	assert_almost_eq(CombatFormulas.ttk(85.5, 10, 100, 2.0, 1000.0), 3.0, 0.01, "Sztylet S5 TTK")
	assert_eq(CombatFormulas.hits_to_kill(124.5, 10, 100, 1.1, 1000.0), 5, "Miecz 1H S5 hits")
	assert_almost_eq(CombatFormulas.ttk(124.5, 10, 100, 1.1, 1000.0), 3.64, 0.01, "Miecz 1H S5 TTK")
	assert_eq(CombatFormulas.hits_to_kill(174.5, 10, 100, 0.9, 1000.0), 4, "Miecz 2H S5 hits")
	assert_almost_eq(CombatFormulas.ttk(174.5, 10, 100, 0.9, 1000.0), 3.33, 0.01, "Miecz 2H S5 TTK")
	assert_eq(CombatFormulas.hits_to_kill(213.5, 10, 100, 0.85, 1000.0), 3, "Topór S5 hits")
	assert_almost_eq(CombatFormulas.ttk(213.5, 10, 100, 0.85, 1000.0), 2.35, 0.01, "Topór S5 TTK")

	# Klasa S3 (U=75) przeciwko poz. 1 (150 HP), poz. 10 (2143 HP), poz. 30 (10000 HP).
	assert_eq(CombatFormulas.hits_to_kill(85.5, 10, 75, 2.0, 150.0), 2, "Sztylet S3 vs L1")
	assert_eq(CombatFormulas.hits_to_kill(85.5, 10, 75, 2.0, 2143.0), 16, "Sztylet S3 vs L10")
	assert_eq(CombatFormulas.hits_to_kill(85.5, 10, 75, 2.0, 10000.0), 55, "Sztylet S3 vs L30")
	assert_eq(CombatFormulas.hits_to_kill(213.5, 10, 75, 0.85, 150.0), 1, "Topór S3 vs L1")
	assert_eq(CombatFormulas.hits_to_kill(213.5, 10, 75, 0.85, 2143.0), 7, "Topór S3 vs L10")
	assert_eq(CombatFormulas.hits_to_kill(213.5, 10, 75, 0.85, 10000.0), 28, "Topór S3 vs L30")

	# Przypadek brzegowy J <= 0 zwraca -1 (system-walki.md sekcja 2).
	assert_eq(CombatFormulas.hits_to_kill(0.0, 10, 0, 1.0, 500.0), -1, "J<=0 zwraca -1")


func test_kalkulator_and_symulacje_points() -> void:
	assert_almost_eq(CombatFormulas.multiplier_b(10, 0), 1.078125, 1e-6, "B(10,0)")
	assert_almost_eq(CombatFormulas.multiplier_b(10, 75), 1.46875, 1e-6, "B(10,75)")
	assert_almost_eq(CombatFormulas.sum_damage(85.5, 10, 75, 2.0, 20), 2914.61, 0.02, "SYM Sztylet 20")
	assert_almost_eq(CombatFormulas.sum_damage(124.5, 10, 75, 1.1, 20), 4200.66, 0.02, "SYM Miecz1H 20")
	assert_almost_eq(CombatFormulas.sum_damage(174.5, 10, 75, 0.9, 20), 5726.77, 0.02, "SYM Miecz2H 20")
	assert_almost_eq(CombatFormulas.sum_damage(213.5, 10, 75, 0.85, 20), 6889.81, 0.02, "SYM Topor 20")


## Decyzja 23.12 (wieczór): K = S / sqrt(AS) wraca. Przy tej samej klasie wolniejsza broń ma większy przyrost combo.
func test_combo_bonus_scales_with_inverse_root_of_attack_speed() -> void:
	for pair: Array in [[0, 1], [25, 1], [50, 2], [75, 3], [89, 4], [100, 5]]:
		for attack_speed: float in [2.0, 1.1, 0.9, 0.85]:
			for n in [1, 2, 5, 10]:
				var expected := float(int(pair[1]) * (n - 1)) * pow(attack_speed, -0.5)
				assert_almost_eq(CombatFormulas.combo_bonus(int(pair[0]), attack_speed, n), expected, 1e-4,
						"C_%d dla U=%d, AS=%.2f" % [n, int(pair[0]), attack_speed])
	var previous := 0.0
	for id: StringName in [WeaponDatabase.DAGGER, WeaponDatabase.SWORD_1H, WeaponDatabase.SWORD_2H, WeaponDatabase.AXE]:
		var cache := CombatFormulas.DamageCache.new()
		var speed := WeaponDatabase.get_attack_speed(id)
		cache.recalculate(WeaponDatabase.get_default_a0(id), 10, 75, speed)
		var bonus := cache.hit_damage(6) - cache.hit_damage(1)
		assert_almost_eq(bonus, 15.0 / sqrt(speed), 1e-3, "%s: C_6" % id)
		assert_gt(bonus, previous, "%s: wolniejsza broń, większa premia" % id)
		previous = bonus


func test_heavy_attack_multiplies_only_base_o8() -> void:
	var base := CombatFormulas.base_damage(150.0, 10, 75)
	var cn := CombatFormulas.combo_bonus(75, 0.9, 4)
	var heavy := CombatFormulas.hit_damage(150.0, 10, 75, 0.9, 4, true)
	assert_almost_eq(heavy, 1.5 * base + cn, 1e-6, "heavy 1.5*(A*B) + C_n bez mnożnika na C_n")


func test_damage_cache_z1_2_and_combo_sequences_z1_3() -> void:
	var cache := CombatFormulas.DamageCache.new()
	cache.recalculate(150.0, 10, 50, 0.9)
	assert_eq(cache.recalc_count, 1, "jedno przeliczenie przy ekwipowaniu")

	var combo := CombatFormulas.ComboTracker.new()
	# Sekwencja 1: ten sam wróg (ID 101), w tym chybiony timing oraz seria RMB sztyletu (O10).
	var n1 := combo.register_hit(101, true)
	var d1 := cache.hit_damage(n1, false, true)
	var n2_miss := combo.register_hit(101, false)
	var d2_miss := cache.hit_damage(n2_miss, false, false)
	var d2_normal := cache.hit_damage(n2_miss, false, true)
	var n3 := combo.register_hit(101, true)
	var d3 := cache.hit_damage(n3, false, true)

	assert_eq(n1, 1, "pierwszy cios n=1")
	assert_eq(n2_miss, 2, "chybiony timing nie resetuje combo")
	assert_lt(d2_miss, d1, "chybiony timing daje słabszy cios")
	assert_lt(d2_miss, d2_normal, "chybiony timing słabszy niż zwykły cios n=2")
	assert_eq(n3, 3, "kolejny cios po chybieniu kontynuuje combo n=3")
	assert_gt(d3, d1, "premia combo C_3 > C_1")
	assert_eq(cache.recalc_count, 1, "zwykłe ciosy nie przeliczają cache (Z1.2)")

	# Seria RMB sztyletu: 4 ciosy zwiększają n o 4 kroki (O10).
	var flurry := combo.register_dagger_flurry(101)
	assert_eq(flurry.size(), 4, "4 ciosy serii RMB sztyletu")
	assert_eq(flurry[0], 4, "1. cios serii n=4")
	assert_eq(flurry[3], 7, "4. cios serii n=7")

	# Sekwencja 2: zmiana celu na innego wroga (ID 202) resetuje n do 1.
	var n_other := combo.register_hit(202, true)
	assert_eq(n_other, 1, "inny ID_ENEMY resetuje n do 1")


func test_hp_scaling_reads_table_generated_from_csv_z1_5() -> void:
	HpScaling.reload()
	var hero_checks := {1: 150, 2: 169, 10: 575, 20: 1341, 30: 2250, 40: 3254, 50: 4327, 60: 5457}
	for lvl: int in hero_checks:
		assert_almost_eq(HpScaling.hero_max_hp(lvl), float(hero_checks[lvl]), 1e-5, "hero L%d" % lvl)

	var enemy_checks := {1: 150, 5: 782, 10: 2143, 15: 3831, 20: 5736, 25: 7803, 30: 10000}
	for lvl: int in enemy_checks:
		assert_almost_eq(HpScaling.enemy_max_hp(lvl), float(enemy_checks[lvl]), 1e-5, "enemy L%d" % lvl)


func test_character_progression_limits_z1_7() -> void:
	# Zdolności.md (22.12) zastępuje Z1.7: 7 zdolności od 10 do 70, poziomy 1–50, 5 punktów nauki za awans, bez kreacji.
	var prog := CharacterProgression.new()
	assert_eq(prog.get_all_attributes().size(), 7, "7 zdolności postaci")
	for attr: StringName in CharacterProgression.ALL_ATTRIBUTES:
		assert_eq(prog.get_attribute(attr), 10, "start od 10 dla %s" % attr)
	assert_eq(prog.unspent_points, 0, "bez punktów kreacji")
	assert_false(prog.allocate_attribute(CharacterProgression.ATTR_STR, 1), "bez punktów nie można rozdać")

	assert_true(prog.level_up(8), "awans o 8 poziomów")
	assert_eq(prog.level, 9, "poziom 9")
	assert_eq(prog.unspent_points, 40, "40 punktów za 8 poziomów")
	assert_false(prog.allocate_attribute(CharacterProgression.ATTR_STR, 61), "przekroczenie 70 zablokowane (10+61=71)")
	assert_true(prog.allocate_attribute(CharacterProgression.ATTR_STR, 40), "+40 do Siły dozwolone")
	assert_eq(prog.get_attribute(CharacterProgression.ATTR_STR), 50, "Siła 50")
	assert_false(prog.allocate_attribute(CharacterProgression.ATTR_U, 1), "brak punktów po rozdaniu")

	# Sprawność 1–70 przeskalowana na U 0–100 (jedna wartość dla 1H i 2H).
	assert_eq(prog.get_weapon_skill(&"1H"), prog.get_weapon_skill(&"2H"), "jedno U dla 1H i 2H")
	assert_eq(prog.get_weapon_skill(), int(round(9.0 / 69.0 * 100.0)), "Sprawność 10 → U 13")
