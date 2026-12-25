extends GutTest

## 23.12: unik bez przewrotu, i-frames 1/3, brak poślizgu, stamina wg poziomu, hit-stop, stopnie HP i XP.

const DT := 1.0 / 60.0


func _run(loco: LocomotionState, sec: float) -> Vector3:
	var travelled := Vector3.ZERO
	var n := int(round(sec / DT))
	for _i in n:
		travelled += loco.step(DT, Vector2.ZERO, true, 0.0, false) * DT
	return travelled


func test_single_alt_is_dodge_with_full_distance() -> void:
	var loco := LocomotionState.new()
	assert_eq(loco.try_trigger_evade(Vector2(-1.0, 0.0), StaminaSystem.new()), &"dodge", "Alt = unik")
	var d := _run(loco, LocomotionState.DODGE_DURATION + DT)
	assert_almost_eq(absf(d.x), LocomotionState.DODGE_SPEED * LocomotionState.DODGE_DURATION, 0.15, "dystans uniku bez zmian (3.4 m)")


func test_second_alt_is_another_dodge_and_no_roll_exists() -> void:
	var loco := LocomotionState.new()
	var st := StaminaSystem.new()
	assert_eq(loco.try_trigger_evade(Vector2(0.0, 1.0), st), &"dodge", "pierwszy Alt")
	_run(loco, 0.10)
	assert_eq(loco.try_trigger_evade(Vector2(0.0, 1.0), st), &"", "za wcześnie na kolejny unik")
	_run(loco, 0.28)
	assert_eq(loco.try_trigger_evade(Vector2(0.0, 1.0), st), &"dodge", "drugi Alt = kolejny unik, nie przewrót")
	assert_eq(loco.dodge_executions, 2)
	assert_eq(loco.state, LocomotionState.State.DODGE)
	assert_false("ROLL" in LocomotionState.State, "brak stanu ROLL")
	assert_false("roll_executions" in loco, "brak licznika przewrotów")
	assert_almost_eq(st.current, StaminaSystem.MAX_STAMINA - 2.5 * StaminaSystem.COST_DODGE, 1e-4, "drugi unik z rzędu kosztuje 1,5× (W1)")
	# Brak staminy blokuje drugi unik.
	var l2 := LocomotionState.new()
	var empty := StaminaSystem.new()
	empty.current = StaminaSystem.COST_DODGE
	assert_eq(l2.try_trigger_evade(Vector2.ZERO, empty), &"dodge")
	_run(l2, 0.40)
	assert_eq(l2.try_trigger_evade(Vector2.ZERO, empty), &"", "bez staminy brak uniku")


func test_iframes_only_first_third_of_dodge() -> void:
	var loco := LocomotionState.new()
	loco.try_trigger_evade(Vector2(1.0, 0.0), StaminaSystem.new())
	_run(loco, LocomotionState.DODGE_DURATION * 0.30)
	assert_true(loco.is_invulnerable(), "unik: nietykalny w 30%")
	_run(loco, LocomotionState.DODGE_DURATION * 0.08)
	assert_false(loco.is_invulnerable(), "unik: bez i-frames po 1/3")


func test_dodge_distance_scales_with_atletyka() -> void:
	var loco := LocomotionState.new()
	loco.evade_scale = 1.7
	loco.try_trigger_evade(Vector2.ZERO, StaminaSystem.new())
	var d := _run(loco, LocomotionState.DODGE_DURATION + DT)
	assert_almost_eq(d.length(), LocomotionState.DODGE_SPEED * LocomotionState.DODGE_DURATION * 1.7, 0.4, "dystans uniku × Atletyka")


func test_stamina_by_character_level() -> void:
	assert_almost_eq(StaminaSystem.base_max_for_level(1), 100.0, 1e-6, "poziom 1")
	assert_almost_eq(StaminaSystem.base_max_for_level(2), 105.0, 1e-6, "poziom 2")
	assert_almost_eq(StaminaSystem.base_max_for_level(50), 345.0, 1e-6, "poziom 50")
	var s := StaminaSystem.new()
	s.current = 50.0
	s.set_modifiers(1.15, 1.0, 1.0, 9)
	assert_almost_eq(s.max_stamina, 140.0 * 1.15, 1e-4, "poziom 9 z Budową +15%")
	assert_almost_eq(s.current / s.max_stamina, 0.5, 1e-4, "proporcja zachowana")
	assert_almost_eq(StaminaSystem.COST_DODGE, 6.0, 1e-6, "koszty bez zmian")


func test_player_stamina_follows_level_up() -> void:
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	tree.root.add_child(p)
	await tree.physics_frame
	assert_almost_eq(p.stamina.max_stamina, 100.0, 1e-4, "start 100")
	p.stamina.try_consume(20.0)
	p.progression.level_up(9)
	assert_almost_eq(p.stamina.max_stamina, StaminaSystem.base_max_for_level(p.progression.level) * p.progression.max_stamina_scale(), 1e-4, "stamina wg poziomu")
	assert_almost_eq(p.stamina.current / p.stamina.max_stamina, 0.8, 1e-3, "proporcja zachowana")
	p.queue_free()
	await tree.process_frame


func test_hitstop_slows_then_restores_time_scale() -> void:
	HitStop.enabled = true
	HitStop.request(0.06)
	assert_almost_eq(Engine.time_scale, HitStop.min_scale, 1e-6, "czas zwolniony")
	assert_true(HitStop.active)
	var t0 := Time.get_ticks_msec()
	while HitStop.active and Time.get_ticks_msec() - t0 < 1500:
		await tree.process_frame
	assert_false(HitStop.active, "zatrzymanie się skończyło")
	assert_almost_eq(Engine.time_scale, 1.0, 1e-6, "czas wrócił do 1.0")
	assert_lt(float(Time.get_ticks_msec() - t0), 600.0, "w czasie rzeczywistym, nie w spowolnionym")
	HitStop.enabled = false


func test_hitstop_overlap_extends_never_below_min_and_reset() -> void:
	HitStop.enabled = true
	HitStop.request(0.06)
	HitStop.request(0.10)
	HitStop.request(0.06)
	assert_almost_eq(Engine.time_scale, HitStop.min_scale, 1e-6, "nakładanie nie obniża skali poniżej minimum")
	HitStop.reset()
	assert_almost_eq(Engine.time_scale, 1.0, 1e-6, "reset przywraca 1.0")
	assert_false(HitStop.active)
	HitStop.enabled = false
	HitStop.request(0.1)
	assert_almost_eq(Engine.time_scale, 1.0, 1e-6, "wyłączony hit-stop nic nie robi")


func test_hitstop_only_for_player_involved_hits() -> void:
	HitStop.enabled = true
	var player := PlayerController.new()
	var foe := PlayerController.new()
	foe.team_group = &"enemies"
	var foe2 := PlayerController.new()
	foe2.team_group = &"enemies"
	HitStop.on_hit(foe, foe2, false, false)
	assert_false(HitStop.active, "przeciwnik vs przeciwnik bez hit-stopu")
	HitStop.on_hit(player, foe, false, false)
	assert_true(HitStop.active, "gracz trafia przeciwnika")
	HitStop.reset()
	HitStop.on_hit(foe, player, true, false)
	assert_true(HitStop.active, "przeciwnik trafia gracza")
	HitStop.reset()
	assert_gt(HitStop.duration_for(true, false), HitStop.duration_for(false, false), "ciężki dłuższy")
	assert_ge(HitStop.duration_for(false, true), HitStop.duration_for(true, false), "krytyk co najmniej jak ciężki")
	HitStop.enabled = false
	player.free()
	foe.free()
	foe2.free()


func test_enemy_hp_ladder_levels_5_to_10() -> void:
	var lv: Array = EnemyCombatant.config().get("levels", [])
	assert_eq(int(lv[0]), 5, "poziomy od 5")
	assert_eq(int(lv[1]), 10, "do 10")
	var want := {5: 300, 6: 600, 7: 1200, 8: 2400, 9: 4800, 10: 9600}
	for l in want:
		assert_eq(int(EnemyDirector.tier_for_level(l)["hp"]), want[l], "HP poziomu %d" % l)
	assert_true(EnemyDirector.tier_for_level(3).is_empty(), "poza zakresem: HP z tabeli")


func test_director_plan_capped_at_12_with_levels_5_to_10() -> void:
	var data := TerrainData.new()
	assert_true(data.load_from_disk(), "dane terenu")
	var d := EnemyDirector.new()
	var safe: Array[Vector3] = [data.poi_world_position(data.find_poi(data.spawn_poi_id))]
	var plan := d.plan_spawns(data, [], safe, 7)
	assert_le(plan.size(), 12, "najwyżej 12 przeciwników łącznie")
	assert_gt(plan.size(), 0)
	var seen := {}
	for r in plan:
		assert_true(int(r["level"]) >= 5 and int(r["level"]) <= 10, "poziom 5-10")
		seen[int(r["level"])] = true
	assert_gt(seen.size(), 1, "różne poziomy")
	d.free()


func test_enemy_spawn_applies_tier_hp_and_level_stamina() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	var e := director.spawn_at(Vector3(0, 0.05, -10), 0.0, WeaponDatabase.SWORD_1H, 11, 5, 2400.0)
	assert_almost_eq(e.max_hp, 2400.0, 1e-3, "HP ze stopnia")
	assert_eq(e.enemy_level, 11)
	assert_almost_eq(e.stamina.max_stamina, StaminaSystem.base_max_for_level(11), 1e-4, "stamina wg poziomu przeciwnika")
	var e2 := director.spawn_at(Vector3(0, 0.05, -14), 0.0, WeaponDatabase.SWORD_1H, 3, 6)
	assert_almost_eq(e2.max_hp, HpScaling.enemy_max_hp(3), 1e-3, "bez override HP z tabeli")
	root.queue_free()
	await tree.process_frame


func test_kill_xp_about_twelve_kills_per_level() -> void:
	for lvl in [1, 5, 9, 20, 30]:
		var e := Node3D.new()
		e.set_script(_enemy_gd())
		e.set("enemy_level", lvl)
		var xp := CharacterProgression.kill_xp(e)
		var kills := CharacterProgression.xp_for_next_level(lvl) / xp
		assert_almost_eq(kills, 12.0, 0.7, "poziom %d: ok. 12 zabójstw na awans" % lvl)
		e.free()


func _enemy_gd() -> GDScript:
	var g := GDScript.new()
	g.source_code = "extends Node3D\nvar enemy_level: int = 1\n"
	g.reload()
	return g


# --- brak poślizgu po uniku (23.12) ----------------------------------------------------

func test_evade_velocity_ends_at_zero_no_slide() -> void:
	for dbl in [false, true]:
		var loco := LocomotionState.new()
		var st := StaminaSystem.new()
		loco.try_trigger_evade(Vector2(-1.0, 0.0), st)
		if dbl:
			_run(loco, 0.40)
			loco.try_trigger_evade(Vector2(-1.0, 0.0), st)
		var guard := 0
		while loco.is_evading() and guard < 200:
			loco.step(DT, Vector2.ZERO, true, 0.0, false)
			guard += 1
		assert_false(loco.is_evading(), "unik się skończył")
		var after := Vector3.ZERO
		for _i in 10:
			after += loco.step(DT, Vector2.ZERO, true, 0.0, false) * DT
		assert_lt(after.length(), 0.01, "po zakończeniu ruchu brak poślizgu (dbl=%s)" % dbl)
		# Tuż przed końcem prędkość już prawie zero.
	var l2 := LocomotionState.new()
	l2.try_trigger_evade(Vector2.ZERO, StaminaSystem.new())
	_run(l2, LocomotionState.DODGE_DURATION - 2.0 * DT)
	var v := l2.step(DT, Vector2.ZERO, true, 0.0, false)
	assert_lt(v.length(), 2.0, "prędkość wygasa do zera razem z animacją")


func _slide_after_evade(body: PlayerController, dir_world: Vector3, press_dodge: Callable) -> Dictionary:
	press_dodge.call()
	var guard := 0
	while not body.locomotion.is_evading() and guard < 5:
		await tree.physics_frame
		guard += 1
	guard = 0
	while body.locomotion.is_evading() and guard < 120:
		await tree.physics_frame
		guard += 1
	var p_end := body.global_position
	for _i in 12:
		await tree.physics_frame
	# Poślizg = ruch dalej W KIERUNKU uniku (ruch własny AI po uniku, np. marsz patrolowy, się nie liczy).
	var moved := body.global_position - p_end
	var slid := maxf(0.0, moved.dot(dir_world.normalized()))
	return {"slid": slid, "moved_evading": guard}


func test_player_no_sliding_after_dodges() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var fl := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	fl.add_child(col)
	root.add_child(fl)
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(p)
	await tree.process_frame
	p.global_position = Vector3(0.0, 0.05, 0.0)
	await tree.physics_frame
	p.stamina.current = p.stamina.max_stamina
	var start := p.global_position
	p.locomotion.try_trigger_evade(Vector2(-1.0, 0.0), p.stamina)
	var r1 := await _slide_after_evade(p, p.global_transform.basis * Vector3.LEFT, func() -> void: pass)
	var dist_dodge := Vector2(p.global_position.x - start.x, p.global_position.z - start.z).length()
	assert_lt(float(r1["slid"]), 0.06, "gracz: brak poślizgu po uniku (%.3f m)" % float(r1["slid"]))
	assert_almost_eq(dist_dodge, LocomotionState.DODGE_SPEED * LocomotionState.DODGE_DURATION, 0.5, "gracz: dystans uniku ~3.4 m (%.2f)" % dist_dodge)
	# Drugi unik od lądowania pierwszego (ładunki odnowione: trzeci unik z rzędu blokuje W1).
	p.stamina.current = p.stamina.max_stamina
	p.locomotion.dodge_charges = LocomotionState.max_dodge_charges()
	p.locomotion.try_trigger_evade(Vector2(1.0, 0.0), p.stamina)
	for _i in 24:
		await tree.physics_frame
	p.locomotion.try_trigger_evade(Vector2(1.0, 0.0), p.stamina)
	var r2 := await _slide_after_evade(p, p.global_transform.basis * Vector3.RIGHT, func() -> void: pass)
	assert_lt(float(r2["slid"]), 0.06, "gracz: brak poślizgu po drugim uniku (%.3f m)" % float(r2["slid"]))
	assert_eq(p.locomotion.dodge_executions, 3, "trzy uniki")
	root.queue_free()
	await tree.process_frame


func test_enemy_no_sliding_after_evade() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var fl := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	fl.add_child(col)
	root.add_child(fl)
	var pl := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(pl)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	director.player = pl
	root.add_child(director)
	await tree.process_frame
	pl.global_position = Vector3(0.0, 0.05, 35.0)
	var e := director.spawn_at(Vector3(0, 0.05, -10), 0.0, WeaponDatabase.SWORD_1H, 5, 3, 300.0)
	await tree.physics_frame
	e.stamina.current = e.stamina.max_stamina
	e.locomotion.try_trigger_evade(Vector2(0.0, 1.0), e.stamina)
	assert_true(e.is_inside_tree(), "przeciwnik w drzewie")
	var r := await _slide_after_evade(e, e.global_transform.basis * Vector3(0, 0, 1), func() -> void: pass)
	assert_true(e.is_inside_tree(), "przeciwnik nadal w drzewie")
	assert_lt(float(r["slid"]), 0.06, "przeciwnik: brak poślizgu po uniku (%.3f m)" % float(r["slid"]))
	root.queue_free()
	await tree.process_frame
