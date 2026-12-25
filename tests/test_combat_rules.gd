extends GutTest

## Reguły walki z uwag użytkownika z 23.12 (claude/uwagi-2026-12-23.md):
## W3 żaden moment bloku ani ciosu nie daje kontry (gracz i AI), W1 ładunki uniku, W2 uniesienie, minimum i przerwa
## bloku, W5 stamina sztyletu, W6 cios w plecy bez perka, W4 seria trzyma pierwszy cel.

const MELEE: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe"]


## Cel z kontraktem trafienia: liczy ciosy, może być nieświadomy (is_calm).
class Dummy extends Node3D:
	var is_dead := false
	var enemy_id := 0
	var max_hp := 1.0e6
	var current_hp := 1.0e6
	var calm := false
	var taken: Array[float] = []

	func take_hit(dmg: float, _id: int, _heavy: bool, _dir: Vector3) -> Dictionary:
		taken.append(dmg)
		current_hp -= dmg
		return {"dealt": dmg}

	func is_calm() -> bool:
		return calm


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "RulesArena"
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
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	PerkCombat.force_rolls = {"crit": false}
	await _frames(3)
	return {"root": root, "player": player, "pin": pin, "wc": player.weapon_controller}


func _cleanup(a: Dictionary) -> void:
	PerkCombat.force_rolls = {}
	Engine.time_scale = 1.0
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _dummy(a: Dictionary, pos: Vector3, id: int) -> Dummy:
	var d := Dummy.new()
	d.enemy_id = id
	(a["root"] as Node).add_child(d)
	d.global_position = pos
	d.add_to_group(&"enemies")
	return d


func _enemy(a: Dictionary, pos: Vector3, yaw: float, weapon: StringName, level: int = 10) -> EnemyCombatant:
	var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as EnemyCombatant
	(a["root"] as Node).add_child(e)
	e.reset_for_spawn(pos, yaw, weapon, level, 1337)
	return e


## Jedna klatka fizyki z wciśniętym i trzymanym przyciskiem.
func _press(a: Dictionary, action: StringName) -> void:
	var pin := a["pin"] as AiCombatInput
	pin.begin_frame()
	pin.press(action)
	await _frames(1)
	pin.begin_frame()


func _release(a: Dictionary, action: StringName) -> void:
	(a["pin"] as AiCombatInput).release(action)


func _tap(a: Dictionary, action: StringName) -> void:
	await _press(a, action)
	_release(a, action)


## Czeka na koniec zamachu (wejście: zamach już trwa).
func _finish_swing(wc: MeleeWeaponController) -> void:
	for _i in 120:
		await tree.physics_frame
		if not wc.is_busy_attacking():
			return


# --- W3: brak kontry ----------------------------------------------------------------------------------------

func test_no_parry_code_or_bonus_left() -> void:
	assert_false(ResourceLoader.exists("res://scripts/combat/parry_system.gd"), "ParrySystem usunięty")
	assert_false(ClassDB.class_exists("ParrySystem"))
	var wc := MeleeWeaponController.new()
	assert_false(wc.has_signal("parry_succeeded"), "brak sygnału parry")
	assert_false(wc.has_method("try_resolve_incoming_hit_with_parry"), "brak kontry")
	wc.free()
	for key in ["press_cooldown_sec", "perfect_stamina_refund", "parry_stamina_cost"]:
		assert_false(CombatTuning.section("block").has(key), "brak danych %s" % key)
	assert_true(CombatTuning.section("slowmo").is_empty(), "brak slow-mo")


func test_block_at_any_moment_gives_player_no_counter() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"sword_1h")
	var foe := _dummy(a, Vector3(0.0, 0.05, -1.6), 7)
	var kinds := {}
	wc.block_resolved.connect(func(k: StringName, _n: Node, _c: float) -> void: kinds[k] = true)
	for lead in range(1, 31, 2):
		p.current_hp = p.max_hp
		p.stamina.reset()
		wc.end_block()
		wc.block_cooldown_t = 0.0
		await _press(a, &"blok")
		await _frames(lead - 1)
		var st := p.stamina.current
		var up := wc.is_guard_up()
		var perfect := wc.is_perfect_block_moment()
		var res := p.take_hit(20.0, 7, false, Vector3.BACK, foe)
		assert_eq(res["reaction"], &"blocked" if up or perfect else &"flinch", "%d klatek po Shift: blok albo zwykłe trafienie" % lead)
		if perfect:
			assert_almost_eq(float(res["dealt"]), 0.0, 1e-6, "%d klatek: perfect block bez obrażeń" % lead)
			assert_almost_eq(st - p.stamina.current, CombatTuning.value("block", "stamina_light", 9.0), 1e-3, "%d klatek: perfect block kosztuje jak blok" % lead)
		else:
			assert_gt(float(res["dealt"]), 0.0, "%d klatek: cios nigdy nie znika" % lead)
			assert_le(p.stamina.current, st, "%d klatek: brak zwrotu staminy" % lead)
		assert_almost_eq(p.brief_invulnerability_timer, 0.0, 1e-6, "%d klatek: brak nietykalności" % lead)
		_release(a, &"blok")
		await _frames(1)
	assert_true(foe.taken.is_empty(), "atakujący nie dostał ani jednego ciosu")
	assert_eq(kinds.size(), 2, "tylko zwykły blok i perfect block")
	assert_true(kinds.has(&"block") and kinds.has(&"perfect_block"), "oba wyniki wystąpiły")
	assert_almost_eq(Engine.time_scale, 1.0, 1e-6)
	await _cleanup(a)


## Perfect block (24.12): ciężki cios nie łamie gardy, dla gracza i AI tak samo; po oknie działa zwykły blok.
func test_perfect_block_window_for_player_and_enemy() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var foe := _dummy(a, Vector3(0.0, 0.05, -1.6), 7)
	var e := _enemy(a, Vector3(6.0, 0.05, 0.0), 0.0, &"sword_1h")
	e.set_physics_process(false)
	var foe2 := _dummy(a, Vector3(6.0, 0.05, -1.6), 8)
	await _frames(2)
	for pair in [[p, foe], [e, foe2]]:
		var c := pair[0] as PlayerController
		var wc := c.weapon_controller as MeleeWeaponController
		for w in MELEE:
			if c == p:
				wc.equip_weapon(w)
			var raise := wc.block_raise_sec()
			for late in [0.0, 0.14, 0.17]:
				c.current_hp = c.max_hp
				c.stamina.reset()
				wc.guard_broken_t = 0.0
				wc.blocking = true
				wc._block_t = raise + late
				var res := c.take_hit(20.0, 7, true, Vector3.BACK, pair[1])
				if late < 0.15:
					assert_eq(res["reaction"], &"blocked", "%s %s +%.2f s: garda trzyma ciężki cios" % [c.name, w, late])
					assert_almost_eq(c.current_hp, c.max_hp, 1e-4, "bez obrażeń")
					assert_almost_eq(c.stamina.max_stamina - c.stamina.current, CombatTuning.value("block", "stamina_heavy", 22.0), 1e-3, "koszt jak zwykły blok ciężkiego ciosu")
					assert_true(wc.is_blocking(), "blok trwa dalej")
				else:
					assert_eq(res["reaction"], &"guard_break", "%s %s: po oknie ciężki cios łamie gardę" % [c.name, w])
			wc.blocking = true
			wc._block_t = raise * 0.5
			wc.exhausted_guard_t = 0.0
			var res_up := c.take_hit(20.0, 7, true, Vector3.BACK, pair[1])
			if c == p:
				assert_eq(res_up["reaction"], &"blocked", "%s: gracz odbija cios już w trakcie unoszenia" % w)
				assert_almost_eq(float(res_up["dealt"]), 0.0, 1e-6, "%s: bez obrażeń" % w)
			else:
				assert_true(res_up["reaction"] != &"blocked", "AI w trakcie unoszenia jeszcze się nie zasłania")
			wc.end_block()
	assert_true(foe.taken.is_empty() and foe2.taken.is_empty(), "bez automatycznej kontry")
	await _cleanup(a)


func test_attack_or_block_timing_gives_ai_no_counter() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := _enemy(a, Vector3(0.0, 0.05, -1.8), PI, &"sword_1h")
	e.set_physics_process(false)
	var ewc := e.weapon_controller as MeleeWeaponController
	await _frames(2)
	for lead in [0, 4, 9, 12, 15, 20]:
		e.current_hp = e.max_hp
		p.current_hp = p.max_hp
		ewc.interrupt_attack()
		ewc.try_start_light_attack()
		await _frames(lead)
		ewc.interrupt_attack()  # sam zamach nie może trafić; zostaje tylko ewentualna automatyczna kontra
		var hp := p.current_hp
		var res := e.take_hit(30.0, p.attacker_id, false, Vector3.FORWARD, p, true)
		assert_gt(float(res["dealt"]), 0.0, "zamach AI %d klatek wcześniej nie chroni go przed ciosem gracza" % lead)
		assert_almost_eq(e.brief_invulnerability_timer, 0.0, 1e-6, "AI bez nietykalności")
		assert_almost_eq(p.current_hp, hp, 1e-4, "gracz bez kontry AI (%d klatek)" % lead)
	await _cleanup(a)


# --- W1: uniki ------------------------------------------------------------------------------------------------

func test_dodge_spam_is_limited_by_charges() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var denied := [0]
	p.dodge_denied.connect(func() -> void: denied[0] += 1)
	var charges := LocomotionState.max_dodge_charges()
	assert_eq(charges, 2, "dwa uniki z rzędu (B261)")
	# Alt co 6 klatek przez 2 s z pełną staminą co klatkę: ogranicza tylko liczba ładunków.
	for i in 120:
		p.stamina.current = p.stamina.max_stamina
		pin.begin_frame()
		if i % 6 == 0:
			pin.tap(&"dodge")
		await tree.physics_frame
	pin.begin_frame()
	assert_eq(p.locomotion.dodge_executions, charges, "spam Alt daje tylko tyle uników, ile ładunków")
	assert_gt(float(denied[0]), 0.0, "HUD dostaje sygnał odmowy")
	# 15 s spamu: najwyżej jeden unik na recharge_sec po wyczerpaniu ładunków.
	for i in 900:
		p.stamina.current = p.stamina.max_stamina
		pin.begin_frame()
		if i % 6 == 0:
			pin.tap(&"dodge")
		await tree.physics_frame
	var most := charges + int(17.0 / LocomotionState.dodge_recharge_sec())
	assert_le(float(p.locomotion.dodge_executions), float(most), "nie da się przespamować mapy: %d uników w 17 s" % p.locomotion.dodge_executions)
	assert_ge(float(p.locomotion.dodge_executions), 5.0, "ładunki jednak wracają")
	await _cleanup(a)


func test_dodge_recharge_and_rising_cost() -> void:
	var loco := LocomotionState.new()
	var st := StaminaSystem.new()
	var rest := LocomotionState.dodge_recharge_sec()
	assert_almost_eq(loco.dodge_cost(), StaminaSystem.COST_DODGE, 1e-6)
	assert_eq(loco.try_trigger_evade(Vector2.RIGHT, st), &"dodge")
	assert_almost_eq(loco.dodge_cost(), StaminaSystem.COST_DODGE * 1.5, 1e-6, "drugi z rzędu droższy")
	for _i in 40:
		loco.step(1.0 / 60.0, Vector2.ZERO, true, 0.0, false)
	assert_eq(loco.try_trigger_evade(Vector2.RIGHT, st), &"dodge")
	for _i in 40:
		loco.step(1.0 / 60.0, Vector2.ZERO, true, 0.0, false)
	assert_false(loco.can_dodge(), "ładunki wyczerpane")
	assert_eq(loco.try_trigger_evade(Vector2.RIGHT, st), &"", "trzeciego nie ma mimo staminy")
	loco.tick_dodge_recharge(rest * 0.5)
	assert_almost_eq(loco.dodge_recharge_ratio(), 0.5, 0.01)
	assert_false(loco.can_dodge())
	loco.tick_dodge_recharge(rest * 0.51)
	assert_eq(loco.dodge_charges, 1, "po odpoczynku wraca jeden")
	loco.tick_dodge_recharge(rest * 1.01)
	assert_eq(loco.dodge_charges, 2, "potem drugi")
	assert_almost_eq(loco.dodge_recharge_ratio(), 1.0, 1e-6)


func test_enemy_dodges_by_the_same_rules() -> void:
	var a := await _arena()
	var e := _enemy(a, Vector3(0.0, 0.05, -20.0), 0.0, &"sword_1h")
	await _frames(1)
	assert_eq(e.locomotion.dodge_charges, LocomotionState.max_dodge_charges(), "AI zaczyna z kompletem")
	e.locomotion.dodge_charges = 0
	e.stamina.current = e.stamina.max_stamina
	assert_eq(e.locomotion.try_trigger_evade(Vector2.DOWN, e.stamina), &"", "AI bez ładunku nie unika")
	await _frames(int(LocomotionState.dodge_recharge_sec() * 60.0) + 5)
	assert_ge(float(e.locomotion.dodge_charges), 1.0, "ładunek AI wraca w grze")
	await _cleanup(a)


func test_dodge_profile_push_flight_landing_same_distance() -> void:
	var loco := LocomotionState.new()
	assert_almost_eq(loco.evade_speed_at(0.0), 0.0, 1e-4, "odbicie od zera: bez teleportacji")
	assert_almost_eq(loco.evade_speed_at(1.0), 0.0, 1e-4, "lądowanie do zera")
	for carry: Vector3 in [Vector3.ZERO, Vector3(0.0, 0.0, -5.2), Vector3(5.2, 0.0, 0.0)]:
		var l := LocomotionState.new()
		l._horiz_vel = carry
		l.try_trigger_evade(Vector2.UP, StaminaSystem.new())
		var d := Vector3.ZERO
		while l.is_evading():
			d += l.step(1.0 / 120.0, Vector2.ZERO, true, 0.0, false) / 120.0
		assert_almost_eq(-d.z, 3.4, 0.12, "dystans 3,4 m niezależnie od prędkości przed unikiem %s" % carry)


# --- W2: blok ---------------------------------------------------------------------------------------------------

func test_block_raise_min_hold_lower_and_cooldown() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	var foe := _dummy(a, Vector3(0.0, 0.05, -1.6), 7)
	var hold := CombatTuning.value("block", "min_hold_sec", 0.0)
	var pause := CombatTuning.value("block", "lower_sec", 0.0) + CombatTuning.value("block", "cooldown_sec", 0.0)
	var prev := 0.0
	for w in MELEE:
		wc.equip_weapon(w)
		wc.block_cooldown_t = 0.0
		p.stamina.reset()
		await _frames(30)
		var raise := wc.block_raise_sec()
		assert_ge(raise, 0.18, "%s: uniesienie czytelne" % w)
		assert_le(raise, 0.25, "%s: ale nie ociężałe" % w)
		assert_ge(raise, prev, "%s: cięższa broń wolniej" % w)
		prev = raise
		await _tap(a, &"blok")  # samo stuknięcie
		assert_true(wc.is_blocking(), "%s: wciśnięcie zaczyna unosić broń" % w)
		assert_false(wc.is_guard_up(), "%s: jeszcze nie chroni" % w)
		assert_eq(p.take_hit(5.0, 7, false, Vector3.BACK, foe)["reaction"], &"blocked", "%s: cios w czasie unoszenia to perfect block" % w)
		var up_at := -1
		var down_at := -1
		for i in range(1, 90):
			await tree.physics_frame
			if up_at < 0 and wc.is_guard_up():
				up_at = i
			if not wc.is_blocking():
				down_at = i
				break
		assert_almost_eq(up_at / 60.0, raise, 0.04, "%s: garda chroni po czasie uniesienia" % w)
		assert_almost_eq((down_at - up_at) / 60.0, hold, 0.04, "%s: najkrótszy blok" % w)
		assert_false(wc.can_block(), "%s: przerwa po opuszczeniu" % w)
		assert_eq(p.take_hit(5.0, 7, false, Vector3.BACK, foe)["reaction"], &"flinch", "%s: opuszczona garda nie chroni" % w)
		# Trzymany Shift w czasie przerwy: broń idzie w górę od razu po niej.
		await _press(a, &"blok")
		assert_false(wc.is_blocking(), "%s: za wcześnie na kolejny blok" % w)
		var again := 1
		while not wc.is_blocking() and again < 90:
			await tree.physics_frame
			again += 1
		assert_almost_eq(again / 60.0, pause, 0.06, "%s: przerwa i bufor trzymania" % w)
		_release(a, &"blok")
		await _frames(45)
	await _cleanup(a)


func test_block_spam_cannot_cover_every_moment() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"sword_1h")
	var pin := a["pin"] as AiCombatInput
	var up := 0
	for i in 600:
		p.stamina.current = p.stamina.max_stamina
		pin.begin_frame()
		if i % 6 == 0:
			pin.tap(&"blok")
		await tree.physics_frame
		up += 1 if wc.is_guard_up() else 0
	assert_lt(up / 600.0, 0.4, "stukanie Shiftem chroni mniej niż 40%% czasu (%.2f)" % (up / 600.0))
	await _cleanup(a)


func test_attack_pressed_in_block_waits_and_still_comes_out() -> void:
	var a := await _arena()
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"sword_1h")
	await _frames(20)
	await _press(a, &"blok")
	await _tap(a, &"attack_light")
	assert_true(wc.is_blocking(), "blok trwa najkrótszy czas")
	var started := false
	for _i in 40:
		await tree.physics_frame
		started = started or wc.is_swinging()
	assert_true(started, "cios z bufora wychodzi z bloku")
	await _cleanup(a)


# --- W5: stamina ------------------------------------------------------------------------------------------------

func test_dagger_costs_clearly_less_stamina() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	assert_almost_eq(p.stamina.max_stamina, 100.0, 1e-3, "bohater poziomu 1")
	var blows := {}
	for w in MELEE:
		wc.equip_weapon(w)
		p.stamina.reset()
		p.stamina.regen_rate_scale = 0.0
		blows[w] = 0
		while wc.try_start_light_attack() and int(blows[w]) < 100:
			blows[w] += 1
			wc.interrupt_attack()
	assert_eq(int(blows[&"sword_1h"]), 14, "pozostałe bronie bez zmian (7 za cios)")
	assert_eq(int(blows[&"axe"]), 14)
	assert_eq(int(blows[&"dagger"]), 33, "sztylet: 33 ciosy zamiast 14 (3 za cios, B263)")
	wc.equip_weapon(&"dagger")
	p.stamina.reset()
	assert_true(wc.try_start_dagger_flurry())
	assert_almost_eq(p.stamina.max_stamina - p.stamina.current, 6.0, 1e-3, "seria czterech ciosów: 6")
	await _cleanup(a)


# --- W6: cios w plecy -------------------------------------------------------------------------------------------

func test_dagger_backstab_without_perk() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	assert_almost_eq(p.progression.perk_stat("backstab_damage"), 0.0, 1e-6, "gracz bez perka")
	var t := _dummy(a, Vector3(0.0, 0.05, -1.5), 5)  # patrzy w -Z, plecami do gracza
	var m := PerkCombat.modify_outgoing(p, t, 100.0, &"dagger")
	assert_eq(m["backstab"], &"behind")
	assert_almost_eq(float(m["damage"]), 150.0, 0.01, "w plecy walczącego: +50%")
	t.calm = true
	m = PerkCombat.modify_outgoing(p, t, 100.0, &"dagger")
	assert_eq(m["backstab"], &"unaware")
	assert_almost_eq(float(m["damage"]), 250.0, 0.01, "w plecy nieświadomego: +150%")
	assert_almost_eq(float(PerkCombat.modify_outgoing(p, t, 100.0, &"sword_1h")["damage"]), 100.0, 0.01, "miecz bez perka bez premii")
	assert_almost_eq(float(PerkCombat.modify_outgoing(p, t, 100.0)["damage"]), 100.0, 0.01, "bełt bez premii sztyletu")
	# Kąt liczony od rzeczywistego obrotu celu: plecy (do 60° od osi) tak, bok i przód nie.
	for deg in range(0, 181, 15):
		t.rotation.y = deg_to_rad(deg)
		var hit := StringName(PerkCombat.modify_outgoing(p, t, 100.0, &"dagger")["backstab"])
		if deg < 60:
			assert_eq(hit, &"unaware", "%d° od pleców: cios w plecy" % deg)
		elif deg > 60:
			assert_eq(hit, &"", "%d° od pleców: zwykły cios" % deg)
	# Perk Obserwacja wzmacnia.
	t.rotation.y = 0.0
	p.progression.level_up(5)
	assert_true(p.progression.allocate_attribute(&"koncentracja", 20 - p.progression.get_attribute(&"koncentracja")), "Koncentracja 20")
	assert_true(p.progression.unlock_perk(&"koncentracja_c1"), "perk Obserwacja")
	assert_almost_eq(float(PerkCombat.modify_outgoing(p, t, 100.0, &"dagger")["damage"]), 260.0, 0.01, "perk dodaje 10%")
	await _cleanup(a)


func test_backstab_on_real_enemy_in_game() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"dagger")
	var e := _enemy(a, Vector3(0.0, 0.05, -1.4), 0.0, &"sword_1h", 12)  # plecami do gracza
	e.set_physics_process(false)
	await _frames(2)
	assert_true(e.is_calm(), "przeciwnik nieświadomy")
	var infos: Array[Dictionary] = []
	wc.hit_info.connect(func(i: Dictionary) -> void: infos.append(i))
	for _k in 2:
		await _tap(a, &"attack_light")
		await _finish_swing(wc)
	assert_ge(float(infos.size()), 2.0, "oba ciosy weszły")
	if infos.size() >= 2:
		assert_eq(infos[0]["backstab"], &"unaware", "pierwszy cios z zaskoczenia")
		assert_eq(infos[1]["backstab"], &"behind", "drugi: przeciwnik już wie")
		assert_almost_eq(float(infos[0]["damage"]), wc.damage_cache.cached_base * 2.5, 0.5)
	assert_eq((p.get_node("CombatFeedback") as CombatFeedback).last_sfx_kind, &"hit_crit", "wyraźny dźwięk ciosu w plecy")
	await _cleanup(a)


# --- W4: cel serii ------------------------------------------------------------------------------------------------

func test_series_keeps_first_target_between_two_neighbours() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"dagger")
	var left := _dummy(a, Vector3(-0.45, 0.05, -1.4), 11)
	var right := _dummy(a, Vector3(0.5, 0.05, -1.4), 12)
	var combos: Array[int] = []
	wc.hit_info.connect(func(i: Dictionary) -> void: combos.append(int(i["combo"])))
	for _k in 4:
		p.stamina.reset()
		await _tap(a, &"attack_light")
		await _finish_swing(wc)
	assert_eq(combos, [1, 2, 3, 4] as Array[int], "combo rośnie na jednym celu")
	assert_eq(left.taken.size() + right.taken.size(), 4)
	assert_true(left.taken.is_empty() or right.taken.is_empty(), "sztylet nie przeskakuje między sąsiadami")
	# Seria PPM dalej na tym samym celu: cztery kroki.
	var first := left if right.taken.is_empty() else right
	var other := right if first == left else left
	await _tap(a, &"attack_heavy")
	await _finish_swing(wc)
	assert_eq(first.taken.size(), 8, "seria PPM: cztery ciosy w ten sam cel")
	assert_eq(wc.combo_tracker.count, 8, "n rośnie o jeden na cios")
	# Cel poza zasięgiem: seria przechodzi na sąsiada i liczy od nowa.
	first.global_position.z = -9.0
	p.stamina.reset()
	await _tap(a, &"attack_light")
	await _finish_swing(wc)
	assert_eq(other.taken.size(), 1, "pierwszy cel poza zasięgiem: trafiony sąsiad")
	assert_eq(wc.combo_tracker.count, 1)
	await _cleanup(a)


func test_wide_swing_hits_both_but_counts_combo_on_first() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"sword_1h")
	var left := _dummy(a, Vector3(-0.4, 0.05, -1.4), 11)
	var right := _dummy(a, Vector3(0.45, 0.05, -1.4), 12)
	for _k in 3:
		p.stamina.reset()
		await _tap(a, &"attack_light")
		await _finish_swing(wc)
	assert_eq(left.taken.size(), 3, "szeroki zamach rani obu")
	assert_eq(right.taken.size(), 3)
	assert_eq(wc.combo_tracker.count, 3, "combo rośnie na celu serii")
	var main := left if wc.combo_tracker.last_target_id == 11 else right
	var side := right if main == left else left
	assert_gt(main.taken[2], main.taken[0], "premia combo na celu serii")
	assert_almost_eq(side.taken[2], side.taken[0], 1e-3, "sąsiad bez premii combo")
	await _cleanup(a)


func test_turning_to_neighbour_changes_target() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	wc.equip_weapon(&"dagger")
	var left := _dummy(a, Vector3(-1.0, 0.05, -1.1), 11)
	var right := _dummy(a, Vector3(1.0, 0.05, -1.1), 12)
	p.rotation.y = deg_to_rad(42.0)
	await _tap(a, &"attack_light")
	await _finish_swing(wc)
	assert_eq(left.taken.size(), 1, "patrzy na lewego")
	p.rotation.y = deg_to_rad(-42.0)
	await _tap(a, &"attack_light")
	await _finish_swing(wc)
	assert_eq(right.taken.size(), 1, "obrót do prawego zmienia cel od razu")
	await _cleanup(a)
