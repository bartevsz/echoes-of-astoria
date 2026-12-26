class_name PerkCombat
extends RefCounted

## Efekty zdolności i perków gracza w walce (Zdolności.md, Perki.md — 22.12.2026). Działa tylko dla gracza
## (PlayerController z team_group = "player"); przeciwnicy AI nie mają zdolności.
## Wywołania: MeleeWeaponController._deliver_hit (przed i po każdym trafieniu: cios, bełt),
## PlayerController (obrażenia otrzymywane, stan walki), StatusEffectSystem (zabójstwo efektem).
## - Koncentracja: szansa krytyczna (0,7%/poziom + Precyzja), mnożnik krytyczny (TODO(blocker: B35) baza 1,5)
##   z premią Trafień krytycznych, Egzekutor (< 25% HP), Taktyka: od tyłu +10%, po nieudanym ataku celu +15%,
##   cios w plecy bronią z backstab_bonus (sztylet) działa od początku gry, perk go wzmacnia (W6),
##   cel pod wpływem negatywnych efektów +15%.
## - Wiara: lód (wychłodzenie, spowolnienie, zamrożenie) i ogień (podpalenie, eksplozja) — StatusEffectSystem.
## - Aparycja C: zastraszenie grupy przeciwników (cel z metodą frighten(source, duration) ucieka).
## - Budowa A3: Niezłomność (< 25% HP w walce; odnawia się po wyjściu z walki).
## - Doświadczenie za pokonanie celu (CharacterProgression.kill_xp).

## Losowanie (testy: ustaw seed albo force_rolls[klucz] = true/false; klucze: crit, ice, freeze, fire, explosion, intimidate).
const GameClock := preload("res://scripts/settings/game_clock.gd")
static var rng: RandomNumberGenerator = RandomNumberGenerator.new()
static var force_rolls: Dictionary = {}


static func is_player(n: Object) -> bool:
	return n is PlayerController and (n as PlayerController).team_group == &"player" and (n as PlayerController).progression != null


static func roll(key: String, chance: float) -> bool:
	if force_rolls.has(key):
		return bool(force_rolls[key])
	return chance > 0.0 and rng.randf() < chance


static func _now_sec() -> float:
	return float(GameClock.msec()) / 1000.0


static func _ph(key: String, fallback: Variant) -> Variant:
	return CharacterProgression.placeholder(key, fallback)


static func hp_ratio(target: Object) -> float:
	if target == null or not ("current_hp" in target) or not ("max_hp" in target):
		return 1.0
	return float(target.get("current_hp")) / maxf(float(target.get("max_hp")), 0.001)


static func is_dead(n: Object) -> bool:
	return n != null and "is_dead" in n and bool(n.get("is_dead"))


## Cel atakowany od tyłu: kierunek od celu do atakującego w stożku za plecami celu (TODO(blocker: B35) próg).
static func is_behind(attacker: Node3D, target: Node3D) -> bool:
	var fwd := -target.global_transform.basis.z
	fwd.y = 0.0
	var to_att := attacker.global_position - target.global_position
	to_att.y = 0.0
	if fwd.length_squared() < 0.0001 or to_att.length_squared() < 0.0001:
		return false
	return fwd.normalized().dot(to_att.normalized()) < float(_ph("backstab_cone_dot", -0.5))


## Znacznik nieudanego ataku celu (chybienie, unik gracza) — Koncentracja C2.
static func mark_failed_attack(node: Object) -> void:
	if node != null and is_instance_valid(node):
		(node as Object).set_meta(&"last_failed_attack_sec", _now_sec())


static func recently_failed_attack(target: Object) -> bool:
	if target == null or not target.has_meta(&"last_failed_attack_sec"):
		return false
	return _now_sec() - float(target.get_meta(&"last_failed_attack_sec")) <= float(_ph("failed_attack_window_sec", 2.0))


## Cel pod wpływem negatywnego efektu (żywioły, spowolnienie, zamrożenie, ogłuszenie, strach).
static func is_debuffed(target: Node) -> bool:
	var sys := StatusEffectSystem.find(target)
	if sys != null and sys.has_any(target):
		return true
	if target.has_method("is_debuffed") and bool(target.call("is_debuffed")):
		return true
	return target.has_meta(&"frightened_until_sec") and _now_sec() < float(target.get_meta(&"frightened_until_sec"))


## Bossowie i silniejsi przeciwnicy (odporni na zamrożenie i zastraszenie) — TODO(blocker: B35) kryteria.
static func is_strong(target: Object, attacker: PlayerController) -> bool:
	if target == null:
		return false
	if "is_boss" in target and bool(target.get("is_boss")):
		return true
	if "species_id" in target and (_ph("strong_species", []) as Array).has(String(target.get("species_id"))):
		return true
	var lvl := target_level(target)
	if lvl > 0 and attacker != null and attacker.progression != null:
		return lvl >= attacker.progression.level + int(_ph("strong_level_margin", 5))
	return false


## Poziom celu: przeciwnik AI ma `enemy_level`, zwierzę `creature_level` (wildlife.json → level); 0 = brak.
static func target_level(target: Object) -> int:
	if target == null:
		return 0
	if "enemy_level" in target:
		return int(target.get("enemy_level"))
	if "creature_level" in target:
		return int(target.get("creature_level"))
	return 0


## Cel nie wie o zagrożeniu (warta, patrol, spokojne zwierzę): pełny cios z zaskoczenia.
static func is_unaware(target: Object) -> bool:
	return target != null and target.has_method("is_calm") and bool(target.call("is_calm"))


## Obrażenia ciosu gracza po zdolnościach i perkach. melee_weapon: broń ciosu wręcz (pocisk: &"").
## Cios w plecy: premia broni (data/weapons.json: backstab_bonus, a na nieświadomym celu backstab_unaware_bonus,
## TODO(blocker: B263)) plus perk Obserwacja. Wynik backstab: &"" / &"behind" / &"unaware".
static func modify_outgoing(attacker: PlayerController, target: Node, damage: float, melee_weapon: StringName = &"") -> Dictionary:
	var out := {"damage": damage, "crit": false, "backstab": &"", "weakness": false, "debuffed": false}
	if not is_player(attacker) or damage <= 0.0 or not (target is Node3D):
		return out
	var prog := attacker.progression
	var bonus := 0.0
	if is_behind(attacker, target as Node3D):
		var unaware := is_unaware(target)
		var weapon_bonus := WeaponDatabase.get_param(melee_weapon, "backstab_unaware_bonus" if unaware else "backstab_bonus", 0.0)
		var back := weapon_bonus + prog.perk_stat("backstab_damage")
		if back > 0.0:
			bonus += back
			out["backstab"] = &"unaware" if unaware and weapon_bonus > 0.0 else &"behind"
	if prog.perk_stat("failed_attack_damage") > 0.0 and recently_failed_attack(target):
		bonus += prog.perk_stat("failed_attack_damage")
		out["weakness"] = true
	if prog.perk_stat("debuffed_damage") > 0.0 and is_debuffed(target):
		bonus += prog.perk_stat("debuffed_damage")
		out["debuffed"] = true
	var dmg := damage * (1.0 + bonus)
	var crit := false
	if roll("crit", prog.crit_chance()):
		crit = true
		dmg *= prog.crit_multiplier()
	if crit and prog.perk_stat("execute_crit_damage") > 0.0 and hp_ratio(target) < prog.perk_stat("execute_threshold", 0.25):
		dmg *= 1.0 + prog.perk_stat("execute_crit_damage")
	out["damage"] = dmg
	out["crit"] = crit
	return out


## Po trafieniu gracza: zabójstwo (XP) albo efekty żywiołów; zastraszenie grupy; stan walki.
static func after_hit(attacker: PlayerController, target: Node, was_alive: bool) -> void:
	if not is_player(attacker) or target == null or not is_instance_valid(target):
		return
	note_combat(attacker)
	if was_alive and is_dead(target):
		on_target_killed(attacker, target)
		return
	if is_dead(target):
		return
	apply_elemental_procs(attacker, target)
	try_intimidate(attacker, target)


## Bazowe obrażenia broni gracza (A × B z DamageCache) — podstawa efektów żywiołów i eksplozji.
static func weapon_base_damage(attacker: PlayerController) -> float:
	var wc := attacker.weapon_controller
	if wc != null and "damage_cache" in wc and wc.damage_cache != null:
		return float(wc.damage_cache.cached_base) * attacker.outgoing_damage_scale
	return 0.0


## Każdy perk żywiołu losuje osobno przy każdym trafieniu (Perki.md podaje osobną szansę dla Mrozu/Wychłodzenia,
## Zamrożenia, Żaru/Podpalenia i Pożogi; TODO(blocker: B35): interpretacja — zamrożenie i eksplozja nie wymagają
## równoczesnego schłodzenia/podpalenia w tym samym ciosie).
static func apply_elemental_procs(attacker: PlayerController, target: Node) -> void:
	var prog := attacker.progression
	_apply_bleed(attacker, target)
	if prog.perk_stat("ice_chance") <= 0.0 and prog.perk_stat("fire_chance") <= 0.0 \
			and prog.perk_stat("freeze_chance") <= 0.0 and prog.perk_stat("explosion_chance") <= 0.0:
		return
	var sys := StatusEffectSystem.get_or_create(attacker)
	if sys == null:
		return
	var base := weapon_base_damage(attacker)
	if roll("ice", prog.perk_stat("ice_chance")):
		sys.apply_dot(target, StatusEffectSystem.KIND_ICE, base * prog.perk_stat("ice_dot_per_sec"), prog.perk_stat("ice_dot_sec", 5.0), attacker)
		if prog.perk_stat("ice_slow") > 0.0:
			sys.apply_slow(target, prog.perk_stat("ice_slow"), prog.perk_stat("ice_slow_sec", 5.0), attacker)
	if prog.perk_stat("freeze_chance") > 0.0 and not is_strong(target, attacker) and roll("freeze", prog.perk_stat("freeze_chance")):
		sys.apply_freeze(target, prog.perk_stat("freeze_sec", 2.0), attacker)
	if roll("fire", prog.perk_stat("fire_chance")):
		sys.apply_dot(target, StatusEffectSystem.KIND_FIRE, base * prog.perk_stat("fire_dot_per_sec"), prog.perk_stat("fire_dot_sec", 5.0), attacker)
	if prog.perk_stat("explosion_chance") > 0.0 and roll("explosion", prog.perk_stat("explosion_chance")):
		explode(attacker, target, base * prog.perk_stat("explosion_damage"))


## Krwawienie (Koncentracja E): % maksymalnego zdrowia celu na sekundę; nie kumuluje się, odświeża czas.
static func _apply_bleed(attacker: PlayerController, target: Node) -> void:
	var b := attacker.progression.bleed_params()
	if b.is_empty() or not roll("bleed", float(b["chance"])):
		return
	var max_hp := float(target.get("max_hp")) if "max_hp" in target else 0.0
	if max_hp <= 0.0:
		return
	var sys := StatusEffectSystem.get_or_create(attacker)
	if sys != null:
		sys.apply_dot(target, StatusEffectSystem.KIND_BLEED, max_hp * float(b["pct_per_sec"]), float(b["sec"]), attacker)


## Eksplozja ognia (Pożoga): obrażenia pobliskim przeciwnikom (bez celu, który już płonie).
static func explode(attacker: PlayerController, origin_target: Node, damage: float) -> int:
	if damage <= 0.0 or not (origin_target is Node3D) or not attacker.is_inside_tree():
		return 0
	var center := (origin_target as Node3D).global_position
	var radius := float(_ph("explosion_radius_m", 3.5))
	var hit := 0
	for n in attacker.get_tree().get_nodes_in_group(attacker.hostile_group):
		if n == origin_target or not (n is Node3D) or is_dead(n):
			continue
		if (n as Node3D).global_position.distance_to(center) > radius:
			continue
		var was_alive := not is_dead(n)
		var hp_before := float(n.get("current_hp")) if "current_hp" in n else -1.0
		if n.has_method("apply_status_damage"):
			n.call("apply_status_damage", damage, StatusEffectSystem.KIND_FIRE, attacker)
		elif n.has_method("take_hit"):
			n.call("take_hit", damage, attacker.attacker_id, false, ((n as Node3D).global_position - center).normalized())
		hit += 1
		var lost := damage if hp_before < 0.0 else hp_before - float(n.get("current_hp"))
		if lost > 0.0:
			StatusEffectSystem._notify(attacker, n, &"explosion", lost)
		if was_alive and is_dead(n):
			on_target_killed(attacker, n)
	_explosion_visual(attacker, center, radius)
	return hit


static func _explosion_visual(attacker: PlayerController, center: Vector3, radius: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var root := attacker.get_tree().current_scene if attacker.get_tree().current_scene != null else attacker.get_tree().root
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.55, 0.15)
	light.light_energy = 6.0
	light.omni_range = radius * 2.0
	root.add_child(light)
	light.global_position = center + Vector3(0.0, 1.0, 0.0)
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.amount = 64
	p.lifetime = 0.7
	p.explosiveness = 0.95
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = radius * 1.2
	p.initial_velocity_max = radius * 2.2
	p.gravity = Vector3(0.0, 2.0, 0.0)
	p.scale_amount_min = 0.12
	p.scale_amount_max = 0.3
	p.color_ramp = StatusEffectSystem.particle_ramp(Color(0.6, 0.1, 0.0), Color(1.0, 0.9, 0.45))
	p.mesh = StatusEffectSystem.soft_quad()
	root.add_child(p)
	p.global_position = center + Vector3(0.0, 0.9, 0.0)
	p.emitting = true
	var tw := light.create_tween()
	tw.tween_property(light, "light_energy", 0.0, 0.45)
	tw.tween_callback(light.queue_free)
	p.get_tree().create_timer(1.2, false).timeout.connect(p.queue_free)


## Zastraszenie (Aparycja C): jeden rzut na grupę wokół trafionego celu (ponowny po intimidate_reroll_sec).
## Sukces: każdy przeciwnik grupy z metodą frighten(source, duration) ucieka; silniejsi są odporni.
static func try_intimidate(attacker: PlayerController, target: Node) -> bool:
	var chance := attacker.progression.intimidate_chance()
	if chance <= 0.0 or not (target is Node3D):
		return false
	var now := _now_sec()
	if target.has_meta(&"intimidate_rolled_sec") and now - float(target.get_meta(&"intimidate_rolled_sec")) < float(_ph("intimidate_reroll_sec", 30.0)):
		return false
	var radius := float(_ph("intimidate_radius_m", 25.0))
	var center := (target as Node3D).global_position
	var group: Array[Node] = []
	for n in attacker.get_tree().get_nodes_in_group(attacker.hostile_group):
		if n is Node3D and not is_dead(n) and (n as Node3D).global_position.distance_to(center) <= radius:
			group.append(n)
			n.set_meta(&"intimidate_rolled_sec", now)
	if not roll("intimidate", chance):
		return false
	var dur := float(_ph("intimidate_flee_sec", 8.0))
	var scared := 0
	for n in group:
		if is_strong(n, attacker):
			continue
		if n.has_method("frighten") and bool(n.call("frighten", attacker, dur)):
			n.set_meta(&"frightened_until_sec", now + dur)
			scared += 1
	return scared > 0


## Doświadczenie za pokonanie celu przez gracza (tylko przejście żywy → martwy, więc raz na śmierć).
static func on_target_killed(attacker: PlayerController, target: Node) -> void:
	if not is_player(attacker) or target == null:
		return
	attacker.progression.add_xp(CharacterProgression.kill_xp(target))


# --- stan walki gracza (Niezłomność) -------------------------------------------------------------

static func note_combat(player: Node) -> void:
	if player != null and is_instance_valid(player):
		player.set_meta(&"last_combat_sec", _now_sec())


static func in_combat(player: Node) -> bool:
	if player == null or not player.has_meta(&"last_combat_sec"):
		return false
	return _now_sec() - float(player.get_meta(&"last_combat_sec")) <= float(_ph("out_of_combat_sec", 8.0))


## Niezłomność: włącza się przy HP < progu w walce, trwa do wyjścia z walki (wtedy się odnawia).
static func update_last_stand(player: PlayerController) -> bool:
	if not is_player(player) or player.progression.perk_stat("last_stand_reduction") <= 0.0:
		return false
	var active := player.has_meta(&"last_stand_active") and bool(player.get_meta(&"last_stand_active"))
	if active and not in_combat(player):
		active = false
	elif not active and in_combat(player) and hp_ratio(player) < player.progression.perk_stat("last_stand_threshold", 0.25):
		active = true
	player.set_meta(&"last_stand_active", active)
	return active
