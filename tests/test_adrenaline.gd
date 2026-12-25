extends GutTest

## W7 (25.12): reguły adrenaliny gracza (data/combat_feel.json, sekcja "adrenaline").

const Adrenaline := preload("res://scripts/player/adrenaline.gd")
const Rules := preload("res://tests/test_combat_rules.gd")


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60.0, 1.0, 60.0)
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


func test_gain_and_chain_decay() -> void:
	var a := Adrenaline.new()
	assert_eq(a.value, 0.0, "start od zera")
	a.hit_dealt(false)
	assert_almost_eq(a.value, 12.0, 0.001, "lekki +12")
	a.hit_dealt(false)
	assert_almost_eq(a.value, 12.0 + 12.0 * 0.85, 0.001, "drugi w serii -15%")
	a.hit_dealt(true)
	assert_almost_eq(a.value, 22.2 + 20.0 * 0.85 * 0.85, 0.001, "trzeci, ciężki")
	a.tick(2.6, 50.0)
	var before := a.value
	a.hit_dealt(true)
	assert_almost_eq(a.value, before + 20.0, 0.001, "po przerwie 2,5 s seria od nowa")
	for i in 40:
		a.hit_dealt(false)
	assert_eq(a.value, 100.0, "sufit 100")


func test_blocked_hit_gives_nothing() -> void:
	var a := Adrenaline.new()
	a.hit_dealt(true, true)
	assert_eq(a.value, 0.0)
	assert_eq(a.chain, 0)


func test_received_hit_and_chain_reset() -> void:
	var a := Adrenaline.new()
	a.value = 60.0
	a.chain = 4
	a.hit_received()
	assert_almost_eq(a.value, 35.0, 0.001, "-25")
	assert_eq(a.chain, 0, "cios przerywa serię")
	a.hit_received()
	a.hit_received()
	assert_eq(a.value, 0.0, "nie spada poniżej zera")


func test_decay_after_four_seconds() -> void:
	var a := Adrenaline.new()
	a.value = 50.0
	a.note_combat()
	a.tick(3.9, 50.0)
	assert_eq(a.value, 50.0, "przed 4 s bez spadku")
	a.tick(1.1, 50.0)
	assert_almost_eq(a.value, 40.0, 0.001, "1 s po progu = -10")
	a.note_combat()
	a.tick(2.0, 50.0)
	assert_almost_eq(a.value, 40.0, 0.001, "walka zatrzymuje spadek")


func test_exhaustion_rules() -> void:
	var a := Adrenaline.new()
	a.value = 100.0
	a.tick(0.1, 5.0)
	assert_false(a.is_exhausted(), "jest stamina: brak kary")
	a.value = 90.0
	a.tick(0.1, 0.0)
	assert_false(a.is_exhausted(), "adrenalina niepełna: brak kary")
	a.value = 100.0
	a.tick(0.1, 0.0)
	assert_true(a.is_exhausted())
	assert_eq(a.value, 0.0, "adrenalina od razu 0")
	assert_almost_eq(a.move_mult(), 0.6, 0.001)
	a.value = 100.0
	a.tick(1.0, 0.0)
	assert_almost_eq(a.exhaust_t, 2.0, 0.001, "nie odpala się drugi raz w trakcie")
	a.value = 0.0
	a.tick(2.1, 0.0)
	assert_false(a.is_exhausted(), "po 3 s koniec")
	assert_eq(a.move_mult(), 1.0)


func test_regen_bonus_without_double_count() -> void:
	var st := StaminaSystem.new()
	st.set_modifiers(1.0, 1.2, 1.0, 1)
	var a := Adrenaline.new()
	a.value = 100.0
	st.adrenaline_regen_scale = a.regen_scale()
	st.try_consume(80.0)
	st.regen_timer = 0.0
	st.update(1.0)
	assert_almost_eq(st.current, 20.0 + 25.0 * 1.2 * 1.3, 0.01, "perk x adrenalina, raz")
	st.set_modifiers(1.0, 1.2, 1.0, 1)
	assert_almost_eq(st.adrenaline_regen_scale, 1.3, 0.001, "modyfikatory progresji nie kasują premii")
	a.value = 50.0
	assert_almost_eq(a.regen_scale(), 1.15, 0.001, "proporcjonalnie")
	st.reset()
	assert_eq(st.adrenaline_regen_scale, 1.0)


func test_player_wiring_hits_block_death() -> void:
	var w := await _arena()
	var p := w["player"] as PlayerController
	var wc := w["wc"] as MeleeWeaponController
	var d := Rules.Dummy.new()
	(w["root"] as Node).add_child(d)
	wc._emit_hit_info(d, {"dealt": 10.0}, false, 1, true, &"bolt", Vector3.ZERO)
	assert_almost_eq(p.adrenaline.value, 12.0, 0.001, "trafienie (bełt jak lekki)")
	wc._emit_hit_info(d, {"dealt": 2.0, "reaction": &"blocked"}, true, 1, true, &"melee", Vector3.ZERO)
	wc._emit_hit_info(d, {"dealt": 0.0, "reaction": &"avoided"}, true, 1, true, &"melee", Vector3.ZERO)
	wc._emit_hit_info(d, {"damage": 0.0, "is_dead": true}, true, 1, true, &"melee", Vector3.ZERO)
	assert_almost_eq(p.adrenaline.value, 12.0, 0.001, "blok, unik i martwe ciało: nic")
	p.adrenaline.value = 80.0
	p.god_mode = true
	p.receive_enemy_attack(10.0)
	assert_almost_eq(p.adrenaline.value, 55.0, 0.001, "otrzymany cios -25")
	p.grant_brief_invulnerability(0.5)
	p.receive_enemy_attack(10.0)
	assert_almost_eq(p.adrenaline.value, 55.0, 0.001, "nietykalność: nic")
	p.brief_invulnerability_timer = 0.0
	p.god_mode = false
	p.adrenaline.value = 70.0
	p.take_hit(1.0e7, 5, false, Vector3.FORWARD)
	assert_true(p.is_dead)
	assert_eq(p.adrenaline.value, 0.0, "śmierć czyści")
	p.adrenaline.value = 30.0
	p.adrenaline.exhaust_t = 2.0
	p.revive()
	assert_eq(p.adrenaline.value, 0.0)
	assert_false(p.adrenaline.is_exhausted(), "odrodzenie czyści")
	await _cleanup(w)


func test_blocked_and_perfect_block_cost_nothing() -> void:
	var w := await _arena()
	var p := w["player"] as PlayerController
	var wc := w["wc"] as MeleeWeaponController
	var pin := w["pin"] as AiCombatInput
	var foe := Node3D.new()
	(w["root"] as Node).add_child(foe)
	foe.global_position = Vector3(0.0, 0.0, -1.5)
	pin.begin_frame()
	pin.press(&"blok")
	await _frames(20)
	p.adrenaline.value = 60.0
	p.receive_enemy_attack(10.0, foe, false)
	assert_true(p.last_block_result in [&"block", &"perfect_block"], "blok: %s" % p.last_block_result)
	assert_eq(p.adrenaline.value, 60.0)
	await _frames(40)
	p.receive_enemy_attack(10.0, foe, false)
	assert_eq(p.last_block_result, &"block")
	assert_eq(p.adrenaline.value, 60.0)
	assert_true(wc.is_guard_up())
	await _cleanup(w)


func test_exhausted_player_cannot_dodge_or_heavy_but_attacks_and_blocks() -> void:
	var w := await _arena()
	var p := w["player"] as PlayerController
	var wc := w["wc"] as MeleeWeaponController
	var pin := w["pin"] as AiCombatInput
	wc.equip_weapon(&"sword_1h")
	await _frames(60)
	var base_speed := p.locomotion.speed_scale
	p.adrenaline.value = 100.0
	p.stamina.current = 0.0
	p.stamina.regen_timer = 99.0
	await _frames(2)
	assert_true(p.adrenaline.is_exhausted())
	assert_almost_eq(p.locomotion.speed_scale, base_speed * 0.6, 0.001, "wolniejszy chód")
	p.stamina.current = 100.0
	assert_false(wc.try_begin_heavy_charge(), "bez ciężkiego")
	var charges := p.locomotion.dodge_charges
	pin.begin_frame()
	pin.press(&"dodge")
	await _frames(1)
	pin.begin_frame()
	await _frames(1)
	assert_false(p.locomotion.is_evading(), "bez uniku")
	assert_eq(p.locomotion.dodge_charges, charges)
	assert_true(wc.try_start_light_attack(), "lekki działa")
	await _frames(60)
	pin.begin_frame()
	pin.press(&"blok")
	await _frames(20)
	assert_true(wc.is_guard_up(), "blok działa")
	pin.release(&"blok")
	await _frames(200)
	assert_false(p.adrenaline.is_exhausted())
	assert_true(wc.try_begin_heavy_charge(), "po wyczerpaniu ciężki wraca")
	await _cleanup(w)


func test_hud_meter_and_exhaustion() -> void:
	var w := await _arena()
	var p := w["player"] as PlayerController
	var hud := (load("res://scenes/ui/basic_hud.tscn") as PackedScene).instantiate() as BasicHUD
	(w["root"] as Node).add_child(hud)
	await tree.process_frame
	hud.bind_player(p)
	var meter: Control = hud.adrenaline_meter
	meter.advance(1.0)
	assert_eq(meter.modulate.a, 0.0, "przy zerze schowany")
	p.adrenaline.value = 100.0
	meter.advance(1.0)
	assert_eq(meter.modulate.a, 1.0)
	assert_eq(meter.label.text, "PEŁNA ADRENALINA")
	assert_true(hud.feed.offset_top >= meter.offset_bottom, "pole akcji pod paskiem")
	p.adrenaline.exhaust_t = 3.0
	hud.refresh_exhaustion()
	assert_eq(hud.stamina_value_label.text, "WYCZERPANIE")
	assert_true(hud.stamina_bar.self_modulate.r < 0.6)
	p.adrenaline.exhaust_t = 0.0
	hud.refresh_exhaustion()
	assert_true(String(hud.stamina_value_label.text).contains("/"))
	await _cleanup(w)
