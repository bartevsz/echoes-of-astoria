extends GutTest

## System zachowań przeciwników (22.12): percepcja i patrol (patrol → zauważenie → sprawdzanie → wykrycie),
## szukanie i powrót, krążenie w średnim dystansie i limit natarć, atak z wyskoku i szarża (odległości,
## obrażenia przez take_hit, stamina), zmyłka bez obrażeń, okazja po bloku, równowaga
## (zachwianie, przyklęk, powalenie, wstawanie), zmęczenie / strach / wściekłość, warianty bezczynności bez
## powtórek, priorytety przejść (śmierć przerywa wszystko), płynność przejść (bez skoków pozy), kierowanie
## głowy, przemieszczenie z root_travel, przeskok przez niską przeszkodę, śmierć wg kierunku ciosu.
## Klipy z anim_map.json (behaviour_clips); gdy agent klipów jeszcze nie dostarczył klucza, test podstawia
## istniejący klip rigu (tylko w słowniku tej instancji animatora), żeby sprawdzić logikę i kontrakt.


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


## Arena: płaska podłoga, gracz w (0, 0, 0) patrzący w -Z (wejście z AiCombatInput), reżyser bez presji.
func _arena(director_ticks: bool = true) -> Dictionary:
	var root := Node3D.new()
	root.name = "BehaviourArena"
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
	var pin := AiCombatInput.new()
	player.combat_input = pin
	player.set_process_unhandled_input(false)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	director.build(null, player)
	director.nav.exclude_nodes.append(floor_body)
	director._pressure_tick = 1e9  # bez presji: przeciwnik nie dostaje podpowiedzi, gdzie jest gracz
	if not director_ticks:
		director.set_physics_process(false)
	return {"root": root, "player": player, "director": director, "pin": pin, "floor": floor_body}


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


## Nadpisanie fragmentu behaviour.<section> na czas testu; zwraca kopię do przywrócenia.
func _override(section: String, values: Dictionary) -> Dictionary:
	var b: Dictionary = EnemyCombatant.config()["behaviour"]
	var saved: Dictionary = (b.get(section, {}) as Dictionary).duplicate(true)
	var cur: Dictionary = saved.duplicate(true)
	for k: String in values:
		cur[k] = values[k]
	b[section] = cur
	return saved


func _restore(section: String, saved: Dictionary) -> void:
	EnemyCombatant.config()["behaviour"][section] = saved


## Klip zastępczy dla klucza, którego agent klipów jeszcze nie dostarczył (prawdziwy klip ma pierwszeństwo).
func _fixture(e: EnemyCombatant, key: String, clip: String, meta: Dictionary = {}) -> String:
	var an := e.body_animator
	if an.has_behaviour(StringName(key), e.weapon_id):
		return an.resolve_behaviour_clip(StringName(key), e.weapon_id)
	var am := an.anim_map
	if not am.has("behaviour_clips"):
		am["behaviour_clips"] = {}
	if not am.has("behaviour_meta"):
		am["behaviour_meta"] = {}
	(am["behaviour_clips"] as Dictionary)[key] = [clip]
	var m := meta.duplicate(true)
	var length := an.anim_player.get_animation(clip).length if an.has_clip(clip) else 1.0
	if m.has("hit_frac"):
		m["events"] = {"hit": length * float(m["hit_frac"])}
		m.erase("hit_frac")
	(am["behaviour_meta"] as Dictionary)[clip] = m
	an._hit_window_cache.erase(clip)
	return clip


## Przeciwnik od razu w walce z graczem (bez łańcucha wykrycia).
func _engage(e: EnemyCombatant, p: PlayerController) -> void:
	e.target = p
	e.awareness = 1.0
	e._since_seen = 0.0
	e._spotted_once = true
	e.last_known_pos = p.global_position
	e._set_brain(EnemyCombatant.Brain.CHASE)
	e._set_tactic(EnemyCombatant.Tactic.APPROACH, 0.0)


func _idx(hist: Array[StringName], key: StringName, from: int = 0) -> int:
	for i in range(from, hist.size()):
		if hist[i] == key:
			return i
	return -1


# --- percepcja, patrol, podejrzenie, wykrycie ----------------------------------------------------------

func test_perception_fov_and_noise() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var d := a["director"] as EnemyDirector
	# Plecami do gracza, 13 m: gracz stoi cicho — nie wykrywa (bez widzenia za plecami, poza „obecnością”).
	var e := d.spawn_at(Vector3(0.0, 0.05, -13.0), 0.0, WeaponDatabase.SWORD_1H)
	e.patrol_points = PackedVector3Array()
	e._set_brain(EnemyCombatant.Brain.IDLE)
	await _frames(120)
	assert_true(e.is_calm(), "cichy gracz za plecami w 13 m: przeciwnik spokojny (stan %d)" % e.brain)
	assert_lt(e.awareness, 0.28, "świadomość poniżej progu podejrzenia (%.2f)" % e.awareness)
	# Bieg gracza (hałas) w miejscu, przodem do ściany niewidzialnej — przeciwnik słyszy i reaguje.
	var heard := false
	for _i in 90:
		pin.begin_frame()
		pin.move = Vector2(1.0, 0.0)  # bieg w bok, dystans prawie stały
		await tree.physics_frame
		if e.brain == EnemyCombatant.Brain.INVESTIGATE or e.brain == EnemyCombatant.Brain.CHASE:
			heard = true
			break
	pin.move = Vector2.ZERO
	assert_true(heard, "hałas biegu słychać w 13 m: podejrzenie albo wykrycie")
	await _cleanup(a)


func test_patrol_notice_investigate_spot_chain() -> void:
	var saved := _override("spot", {"combat_enter_chance": 1.0, "draw_chance": 0.0, "call_chance": 0.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -12.0), 0.0, WeaponDatabase.SWORD_1H)
	# Trasa patrolu dalej od gracza (gracz za plecami, przeciwnik idzie w -Z).
	e.patrol_points = PackedVector3Array([Vector3(0.0, 0.0, -20.0), Vector3(4.0, 0.0, -24.0)])
	e.patrol_index = 0
	e._set_brain(EnemyCombatant.Brain.PATROL)
	e._set_phase(&"walk", 60.0)
	var walked_style := false
	for _i in 60:
		await tree.physics_frame
		if e.body_animator.get_locomotion_style(&"walk") == &"walk_patrol":
			walked_style = true
	assert_eq(e.brain, EnemyCombatant.Brain.PATROL, "patroluje (nie widzi gracza za plecami)")
	assert_true(walked_style, "styl chodu patrolowego (walk_patrol)")
	assert_gt(e.global_position.distance_to(Vector3(0.0, 0.05, -12.0)), 0.4, "przeszedł kawałek trasy (spokojnym krokiem)")
	# Krótki hałas: bieg gracza za plecami przeciwnika.
	var states: Array[int] = []
	for i in 300:
		pin.begin_frame()
		pin.move = Vector2(1.0, 0.0) if i < 30 else Vector2.ZERO
		await tree.physics_frame
		if states.is_empty() or states[-1] != e.brain:
			states.append(e.brain)
		if e.brain == EnemyCombatant.Brain.CHASE and e.tactic != EnemyCombatant.Tactic.SPOT:
			break
	var h := e.behaviour_history
	var i_notice := _idx(h, &"notice")
	var i_spot := _idx(h, &"spot_enemy", maxi(i_notice, 0))
	var i_enter := _idx(h, &"combat_enter", maxi(i_spot, 0))
	assert_true(states.has(EnemyCombatant.Brain.INVESTIGATE), "stan podejrzenia (INVESTIGATE): %s" % [states])
	assert_ge(i_notice, 0, "zauważenie (notice): %s" % [h])
	assert_gt(i_spot, i_notice, "potem wykrycie (spot_enemy)")
	assert_gt(i_enter, i_spot, "potem wejście w postawę (combat_enter)")
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "walczy")
	await _cleanup(a)
	_restore("spot", saved)


func test_search_lost_target_and_return_to_patrol() -> void:
	var saved := _override("search", {"spots": [1, 1], "look_sec": [0.4, 0.5], "track_chance": 1.0, "lost_after_sec": 8.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -8.0), PI, WeaponDatabase.AXE)
	var home := e.home_pos
	e.patrol_points = PackedVector3Array([home, home + Vector3(3.0, 0.0, 0.0)])
	_engage(e, p)
	await _frames(20)
	p.global_position = Vector3(95.0, 0.05, 40.0)  # poza smyczą i słuchem
	var saw_search := false
	# Czekanie na warunek; sam przebieg trwa ok. 1150 klatek, a długość klipów (klatki procesu) waha się pod
	# obciążeniem — 1500 było za ciasne i test kończył się jeszcze w drodze powrotnej (brain = RETURN).
	for _i in 3600:
		await tree.physics_frame
		saw_search = saw_search or e.brain == EnemyCombatant.Brain.SEARCH
		if saw_search and e.is_calm() and e.brain != EnemyCombatant.Brain.RETURN:
			break
	var h := e.behaviour_history
	assert_true(saw_search, "po zgubieniu celu szuka")
	assert_ge(_idx(h, &"track_ground"), 0, "ogląda ślady (track_ground): %s" % [h])
	assert_ge(_idx(h, &"search_look"), 0, "rozgląda się w miejscach szukania (search_look)")
	assert_gt(_idx(h, &"lost_target"), _idx(h, &"track_ground"), "frustracja po zgubieniu (lost_target)")
	assert_gt(_idx(h, &"return_patrol"), _idx(h, &"lost_target"), "powrót na patrol (return_patrol)")
	if e.body_animator.has_behaviour(&"combat_exit", e.weapon_id):
		assert_gt(_idx(h, &"combat_exit"), _idx(h, &"return_patrol"), "po walce opuszcza broń (combat_exit) przed powrotem")
	assert_eq(e.brain, EnemyCombatant.Brain.PATROL, "wrócił do patrolu")
	await _cleanup(a)
	_restore("search", saved)


func test_spotter_calls_allies() -> void:
	var saved := _override("spot", {"call_chance": 1.0, "combat_enter_chance": 0.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var spotter := d.spawn_at(Vector3(0.0, 0.05, -14.0), PI, WeaponDatabase.SWORD_1H)
	var ally := d.spawn_at(Vector3(18.0, 0.05, -26.0), 0.0, WeaponDatabase.AXE)  # daleko, plecami
	ally.patrol_points = PackedVector3Array()
	ally._set_brain(EnemyCombatant.Brain.IDLE)
	for _i in 120:
		await tree.physics_frame
		if spotter.brain == EnemyCombatant.Brain.CHASE:
			break
	await _frames(3)
	assert_eq(spotter.brain, EnemyCombatant.Brain.CHASE, "wykrył gracza")
	assert_true(spotter.behaviour_history.has(&"call_allies") or spotter.behaviour_history.has(&"point"), "wezwał / wskazał sojusznikom")
	assert_true(ally.brain == EnemyCombatant.Brain.INVESTIGATE or ally.brain == EnemyCombatant.Brain.CHASE, "sojusznik rusza sprawdzić (stan %d)" % ally.brain)
	assert_gt(ally.awareness, 0.5, "sojusznik czujny")
	await _cleanup(a)
	_restore("spot", saved)


# --- taktyka walki -------------------------------------------------------------------------------------

func test_circling_at_range_when_attack_slots_taken() -> void:
	var saved := _override("tactics", {"max_attackers": 0, "taunt_chance": 0.0, "wait_chance": 0.0, "charge_chance": 0.0, "jump_chance": 0.0, "cautious_chance": 0.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -4.0), PI, WeaponDatabase.SWORD_1H)
	_engage(e, p)
	e._evade_cd = 100.0
	var circling := 0
	var strafe_style := 0
	var facing_ok := 0
	var dmin := INF
	var dmax := 0.0
	var a0 := atan2(e.global_position.x, e.global_position.z)
	var swept := 0.0
	var prev := a0
	for _i in 240:
		await tree.physics_frame
		if e.tactic == EnemyCombatant.Tactic.CIRCLE:
			circling += 1
		var st := e.body_animator.get_locomotion_style(&"walk")
		# Od 24.12 (I1) kroki bojowe mają własne klipy step_left/right (EnemyFootwork) zamiast wolnych strafe_*.
		if st == &"step_left" or st == &"step_right" or st == &"strafe_left" or st == &"strafe_right":
			strafe_style += 1
		var to := p.global_position - e.global_position
		to.y = 0.0
		var dist := to.length()
		dmin = minf(dmin, dist)
		dmax = maxf(dmax, dist)
		if (-e.global_transform.basis.z).dot(to.normalized()) > 0.8:
			facing_ok += 1
		var ang := atan2(e.global_position.x, e.global_position.z)
		swept += absf(wrapf(ang - prev, -PI, PI))
		prev = ang
	assert_gt(circling, 150, "krąży zamiast nacierać (%d/240 klatek)" % circling)
	assert_gt(strafe_style, 100, "chód bokiem (strafe_left/right) w trakcie krążenia (%d)" % strafe_style)
	assert_gt(facing_ok, 200, "twarzą do celu podczas krążenia (%d/240)" % facing_ok)
	assert_gt(dmin, 2.3, "trzyma dystans (min %.2f m)" % dmin)
	assert_lt(dmax, 6.5, "nie odchodzi daleko (max %.2f m)" % dmax)
	assert_gt(rad_to_deg(swept), 25.0, "obchodzi cel po okręgu (%.0f°)" % rad_to_deg(swept))
	assert_eq(e.attacks_started, 0, "bez żetonu natarcia nie atakuje")
	await _cleanup(a)
	_restore("tactics", saved)


func test_attack_slots_limit_simultaneous_attackers() -> void:
	var saved := _override("tactics", {"max_attackers": 1})
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["director"] as EnemyDirector
	var es: Array[EnemyCombatant] = []
	for i in 3:
		var ang := float(i) * TAU / 3.0
		var e := d.spawn_at(Vector3(sin(ang) * 4.0, 0.05, cos(ang) * 4.0), ang + PI, WeaponDatabase.SWORD_1H)
		_engage(e, p)
		es.append(e)
	var max_holders := 0
	var others_waiting := 0
	for _i in 300:
		await tree.physics_frame
		var holders := 0
		for e in es:
			if e.holds_attack_slot():
				holders += 1
			elif e.tactic == EnemyCombatant.Tactic.CIRCLE or e.tactic == EnemyCombatant.Tactic.WAIT or e.tactic == EnemyCombatant.Tactic.TAUNT:
				others_waiting += 1
		max_holders = maxi(max_holders, holders)
	assert_le(max_holders, 1, "naraz naciera najwyżej max_attackers")
	assert_gt(others_waiting, 100, "pozostali krążą / wyczekują / prowokują")
	await _cleanup(a)
	_restore("tactics", saved)


func test_jump_attack_trigger_distance_damage_and_stamina() -> void:
	var saved := _override("tactics", {"jump_chance": 1.0, "charge_chance": 0.0, "cautious_chance": 0.0, "jump_range": [3.0, 4.2]})
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -6.0), PI, WeaponDatabase.SWORD_1H)
	_fixture(e, "attack_jump", "Punch_Jab", {"hit_frac": 0.55})
	e.personality.aggression = 1.0
	e._jump_cd = 0.0
	e._evade_cd = 100.0
	_engage(e, p)
	# Lambda w GDScript łapie zmienne lokalne przez wartość — stan w słowniku (referencja).
	var st := {"dist": -1.0, "stam": 0.0}
	var max_y := 0.0
	e.behaviour_started.connect(func(k: StringName) -> void:
		if k == &"attack_jump" and float(st["dist"]) < 0.0:
			st["dist"] = e.global_position.distance_to(p.global_position)
			st["stam"] = e.stamina.current + EnemyCombatant.action_cost("attack_jump"))
	var stam_after := -1.0
	var start_dist := -1.0
	for _i in 180:
		await tree.physics_frame
		start_dist = float(st["dist"])
		if start_dist >= 0.0:
			max_y = maxf(max_y, e.global_position.y)
			if stam_after < 0.0:
				stam_after = e.stamina.current
		if not taken.is_empty() and start_dist >= 0.0:
			break
	assert_ge(start_dist, 2.9, "skok dopiero od 3 m (%.2f)" % start_dist)
	assert_le(start_dist, 4.3, "skok najdalej z 4,2 m (%.2f)" % start_dist)
	assert_gt(max_y, 0.25, "wybicie w górę (%.2f m)" % max_y)
	assert_false(taken.is_empty(), "atak z wyskoku trafił gracza przez take_hit")
	assert_almost_eq(float(st["stam"]) - stam_after, EnemyCombatant.action_cost("attack_jump"), 0.6, "koszt staminy skoku + ciosu")
	await _cleanup(a)
	_restore("tactics", saved)


func test_charge_trigger_distance_damage_and_stamina() -> void:
	var saved := _override("tactics", {"jump_chance": 0.0, "charge_chance": 1.0, "cautious_chance": 0.0, "charge_range": [6.0, 10.0]})
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -14.0), PI, WeaponDatabase.AXE)
	_fixture(e, "attack_charge", "Punch_Cross", {"hit_frac": 0.5, "root_travel": 1.5})
	e._charge_cd = 0.0
	e.personality.aggression = 1.0
	e._evade_cd = 100.0
	_engage(e, p)
	var st := {"dist": -1.0, "stam": 0.0}
	e.behaviour_started.connect(func(k: StringName) -> void:
		if k == &"charge_windup" and float(st["dist"]) < 0.0:
			st["dist"] = e.global_position.distance_to(p.global_position)
			st["stam"] = e.stamina.current + EnemyCombatant.action_cost("charge_windup"))
	var seq_ok := false
	# Suma spadków staminy klatka po klatce (regeneracja między przygotowaniem a szarżą nie zaciera kosztu).
	var spent := 0.0
	var last_stam := e.stamina.current
	# topór (zbir) biegnie 0,6 × W gracza, więc szarża trwa dłużej; czekamy na trafienie, limit z dużym zapasem
	# (długość klipów liczy się w klatkach procesu i pod obciążeniem rozjeżdża się z fizyką).
	for _i in 1800:
		await tree.physics_frame
		spent += maxf(0.0, last_stam - e.stamina.current)
		last_stam = e.stamina.current
		if not taken.is_empty():
			break
	var h := e.behaviour_history
	var windup_dist := float(st["dist"])
	var stam_at_windup := float(st["stam"])
	seq_ok = _idx(h, &"charge_windup") >= 0 and _idx(h, &"attack_charge") > _idx(h, &"charge_windup")
	assert_true(seq_ok, "przygotowanie szarży, potem szarża: %s" % [h])
	assert_ge(windup_dist, 5.9, "szarża od 6 m (%.2f)" % windup_dist)
	assert_le(windup_dist, 10.1, "szarża najdalej z 10 m (%.2f)" % windup_dist)
	assert_false(taken.is_empty(), "szarża trafiła gracza przez take_hit")
	assert_gt(stam_at_windup, 0.0, "przygotowanie zapłacone przed rozpoczęciem")
	assert_gt(spent, EnemyCombatant.action_cost("charge_windup") + EnemyCombatant.action_cost("attack_charge") - 1.0, "przygotowanie i szarża zapłacone staminą (%.1f)" % spent)
	await _cleanup(a)
	_restore("tactics", saved)


func test_feint_deals_no_damage_but_costs_stamina() -> void:
	var saved := _override("tactics", {"feint_chance": 100.0, "slam_chance": 0.0, "special_chance": 0.0, "kick_chance": 0.0, "finisher_chance": 0.0, "counter_chance": 0.0, "spin_chance": 0.0, "jump_chance": 0.0, "charge_chance": 0.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -1.7), PI, WeaponDatabase.SWORD_1H)
	var clip := _fixture(e, "attack_feint", "Punch_Enter", {})
	e._evade_cd = 100.0
	e.personality.patience = 1.0
	_engage(e, p)
	e._set_tactic(EnemyCombatant.Tactic.PRESS, 0.0)
	var during := 0
	var feinted := false
	var stam_before := 0.0
	for _i in 240:
		var before := e.action_counts.get(&"attack_feint", 0) as int
		var st := e.stamina.current
		await tree.physics_frame
		if not feinted and int(e.action_counts.get(&"attack_feint", 0)) > before:
			feinted = true
			stam_before = st
			assert_almost_eq(st - e.stamina.current, EnemyCombatant.action_cost("attack_feint"), 0.6, "zmyłka kosztuje staminę")
		if feinted and e.body_animator.get_current_clip() == clip:
			during += taken.size()
			taken.clear()
			assert_false((e.weapon_controller as MeleeWeaponController).is_swinging(), "zmyłka to nie zamach bronią")
		if feinted and e.body_animator.get_current_clip() != clip:
			break
	assert_true(feinted, "przeciwnik wykonał zmyłkę")
	assert_eq(during, 0, "zmyłka nie zadaje obrażeń")
	await _cleanup(a)
	_restore("tactics", saved)


## 24.12 (W3): bez parry i kontrataku z okna czasowego. Udany blok przeciwnika daje mu tylko okazję do zwykłego zamachu.
func test_block_gives_opening_without_automatic_damage() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -1.8), PI, WeaponDatabase.SWORD_1H)
	_engage(e, p)
	await _frames(5)
	var hp := p.current_hp
	(e.weapon_controller as MeleeWeaponController).block_resolved.emit(&"block", p, 9.0)
	assert_gt(e._counter_window, 0.0, "po bloku otwiera się okazja")
	assert_eq(p.current_hp, hp, "sam blok nie rani gracza")
	assert_false(e.has_method("on_attack_parried"), "przeciwnik nie ma już haka parry")
	await _cleanup(a)


# --- reakcje, równowaga -----------------------------------------------------------------------------------

func test_poise_logic_directional_and_thresholds() -> void:
	var cfg: Dictionary = EnemyCombatant.bcfg("poise")
	var po := EnemyPoise.new()
	var fwd := Vector3(0.0, 0.0, -1.0)
	# Cios od przodu: ostrze leci w +Z (od atakującego przed postacią).
	assert_eq(EnemyPoise.hit_side(Vector3(0.0, 0.0, 1.0), fwd), &"front", "cios z przodu")
	assert_eq(EnemyPoise.hit_side(Vector3(0.0, 0.0, -1.0), fwd), &"back", "cios od tyłu")
	assert_eq(EnemyPoise.hit_side(Vector3(-1.0, 0.0, 0.0), fwd), &"right", "cios z prawej (+X)")
	assert_eq(EnemyPoise.hit_side(Vector3(1.0, 0.0, 0.0), fwd), &"left", "cios z lewej (-X)")
	assert_eq(po.add_hit(&"light", &"front", false, cfg, 0.9), &"hit_light", "pierwszy lekki: lekkie trafienie")
	po.reset()
	assert_eq(po.add_hit(&"light", &"left", false, cfg, 0.9), &"hit_light_left", "z lewej: wariant kierunkowy")
	po.reset()
	assert_eq(po.add_hit(&"light", &"back", false, cfg, 0.9), &"hit_back", "od tyłu: wariant kierunkowy")
	po.reset()
	var seq: Array[StringName] = []
	for _i in 4:
		seq.append(po.add_hit(&"heavy", &"front", false, cfg, 0.9))
	assert_eq(seq[0], &"stagger", "ciężki: zachwianie (%s)" % [seq])
	assert_true(seq.has(&"kneel_hit"), "seria ciężkich: przyklęk")
	assert_true(seq.has(&"knockdown_back") or seq.has(&"knockback"), "seria ciężkich: powalenie / odrzut")
	po.reset()
	for _i in 6:
		var k := po.add_hit(&"heavy", &"back", false, cfg, 0.9)
		if k == &"knockdown_front":
			break
	assert_eq(po.value, 0.0, "po powaleniu równowaga od zera")
	po.reset()
	po.add_hit(&"light", &"front", false, cfg, 0.9)
	var v := po.value
	po.update(float(cfg.get("regen_delay_sec", 1.1)) + 0.5, cfg)
	assert_lt(po.value, v, "równowaga wraca po chwili bez ciosów")


func test_heavy_hits_stagger_kneel_knockdown_and_getup() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	# 24.12: siła uderzenia zależy od broni atakującego (impact.weight); progi zachwianie/przyklęk/powalenie
	# z data/ai_enemies.json liczone dla miecza 1H (waga 1,0).
	(p.weapon_controller as MeleeWeaponController).equip_weapon(WeaponDatabase.SWORD_1H)
	var e := d.spawn_at(Vector3(0.0, 0.05, -2.0), PI, WeaponDatabase.SWORD_1H)
	e.god_mode = true
	_fixture(e, "knockdown_back", "Death_Back", {})
	_fixture(e, "getup_back", "Sitting_Exit", {})
	_engage(e, p)
	e._attack_cd = 100.0
	e._evade_cd = 100.0
	await _frames(3)
	var dir := Vector3(0.0, 0.0, -1.0)  # od gracza (z przodu przeciwnika) w jego stronę
	var seen: Array[StringName] = []
	for _i in 6:
		e.take_hit(5.0, p.attacker_id, true, dir, p, false)
		seen.append(e.last_reaction)
		if e._down_t > 0.0:
			break
		await _frames(12)
	assert_eq(seen[0], &"stagger", "pierwszy ciężki: zachwianie (%s)" % [seen])
	assert_true(seen.has(&"kneel_hit"), "potem przyklęk")
	assert_true(seen[-1] == &"knockdown_back" or seen[-1] == &"knockback", "w końcu powalenie")
	assert_gt(e._down_t, 0.0, "leży")
	assert_eq(e.body_animator.current_priority, CharacterAnimator.P_KNOCKDOWN, "klip powalenia ma priorytet powalenia")
	var hits_before := e.hits_taken
	e.take_hit(5.0, p.attacker_id, false, dir, p, false)
	assert_eq(e.body_animator.current_priority, CharacterAnimator.P_KNOCKDOWN, "lekki cios nie przerywa leżenia")
	assert_eq(e.hits_taken, hits_before + 1, "ale obrażenia doszły")
	for _i in 300:
		await tree.physics_frame
		if e.behaviour_history.has(&"getup_back"):
			break
	assert_true(e.behaviour_history.has(&"getup_back"), "wstaje (getup_back)")
	assert_gt(e._vulnerable_t, 0.0, "chwila bezbronności po wstaniu")
	await _cleanup(a)


# --- emocje i kondycja ------------------------------------------------------------------------------------

func test_fatigue_fear_rage_switches() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -5.0), PI, WeaponDatabase.SWORD_1H)
	_engage(e, p)
	e._evade_cd = 100.0
	e._attack_cd = 100.0
	# Zmęczenie: stamina nisko → postawa zmęczona; po odpoczynku wraca.
	e.stamina.current = 20.0
	e.stamina.regen_timer = 10.0
	e._set_tactic(EnemyCombatant.Tactic.WAIT, 5.0)
	await _frames(3)
	assert_true(e.personality.fatigued, "zmęczony przy niskiej staminie")
	assert_eq(e.body_animator.get_locomotion_style(&"idle"), &"tired_idle", "pętla zmęczenia w walce (tired_idle)")
	e.stamina.current = 190.0
	await _frames(3)
	assert_false(e.personality.fatigued, "po odpoczynku bez zmęczenia")
	# Strach: niskie HP przy małej odwadze → cofanie się, bez natarcia.
	e.personality.courage = 0.1
	e.current_hp = e.max_hp * 0.08
	e.global_position = p.global_position + Vector3(0.0, 0.05, -3.0)
	var start := e.global_position.distance_to(p.global_position)
	var backpedal := false
	for _i in 90:
		await tree.physics_frame
		backpedal = backpedal or String(e.body_animator.get_locomotion_style(&"walk")).begins_with("step_back")
	assert_eq(e.tactic, EnemyCombatant.Tactic.FLEE, "strach: ucieczka / cofanie")
	assert_false(e.is_engaged(), "przestraszony nie naciera (presja reżysera go nie liczy)")
	assert_true(backpedal, "z bliska szybki krok tyłem (24.12: step_back zamiast powolnego fear_backpedal), dalej odwrót biegiem")
	# Tempo kroku tyłem z klipu (behaviour_meta.speed, bez ślizgania stóp): w 1,5 s co najmniej 0,8 × tempo.
	var bp_speed := e.body_animator.get_gait_nominal_speed(&"walk")
	assert_gt(e.global_position.distance_to(p.global_position), start + bp_speed * 1.5 * 0.6, "oddala się od gracza")
	# Wściekłość: śmierć sojusznika w pobliżu u odważnego.
	var brave := d.spawn_at(Vector3(4.0, 0.05, -6.0), PI, WeaponDatabase.AXE)
	var victim := d.spawn_at(Vector3(6.0, 0.05, -6.0), PI, WeaponDatabase.DAGGER)
	brave.personality.courage = 0.95
	await _frames(2)
	victim.take_hit(victim.max_hp * 2.0, p.attacker_id, true, Vector3(0.0, 0.0, -1.0), p, false)
	await _frames(2)
	assert_true(victim.is_dead, "sojusznik zginął")
	assert_true(brave.personality.is_enraged(), "odważny wpada we wściekłość")
	assert_true(brave.behaviour_history.has(&"rage_roar"), "ryk wściekłości (rage_roar)")
	await _cleanup(a)


## Hak PerkCombat.try_intimidate: frighten(source, duration) → ucieczka od źródła przez duration s, potem
## powrót do walki; false dla martwego, bossa i już uciekającego; is_debuffed() w strachu i ogłuszeniu.
func test_frighten_hook_flee_and_expiry() -> void:
	var saved := _override("condition", {"flee_look_back_per_sec": 1000.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -7.0), PI, WeaponDatabase.SWORD_1H)
	_engage(e, p)
	e._evade_cd = 100.0
	e._attack_cd = 100.0
	e.personality.courage = 1.0  # bez strachu z niskiego HP — tylko zastraszenie
	await _frames(3)
	assert_false(e.is_debuffed(), "bez efektów: nie osłabiony")
	assert_false(PerkCombat.is_debuffed(e), "PerkCombat.is_debuffed: brak efektów")
	var start := e.global_position.distance_to(p.global_position)
	assert_true(e.frighten(p, 1.5), "zastraszony (true)")
	assert_eq(e.tactic, EnemyCombatant.Tactic.FLEE, "taktyka ucieczki")
	assert_true(e.behaviour_history.has(&"frightened"), "zdarzenie frightened w historii")
	assert_true(e.is_debuffed(), "strach = osłabienie")
	assert_true(PerkCombat.is_debuffed(e), "PerkCombat.is_debuffed widzi strach przez is_debuffed()")
	assert_false(e.is_engaged(), "uciekający nie naciera")
	assert_false(e.frighten(p, 3.0), "już ucieka: false")
	for _i in 60:
		await tree.physics_frame
	assert_eq(e.tactic, EnemyCombatant.Tactic.FLEE, "w trakcie czasu strachu nadal ucieka")
	assert_gt(e.global_position.distance_to(p.global_position), start + 2.0, "dalej niż 5 m: odwraca się i biegnie")
	var away := e.global_position - p.global_position
	away.y = 0.0
	assert_gt((-e.global_transform.basis.z).dot(away.normalized()), 0.5, "ucieka przodem (plecami do gracza)")
	if e.body_animator.has_behaviour(&"fear_look", e.weapon_id):
		assert_true(e.behaviour_history.has(&"fear_look"), "w biegu ogląda się nerwowo przez ramię (fear_look)")
	var back_to_fight := false
	for _i in 120:
		await tree.physics_frame
		if e.tactic != EnemyCombatant.Tactic.FLEE:
			back_to_fight = true
			break
	assert_true(back_to_fight, "po upływie czasu wraca do walki")
	assert_false(e.personality.is_afraid(), "strach wygasł")
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "nadal w walce (cel w zasięgu wzroku)")
	# Źródło inne niż cel (np. wybuch, sojusznik gracza): ucieka od źródła, nie od gracza.
	var src := Node3D.new()
	(a["root"] as Node).add_child(src)
	src.global_position = e.global_position + Vector3(2.0, 0.0, 0.0)
	var x0 := e.global_position.x
	assert_true(e.frighten(src, 2.0), "zastraszony przez inne źródło")
	for _i in 60:
		await tree.physics_frame
	# Z bliska krok tyłem w tempie klipu (fear_backpedal), od źródła — nie od gracza.
	assert_lt(e.global_position.x, x0 - e.body_animator.get_gait_nominal_speed(&"walk") * 0.6, "ucieka od źródła (oś X)")
	# Boss i martwy: odporni.
	var boss := d.spawn_at(Vector3(6.0, 0.05, -6.0), PI, WeaponDatabase.AXE)
	boss.is_boss = true
	assert_false(boss.frighten(p, 2.0), "boss: false")
	assert_ne(boss.tactic, EnemyCombatant.Tactic.FLEE, "boss nie ucieka")
	boss.is_boss = false
	var victim := d.spawn_at(Vector3(-6.0, 0.05, -6.0), PI, WeaponDatabase.DAGGER)
	await _frames(2)
	victim.take_hit(victim.max_hp * 2.0, p.attacker_id, true, Vector3(0.0, 0.0, -1.0), p, false)
	await _frames(1)
	assert_true(victim.is_dead, "zginął")
	assert_false(victim.frighten(p, 2.0), "martwy: false")
	assert_false(victim.is_debuffed(), "martwy nie jest osłabiony")
	# Ogłuszenie po trafieniu też liczy się jako osłabienie.
	var st := d.spawn_at(Vector3(-3.0, 0.05, -8.0), PI, WeaponDatabase.AXE)
	await _frames(2)
	st._stun = 0.5
	assert_true(st.is_debuffed(), "ogłuszony = osłabiony")
	await _cleanup(a)
	_restore("condition", saved)


## Zamach gracza bez uniku (brak szansy / staminy): odruchowe zasłonięcie się (guard_cover), postać stoi do
## „recover” klipu; trafienie przerywa zasłanianie reakcją. Bez tarczy — bez redukcji obrażeń (B29).
func test_cover_against_swing_without_dodge() -> void:
	var ev: Dictionary = EnemyCombatant.config()["evasion"]
	var ev_saved := ev.duplicate(true)
	ev["dodge_chance"] = 0.0
	ev["heavy_dodge_chance"] = 0.0
	var saved := _override("tactics", {"cover_chance": 1.0, "cover_heavy_chance": 1.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -2.2), PI, WeaponDatabase.SWORD_1H)
	e.god_mode = true
	_engage(e, p)
	e.withdrawing = false  # test zasłony w miejscu: bez zejścia z zasięgu, gdy przerwa między ciosami jest długa
	await _frames(5)
	var covered := false
	var still := true
	var debuffed := false
	for i in 120:
		e._attack_cd = 10.0
		e._evade_cd = minf(e._evade_cd, 0.0)
		pin.begin_frame()
		if i == 2:
			pin.tap(&"attack_light")
		await tree.physics_frame
		if e._cover_t > 0.0:
			covered = true
			still = still and e.ai.move.length() < 0.05
			debuffed = debuffed or e.is_debuffed()
		elif covered:
			break
	assert_true(covered, "zasłonił się przed zamachem bez uniku")
	assert_true(e.behaviour_history.has(&"guard_cover"), "guard_cover w historii")
	assert_eq(e.evades_started, 0, "bez uniku")
	assert_true(still, "w trakcie zasłaniania stoi w miejscu")
	assert_false(debuffed, "zasłanianie się nie jest osłabieniem")
	await _cleanup(a)
	_restore("tactics", saved)
	EnemyCombatant.config()["evasion"] = ev_saved


# --- bezczynność ------------------------------------------------------------------------------------------

func test_idle_variants_do_not_repeat() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -30.0), 0.0, WeaponDatabase.SWORD_1H)
	var picks: Array[StringName] = []
	var distinct := {}
	for _i in 300:
		var k := e.pick_fidget()
		if not picks.is_empty():
			assert_ne(k, picks[-1], "bez powtórki z rzędu")
		picks.append(k)
		distinct[k] = true
	assert_ge(distinct.size(), 5.0, "co najmniej 5 różnych wariantów (%d)" % distinct.size())
	# Warianty klipów jednego klucza (np. look_around z 3 klipami) też bez powtórki z rzędu.
	var an := e.body_animator
	var key := &"look_around"
	if an._behaviour_pool(key, e.weapon_id).size() < 2:
		(an.anim_map.get_or_add("behaviour_clips", {}) as Dictionary)["look_around"] = ["Idle_Talking", "Interact", "Crouch_Idle"]
	var prev := ""
	for _i in 60:
		var c := an.resolve_behaviour_clip(key, e.weapon_id)
		assert_ne(c, prev, "wariant klipu bez powtórki z rzędu")
		prev = c
	await _cleanup(a)


func test_idle_life_plays_fidgets_and_doze_wakes_on_noise() -> void:
	var saved := _override("idle", {"fidget_sec": [0.3, 0.4], "doze_chance": 0.0, "greet_chance": 0.0})
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -12.0), 0.0, WeaponDatabase.SWORD_1H)
	e.patrol_points = PackedVector3Array()
	e._set_brain(EnemyCombatant.Brain.IDLE)
	await _frames(300)
	var fidgets := 0
	for k in e.behaviour_history:
		if String(k).begins_with("idle_"):
			fidgets += 1
	assert_ge(fidgets, 2.0, "kilka gestów bezczynności (%s)" % [e.behaviour_history])
	assert_eq(e.body_animator.get_locomotion_style(&"idle"), &"idle_calm", "spokojna postawa na warcie")
	# Drzemka i przebudzenie na hałas.
	e.dozing = true
	e._doze_t = 30.0
	await _frames(2)
	for _i in 120:
		pin.begin_frame()
		pin.move = Vector2(1.0, 0.0)
		await tree.physics_frame
		if not e.dozing:
			break
	pin.move = Vector2.ZERO
	assert_false(e.dozing, "hałas budzi drzemiącego")
	assert_true(e.behaviour_history.has(&"idle_doze_wake"), "zerwanie się z drzemki (idle_doze_wake)")
	await _cleanup(a)
	_restore("idle", saved)


# --- warstwa przejść animacji -------------------------------------------------------------------------------

func test_transition_priorities_death_interrupts_everything() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -1.8), PI, WeaponDatabase.SWORD_1H)
	e.set_physics_process(false)
	var an := e.body_animator
	_fixture(e, "taunt", "Idle_Talking", {})
	assert_gt(an.play_action_clip("Sword1H_Light_01", 1.0), 0.0, "atak gra")
	var atk := an.get_current_clip()
	assert_eq(an.play_behaviour(&"taunt", CharacterAnimator.P_TACTICAL, e.weapon_id), 0.0, "taktyka nie przerywa ataku")
	assert_eq(an.get_current_clip(), atk, "dalej atak")
	assert_gt(an.play_reaction(&"hit_heavy", e.weapon_id), 0.0, "trafienie przerywa atak")
	assert_eq(an.current_priority, CharacterAnimator.P_HIT, "priorytet trafienia")
	assert_eq(an.play_action_clip("Sword1H_Light_02", 1.0), 0.0, "atak nie przerywa reakcji")
	assert_eq(an.play_dodge(&"left", 0.4), 0.0, "unik nie przerywa reakcji")
	assert_gt(an.play_death(Vector2(0.0, -1.0), true, e.weapon_id), 0.0, "śmierć przerywa trafienie")
	var death_clip := an.get_current_clip()
	assert_eq(an.current_priority, CharacterAnimator.P_DEATH, "priorytet śmierci")
	assert_eq(an.play_reaction(&"hit_light", e.weapon_id), 0.0, "po śmierci bez reakcji na trafienie")
	assert_eq(an.play_behaviour(&"taunt", CharacterAnimator.P_TACTICAL, e.weapon_id), 0.0, "po śmierci bez taktyki")
	assert_eq(an.play_action_clip("Sword1H_Light_01", 1.0), 0.0, "po śmierci bez ataku")
	an.cancel_action_clip()
	assert_true(an.is_playing_action_clip(), "zwykłe anulowanie (np. przeładowanie) nie zdejmuje śmierci")
	assert_eq(an.get_current_clip(), death_clip, "klip śmierci dalej gra")
	an.cancel_action_clip(true)
	assert_false(an.is_playing_action_clip(), "ożywienie czyści klip śmierci")
	# Przeciwnik w trakcie zamachu ginie: od razu ragdoll (23.12, zamiast klipu śmierci), mózg martwy.
	e.set_physics_process(true)
	_engage(e, p)
	(e.weapon_controller as MeleeWeaponController).try_start_light_attack()
	await _frames(2)
	e.take_hit(e.max_hp * 3.0, p.attacker_id, true, Vector3(0.0, 0.0, -1.0), p, false)
	assert_true(e.is_dead, "zginął")
	assert_true(e.body_animator.is_ragdolling(), "śmierć przerwała atak: ciało pod fizyką")
	assert_false(e.body_animator.anim_player.is_playing(), "animacja ataku zatrzymana")
	assert_eq(e.brain, EnemyCombatant.Brain.DEAD, "mózg: DEAD")
	await _cleanup(a)


## 23.12: śmierć jako ragdoll — ciało pada w kierunku siły ciosu (od gracza) i po chwili całkowicie nieruchomieje.
func test_death_direction_and_final_stillness() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	for case in [["front", Vector3(0.0, 0.05, -2.0), PI], ["back", Vector3(0.0, 0.05, -2.0), 0.0]]:
		var e := d.spawn_at(case[1], case[2], WeaponDatabase.SWORD_1H)
		await _frames(2)
		var start := e.global_position
		var swing := (e.global_position - p.global_position).normalized()
		e.take_hit(e.max_hp * 3.0, p.attacker_id, true, swing, p, false)
		await _frames(1)
		assert_true(e.body_animator.is_ragdolling(), "%s: ragdoll" % case[0])
		await _frames(150)
		var hips_pb := e.body_animator.ragdoll.get_node("PB_Hips") as PhysicalBone3D
		var moved := hips_pb.global_position - start
		assert_gt(moved.dot(swing), 0.0, "%s: ciało pada od gracza (w kierunku ciosu) %s" % [case[0], moved])
		var p0 := hips_pb.global_position
		await _frames(30)
		assert_lt(hips_pb.global_position.distance_to(p0), 0.02, "%s: po upadku bezruch" % case[0])
		d._release(e)
	await _cleanup(a)


## Płynność: podczas przejść patrol → zauważenie → postawa → walka i trafienie → powalenie → wstawanie
## kości nie przeskakują (ograniczona zmiana pozycji między kolejnymi klatkami).
func test_transitions_blend_without_snapping() -> void:
	var a := await _arena(false)
	var p := a["player"] as PlayerController
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -8.0), PI, WeaponDatabase.SWORD_1H)
	e.set_physics_process(false)
	(e.weapon_controller as Node).set_physics_process(false)
	var an := e.body_animator
	_fixture(e, "notice", "Hit_Head", {})
	_fixture(e, "knockdown_back", "Death_Back", {})
	_fixture(e, "getup_back", "Sitting_Exit", {})
	an.cancel_action_clip()
	var bones := ["Hips", "Head", "RightHand", "LeftHand", "RightFoot", "LeftFoot"]
	var sk := an.skeleton
	var idx: Array[int] = []
	for b in bones:
		idx.append(sk.find_bone(b))
	var steps: Array = [
		func() -> void: an.set_locomotion_style(&"idle_calm", &"walk_patrol", &"", e.weapon_id); an.set_locomotion_speed(1.0); an.play_locomotion(&"walk"),
		func() -> void: an.play_behaviour(&"notice", CharacterAnimator.P_TACTICAL, e.weapon_id),
		func() -> void: an.play_behaviour(&"combat_enter", CharacterAnimator.P_TACTICAL, e.weapon_id),
		func() -> void: an.cancel_action_clip(); an.set_locomotion_style(&"stance_aggressive", &"", &"", e.weapon_id); an.play_locomotion(&"idle"),
		func() -> void: an.play_reaction(&"hit_heavy", e.weapon_id),
		func() -> void: an.play_behaviour(&"knockdown_back", CharacterAnimator.P_KNOCKDOWN, e.weapon_id, {"hold": true}),
		func() -> void: an.play_behaviour(&"getup_back", CharacterAnimator.P_KNOCKDOWN, e.weapon_id),
	]
	# Prędkość kości [m/s] w pierwszych 0,35 s po każdym przejściu. Animacja przesuwana ręcznie stałym krokiem
	# 1/60 s (headless bez limitu klatek i z przycięciami przy ładowaniu klipów dawałby fałszywe skoki).
	an.anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	const STEP := 1.0 / 60.0
	var worst := 0.0
	var worst_step := -1
	for si in steps.size():
		(steps[si] as Callable).call()
		var prev: Array[Vector3] = []
		for _f in 22:
			an.anim_player.advance(STEP)
			an._tick_overlay(STEP)
			an._tick_look(STEP)
			var cur: Array[Vector3] = []
			for i in idx:
				cur.append(sk.get_bone_global_pose(i).origin)
			if not prev.is_empty():
				for k in cur.size():
					var v := cur[k].distance_to(prev[k]) / STEP
					if v > worst:
						worst = v
						worst_step = si
			prev = cur
		await tree.process_frame
	assert_lt(worst, 9.0, "przejścia bez skoku pozy: największa prędkość kości %.2f m/s (krok %d)" % [worst, worst_step])
	# Kontrola: przejście bez przenikania dałoby duży skok (test potrafi wykryć szarpnięcie).
	an.cancel_action_clip(true)
	an.anim_player.play("Death_Back", 0.0)
	an.anim_player.seek(an.anim_player.get_animation("Death_Back").length, true)
	var lying := sk.get_bone_global_pose(idx[1]).origin
	an.anim_player.play(an._weapon_idle_clip, 0.0)
	an.anim_player.advance(0.0)
	var standing := sk.get_bone_global_pose(idx[1]).origin
	assert_gt(lying.distance_to(standing), 0.5, "kontrola: przeskok bez przenikania jest wykrywalny")
	await _cleanup(a)


func test_head_look_at_target_without_accumulation() -> void:
	var a := await _arena(false)
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -8.0), 0.0, WeaponDatabase.SWORD_1H)
	e.set_physics_process(false)
	var an := e.body_animator
	assert_not_null(an.look, "modyfikator kierowania głowy (third_person)")
	var sk := an.skeleton
	# Poza po modyfikatorach (BoneAttachment3D śledzi pozę końcową, jak siatka i broń).
	var head_att := BoneAttachment3D.new()
	head_att.bone_name = "Head"
	sk.add_child(head_att)
	an.cancel_action_clip()
	an.play_locomotion(&"idle")
	await _frames(5)
	var fwd_body := -e.global_transform.basis.z
	var head_fwd := func() -> Vector3:
		return head_att.global_transform.basis.z.normalized()  # szkielet patrzy w +Z
	var base: Vector3 = head_fwd.call()
	# Cel 60° w lewo od kierunku ciała, na wysokości oczu.
	var target := e.global_position + fwd_body.rotated(Vector3.UP, deg_to_rad(60.0)) * 5.0 + Vector3(0.0, 1.6, 0.0)
	an.set_look_target(target, 1.0)
	await _frames(60)
	var to_t := (target - head_att.global_position)
	to_t.y = 0.0
	to_t = to_t.normalized()
	var now: Vector3 = head_fwd.call()
	var flat_now := Vector3(now.x, 0.0, now.z).normalized()
	var flat_base := Vector3(base.x, 0.0, base.z).normalized()
	assert_gt(flat_now.dot(to_t), flat_base.dot(to_t) + 0.25, "głowa zwrócona w stronę celu")
	assert_gt(an.get_look_weight(), 0.9, "pełna waga patrzenia")
	var samples: Array[Vector3] = []
	for _i in 30:
		await tree.physics_frame
		samples.append(head_fwd.call())
	var drift := 0.0
	for s in samples:
		drift = maxf(drift, s.angle_to(samples[0]))
	assert_lt(rad_to_deg(drift), 12.0, "bez narastania obrotu z klatki na klatkę (%.1f°)" % rad_to_deg(drift))
	assert_le(rad_to_deg(absf(an.look.applied_yaw)), an.look.max_yaw_deg + 0.01, "obrót ograniczony")
	an.clear_look_target()
	await _frames(60)
	assert_lt(an.get_look_weight(), 0.05, "po zdjęciu celu głowa wraca do animacji")
	await _cleanup(a)


func test_root_travel_moves_capsule_with_clip() -> void:
	var a := await _arena(false)
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -20.0), 0.0, WeaponDatabase.SWORD_1H)
	var clip := _fixture(e, "pushback", "Hit_Chest", {"root_travel": 1.2})
	var travel := float(e.body_animator.get_behaviour_meta(clip).get("root_travel", 0.0))
	await _frames(10)
	var start := e.global_position
	e._stun = 5.0  # mózg nie steruje (jak w reakcji)
	assert_gt(e.body_animator.play_behaviour(&"pushback", CharacterAnimator.P_HIT, e.weapon_id), 0.0, "klip cofnięcia gra")
	var length := e.body_animator.anim_player.current_animation_length
	await _frames(int(length * 60.0) + 10)
	var moved := e.global_position - start
	moved.y = 0.0
	var back := e.global_transform.basis.z  # tył postaci
	assert_almost_eq(moved.dot(back), travel, travel * 0.3 + 0.1, "kapsuła cofnęła się o root_travel (%.2f m)" % moved.dot(back))
	assert_lt(absf(moved.dot(e.global_transform.basis.x)), 0.2, "bez znoszenia w bok")
	await _cleanup(a)


func test_vault_over_low_obstacle_when_blocked() -> void:
	var a := await _arena(false)
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["director"] as EnemyDirector
	var wall := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(16.0, 0.6, 0.4)
	col.shape = box
	wall.add_child(col)
	(a["root"] as Node).add_child(wall)
	wall.global_position = Vector3(0.0, 0.3, -3.0)
	var e := d.spawn_at(Vector3(0.0, 0.05, -6.0), PI, WeaponDatabase.SWORD_1H)
	e.nav_map = RID()
	_engage(e, p)
	e._evade_cd = 100.0
	var stam := e.stamina.current
	var crossed := false
	for _i in 300:
		await tree.physics_frame
		if e.global_position.z > -2.6:
			crossed = true
			break
	assert_true(e.behaviour_history.has(&"vault_low"), "przeskok przez niską przeszkodę (vault_low): %s" % [e.behaviour_history])
	assert_true(crossed, "przeciwnik po drugiej stronie murku")
	assert_lt(e.stamina.current, stam, "przeskok zapłacony staminą")
	await _cleanup(a)


func test_upper_body_overlay_while_walking() -> void:
	var a := await _arena(false)
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -20.0), 0.0, WeaponDatabase.SWORD_1H)
	e.set_physics_process(false)
	var an := e.body_animator
	_fixture(e, "idle_fix_gear", "Interact", {"upper_body_only": true})
	an.cancel_action_clip()
	an.set_locomotion_speed(1.2)
	an.play_locomotion(&"walk")
	var walk_clip := an.get_current_clip()
	assert_gt(an.play_overlay(&"idle_fix_gear", e.weapon_id), 0.0, "gest na tułowiu startuje")
	var peak := 0.0
	for _i in 30:
		await tree.physics_frame
		peak = maxf(peak, an.overlay.influence)
	assert_gt(peak, 0.9, "waga gestu narasta płynnie do pełnej")
	assert_eq(an.get_current_clip(), walk_clip, "nogi dalej z klipu chodu")
	an.stop_overlay(0.2)
	await _frames(40)
	assert_false(an.is_overlay_active(), "gest wygasł")
	await _cleanup(a)
