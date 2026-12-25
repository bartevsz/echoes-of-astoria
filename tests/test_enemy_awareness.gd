extends GutTest

## claude/enemies.md §10 (obserwacja, ostrzeżenie, atak; całe stado) i §3 (nowe patrole z rezerwy).
## Płaska scena: gracz w (0, 0, 0), wrogowie z rekordów rozmieszczenia (tylko oni mają sekwencję);
## spawn_at (areny) atakuje od razu.

const SCENE := "res://scenes/world/world_map.tscn"

var _saved: Dictionary = {}


class WalkInput extends CombatInput:
	var move := Vector2.ZERO

	func get_move_vector() -> Vector2:
		return move


func before_each() -> void:
	_saved = (EnemyCombatant.config()["awareness"] as Dictionary).duplicate()


func after_each() -> void:
	EnemyCombatant.config()["awareness"] = _saved


func _set_cfg(key: String, value: float) -> void:
	(EnemyCombatant.config()["awareness"] as Dictionary)[key] = value


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _sec(s: float) -> void:
	await _frames(int(s * 60.0))


func _arena() -> Dictionary:
	var root := Node3D.new()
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
	director._cfg = director._cfg.duplicate()
	director._cfg["pressure_min_engaged"] = 0
	await _frames(3)
	return {"root": root, "player": player, "d": director}


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame
	await tree.process_frame


## Wróg z rekordu (stado `pack`), twarzą do gracza w (0, 0, 0).
func _guard(a: Dictionary, x: float, z: float, pack: int = 0, weapon: StringName = WeaponDatabase.AXE) -> EnemyCombatant:
	var d := a["d"] as EnemyDirector
	d.records.append({"pos": Vector3(x, 0.0, z), "yaw": atan2(x, z), "weapon": weapon, "level": 6,
		"seed": 100 + d.records.size(), "pack": pack, "state": &"dormant", "respawn_at": 0.0, "node": null})
	var e := d.spawn_record(d.records.size() - 1)
	e.weapon_switching = false
	return e


func _put(a: Dictionary, x: float, z: float) -> void:
	var p := a["player"] as PlayerController
	p.global_position = Vector3(x, 0.05, z)
	p.velocity = Vector3.ZERO


func _state(e: EnemyCombatant) -> int:
	return e.alertness.state


func test_defaults_from_data() -> void:
	var c: Dictionary = EnemyCombatant.config()["awareness"]
	assert_almost_eq(float(c["attack_dist"]), 5.0, 0.001, "strefa ataku")
	assert_almost_eq(float(c["warn_dist"]), 12.0, 0.001, "strefa ostrzeżenia")
	assert_true(float(c["warn_sec"]) >= 5.0 and float(c["warn_sec"]) <= 10.0, "T w zakresie 5-10 s")


## IDLE -> CZUJNOŚĆ: obraca się za graczem, nie podchodzi, nie atakuje.
func test_far_player_is_only_watched() -> void:
	var a := await _arena()
	var e := _guard(a, 0.0, -20.0)
	assert_eq(_state(e), EnemyAwareness.State.IDLE, "na początku IDLE")
	await _sec(3.0)
	assert_eq(_state(e), EnemyAwareness.State.ALERT, "widzi z 20 m: czujność")
	var start := e.global_position
	_put(a, 9.0, -2.0)  # dalej niż 12 m, z boku
	await _sec(8.0)
	assert_eq(_state(e), EnemyAwareness.State.ALERT, "wciąż czujność")
	assert_lt(e.global_position.distance_to(start), 0.3, "nie rusza na gracza")
	assert_eq(e.attacks_started, 0, "nie atakuje")
	assert_true(e.brain != EnemyCombatant.Brain.CHASE, "bez pościgu")
	var to := (a["player"] as PlayerController).global_position - e.global_position
	to.y = 0.0
	assert_gt((-e.global_transform.basis.z).dot(to.normalized()), 0.95, "twarzą do gracza")
	_put(a, 0.0, 60.0)  # poza zasięgiem obserwacji
	await _sec(5.0)
	assert_eq(_state(e), EnemyAwareness.State.IDLE, "stracił z oczu: IDLE")
	await _cleanup(a)


## OSTRZEŻENIE: okrzyk i postawa; dopiero po T atak.
func test_warning_then_attack_after_t() -> void:
	var a := await _arena()
	var e := _guard(a, 0.0, -9.0)
	await _sec(2.0)
	assert_eq(_state(e), EnemyAwareness.State.WARNING, "9 m: ostrzeżenie")
	assert_eq(int(e.action_counts.get(&"warning_shout", 0)), 1, "jeden wróg daje sygnał, reszta stada dołącza")
	assert_not_null(e.get_node_or_null("WarningSFX"), "dźwięk")
	assert_gt(float(EnemyAwareness.wav(&"draw").data.size()), 1000.0, "dźwięk dobycia broni")
	assert_eq(EnemyAwareness._wavs.keys(), [&"draw"], "bez syntetycznego głosu: tu tylko dobycie broni (okrzyk to nagranie CC0 w TelegraphAudio)")
	assert_lt(e.global_position.distance_to(Vector3(0.0, 0.0, -9.0)), 0.3, "stoi")
	await _sec(7.0)
	assert_eq(_state(e), EnemyAwareness.State.WARNING, "przed upływem T nie atakuje (%.1f s)" % e.alertness.band_time)
	await _sec(2.0)
	assert_eq(_state(e), EnemyAwareness.State.ATTACK, "po T atak")
	assert_eq(e.alertness.attack_reason, &"timeout")
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "pościg")
	await _cleanup(a)


func test_leaving_band_resets_timer_and_renotices() -> void:
	var a := await _arena()
	_set_cfg("warn_sec", 4.0)
	var e := _guard(a, 0.0, -9.0)
	await _sec(3.0)
	assert_eq(_state(e), EnemyAwareness.State.WARNING)
	assert_gt(e.alertness.band_time, 1.5, "licznik biegnie")
	_put(a, 0.0, 8.0)  # 17 m
	await _sec(1.0)
	assert_eq(_state(e), EnemyAwareness.State.ALERT, "wycofanie: czujność")
	assert_almost_eq(e.alertness.band_time, 0.0, 0.001, "licznik wyzerowany")
	_put(a, 0.0, 0.0)
	await _sec(0.4)
	assert_eq(_state(e), EnemyAwareness.State.WARNING, "powrót zauważony od razu")
	assert_lt(e.alertness.band_time, 0.6, "T od zera")
	await _sec(2.5)
	assert_eq(_state(e), EnemyAwareness.State.WARNING, "czas sprzed wycofania się nie liczy")
	# Wycofanie poza zasięg: IDLE; po powrocie do strefy od razu OSTRZEŻENIE, także za plecami.
	_put(a, 0.0, 80.0)
	await _sec(5.0)
	assert_eq(_state(e), EnemyAwareness.State.IDLE, "z oczu: IDLE")
	await _sec(3.0)
	e.rotation.y = 0.0  # plecami
	_put(a, 0.0, 0.0)
	e.global_position = Vector3(0.0, 0.05, -9.0)
	await _sec(0.3)
	assert_eq(_state(e), EnemyAwareness.State.WARNING, "ponowne zauważenie od razu")
	await _cleanup(a)


func test_close_player_is_attacked() -> void:
	var a := await _arena()
	var e := _guard(a, 0.0, -9.0)
	await _sec(1.5)
	assert_eq(_state(e), EnemyAwareness.State.WARNING)
	_put(a, 0.0, -5.0)  # 4 m
	await _sec(0.3)
	assert_eq(_state(e), EnemyAwareness.State.ATTACK, "bliżej niż 5 m")
	assert_eq(e.alertness.attack_reason, &"close")
	await _cleanup(a)


func test_damage_triggers_pack_attack() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var e := _guard(a, 0.0, -20.0, 0)
	var mate := _guard(a, 6.0, -22.0, 0)
	var other := _guard(a, -16.0, -18.0, 1)
	await _sec(3.0)
	assert_eq(_state(e), EnemyAwareness.State.ALERT)
	e.take_hit(5.0, p.attacker_id, false, Vector3.FORWARD, p, false)
	await _frames(3)
	assert_eq(_state(e), EnemyAwareness.State.ATTACK, "obrażenia: atak")
	assert_eq(e.alertness.attack_reason, &"damage")
	assert_eq(_state(mate), EnemyAwareness.State.ATTACK, "stado dołącza")
	assert_eq(mate.brain, EnemyCombatant.Brain.CHASE)
	assert_true(_state(other) != EnemyAwareness.State.ATTACK, "inne stado nie")
	await _cleanup(a)


## Jeden w strefie ostrzega całe stado; atak jednego wciąga resztę; śmiertelny cios też.
func test_pack_propagation() -> void:
	var a := await _arena()
	var near := _guard(a, 0.0, -9.0, 0)
	var far := _guard(a, 0.0, -24.0, 0)
	far.rotation.y = 0.0  # plecami: sam by nie zauważył
	var other := _guard(a, 20.0, -20.0, 1)
	await _sec(2.0)
	assert_eq(_state(near), EnemyAwareness.State.WARNING)
	assert_eq(_state(far), EnemyAwareness.State.WARNING, "stado ostrzega razem")
	assert_true(_state(other) != EnemyAwareness.State.WARNING, "inne stado osobno")
	_put(a, 0.0, -5.0)
	await _sec(0.3)
	assert_eq(_state(near), EnemyAwareness.State.ATTACK)
	assert_eq(_state(far), EnemyAwareness.State.ATTACK, "atak stada")
	await _cleanup(a)
	var b := await _arena()
	var victim := _guard(b, 0.0, -20.0, 0)
	var friend := _guard(b, 8.0, -22.0, 0)
	await _frames(5)
	var p := b["player"] as PlayerController
	victim.take_hit(1.0e7, p.attacker_id, true, Vector3.FORWARD, p, false)
	await _frames(3)
	assert_true(victim.is_dead)
	assert_eq(_state(friend), EnemyAwareness.State.ATTACK, "zabicie z dystansu wciąga stado")
	await _cleanup(b)


func test_crossbow_fires_only_in_attack() -> void:
	var a := await _arena()
	_set_cfg("warn_sec", 5.0)
	var e := _guard(a, 0.0, -10.0, 0, WeaponDatabase.CROSSBOW)
	(a["player"] as PlayerController).god_mode = true
	var wc := e.weapon_controller as MeleeWeaponController
	await _sec(4.5)
	assert_eq(_state(e), EnemyAwareness.State.WARNING)
	assert_eq(wc.shots_fired, 0, "w ostrzeżeniu nie strzela")
	await _sec(4.0)
	assert_eq(_state(e), EnemyAwareness.State.ATTACK)
	assert_gt(float(wc.shots_fired), 0.0, "strzela po przejściu w atak")
	await _cleanup(a)


## Areny i sceny walki (spawn_at): bez sekwencji.
func test_arena_spawns_attack_immediately() -> void:
	var a := await _arena()
	var d := a["d"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -20.0), PI, WeaponDatabase.SWORD_1H)
	assert_false(e.alertness.enabled, "spawn_at bez sekwencji")
	await _sec(2.0)
	assert_eq(e.brain, EnemyCombatant.Brain.CHASE, "atakuje od razu z 20 m")
	await _cleanup(a)


## Przemarsz obok strażników w strefie obserwacji: nikt nie atakuje.
func test_walking_past_in_observe_band_is_safe() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	_put(a, -22.0, 0.0)
	var guards: Array[EnemyCombatant] = [_guard(a, -3.0, -14.0), _guard(a, 3.0, -14.5, 0, WeaponDatabase.CROSSBOW)]
	var inp := WalkInput.new()
	p.combat_input = inp
	var hp := p.current_hp
	p.rotation.y = -PI * 0.5  # w stronę +X
	inp.move = Vector2(0.0, -1.0)
	var watched := false
	var worst := 0
	for i in 600:
		await tree.physics_frame
		for e in guards:
			worst = maxi(worst, _state(e))
			watched = watched or _state(e) == EnemyAwareness.State.ALERT
		if p.global_position.x > 22.0:
			break
	assert_gt(p.global_position.x, 15.0, "przeszedł obok")
	assert_true(watched, "strażnicy go obserwowali")
	assert_eq(worst, EnemyAwareness.State.ALERT, "tylko obserwacja")
	for e in guards:
		assert_eq(e.attacks_started, 0)
		assert_eq((e.weapon_controller as MeleeWeaponController).shots_fired, 0)
	assert_almost_eq(p.current_hp, hp, 0.001, "bez obrażeń")
	await _cleanup(a)


## Prawdziwa dróżka na world_map bez atakowania: atakują tylko stada, którym gracz wszedł w strefę (<= 12 m).
func test_trail_walk_never_attacked_from_observe_band() -> void:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(20)
	var d := world.enemies
	var player := world.player
	player.god_mode = true
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldMapData.TRAIL_JSON))
	var way := PackedVector2Array()
	for key: String in ["zachod", "wschod"]:
		for q: Array in doc[key]:
			way.append(Vector2(float(q[0]), float(q[1])))
	var inp := WalkInput.new()
	player.combat_input = inp
	player.global_position = world.spawn_position() + Vector3(0, 0.1, 0)
	await _frames(20)
	var nearest := {}  # pack -> najmniejsza odległość gracza od któregokolwiek członka
	var attacked := {}  # pack -> nazwa
	var observed := {}
	var next := 0
	var frames := 0
	while next < way.size() and frames < 6000:
		var here := Vector2(player.global_position.x, player.global_position.z)
		if here.distance_to(way[next]) < 1.0:
			next += 1
			continue
		var dir := way[next] - here
		player.rotation.y = atan2(-dir.x, -dir.y)
		inp.move = Vector2(0.0, -1.0)
		await tree.physics_frame
		frames += 1
		for e in d.active:
			if e.spawn_record < 0 or e.is_dead:
				continue
			var pack := int(d.records[e.spawn_record]["pack"])
			nearest[pack] = minf(float(nearest.get(pack, INF)), e.global_position.distance_to(player.global_position))
			if e.alertness.state == EnemyAwareness.State.ALERT:
				observed[pack] = true
			elif e.alertness.state == EnemyAwareness.State.ATTACK:
				if not attacked.has(pack):
					attacked[pack] = "%s (%s, %.1f m)" % [d.groups[pack]["name"], e.alertness.attack_reason, nearest[pack]]
	assert_gt(float(next), float(way.size()) * 0.8, "przeszedł dróżkę (punkt %d z %d)" % [next, way.size()])
	# B141: przy szlaku i klasztorze nie ma już grup, więc obserwacja nie jest wymagana (pasmo sprawdzają testy wyżej).
	for pack: int in attacked:
		assert_le(float(nearest[pack]), 12.5, "%s zaatakowało, choć gracz nie wszedł w strefę" % attacked[pack])
	var only_far := 0
	for pack: int in observed:
		if float(nearest[pack]) > 12.5:
			only_far += 1
			assert_false(attacked.has(pack), "%s: tylko obserwacja" % d.groups[pack]["name"])
	print("     dróżka: obserwowali %d grup (z daleka %d), atakowały %s" % [observed.size(), only_far, attacked.values()])
	world.queue_free()
	await tree.process_frame
	await tree.process_frame


## Nowe patrole z rezerwy: po czasie, z limitem, poza klasztorem i wsią; reset po śmierci gracza.
func test_reinforcement_patrols_arrive_over_time() -> void:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(20)
	var d := world.enemies
	var player := world.player
	player.god_mode = true
	d.set_physics_process(false)
	var r := d.reinforcements
	assert_not_null(r, "rezerwa w świecie z markerami")
	assert_eq(r.zones.size(), 3, "strefy z danych")
	var base := d.records.size()
	var base_groups := d.groups.size()
	player.global_position = Vector3(90.0, 20.0, -20.0)
	r.tick(200.0)
	assert_eq(d.records.size(), base, "przed czasem nic")
	r.tick(200.0)
	assert_eq(r.arrivals, 3, "po czasie po jednym patrolu na strefę")
	var added := d.records.slice(base)
	assert_true(added.size() >= 6 and added.size() <= 9, "2-3 na patrol: %d" % added.size())
	for rec: Dictionary in added:
		assert_eq(rec["template"], "Patrol")
		assert_true(int(rec["level"]) >= 6 and int(rec["level"]) <= 10, "poziom %d" % rec["level"])
		assert_true(r.allowed(rec["pos"]), "poza klasztorem i wsią: %s" % rec["pos"])
		for q: Vector3 in rec["patrol"]:
			assert_gt(Vector2(q.x - 65.0, q.z + 74.0).length(), 30.0, "trasa z dala od klasztoru")
			assert_gt(Vector2(q.x + 22.0, q.z + 62.0).length(), 30.0, "trasa z dala od wsi")
		assert_gt((rec["pos"] as Vector3).distance_to(player.global_position), 44.0, "nie przed nosem gracza")
	r.tick(1000.0)
	assert_eq(r.arrivals, 3, "limit żywych patroli na strefę")
	# Silniejsi: przy pewnej szansie poziom wyższy niż w markerach.
	for rec: Dictionary in d.records:
		rec["state"] = &"dead"
	r._cfg = r._cfg.duplicate()
	r._cfg["stronger_chance"] = 1.0
	var before := d.records.size()
	r.tick(1000.0)
	assert_eq(r.arrivals, 6)
	var strongest := 0
	for rec: Dictionary in d.records.slice(before):
		strongest = maxi(strongest, int(rec["level"]))
	assert_ge(float(strongest), 8.0, "silniejszy patrol")
	for i in 5:
		for rec: Dictionary in d.records:
			rec["state"] = &"dead"
		r.tick(1000.0)
	assert_eq(r.arrivals, 7, "rezerwa się kończy (2 + 3 + 2)")
	# Patrol z rezerwy pojawia się w świecie i ma sekwencję ostrzegania.
	d.reset_layout()
	assert_eq(d.records.size(), base, "po śmierci gracza bez rezerwowych")
	assert_eq(d.groups.size(), base_groups)
	r.tick(400.0)
	var rec0: Dictionary = d.records[base]
	var pos: Vector3 = rec0["pos"]
	player.global_position = pos + Vector3(30.0, 5.0, 0.0)
	var e := d.spawn_record(base)
	assert_not_null(e, "patrol stoi w świecie")
	if e != null:
		assert_true(e.alertness.enabled, "nowy patrol też najpierw obserwuje")
		assert_false(e.patrol_points.is_empty(), "chodzi po trasie")
		assert_false(d.pack_mates(e).has(e))
	world.queue_free()
	await tree.process_frame
	await tree.process_frame


# --- odbiór: brakujące przypadki -------------------------------------------------------------------

func test_player_inside_attack_zone_from_idle() -> void:
	var a := await _arena()
	var e := _guard(a, 0.0, -4.0)
	assert_eq(_state(e), EnemyAwareness.State.IDLE)
	await _sec(0.5)
	assert_eq(_state(e), EnemyAwareness.State.ATTACK, "w strefie ataku od razu")
	assert_eq(e.alertness.attack_reason, &"close")
	await _cleanup(a)


func test_damage_while_idle_and_return_to_post() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["d"] as EnemyDirector
	_put(a, 0.0, 30.0)
	var e := _guard(a, 0.0, -20.0)  # 50 m: poza zasięgiem obserwacji
	await _sec(1.0)
	assert_eq(_state(e), EnemyAwareness.State.IDLE, "nie widzi gracza")
	e.take_hit(5.0, p.attacker_id, false, Vector3.FORWARD, p, false)
	await _frames(2)
	assert_eq(_state(e), EnemyAwareness.State.ATTACK, "obrażenia w IDLE: atak")
	assert_eq(e.alertness.attack_reason, &"damage")
	await _sec(1.0)
	var hp := e.current_hp
	e.return_to_post()  # §2: gracz za daleko od posterunku
	await _sec(5.0)
	assert_eq(_state(e), EnemyAwareness.State.IDLE, "po powrocie znów spokój")
	assert_true(e.target == null)
	assert_almost_eq(e.current_hp, hp, 0.5, "HP zachowane")
	assert_eq(d.records.size(), 1)
	await _cleanup(a)


# --- stada potworów -------------------------------------------------------------------------------

## Stado z rekordów jak z markerów: grupa LOK_ (indeks = pack), szablon, promień trzymania (Jaskinia).
func _group(a: Dictionary, template: String, center: Vector3, hold: float = 0.0) -> int:
	var d := a["d"] as EnemyDirector
	d._layout_mode = true
	d.respawn_enabled = false
	d.groups.append({"name": "LOK_Test_%d" % d.groups.size(), "template": template, "triggered": false, "wave": 1,
		"return_radius": 55.0, "hold_radius": hold, "center": center})
	return d.groups.size() - 1


func _member(a: Dictionary, pack: int, x: float, z: float, kind: StringName, level: int = 6) -> Dictionary:
	var d := a["d"] as EnemyDirector
	var rec := {"name": "ENEMY_%d" % d.records.size(), "pos": Vector3(x, 0.0, z), "yaw": atan2(x, z),
		"weapon": &"" if kind != &"" else WeaponDatabase.AXE, "monster": kind, "level": level, "seed": 40 + d.records.size(),
		"pack": pack, "template": d.groups[pack]["template"], "trigger": false, "sleeps": false, "patrol": PackedVector3Array(),
		"hp": -1.0, "state": &"dormant", "respawn_at": 0.0, "node": null}
	d.records.append(rec)
	d.spawn_record(d.records.size() - 1)
	return rec


func _m(rec: Dictionary) -> ArenaMonster:
	return rec["node"] as ArenaMonster


func _attacking(recs: Array) -> int:
	var n := 0
	for rec: Dictionary in recs:
		if rec["node"] != null and _m(rec).state == ArenaMonster.State.ATTACK:
			n += 1
	return n


func test_monster_pack_warns_and_attacks_together() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var g := _group(a, "Straz", Vector3(0.0, 0.0, -9.0))
	var recs := [_member(a, g, -2.0, -9.0, &"ghul", 7), _member(a, g, 0.0, -10.0, &"ghul"), _member(a, g, 2.0, -9.0, &"ghul")]
	await _sec(2.0)
	for rec: Dictionary in recs:
		assert_eq(_m(rec).alertness.state, EnemyAwareness.State.WARNING, "stado ostrzega razem: %s" % rec["name"])
		assert_lt(_m(rec).global_position.distance_to(rec["pos"]), 0.4, "stoi")
		assert_eq(_m(rec).attacks_started.size(), 0, "nie atakuje")
		assert_true(_m(rec)._telegraph_light.light_energy < 0.01, "bez świateł")
	var shouts := 0
	for rec: Dictionary in recs:
		shouts += int(_m(rec).post.log_counts.get(&"warning_shout", 0))
	assert_eq(shouts, 1, "jeden warkot")
	assert_gt(float(MonsterAwareness.growl(&"topielec").data.size()), 1000.0, "bulgot")
	_m(recs[0]).take_hit(1.0, p.attacker_id, false, Vector3.FORWARD, p)
	await _frames(3)
	for rec: Dictionary in recs:
		assert_eq(_m(rec).alertness.state, EnemyAwareness.State.ATTACK, "stado atakuje razem")
	var max_together := 0
	var starts: Array[int] = []
	var seen := 0
	var spread := 0.0
	for frame in 600:
		await tree.physics_frame
		max_together = maxi(max_together, _attacking(recs))
		var total := 0
		for rec: Dictionary in recs:
			for n: int in _m(rec).attacks_started.values():
				total += n
		for i in total - seen:
			starts.append(frame)
		seen = total
		if frame > 120:
			var min_angle := PI
			for i in 3:
				for j in range(i + 1, 3):
					var u := _m(recs[i]).global_position - p.global_position
					var v := _m(recs[j]).global_position - p.global_position
					min_angle = minf(min_angle, absf(Vector2(u.x, u.z).angle_to(Vector2(v.x, v.z))))
			spread = maxf(spread, min_angle)
	assert_gt(float(starts.size()), 2.0, "stado walczy (%d ataków)" % starts.size())
	assert_le(float(max_together), 2.0, "naraz najwyżej max_attackers")
	for i in range(1, starts.size()):
		assert_ge(float(starts[i] - starts[i - 1]), 46.0, "ataki nie ruszają naraz")
	assert_gt(spread, deg_to_rad(60.0), "rozchodzą się wokół gracza")
	await _cleanup(a)


func test_drowners_stay_near_water_and_cave_holds_radius() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var lake := _group(a, "Straz", Vector3(0.0, 0.0, -9.0))
	var drowner := _member(a, lake, 0.0, -9.0, &"topielec")
	var cave := _group(a, "Jaskinia", Vector3(30.0, 0.0, -9.0), 7.0)
	var ghoul := _member(a, cave, 30.0, -9.0, &"ghul")
	_m(drowner).take_hit(1.0, p.attacker_id, false, Vector3.FORWARD, p)
	_m(ghoul).take_hit(1.0, p.attacker_id, false, Vector3.FORWARD, p)
	_put(a, 0.0, 25.0)
	var far_drowner := 0.0
	var far_ghoul := 0.0
	for frame in 420:
		await tree.physics_frame
		if drowner["node"] != null:
			far_drowner = maxf(far_drowner, Vector2(_m(drowner).global_position.x, _m(drowner).global_position.z + 9.0).length())
		if ghoul["node"] != null:
			far_ghoul = maxf(far_ghoul, Vector2(_m(ghoul).global_position.x - 30.0, _m(ghoul).global_position.z + 9.0).length())
	assert_gt(far_drowner, 2.0, "topielec rusza do gracza")
	assert_le(far_drowner, 10.05, "ale nie dalej niż od wody")
	assert_le(far_ghoul, 7.05, "ghul zostaje w promieniu jaskini")
	await _cleanup(a)


func test_monster_pack_returns_with_hp_and_resets_on_death() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["d"] as EnemyDirector
	p.god_mode = true
	d._cfg["activate_radius"] = 75.0
	d._cfg["despawn_radius"] = 95.0
	var g := _group(a, "Straz", Vector3(0.0, 0.0, -9.0))
	var first := _member(a, g, -2.0, -9.0, &"topielec", 7)
	var second := _member(a, g, 2.0, -9.0, &"topielec")
	var full := _m(second).max_hp
	_m(second).autonomous = false  # bez losowego zanurzenia, które z założenia chroni przed ciosem testu
	# Najpierw śmiertelny cios: w walce topielec bywa zanurzony i wtedy nie da się go trafić.
	_m(first).take_hit(1.0e7, p.attacker_id, true, Vector3.FORWARD, p)
	await _frames(3)
	_m(second).take_hit(100.0, p.attacker_id, false, Vector3.FORWARD, p)
	await _sec(1.5)
	assert_eq(first["state"], &"dead")
	assert_eq(d.kills, 1)
	var hp := _m(second).current_hp
	assert_lt(hp, full)
	_put(a, 0.0, 70.0)  # 79 m od posterunku: ponad return_radius, przed despawnem
	await _sec(12.0)
	assert_eq(_m(second).state, ArenaMonster.State.IDLE, "porzuca pościg")
	assert_lt(_m(second).global_position.distance_to(second["pos"]), 2.0, "wraca na posterunek")
	assert_almost_eq(_m(second).current_hp, hp, 0.5, "HP bez zmian")
	_put(a, 0.0, 110.0)
	await _sec(1.0)
	assert_true(second["node"] == null and d.monsters.size() <= 1, "daleka grupa schowana")
	_put(a, 0.0, 50.0)
	await _sec(1.0)
	assert_not_null(second["node"], "wraca przy graczu")
	if second["node"] != null:
		assert_almost_eq(_m(second).current_hp, hp, 0.5, "z zachowanym HP")
	# Zwłoki leżą jeszcze corpse_sec, więc węzeł może istnieć, ale tylko martwy.
	assert_true(first["state"] == &"dead" and (first["node"] == null or _m(first).is_dead), "poległy nie wraca, póki gracz żyje")
	d.reset_layout()
	assert_eq(d.monsters.size(), 0)
	await _sec(1.0)
	for rec: Dictionary in [first, second]:
		assert_not_null(rec["node"], "po śmierci gracza komplet: %s" % rec["name"])
		if rec["node"] != null:
			assert_almost_eq(_m(rec).current_hp, _m(rec).max_hp, 0.5, "pełne HP")
	await _cleanup(a)


## Stado potworów i grupa ludzi obok siebie: osobne stada, żadnych walk między sobą.
func test_monsters_and_humans_do_not_mix() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.god_mode = true
	var d := a["d"] as EnemyDirector
	var men := _group(a, "Straz", Vector3(-2.0, 0.0, -20.0))
	var man := _member(a, men, -2.0, -20.0, &"")
	var beasts := _group(a, "Straz", Vector3(2.0, 0.0, -20.0))
	var ghoul := _member(a, beasts, 0.0, -20.0, &"ghul")
	var human := man["node"] as EnemyCombatant
	var hp := _m(ghoul).current_hp
	var human_hp := human.current_hp
	await _sec(1.0)
	human.take_hit(1.0, p.attacker_id, false, Vector3.FORWARD, p, false)
	await _sec(0.2)
	assert_eq(_state(human), EnemyAwareness.State.ATTACK)
	assert_true(_m(ghoul).alertness.state != EnemyAwareness.State.ATTACK, "atak ludzi nie wciąga potworów")
	assert_eq(d.pack_mates(human).size(), 0)
	_m(ghoul).take_hit(1.0, p.attacker_id, false, Vector3.FORWARD, p)
	await _sec(6.0)
	assert_almost_eq(_m(ghoul).current_hp, hp - 1.0, 0.5, "ludzie nie ranią potworów")
	assert_almost_eq(human.current_hp, human_hp - 1.0, 0.5, "potwory nie ranią ludzi")
	await _cleanup(a)
