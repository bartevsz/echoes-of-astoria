extends GutTest

## Dynamika walki (24.12, „szybka i agresywna”): budżety opóźnień i tempa ciosów per broń, okna anulowania
## (cios po oknie trafienia, unik → atak), bufor wejścia, blok pod Shiftem (obrażenia, stamina, prędkość),
## pęknięcie gardy (reguły bloku, uniku i brak kontry: test_combat_rules.gd), różnorodność reakcji wrogów, siła uderzenia
## per broń, pamięć działań AI bez powtórek trójek, rosnąca agresja z poziomem, żetony natarcia, zapowiedź
## ciężkiego ciosu, poza bloku, feedback (dźwięk, iskry, kamera) i mapowanie Shift.
## Czasy liczone z danych klipów (długość, tempo, okna z anim_map), nie z zegara — bez zależności od obciążenia.

const MELEE: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe"]
## Budżety [s] od naciśnięcia LPM do pierwszego okna trafienia i do końca (przyciętego) zamachu.
## Przed zmianą (pomiar 24.12): sztylet 0,18 / 0,52, miecz 1H 0,33 / 0,88, miecz 2H 0,40 / 0,97, topór 0,62 / 1,23.
## 23.12: użytkownik chce dłuższych, cięższych zamachów (zapowiedź 200–300 ms przy lekkich): budżety wg tego
## (wcześniej 0,16 / 0,26 / 0,27 / 0,40 i 0,34 / 0,52 / 0,54 / 0,70). TODO(blocker: B46).
const STARTUP_BUDGET := {&"dagger": 0.24, &"sword_1h": 0.28, &"sword_2h": 0.31, &"axe": 0.34}
const SWING_BUDGET := {&"dagger": 0.45, &"sword_1h": 0.60, &"sword_2h": 0.65, &"axe": 0.72}


class Dummy extends Node3D:
	var is_dead := false
	var enemy_id := 4242
	var hits := 0

	func take_hit(_dmg: float, _id: int, _heavy: bool, _dir: Vector3, _a: Node = null, _p: bool = true) -> Dictionary:
		hits += 1
		return {"dealt": _dmg}


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "DynamicsArena"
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
	director._pressure_tick = 1e9
	await _frames(3)
	return {"root": root, "player": player, "pin": pin, "director": director}


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame
	HitStop.reset()
	HitStop.enabled = false


func _wc(a: Dictionary) -> MeleeWeaponController:
	return (a["player"] as PlayerController).weapon_controller as MeleeWeaponController


## Naciśnięcie przycisku na jedną klatkę fizyki.
func _tap(a: Dictionary, action: StringName) -> void:
	var pin := a["pin"] as AiCombatInput
	pin.begin_frame()
	pin.tap(action)
	await tree.physics_frame
	pin.begin_frame()


# --- mapowanie wejścia ---------------------------------------------------------------------------------

func test_block_action_is_shift() -> void:
	assert_true(InputMap.has_action(&"blok"), "akcja blok istnieje")
	var shift := false
	for ev in InputMap.action_get_events(&"blok"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_SHIFT:
			shift = true
	assert_true(shift, "blok = Shift")


# --- tempo: opóźnienia i długość ciosu z danych klipów --------------------------------------------------

func test_startup_and_swing_budgets_per_weapon() -> void:
	var a := await _arena()
	var wc := _wc(a)
	var p := a["player"] as PlayerController
	for w in MELEE:
		wc.equip_weapon(w)
		await _frames(30)
		p.stamina.reset()
		assert_true(wc.try_start_light_attack(), "%s: cios startuje" % w)
		var an := p.body_animator
		var clip := an.get_current_clip()
		var anim := an.anim_player.get_animation(clip)
		var wins := an.get_hit_windows(clip)
		assert_false(wins.is_empty(), "%s: klip %s ma okno trafienia" % [w, clip])
		var startup := an.time_to_window(clip, an.get_current_clip_progress() * anim.length)
		var swing := an.clip_time_to(clip, wc._swing_end_frac * anim.length)
		assert_lt(startup, float(STARTUP_BUDGET[w]), "%s: start do okna trafienia %.0f ms" % [w, startup * 1000.0])
		assert_lt(swing, float(SWING_BUDGET[w]), "%s: czas zamachu %.0f ms" % [w, swing * 1000.0])
		assert_gt(startup, 0.19, "%s: zamach czytelny (co najmniej 200 ms)" % w)
		wc.interrupt_attack()
		an.cancel_action_clip(true)
	await _cleanup(a)


func test_first_motion_latency_within_a_few_frames() -> void:
	var a := await _arena()
	var wc := _wc(a)
	var p := a["player"] as PlayerController
	var an := p.body_animator
	for w in MELEE:
		wc.equip_weapon(w)
		await _frames(45)
		p.stamina.reset()
		var bone := an.skeleton.find_bone("RightHand")
		var base := an.skeleton.get_bone_global_pose(bone).origin
		await _tap(a, &"attack_light")
		var frames := 0
		for i in 12:
			await tree.physics_frame
			frames += 1
			if an.skeleton.get_bone_global_pose(bone).origin.distance_to(base) > 0.02:
				break
		assert_le(frames, 6, "%s: pierwszy ruch dłoni w %d klatkach (przed zmianą 3–12)" % [w, frames])
		wc.interrupt_attack()
		an.cancel_action_clip(true)
	await _cleanup(a)


# --- okna anulowania ---------------------------------------------------------------------------------------

func test_cancel_window_opens_after_last_hit_window_and_before_clip_end() -> void:
	var a := await _arena()
	var wc := _wc(a)
	var p := a["player"] as PlayerController
	for w in MELEE:
		wc.equip_weapon(w)
		await _frames(30)
		p.stamina.reset()
		wc.try_start_light_attack()
		var cancel := wc.cancel_window_sec()
		var an := p.body_animator
		var clip_end := an.anim_player.current_animation_length / an.anim_player.speed_scale
		assert_gt(cancel, 0.0, "%s: okno anulowania istnieje" % w)
		assert_lt(cancel, clip_end * 0.8, "%s: okno anulowania przed końcem klipu" % w)
		assert_lt(wc._swing_cancel_frac, wc._swing_end_frac, "%s: przycięcie po otwarciu anulowania" % w)
		assert_false(wc._in_cancel_window(), "%s: w wykonywaniu ciosu okno jest jeszcze zamknięte" % w)
		var seen_window := false
		var trimmed := false
		for _i in 120:
			await tree.physics_frame
			if wc.hitbox_active:
				seen_window = true
				assert_false(wc._in_cancel_window(), "%s: anulowanie niemożliwe w oknie trafienia" % w)
			elif seen_window and wc._in_cancel_window():
				trimmed = true
				break
		assert_true(seen_window and trimmed, "%s: po oknie trafienia otwiera się anulowanie" % w)
		wc.interrupt_attack()
		an.cancel_action_clip(true)
	await _cleanup(a)


func test_recovery_trimmed_swing_ends_early() -> void:
	var a := await _arena()
	var wc := _wc(a)
	var p := a["player"] as PlayerController
	wc.equip_weapon(&"sword_1h")
	await _frames(30)
	var an := p.body_animator
	p.stamina.reset()
	wc.try_start_light_attack()
	var full := an.anim_player.current_animation_length / an.anim_player.speed_scale
	var before := wc.early_finish_count
	for _i in 120:
		await tree.physics_frame
		if not wc.is_swinging():
			break
	assert_false(wc.is_swinging(), "zamach się skończył")
	assert_eq(wc.early_finish_count, before + 1, "końcówka klipu przycięta (recover_keep)")
	assert_lt(wc._swing_end_frac, 0.95, "koniec zamachu przed końcem klipu")
	assert_gt(full, 0.3, "klip ma realną długość")
	await _cleanup(a)


# --- bufor wejścia ------------------------------------------------------------------------------------------

func test_attack_input_buffer_chains_next_swing_without_second_press() -> void:
	var a := await _arena()
	var wc := _wc(a)
	var p := a["player"] as PlayerController
	var dummy := Dummy.new()
	dummy.add_to_group("enemies")
	(a["root"] as Node).add_child(dummy)
	dummy.global_position = Vector3(0.0, 0.05, -1.6)
	wc.equip_weapon(&"sword_1h")
	await _frames(30)
	p.stamina.reset()
	await _tap(a, &"attack_light")
	for _i in 60:
		await tree.physics_frame
		if wc.hitbox_active:
			break
	assert_true(wc.hitbox_active, "okno trafienia pierwszego ciosu")
	await _tap(a, &"attack_light")  # za wcześnie: w oknie trafienia
	assert_eq(wc.buffered_action, &"light", "wciśnięcie zapamiętane w buforze")
	var chains := wc.chain_cancel_count
	for _i in 60:
		await tree.physics_frame
		if wc.chain_cancel_count > chains:
			break
	assert_gt(wc.chain_cancel_count, chains, "drugi cios wyszedł z bufora po oknie trafienia")
	assert_eq(wc.buffered_action, &"", "bufor zużyty")
	await _cleanup(a)


func test_buffer_expires_after_window() -> void:
	var a := await _arena()
	var wc := _wc(a)
	wc.buffer_action(&"light", CombatTuning.value("input", "buffer_sec", 0.18))
	assert_almost_eq(CombatTuning.value("input", "buffer_sec", 0.0), 0.18, 0.021, "bufor ok. 0,15–0,2 s")
	wc._swing_in_progress = true  # blokuje wykonanie: bufor może tylko wygasnąć
	wc._swing_cancel_frac = 2.0
	await _frames(20)  # ok. 0,33 s
	assert_eq(wc.buffered_action, &"", "bufor wygasł")
	wc._swing_in_progress = false
	await _cleanup(a)


func test_dodge_buffer_and_dodge_cancel_into_attack() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := _wc(a)
	wc.equip_weapon(&"sword_1h")
	await _frames(30)
	p.stamina.reset()
	await _tap(a, &"dodge")
	assert_true(p.locomotion.is_evading(), "unik wystartował")
	await _frames(4)
	assert_false(p.locomotion.can_cancel_evade(), "na początku uniku anulowanie w atak zamknięte")
	# Powtórka dopiero od lądowania (0,72 przebiegu): wciśnięcie tuż przed nim czeka w buforze.
	while p.locomotion.is_evading() and p.locomotion.get_evade_progress() < 0.55:
		await tree.physics_frame
	await _tap(a, &"dodge")
	assert_eq(p.locomotion.dodge_executions, 1, "w locie drugi unik nie wychodzi")
	for _i in 30:
		await tree.physics_frame
		if p.locomotion.dodge_executions >= 2:
			break
	assert_eq(p.locomotion.dodge_executions, 2, "drugi unik z bufora od lądowania pierwszego")
	# Unik → atak: po połowie przebiegu LPM anuluje unik.
	for _i in 40:
		await tree.physics_frame
		if p.locomotion.can_cancel_evade():
			break
	assert_true(p.locomotion.can_cancel_evade(), "po połowie uniku można anulować")
	var chains := wc.chain_cancel_count
	await _tap(a, &"attack_light")
	await _frames(2)
	assert_false(p.locomotion.is_evading(), "unik anulowany atakiem")
	assert_true(wc.is_swinging(), "cios wyszedł z uniku")
	assert_gt(wc.chain_cancel_count, chains, "anulowanie policzone")
	await _cleanup(a)


# --- blok ------------------------------------------------------------------------------------------------------

func _hold_block(a: Dictionary) -> void:
	var pin := a["pin"] as AiCombatInput
	pin.begin_frame()
	pin.press(&"blok")
	await _frames(1)
	pin.begin_frame()
	await _frames(27)  # zwykły blok: po uniesieniu broni (najdłużej topór: 0,25 s) i po oknie perfect block (0,15 s)


func test_block_reduces_damage_uses_stamina_and_slows_movement() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := _wc(a)
	wc.equip_weapon(&"sword_1h")
	await _frames(20)
	var attacker := Node3D.new()
	(a["root"] as Node).add_child(attacker)
	attacker.global_position = Vector3(0.0, 0.05, -2.0)  # przed graczem (patrzy w −Z)
	var scale := p.progression.incoming_damage_scale(&"physical")
	# Bez bloku: pełne obrażenia.
	var hp0 := p.current_hp
	p.take_hit(30.0, 9, false, Vector3(0, 0, 1), attacker, false)
	assert_almost_eq(hp0 - p.current_hp, 30.0 * scale, 1e-3, "bez bloku pełne obrażenia")
	p.current_hp = p.max_hp
	await _hold_block(a)
	assert_true(wc.is_blocking(), "Shift trzymany = blok")
	var st0 := p.stamina.current
	hp0 = p.current_hp
	var res := p.take_hit(30.0, 9, false, Vector3(0, 0, 1), attacker, false)
	assert_eq(res["reaction"], &"blocked", "trafienie zablokowane")
	assert_almost_eq(hp0 - p.current_hp, 30.0 * scale * CombatTuning.value("block", "damage_mult", 0.2), 1e-3, "blok zmniejsza obrażenia do 20%")
	assert_almost_eq(st0 - p.stamina.current, CombatTuning.value("block", "stamina_light", 9.0), 1e-3, "blok kosztuje staminę")
	assert_eq(wc.block_absorbed_count, 1)
	# Cios od tyłu nie jest blokowany.
	attacker.global_position = Vector3(0.0, 0.05, 2.0)
	hp0 = p.current_hp
	p.take_hit(30.0, 9, false, Vector3(0, 0, -1), attacker, false)
	assert_almost_eq(hp0 - p.current_hp, 30.0 * scale, 1e-3, "blok chroni tylko z przodu")
	# Ruch w bloku wolniejszy.
	assert_almost_eq(p.locomotion.speed_scale, CombatTuning.value("block", "speed_mult", 0.55) * p.progression.move_speed_scale(), 0.02, "blok spowalnia ruch")
	await _cleanup(a)


func test_block_poses_arms_and_releases() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := _wc(a)
	for w in MELEE:
		wc.equip_weapon(w)
		await _frames(20)
		await _hold_block(a)
		await _frames(12)
		assert_true(p.body_animator.is_block_pose(), "%s: poza bloku (guard_cover)" % w)
		assert_gt(p.body_animator.overlay.influence, 0.9, "%s: poza bloku w pełni nałożona" % w)
		var pin := a["pin"] as AiCombatInput
		pin.begin_frame()
		pin.release(&"blok")
		await _frames(20)
		assert_false(wc.is_blocking(), "%s: puszczenie Shift kończy blok" % w)
		assert_lt(p.body_animator.overlay.influence if p.body_animator.overlay != null else 0.0, 0.05, "%s: poza bloku zdjęta" % w)
	await _cleanup(a)


func test_guard_break_on_heavy_and_when_stamina_runs_out() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := _wc(a)
	wc.equip_weapon(&"sword_1h")
	await _frames(20)
	var attacker := Node3D.new()
	(a["root"] as Node).add_child(attacker)
	attacker.global_position = Vector3(0.0, 0.05, -2.0)
	var scale := p.progression.incoming_damage_scale(&"physical")
	# Ciężki cios łamie gardę: pełne obrażenia, zakaz bloku, stamina 0.
	await _hold_block(a)
	await _frames(20)  # garda w pełni uniesiona
	var hp0 := p.current_hp
	var res := p.take_hit(40.0, 9, true, Vector3(0, 0, 1), attacker, false)
	assert_eq(res["reaction"], &"guard_break", "ciężki cios łamie gardę")
	assert_almost_eq(hp0 - p.current_hp, 40.0 * scale, 1e-3, "złamana garda = pełne obrażenia")
	assert_false(wc.is_blocking(), "blok przerwany")
	assert_gt(wc.guard_broken_t, 0.0, "chwilowy zakaz bloku")
	assert_almost_eq(p.stamina.current, 0.0, 1e-4, "stamina wyzerowana")
	assert_false(wc.can_block(), "nie wolno bloku po złamaniu")
	# Brak staminy na pochłonięcie lekkiego ciosu = też guard break.
	wc.guard_broken_t = 0.0
	p.stamina.reset()
	p.stamina.current = 12.0
	wc._block_latch = false
	var pin := a["pin"] as AiCombatInput
	pin.begin_frame()
	pin.release(&"blok")
	await _frames(3)
	await _hold_block(a)
	await _frames(40)
	assert_true(wc.is_blocking(), "blok z resztką staminy")
	for _i in 40:
		if wc.is_guard_up() and not wc.is_perfect_block_moment():
			break
		await _frames(1)
	p.stamina.current = 4.0
	var res2 := p.take_hit(10.0, 9, false, Vector3(0, 0, 1), attacker, false)
	assert_eq(res2["reaction"], &"guard_break", "za mało staminy na blok = pęknięcie gardy")
	await _cleanup(a)


func test_enemy_blocks_with_same_component_and_guard_break_staggers() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	pl.god_mode = true
	var e := d.spawn_at(Vector3(0.0, 0.05, -2.0), PI, WeaponDatabase.SWORD_1H, 7, 3)
	e.god_mode = false
	await _frames(5)
	var wc := e.weapon_controller as MeleeWeaponController
	assert_true(wc.can_block(), "przeciwnik może blokować tym samym komponentem")
	e.target = pl
	e._start_guard(1.0, false)
	await _frames(26)  # AI unosi gardę jak gracz (miecz: 0,20 s), potem mija okno perfect block (0,15 s)
	assert_true(wc.is_blocking(), "AI trzyma blok (wirtualny Shift)")
	assert_eq(e.tactic, EnemyCombatant.Tactic.GUARD)
	var hp0 := e.current_hp
	e.take_hit(30.0, pl.attacker_id, false, Vector3(0, 0, 1), pl, true)
	assert_eq(wc.block_absorbed_count, 1, "blok przeciwnika pochłonął cios gracza")
	assert_gt(hp0 - e.current_hp, 0.0)
	assert_lt(hp0 - e.current_hp, 30.0 * 0.3, "obrażenia po bloku przeciwnika")
	e.take_hit(30.0, pl.attacker_id, true, Vector3(0, 0, 1), pl, true)
	assert_eq(wc.guard_break_count, 1, "ciężki cios łamie gardę przeciwnika")
	assert_false(wc.is_blocking())
	await _cleanup(a)


# --- reakcje i siła uderzenia ---------------------------------------------------------------------------------

func test_reaction_variety_over_100_hits() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	var wc := _wc(a)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261224
	var hist := {}
	var weapons: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe"]
	for wi in 4:
		wc.equip_weapon(weapons[wi])
		var e := d.spawn_at(Vector3(0.0, 0.05, -30.0 - 5.0 * wi), 0.0, WeaponDatabase.SWORD_1H, 5 + wi, 11 + wi)
		e.god_mode = true
		await _frames(2)
		for _h in 25:
			e._down_t = 0.0
			e._stun = 0.0
			e._cover_t = 0.0
			e.last_reaction = &""
			var heavy := rng.randf() < 0.3
			var dir := Vector3(rng.randf_range(-1.0, 1.0), 0.0, rng.randf_range(-1.0, 1.0)).normalized()
			e.take_hit(120.0, pl.attacker_id, heavy, dir, pl, false)
			var key := String(e.last_reaction) if e.last_reaction != &"" else ("hit_heavy" if heavy else "hit_light")
			hist[key] = int(hist.get(key, 0)) + 1
			await _frames(36)
	assert_ge(float(hist.size()), 8.0, "min. 8 różnych reakcji w 100 trafieniach: %s" % [hist])
	var top := 0
	for k in hist:
		top = maxi(top, int(hist[k]))
	assert_lt(float(top), 55.0, "żadna reakcja nie dominuje (max %d z 100)" % top)
	await _cleanup(a)


func test_impact_scales_with_weapon_weight() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	var wc := _wc(a)
	var knocks := {}
	var poise := {}
	for w in [&"dagger", &"sword_1h", &"axe"]:
		wc.equip_weapon(w)
		var e := d.spawn_at(Vector3(0.0, 0.05, -40.0), 0.0, WeaponDatabase.SWORD_1H, 7, 5)
		e.god_mode = true
		await _frames(3)
		e._knockback_vel = Vector3.ZERO
		e.poise.reset()
		e.take_hit(100.0, pl.attacker_id, false, Vector3(0, 0, -1), pl, false)
		knocks[w] = e._knockback_vel.length()
		poise[w] = e.poise.value
	assert_gt(float(knocks[&"axe"]), float(knocks[&"sword_1h"]) * 1.2, "topór odrzuca mocniej niż miecz")
	assert_gt(float(knocks[&"sword_1h"]), float(knocks[&"dagger"]) * 1.2, "miecz mocniej niż sztylet")
	assert_gt(float(poise[&"axe"]), float(poise[&"dagger"]) * 1.4, "topór mocniej zachwiewa niż sztylet")
	await _cleanup(a)


func test_higher_level_enemy_is_steadier_and_more_aggressive() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var lo := d.spawn_at(Vector3(0.0, 0.05, -40.0), 0.0, WeaponDatabase.SWORD_1H, 5, 1)
	var hi := d.spawn_at(Vector3(5.0, 0.05, -40.0), 0.0, WeaponDatabase.SWORD_1H, 10, 1)
	for e in [lo, hi]:
		e.personality.aggression = 0.5
		e.personality.fear_time = 0.0
		e.personality.rage_time = 0.0
	assert_gt(hi.aggression_level(), lo.aggression_level() + 0.15, "poziom 10 agresywniejszy niż 5 przy tym samym charakterze")
	var timid := d.spawn_at(Vector3(10.0, 0.05, -40.0), 0.0, WeaponDatabase.SWORD_1H, 10, 1)
	timid.personality.aggression = 0.1
	timid.personality.fear_time = 0.0
	timid.personality.rage_time = 0.0
	assert_lt(timid.aggression_level(), hi.aggression_level(), "charakter też się liczy")
	lo.personality.rage_time = 5.0
	assert_gt(lo.aggression_level(), 0.5, "wściekłość podnosi agresję")
	# Wyższy poziom słabiej traci równowagę od tego samego ciosu.
	lo.personality.rage_time = 0.0
	lo._last_hit_heavy = false
	hi._last_hit_heavy = false
	assert_lt(hi._hit_weight(), lo._hit_weight(), "poziom 10 odporniejszy na zachwianie")
	await _cleanup(a)


# --- AI: pamięć działań, tokeny, zapowiedź -----------------------------------------------------------------------

func test_memory_never_picks_same_triple_twice_in_a_row() -> void:
	var mem := AiTacticMemory.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var seq: Array = []
	for _i in 4000:
		var k := mem.pick({&"light": 0.6, &"heavy": 0.25, &"press": 0.3, &"guard": 0.2}, rng)
		seq.append(k)
	var st := AiTacticMemory.repeat_stats(seq)
	assert_eq(float(st["immediate_rate"]), 0.0, "zero identycznych trójek z rzędu w 4000 wyborach")
	var uniq := {}
	for k in seq:
		uniq[k] = true
	assert_eq(uniq.size(), 4, "wszystkie opcje nadal wybierane")
	# Pojedyncza opcja: wybór nadal możliwy, gdy powtórka byłaby jedyną drogą.
	var m2 := AiTacticMemory.new()
	for _i in 6:
		m2.record(&"x")
	assert_true(m2.would_repeat(&"x"), "x x x x x x = zakazana szósta")
	assert_eq(m2.pick({&"x": 1.0}, rng), &"", "gdy jedyna opcja jest zakazana — brak wyboru zamiast powtórki")


func test_duel_action_stream_has_low_repetition() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	pl.god_mode = true
	var e := d.spawn_at(Vector3(0.0, 0.05, -4.0), PI, WeaponDatabase.SWORD_1H, 8, 6)
	e.god_mode = true
	var swings := 0
	for i in 1800:  # ok. 30 s
		pin.begin_frame()
		pl.stamina.reset()
		var to := e.global_position - pl.global_position
		to.y = 0.0
		if to.length() > 0.1:
			pl.rotation.y = atan2(-to.x, -to.z)
		if i % 55 == 0 and to.length() < 2.8:
			pin.tap(&"attack_light")
			swings += 1
		await tree.physics_frame
	var hist := e.memory.history
	assert_gt(float(hist.size()), 8.0, "przeciwnik podejmował działania (%d)" % hist.size())
	var st := AiTacticMemory.repeat_stats(hist)
	assert_le(float(st["immediate_rate"]), 0.10, "powtórzenia trójek z rzędu w pojedynku: %s" % [st])
	assert_le(float(st["repeat_rate"]), 0.30, "powtarzalność trójek w pojedynku: %s" % [st])
	await _cleanup(a)


func test_attack_tokens_limit_simultaneous_attackers() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	pl.god_mode = true
	var limit := int(EnemyCombatant.bcfg("tactics").get("max_attackers", 2))
	var es: Array[EnemyCombatant] = []
	for i in 6:
		var ang := float(i) * TAU / 6.0
		var e := d.spawn_at(Vector3(sin(ang) * 4.5, 0.05, cos(ang) * 4.5), ang + PI, WeaponDatabase.SWORD_1H, 8, 20 + i)
		e.god_mode = true
		e.target = pl
		e.awareness = 1.0
		e._since_seen = 0.0
		e._spotted_once = true
		e.last_known_pos = pl.global_position
		e._set_brain(EnemyCombatant.Brain.CHASE)
		e._set_tactic(EnemyCombatant.Tactic.APPROACH, 0.0)
		es.append(e)
	var max_holders := 0
	var max_swinging := 0
	var total_attacks := 0
	for _i in 900:
		await tree.physics_frame
		var holders := 0
		var swinging := 0
		for e in es:
			if e.holds_attack_slot():
				holders += 1
			if (e.weapon_controller as MeleeWeaponController).is_swinging():
				swinging += 1
		max_holders = maxi(max_holders, holders)
		max_swinging = maxi(max_swinging, swinging)
	for e in es:
		total_attacks += e.attacks_started
	assert_le(max_holders, limit, "żetony: naraz najwyżej %d trzymających (było %d)" % [limit, max_holders])
	assert_le(max_swinging, limit, "naraz najwyżej %d atakujących zamachem (było %d)" % [limit, max_swinging])
	assert_gt(total_attacks, 2, "mimo limitu grupa atakuje (%d ataków)" % total_attacks)
	await _cleanup(a)


func test_flank_hint_prefers_the_free_side() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	var e1 := d.spawn_at(Vector3(3.0, 0.05, 0.0), 0.0, WeaponDatabase.SWORD_1H, 8, 1)
	var e2 := d.spawn_at(Vector3(3.0, 0.05, 2.0), 0.0, WeaponDatabase.SWORD_1H, 8, 2)
	for e in [e1, e2]:
		e.target = pl
		e._set_brain(EnemyCombatant.Brain.CHASE)
	var s1 := d.circle_side_hint(e1)
	var s2 := d.circle_side_hint(e2)
	assert_ne(s1, 0.0, "sąsiad obok = podpowiedź strony")
	assert_eq(s1, -s2, "dwaj sąsiedzi krążą w przeciwne strony (flankowanie)")
	await _cleanup(a)


func test_heavy_attack_has_telegraph_glint_and_sound() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	pl.god_mode = true
	var cfg := EnemyCombatant.config()
	var saved: Variant = cfg.get("heavy_chance")
	cfg["heavy_chance"] = 1.0
	var e := d.spawn_at(Vector3(0.0, 0.05, -1.7), PI, WeaponDatabase.SWORD_1H, 8, 3)
	e.god_mode = true
	e.target = pl
	e.awareness = 1.0
	e._since_seen = 0.0
	e._spotted_once = true
	e._set_brain(EnemyCombatant.Brain.CHASE)
	e._set_tactic(EnemyCombatant.Tactic.PRESS, 0.0)
	e._attack_cd = 0.0
	for _i in 240:
		await tree.physics_frame
		if e.telegraphs_started > 0:
			break
	cfg["heavy_chance"] = saved
	assert_gt(e.telegraphs_started, 0, "ciężki atak poprzedza zapowiedź (licznik; bez połysku i dźwięku)")
	assert_false(CombatFeedback._wav_cache.has(&"telegraph"), "bez dźwięku zapowiedzi (decyzja użytkownika 23.12)")
	await _cleanup(a)


func test_ai_blocks_reactively_and_punishes_whiffs() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var pl := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	pl.god_mode = true
	var e := d.spawn_at(Vector3(0.0, 0.05, -2.0), PI, WeaponDatabase.SWORD_1H, 6, 9)
	e.god_mode = true
	e.target = pl
	e.awareness = 1.0
	e._since_seen = 0.0
	e._spotted_once = true
	e._set_brain(EnemyCombatant.Brain.CHASE)
	e._set_tactic(EnemyCombatant.Tactic.CIRCLE, 3.0)
	e._attack_cd = 100.0
	var saved: Dictionary = EnemyCombatant.config()["evasion"].duplicate(true)
	(EnemyCombatant.config()["evasion"] as Dictionary)["dodge_chance"] = 0.0
	(EnemyCombatant.config()["evasion"] as Dictionary)["heavy_dodge_chance"] = 0.0
	var tc := EnemyCombatant.config()["behaviour"]["tactics"] as Dictionary
	var saved_react: Variant = tc.get("guard_react_chance")
	tc["guard_react_chance"] = 5.0
	for i in 900:
		e._evade_cd = 0.0
		e._guard_cd = 0.0
		e.stamina.reset()
		pin.begin_frame()
		pl.stamina.reset()
		if i % 40 == 0:
			pin.tap(&"attack_light")
		await tree.physics_frame
	tc["guard_react_chance"] = saved_react
	EnemyCombatant.config()["evasion"] = saved
	assert_gt(e.blocks_started, 0, "przeciwnik blokuje zamachy gracza")
	await _cleanup(a)


# --- feedback ----------------------------------------------------------------------------------------------------------

func test_sfx_kind_differs_per_weapon_weight_and_crit() -> void:
	var kinds := {}
	for w in MELEE:
		for heavy in [false, true]:
			kinds[CombatFeedback.sfx_kind_for(&"hit_heavy" if heavy else &"hit_light", w, heavy, false)] = true
	kinds[CombatFeedback.sfx_kind_for(&"hit_light", &"axe", false, true)] = true
	assert_ge(float(kinds.size()), 6.0, "co najmniej 6 odmian dźwięku trafienia: %s" % [kinds.keys()])
	assert_ne(CombatFeedback.sfx_kind_for(&"hit_light", &"dagger", false, false), CombatFeedback.sfx_kind_for(&"hit_light", &"axe", false, false), "sztylet i topór brzmią inaczej")
	assert_eq(CombatFeedback.sfx_kind_for(&"hit_heavy", &"axe", true, true), &"hit_crit", "krytyk ma własny dźwięk")
	for k in [&"block", &"guard_break", &"hit_crit", &"hit_stab", &"hit_slash_light", &"hit_slash_heavy", &"hit_chop_light", &"hit_chop_heavy"]:
		CombatFeedback._ensure_wavs_built()
		assert_true(CombatFeedback._wav_cache.has(k), "dźwięk %s istnieje" % k)
	assert_false(CombatFeedback._wav_cache.has(&"parry"), "dźwięk parry usunięty razem z kontrą (W3)")


func test_hitstop_longer_for_heavier_weapons() -> void:
	HitStop.load_config(true)
	var d_dagger := HitStop.duration_for(false, false, &"dagger")
	var d_sword := HitStop.duration_for(false, false, &"sword_1h")
	var d_axe := HitStop.duration_for(false, false, &"axe")
	assert_lt(d_dagger, d_sword, "sztylet krótszy hit-stop niż miecz")
	assert_lt(d_sword, d_axe, "topór najdłuższy")
	assert_gt(HitStop.duration_for(true, false, &"sword_2h"), HitStop.duration_for(false, false, &"sword_2h"), "ciężki dłuższy niż lekki")
	assert_gt(HitStop.duration_for(true, true, &"axe"), 0.1, "krytyk toporem jest „mięsisty” (> 100 ms)")


func test_feedback_camera_and_particles() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var fb := p.get_node("CombatFeedback") as CombatFeedback
	HitStop.enabled = true
	# Lekkie trafienie: słaby FOV punch; ciężkie i krytyk: mocny.
	var cam := p.fpp_camera
	cam.fov_punch_deg = 0.0
	cam._fov_punch_vel = 0.0
	fb.trigger_combat_feedback(&"hit_light", Vector3(0, 1, -1), 0.0, {"weapon_id": &"sword_1h", "heavy": false, "dir": Vector3(0, 0, -1), "attacker": p})
	var light_vel := cam._fov_punch_vel
	HitStop.reset()
	cam._fov_punch_vel = 0.0
	fb.trigger_combat_feedback(&"hit_heavy", Vector3(0, 1, -1), 0.0, {"weapon_id": &"axe", "heavy": true, "crit": true, "dir": Vector3(0, 0, -1), "attacker": p})
	var heavy_vel := cam._fov_punch_vel
	HitStop.reset()
	assert_gt(heavy_vel, light_vel * 3.0, "FOV punch: krytyk toporem >> lekki cios mieczem (%.2f vs %.2f)" % [heavy_vel, light_vel])
	assert_gt(cam._shake_t, 0.0, "subtelny wstrząs ekranu po trafieniu")
	assert_gt(fb.camera_impact_count, 1)
	# Iskry wzdłuż kierunku ciosu.
	fb.trigger_combat_feedback(&"block", Vector3(0, 1, -1), 0.0, {"weapon_id": &"sword_1h", "dir": Vector3(1, 0, 0), "attacker": p})
	assert_true(fb.last_spark_metal, "blok rzuca metalowe iskry")
	assert_eq(fb.last_spark_dir, Vector3(1, 0, 0), "iskry lecą wzdłuż kierunku ciosu")
	assert_eq(fb.last_sfx_kind, &"block", "blok ma własny dźwięk")
	fb.trigger_combat_feedback(&"hit_light", Vector3(0, 1, -1), 0.0, {"weapon_id": &"dagger", "dir": Vector3(0, 0, -1), "attacker": p})
	assert_false(fb.last_spark_metal, "trafienie w ciało rzuca krew, nie iskry")
	HitStop.reset()
	await _cleanup(a)


func test_dodge_plays_push_off_and_landing_steps() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var before := p.world_sfx.footstep_count
	var swings := p.world_sfx.swing_count
	await _tap(a, &"dodge")
	await _frames(16)
	assert_eq(p.world_sfx.footstep_count, before + 1, "krok przy odbiciu")
	await _frames(20)
	assert_eq(p.world_sfx.footstep_count, before + 2, "krok przy lądowaniu")
	assert_eq(p.world_sfx.swing_count, swings, "unik bez świstu")
	await _cleanup(a)


func test_movement_reverses_quickly_during_attack() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	var wc := _wc(a)
	wc.equip_weapon(&"sword_1h")
	await _frames(20)
	pin.move = Vector2(1.0, 0.0)
	await _frames(40)
	pin.begin_frame()
	pin.tap(&"attack_light")
	await _frames(6)
	pin.move = Vector2(-1.0, 0.0)
	var flipped := -1
	for i in 30:
		await tree.physics_frame
		pin.begin_frame()
		if (p.global_transform.basis.inverse() * p.velocity).x < -0.5:
			flipped = i + 1
			break
	assert_gt(flipped, 0, "kierunek ruchu da się odwrócić w trakcie ciosu")
	assert_le(flipped, 9, "odwrócenie kierunku w %d klatkach (≤ 150 ms; przed zmianą 12)" % flipped)
	pin.move = Vector2.ZERO
	await _cleanup(a)
