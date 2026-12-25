extends GutTest

## Przeciwnicy AI „Rush”: ten sam PlayerController / CharacterAnimator / MeleeWeaponController co gracz,
## wykrycie i pościg, cios bronią przez okna animacji (prawdziwe obrażenia), śmierć od broni gracza,
## ostatnia znana pozycja po utracie kontaktu, nawigacja wokół muru, plan rozmieszczenia na mapie
## i limit aktywnych przeciwników.


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


## Arena: płaska podłoga 240 × 240 m, gracz w (0, 0, 0) patrzący w -Z, reżyser bez terenu.
func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "EnemyArena"
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(240.0, 1.0, 240.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	director.build(null, player)
	director.nav.exclude_nodes.append(floor_body)
	return {"root": root, "player": player, "director": director, "floor": floor_body}


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


func test_enemy_reuses_player_components() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -12.0), 0.0, WeaponDatabase.AXE)
	await _frames(2)
	assert_true(e is PlayerController, "przeciwnik to PlayerController")
	assert_true(e.combat_input is AiCombatInput, "wejście przez wirtualne przyciski")
	assert_not_null(e.body_animator, "ten sam CharacterAnimator (FPPBody)")
	assert_true(e.body_animator.third_person, "animator w trybie TPP")
	assert_null(e.body_animator.skeleton.get_node_or_null("HeadHider"), "głowa przeciwnika widoczna")
	var wc := e.weapon_controller as MeleeWeaponController
	assert_not_null(wc, "ten sam MeleeWeaponController")
	assert_eq(wc.equipped_weapon_id, WeaponDatabase.AXE, "topór w dłoniach")
	assert_true(e.is_in_group("enemies") and not e.is_in_group("player"), "drużyna wrogów")
	assert_eq(e.collision_layer, 4, "warstwa postacie_ai")
	assert_almost_eq(e.max_hp, HpScaling.enemy_max_hp(1), 0.01, "HP z tabeli przeciwnika")
	assert_null(e.world_sfx, "bez niepozycyjnych dźwięków gracza")
	await _cleanup(a)


## 22.12: percepcja z polem widzenia i czasem zauważenia (system zachowań) — przeciwnik twarzą do gracza
## w 24 m zauważa go w ok. 1 s (po plecach nie widzi — test_enemy_behaviour), potem biegnie.
func test_enemy_detects_and_chases_player() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -24.0), PI, WeaponDatabase.SWORD_1H)  # twarzą do gracza
	e.weapon_switching = false  # sprawdzamy sam pościg w zwarciu (z dystansu bandyta sięgnąłby po kuszę)
	for _i in 240:
		await tree.physics_frame
		if e.brain == EnemyCombatant.Brain.CHASE:
			break
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "wykrył gracza i goni")
	var start := e.global_position.distance_to((a["player"] as Node3D).global_position)
	await _frames(180)
	var now := e.global_position.distance_to((a["player"] as Node3D).global_position)
	assert_lt(now, start - 5.0, "po reakcji na wykrycie (wzdrygnięcie, postawa) skrócił dystans o ponad 5 m w 3 s (bieg)")
	await _cleanup(a)


func test_enemy_weapon_hit_damages_player() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -1.6), PI, WeaponDatabase.SWORD_2H)  # twarzą do gracza
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	for _i in 360:
		await tree.physics_frame
		if not taken.is_empty():
			break
	assert_ge(float(e.attacks_started), 1.0, "przeciwnik zaatakował bronią")
	assert_false(taken.is_empty(), "cios przeciwnika trafił gracza w oknie animacji")
	if not taken.is_empty():
		var wc := e.weapon_controller as MeleeWeaponController
		assert_le(taken[0], wc.damage_cache.cached_base * 1.5 * e.outgoing_damage_scale + 20.0, "obrażenia z DamageCache × mnożnik AI")
		assert_lt(p.current_hp, p.max_hp, "HP gracza spadło")
	await _cleanup(a)


func test_player_weapon_kills_enemy_with_shared_contract() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -1.5), PI, WeaponDatabase.DAGGER)
	await _frames(4)
	var wc := p.weapon_controller as MeleeWeaponController
	var start_hp := e.current_hp
	for _i in 600:
		if e.is_dead:
			break
		if not wc.is_busy_attacking():
			wc.try_start_light_attack()
		p.stamina.current = p.stamina.max_stamina
		await tree.physics_frame
	assert_lt(e.current_hp, start_hp, "broń gracza zadała obrażenia przeciwnikowi AI")
	assert_true(e.is_dead, "przeciwnik zginął przy 0 HP")
	assert_false(e.is_in_group("enemies"), "martwy nie jest już celem")
	assert_eq(e.collision_layer, 0, "ciało nie blokuje gracza")
	assert_eq(d.kills, 1, "reżyser liczy pokonanych")
	await _cleanup(a)


func test_lost_contact_goes_to_last_known_position() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -30.0), PI, WeaponDatabase.SWORD_1H)
	for _i in 240:
		await tree.physics_frame
		if e.brain == EnemyCombatant.Brain.CHASE:
			break
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "goni")
	var last := p.global_position
	p.global_position = Vector3(70.0, 0.05, 70.0)  # poza smyczą (90 m) i słuchem, przed despawnem (150 m)
	await _frames(60)
	assert_eq(e.brain, EnemyCombatant.Brain.SEARCH, "po utracie kontaktu szuka")
	assert_lt(e.last_known_pos.distance_to(last), 1.0, "cel = ostatnia znana pozycja")
	for _i in 400:
		await tree.physics_frame
		if Vector2(e.global_position.x - last.x, e.global_position.z - last.z).length() < 1.6:
			break
	assert_lt(Vector2(e.global_position.x - last.x, e.global_position.z - last.z).length(), 1.6, "doszedł do ostatniej znanej pozycji")
	await _cleanup(a)


func test_navigation_path_goes_around_wall() -> void:
	var a := await _arena()
	var root := a["root"] as Node3D
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	# Mur 14 × 3 × 1 m między przeciwnikiem a graczem.
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(14.0, 3.0, 1.0)
	col.shape = box
	wall.add_child(col)
	root.add_child(wall)
	wall.global_position = Vector3(0.0, 1.5, -4.0)
	d.nav.bake_around(p.global_position)
	for _i in 600:
		await tree.physics_frame
		if d.nav.bake_count > 0:
			break
	assert_gt(float(d.nav.bake_count), 0.0, "siatka nawigacji wypieczona")
	await _frames(3)
	var map := d.nav.map_rid()
	var path := NavigationServer3D.map_get_path(map, Vector3(0.0, 0.0, -9.0), Vector3(0.0, 0.0, 0.0), true)
	assert_gt(float(path.size()), 2.0, "ścieżka ma zakręt")
	var max_x := 0.0
	for pt in path:
		max_x = maxf(max_x, absf(pt.x))
	assert_gt(max_x, 6.5, "ścieżka obchodzi mur")
	var e := d.spawn_at(Vector3(0.0, 0.05, -9.0), PI, WeaponDatabase.AXE)  # słyszy gracza (< 10 m)
	await _frames(2)
	d._tick = 0.0
	for _i in 600:
		await tree.physics_frame
		if e.global_position.distance_to(p.global_position) < 3.0:
			break
	assert_lt(e.global_position.distance_to(p.global_position), 3.0, "dobiegł do gracza zza muru")
	await _cleanup(a)


func test_spawn_plan_covers_map_with_valid_spacing() -> void:
	var data := TerrainData.new()
	assert_true(data.load_from_disk(), "dane terenu")
	var d := EnemyDirector.new()
	var avoid: Array[Vector3] = []
	for loc in data.locations:
		avoid.append(data.location_world_position(loc))
	var safe: Array[Vector3] = [data.poi_world_position(data.find_poi(data.spawn_poi_id))]
	var cfg: Dictionary = EnemyCombatant.config().get("director", {})
	var saved_total: Variant = cfg.get("total")
	cfg["total"] = 420  # gęsty plan do sprawdzenia rozrzutu; produkcyjny limit 12 testuje test_combat_feel
	var plan := d.plan_spawns(data, avoid, safe, 7)
	cfg["total"] = saved_total
	assert_ge(float(plan.size()), 420.0 * 0.8, "większość planu rozmieszczona")
	var weapons := {}
	var min_x := INF
	var max_x := -INF
	var spacing := float(cfg.get("member_spacing", 3.5))
	for i in plan.size():
		var pos: Vector3 = plan[i]["pos"]
		weapons[plan[i]["weapon"]] = int(weapons.get(plan[i]["weapon"], 0)) + 1
		min_x = minf(min_x, pos.x)
		max_x = maxf(max_x, pos.x)
		assert_true(pos.y >= 0.6, "nad wodą: %s" % pos)
		for q in avoid:
			if Vector2(pos.x - q.x, pos.z - q.z).length() < float(cfg.get("settlement_clear_radius", 30.0)) - 0.01:
				assert_true(false, "za blisko osady: %s" % pos)
		for j in range(i + 1, plan.size()):
			var o: Vector3 = plan[j]["pos"]
			if Vector2(pos.x - o.x, pos.z - o.z).length() < spacing - 0.01:
				assert_true(false, "za ciasno: %s / %s" % [pos, o])
	assert_eq(weapons.size(), 5, "wszystkie 5 rodzajów broni (z kuszą)")
	for w in weapons:
		assert_ge(float(weapons[w]), plan.size() * 0.12, "losowy, równy rozdział: %s" % w)
	assert_gt(max_x - min_x, data.world_size_x * 0.6, "rozrzut na całą mapę")
	d.free()


func test_population_cap_and_release_far_enemies() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	d.records.clear()
	for i in 90:
		d.records.append({
			"pos": Vector3(rng.randf_range(-60.0, 60.0), 0.0, rng.randf_range(-60.0, 60.0)),
			"yaw": 0.0, "weapon": EnemyDirector.WEAPONS[i % 4], "level": 1, "seed": i,
			"pack": 0, "state": &"dormant", "respawn_at": 0.0, "node": null,
		})
	for _i in 60:
		d._manage_population()
	var cap := int(d.cfg("max_active", 64))
	assert_eq(d.active.size(), cap, "aktywnych tylu, ile wynosi limit")
	(a["player"] as Node3D).global_position = Vector3(2000.0, 0.05, 2000.0)
	d._manage_population()
	assert_eq(d.active.size(), 0, "dalecy wracają do puli")
	assert_eq(d.pool.size(), cap, "instancje czekają w puli")
	await _cleanup(a)


# --- 22.12: przeciwnicy z tymi samymi możliwościami co gracz (stamina wg poziomu, unik) ---------

func _with_evasion(overrides: Dictionary) -> Dictionary:
	var cfg := EnemyCombatant.config()
	var saved: Dictionary = (cfg.get("evasion", {}) as Dictionary).duplicate(true)
	var ev: Dictionary = saved.duplicate(true)
	for k: String in overrides:
		ev[k] = overrides[k]
	cfg["evasion"] = ev
	return saved


func _restore_evasion(saved: Dictionary) -> void:
	EnemyCombatant.config()["evasion"] = saved


func test_enemy_stamina_200_same_system_as_player() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := (a["director"] as EnemyDirector).spawn_at(Vector3(0.0, 0.05, -12.0), PI, WeaponDatabase.SWORD_1H)
	await _frames(2)
	assert_true(e.stamina is StaminaSystem, "przeciwnik używa StaminaSystem gracza")
	assert_almost_eq(StaminaSystem.MAX_STAMINA, 100.0, 1e-5, "baza 100 na poziomie 1")
	var want_e := StaminaSystem.base_max_for_level(e.enemy_level)
	assert_almost_eq(e.stamina.current, want_e, 1e-4, "przeciwnik startuje z pełną staminą wg swojego poziomu")
	assert_almost_eq(p.stamina.current, p.stamina.max_stamina, 1e-4, "gracz startuje z pełną staminą")
	assert_false("sprint_distance" in EnemyCombatant.config(), "konfiguracja AI bez sprintu")
	await _cleanup(a)


func test_enemy_dodges_player_swing_and_pays_stamina() -> void:
	var saved := _with_evasion({"dodge_chance": 1.0, "heavy_dodge_chance": 1.0, "cooldown_sec": [0.3, 0.4]})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := AiCombatInput.new()
	p.combat_input = pin
	var e := (a["director"] as EnemyDirector).spawn_at(Vector3(0.0, 0.05, -2.2), PI, WeaponDatabase.SWORD_1H)
	for _i in 20:
		e._attack_cd = 10.0  # tylko obrona: przeciwnik nie atakuje w tym teście
		await tree.physics_frame
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "przeciwnik widzi gracza")
	e._evade_cd = 0.0  # bez startowego odstępu po pojawieniu się
	e.god_mode = true  # przeciwnik ma przetrwać serię zamachów (trafienia nadal wywołują reakcję)
	var saw_dodge := false
	var min_stam := e.stamina.current
	for i in 360:
		e._attack_cd = 10.0
		# 24.12: przeciwnik ma też blok, zwód i odejście; ten test sprawdza uniki, więc zostaje w natarciu.
		e._guard_cd = 1000.0
		e._set_tactic(EnemyCombatant.Tactic.PRESS, 0.0)
		pin.begin_frame()
		if i % 45 == 0:
			pin.tap(&"attack_light")
		await tree.physics_frame
		if e.locomotion.state == LocomotionState.State.DODGE:
			saw_dodge = true
		min_stam = minf(min_stam, e.stamina.current)
	assert_gt(e.evades_started, 1, "kilka uników na zamachy gracza (%d)" % e.evades_started)
	assert_true(saw_dodge, "lokomocja przeciwnika weszła w stan DODGE")
	assert_lt(min_stam, 200.0 - StaminaSystem.COST_DODGE + 0.5, "unik kosztował staminę jak u gracza")
	await _cleanup(a)
	_restore_evasion(saved)


func test_enemy_without_stamina_cannot_evade() -> void:
	var saved := _with_evasion({"dodge_chance": 1.0, "heavy_dodge_chance": 1.0, "cooldown_sec": [0.3, 0.4]})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := AiCombatInput.new()
	p.combat_input = pin
	var e := (a["director"] as EnemyDirector).spawn_at(Vector3(0.0, 0.05, -2.2), PI, WeaponDatabase.SWORD_1H)
	for _i in 20:
		e._attack_cd = 10.0
		await tree.physics_frame
	for i in 120:
		e._evade_cd = 0.0
		e.stamina.current = 3.0
		e.stamina.regen_timer = 5.0
		e._attack_cd = 10.0
		pin.begin_frame()
		if i % 45 == 0:
			pin.tap(&"attack_light")
		await tree.physics_frame
	assert_eq(e.evades_started, 0, "bez staminy brak uniku")
	await _cleanup(a)
	_restore_evasion(saved)


func test_enemy_dodges_forward_to_close_gap_and_never_rolls() -> void:
	var saved := _with_evasion({"gap_dodge_chance": 1000.0, "gap_dodge_range": [4.5, 8.0]})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := (a["director"] as EnemyDirector).spawn_at(Vector3(0.0, 0.05, -7.0), PI, WeaponDatabase.SWORD_1H)
	e._evade_cd = 0.0  # bez startowego odstępu po pojawieniu się
	var start_dist := e.global_position.distance_to(p.global_position)
	for _i in 120:
		await tree.physics_frame
		if e.evades_started > 0 and not e.locomotion.is_evading():
			break
	assert_gt(e.evades_started, 0, "przeciwnik wykonał unik do przodu")
	assert_false("rolls_started" in e, "brak liczników przewrotu")
	assert_lt(e.global_position.distance_to(p.global_position), start_dist, "unik skrócił dystans")
	await _cleanup(a)
	_restore_evasion(saved)
