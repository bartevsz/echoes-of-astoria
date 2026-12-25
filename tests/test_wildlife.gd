extends GutTest

## Dzikie zwierzęta i łowy: konfiguracja 5 gatunków, strefy trafień czworonoga, plan rozmieszczenia na
## prawdziwym terenie (biomy z drzew WorldDressing i mapy kontrolnej, wysokości, stoki, woda, osady),
## zachowania AI (ucieczka stada przed graczem i wilkiem, wataha atakuje gracza, niedźwiedź przegania
## intruza i szarżuje, ryś z zasadzki lub w ucieczce, drapieżnik zabija i zjada ofiarę, hałas płoszy),
## polowanie prawdziwą bronią białą (okno trafienia animacji) i bełtem kuszy (trafienie w zad, bełt
## wbity w ciało), brak kontry z momentu zamachu (W3), reakcje Hit/Death, oskórowanie klawiszem F (akcja interact)
## bez psucia podnoszenia broni, HUD łowów, pula i limit reżysera, zwierzęta w scenie świata.
## Uwaga: test_real_models_* wymaga plików assets/models/wildlife/<id>.glb (agent modeli); bez nich
## zgłasza brak modelu jako błąd.

const SPECIES: Array[StringName] = [&"black_wolf", &"deer", &"lynx", &"bear", &"goat"]


class ErrorCollector:
	extends Logger
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtrace: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		var msg := "%s (%s:%d %s)" % [rationale if not rationale.is_empty() else code, file, line, function]
		if msg.contains("_grab_camera"):
			return
		errors.append(msg)

	func _log_message(_message: String, _error: bool) -> void:
		pass


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


## Symulacja przyspieszona ×4 (240 kroków fizyki na sekundę, delta jak przy 60 Hz) — dla długich scen AI.
func _fast(on: bool) -> void:
	Engine.physics_ticks_per_second = 240 if on else 60
	Engine.time_scale = 4.0 if on else 1.0


## Arena: płaska podłoga 300 × 300 m, gracz w (0, 0, 0) patrzący w -Z, reżyser zwierząt bez terenu.
func _arena(god: bool = true) -> Dictionary:
	var root := Node3D.new()
	root.name = "WildlifeArena"
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300.0, 1.0, 300.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var director := WildlifeDirector.new()
	director.show_stats = false
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.god_mode = god
	director.build(null, player)
	await _frames(2)
	return {"root": root, "player": player, "director": director, "floor": floor_body}


func _cleanup(a: Dictionary) -> void:
	_fast(false)
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _spawn(a: Dictionary, sp: StringName, pos: Vector3, yaw: float, pack: int = -1) -> WildlifeActor:
	var d := a["director"] as WildlifeDirector
	return d.spawn_at(sp, pos, yaw, 1234 + int(pos.x * 7.0 + pos.z * 13.0), pack)


func _flat(p: Vector3, q: Vector3) -> float:
	return Vector2(p.x - q.x, p.z - q.z).length()


## Kąt obrotu (yaw) zwierzęcia patrzącego z punktu from na punkt to (przód = -Z).
func _yaw_to(from: Vector3, to: Vector3) -> float:
	var d := to - from
	return atan2(-d.x, -d.z)


# --- konfiguracja i strefy trafień ------------------------------------------------------------------

func test_five_species_config_and_actor_setup() -> void:
	var sp_dict := WildlifeActor.species_dict()
	assert_eq(sp_dict.size(), 5, "5 gatunków w data/wildlife.json")
	var a := await _arena()
	var x := -20.0
	for sp in SPECIES:
		var cfg := WildlifeActor.species_config(sp)
		assert_false(cfg.is_empty(), "%s w danych" % sp)
		for key in ["name_pl", "role", "max_hp", "walk_speed", "run_speed", "detect_radius", "biomes", "pack_size", "body", "spawn_weight", "loot_name", "model"]:
			assert_true(cfg.has(key), "%s ma klucz %s" % [sp, key])
		var w := _spawn(a, sp, Vector3(x, 0.05, -60.0), 0.0)
		x += 10.0
		await _frames(2)
		assert_eq(w.species_id, sp, "gatunek ustawiony")
		assert_almost_eq(w.current_hp, float(cfg["max_hp"]), 0.01, "%s: pełne HP" % sp)
		assert_true(w.is_in_group("wildlife") and w.is_in_group("enemies"), "%s w grupach wildlife i enemies" % sp)
		assert_eq(w.collision_layer, 4, "%s: warstwa postacie_ai" % sp)
		assert_eq(w.collision_mask, 5, "%s: maska świat + postacie" % sp)
		assert_eq(w.collision_shapes().size(), 3, "%s: nogi, tułów, głowa" % sp)
		var torso := w.get_node("TorsoCollider") as CollisionShape3D
		var cap := torso.shape as CapsuleShape3D
		assert_almost_eq(absf(torso.rotation.x), PI * 0.5, 0.01, "%s: kapsuła tułowia pozioma (oś Z)" % sp)
		assert_gt(cap.height, cap.radius * 2.5, "%s: tułów dłuższy niż szerszy" % sp)
		assert_gt(torso.position.y - cap.radius, 0.12, "%s: tułów nad gruntem (stoki)" % sp)
	await _cleanup(a)


## Bełt w zad i w głowę trafia ciało zwierzęcia stojącego bokiem (pozioma kapsuła tułowia).
func test_hit_zones_cover_rump_and_head() -> void:
	var a := await _arena()
	var space := (a["root"] as Node3D).get_world_3d().direct_space_state
	var x := -24.0
	for sp in SPECIES:
		var w := _spawn(a, sp, Vector3(x, 0.05, -40.0), PI * 0.5)  # przód w -X, bok do kamery
		w.set_physics_process(false)
		x += 12.0
		await _frames(2)
		var rump := w.global_transform * (w.body_center + Vector3(0.0, 0.0, w.body_length * 0.42))
		var head := w.global_transform * w.head_center
		for pt: Vector3 in [rump, head, w.get_hit_center()]:
			var q := PhysicsRayQueryParameters3D.create(pt + Vector3(0.0, 0.0, 6.0), pt - Vector3(0.0, 0.0, 6.0), 4)
			var hit := space.intersect_ray(q)
			assert_true(not hit.is_empty() and hit["collider"] == w, "%s: promień w %s trafia ciało" % [sp, pt])
	await _cleanup(a)


## Prawdziwe modele (agent modeli): plik .glb, klipy kontraktu, przód -Z, strefy trafień w bryle modelu.
func test_real_models_present_with_contract_clips() -> void:
	var a := await _arena()
	var missing: Array[String] = []
	for sp in SPECIES:
		var path := String(WildlifeActor.species_config(sp).get("model", ""))
		if not ResourceLoader.exists(path):
			missing.append(path)
			continue
		var w := _spawn(a, sp, Vector3(0.0, 0.05, -30.0), 0.0)
		w.set_physics_process(false)
		await _frames(2)
		assert_false(w.uses_fallback_visual, "%s: prawdziwy model, nie zastępczy" % sp)
		assert_true(w.has_animation_player(), "%s: AnimationPlayer w modelu" % sp)
		for clip: StringName in [&"Idle", &"Alert", &"Walk", &"Run", &"Graze", &"Lie_Down", &"Rest", &"Stand_Up", &"Attack", &"Hit", &"Death"]:
			assert_true(w.has_clip(clip), "%s: klip %s" % [sp, clip])
		var box := w.model_aabb()
		assert_gt(box.size.z, box.size.x, "%s: model dłuższy w osi Z (przód -Z)" % sp)
		assert_almost_eq(box.position.y, 0.0, 0.12, "%s: origin na gruncie" % sp)
		var torso_back := w.body_center.z + w.body_length * 0.5
		assert_gt(torso_back, box.end.z - box.size.z * 0.3, "%s: tułów sięga zadu modelu" % sp)
		assert_lt(w.head_center.z, w.body_center.z, "%s: głowa z przodu" % sp)
		w.queue_free()
	assert_true(missing.is_empty(), "brak modeli zwierząt (agent modeli): %s" % str(missing))
	await _cleanup(a)


# --- plan rozmieszczenia na prawdziwym terenie --------------------------------------------------------

func test_spawn_plan_on_real_terrain_by_biome() -> void:
	var terrain := TerraIncognitaTerrain.new()
	terrain.spawn_poi_markers = false
	tree.root.add_child(terrain)
	await tree.physics_frame
	var data := terrain.data
	assert_not_null(data, "dane terenu")
	var trees := terrain.dressing.tree_positions() if terrain.dressing != null else PackedVector3Array()
	assert_gt(float(trees.size()), 1000.0, "drzewa WorldDressing do mapy biomów")
	var d := WildlifeDirector.new()
	d.build_biome_map(data, trees)
	var avoid := WildlifeDirector.settlement_points(data)
	var pois := WildlifeDirector.poi_points(data)
	var start := data.poi_world_position(data.find_poi(data.spawn_poi_id))
	var safe: Array[Vector3] = [start]
	var plan := d.plan_spawns(data, avoid, safe, 11)
	d.records = plan
	var cfg := WildlifeActor.director_cfg()
	assert_ge(float(plan.size()), float(cfg.get("total", 190)) * 0.85, "większość planu rozmieszczona (%d)" % plan.size())
	var counts := {}
	var biomes := {}
	var packs := {}
	var min_x := INF
	var max_x := -INF
	var bad := 0
	for r in plan:
		var sp: StringName = r["species"]
		var spc := WildlifeActor.species_config(sp)
		var pos: Vector3 = r["pos"]
		counts[sp] = int(counts.get(sp, 0)) + 1
		var bkey := "%s/%s" % [sp, r["biome"]]
		biomes[bkey] = int(biomes.get(bkey, 0)) + 1
		var pk := int(r["pack"])
		packs[pk] = (packs.get(pk, []) as Array) + [sp]
		min_x = minf(min_x, pos.x)
		max_x = maxf(max_x, pos.x)
		var ok := pos.y >= float(spc["min_height"]) - 0.01 and pos.y <= float(spc["max_height"]) + 0.01 and pos.y > 0.6
		ok = ok and (spc["biomes"] as Array).has(String(r["biome"]))
		ok = ok and d.spot_ok(data, spc, pos.x, pos.z)
		for q in avoid:
			if _flat(pos, q) < float(cfg["settlement_clear_radius"]) - 0.01:
				ok = false
		for q in pois:
			if _flat(pos, q) < float(cfg["poi_clear_radius"]) - 0.01:
				ok = false
		if _flat(pos, start) < float(cfg["safe_spawn_radius"]) - 0.01:
			ok = false
		if not ok:
			bad += 1
	print("    plan zwierząt: ", counts, " biomy: ", biomes)
	assert_eq(bad, 0, "każde zwierzę w swoim biomie, wysokości, poza wodą, osadami, POI i startem")
	for sp in SPECIES:
		var want := float(cfg["total"]) * float(WildlifeActor.species_config(sp)["spawn_weight"]) / 100.0
		assert_ge(float(counts.get(sp, 0)), want * 0.75, "%s rozmieszczony (%d z ok. %d)" % [sp, int(counts.get(sp, 0)), int(want)])
	# Wilki w watahach 2–4, niedźwiedź i ryś samotnie, stada jednego gatunku.
	for pk in packs:
		var members: Array = packs[pk]
		var sp: StringName = members[0]
		var pr: Array = WildlifeActor.species_config(sp)["pack_size"]
		assert_true(members.size() <= int(pr[1]), "stado %d (%s) nie większe niż %d" % [pk, sp, int(pr[1])])
		for m in members:
			assert_eq(m, sp, "stado %d jednego gatunku" % pk)
	var wolves_in_forest := int(biomes.get("black_wolf/forest", 0))
	wolves_in_forest += int(biomes.get("black_wolf/forest_edge", 0))
	assert_gt(float(wolves_in_forest), float(counts.get(&"black_wolf", 0)) * 0.8, "wilki w lesie i na jego skraju")
	var goats_rock := int(biomes.get("goat/rock", 0))
	assert_gt(float(goats_rock), float(counts.get(&"goat", 0)) * 0.6, "kozy głównie na skałach")
	var deer_open := int(biomes.get("deer/forest_edge", 0)) + int(biomes.get("deer/grass", 0))
	assert_gt(float(deer_open), float(counts.get(&"deer", 0)) * 0.6, "jelenie głównie na skrajach lasu i łąkach")
	assert_gt(max_x - min_x, data.world_size_x * 0.5, "rozrzut na całą wyspę")
	d.free()
	terrain.queue_free()
	await tree.process_frame


# --- zachowania AI ------------------------------------------------------------------------------------

func test_deer_flees_from_player_and_herd_follows() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	var p := a["player"] as PlayerController
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, -12.0), 0.0 + PI, 1)  # twarzą do gracza
	var mate := _spawn(a, &"deer", Vector3(2.0, 0.05, -34.0), 0.0, 1)  # 34 m, tyłem: nie widzi i nie słyszy gracza
	await _frames(2)
	d.update_neighbors()
	for _i in 90:
		await tree.physics_frame
		if deer.state == WildlifeActor.State.FLEE and mate.state == WildlifeActor.State.FLEE:
			break
	assert_eq(deer.state, WildlifeActor.State.FLEE, "jeleń ucieka przed graczem w promieniu ucieczki")
	assert_eq(mate.state, WildlifeActor.State.FLEE, "alarm stada: drugi jeleń ucieka razem")
	var d0 := _flat(deer.global_position, p.global_position)
	await _frames(150)
	assert_gt(_flat(deer.global_position, p.global_position), d0 + 8.0, "jeleń oddala się od gracza")
	assert_true(deer.current_anim_logical == &"Run", "klip Run w ucieczce")
	await _cleanup(a)


func test_deer_alert_then_flee_when_player_approaches() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, -26.0), PI)  # 26 m: poza promieniem ucieczki, widzi gracza
	await _frames(20)
	assert_eq(deer.state, WildlifeActor.State.ALERT, "jeleń czujny (Alert), gdy widzi gracza z daleka")
	# 22.12: łańcuch zauważenia z daleka — Notice (zamarcie) → [Sniff_Air] → czujna postawa Alert.
	assert_eq(deer.current_anim_logical, &"Notice", "najpierw zauważenie (Notice)")
	assert_eq(deer.base_clip(), &"Alert", "klip bazowy stanu: Alert")
	for _i in 300:
		await tree.physics_frame
		if deer.current_anim_logical == &"Alert" or deer.state != WildlifeActor.State.ALERT:
			break
	assert_eq(deer.current_anim_logical, &"Alert", "po łańcuchu klip Alert")
	var log_n := deer.oneshot_log.find(&"Notice")
	assert_true(log_n >= 0 and (deer.oneshot_log.find(&"Sniff_Air") < 0 or deer.oneshot_log.find(&"Sniff_Air") > log_n), "Notice przed Sniff_Air: %s" % str(deer.oneshot_log))
	p.global_position = Vector3(0.0, 0.05, -11.0)  # gracz podchodzi
	await _frames(40)
	assert_eq(deer.state, WildlifeActor.State.FLEE, "zbliżenie gracza — ucieczka")
	await _cleanup(a)


func test_deer_flees_from_wolf() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	(a["player"] as Node3D).global_position = Vector3(100.0, 0.05, 100.0)
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, 0.0), 0.0)
	var wolf := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 9.0), 0.0)
	wolf.set_physics_process(false)  # stoi
	await _frames(2)
	d.update_neighbors()
	await _frames(40)
	assert_eq(deer.state, WildlifeActor.State.FLEE, "jeleń ucieka przed wilkiem")
	assert_eq(deer.target_node, wolf, "zagrożeniem jest wilk")
	await _frames(120)
	assert_gt(_flat(deer.global_position, wolf.global_position), 18.0, "jeleń oddalił się od wilka")
	await _cleanup(a)


func test_wolf_attacks_player_and_alerts_pack() -> void:
	var a := await _arena(false)
	var d := a["director"] as WildlifeDirector
	var p := a["player"] as PlayerController
	var w1 := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -10.0), PI, 7)  # widzi gracza w zasięgu agresji
	var w2 := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -32.0), 0.0, 7)  # 32 m, tyłem — tylko alarm watahy
	await _frames(2)
	d.update_neighbors()
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	for _i in 30:
		await tree.physics_frame
		if w2.state == WildlifeActor.State.CHASE:
			break
	assert_eq(w1.state, WildlifeActor.State.CHASE, "wilk goni gracza")
	assert_eq(w2.state, WildlifeActor.State.CHASE, "alarm watahy: drugi wilk dołącza")
	assert_eq(w2.target_node, p, "cel watahy: gracz")
	for _i in 420:
		await tree.physics_frame
		if not taken.is_empty():
			break
	assert_gt(float(w1.attacks_started + w2.attacks_started), 0.0, "wilk zaatakował")
	assert_false(taken.is_empty(), "ugryzienie zadało graczowi obrażenia (PlayerController.take_hit)")
	if not taken.is_empty():
		# 22.12: warianty ataku (Attack, Bite_Quick, Bite_Lunge, Bite_Shake) = attack_damage × mnożnik wariantu;
		# gracz może je dalej zmniejszać (progresja: incoming_damage_scale).
		var base := float(WildlifeActor.species_config(&"black_wolf")["attack_damage"])
		var biter := w1 if w1.last_attack_damage > 0.0 else w2
		assert_true(biter.last_attack_damage >= base * 0.5 and biter.last_attack_damage <= base * 1.5, "obrażenia wariantu %s z danych: %.1f" % [biter.last_attack_clip, biter.last_attack_damage])
		assert_true(taken[0] > 0.0 and taken[0] <= biter.last_attack_damage + 0.01, "gracz dostał cios wilka (%.2f)" % taken[0])
		assert_lt(p.current_hp, p.max_hp, "HP gracza spadło")
	await _cleanup(a)


func test_attack_timing_gives_no_counter_against_animals() -> void:
	var a := await _arena(false)
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	var wolf := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -1.9), PI)
	var started := false
	var bitten := false
	var hp_at_bite := 0.0
	for _i in 300:
		await tree.physics_frame
		if wolf.state == WildlifeActor.State.ATTACK and not started and wolf._attack_elapsed >= wolf._attack_hit_time - 0.2:
			p.rotation.y = PI  # plecami do wilka: ranić mogłaby go tylko automatyczna kontra
			started = wc.try_start_light_attack()
			hp_at_bite = wolf.current_hp
		if p.current_hp < p.max_hp:
			bitten = true
			break
	assert_true(started, "wilk wyprowadził atak, gracz zamachnął się 0,2 s przed ugryzieniem")
	assert_true(bitten, "zamach w dawnym oknie parry nie chroni przed ugryzieniem (W3)")
	assert_almost_eq(p.brief_invulnerability_timer, 0.0, 1e-6, "brak nietykalności")
	assert_almost_eq(wolf.current_hp, hp_at_bite, 0.01, "brak kontry")
	await _cleanup(a)


func test_bear_warns_then_charges_player() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var bear := _spawn(a, &"bear", Vector3(0.0, 0.05, -10.0), PI)
	await _frames(20)
	assert_eq(bear.state, WildlifeActor.State.ALERT, "niedźwiedź ostrzega intruza (Alert)")
	await _frames(80)
	assert_eq(bear.state in [WildlifeActor.State.CHASE, WildlifeActor.State.ATTACK], true, "po ostrzeżeniu szarża na gracza")
	assert_eq(bear.target_node, p, "cel: gracz")
	await _cleanup(a)


func test_bear_drives_off_intruder() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	(a["player"] as Node3D).global_position = Vector3(-60.0, 0.05, 0.0)  # poza zasięgiem zmysłów, w promieniu aktywności
	var bear := _spawn(a, &"bear", Vector3(0.0, 0.05, 0.0), 0.0)
	var wolf := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -6.0), 0.0)  # syty wilk wchodzi na terytorium
	await _frames(2)
	d.update_neighbors()
	var bear_chased := false
	var wolf_fled := false
	_fast(true)
	for _i in 600:
		await tree.physics_frame
		if bear.state == WildlifeActor.State.CHASE and bear.chase_kind == WildlifeActor.ChaseKind.INTRUDER and bear.target_node == wolf:
			bear_chased = true
		if wolf.state == WildlifeActor.State.FLEE:
			wolf_fled = true
		if bear_chased and wolf_fled and bear.state != WildlifeActor.State.CHASE and bear.state != WildlifeActor.State.ATTACK:
			break
	await _frames(120)
	_fast(false)
	assert_true(bear_chased, "niedźwiedź szarżuje na intruza")
	assert_true(wolf_fled, "intruz ucieka")
	assert_gt(_flat(wolf.global_position, bear.global_position), bear.intruder_radius, "intruz przegnany poza terytorium")
	assert_false(bear.state == WildlifeActor.State.CHASE, "niedźwiedź odpuszcza i wraca")
	await _cleanup(a)


func test_lynx_ambushes_unaware_player_and_flees_when_watched() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	# Gracz patrzy w -Z; ryś za plecami w odległości 18 m — skrada się i atakuje z zasadzki.
	var lynx := _spawn(a, &"lynx", Vector3(0.0, 0.05, 18.0), 0.0)
	await _frames(20)
	assert_eq(lynx.state, WildlifeActor.State.CHASE, "ryś podchodzi gracza od tyłu")
	assert_eq(lynx.current_anim_logical, lynx.walk_clip_for(lynx.walk_speed * 0.75, true), "skradanie (Stalk z modelu, bez niego wolny Walk)")
	var attacked := false
	_fast(true)
	for _i in 1200:
		await tree.physics_frame
		if lynx.attacks_started > 0:
			attacked = true
			break
	_fast(false)
	assert_true(attacked, "ryś atakuje z zasadzki")
	(a["director"] as WildlifeDirector)._release(lynx)
	await _frames(2)
	p.global_position = Vector3(40.0, 0.05, 0.0)
	await _frames(2)
	# Drugi ryś przed graczem (gracz na niego patrzy) w 10 m — ucieka.
	var lynx2 := _spawn(a, &"lynx", Vector3(40.0, 0.05, -10.0), PI)
	await _frames(30)
	assert_eq(lynx2.state, WildlifeActor.State.FLEE, "zauważony z bliska ryś ucieka")
	await _cleanup(a)


func test_predator_kills_prey_and_eats() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	(a["player"] as Node3D).global_position = Vector3(-60.0, 0.05, 0.0)
	var goat := _spawn(a, &"goat", Vector3(0.0, 0.05, -10.0), 0.0)
	var w1 := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 6.0), PI, 3)
	var w2 := _spawn(a, &"black_wolf", Vector3(3.0, 0.05, 7.0), PI, 3)
	await _frames(2)
	w1.make_hungry()
	d.update_neighbors()
	var hunted := false
	_fast(true)
	for _i in 4800:
		await tree.physics_frame
		if w1.chase_kind == WildlifeActor.ChaseKind.PREY:
			hunted = true
		if goat.is_dead and (w1.state == WildlifeActor.State.EAT or w2.state == WildlifeActor.State.EAT):
			break
	_fast(false)
	assert_true(hunted, "głodny wilk poluje na kozę")
	assert_true(w2.target_node == goat or w2.state == WildlifeActor.State.EAT or w2.chase_kind == WildlifeActor.ChaseKind.PREY or goat.is_dead, "wataha poluje razem")
	assert_true(goat.is_dead, "drapieżnik zabił ofiarę przez take_hit")
	assert_gt(float(goat.hits_taken), 0.0, "ofiara dostała ugryzienia")
	assert_false(goat.killed_by_player, "zabita przez drapieżnika, nie gracza")
	assert_true(w1.state == WildlifeActor.State.EAT or w2.state == WildlifeActor.State.EAT, "wilk je przy ofierze")
	assert_eq(d.kills_by_predators, 1, "reżyser liczy ofiary drapieżników")
	await _frames(60)
	var eater := w1 if w1.state == WildlifeActor.State.EAT else w2
	assert_lt(_flat(eater.global_position, goat.global_position), 2.6, "je przy ciele ofiary")
	await _cleanup(a)


func test_noise_scares_and_player_noise_by_gait() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	var p := a["player"] as PlayerController
	p.locomotion.state = LocomotionState.State.WALK
	var walk := WildlifeActor.player_noise_radius(p)
	p.locomotion.state = LocomotionState.State.RUN
	var run := WildlifeActor.player_noise_radius(p)
	p.locomotion.state = LocomotionState.State.IDLE
	var idle := WildlifeActor.player_noise_radius(p)
	assert_gt(run, walk * 2.0, "bieg słychać dużo dalej niż chód")
	assert_lt(idle, walk, "stojący gracz najciszej")
	# Koza tyłem do gracza w 40 m; bełt uderza 6 m od niej.
	var goat := _spawn(a, &"goat", Vector3(0.0, 0.05, -40.0), 0.0)
	await _frames(15)
	assert_true(goat.is_peaceful(), "koza spokojna, gracz poza zasięgiem")
	var sys := BoltProjectiles.get_or_create(p)
	await _frames(2)
	d._connect_bolts()
	sys.spawn_bolt(Vector3(6.0, 3.0, -40.0), Vector3(0.0, -60.0, 0.0), null, null, 1, 0.0, 0.0)
	for _i in 30:
		await tree.physics_frame
		if goat.state == WildlifeActor.State.FLEE:
			break
	assert_eq(goat.state, WildlifeActor.State.FLEE, "uderzenie bełtu w pobliżu płoszy kozę")
	await _cleanup(a)


func test_terrain_avoidance_water_and_steep() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	(a["player"] as Node3D).global_position = Vector3(-60.0, 0.05, 0.0)
	# Grunt wirtualny (łąka na 2 m): dla x > 8 woda (−2 m), dla z < −10 urwisko (stok 60°).
	var hf := func(x: float, z: float) -> float:
		if x > 8.0:
			return -2.0
		if z < -10.0:
			return 2.0 + (-10.0 - z) * 1.73
		return 2.0
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, 0.0), 0.0)
	deer.ground_height_fn = hf
	assert_false(deer.terrain_dir_ok(Vector3.RIGHT, 12.0), "kierunek do wody zablokowany")
	deer.global_position = Vector3(0.0, 0.05, -8.0)
	assert_false(deer.terrain_dir_ok(Vector3.FORWARD, 3.0), "stok ponad max_slope zablokowany")
	assert_true(deer.terrain_dir_ok(Vector3.LEFT, 3.0), "płaski grunt dostępny")
	deer.global_position = Vector3(0.0, 0.05, 0.0)
	await _frames(2)
	deer.start_flee(Vector3(-10.0, 0.0, 0.0), null, false)  # zagrożenie z zachodu — ucieczka w stronę wody
	var max_x := -INF
	_fast(true)
	for _i in 360:
		await tree.physics_frame
		max_x = maxf(max_x, deer.global_position.x)
	_fast(false)
	assert_lt(max_x, 8.6, "jeleń nie wchodzi do wody")
	assert_gt(deer.flee_count, 0, "uciekał")
	d.set_wildlife_enabled(true)
	await _cleanup(a)


# --- polowanie: broń biała, kusza, reakcje, oskórowanie ------------------------------------------------

func test_player_kills_wolf_with_melee_in_hit_window() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as WildlifeDirector
	var wc := p.weapon_controller as MeleeWeaponController
	wc.select_weapon_slot(1)  # miecz 1H
	var wolf := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -1.7), PI)
	var windows: Array[bool] = []
	wolf.hit_received.connect(func(_dmg: float, _id: int, _h: bool) -> void: windows.append(wc.hitbox_active))
	await _frames(4)
	var hp0 := wolf.current_hp
	for _i in 900:
		if wolf.is_dead:
			break
		wolf.global_position = Vector3(0.0, wolf.global_position.y, -1.7)  # trzymaj w zasięgu ostrza
		if not wc.is_busy_attacking():
			wc.try_start_light_attack()
		p.stamina.current = p.stamina.max_stamina
		await tree.physics_frame
	assert_false(windows.is_empty(), "miecz trafił wilka")
	assert_true(not windows.has(false), "każde trafienie w oknie animacji (hitbox aktywny)")
	assert_lt(wolf.current_hp, hp0, "broń zadała obrażenia")
	assert_true(wolf.is_dead, "wilk zginął przy 0 HP")
	assert_eq(wolf.state, WildlifeActor.State.DEAD, "stan DEAD")
	assert_true(wolf.is_death_clip(wolf.current_anim_logical), "klip śmierci (%s)" % wolf.current_anim_logical)
	assert_false(wolf.is_in_group("enemies"), "martwy nie jest celem broni")
	assert_eq(wolf.collision_layer, 0, "ciało nie blokuje gracza ani bełtów")
	assert_true(wolf.killed_by_player, "zabity przez gracza")
	assert_eq(d.kills_by_player, 1, "reżyser liczy upolowane")
	var pos0 := wolf.global_position
	await _frames(60)
	assert_lt(_flat(wolf.global_position, pos0), 0.5, "nieruchome ciało")
	await _cleanup(a)


func test_crossbow_bolt_hits_rump_and_sticks() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	wc.select_weapon_slot(4)
	await _frames(3)
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, -12.0), PI * 0.5)  # bokiem (przód w -X)
	deer.set_physics_process(false)
	await _frames(2)
	var rump := deer.global_transform * (deer.body_center + Vector3(0.0, 0.0, deer.body_length * 0.4))
	var hits: Array[float] = []
	deer.hit_received.connect(func(dmg: float, _id: int, _h: bool) -> void: hits.append(dmg))
	# Celowanie w zad: obrót gracza i pochylenie kamery na punkt zadu.
	var eye := p.get_eye_position()
	var to := rump - eye
	p.rotation.y = atan2(-to.x, -to.z)
	await _frames(1)
	eye = p.get_eye_position()
	to = rump - eye
	p.fpp_camera.pitch = atan2(to.y, Vector2(to.x, to.z).length())
	p.fpp_camera.rotation.x = p.fpp_camera.pitch
	wc.aim_weight = 1.0
	assert_true(wc.fire_ranged(), "strzał z kuszy")
	for _i in 60:
		await tree.physics_frame
		if not hits.is_empty():
			break
	assert_false(hits.is_empty(), "bełt trafił zad (pozioma kapsuła tułowia)")
	if not hits.is_empty():
		assert_gt(hits[0], 0.0, "obrażenia z DamageCache kuszy")
	assert_eq(deer.stuck_projectile_count(), 1, "bełt wbity w ciało zwierzęcia")
	deer.set_physics_process(true)
	await _frames(10)
	assert_true(deer.state == WildlifeActor.State.FLEE or deer.is_dead, "trafiony jeleń ucieka albo pada (%s)" % WildlifeActor.state_name(deer.state))
	print("    bełt w zad: %.1f obrażeń, HP jelenia %.1f / %.1f" % [hits[0] if not hits.is_empty() else 0.0, deer.current_hp, deer.max_hp])
	await _cleanup(a)


func test_hit_reaction_and_death_animation() -> void:
	var a := await _arena()
	var bear := _spawn(a, &"bear", Vector3(30.0, 0.05, -30.0), 0.0)
	await _frames(3)
	var r := bear.take_hit(40.0, 1, false, Vector3.FORWARD)
	assert_almost_eq(float(r["damage"]), 40.0, 0.01, "kontrakt take_hit (4 argumenty)")
	# Pchnięcie do przodu niedźwiedzia patrzącego w -Z = cios od tyłu → Hit_Back (reakcje kierunkowe 22.12).
	assert_eq(bear.current_anim_logical, &"Hit_Back", "klip trafienia od tyłu")
	assert_gt(bear._flinch_timer, 0.0, "zachwianie po trafieniu")
	await _frames(40)
	assert_false(String(bear.current_anim_logical).begins_with("Hit"), "po reakcji wraca do stanu (%s)" % bear.current_anim_logical)
	assert_true(bear.state == WildlifeActor.State.CHASE, "sprowokowany niedźwiedź kontratakuje")
	bear.take_hit(9999.0, 1, true, Vector3.FORWARD)
	assert_true(bear.is_dead, "śmierć przy 0 HP")
	assert_true(bear.is_death_clip(bear.current_anim_logical), "klip śmierci (%s)" % bear.current_anim_logical)
	assert_true(bear.can_be_harvested(), "ciało do oskórowania")
	var again := bear.take_hit(10.0, 1, false, Vector3.FORWARD)
	assert_almost_eq(float(again["damage"]), 0.0, 0.01, "martwe ciało nie przyjmuje obrażeń")
	await _cleanup(a)


func _press_interact() -> void:
	Input.action_press("interact")
	await tree.physics_frame
	await tree.physics_frame
	Input.action_release("interact")
	await tree.physics_frame


func test_harvest_with_interact_key_and_weapon_pickup_priority() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var d := a["director"] as WildlifeDirector
	var wc := p.weapon_controller as MeleeWeaponController
	var hud := (load("res://scenes/ui/basic_hud.tscn") as PackedScene).instantiate() as BasicHUD
	(a["root"] as Node).add_child(hud)
	hud.bind_player(p)
	hud.bind_hunting(d)
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, -1.8), PI * 0.5)
	await _frames(2)
	deer.take_hit(9999.0, p.attacker_id, false, Vector3.FORWARD)
	assert_true(deer.is_dead, "jeleń upolowany")
	# Stojak z bronią obok: F podnosi broń, nie oskórowuje.
	var stand := Node3D.new()
	stand.add_to_group("weapon_pickups")
	stand.set_meta("weapon_id", String(WeaponDatabase.AXE))
	(a["root"] as Node).add_child(stand)
	stand.global_position = Vector3(0.8, 0.0, -1.0)
	wc.select_weapon_slot(0)
	await _frames(8)
	assert_eq(d.harvest_prompt, "", "bez podpowiedzi oskórowania, gdy F podnosi broń")
	await _press_interact()
	assert_eq(wc.equipped_weapon_id, WeaponDatabase.AXE, "F podniósł topór ze stojaka")
	assert_false(deer.is_harvested, "przy stojaku F nie oskórowuje")
	stand.queue_free()
	await _frames(10)
	assert_eq(d.harvest_prompt, "F — oskóruj: Jeleń", "podpowiedź oskórowania")
	assert_true(hud.hunt_prompt_label.visible and hud.hunt_prompt_label.text == "F — oskóruj: Jeleń", "HUD pokazuje podpowiedź")
	await _press_interact()
	assert_true(deer.is_harvested, "F oskórował jelenia")
	assert_eq(int(d.trophies.get(&"deer", 0)), 1, "trofeum w dzienniku łowów")
	assert_eq(d.trophy_total(), 1, "licznik trofeów")
	assert_true(hud.hunt_toast_label.visible and hud.hunt_toast_label.text.contains("Poroże jelenia"), "komunikat o trofeum")
	assert_true(hud.trophy_label.text.contains("1"), "licznik trofeów w HUD")
	await _frames(4)
	assert_eq(d.harvest_prompt, "", "po oskórowaniu brak podpowiedzi")
	await _press_interact()
	assert_eq(d.trophy_total(), 1, "drugi raz nie oskórujesz")
	await _cleanup(a)


# --- reżyser: pula, limit, sprzątanie ciał, odradzanie -------------------------------------------------

func test_director_pool_cap_corpse_cleanup_and_respawn() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	d.records.clear()
	for i in 60:
		d.records.append({
			"species": SPECIES[i % 5], "pos": Vector3(rng.randf_range(-70.0, 70.0), 0.0, rng.randf_range(-70.0, 70.0)),
			"yaw": 0.0, "seed": i, "pack": i, "biome": &"grass", "state": &"dormant", "respawn_at": 0.0, "node": null,
		})
	for _i in 40:
		d._manage_population()
	var cap := int(d.cfg("max_active", 28))
	assert_eq(d.active.size(), cap, "aktywnych tyle, ile wynosi limit")
	# Sprzątanie ciała po corpse_sec i odrodzenie po respawn_sec z dala od gracza.
	var victim := d.active[0]
	var rec_idx := victim.spawn_record
	victim.take_hit(9999.0, 1, false, Vector3.FORWARD)
	victim.corpse_time = d.cfg("corpse_sec", 60.0) + 1.0
	d._manage_population()
	assert_eq(d.records[rec_idx]["state"], &"dead", "ciało sprzątnięte, rekord czeka na odrodzenie")
	assert_false(victim.is_inside_tree(), "ciało wróciło do puli")
	(a["player"] as Node3D).global_position = Vector3(2000.0, 0.05, 2000.0)
	d._manage_population()
	assert_eq(d.active.size(), 0, "dalecy wracają do puli")
	assert_eq(d.pool_size(), d.created_total, "wszystkie instancje czekają w puli")
	d._clock += d.cfg("respawn_sec", 120.0) + 1.0
	d._manage_population()
	assert_eq(d.records[rec_idx]["state"], &"dormant", "po respawn_sec rekord znów gotowy")
	(a["player"] as Node3D).global_position = Vector3(0.0, 0.05, 0.0)
	var created_before := d.created_total
	var reused_before := d.pool_size()
	for _i in 20:
		d._manage_population()
	assert_eq(d.active.size(), cap, "ponownie pełny limit")
	assert_lt(float(d.pool_size()), float(reused_before), "instancje z puli użyte ponownie")
	assert_le(float(d.created_total - created_before), float(cap), "nowe instancje tylko dla brakujących gatunków")
	await _cleanup(a)


# --- scena świata --------------------------------------------------------------------------------------

func test_wildlife_in_world_scene_on_terrain_without_errors() -> void:
	var collector := ErrorCollector.new()
	OS.add_logger(collector)
	var world := (load("res://scenes/world/start_region.tscn") as PackedScene).instantiate() as TerraIncognitaWorld
	tree.root.add_child(world)
	await _frames(5)
	var d := world.wildlife
	assert_not_null(d, "WildlifeDirector w świecie")
	if d == null:
		OS.remove_logger(collector)
		world.queue_free()
		return
	assert_ge(float(d.records.size()), 150.0, "zwierzęta rozmieszczone na mapie (%d)" % d.records.size())
	var counts := d.species_counts()
	assert_eq(counts.size(), 5, "wszystkie gatunki na mapie: %s" % str(counts))
	assert_true(d.nav == world.enemies.nav, "wspólna siatka nawigacji z przeciwnikami AI")
	# Gracz przy stadzie jeleni.
	var target: Dictionary = {}
	for r in d.records:
		if r["species"] == &"deer":
			target = r
			break
	var p := world.player
	world.enemies.set_enemies_enabled(false)
	p.god_mode = true
	var tp: Vector3 = target["pos"]
	p.global_position = Vector3(tp.x + 40.0, d.ground_height(tp.x + 40.0, tp.z) + 1.0, tp.z)
	await _frames(120)
	assert_gt(float(d.active.size()), 0.0, "zwierzęta aktywne wokół gracza")
	var on_ground := 0
	for w in d.active:
		if absf(w.global_position.y - d.ground_height(w.global_position.x, w.global_position.z)) < 0.6:
			on_ground += 1
	assert_eq(on_ground, d.active.size(), "wszystkie aktywne zwierzęta stoją na terenie")
	OS.remove_logger(collector)
	assert_eq(collector.errors.size(), 0, "brak błędów skryptów: %s" % str(collector.errors.slice(0, 5)))
	world.queue_free()
	await tree.process_frame


func test_rest_sequence_lie_down_rest_stand_up() -> void:
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-60.0, 0.05, 0.0)
	var goat := _spawn(a, &"goat", Vector3(0.0, 0.05, 0.0), 0.0)
	await _frames(2)
	goat._enter_state(WildlifeActor.State.REST)
	assert_eq(goat.rest_phase, WildlifeActor.RestPhase.DOWN, "kładzie się")
	assert_eq(goat.current_anim_logical, &"Lie_Down", "klip Lie_Down")
	var phases: Array[int] = []
	var anims: Array[StringName] = []
	_fast(true)
	for _i in 1800:
		await tree.physics_frame
		if phases.is_empty() or phases[-1] != int(goat.rest_phase):
			phases.append(int(goat.rest_phase))
			anims.append(goat.current_anim_logical)
		if goat.state != WildlifeActor.State.REST:
			break
	_fast(false)
	assert_eq(phases, [int(WildlifeActor.RestPhase.DOWN), int(WildlifeActor.RestPhase.LYING), int(WildlifeActor.RestPhase.UP)], "Lie_Down → Rest → Stand_Up")
	assert_true(anims.has(&"Rest") and anims.has(&"Stand_Up"), "klipy Rest i Stand_Up: %s" % str(anims))
	assert_ne(goat.state, WildlifeActor.State.REST, "po wstaniu nowy stan")
	await _cleanup(a)


## Regresja 22.12: foot_contacts z generate_wildlife.py to słownik łap w sekundach,
## a nie lista — rzutowanie `as Array` zatrzymywało grę („Invalid cast … to 'Array'”).
func test_foot_contacts_dict_seconds_and_list_formats() -> void:
	var dict_marks := WildlifeActor._foot_contact_phases({"FL": 0.125, "FR": 0.375, "HL": 0.0, "HR": 0.25})
	assert_eq(dict_marks.size(), 4, "4 łapy ze słownika")
	for m: Variant in dict_marks:
		assert_lt(float(m), 0.0, "słownik = sekundy (oznaczone ujemnie)")
	var list_marks := WildlifeActor._foot_contact_phases([0.0, 0.5])
	assert_eq(list_marks, [0.0, 0.5], "lista faz bez zmian")
	assert_eq(WildlifeActor._foot_contact_phases("zły typ"), [], "nieznany format nie zatrzymuje gry")
	# Prawdziwy plik od agenta modeli: każdy klip z foot_contacts daje kroki.
	var cfg := WildlifeActor.anim_config()
	var species: Dictionary = cfg.get("species", {})
	var checked := 0
	for sp: String in species:
		var clips: Dictionary = (species[sp] as Dictionary).get("clips", {})
		for clip: String in clips:
			var meta := WildlifeActor.anim_meta(StringName(sp), StringName(clip))
			if meta.has("foot_contacts"):
				var marks := WildlifeActor._foot_contact_phases(meta["foot_contacts"])
				assert_gt(marks.size(), 0, "%s/%s: kroki z foot_contacts" % [sp, clip])
				checked += 1
	if species.is_empty():
		assert_true(true, "brak data/wildlife_anim.json — sprawdzony tylko format")
	else:
		assert_gt(checked, 0, "w pliku są klipy z foot_contacts")


## Prawdziwe modele (22.12): wilk w stępie 2,6 m/s używa Trot (stęp klipu 2,18 m/s), ryś skrada się klipem Stalk.
func test_gait_clips_trot_and_stalk_from_real_models() -> void:
	var wolf := WildlifeActor.new()
	tree.root.add_child(wolf)
	wolf.setup_species(&"black_wolf", 5)
	var lynx := WildlifeActor.new()
	tree.root.add_child(lynx)
	lynx.setup_species(&"lynx", 6)
	await tree.process_frame
	if not wolf.get_resolved_clips().has(&"Trot"):
		assert_true(false, "model wilka bez klipu Trot: %s" % str(wolf.get_resolved_clips().keys()))
	else:
		assert_eq(wolf.walk_clip_for(wolf.walk_speed, false), &"Trot", "wilk w stępie %.1f m/s kłusuje" % wolf.walk_speed)
		assert_eq(wolf.walk_clip_for(1.2, false), &"Walk", "wolny wilk idzie stępem")
	assert_true(lynx.get_resolved_clips().has(&"Stalk"), "model rysia ma klip Stalk")
	assert_eq(lynx.walk_clip_for(lynx.walk_speed * 0.75, true), &"Stalk", "ryś skrada się klipem Stalk")
	assert_eq(lynx.walk_clip_for(lynx.walk_speed, false), &"Walk", "ryś bez skradania idzie stępem")
	wolf.queue_free()
	lynx.queue_free()
	await tree.process_frame


# --- 22.12: warstwa animacji, przejścia, reakcje, zachowania sytuacyjne ---------------------------------

## Czeka do spełnienia warunku (najwyżej n klatek fizyki); zwraca, czy się spełnił.
func _until(cond: Callable, n: int) -> bool:
	for _i in n:
		if cond.call():
			return true
		await tree.physics_frame
	return bool(cond.call())


## Priorytety kategorii z danych, przenikania per para, przerwanie i wznowienie klipu bazowego, łańcuch.
func test_anim_priorities_blends_chain_and_resume() -> void:
	var order := [&"death", &"knockdown", &"stun", &"hit", &"attack", &"flee", &"tactical", &"move", &"fidget", &"idle"]
	for i in order.size() - 1:
		assert_gt(WildlifeActor.category_priority(order[i]), WildlifeActor.category_priority(order[i + 1]), "%s > %s" % [order[i], order[i + 1]])
	assert_eq(WildlifeActor.clip_category(&"Death_2"), &"death", "wzorzec Death*")
	assert_eq(WildlifeActor.clip_category(&"Attack_Recoil"), &"hit", "dokładny wpis ma pierwszeństwo przed Attack*")
	assert_eq(WildlifeActor.clip_category(&"Idle"), &"", "Idle to klip bazowy")
	assert_lt(WildlifeActor.blend_time(&"Run", &"Hit_L"), 0.1, "trafienie przenika szybko")
	assert_gt(WildlifeActor.blend_time(&"Idle", &"Idle_2"), 0.4, "warianty bezczynności przenikają wolno")
	assert_almost_eq(WildlifeActor.blend_time(&"Walk", &"Graze"), float(WildlifeActor.anim_rules()["blend_default"]), 0.001, "domyślny czas przenikania")
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-45.0, 0.05, 0.0)  # poza zmysłami, w promieniu aktywności
	var w := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 0.0), 0.0)
	await _frames(2)
	w._enter_state(WildlifeActor.State.IDLE)
	w._state_timer = 99.0
	w.cancel_oneshot(100)
	assert_true(w.play_oneshot(&"Scratch"), "odruch gra")
	assert_true(w.play_oneshot(&"Notice"), "taktyka przerywa odruch")
	assert_false(w.play_oneshot(&"Yawn"), "odruch nie przerywa taktyki")
	assert_eq(w.active_oneshot(), &"Notice", "gra Notice")
	w.take_hit(5.0, 1, false, w.global_transform.basis.x)
	assert_eq(w.active_oneshot(), &"Hit_L", "trafienie przerywa taktykę (cios z lewej → Hit_L)")
	assert_true(await _until(func() -> bool: return w.active_oneshot() != &"Hit_L", 120), "trafienie się kończy")
	# Po trafieniu wraca klip bazowy nowego stanu (sprowokowany wilk rusza w pościg: Run_Start → Run).
	var cur := w.current_anim_logical
	assert_true(cur == w.base_clip() or cur == &"Run_Start" or cur == &"Walk_Start" or WildlifeActor.clip_category(cur) == &"tactical", "wznowienie po trafieniu (%s, baza %s)" % [cur, w.base_clip()])
	w._provoked_timer = 0.0
	w._calm_timer = 99.0
	w.target_node = null
	w._enter_state(WildlifeActor.State.IDLE)
	w._state_timer = 99.0
	w.cancel_oneshot(100)
	assert_true(w.play_chain([&"Listen", &"Look_Around"]), "łańcuch")
	assert_eq(w.current_anim_logical, &"Listen", "pierwszy klip łańcucha")
	assert_true(await _until(func() -> bool: return w.current_anim_logical == &"Look_Around", 240), "drugi klip łańcucha")
	assert_true(await _until(func() -> bool: return not w.is_oneshot_active(), 260), "koniec łańcucha")
	assert_false(WildlifeActor.clip_category(w.current_anim_logical) != &"", "po łańcuchu klip bazowy (%s)" % w.current_anim_logical)
	await _cleanup(a)


## Przejścia ruchu: Walk_Start przy ruszaniu, Run_Stop przy hamowaniu z biegu, obrót w miejscu Turn_L/R.
func test_locomotion_start_stop_and_turn_in_place() -> void:
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-45.0, 0.05, 0.0)
	var w := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 0.0), 0.0)
	await _frames(3)
	w.cancel_oneshot(100)
	w._enter_state(WildlifeActor.State.WANDER)
	w._wander_goal = Vector3(0.0, 0.0, -14.0)
	w._state_timer = 20.0
	await _frames(4)
	assert_true(w.oneshot_log.has(&"Walk_Start"), "ruszanie: Walk_Start (%s)" % str(w.oneshot_log))
	var d := a["director"] as WildlifeDirector
	var deer := _spawn(a, &"deer", Vector3(20.0, 0.05, 0.0), 0.0)
	await _frames(2)
	deer.cancel_oneshot(100)
	deer.start_flee(Vector3(20.0, 0.0, 10.0), null, false)
	assert_true(await _until(func() -> bool: return deer._real_speed() > deer.run_speed * 0.7, 240), "jeleń w pełnym biegu")
	deer._enter_state(WildlifeActor.State.IDLE)
	deer._state_timer = 30.0
	await _frames(2)
	assert_eq(deer.active_oneshot(), &"Run_Stop", "hamowanie z biegu: Run_Stop")
	var v0 := deer._real_speed()
	await _frames(20)
	assert_lt(deer._real_speed(), v0, "ciało hamuje stopniowo")
	# Obrót w miejscu: stojący wilk odwraca się o 180°.
	w._enter_state(WildlifeActor.State.IDLE)
	w._state_timer = 99.0
	await _frames(40)
	w.cancel_oneshot(100)
	w._turn_toward(w.global_transform.basis.z, 1.0 / 60.0)
	assert_true(w.active_oneshot() == &"Turn_L" or w.active_oneshot() == &"Turn_R", "obrót w miejscu (%s)" % w.active_oneshot())
	d.update_neighbors()
	await _cleanup(a)


## Reakcje: kierunkowe trafienia, złamana równowaga → powalenie (Knockdown → Down → Get_Up), zachwianie
## i ciężki cios po nim → ogłuszenie (Stun → Stun_Recover); lekki cios nie skraca leżenia.
func test_hit_directions_knockdown_getup_and_stun() -> void:
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-120.0, 0.05, 0.0)
	var w := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 0.0), 0.0)
	await _frames(3)
	var b := w.global_transform.basis
	w.take_hit(4.0, 1, false, -b.x)
	assert_eq(w.last_reaction, &"Hit_R", "cios z prawej (pchnięcie w −X)")
	await _frames(40)
	b = w.global_transform.basis  # zwierzę mogło się obrócić do napastnika
	w.take_hit(4.0, 1, false, b.z)
	assert_eq(w.last_reaction, &"Hit", "cios z przodu (pchnięcie w tył)")
	await _frames(40)
	w.poise = 10.0
	b = w.global_transform.basis
	w.take_hit(20.0, 1, true, b.z)
	assert_eq(w.last_reaction, &"Knockdown", "złamana równowaga + ciężki cios: powalenie")
	assert_gt(w._flinch_timer, 2.0, "leży (brak decyzji AI)")
	var flinch := w._flinch_timer
	w.take_hit(2.0, 1, false, b.x)
	assert_eq(w.active_oneshot(), &"Knockdown", "lekki cios nie przerywa powalenia")
	assert_true(w._flinch_timer >= flinch - 0.05, "lekki cios nie skraca leżenia")
	assert_true(await _until(func() -> bool: return w.active_oneshot() == &"Down", 120), "leży na ziemi (Down)")
	assert_true(await _until(func() -> bool: return w.active_oneshot() == &"Get_Up", 200), "podnosi się (Get_Up)")
	assert_true(await _until(func() -> bool: return w._flinch_timer <= 0.0, 200), "wraca do AI po wstaniu")
	await _frames(30)
	w.poise = 5.0
	w.take_hit(8.0, 1, false, b.z)
	assert_eq(w.last_reaction, &"Stagger", "złamana równowaga lekkim ciosem: zachwianie")
	await _frames(20)
	w.take_hit(6.0, 1, true, b.z)
	assert_eq(w.last_reaction, &"Stun", "ciężki cios tuż po zachwianiu: ogłuszenie")
	assert_true(await _until(func() -> bool: return w.active_oneshot() == &"Stun_Recover", 220), "odzyskuje przytomność (Stun_Recover)")
	assert_false(w.is_dead, "przeżył serię")
	await _cleanup(a)


## Śmierć: wariant wg strony ciosu (fall_side), długa sekwencja kończy się bezruchem; ciało nie dryfuje.
func test_death_variant_by_direction_ends_still() -> void:
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-120.0, 0.05, 0.0)
	var w1 := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 0.0), 0.0)
	var w2 := _spawn(a, &"black_wolf", Vector3(8.0, 0.05, 0.0), 0.0)
	await _frames(3)
	w1.current_hp = 10.0
	w2.current_hp = 10.0
	w1.take_hit(20.0, 1, false, w1.global_transform.basis.x)  # pchnięcie w prawo (+X)
	w2.take_hit(20.0, 1, false, -w2.global_transform.basis.x)  # w lewo (−X)
	assert_true(w1.is_dead and w2.is_dead, "oba martwe")
	assert_lt(float(WildlifeActor.anim_meta(&"black_wolf", w1.death_clip).get("fall_side", 1.0)), 0.0, "pchnięty w prawo pada na prawy bok (%s)" % w1.death_clip)
	assert_gt(float(WildlifeActor.anim_meta(&"black_wolf", w2.death_clip).get("fall_side", 1.0)), 0.0, "pchnięty w lewo pada na lewy bok (%s)" % w2.death_clip)
	assert_ne(w1.death_clip, &"Death", "długa sekwencja, nie szybkie załamanie")
	var len1 := w1.clip_length(w1.death_clip)
	await _frames(int(len1 * 60.0) + 20)
	var ap := w1._anim_player
	assert_true(ap != null and ap.current_animation_position >= ap.current_animation_length - 0.05, "sekwencja śmierci dobiegła końca")
	var pos := w1.global_position
	await _frames(30)
	assert_lt(w1.global_position.distance_to(pos), 0.02, "całkowity bezruch")
	assert_true(w1.is_death_clip(w1.current_anim_logical), "nadal klip śmierci (bez wznowienia)")
	await _cleanup(a)


## Tropienie: wilk traci gracza z oczu → SEARCH: miejsce ostatniego kontaktu, węszenie, podjęcie śladu (Track),
## odnalezienie celu i wznowienie pościgu.
func test_wolf_tracks_lost_player_and_resumes_chase() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var w := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -8.0), PI)
	await _frames(2)
	w.detect_radius = 6.0  # słaby wzrok w gęstwinie: kontakt tylko z bliska (słuch: stojący gracz 2,5 m)
	w._provoked_timer = 60.0
	w._begin_chase(p, WildlifeActor.ChaseKind.PLAYER)
	# Gracz ucieka szybko w bok i zatrzymuje się za wilkiem w 30 m.
	var path: Array[Vector3] = []
	for i in 150:
		path.append(Vector3(float(i) * 0.2, 0.05, float(i) * 0.08))
	var saw_search := false
	var saw_track := false
	_fast(true)
	for i in 2400:
		if i < path.size():
			p.global_position = path[i]
		await tree.physics_frame
		if w.state == WildlifeActor.State.SEARCH:
			saw_search = true
			if w.current_anim_logical == &"Track":
				saw_track = true
		if saw_search and w.reacquire_count > 0:
			break
	_fast(false)
	assert_true(saw_search, "zgubiony cel: tropienie (SEARCH)")
	assert_true(w.oneshot_log.has(&"Sniff_Ground"), "węszenie przy ziemi w miejscu utraty kontaktu")
	assert_true(saw_track, "marsz po śladzie z nosem przy ziemi (Track)")
	assert_gt(w.reacquire_count, 0, "odnalazł gracza po śladzie")
	assert_true(w.state in [WildlifeActor.State.CHASE, WildlifeActor.State.ATTACK, WildlifeActor.State.CIRCLE], "wznowiony pościg (%s)" % WildlifeActor.state_name(w.state))
	await _cleanup(a)


## Wataha: krążenie wokół gracza (Pace_L/Pace_R), ataki po kolei (najwyżej jeden wilk naraz w ATTACK).
func test_wolf_pack_circles_and_attacks_in_turns() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	var p := a["player"] as PlayerController
	var wolves: Array[WildlifeActor] = []
	for i in 3:
		var ang := float(i) * TAU / 3.0
		var pos := Vector3(sin(ang) * 9.0, 0.05, -cos(ang) * 9.0)
		wolves.append(_spawn(a, &"black_wolf", pos, _yaw_to(pos, Vector3.ZERO), 9))
	await _frames(2)
	d.update_neighbors()
	var max_attacking := 0
	var paced := false
	_fast(true)
	for _i in 2400:
		await tree.physics_frame
		var n := 0
		for w in wolves:
			if w.state == WildlifeActor.State.ATTACK and w._attack_pre <= 0.0:
				n += 1
			if w.current_anim_logical == &"Pace_L" or w.current_anim_logical == &"Pace_R":
				paced = true
		max_attacking = maxi(max_attacking, n)
	_fast(false)
	var started := 0
	var circled := 0
	for w in wolves:
		started += w.attacks_started
		circled += w.circle_count
		assert_eq(w.target_node, p, "cel watahy: gracz")
	assert_ge(float(started), 3.0, "kolejne wypady (%d)" % started)
	assert_gt(circled, 0, "krążenie po ataku / w oczekiwaniu")
	assert_true(paced, "klipy krążenia Pace_L / Pace_R")
	assert_eq(max_attacking, 1, "ataki po kolei (żeton watahy)")
	await _cleanup(a)


## Ryś: przyczajenie (Crouch) i skok (Pounce) z kilku metrów, z przemieszczeniem w locie.
func test_lynx_crouches_then_pounces() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var lynx := _spawn(a, &"lynx", Vector3(0.0, 0.05, -7.0), PI)
	await _frames(2)
	lynx._provoked_timer = 30.0
	lynx._begin_chase(p, WildlifeActor.ChaseKind.PLAYER)
	var crouch_pos := Vector3.INF
	var pounce_seen := false
	for _i in 600:
		await tree.physics_frame
		if lynx.state == WildlifeActor.State.ATTACK and lynx._attack_pre > 0.0 and crouch_pos == Vector3.INF:
			crouch_pos = lynx.global_position
		if lynx.active_oneshot() == &"Pounce":
			pounce_seen = true
		if pounce_seen and lynx.state != WildlifeActor.State.ATTACK:
			break
	assert_ne(crouch_pos, Vector3.INF, "przyczajenie przed skokiem")
	var ic := lynx.oneshot_log.find(&"Crouch")
	assert_true(ic >= 0 and lynx.oneshot_log.find(&"Pounce", ic) > ic, "Crouch → Pounce: %s" % str(lynx.oneshot_log))
	assert_true(lynx.attack_clip_log.has(&"Pounce"), "atak specjalny: skok")
	assert_gt(_flat(lynx.global_position, crouch_pos), 1.0, "skok przenosi ciało do celu")
	assert_gt(lynx.attacks_landed + lynx.attack_misses, 0, "skok rozstrzygnięty (trafienie albo chybienie)")
	await _cleanup(a)


## Niedźwiedź: ostrzeżenie → pozorowana szarża zatrzymana przed graczem (Bluff_Stop) → prawdziwa szarża.
func test_bear_bluff_charge_then_real_charge() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	var taken: Array[float] = []
	p.damage_taken.connect(func(v: float) -> void: taken.append(v))
	var bear := _spawn(a, &"bear", Vector3(0.0, 0.05, -11.0), PI)
	var dmg_at_bluff := -1
	var bluff_dist := INF
	_fast(true)
	for _i in 2400:
		await tree.physics_frame
		if bear.bluff_count > 0 and dmg_at_bluff < 0:
			dmg_at_bluff = taken.size()
			bluff_dist = _flat(bear.global_position, p.global_position)
		if bear.attacks_started > 0 and bear.bluff_count > 0:
			break
	_fast(false)
	assert_eq(bear.bluff_count, 1, "jedna pozorowana szarża")
	assert_true(bear.oneshot_log.has(&"Bluff_Stop"), "hamowanie blefu (Bluff_Stop)")
	assert_eq(dmg_at_bluff, 0, "blef bez ciosu")
	assert_gt(bluff_dist, bear.attack_range * 0.6, "zatrzymał się przed graczem (%.1f m)" % bluff_dist)
	assert_gt(bear.attacks_started, 0, "po blefie prawdziwa szarża i atak")
	await _cleanup(a)


## Osaczona koza (woda dookoła, wilk tuż obok): ostrzeżenie rogami, atak, potem dalsza ucieczka.
func test_cornered_goat_warns_and_rams() -> void:
	var a := await _arena()
	var d := a["director"] as WildlifeDirector
	(a["player"] as Node3D).global_position = Vector3(-90.0, 0.05, 0.0)
	var goat := _spawn(a, &"goat", Vector3(0.0, 0.05, 0.0), 0.0)
	var wolf := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, -2.1), PI)
	wolf.set_physics_process(false)
	goat.ground_height_fn = func(x: float, z: float) -> float: return 0.0 if Vector2(x, z).length() < 2.4 else -2.0
	await _frames(2)
	d.update_neighbors()
	var hp0 := wolf.current_hp
	var attacked := false
	_fast(true)
	for _i in 900:
		await tree.physics_frame
		if goat.state == WildlifeActor.State.ATTACK:
			attacked = true
		if attacked and goat.state == WildlifeActor.State.FLEE:
			break
	_fast(false)
	assert_gt(goat.defend_count, 0, "osaczona koza się broni")
	assert_true(goat.oneshot_log.has(&"Horn_Threat") or goat.oneshot_log.has(&"Stomp"), "ostrzeżenie przed atakiem: %s" % str(goat.oneshot_log))
	assert_true(goat.attack_clip_log.has(&"Attack") or goat.attack_clip_log.has(&"Headbutt_Charge"), "uderzenie rogami")
	assert_lt(wolf.current_hp, hp0, "wilk oberwał (take_hit)")
	assert_eq(goat.state, WildlifeActor.State.FLEE, "po ataku znów ucieka")
	await _cleanup(a)


## Odruchy w bezczynności: różne klipy, bez powtórzenia pod rząd, zależne od nastroju; kondycja zmienia chód.
func test_idle_fidgets_varied_and_condition_gaits() -> void:
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-45.0, 0.05, 0.0)
	var w := _spawn(a, &"black_wolf", Vector3(0.0, 0.05, 0.0), 0.0)
	await _frames(2)
	_fast(true)
	for _i in 4000:
		if w.state != WildlifeActor.State.IDLE:
			w._enter_state(WildlifeActor.State.IDLE)
		w._state_timer = 99.0
		await tree.physics_frame
	_fast(false)
	var h := w.fidget_history
	var distinct := {}
	for c in h:
		distinct[c] = true
	assert_ge(float(h.size()), 6.0, "odruchy co kilka sekund (%s)" % str(h))
	assert_ge(float(distinct.size()), 4.0, "różne odruchy (%s)" % str(h))
	for i in range(1, h.size()):
		assert_ne(h[i], h[i - 1], "bez powtórzenia pod rząd (%s)" % str(h))
	# Kondycja: zmęczenie → ciężki oddech i ciężki krok, rana → kulenie.
	w.fatigue = 0.8
	assert_eq(w._idle_base(), &"Pant", "po wysiłku ciężki oddech (Pant)")
	assert_eq(w.walk_clip_for(w.walk_speed, false), &"Walk_Tired", "zmęczony chód")
	w.fatigue = 0.0
	w.current_hp = w.max_hp * 0.2
	assert_true(w.mood()["limping"], "ranny kuleje")
	assert_eq(w.walk_clip_for(w.walk_speed, false), &"Limp", "chód kulejący")
	assert_lt(w._walk_mult(), 1.0, "kulejący wolniej")
	assert_gt(float(w._fidget_weights().get(&"Lick_Wound", 0.0)), 0.0, "ranny wylizuje ranę")
	# Zmęczenie rośnie w biegu.
	var deer := _spawn(a, &"deer", Vector3(30.0, 0.05, 0.0), 0.0)
	await _frames(2)
	deer.start_flee(Vector3(30.0, 0.0, 10.0), null, false)
	var peak := 0.0
	_fast(true)
	for _i in 900:
		await tree.physics_frame
		peak = maxf(peak, deer.fatigue)
	_fast(false)
	assert_gt(peak, 0.1, "długi bieg męczy (%.2f)" % peak)
	assert_lt(deer.fatigue, peak, "odpoczynek po biegu regeneruje")
	await _cleanup(a)


## Skok przez niską przeszkodę (kłoda) zamiast utknięcia.
func test_deer_leaps_low_obstacle() -> void:
	var a := await _arena()
	(a["player"] as Node3D).global_position = Vector3(-120.0, 0.05, 0.0)
	var log_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(12.0, 0.5, 0.5)
	col.shape = box
	log_body.add_child(col)
	(a["root"] as Node).add_child(log_body)
	log_body.global_position = Vector3(0.0, 0.25, -3.0)
	var deer := _spawn(a, &"deer", Vector3(0.0, 0.05, 0.0), 0.0)
	await _frames(2)
	deer.start_flee(Vector3(0.0, 0.0, 10.0), null, false)
	var crossed := false
	for _i in 600:
		await tree.physics_frame
		if deer.global_position.z < -4.0:
			crossed = true
			break
	assert_gt(deer.leap_count, 0, "skok (Leap)")
	assert_true(deer.oneshot_log.has(&"Leap"), "klip Leap")
	assert_true(crossed, "jeleń po drugiej stronie kłody (z = %.1f)" % deer.global_position.z)
	await _cleanup(a)


## Haki perków i efektów statusu (22.12): spowolnienie, obrażenia w czasie bez zachwiania, zastraszenie,
## poziom osobnika, zamrożenie (process_mode = DISABLED) i czyste wznowienie AI oraz animacji.
func test_status_hooks_slow_dot_frighten_level_freeze() -> void:
	var a := await _arena()
	var p := a["player"] as PlayerController
	p.global_position = Vector3(-45.0, 0.05, 0.0)
	# 4. Poziomy osobników w zakresie gatunku; niedźwiedź ≥ 12 (silny gatunek).
	var x := -30.0
	for sp in SPECIES:
		var lv: Array = WildlifeActor.species_config(sp)["level"]
		var w0 := _spawn(a, sp, Vector3(x, 0.05, 60.0), 0.0)
		x += 12.0
		assert_true(w0.creature_level >= int(lv[0]) and w0.creature_level <= int(lv[1]), "%s: poziom %d w zakresie %s" % [sp, w0.creature_level, str(lv)])
		if sp == &"bear":
			assert_ge(float(w0.creature_level), 12.0, "niedźwiedź silny (poziom ≥ 12)")
		w0.set_physics_process(false)
	# 1. Spowolnienie: ta sama ucieczka ze status_speed_scale 0,85 pokonuje mniej drogi.
	var dists: Array[float] = []
	for scale: float in [1.0, 0.85]:
		var deer := _spawn(a, &"deer", Vector3(0.0 if scale > 0.9 else 40.0, 0.05, 0.0), 0.0)
		await _frames(2)
		deer.status_speed_scale = scale
		var start := deer.global_position
		deer.start_flee(start + Vector3(0.0, 0.0, 10.0), null, false)
		await _frames(150)
		dists.append(_flat(deer.global_position, start))
		deer.set_physics_process(false)
	assert_lt(dists[1], dists[0] * 0.95, "spowolniony ucieka wolniej (%.1f < %.1f m)" % [dists[1], dists[0]])
	# 2. Obrażenia w czasie: HP spada, bez klipu trafienia i zachwiania; śmierć zwykłą ścieżką.
	var wolf := _spawn(a, &"black_wolf", Vector3(-20.0, 0.05, 45.0), 0.0)
	await _frames(3)
	var hp0 := wolf.current_hp
	var hits0 := wolf.hits_taken
	wolf.apply_status_damage(6.0, &"fire", p)
	assert_almost_eq(wolf.current_hp, hp0 - 6.0, 0.01, "podpalenie zabiera HP")
	assert_almost_eq(wolf._flinch_timer, 0.0, 0.0001, "bez zachwiania")
	assert_false(String(wolf.current_anim_logical).begins_with("Hit"), "bez klipu trafienia")
	assert_eq(wolf.hits_taken, hits0, "nie liczy się jako cios")
	wolf.apply_status_damage(9999.0, &"ice", p)
	assert_true(wolf.is_dead, "śmierć od efektu")
	assert_true(wolf.killed_by_player, "zdobycz gracza (łowy)")
	assert_true(wolf.can_be_harvested(), "trofeum do oskórowania")
	assert_true(wolf.is_death_clip(wolf.current_anim_logical), "zwykła animacja śmierci")
	# 3. Zastraszenie: ucieczka na czas, drugi raz false, martwy false; potem powrót do spokoju.
	var lynx := _spawn(a, &"lynx", Vector3(-60.0, 0.05, -40.0), 0.0)
	await _frames(2)
	p.global_position = Vector3(-60.0, 0.05, -35.0)
	assert_true(lynx.frighten(p, 2.0), "zastraszony ryś ucieka")
	assert_eq(lynx.state, WildlifeActor.State.FLEE, "stan FLEE")
	assert_false(lynx.frighten(p, 2.0), "już ucieka — false")
	assert_false(wolf.frighten(p, 2.0), "martwy — false")
	p.global_position = Vector3(-45.0, 0.05, 0.0)
	assert_true(await _until(func() -> bool: return lynx.state != WildlifeActor.State.FLEE, 260), "po czasie zastraszenia koniec ucieczki")
	# Zamrożenie: process_mode = DISABLED na 2 s — ciało i animacja stoją, potem AI i animacja ruszają dalej.
	var deer2 := _spawn(a, &"deer", Vector3(20.0, 0.05, -30.0), 0.0)
	await _frames(2)
	deer2.start_flee(Vector3(20.0, 0.0, -20.0), null, false)
	await _frames(60)
	var prev_mode := deer2.process_mode
	deer2.process_mode = Node.PROCESS_MODE_DISABLED
	var fpos := deer2.global_position
	var apos := deer2._anim_player.current_animation_position
	await _frames(120)
	assert_lt(deer2.global_position.distance_to(fpos), 0.001, "zamrożony stoi")
	assert_almost_eq(deer2._anim_player.current_animation_position, apos, 0.0001, "zamrożona animacja")
	deer2.process_mode = prev_mode
	await _frames(30)
	assert_gt(_flat(deer2.global_position, fpos), 1.0, "po odmrożeniu ucieka dalej")
	assert_eq(deer2.state, WildlifeActor.State.FLEE, "stan AI zachowany")
	assert_true(deer2._anim_player.is_playing(), "animacja gra dalej")
	await _cleanup(a)
