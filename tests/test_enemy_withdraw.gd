extends GutTest

## Kara za cios i wycofanie ludzkich przeciwników (24.12, uwaga I1; behaviour.withdraw i behaviour.footwork, B264):
## 1) RECOVER: po chybieniu dłuższa kara niż po trafieniu, dłuższa przy ciężkiej broni i ciężkim ciosie, bez bloku,
##    uniku, ruchu i ataku; 2) WITHDRAW: zejście z zasięgu gracza po wolnym gruncie, pierścień, powrót z innej strony,
##    różnice klas, kusza po odejściu; 3) limity: zapas ustępowania, brak ucieczki bez końca, walka pod ścianą, nacisk grupy;
## 4) klipy kroków bez poślizgu stóp.

const T := EnemyCombatant.Tactic
const REACH := 2.6


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "WithdrawArena"
	tree.root.add_child(root)
	var floor_body := _box(root, Vector3(0.0, -0.5, 0.0), Vector3(240.0, 1.0, 240.0))
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var pin := AiCombatInput.new()
	player.combat_input = pin
	player.set_process_unhandled_input(false)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.god_mode = true
	director.build(null, player)
	director.nav.exclude_nodes.append(floor_body)
	director._pressure_tick = 1e9
	await _frames(3)
	(player.weapon_controller as MeleeWeaponController).equip_weapon(WeaponDatabase.SWORD_1H)
	return {"root": root, "player": player, "pin": pin, "director": director}


func _box(root: Node3D, pos: Vector3, size: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	b.add_child(col)
	root.add_child(b)
	b.global_position = pos
	return b


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


## Przeciwnik w walce, nieśmiertelny, bez losowych uników i zmiany broni.
func _spawn(a: Dictionary, weapon: StringName, pos: Vector3, seed_value: int = 5) -> EnemyCombatant:
	var p := a["player"] as PlayerController
	var to := p.global_position - pos
	var e := (a["director"] as EnemyDirector).spawn_at(pos, atan2(-to.x, -to.z), weapon, 6, seed_value)
	e.god_mode = true
	e.weapon_switching = false
	e.target = p
	e.awareness = 1.0
	e._since_seen = 0.0
	e._spotted_once = true
	e.last_known_pos = p.global_position
	e._set_brain(EnemyCombatant.Brain.CHASE)
	e._set_tactic(T.APPROACH, 0.0)
	e._evade_cd = 100.0
	return e


func _dist(a: Node3D, b: Node3D) -> float:
	return Vector2(a.global_position.x - b.global_position.x, a.global_position.z - b.global_position.z).length()


func _face(p: PlayerController, e: Node3D) -> void:
	var to := e.global_position - p.global_position
	p.rotation.y = atan2(-to.x, -to.z)


## Prawdziwy zamach przeciwnika; zwraca klatki do RECOVER (-1 = nie doszło).
func _swing(e: EnemyCombatant, limit: int = 180) -> int:
	e._combo_left = 0
	e._attack_cd = 0.0
	(e.weapon_controller as MeleeWeaponController).try_start_light_attack()
	e._begin_swing(&"light")
	for i in limit:
		await tree.physics_frame
		if e.tactic == T.RECOVER:
			return i
	return -1


# --- 1. kara za cios ---------------------------------------------------------------------------------------

func test_recovery_scales_with_weapon_blow_and_outcome() -> void:
	var r := EnemyCombatant.recover_seconds
	for w: StringName in [&"dagger", &"sword_1h", &"sword_2h", &"axe"]:
		var miss: float = r.call(w, false, &"")
		assert_gt(miss, r.call(w, false, &"block"), "%s: chybienie karane mocniej niż cios w blok" % w)
		assert_gt(r.call(w, false, &"block"), r.call(w, false, &"hit"), "%s: cios w blok mocniej niż trafienie" % w)
		assert_gt(r.call(w, true, &""), miss * 1.2, "%s: ciężki cios karany dłużej" % w)
		assert_gt(miss, 0.45, "%s: gracz (zamach 0,25 s) zdąży ukarać chybienie" % w)
	assert_gt(r.call(&"axe", false, &""), r.call(&"sword_2h", false, &""), "topór najdłużej")
	assert_gt(r.call(&"sword_2h", false, &""), r.call(&"sword_1h", false, &""), "miecz 2H dłużej niż 1H")
	assert_gt(r.call(&"sword_1h", false, &""), r.call(&"dagger", false, &""), "sztylet najkrócej")


func test_missed_blow_leaves_enemy_open() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var e := _spawn(a, WeaponDatabase.AXE, Vector3(0.0, 0.05, -1.9))
	p.brief_invulnerability_timer = 5.0  # jak w uniku: cios nie trafia
	assert_gt(float(await _swing(e)), 0.0, "po ciosie zaczyna się kara (RECOVER)")
	assert_true(e.behaviour_history.has(&"recover_miss"), "rozpoznane chybienie (unik celu to nie trafienie)")
	assert_true(e.is_debuffed(), "chybiający jest odsłonięty (is_debuffed)")
	var wc := e.weapon_controller as MeleeWeaponController
	var evades := e.evades_started
	var attacks := e.attacks_started
	var start := e.global_position
	var time := 0.0
	var acted := false
	e._evade_cd = 0.0
	e._guard_cd = 0.0
	_face(p, e)
	while e.tactic == T.RECOVER and time < 3.0:
		pin.begin_frame()
		if time < 0.02:
			pin.tap(&"attack_light")
			e.hits_taken = 0
		await tree.physics_frame
		time += 1.0 / 60.0
		if e.hits_taken > 0:
			break
		acted = acted or wc.is_blocking() or wc.is_swinging() or e.ai.move.length() > 0.05
	assert_false(acted, "w trakcie kary bez bloku, ataku i kroków")
	assert_eq(e.evades_started, evades, "w trakcie kary bez uniku")
	assert_eq(e.attacks_started, attacks, "w trakcie kary bez kolejnego ciosu")
	assert_gt(e.hits_taken, 0, "gracz zdążył ukarać chybienie zwykłym ciosem")
	assert_lt(Vector2(e.global_position.x - start.x, e.global_position.z - start.z).length(), 0.8, "nie ucieka przed karą")
	await _cleanup(a)


func test_hit_recovers_faster_than_miss_in_game() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -1.8))
	await _swing(e)
	var hit := e.last_recover_sec
	assert_true(e.behaviour_history.has(&"recover_hit"), "trafienie rozpoznane")
	await _cleanup(a)
	a = await _arena()
	p = a["player"] as PlayerController
	e = _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -1.8))
	p.global_position = Vector3(0.0, 0.05, 30.0)  # poza zasięgiem w chwili ciosu
	e._since_seen = 0.0
	(e.weapon_controller as MeleeWeaponController).try_start_light_attack()
	e._begin_swing(&"light")
	for _i in 120:
		await tree.physics_frame
		if e.recoveries > 0:
			break
	assert_true(e.behaviour_history.has(&"recover_miss"), "cios w powietrze to chybienie")
	assert_gt(e.last_recover_sec, hit * 2.0, "kara po chybieniu dłuższa (%.2f / %.2f s)" % [e.last_recover_sec, hit])
	await _cleanup(a)


## Wypuszczonego ciosu nie da się przerwać unikiem (inaczej kara byłaby do ominięcia).
func test_released_swing_is_committed() -> void:
	var saved: Dictionary = (EnemyCombatant.config()["evasion"] as Dictionary).duplicate(true)
	EnemyCombatant.config()["evasion"]["dodge_chance"] = 1.0
	var a := await _arena()
	var pin := a["pin"] as AiCombatInput
	var e := _spawn(a, WeaponDatabase.AXE, Vector3(0.0, 0.05, -2.0))
	e._evade_cd = 0.0
	(e.weapon_controller as MeleeWeaponController).try_start_light_attack()
	e._begin_swing(&"light")
	pin.begin_frame()
	pin.tap(&"attack_light")
	for _i in 12:
		await tree.physics_frame
		pin.begin_frame()
	assert_eq(e.evades_started, 0, "zamach gracza nie wywołuje uniku w trakcie własnego ciosu")
	await _cleanup(a)
	EnemyCombatant.config()["evasion"] = saved


# --- 2. wycofanie ------------------------------------------------------------------------------------------

func test_withdraws_out_of_reach_facing_player() -> void:
	for w: StringName in [WeaponDatabase.SWORD_1H, WeaponDatabase.DAGGER, WeaponDatabase.AXE]:
		var a := await _arena()
		var p := a["player"] as PlayerController
		var e := _spawn(a, w, Vector3(0.0, 0.05, -1.6))
		await _frames(2)
		e._begin_withdraw()
		assert_eq(e.tactic, T.WITHDRAW, "%s: wycofanie" % w)
		var frames := 0
		var facing := 0
		var steps := 0
		while e.tactic == T.WITHDRAW and frames < 180:
			await tree.physics_frame
			frames += 1
			var to := (p.global_position - e.global_position) * Vector3(1.0, 0.0, 1.0)
			facing += 1 if (-e.global_transform.basis.z).dot(to.normalized()) > 0.8 else 0
			steps += 1 if String(e.body_animator.get_locomotion_style(&"run")).begins_with("step_back") else 0
		assert_gt(_dist(e, p), REACH, "%s: poza zasięgiem broni gracza (%.2f m)" % [w, _dist(e, p)])
		assert_lt(_dist(e, p), 4.6, "%s: tuż poza zasięgiem, nie daleko" % w)
		assert_lt(float(frames) / 60.0, 1.3, "%s: szybko (%.2f s)" % [w, frames / 60.0])
		assert_gt(float(facing), frames * 0.9, "%s: twarzą do gracza" % w)
		assert_gt(float(steps), frames * 0.8, "%s: klip kroków w tył" % w)
		assert_eq(e.action_counts.get(&"withdraw_run", 0), 0, "%s: bez biegu, gdy gracz stoi" % w)
		await _cleanup(a)


## Gdy nie atakuje (przerwa, brak żetonu), trzyma się pierścienia poza zasięgiem i krąży.
func test_waits_on_ring_outside_reach_without_slot() -> void:
	var tc := EnemyCombatant.config()["behaviour"]["tactics"] as Dictionary
	var saved: Variant = tc["max_attackers"]
	tc["max_attackers"] = 0
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -1.7))
	await _frames(90)
	var inside := 0
	var angles := 0.0
	var prev := atan2(e.global_position.x, e.global_position.z)
	for _i in 480:
		await tree.physics_frame
		inside += 1 if _dist(e, p) < 2.45 else 0
		var ang := atan2(e.global_position.x, e.global_position.z)
		angles += absf(wrapf(ang - prev, -PI, PI))
		prev = ang
	assert_lt(float(inside), 480 * 0.05, "czekający nie stoi w zasięgu gracza (%d/480 klatek)" % inside)
	assert_gt(rad_to_deg(angles), 60.0, "krąży wokół gracza (%.0f°)" % rad_to_deg(angles))
	assert_eq(e.attacks_started, 0, "bez żetonu nie atakuje")
	tc["max_attackers"] = saved
	await _cleanup(a)


func test_returns_for_next_attack_from_new_angle() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := _spawn(a, WeaponDatabase.DAGGER, Vector3(0.0, 0.05, -2.0))
	var angles: Array[float] = []
	var last := 0
	for _i in 1500:
		_face(p, e)
		await tree.physics_frame
		if e.withdrawals > last:
			last = e.withdrawals
			angles.append(NAN)  # nowa runda
		if e.attacks_started > 0 and e._since_strike < 0.02:
			angles.append(rad_to_deg(atan2(e.global_position.x, e.global_position.z)))
	var diffs: Array[float] = []
	var prev := NAN
	var fresh := false
	for x in angles:
		if is_nan(x):
			fresh = true
			continue
		if not is_nan(prev) and fresh:
			diffs.append(absf(wrapf(x - prev, -180.0, 180.0)))
		prev = x
		fresh = false
	var sum := 0.0
	for x in diffs:
		sum += x
	assert_gt(float(diffs.size()), 3.0, "kilka rund cios, odejście, powrót (%d)" % diffs.size())
	assert_gt(sum / maxf(diffs.size(), 1.0), 20.0, "powrót z innej strony (średnio %.0f°)" % (sum / maxf(diffs.size(), 1.0)))
	await _cleanup(a)


func test_picks_free_ground_not_wall_edge_or_ally() -> void:
	var a := await _arena()
	var root := a["root"] as Node3D
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -2.0))
	e.set_physics_process(false)
	await _frames(2)
	assert_true(e._free_ground(Vector3.FORWARD, 1.6), "pusto za plecami: wolne")
	var wall := _box(root, Vector3(0.0, 1.5, -3.2), Vector3(1.6, 3.0, 0.4))
	await _frames(2)
	assert_false(e._free_ground(Vector3.FORWARD, 1.6), "ściana: zajęte")
	var dir := e._withdraw_dir(Vector3.FORWARD, 1.0)
	assert_ne(dir, Vector3.ZERO, "obok ściany jest droga")
	assert_true(e._free_ground(dir, 1.6), "wybrany kierunek jest wolny")
	wall.queue_free()
	# Krawędź: podłoga areny kończy się na z = -120.
	e.global_position = Vector3(0.0, 0.05, -119.0)
	await _frames(2)
	assert_false(e._free_ground(Vector3.FORWARD, 1.6), "przepaść: zajęte")
	# Sojusznik za plecami: schodzi obok niego.
	e.global_position = Vector3(0.0, 0.05, -2.0)
	var ally := _spawn(a, WeaponDatabase.AXE, Vector3(0.0, 0.05, -3.6), 9)
	ally.set_physics_process(false)
	await _frames(2)
	e._wd_dir = Vector3.ZERO
	dir = e._withdraw_dir(Vector3.FORWARD, 1.0)
	assert_lt(dir.dot(Vector3.FORWARD), 0.95, "omija sojusznika")
	await _cleanup(a)


func test_no_withdrawal_from_crossbow_player() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	(p.weapon_controller as MeleeWeaponController).equip_weapon(WeaponDatabase.CROSSBOW)
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -1.7))
	assert_eq(e.threat_reach(), 0.0, "przed kuszą odległość nie chroni")
	e._begin_withdraw()
	assert_ne(e.tactic, T.WITHDRAW, "nie wycofuje się przed kusznikiem")
	await _cleanup(a)


func test_kinds_differ_and_bandit_draws_crossbow_after_withdrawal() -> void:
	var a := await _arena()
	var e := _spawn(a, WeaponDatabase.DAGGER, Vector3(0.0, 0.05, -5.0))
	var rogue := [e._kind_f("step_speed", 0.0), e._kind_f("ground", 0.0), e._kind_f("dash_chance", 0.0)]
	e.weapon_id = WeaponDatabase.AXE
	var thug := [e._kind_f("step_speed", 0.0), e._kind_f("ground", 0.0), e._kind_f("dash_chance", 0.0)]
	e.weapon_id = WeaponDatabase.SWORD_1H
	var bandit := [e._kind_f("step_speed", 0.0), e._kind_f("ground", 0.0), e._kind_f("dash_chance", 0.0)]
	for i in 3:
		assert_gt(rogue[i], bandit[i], "łotr ustępuje szybciej i dalej niż bandyta (%d)" % i)
		assert_gt(bandit[i], thug[i], "zbir ustępuje najwolniej (%d)" % i)
	e.weapon_switching = true
	e._mode_t = 100.0
	e.global_position = Vector3(0.0, 0.0, -8.0)
	await _frames(20)  # po przestawieniu musi stanąć na ziemi
	var wc := e.weapon_controller as MeleeWeaponController
	assert_eq(e._wanted_weapon(wc), &"", "7,5 m bez wycofania: zostaje przy mieczu")
	e._wd_recent = 1.0
	assert_eq(e._wanted_weapon(wc), WeaponDatabase.CROSSBOW, "po wycofaniu z 7,5 m sięga po kuszę")
	await _cleanup(a)


# --- 3. limity ---------------------------------------------------------------------------------------------

## Gracz idzie za wrogiem bez przerwy i nie bije: wróg oddaje najwyżej zapas metrów i wraca do walki.
func test_pressed_enemy_does_not_flee_forever() -> void:
	for w: StringName in [WeaponDatabase.SWORD_1H, WeaponDatabase.DAGGER, WeaponDatabase.AXE]:
		var a := await _arena()
		var p := a["player"] as PlayerController
		var pin := a["pin"] as AiCombatInput
		var e := _spawn(a, w, Vector3(0.0, 0.05, -2.2))
		var quiet := 0.0
		var quiet_max := 0.0
		var ran := 0.0
		var ran_max := 0.0
		var attacks := 0
		for _i in 1200:
			pin.begin_frame()
			_face(p, e)
			pin.move = Vector2(0.0, -1.0) if _dist(e, p) > 1.5 else Vector2.ZERO
			await tree.physics_frame
			quiet += 1.0 / 60.0
			ran = ran + 1.0 / 60.0 if e.withdraw_mode == &"run" else 0.0
			ran_max = maxf(ran_max, ran)
			if e.attacks_started > attacks or (e.weapon_controller as MeleeWeaponController).is_blocking():
				attacks = e.attacks_started
				quiet = 0.0
			quiet_max = maxf(quiet_max, quiet)
		assert_lt(quiet_max, 6.0, "%s: najdłużej bez ciosu i bloku %.1f s" % [w, quiet_max])
		assert_lt(ran_max, 1.7, "%s: bieg od gracza najwyżej chwilę (%.1f s)" % [w, ran_max])
		assert_gt(float(attacks), 4.0, "%s: ścigany nadal walczy (%d ataków w 20 s)" % [w, attacks])
		if w == WeaponDatabase.AXE:
			assert_eq(e.action_counts.get(&"withdraw_run", 0), 0, "zbir nie ucieka biegiem")
		await _cleanup(a)


func test_cornered_enemy_fights_back() -> void:
	var a := await _arena()
	var root := a["root"] as Node3D
	_box(root, Vector3(0.0, 1.5, -2.9), Vector3(5.0, 3.0, 0.4))
	_box(root, Vector3(1.4, 1.5, -1.2), Vector3(0.4, 3.0, 4.0))
	_box(root, Vector3(-1.4, 1.5, -1.2), Vector3(0.4, 3.0, 4.0))
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -2.1))
	await _frames(3)
	e._begin_withdraw()
	var fought := -1
	for i in 120:
		await tree.physics_frame
		if (e.weapon_controller as MeleeWeaponController).is_swinging() or (e.weapon_controller as MeleeWeaponController).is_blocking():
			fought = i
			break
	assert_true(e.behaviour_history.has(&"stand_cornered"), "rozpoznaje, że nie ma dokąd odejść")
	assert_gt(float(fought), -1.0, "pod ścianą atakuje albo blokuje")
	assert_gt(e.global_position.z, -2.8, "nie przechodzi przez ścianę")
	await _cleanup(a)


func test_streak_escape_breaks_stunlock() -> void:
	var kinds := EnemyCombatant.config()["behaviour"]["withdraw"]["kinds"] as Dictionary
	var saved: Variant = kinds["bandit"]["streak_escape_chance"]
	kinds["bandit"]["streak_escape_chance"] = 1.0
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -1.6))
	for i in 300:
		pin.begin_frame()
		_face(p, e)
		if i % 34 == 0:
			pin.tap(&"attack_light")
		await tree.physics_frame
		if e.behaviour_history.has(&"escape_dash") or e.behaviour_history.has(&"escape_guard"):
			break
	assert_true(e.behaviour_history.has(&"escape_dash") or e.behaviour_history.has(&"escape_guard"), "wyrywa się z serii ciosów")
	assert_lt(float(e.hits_taken), 7.0, "po kilku trafieniach, nie dopiero po śmierci (%d)" % e.hits_taken)
	kinds["bandit"]["streak_escape_chance"] = saved
	await _cleanup(a)


func test_group_keeps_pressure() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var es: Array[EnemyCombatant] = []
	var weapons: Array[StringName] = [WeaponDatabase.SWORD_1H, WeaponDatabase.DAGGER, WeaponDatabase.AXE, WeaponDatabase.SWORD_1H]
	for i in 4:
		var ang := float(i) * TAU / 4.0
		es.append(_spawn(a, weapons[i], Vector3(sin(ang) * 4.0, 0.05, cos(ang) * 4.0), 30 + i))
	var limit := int(EnemyCombatant.bcfg("tactics").get("max_attackers", 2))
	var quiet := 0.0
	var quiet_max := 0.0
	var count := 0
	var holders_max := 0
	for _i in 1500:
		_face(p, es[0])
		await tree.physics_frame
		var now := 0
		var holders := 0
		for e in es:
			now += e.attacks_started
			holders += 1 if e.holds_attack_slot() else 0
		holders_max = maxi(holders_max, holders)
		quiet = 0.0 if now > count else quiet + 1.0 / 60.0
		count = now
		quiet_max = maxf(quiet_max, quiet)
	assert_le(holders_max, limit, "limit nacierających zachowany")
	assert_gt(float(count), 15.0, "grupa atakuje mimo wycofań (%d ciosów w 25 s)" % count)
	assert_lt(quiet_max, 5.0, "gracz ma stale na co reagować (cisza najwyżej %.1f s)" % quiet_max)
	await _cleanup(a)


func test_low_hp_fear_and_flight_are_limited() -> void:
	var per := EnemyPersonality.new()
	var rng := RandomNumberGenerator.new()
	per.courage = 0.1
	var cfg := EnemyCombatant.bcfg("condition")
	assert_true(per.check_low_hp_fear(0.05, cfg, rng), "pierwszy strach z niskiego HP")
	per.fear_time = 0.0
	assert_false(per.check_low_hp_fear(0.05, cfg, rng), "drugi raz już nie ucieka bez końca")
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var e := _spawn(a, WeaponDatabase.SWORD_1H, Vector3(0.0, 0.05, -2.0))
	e.personality.fear_time = 60.0
	var fled := 0.0
	for _i in 900:
		pin.begin_frame()
		_face(p, e)
		pin.move = Vector2(0.0, -1.0) if _dist(e, p) > 1.8 else Vector2.ZERO
		var before := e.global_position
		await tree.physics_frame
		if e.tactic == T.FLEE:
			fled += before.distance_to(e.global_position)
		elif e.brain == EnemyCombatant.Brain.CHASE and fled > 5.0:
			break
	assert_lt(fled, float(cfg["flee_max_travel"]) + 2.0, "ucieczka w strachu ma limit drogi (%.0f m)" % fled)
	assert_ne(e.tactic, T.FLEE, "po limicie staje do walki")
	await _cleanup(a)


# --- 4. klipy kroków ---------------------------------------------------------------------------------------

func test_footwork_feet_do_not_slide() -> void:
	var a := await _arena()
	var e := _spawn(a, WeaponDatabase.AXE, Vector3(0.0, 0.05, -4.0))
	e.set_physics_process(false)
	var an := e.body_animator
	var cfg := EnemyCombatant.bcfg("footwork")
	for w: String in ["dagger", "sword_1h", "sword_2h", "axe", "crossbow"]:
		for key in EnemyFootwork.KEYS:
			var clip := an.resolve_behaviour_clip(key, StringName(w))
			assert_eq(clip, EnemyFootwork.clip_name(w, key), "%s@%s ma klip" % [key, w])
			var anim := an.anim_player.get_animation(clip)
			assert_eq(anim.loop_mode, Animation.LOOP_LINEAR, "%s: pętla" % clip)
			var want := EnemyFootwork.speed_of(key, cfg)
			assert_almost_eq(float(an.get_behaviour_meta(clip).get("speed", 0.0)), want, 0.001, "%s: tempo w meta" % clip)
			var move := EnemyFootwork._skeleton_dir(key)
			var duty := float((EnemyFootwork._dir_cfg(key, cfg)).get("duty", 0.5))
			var lead := 0.0 if move.x >= 0.0 else 0.5
			for leg: String in EnemyFootwork.LEGS:
				var off := lead + (0.0 if leg == "Left" else 0.5)
				var t0 := fposmod(0.1 * duty - off, 1.0) * anim.length
				var span := 0.75 * duty * anim.length
				var p0 := _ankle(an.skeleton, anim, leg, t0)
				var p1 := _ankle(an.skeleton, anim, leg, fposmod(t0 + span, anim.length))
				var v := (p1 - p0) / span
				var slide := (Vector3(v.x, 0.0, v.z) + move * want).length()
				assert_lt(slide, 0.25, "%s %s: poślizg w podporze %.2f m/s przy %.1f m/s" % [clip, leg, slide, want])
				assert_lt(absf(p1.y - p0.y), 0.03, "%s %s: stopa w podporze na ziemi" % [clip, leg])
	await _cleanup(a)


func _ankle(sk: Skeleton3D, anim: Animation, leg: String, t: float) -> Vector3:
	var pose: Array[Transform3D] = []
	for i in sk.get_bone_count():
		pose.append(sk.get_bone_rest(i))
	for tr in anim.get_track_count():
		var b := sk.find_bone(String(anim.track_get_path(tr).get_subname(0)))
		if anim.track_get_type(tr) == Animation.TYPE_ROTATION_3D:
			pose[b].basis = Basis(anim.rotation_track_interpolate(tr, t))
		elif anim.track_get_type(tr) == Animation.TYPE_POSITION_3D:
			pose[b].origin = anim.position_track_interpolate(tr, t)
	return EnemyFootwork._global(sk, pose, sk.find_bone(leg + "Foot")).origin


## Tempo animacji nadąża za prawdziwą prędkością kroku każdej klasy (mieści się w gait_scale_limits).
func test_class_speeds_fit_clip_tempo() -> void:
	var lim: Array = EnemyCombatant.bcfg("animation")["gait_scale_limits"]
	var fw := EnemyCombatant.bcfg("footwork")
	var kinds: Dictionary = EnemyCombatant.bcfg("withdraw")["kinds"]
	for k: String in kinds:
		var back := float(kinds[k]["step_speed"]) / EnemyFootwork.speed_of(&"step_back", fw)
		var side := float(kinds[k]["strafe_speed"]) / EnemyFootwork.speed_of(&"step_left", fw)
		for r: float in [back, side]:
			assert_true(r >= float(lim[0]) and r <= float(lim[1]), "%s: tempo klipu %.2f bez ślizgania stóp" % [k, r])
