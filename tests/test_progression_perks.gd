extends GutTest

## Zdolności.md i Perki.md (22.12): poziomy 1–50 i doświadczenie, 7 zdolności 10–70, perki za punkty nauki
## (kolejność, wymagania, add/set), krytyki i Taktyka, żywioły (DOT bez kumulacji, spowolnienie, zamrożenie,
## eksplozja), zastraszenie, Niezłomność, redukcja obrażeń, kondycja, ruch i unik, blokada broni Siłą,
## XP za zabójstwa, okno postaci (klawisz C) i blokada wejścia gracza.

const DUMMY_SRC := """
extends Node3D
var current_hp: float = 1000.0
var max_hp: float = 1000.0
var is_dead: bool = false
var status_speed_scale: float = 1.0
var enemy_level: int = 1
var is_boss: bool = false
var frightened: Array = []
var hits: Array = []
var status_hits: Array = []
var ticks: int = 0
func _physics_process(_d: float) -> void:
	ticks += 1
func take_hit(dmg: float, _id: int, _heavy: bool, _dir: Vector3) -> void:
	hits.append(dmg)
	_lose(dmg)
func apply_status_damage(amount: float, kind: StringName, _src: Node) -> void:
	status_hits.append([amount, kind])
	_lose(amount)
func frighten(_src: Node, dur: float) -> bool:
	frightened.append(dur)
	return true
func _lose(v: float) -> void:
	current_hp = maxf(0.0, current_hp - v)
	if current_hp <= 0.0:
		is_dead = true
"""

static var _dummy_script: GDScript = null


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _dummy_gd() -> GDScript:
	if _dummy_script == null:
		_dummy_script = GDScript.new()
		_dummy_script.source_code = DUMMY_SRC
		_dummy_script.reload()
	return _dummy_script


## Arena z graczem (player.tscn) w (0, 0, 0) patrzącym w -Z.
func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "PerkArena"
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	return {"root": root, "player": player}


func _dummy(a: Dictionary, pos: Vector3, facing_player: bool = true) -> Node3D:
	var d := Node3D.new()
	d.set_script(_dummy_gd())
	d.add_to_group("enemies")
	(a["root"] as Node).add_child(d)
	d.global_position = pos
	if facing_player:
		# -Z celu wskazuje na gracza w (0, 0, 0).
		d.look_at(Vector3(0.0, pos.y, 0.0), Vector3.UP)
	return d


func _cleanup(a: Dictionary) -> void:
	var sys := StatusEffectSystem.find(a["player"] as Node)
	if sys != null:
		for c in (a["root"] as Node).get_children():
			sys.clear(c)
	(a["root"] as Node).queue_free()
	await tree.process_frame


## Postać na poziomie 50 (245 punktów), zdolności ustawione, perki odblokowane po kolei.
func _grant(prog: CharacterProgression, abilities: Dictionary, perks: Array = []) -> void:
	prog.level_up(CharacterProgression.max_character_level() - prog.level)
	for ab: StringName in abilities:
		var need := int(abilities[ab]) - prog.get_attribute(ab)
		if need > 0:
			assert_true(prog.allocate_attribute(ab, need), "rozdanie %s → %d" % [ab, int(abilities[ab])])
	for pid: Variant in perks:
		assert_true(prog.unlock_perk(StringName(String(pid))), "odblokowanie %s (%s)" % [pid, prog.perk_block_reason(StringName(String(pid)))])


# --- poziomy, doświadczenie, zdolności ---------------------------------------------------------

func test_levels_xp_and_points_cap_at_50() -> void:
	var prog := CharacterProgression.new()
	assert_eq(prog.level, 1, "start na poziomie 1")
	assert_eq(CharacterProgression.max_character_level(), 50, "maksymalny poziom 50")
	assert_almost_eq(prog.xp_to_next(), 100.0, 0.01, "100 XP na poziom 2")
	var lv := [0]
	prog.leveled_up.connect(func(_l: int, _p: int) -> void: lv[0] += 1)
	var gained := prog.add_xp(100.0 + CharacterProgression.xp_for_next_level(2) + 10.0)
	assert_eq(gained, 2, "jedno add_xp może dać kilka awansów")
	assert_eq(prog.level, 3, "poziom 3")
	assert_almost_eq(prog.xp, 10.0, 0.01, "nadwyżka XP przechodzi dalej")
	assert_eq(prog.unspent_points, 10, "5 punktów nauki za awans")
	assert_eq(lv[0], 2, "sygnał leveled_up za każdy poziom")
	prog.add_xp(1.0e9)
	assert_eq(prog.level, 50, "awans zatrzymuje się na 50")
	assert_true(prog.is_max_level(), "poziom maksymalny")
	assert_eq(prog.total_points_earned, 245, "245 punktów nauki do poziomu 50")
	assert_false(prog.level_up(1), "nie ma poziomu 51")


func test_abilities_range_10_to_70_and_weapon_skill_rescale() -> void:
	var prog := CharacterProgression.new()
	_grant(prog, {})
	assert_true(prog.allocate_attribute(&"sprawnosc", 60), "Sprawność 70")
	assert_false(prog.allocate_attribute(&"sprawnosc", 1), "powyżej 70 zablokowane")
	assert_eq(prog.get_weapon_skill(&"1H"), 100, "Sprawność 70 → U 100")
	assert_false(prog.allocate_attribute(&"nieznana", 1), "nieznana zdolność odrzucona")
	assert_eq(prog.unspent_points, 185, "245 − 60")
	var fresh := CharacterProgression.new()
	assert_eq(fresh.get_weapon_skill(), 13, "Sprawność 10 → U 13")


func test_ability_effects_per_level() -> void:
	var prog := CharacterProgression.new()
	_grant(prog, {&"atletyka": 70, &"aparycja": 40, &"budowa": 30, &"koncentracja": 20, &"wiara": 50})
	assert_almost_eq(prog.move_speed_scale(), 1.0 + 0.0025 * 70.0, 1e-6, "Atletyka: +0,25% ruchu / poziom")
	assert_almost_eq(prog.dodge_distance_scale(), 1.0 + 0.01 * 70.0, 1e-6, "Atletyka: +1% dystansu uniku / poziom")
	assert_almost_eq(prog.stamina_regen_time_scale(), 1.0 - 0.0005 * 70.0, 1e-6, "Atletyka: −0,05% czasu regeneracji / poziom")
	assert_almost_eq(prog.price_multiplier(true), 1.0 - 0.40, 1e-6, "Aparycja 40: ceny zakupu −40%")
	assert_almost_eq(prog.price_multiplier(false), 1.0 + 0.40, 1e-6, "Aparycja 40: sprzedaż +40%")
	assert_almost_eq(prog.damage_reduction_all(), 0.007 * 30.0, 1e-6, "Budowa: 0,7% redukcji / poziom")
	assert_almost_eq(prog.crit_chance(), 0.007 * 20.0, 1e-6, "Koncentracja: +0,7% krytyka / poziom")
	assert_almost_eq(prog.magic_protection(), 0.007 * 50.0, 1e-6, "Wiara: 0,7% ochrony przed magią / poziom")
	assert_almost_eq(prog.incoming_damage_scale(&"fire"), 1.0 - (0.21 + 0.35), 1e-6, "ogień: Budowa + Wiara")


# --- perki: wymagania, kolejność, koszt, add/set -----------------------------------------------

func test_perk_requirements_order_cost_and_branch_independence() -> void:
	var prog := CharacterProgression.new()
	assert_eq(CharacterProgression.all_perk_ids().size(), 43, "43 perki (Perki (2).md): Aparycja 7, Budowa 14, Koncentracja 13, Wiara 9")
	assert_true(prog.perk_block_reason(&"koncentracja_b1").begins_with("brak punktów"), "bez punktów: %s" % prog.perk_block_reason(&"koncentracja_b1"))
	prog.level_up(1)
	assert_true(prog.unlock_perk(&"koncentracja_b1"), "Celne oko na Koncentracji 10")
	assert_eq(prog.unspent_points, 5, "perk nie zużywa punktów nauki")
	assert_eq(prog.perk_points, 1 - CharacterProgression.perk_cost(), "perk kosztuje punkt perka (1 za awans)")
	assert_true(prog.perk_block_reason(&"koncentracja_b2").begins_with("wymaga: Koncentracja 30"), prog.perk_block_reason(&"koncentracja_b2"))
	_grant(prog, {&"koncentracja": 50})
	assert_true(prog.perk_block_reason(&"koncentracja_b3").begins_with("wymaga perka"), "kolejny perk wymaga poprzedniego")
	assert_true(prog.unlock_perk(&"koncentracja_c1"), "inna gałąź niezależna od B")
	assert_false(prog.unlock_perk(&"koncentracja_b1"), "drugi raz nie odblokujesz")
	assert_eq(prog.perk_block_reason(&"koncentracja_b1"), "odblokowany")
	assert_true(prog.unlock_perk(&"koncentracja_b2"))
	assert_true(prog.unlock_perk(&"koncentracja_b3"))
	assert_almost_eq(prog.crit_chance(), 0.35 + 0.15, 1e-6, "Precyzja: 3 × +5% (add) + Koncentracja 50")


func test_perk_set_replaces_previous_value_add_sums() -> void:
	var prog := CharacterProgression.new()
	_grant(prog, {&"aparycja": 70, &"koncentracja": 40}, [&"aparycja_a1"])
	assert_almost_eq(prog.persuasion_chance(), 0.15, 1e-6, "Naciągacz 15%")
	assert_true(prog.unlock_perk(&"aparycja_a2"))
	assert_almost_eq(prog.persuasion_chance(), 0.30, 1e-6, "Krasomówca „do 30%” zastępuje")
	assert_true(prog.unlock_perk(&"aparycja_a3"))
	assert_almost_eq(prog.persuasion_chance(), 0.50, 1e-6, "Złotousty „do 50%”")
	for pid: StringName in [&"aparycja_b1", &"aparycja_b2"]:
		assert_true(prog.unlock_perk(pid))
	assert_almost_eq(prog.companion_damage_bonus(true), 0.5, 1e-6, "płeć przeciwna: 20% + 30%")
	assert_almost_eq(prog.companion_damage_bonus(false), 0.3, 1e-6, "pozostali towarzysze: 30%")
	for pid: StringName in [&"koncentracja_a1", &"koncentracja_a2"]:
		assert_true(prog.unlock_perk(pid))
	assert_almost_eq(prog.crit_multiplier(), 1.5 * (1.0 + 0.5), 1e-6, "Zabójcza precyzja „do 50%” zastępuje +25% Śmiertelnego ciosu")


func test_wiara_tame_range_and_aparycja_intimidate() -> void:
	var prog := CharacterProgression.new()
	assert_eq(prog.tame_level_range(), Vector2i.ZERO, "bez perka nie ma oswajania")
	_grant(prog, {&"wiara": 60, &"aparycja": 70}, [&"wiara_a1"])
	assert_eq(prog.tame_level_range(), Vector2i(1, 5), "Leśnik 1–5")
	assert_true(prog.unlock_perk(&"wiara_a2"))
	assert_eq(prog.tame_level_range(), Vector2i(5, 10), "Goniec 5–10")
	assert_true(prog.unlock_perk(&"wiara_a3"))
	assert_eq(prog.tame_level_range(), Vector2i(10, 20), "Druid 10–20")
	assert_true(prog.unlock_perk(&"aparycja_c1"))
	assert_almost_eq(prog.intimidate_chance(), 0.05, 1e-6, "Postrach 5%")
	assert_true(prog.unlock_perk(&"aparycja_c2"))
	assert_almost_eq(prog.intimidate_chance(), 0.10, 1e-6, "Samiec alfa 10%")


# --- obrażenia zadawane: krytyki, Taktyka, Egzekutor --------------------------------------------

func test_crit_roll_and_multiplier_on_player_hits() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var t := _dummy(a, Vector3(0.0, 0.05, -2.0))
	PerkCombat.force_rolls = {"crit": true}
	var m := PerkCombat.modify_outgoing(p, t, 100.0)
	assert_true(bool(m["crit"]), "wymuszony krytyk")
	assert_almost_eq(float(m["damage"]), 150.0, 0.01, "krytyk ×1,5 (TODO B35)")
	_grant(p.progression, {&"koncentracja": 60}, [&"koncentracja_a1", &"koncentracja_a2", &"koncentracja_a3"])
	m = PerkCombat.modify_outgoing(p, t, 100.0)
	assert_almost_eq(float(m["damage"]), 100.0 * 1.5 * 1.5, 0.01, "krytyk z premią do 50%")
	t.current_hp = 200.0
	m = PerkCombat.modify_outgoing(p, t, 100.0)
	assert_almost_eq(float(m["damage"]), 100.0 * 1.5 * 1.5 * 1.25, 0.01, "Egzekutor: cel < 25% HP, krytyk +25%")
	PerkCombat.force_rolls = {"crit": false}
	m = PerkCombat.modify_outgoing(p, t, 100.0)
	assert_almost_eq(float(m["damage"]), 100.0, 0.01, "bez krytyka bez premii")
	var enemy_like := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	enemy_like.team_group = &"enemies"
	assert_false(PerkCombat.is_player(enemy_like), "postać spoza drużyny gracza nie korzysta z perków")
	enemy_like.free()
	await _cleanup(a)


func test_crit_chance_rolls_match_koncentracja() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var t := _dummy(a, Vector3(0.0, 0.05, -2.0))
	PerkCombat.force_rolls = {}
	PerkCombat.rng.seed = 7
	_grant(p.progression, {&"koncentracja": 70}, [&"koncentracja_b1", &"koncentracja_b2", &"koncentracja_b3"])
	var crits := 0
	for i in 4000:
		if bool(PerkCombat.modify_outgoing(p, t, 10.0)["crit"]):
			crits += 1
	var expected := 0.49 + 0.15
	assert_almost_eq(float(crits) / 4000.0, expected, 0.03, "częstość krytyków ≈ %d%%" % int(expected * 100.0))
	await _cleanup(a)


func test_tactics_backstab_failed_attack_and_debuffed() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	_grant(p.progression, {&"koncentracja": 60}, [&"koncentracja_c1", &"koncentracja_c2", &"koncentracja_c3"])
	var front := _dummy(a, Vector3(0.0, 0.05, -2.0), true)
	var back := _dummy(a, Vector3(3.0, 0.05, -2.0), false)
	back.look_at(Vector3(3.0, 0.05, -10.0), Vector3.UP)  # odwrócony plecami do gracza
	back.global_position = Vector3(0.0, 0.05, -2.0)
	assert_almost_eq(float(PerkCombat.modify_outgoing(p, front, 100.0)["damage"]), 100.0, 0.01, "od przodu bez premii")
	var m := PerkCombat.modify_outgoing(p, back, 100.0)
	assert_eq(m["backstab"], &"behind", "cios w plecy")
	assert_almost_eq(float(m["damage"]), 110.0, 0.01, "Obserwacja +10%")
	PerkCombat.mark_failed_attack(front)
	m = PerkCombat.modify_outgoing(p, front, 100.0)
	assert_true(bool(m["weakness"]), "po nieudanym ataku wroga")
	assert_almost_eq(float(m["damage"]), 115.0, 0.01, "Odkryta słabość +15%")
	front.set_meta(&"last_failed_attack_sec", PerkCombat._now_sec() - 10.0)
	assert_false(bool(PerkCombat.modify_outgoing(p, front, 100.0)["weakness"]), "okno słabości mija")
	var sys := StatusEffectSystem.get_or_create(p)
	sys.apply_slow(front, 0.15, 5.0, p)
	m = PerkCombat.modify_outgoing(p, front, 100.0)
	assert_true(bool(m["debuffed"]), "cel spowolniony")
	assert_almost_eq(float(m["damage"]), 115.0, 0.01, "Bezlitosny +15%")
	sys.apply_slow(back, 0.15, 5.0, p)
	assert_almost_eq(float(PerkCombat.modify_outgoing(p, back, 100.0)["damage"]), 125.0, 0.01, "premie Taktyki sumują się")
	await _cleanup(a)


func test_failed_enemy_attack_marked_on_iframes() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var attacker := _dummy(a, Vector3(0.0, 0.05, -2.0))
	assert_false(PerkCombat.recently_failed_attack(attacker), "bez znacznika na starcie")
	p.grant_brief_invulnerability(1.0)
	assert_false(p.receive_enemy_attack(20.0, attacker, false), "nietykalność przepuszcza cios")
	assert_true(PerkCombat.recently_failed_attack(attacker), "chybiony atak wroga oznaczony (Odkryta słabość)")
	assert_true(PerkCombat.in_combat(p), "gracz w walce")
	await _cleanup(a)


# --- obrażenia otrzymywane: Budowa, Hartowanie, Niezłomność -------------------------------------

func test_player_damage_reduction_and_last_stand() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	await _frames(1)
	var hp0 := p.current_hp
	assert_true(p.receive_enemy_attack(100.0, null, false), "trafienie")
	assert_almost_eq(hp0 - p.current_hp, 93.0, 0.01, "Budowa 10: −7%")
	_grant(p.progression, {&"budowa": 50}, [&"budowa_a1", &"budowa_a2", &"budowa_a3"])
	p.current_hp = p.max_hp
	hp0 = p.current_hp
	p.receive_enemy_attack(100.0, null, false)
	var red := 0.35 + 0.05 + 0.10
	assert_almost_eq(hp0 - p.current_hp, 100.0 * (1.0 - red), 0.01, "Budowa 50 + Twarda skóra + Zahartowany")
	p.current_hp = p.max_hp * 0.2
	hp0 = p.current_hp
	p.receive_enemy_attack(10.0, null, false)
	assert_true(bool(p.get_meta(&"last_stand_active")), "Niezłomność aktywna poniżej 25% HP w walce")
	assert_almost_eq(hp0 - p.current_hp, 10.0 * (1.0 - red - 0.15), 0.01, "dodatkowe 15% redukcji")
	p.current_hp = p.max_hp
	p.receive_enemy_attack(10.0, null, false)
	assert_true(bool(p.get_meta(&"last_stand_active")), "trwa do końca walki mimo leczenia")
	p.set_meta(&"last_combat_sec", PerkCombat._now_sec() - 60.0)
	assert_false(PerkCombat.update_last_stand(p), "po wyjściu z walki odnawia się (gaśnie)")
	assert_almost_eq(p.progression.incoming_damage_scale(&"physical", true), 1.0 - 0.65, 1e-6, "suma redukcji")
	_grant(p.progression, {&"budowa": 70, &"wiara": 70})
	assert_almost_eq(p.progression.incoming_damage_scale(&"physical", true), 1.0 - 0.79, 1e-6, "Budowa 70 + perki")
	assert_almost_eq(p.progression.incoming_damage_scale(&"fire"), 1.0 - 0.8, 1e-6, "limit redukcji 80% (TODO B35)")
	await _cleanup(a)


# --- kondycja, ruch, unik, odporność na kontrolę --------------------------------------------------

func test_stamina_movement_dodge_and_cc_modifiers_reach_player() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	await _frames(2)
	assert_almost_eq(p.locomotion.speed_scale, p.progression.move_speed_scale(), 1e-6, "Atletyka → prędkość ruchu")
	assert_almost_eq(p.locomotion.evade_scale, p.progression.dodge_distance_scale(), 1e-6, "Atletyka → dystans uniku")
	_grant(p.progression, {&"atletyka": 70, &"budowa": 60}, [&"budowa_c1", &"budowa_c2", &"budowa_c3"])
	await _frames(2)
	assert_almost_eq(p.locomotion.speed_scale, 1.175, 1e-6, "Atletyka 70: +17,5% ruchu")
	assert_almost_eq(p.locomotion.evade_scale, 1.7, 1e-6, "Atletyka 70: +70% dystansu uniku")
	assert_almost_eq(p.stamina.max_stamina, StaminaSystem.base_max_for_level(50) * 1.15, 0.01, "Żelazne płuca: +15% kondycji (baza 345 na poziomie 50)")
	assert_almost_eq(p.stamina.regen_rate_scale, 1.2 / (1.0 - 0.035), 1e-5, "Regeneracja +20% i Atletyka")
	assert_almost_eq(p.stamina.regen_delay_scale, 1.0 - 0.035, 1e-6, "krótsze odliczanie regeneracji")
	assert_almost_eq(p.get_cc_duration_scale(), 0.75, 1e-6, "Twardziel: −25% ogłuszenia i powalenia")
	p.status_speed_scale = 0.85
	await _frames(2)
	assert_almost_eq(p.locomotion.speed_scale, 1.175 * 0.85, 1e-6, "spowolnienie mnoży prędkość")
	p.status_speed_scale = 1.0
	await _cleanup(a)


func test_locomotion_scales_change_speed_and_dodge() -> void:
	var loc := LocomotionState.new()
	loc.speed_scale = 1.5
	var v := Vector3.ZERO
	for i in 120:
		v = loc.step(1.0 / 60.0, Vector2(0.0, -1.0), true, 0.0, false)
	assert_almost_eq(Vector2(v.x, v.z).length(), LocomotionState.RUN_SPEED * 1.5, 0.05, "speed_scale mnoży prędkość biegu")


func test_strength_locks_heavy_weapon_selection() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	var cfg := CharacterProgression.abilities_config()
	var req: Dictionary = cfg["heavy_weapon_strength"]
	var old_axe: Variant = req["axe"]
	req["axe"] = 25
	var locked := []
	wc.weapon_locked.connect(func(w: StringName, s: int) -> void: locked.append([w, s]))
	var slot := wc._weapon_cycle_order.find(WeaponDatabase.AXE)
	if wc.equipped_weapon_id == WeaponDatabase.AXE:
		wc.select_weapon_slot(wc._weapon_cycle_order.find(WeaponDatabase.SWORD_1H))
	assert_false(wc.select_weapon_slot(slot), "Siła 10 < 25: topór zablokowany")
	assert_eq(locked.size(), 1, "sygnał weapon_locked")
	assert_eq(int(locked[0][1]), 25, "wymagana Siła w sygnale")
	_grant(p.progression, {&"sila": 25})
	assert_true(wc.select_weapon_slot(slot), "Siła 25: topór dostępny")
	req["axe"] = old_axe
	await _cleanup(a)


# --- żywioły -------------------------------------------------------------------------------------

func test_dot_refreshes_without_stacking_and_ticks() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var t := _dummy(a, Vector3(0.0, 0.05, -3.0))
	var sys := StatusEffectSystem.get_or_create(p)
	sys.apply_dot(t, StatusEffectSystem.KIND_FIRE, 10.0, 1.0, p)
	await _frames(30)
	sys.apply_dot(t, StatusEffectSystem.KIND_FIRE, 10.0, 1.0, p)
	sys.apply_dot(t, StatusEffectSystem.KIND_FIRE, 4.0, 1.0, p)
	assert_true(sys.has_status(t, StatusEffectSystem.KIND_FIRE), "płonie")
	await _frames(75)
	var total := 0.0
	for h: Variant in t.status_hits:
		total += float((h as Array)[0])
	assert_almost_eq(total, 10.0 * 1.5, 0.6, "odświeżenie czasu bez kumulacji: 0,5 s + 1 s × 10/s")
	assert_false(sys.has_status(t, StatusEffectSystem.KIND_FIRE), "wygasło")
	assert_true(t.hits.is_empty(), "DOT przez apply_status_damage (bez take_hit i odrzutu)")
	await _cleanup(a)


func test_slow_and_freeze_apply_and_restore() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var t := _dummy(a, Vector3(0.0, 0.05, -3.0))
	var sys := StatusEffectSystem.get_or_create(p)
	sys.apply_slow(t, 0.15, 0.3, p)
	assert_almost_eq(t.status_speed_scale, 0.85, 1e-6, "Wychłodzenie: −15% prędkości")
	await _frames(25)
	assert_almost_eq(t.status_speed_scale, 1.0, 1e-6, "prędkość wraca po spowolnieniu")
	var prev_mode := t.process_mode
	sys.apply_freeze(t, 0.3, p)
	assert_true(sys.is_frozen(t), "zamrożony")
	assert_eq(t.process_mode, Node.PROCESS_MODE_DISABLED, "zamrożony cel nie działa")
	var ticks_before: int = t.ticks
	await _frames(5)
	assert_eq(t.ticks, ticks_before, "AI/fizyka celu zatrzymana")
	await _frames(25)
	assert_false(sys.is_frozen(t), "odmrożony")
	assert_eq(t.process_mode, prev_mode, "przywrócony tryb przetwarzania")
	await _frames(2)
	assert_gt(float(t.ticks), float(ticks_before), "cel znowu działa")
	await _cleanup(a)


func test_elemental_procs_from_player_hits_and_strong_immunity() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	_grant(p.progression, {&"wiara": 50}, [&"wiara_b1", &"wiara_b2", &"wiara_b3", &"wiara_c1", &"wiara_c2"])
	var t := _dummy(a, Vector3(0.0, 0.05, -2.0))
	PerkCombat.force_rolls = {"crit": false, "ice": true, "freeze": true, "fire": true, "explosion": false, "intimidate": false}
	PerkCombat.apply_elemental_procs(p, t)
	var sys := StatusEffectSystem.find(p)
	assert_not_null(sys, "system efektów utworzony")
	assert_true(sys.has_status(t, StatusEffectSystem.KIND_ICE), "schłodzenie")
	assert_true(sys.has_status(t, StatusEffectSystem.KIND_SLOW), "spowolnienie")
	assert_true(sys.is_frozen(t), "zamrożenie")
	assert_true(sys.has_status(t, StatusEffectSystem.KIND_FIRE), "podpalenie")
	var base := PerkCombat.weapon_base_damage(p)
	assert_gt(base, 0.0, "obrażenia bazowe broni")
	var e: Dictionary = sys._entries[t.get_instance_id()]
	assert_almost_eq(float(e[StatusEffectSystem.KIND_FIRE]["dps"]), base * 0.2, 1e-4, "Podpalenie: 20% bazy / s")
	assert_almost_eq(float(e[StatusEffectSystem.KIND_ICE]["dps"]), base * 0.1, 1e-4, "Mróz: 10% bazy / s")
	var boss := _dummy(a, Vector3(1.0, 0.05, -2.0))
	boss.is_boss = true
	PerkCombat.apply_elemental_procs(p, boss)
	assert_false(sys.is_frozen(boss), "boss odporny na zamrożenie")
	assert_true(sys.has_status(boss, StatusEffectSystem.KIND_ICE), "ale schłodzenie działa")
	var strong := _dummy(a, Vector3(-1.0, 0.05, -2.0))
	strong.enemy_level = p.progression.level + 5
	assert_true(PerkCombat.is_strong(strong, p), "poziom ≥ gracz + 5 = silniejszy (TODO B35)")
	var beast_src := GDScript.new()
	beast_src.source_code = "extends RefCounted\nvar creature_level: int = 1\nvar species_id: String = \"goat\"\n"
	beast_src.reload()
	var beast: Object = beast_src.new()
	assert_false(PerkCombat.is_strong(beast, p), "koza na poziomie 1 nie jest silniejsza")
	beast.set("creature_level", p.progression.level + 5)
	assert_true(PerkCombat.is_strong(beast, p), "zwierzę: creature_level ≥ gracz + 5 = silniejsze")
	assert_eq(PerkCombat.target_level(beast), p.progression.level + 5, "target_level czyta creature_level")
	PerkCombat.force_rolls = {"crit": false, "ice": false, "fire": false, "freeze": false}
	var fresh := _dummy(a, Vector3(2.0, 0.05, -2.0))
	PerkCombat.apply_elemental_procs(p, fresh)
	assert_false(sys.has_any(fresh), "bez trafionego rzutu bez efektów")
	await _cleanup(a)


func test_explosion_hits_nearby_enemies_only() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	_grant(p.progression, {&"wiara": 50}, [&"wiara_c1", &"wiara_c2", &"wiara_c3"])
	var origin := _dummy(a, Vector3(0.0, 0.05, -4.0))
	var near := _dummy(a, Vector3(2.0, 0.05, -4.0))
	var far := _dummy(a, Vector3(12.0, 0.05, -4.0))
	PerkCombat.force_rolls = {"crit": false, "fire": false, "explosion": true}
	PerkCombat.apply_elemental_procs(p, origin)
	var expected := PerkCombat.weapon_base_damage(p) * 0.5
	assert_eq(near.status_hits.size(), 1, "pobliski wróg trafiony eksplozją")
	assert_almost_eq(float(near.status_hits[0][0]), expected, 1e-4, "Pożoga: 50% obrażeń bazowych")
	assert_true(far.status_hits.is_empty(), "daleki wróg poza promieniem")
	assert_true(origin.status_hits.is_empty(), "trafiony cel nie dostaje eksplozji")
	await _cleanup(a)


func test_intimidate_frightens_group_except_strong_and_rerolls_later() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	_grant(p.progression, {&"aparycja": 50}, [&"aparycja_c1"])
	var t := _dummy(a, Vector3(0.0, 0.05, -4.0))
	var mate := _dummy(a, Vector3(4.0, 0.05, -6.0))
	var boss := _dummy(a, Vector3(-3.0, 0.05, -5.0))
	boss.is_boss = true
	var far := _dummy(a, Vector3(0.0, 0.05, -40.0))
	PerkCombat.force_rolls = {"crit": false, "intimidate": true}
	assert_true(PerkCombat.try_intimidate(p, t), "grupa zastraszona")
	assert_eq(t.frightened.size(), 1, "trafiony ucieka")
	assert_eq(mate.frightened.size(), 1, "towarzysz z grupy ucieka")
	assert_true(boss.frightened.is_empty(), "boss odporny")
	assert_true(far.frightened.is_empty(), "daleki wróg poza grupą")
	assert_almost_eq(float(t.frightened[0]), 8.0, 1e-6, "czas ucieczki (TODO B35)")
	assert_true(PerkCombat.is_debuffed(t), "przestraszony = osłabiony (Bezlitosny)")
	assert_false(PerkCombat.try_intimidate(p, t), "jeden rzut na grupę, ponowny po czasie")
	PerkCombat.force_rolls = {"crit": false, "intimidate": false}
	var other := _dummy(a, Vector3(0.0, 0.05, 30.0))
	assert_false(PerkCombat.try_intimidate(p, other), "nieudany rzut")
	assert_true(other.frightened.is_empty())
	await _cleanup(a)


# --- doświadczenie za zabójstwa ------------------------------------------------------------------

func test_kill_xp_for_enemies_and_animals() -> void:
	var enemy := Node3D.new()
	enemy.set_script(_dummy_gd())
	enemy.enemy_level = 3
	assert_almost_eq(CharacterProgression.kill_xp(enemy), roundf(CharacterProgression.xp_for_next_level(3) / 12.0), 1e-6, "przeciwnik poziomu 3 (krzywa awansu / 12 zabójstw)")
	enemy.free()
	var animal_gd := GDScript.new()
	animal_gd.source_code = "extends Node3D\nvar species_id: StringName = &\"black_wolf\"\n"
	animal_gd.reload()
	var wolf := Node3D.new()
	wolf.set_script(animal_gd)
	assert_almost_eq(CharacterProgression.kill_xp(wolf), 30.0, 1e-6, "czarny wilk")
	wolf.set("species_id", &"bear")
	assert_almost_eq(CharacterProgression.kill_xp(wolf), 80.0, 1e-6, "niedźwiedź")
	wolf.set("species_id", &"nieznany")
	assert_almost_eq(CharacterProgression.kill_xp(wolf), 20.0, 1e-6, "domyślnie")
	wolf.free()


func test_player_weapon_kill_grants_xp_once() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	var t := _dummy(a, Vector3(0.0, 0.05, -2.0))
	t.current_hp = 5.0
	wc._deliver_hit(t, 50.0, false, Vector3.FORWARD)
	assert_true(t.is_dead, "cel zabity")
	var xp1 := roundf(CharacterProgression.xp_for_next_level(1) / 12.0)
	assert_almost_eq(p.progression.xp, xp1, 1e-6, "XP za przeciwnika poziomu 1")
	wc._deliver_hit(t, 50.0, false, Vector3.FORWARD)
	assert_almost_eq(p.progression.xp, xp1, 1e-6, "martwy cel nie daje XP drugi raz")
	var burn := _dummy(a, Vector3(1.0, 0.05, -2.0))
	burn.current_hp = 3.0
	var sys := StatusEffectSystem.get_or_create(p)
	sys.apply_dot(burn, StatusEffectSystem.KIND_FIRE, 20.0, 2.0, p)
	await _frames(40)
	assert_true(burn.is_dead, "spalony")
	assert_almost_eq(p.progression.xp, 2.0 * xp1, 1e-6, "zabójstwo przez DOT też daje XP")
	await _cleanup(a)


# --- okno postaci, HUD i blokada wejścia ------------------------------------------------------

func test_ui_block_stops_player_input_but_not_ai() -> void:
	var inp := CombatInput.new()
	var ai := AiCombatInput.new()
	Input.action_press("move_forward")
	ai.press(&"attack")
	assert_lt(inp.get_move_vector().y, -0.5, "ruch bez blokady")
	CombatInput.push_ui_block()
	assert_eq(inp.get_move_vector(), Vector2.ZERO, "okno UI blokuje ruch gracza")
	assert_false(inp.is_pressed(&"move_forward"), "i przyciski")
	assert_true(ai.is_pressed(&"attack"), "AI działa dalej")
	CombatInput.pop_ui_block()
	assert_false(CombatInput.is_ui_blocked(), "zdjęcie blokady")
	CombatInput.pop_ui_block()
	assert_eq(CombatInput.ui_block_count, 0, "licznik nie schodzi poniżej 0")
	Input.action_release("move_forward")


func test_character_window_spends_points_unlocks_perks_and_blocks_input() -> void:
	assert_true(InputMap.has_action("postac"), "akcja „postac”")
	var ev: InputEventKey = InputMap.action_get_events("postac")[0] as InputEventKey
	assert_eq(ev.physical_keycode, KEY_C, "klawisz C")
	var prog := CharacterProgression.new()
	var win := CharacterWindow.new()
	win.progression = prog
	tree.root.add_child(win)
	win.bind_progression(prog)
	assert_false(win.is_open(), "zamknięte na starcie")
	assert_eq(win.ability_rows.size(), 7, "7 zdolności")
	win.set_open(true)
	assert_true(CombatInput.is_ui_blocked(), "otwarte okno blokuje wejście gracza")
	var plus := win.ability_rows[&"sila"]["plus"] as Button
	assert_true(plus.disabled, "bez punktów przycisk nieaktywny")
	prog.level_up(2)
	assert_false(plus.disabled, "po awansie przycisk aktywny")
	assert_eq(win.points_label.text, "Punkty nauki: 10\nPunkty perków: 2")
	plus.pressed.emit()
	assert_eq(prog.get_attribute(&"sila"), 11, "+1 do Siły")
	(win.ability_rows[&"sila"]["plus5"] as Button).pressed.emit()
	assert_eq(prog.get_attribute(&"sila"), 16, "+5 do Siły")
	assert_eq(prog.unspent_points, 4)
	# Perki: drzewo (PerkTreeView) otwierane z karty; samo drzewo sprawdzają jego testy.
	assert_true(win.open_perks(&"koncentracja"), "drzewo Koncentracji")
	assert_true(win.is_perk_tree_open())
	assert_true(win.unlock_from_window(&"koncentracja_b1"), "perk odblokowany z okna")
	assert_true(prog.is_perk_unlocked(&"koncentracja_b1"))
	assert_false(win.unlock_from_window(&"koncentracja_b3"), "kolejność w gałęzi")
	win.close_perks()
	assert_false(win.is_perk_tree_open())
	assert_true(win.ability_effect_text(&"atletyka").contains("2,5%"), "opis Atletyki z przecinkiem: %s" % win.ability_effect_text(&"atletyka"))
	win.set_open(false)
	assert_false(CombatInput.is_ui_blocked(), "zamknięcie zwalnia wejście")
	win.set_open(true)
	win.queue_free()
	await tree.process_frame
	assert_false(CombatInput.is_ui_blocked(), "usunięte okno zwalnia blokadę")


func test_hud_shows_level_xp_and_level_up_toast() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var hud := (load("res://scenes/ui/basic_hud.tscn") as PackedScene).instantiate() as BasicHUD
	(a["root"] as Node).add_child(hud)
	hud.bind_player(p)
	assert_not_null(hud.character_window, "HUD tworzy okno postaci")
	assert_eq(hud.level_label.text, "Poz. 1")
	p.progression.add_xp(150.0)
	assert_eq(hud.level_label.text, "Poz. 2", "poziom w HUD")
	assert_almost_eq(hud.xp_bar.value, 50.0, 0.01, "pasek XP")
	assert_true(hud.hunt_toast_label.visible and hud.hunt_toast_label.text.contains("Awans na poziom 2"), "komunikat awansu: %s" % hud.hunt_toast_label.text)
	assert_eq(p.hero_level, 2, "poziom postaci w PlayerController")
	assert_almost_eq(p.max_hp, HpScaling.hero_max_hp(2), 0.01, "HP z tabeli dla poziomu 2")
	await _cleanup(a)


# --- Perki (2).md, 23.12: krwawienie, odporność na efekty, Zdolna ręka, Deflektor -------------------

func test_bleed_resistances_reload_and_new_branches() -> void:
	var prog := CharacterProgression.new()
	assert_true(prog.bleed_params().is_empty(), "bez perka brak krwawienia")
	_grant(prog, {&"koncentracja": 60, &"budowa": 70}, [&"koncentracja_e1"])
	assert_almost_eq(float(prog.bleed_params()["chance"]), 0.05, 1e-6, "Rozcięcie 5%")
	assert_true(prog.unlock_perk(&"koncentracja_e2"))
	assert_true(prog.unlock_perk(&"koncentracja_e3"))
	var b := prog.bleed_params()
	assert_almost_eq(float(b["chance"]), 0.20, 1e-6, "Wykrwawienie „do 20%”")
	assert_almost_eq(float(b["pct_per_sec"]), 0.03, 1e-6, "3% maks. HP/s")
	assert_almost_eq(float(b["sec"]), 30.0, 1e-6, "30 s")
	assert_false(prog.can_reload_while_moving())
	assert_true(prog.unlock_perk(&"koncentracja_d1"), "Zdolna ręka (Koncentracja 30)")
	assert_true(prog.can_reload_while_moving())
	for pid: StringName in [&"budowa_d1", &"budowa_d2", &"budowa_d3"]:
		assert_true(prog.unlock_perk(pid), String(pid))
	assert_almost_eq(prog.debuff_duration_scale(), 0.85, 1e-6, "Niezachwiany −15% czasu")
	assert_almost_eq(prog.debuff_effect_scale(), 0.75, 1e-6, "Hart ducha −25% skuteczności")
	assert_almost_eq(prog.debuff_avoid_chance(), 0.15, 1e-6, "Niepodatny 15%")
	assert_true(prog.unlock_perk(&"budowa_d4"), "Niezłomny umysł na Budowie 70 (decyzja 23.12)")
	assert_almost_eq(prog.debuff_avoid_chance(), 0.30, 1e-6, "„do 30%”")
	for pid: StringName in [&"budowa_b1", &"budowa_b2", &"budowa_b3", &"budowa_b4"]:
		assert_true(prog.unlock_perk(pid), String(pid))
	assert_true(prog.shield_blocks_projectiles(), "Deflektor")
	var a := await _arena()
	var p := a["player"] as PlayerController
	_grant(p.progression, {&"koncentracja": 20}, [&"koncentracja_e1"])
	var t := _dummy(a, Vector3(0.0, 0.05, -2.0))
	PerkCombat.force_rolls = {"crit": false, "bleed": true}
	PerkCombat.apply_elemental_procs(p, t)
	var sys := StatusEffectSystem.find(t)
	assert_true(sys != null and sys.has_status(t, StatusEffectSystem.KIND_BLEED), "krwawienie nałożone")
	if sys != null:
		var e: Dictionary = sys._entries[t.get_instance_id()]
		assert_almost_eq(float(e[StatusEffectSystem.KIND_BLEED]["dps"]), 1000.0 * 0.01, 1e-4, "1% z 1000 maks. HP na sekundę")
	await _cleanup(a)


## Potwór zabity obrażeniami od efektu albo wybuchem daje doświadczenie raz (audyt 25.12: liczyło się podwójnie).
func test_monster_killed_by_effect_gives_xp_once() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var sys := StatusEffectSystem.get_or_create(p)
	for way: String in ["bleed", "explosion"]:
		var m := ArenaMonster.spawn(a["root"] as Node3D, &"ghul", Vector3(0.0, 0.05, -3.0), 0.0, 1)
		m.autonomous = false
		await _frames(5)
		var before := p.progression.xp
		var level_before := p.progression.level
		if way == "bleed":
			sys._deal(m, 1.0e7, StatusEffectSystem.KIND_BLEED, p)
		else:
			var origin := _dummy(a, Vector3(0.5, 0.05, -3.0))
			PerkCombat.explode(p, origin, 1.0e7)
		assert_true(m.is_dead, "%s: potwór ginie" % way)
		assert_eq(p.progression.level, level_before, "%s: bez awansu w teście" % way)
		assert_almost_eq(p.progression.xp - before, CharacterProgression.kill_xp(m), 0.01, "%s: doświadczenie raz" % way)
		m.consume()
		await _frames(2)
	await _cleanup(a)
