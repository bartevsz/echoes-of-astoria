extends GutTest

## Kusza (B20 zamknięte 22.12): wspólna broń dystansowa gracza i przeciwników AI.
## Dane i klawisze, strzał gracza trafiający przeciwnika przez wspólny take_hit, przeładowanie (automatyczne,
## przerywane unikiem), celowanie (zoom i wolniejszy ruch), strzelec AI (staje, celuje, strzela przez
## sojuszników), wbicie bełtu w mur i przepuszczenie bełtu w nietykalności uniku.


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


## Arena: płaska podłoga 120 × 120 m, gracz w (0, 0, 0) patrzący w -Z (bez reżysera i nawigacji).
func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "CrossbowArena"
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


func _enemy(a: Dictionary, pos: Vector3, yaw: float, weapon: StringName, frozen: bool = false) -> EnemyCombatant:
	var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as EnemyCombatant
	e.position = pos  # nie w (0,0,0): kapsuła w graczu odpychała go o 0,6 m i bełt mijał cel
	(a["root"] as Node).add_child(e)
	e.reset_for_spawn(pos, yaw, weapon, 1, 4242)
	if frozen:
		# Stoi w miejscu i nic nie robi (cel albo sojusznik na linii strzału).
		e.set_physics_process(false)
		(e.weapon_controller as Node).set_physics_process(false)
	return e


func _wall(a: Dictionary, z: float) -> StaticBody3D:
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(8.0, 4.0, 0.5)
	col.shape = box
	wall.add_child(col)
	(a["root"] as Node).add_child(wall)
	wall.global_position = Vector3(0.0, 2.0, z)
	return wall


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _bolts() -> BoltProjectiles:
	for n in tree.get_nodes_in_group(BoltProjectiles.GROUP):
		if n is BoltProjectiles and not n.is_queued_for_deletion():
			return n as BoltProjectiles
	return null


func _equip_crossbow(p: PlayerController) -> MeleeWeaponController:
	var wc := p.weapon_controller as MeleeWeaponController
	wc.select_weapon_slot(4)
	return wc


func test_crossbow_data_keys_and_slot_5() -> void:
	assert_true(WeaponDatabase.has_weapon(WeaponDatabase.CROSSBOW), "kusza w data/weapons.json")
	assert_true(WeaponDatabase.is_ranged(WeaponDatabase.CROSSBOW), "kusza to broń dystansowa")
	for id in [WeaponDatabase.DAGGER, WeaponDatabase.SWORD_1H, WeaponDatabase.SWORD_2H, WeaponDatabase.AXE]:
		assert_false(WeaponDatabase.is_ranged(id), "%s to broń biała" % id)
	assert_gt(WeaponDatabase.get_param(WeaponDatabase.CROSSBOW, "reload_sec", 0.0), 0.5, "czas przeładowania")
	assert_gt(WeaponDatabase.get_param(WeaponDatabase.CROSSBOW, "bolt_speed", 0.0), 30.0, "prędkość bełtu")
	assert_eq(PlayerController.WEAPON_SLOT_ACTIONS.size(), 5, "klawisze 1–5")
	for pair in [[&"bron_5", 53], [&"przeladuj", 82]]:
		var action: StringName = pair[0]
		assert_true(InputMap.has_action(action), "akcja %s" % action)
		var keys: Array[int] = []
		for ev in InputMap.action_get_events(action):
			if ev is InputEventKey:
				keys.append(int((ev as InputEventKey).physical_keycode))
		assert_true(keys.has(int(pair[1])), "%s pod klawiszem %d" % [action, int(pair[1])])
	assert_true(EnemyDirector.WEAPONS.has(WeaponDatabase.CROSSBOW), "przeciwnicy losują także kuszę")


func test_player_bolt_damages_enemy_and_auto_reloads() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var e := _enemy(a, Vector3(0.0, 0.05, -14.0), PI, WeaponDatabase.SWORD_1H, true)
	await _frames(2)
	var wc := _equip_crossbow(p)
	assert_eq(wc.equipped_weapon_id, WeaponDatabase.CROSSBOW, "klawisz 5 zakłada kuszę")
	assert_true(wc.is_ranged_equipped() and wc.bolt_loaded, "kusza naładowana")
	await _frames(2)
	var start_hp := e.current_hp
	wc.aim_weight = 1.0  # pełne celowanie: rozrzut 0,2°
	assert_true(wc.fire_ranged(), "strzał")
	assert_false(wc.bolt_loaded, "po strzale kusza pusta")
	assert_false(wc.fire_ranged(), "bez bełtu nie ma drugiego strzału")
	var sys := _bolts()
	assert_not_null(sys, "węzeł bełtów w scenie")
	if sys == null:
		await _cleanup(a)
		return
	assert_eq(sys.flying.size(), 1, "bełt w locie")
	for _i in 60:
		await tree.physics_frame
		if sys.character_hits > 0:
			break
	assert_eq(sys.character_hits, 1, "bełt trafił postać")
	assert_eq(sys.last_hit_target, e, "trafiony przeciwnik na linii celowania")
	assert_lt(e.current_hp, start_hp, "obrażenia przez wspólny take_hit")
	assert_almost_eq(sys.last_hit_damage, wc.damage_cache.hit_damage(1, false, true), 0.5, "obrażenia z DamageCache kuszy")
	# Automatyczne przeładowanie po strzale (fire_recover + reload_sec).
	var reload_frames := 0
	for _i in 260:
		await tree.physics_frame
		if wc.reloading:
			reload_frames += 1
		if wc.bolt_loaded:
			break
	assert_true(wc.bolt_loaded, "przeładowana automatycznie")
	assert_almost_eq(reload_frames / 60.0, wc.get_reload_duration(), 0.12, "czas przeładowania z danych")
	await _cleanup(a)


func test_reload_blocks_fire_and_dodge_restarts_it() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := _equip_crossbow(p)
	await _frames(2)
	wc.aim_weight = 1.0
	assert_true(wc.fire_ranged(), "strzał w powietrze")
	for _i in 40:
		await tree.physics_frame
		if wc.reloading:
			break
	assert_true(wc.reloading, "automatyczne przeładowanie ruszyło")
	await _frames(20)
	assert_false(wc.fire_ranged(), "w trakcie przeładowania nie ma strzału")
	assert_gt(wc.reload_elapsed, 0.2, "przeładowanie trwa")
	p.locomotion.try_trigger_evade(Vector2(0.0, -1.0), p.stamina)
	await _frames(2)
	assert_true(p.locomotion.is_evading(), "unik")
	assert_false(wc.reloading, "unik przerwał przeładowanie")
	assert_eq(wc.reload_elapsed, 0.0, "postęp przeładowania od zera")
	for _i in 240:
		await tree.physics_frame
		if wc.bolt_loaded:
			break
	assert_true(wc.bolt_loaded, "po uniku przeładowanie wznowiło się samo i skończyło")
	await _cleanup(a)


func test_aim_zooms_camera_and_slows_movement() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var inp := AiCombatInput.new()
	p.combat_input = inp
	var wc := _equip_crossbow(p)
	var base_fov := p.fpp_camera.camera.fov
	inp.move = Vector2(0.0, -1.0)
	for _i in 50:
		inp.begin_frame()
		await tree.physics_frame
	var free_speed := Vector2(p.velocity.x, p.velocity.z).length()
	inp.press(&"attack_heavy")
	for _i in 50:
		inp.begin_frame()
		await tree.physics_frame
	assert_true(wc.aiming, "PPM = celowanie")
	assert_almost_eq(wc.aim_weight, 1.0, 0.001, "pełne celowanie")
	assert_almost_eq(p.fpp_camera.camera.fov, WeaponDatabase.get_param(WeaponDatabase.CROSSBOW, "aim_fov", 50.0), 0.5, "zoom celowania")
	assert_true(wc.slows_movement(), "celowanie spowalnia")
	var aim_speed := Vector2(p.velocity.x, p.velocity.z).length()
	assert_gt(free_speed, 4.5, "bieg bez celowania")
	assert_lt(aim_speed, free_speed * 0.8, "wolniej przy celowaniu")
	inp.release(&"attack_heavy")
	for _i in 30:
		inp.begin_frame()
		await tree.physics_frame
	assert_almost_eq(p.fpp_camera.camera.fov, base_fov, 0.5, "zoom wraca po puszczeniu PPM")
	wc.select_weapon_slot(0)
	assert_false(wc.is_ranged_equipped(), "sztylety to broń biała")
	assert_almost_eq(p.fpp_camera.camera.fov, base_fov, 0.5, "zmiana broni bez zoomu")
	await _cleanup(a)


func test_enemy_crossbowman_aims_and_shoots_through_allies() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	var ally := _enemy(a, Vector3(0.0, 0.05, -6.0), PI, WeaponDatabase.AXE, true)
	var shooter := _enemy(a, Vector3(0.0, 0.05, -12.0), PI, WeaponDatabase.CROSSBOW)
	var swc := shooter.weapon_controller as MeleeWeaponController
	assert_true(swc.is_ranged_equipped(), "przeciwnik z kuszą")
	var shot_dist: Array[float] = []
	swc.projectile_fired.connect(func(_o: Vector3, _d: Vector3) -> void:
		shot_dist.append(shooter.global_position.distance_to(p.global_position)))
	for _i in 420:
		await tree.physics_frame
		if not taken.is_empty():
			break
	assert_ge(float(swc.shots_fired), 1.0, "strzelec strzelił")
	assert_false(shot_dist.is_empty(), "strzał z dystansu")
	if not shot_dist.is_empty():
		assert_gt(shot_dist[0], 8.0, "strzela z miejsca, nie podbiega do zwarcia")
	assert_false(taken.is_empty(), "bełt przeciwnika trafił gracza")
	if not taken.is_empty():
		assert_almost_eq(taken[0], swc.damage_cache.hit_damage(1, false, true) * shooter.outgoing_damage_scale, 2.0, "obrażenia kuszy × mnożnik AI")
	assert_eq(ally.hits_taken, 0, "bełt przeleciał przez sojusznika na linii strzału")
	await _cleanup(a)


func test_bolt_sticks_in_wall_and_dodge_lets_bolt_pass() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	_wall(a, -10.0)
	var wc := _equip_crossbow(p)
	await _frames(2)
	wc.aim_weight = 1.0
	assert_true(wc.fire_ranged(), "strzał w mur")
	var sys := _bolts()
	for _i in 40:
		await tree.physics_frame
		if sys != null and sys.world_hits > 0:
			break
	assert_eq(sys.world_hits, 1, "bełt trafił mur")
	assert_eq(sys.stuck.size(), 1, "bełt wbity w mur")
	assert_almost_eq(sys.last_stuck_position.z, -9.75, 0.05, "na przedniej ścianie muru")

	# Bełt przeciwnika w nietykalności uniku przelatuje, poza nią trafia.
	p.god_mode = true
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	# Strzelec 3 m z boku, unik wzdłuż linii lotu (w lewo): bełt dolatuje w ok. 0,05 s, w 1/3 uniku z nietykalnością.
	var shooter := _enemy(a, Vector3(3.0, 0.05, 0.0), 0.0, WeaponDatabase.CROSSBOW, true)
	p.locomotion.try_trigger_evade(Vector2(-1.0, 0.0), p.stamina)
	await _frames(1)
	assert_true(p.is_invulnerable(), "nietykalność uniku")
	var origin := shooter.get_eye_position()
	var at := p.global_position + Vector3(0.0, 1.0, 0.0)
	sys.spawn_bolt(origin, (at - origin).normalized() * 62.0, null, shooter, 1, 0.0, 12.0)
	for _i in 10:
		await tree.physics_frame
	assert_eq(sys.passed_through, 1, "bełt przeleciał przez postać w uniku")
	assert_true(taken.is_empty(), "bez obrażeń w uniku")
	await _frames(40)
	assert_false(p.is_invulnerable(), "po uniku")
	origin = shooter.get_eye_position()
	at = p.global_position + Vector3(0.0, 1.0, 0.0)
	sys.spawn_bolt(origin, (at - origin).normalized() * 62.0, null, shooter, 1, 0.0, 12.0)
	for _i in 10:
		await tree.physics_frame
	assert_eq(taken.size(), 1, "poza unikiem bełt trafia (strzelec bez kontrolera: obrażenia z chwili strzału)")
	if taken.size() == 1:
		assert_almost_eq(taken[0], 12.0 * p.progression.incoming_damage_scale(&"physical"), 0.01, "obrażenia z chwili strzału (po redukcji Budowy)")
	await _cleanup(a)


## Strzelec trzyma dystans w trakcie przeładowania: z bliska (4 m) cofa się do keep_distance, z odległości
## preferowanej (15 m) trzyma pozycję, a z daleka (26 m, w zasięgu strzału) podchodzi marszem do prefer_range.
func test_enemy_crossbowman_keeps_distance_while_reloading() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var near := _enemy(a, Vector3(0.0, 0.05, -4.0), PI, WeaponDatabase.CROSSBOW)
	var far := _enemy(a, Vector3(8.0, 0.05, -13.0), PI - atan2(8.0, 13.0), WeaponDatabase.CROSSBOW)
	var distant := _enemy(a, Vector3(-6.0, 0.05, -25.0), PI + atan2(6.0, 25.0), WeaponDatabase.CROSSBOW)
	var rcfg := EnemyCombatant.config().get("ranged", {}) as Dictionary
	var keep := float(rcfg.get("keep_distance", 7.0))
	var prefer := float(rcfg.get("prefer_range", 16.0))
	var shooters: Array[EnemyCombatant] = [near, far, distant]
	var stats := {}
	for e in shooters:
		e.weapon_switching = false  # sam strzelec: bandyta przełączałby się z bliska na miecz (to_melee_dist)
		stats[e] = {"shot_d": -1.0, "min_d": INF, "end_d": -1.0, "done": false}
	for _i in 600:
		await tree.physics_frame
		var all_done := true
		for e in shooters:
			var st: Dictionary = stats[e]
			var wc := e.weapon_controller as MeleeWeaponController
			var d := Vector2(e.global_position.x, e.global_position.z).distance_to(Vector2(p.global_position.x, p.global_position.z))
			if float(st["shot_d"]) < 0.0 and wc.shots_fired >= 1:
				st["shot_d"] = d
			elif float(st["shot_d"]) >= 0.0 and not bool(st["done"]):
				st["min_d"] = minf(float(st["min_d"]), d)
				if not wc.reloading and wc.bolt_loaded:
					st["end_d"] = d
					st["done"] = true
			all_done = all_done and bool(st["done"])
		if all_done:
			break
	var sn: Dictionary = stats[near]
	var sf: Dictionary = stats[far]
	var sd: Dictionary = stats[distant]
	assert_true(bool(sn["done"]) and bool(sf["done"]) and bool(sd["done"]), "wszyscy trzej strzelili i przeładowali")
	assert_gt(float(sn["end_d"]), float(sn["shot_d"]) + 1.0, "z bliska strzelec cofa się w czasie przeładowania")
	assert_gt(float(sn["end_d"]), keep - 1.5, "odchodzi w stronę keep_distance")
	assert_gt(float(sf["min_d"]), float(sf["shot_d"]) - 0.6, "w odległości preferowanej nie podchodzi w czasie przeładowania")
	assert_lt(float(sd["end_d"]), float(sd["shot_d"]) - 2.0, "z daleka podchodzi w czasie przeładowania")
	assert_gt(float(sd["min_d"]), prefer - 1.5, "podchodzi tylko do prefer_range")
	await _cleanup(a)


func test_enemy_uses_tpp_fire_and_reload_clips_and_reload_events() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var shooter := _enemy(a, Vector3(0.0, 0.05, -12.0), PI, WeaponDatabase.CROSSBOW)
	var swc := shooter.weapon_controller as MeleeWeaponController
	var cfg: Dictionary = shooter.body_animator.anim_map["weapons"]["crossbow"]
	var tpp_fire := String(cfg["tpp_fire_clip"])
	var tpp_reload := String(cfg["tpp_reload_clip"])
	assert_true(shooter.body_animator.has_clip(tpp_fire) and shooter.body_animator.has_clip(tpp_reload), "klipy TPP kuszy w modelu")
	var seen := {}
	for _i in 600:
		await tree.physics_frame
		seen[shooter.body_animator.get_current_clip()] = true
		if swc.shots_fired >= 1 and swc.reloading and swc.get_reload_ratio() > 0.3:
			break
	assert_ge(float(swc.shots_fired), 1.0, "strzelec strzelił")
	assert_true(seen.has(tpp_fire), "strzał przeciwnika gra klip TPP %s" % tpp_fire)
	assert_true(seen.has(tpp_reload), "przeładowanie przeciwnika gra klip TPP %s" % tpp_reload)
	assert_false(seen.has(String(cfg["fire_clip"])) or seen.has(String(cfg["reload_clip"])), "przeciwnik nie używa klipów FPP")
	# Progi widoczności cięciwy i bełtu z reload_events (anim_map), nie stałe w kodzie.
	var ev: Dictionary = cfg["reload_events"]
	assert_almost_eq(swc._reload_event("string_drawn", -1.0), float(ev["string_drawn"]), 1e-5, "naciągnięcie cięciwy z reload_events")
	assert_almost_eq(swc._reload_event("bolt_loaded", -1.0), float(ev["bolt_loaded"]), 1e-5, "założenie bełtu z reload_events")
	await _cleanup(a)
