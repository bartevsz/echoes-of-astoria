extends GutTest

## Arena treningowa (scripts/world/training_arena.gd): portal w jaskini J-17 i powrot, przyciski „kodow” zmieniajace prawdziwe
## statystyki (CharacterProgression / PlayerController), przywolywanie wrogow (poziom i HP z HpScaling) oraz dwa potwory
## (ghul, topielec): ataki zadajace obrazenia graczowi przez take_hit, reakcje na trafienia, smierc i XP.

const SCENE := "res://scenes/world/start_region.tscn"
const ARENA_POS := Vector3(3000.0, 120.0, 3000.0)

var _world: Node3D = null


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _get_world() -> Node3D:
	if _world != null:
		return _world
	_world = (load(SCENE) as PackedScene).instantiate() as Node3D
	tree.root.add_child(_world)
	await tree.physics_frame
	await tree.process_frame
	await tree.physics_frame
	await tree.physics_frame
	return _world


## Samodzielna arena (bez swiata): gracz, rezyser wrogow i TrainingArena w korzeniu.
func _fixture() -> Dictionary:
	var root := Node3D.new()
	root.name = "ArenaFixture"
	tree.root.add_child(root)
	var arena := TrainingArena.new()
	arena.name = "TrainingArena"
	arena.position = ARENA_POS
	root.add_child(arena)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return ARENA_POS.y
	root.add_child(director)
	await tree.process_frame
	director.build(null, player)
	arena.bind(player, director, null)
	player.global_position = arena.arena_to_global(TrainingArena.ENTRY_LOCAL)
	await _frames(3)
	return {"root": root, "arena": arena, "player": player, "director": director}


func _cleanup(f: Dictionary) -> void:
	(f["root"] as Node).queue_free()
	await tree.process_frame


func _snap(p: PlayerController) -> Dictionary:
	return {"level": p.progression.level, "pool": p.progression.unspent_points, "perks": p.progression.perk_points, "hp": p.max_hp,
		"stam": p.stamina.max_stamina, "attrs": p.progression.get_all_attributes()}


func _button(arena: TrainingArena, action: StringName, arg: Variant = null) -> Node3D:
	for b in arena.buttons:
		if StringName(b.get_meta(&"arena_action")) == action and str(b.get_meta(&"arena_arg", 0)) == str(arg if arg != null else 0):
			return b
	return null


## Naciska przycisk jak gracz: promien z przodu tablicy w kierunku przycisku -> pick_interactable -> press.
func _press_physical(arena: TrainingArena, b: Node3D) -> bool:
	var origin := b.global_position + b.global_basis.z * 1.8
	var picked := arena.pick_interactable(origin, (b.global_position - origin).normalized())
	if picked != b:
		return false
	return arena.press(StringName(picked.get_meta(&"arena_action")), picked.get_meta(&"arena_arg", 0))


# --- swiat: portal w jaskini i powrot ---------------------------------------------------------------------

func test_arena_nodes_in_scene_and_portal_clear_of_rock() -> void:
	var world := await _get_world()
	var ta := world.get_node_or_null("TrainingArena") as TrainingArena
	assert_not_null(ta, "TrainingArena zapisana w start_region.tscn")
	if ta == null:
		return
	assert_gt(ta.global_position.distance_to(Vector3.ZERO), 1500.0, "arena daleko poza wycinkiem 512 m")
	var gen := ta.get_node_or_null("Wygenerowane")
	assert_not_null(gen, "zawartosc areny zbudowana")
	assert_not_null(gen.get_node_or_null("Podloga") if gen != null else null, "podloga")
	assert_not_null(gen.get_node_or_null("PortalPowrotny") if gen != null else null, "portal powrotny w arenie")
	assert_ge(float(ta.buttons.size()), 30.0, "przyciski na tablicach")
	var cave := (world.get("terrain") as TerraIncognitaTerrain).cave_j17
	assert_not_null(ta.cave_portal, "portal w jaskini J-17")
	if ta.cave_portal == null:
		return
	assert_eq(ta.cave_portal.get_parent(), cave, "portal jest dzieckiem jaskini")
	# portal stoi w wolnej przestrzeni komory (ramka 3,6 x 4,2 x 1,8 m bez przeciec ze skala)
	var shp := BoxShape3D.new()
	shp.size = Vector3(3.4, 4.0, 1.6)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shp
	q.collision_mask = 1
	q.transform = Transform3D(ta.cave_portal.global_basis, ta.cave_portal.global_position + Vector3(0.0, 2.1, 0.0))
	assert_eq(world.get_world_3d().direct_space_state.intersect_shape(q, 4).size(), 0, "ramka portalu nie przecina skaly")
	# punkt wyjscia z areny: kapsula gracza bez kolizji i grunt pod nogami
	var exit_p := ta._cave_portal_exit
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.7
	q.shape = cap
	q.transform = Transform3D(Basis.IDENTITY, exit_p + Vector3(0.0, 1.0, 0.0))
	assert_eq(world.get_world_3d().direct_space_state.intersect_shape(q, 4).size(), 0, "punkt wyjscia wolny")
	var rq := PhysicsRayQueryParameters3D.create(exit_p + Vector3.UP, exit_p + Vector3.DOWN * 2.0, 1)
	assert_false(world.get_world_3d().direct_space_state.intersect_ray(rq).is_empty(), "grunt pod punktem wyjscia")


func test_portal_teleports_there_and_back() -> void:
	var world := await _get_world()
	var ta := world.get_node("TrainingArena") as TrainingArena
	var player := world.get("player") as PlayerController
	assert_not_null(player, "gracz w swiecie")
	assert_true(ta.player == player, "arena podpieta do gracza swiata")
	assert_not_null(ta.director, "arena ma reżysera wrogow swiata")
	var cam := player.fpp_camera.camera if player.fpp_camera != null else null
	var sun := world.get_node("Sun") as DirectionalLight3D
	# stoimy przed portalem w jaskini, twarza do niego
	var portal := ta.cave_portal
	var fwd := ta.cave_portal.global_basis.z
	player.global_position = portal.global_position + fwd * 2.2 + Vector3(0.0, 0.1, 0.0)
	player.rotation.y = atan2(fwd.x, fwd.z)  # patrzy w -fwd, czyli na portal
	if player.fpp_camera != null:
		player.fpp_camera.pitch = 0.0
		player.fpp_camera.rotation.x = 0.0
	await _frames(3)
	var r := ta._look_ray()
	var picked := ta.pick_interactable(r[0], r[1])
	assert_not_null(picked, "patrzac na portal, promien trafia interakcje")
	assert_eq(StringName(picked.get_meta(&"arena_action")) if picked != null else &"", &"portal_enter", "to portal wejsciowy")
	player.interact_requested.emit()
	await _frames(2)
	assert_true(ta.in_arena, "po F gracz jest w arenie")
	assert_lt(player.global_position.distance_to(ta.arena_to_global(TrainingArena.ENTRY_LOCAL)), 2.0, "gracz w punkcie wejscia areny")
	assert_gt(player.global_position.distance_to(portal.global_position), 1500.0, "arena daleko od jaskini")
	assert_false(sun.visible, "slonce swiata wylaczone w arenie")
	if cam != null:
		assert_eq(cam.environment, ta._get_arena_env(), "kamera ma wlasne Environment areny")
	# w arenie: podloga pod nogami (gracz nie spada)
	await _frames(30)
	assert_gt(player.global_position.y, ta.global_position.y - 0.5, "gracz stoi na podlodze areny")
	# portal powrotny
	var back := ta.return_portal
	var bf := back.global_basis.z
	player.global_position = back.global_position + bf * 2.2 + Vector3(0.0, 0.05, 0.0)
	player.rotation.y = atan2(bf.x, bf.z)
	await _frames(3)
	r = ta._look_ray()
	picked = ta.pick_interactable(r[0], r[1])
	assert_eq(StringName(picked.get_meta(&"arena_action")) if picked != null else &"", &"portal_exit", "portal powrotny w zasiegu")
	ta._use_cd = 0.0
	player.interact_requested.emit()
	await _frames(2)
	assert_false(ta.in_arena, "po powrocie poza arena")
	assert_lt(player.global_position.distance_to(ta._cave_portal_exit), 2.0, "gracz wrocil przed portal w jaskini")
	assert_true(sun.visible, "slonce swiata przywrocone")
	if cam != null:
		assert_ne(cam.environment, ta._get_arena_env(), "Environment areny zdjete z kamery")


# --- przyciski -> prawdziwe statystyki -----------------------------------------------------------------------

func test_buttons_change_real_stats() -> void:
	var f := await _fixture()
	var arena := f["arena"] as TrainingArena
	var p := f["player"] as PlayerController
	assert_ge(float(arena.buttons.size()), 30.0, "tablice maja przyciski")
	# kazdy przycisk jest osiagalny wzrokiem (promien z przodu tablicy)
	var unreachable := 0
	for b in arena.buttons:
		var origin := b.global_position + b.global_basis.z * 1.8
		if arena.pick_interactable(origin, (b.global_position - origin).normalized()) != b:
			unreachable += 1
	assert_eq(unreachable, 0, "wszystkie przyciski osiagalne promieniem interakcji")
	# atrybuty: +1 i +10 dla kazdego z 7
	var start_hp := p.max_hp
	for attr in CharacterProgression.ALL_ATTRIBUTES:
		var before := p.progression.get_attribute(attr)
		var pool := p.progression.unspent_points
		assert_true(_press_physical(arena, _button(arena, &"attr", [attr, 1])), "%s +1" % attr)
		assert_eq(p.progression.get_attribute(attr), before + 1, "%s wzrosl o 1" % attr)
		assert_true(_press_physical(arena, _button(arena, &"attr", [attr, 10])), "%s +10" % attr)
		assert_eq(p.progression.get_attribute(attr), before + 11, "%s wzrosl o 11" % attr)
		assert_eq(p.progression.unspent_points, pool, "pula punktow nauki bez zmian po wydaniu")
	# limit 70: kolejne +10 na Silę (10+11=21 -> 31, 41, 51, 61, 71>70)
	for _i in 4:
		_press_physical(arena, _button(arena, &"attr", [&"sila", 10]))
	assert_eq(p.progression.get_attribute(&"sila"), 61, "Sila 61 po 5 x +10 i +1")
	assert_true(_press_physical(arena, _button(arena, &"attr", [&"sila", 10])), "+10 przy 61 dobija do limitu")
	assert_eq(p.progression.get_attribute(&"sila"), CharacterProgression.ability_max(), "limit 70 nie przekroczony")
	assert_true(_press_physical(arena, _button(arena, &"attr", [&"sila", 1])) == false, "ponad limit 70 odrzucone")
	# punkty nauki i perkow
	var pool0 := p.progression.unspent_points
	assert_true(_press_physical(arena, _button(arena, &"learn", 5)), "punkty nauki +5")
	assert_eq(p.progression.unspent_points, pool0 + 5, "punkty nauki +5")
	_press_physical(arena, _button(arena, &"learn", 25))
	assert_eq(p.progression.unspent_points, pool0 + 30, "punkty nauki +25")
	var perks0 := p.progression.perk_points
	_press_physical(arena, _button(arena, &"perk", 1))
	_press_physical(arena, _button(arena, &"perk", 5))
	assert_eq(p.progression.perk_points, perks0 + 6, "punkty perkow +1 i +5")
	# poziom: HP z tabeli bohatera, kondycja 100 + 5 / poziom
	var lvl0 := p.progression.level
	var stam0 := p.stamina.max_stamina
	var hp0 := p.max_hp
	_press_physical(arena, _button(arena, &"level", 5))
	assert_eq(p.progression.level, lvl0 + 5, "poziom +5")
	assert_almost_eq(p.max_hp, HpScaling.hero_max_hp(lvl0 + 5), 0.01, "max HP z tabeli bohatera po awansie")
	assert_gt(p.max_hp, hp0, "max HP wzroslo")
	assert_gt(p.stamina.max_stamina, stam0, "max kondycja wzrosla")
	assert_almost_eq(p.stamina.base_max, StaminaSystem.base_max_for_level(p.progression.level), 0.01, "kondycja bazowa wg poziomu (StaminaSystem)")
	assert_almost_eq(p.progression.unspent_points, pool0 + 30 + 5 * CharacterProgression.points_per_level(), 0.01, "awans daje punkty nauki")
	_press_physical(arena, _button(arena, &"level", 25))
	assert_eq(p.progression.level, lvl0 + 30, "poziom +25")
	_press_physical(arena, _button(arena, &"level", 25))
	assert_eq(p.progression.level, CharacterProgression.max_character_level(), "poziom ograniczony do maksimum postaci")
	assert_true(_press_physical(arena, _button(arena, &"level", 1)) == false, "na maksymalnym poziomie +1 odrzucone")
	# leczenie
	p.current_hp = 1.0
	p.stamina.current = 1.0
	assert_true(_press_physical(arena, _button(arena, &"heal")), "leczenie")
	assert_almost_eq(p.current_hp, p.max_hp, 0.01, "pelne HP")
	assert_almost_eq(p.stamina.current, p.stamina.max_stamina, 0.01, "pelna kondycja")
	# niesmiertelnosc: obrazenia nie odejmuja HP
	assert_false(p.god_mode, "start: smiertelny")
	_press_physical(arena, _button(arena, &"god"))
	assert_true(p.god_mode, "niesmiertelnosc wlaczona")
	var hp_god := p.current_hp
	p.receive_enemy_attack(50.0, null, false)
	assert_almost_eq(p.current_hp, hp_god, 0.001, "w trybie boga obrazenia nie odejmuja HP")
	_press_physical(arena, _button(arena, &"god"))
	assert_false(p.god_mode, "niesmiertelnosc wylaczona")
	# reset postaci
	_press_physical(arena, _button(arena, &"reset"))
	assert_eq(p.progression.level, 1, "reset: poziom 1")
	assert_eq(p.progression.unspent_points, 0, "reset: brak punktow")
	assert_eq(p.progression.perk_points, 0, "reset: brak perkow")
	assert_eq(p.progression.get_attribute(&"sila"), CharacterProgression.ability_start(), "reset: atrybuty startowe")
	assert_almost_eq(p.max_hp, start_hp, 0.01, "reset: HP poziomu 1")
	# selektor wroga: poziom 1..30 i typ
	assert_eq(arena.enemy_level, 1, "start: poziom wroga 1")
	_press_physical(arena, _button(arena, &"elevel", -1))
	assert_eq(arena.enemy_level, 1, "dolna granica 1")
	_press_physical(arena, _button(arena, &"elevel", 5))
	_press_physical(arena, _button(arena, &"elevel", 1))
	assert_eq(arena.enemy_level, 7, "+5 i +1")
	for _i in 6:
		_press_physical(arena, _button(arena, &"elevel", 5))
	assert_eq(arena.enemy_level, TrainingArena.ENEMY_LEVEL_MAX, "gorna granica 30 (tabela HP przeciwnikow)")
	var n_types := arena.enemy_types().size()
	assert_eq(n_types, 8, "5 humanoidow + 3 potwory")
	_press_physical(arena, _button(arena, &"etype", -1))
	assert_eq(arena.current_type(), &"topielec", "typ cofa sie cyklicznie na ostatni (topielec)")
	_press_physical(arena, _button(arena, &"etype", 1))
	assert_eq(arena.current_type(), arena.enemy_types()[0], "i naprzod na pierwszy")
	await _cleanup(f)


# --- przywolywanie: poziomy i HP ------------------------------------------------------------------------------

func test_spawned_enemy_levels_and_hp_match_scaling() -> void:
	var f := await _fixture()
	var arena := f["arena"] as TrainingArena
	var d := f["director"] as EnemyDirector
	for w in TrainingArena.HUMANOID_TYPES:
		for lvl in [1, 30]:
			var e := arena.spawn_enemy(w, lvl) as EnemyCombatant
			assert_not_null(e, "humanoid %s poz. %d" % [w, lvl])
			if e == null:
				continue
			assert_eq(e.enemy_level, lvl, "poziom %s" % w)
			assert_eq(e.weapon_id, w, "bron %s" % w)
			assert_almost_eq(e.max_hp, HpScaling.enemy_max_hp(lvl), 0.01, "HP humanoida %s poz. %d z tabeli" % [w, lvl])
			assert_true(e.is_in_group("enemies"), "w grupie enemies (cel broni gracza)")
			assert_lt(e.global_position.distance_to(arena.arena_to_global(TrainingArena.PIT_CENTER)), TrainingArena.PIT_RADIUS, "pojawia sie w dole areny")
	assert_eq(d.active.size(), 10, "humanoidzi u rezysera")
	var guard := 0
	while arena.spawn_enemy(&"dagger", 1) != null and guard < 30:
		guard += 1
	assert_eq(arena.alive_count(), TrainingArena.MAX_ENEMIES, "limit MAX_ENEMIES")
	arena.clear_enemies()
	assert_eq(arena.alive_count(), 0, "po usunieciu brak zywych")
	assert_eq(d.active.size(), 0, "rezyser oddal humanoidow do puli")
	for k in ArenaMonster.kinds():
		for lvl in [1, 8, 30]:
			var m := arena.spawn_enemy(k, lvl) as ArenaMonster
			assert_not_null(m, "potwor %s poz. %d" % [k, lvl])
			if m == null:
				continue
			assert_eq(m.enemy_level, lvl, "poziom potwora")
			assert_almost_eq(m.max_hp, roundf(HpScaling.enemy_max_hp(lvl) * float(ArenaMonster.kind_config(k)["hp_mult"])), 0.01, "HP %s poz. %d = tabela x mnoznik" % [k, lvl])
			assert_almost_eq(m.current_hp, m.max_hp, 0.001, "pelne HP")
			assert_true(m.is_in_group("enemies"), "potwor w grupie enemies")
			assert_eq(PerkCombat.target_level(m), lvl, "PerkCombat.target_level czyta enemy_level potwora")
	var over := arena.spawn_enemy(&"ghul", 99) as ArenaMonster
	assert_not_null(over, "poziom 99 jest obciety")
	if over != null:
		assert_eq(over.enemy_level, 30, "poziom obciety do 30")
	assert_eq(arena.clear_enemies() > 0, true, "usuniecie potworow")
	await _frames(2)
	assert_eq(tree.get_nodes_in_group(ArenaMonster.GROUP_MONSTERS).size(), 0, "potwory zwolnione")
	# przez przycisk: poziom i typ z selektora
	arena.enemy_level = 9
	arena.type_index = arena.enemy_types().find(&"topielec")
	assert_true(_press_physical(arena, _button(arena, &"spawn", 3)), "x3 przyciskiem")
	assert_eq(arena.alive_count(), 3, "trzech zywych")
	for e in arena.arena_enemies:
		assert_eq((e as ArenaMonster).kind, &"topielec", "typ z selektora")
		assert_eq((e as ArenaMonster).enemy_level, 9, "poziom z selektora")
	_press_physical(arena, _button(arena, &"clear"))
	assert_eq(arena.alive_count(), 0, "przycisk USUN")
	await _cleanup(f)


# --- ghul --------------------------------------------------------------------------------------------------------

func _spawn_near(f: Dictionary, kind: StringName, level: int, offset: Vector3) -> ArenaMonster:
	var arena := f["arena"] as TrainingArena
	var p := f["player"] as PlayerController
	p.global_position = arena.arena_to_global(Vector3(4.5, 0.1, 6.0))
	p.rotation.y = 0.0
	var pos := p.global_position + offset
	var yaw := atan2(-(p.global_position.x - pos.x), -(p.global_position.z - pos.z))
	var m := ArenaMonster.spawn(f["root"], kind, pos, yaw, level)
	m.target = p
	m.autonomous = false
	return m


func _run_until(cond: Callable, max_frames: int) -> bool:
	for _i in max_frames:
		await tree.physics_frame
		if cond.call():
			return true
	return false


func test_ghul_attacks_damage_player() -> void:
	var f := await _fixture()
	var p := f["player"] as PlayerController
	var g := _spawn_near(f, &"ghul", 10, Vector3(0.0, 0.0, -1.7)) as MonsterGhul
	await _frames(5)
	# 1) Szal pazurow
	var hp0 := p.current_hp
	assert_true(g.start_attack(&"frenzy"), "frenzy startuje")
	var ok := await _run_until(func() -> bool: return g.state != ArenaMonster.State.ATTACK, 240)
	assert_true(ok, "frenzy sie konczy")
	assert_gt(float(int(g.attacks_landed.get(&"frenzy", 0))), 0.0, "pazury trafily (frenzy)")
	assert_lt(p.current_hp, hp0, "gracz stracil HP od pazurow")
	assert_gt(g.last_damage_dealt, 0.0, "obrazenia z take_hit")
	assert_false(g.cooldown_ready(&"frenzy"), "frenzy ma cooldown")
	# 2) Skok: gracz stoi 7 m dalej
	await _frames(40)
	p.global_position = (f["arena"] as TrainingArena).arena_to_global(Vector3(4.5, 0.1, 6.0))
	g.global_position = p.global_position + Vector3(0.0, 0.0, -7.0)
	g.velocity = Vector3.ZERO
	await _frames(3)
	var hp1 := p.current_hp
	assert_eq(g._choose_attack(7.0), &"pounce", "na 7 m ghul wybiera skok")
	assert_true(g.start_attack(&"pounce"), "pounce startuje")
	await _frames(20)
	assert_eq(g.attack_phase, &"windup", "telegraf: przyklek i krag przed skokiem")
	assert_ge(float(g._marks.size()), 1.0, "krag ladowania na podlodze")
	ok = await _run_until(func() -> bool: return g.state != ArenaMonster.State.ATTACK, 300)
	assert_true(ok, "skok sie konczy")
	assert_gt(float(int(g.attacks_landed.get(&"pounce", 0))), 0.0, "skok trafil gracza w kregu")
	assert_lt(p.current_hp, hp1, "gracz stracil HP od skoku")
	assert_lt(g.global_position.distance_to(g._land_pos), 1.5, "ghul wyladowal w zaznaczonym kregu")
	# 3) Zer: ranny ghul leczy sie padlina
	await _frames(40)
	p.global_position = (f["arena"] as TrainingArena).arena_to_global(Vector3(4.5, 0.1, 14.0))
	g.global_position = (f["arena"] as TrainingArena).arena_to_global(Vector3(4.5, 0.1, -8.0))
	g.current_hp = g.max_hp * 0.4
	var carcass := (f["arena"] as TrainingArena).drop_carcass()
	carcass.global_position = g.global_position + Vector3(4.0, 0.0, 0.0)
	await _frames(3)
	assert_eq(g._choose_attack(22.0), &"feed", "ranny ghul przy padlinie wybiera zer")
	var hp_before := g.current_hp
	assert_true(g.start_attack(&"feed"), "feed startuje")
	ok = await _run_until(func() -> bool: return g.state != ArenaMonster.State.ATTACK, 900)
	assert_true(ok, "zer sie konczy")
	assert_gt(g.current_hp, hp_before + g.max_hp * 0.25, "zer wyleczyl ~30%% maks. HP")
	assert_lt(g.current_hp, g.max_hp + 0.01, "HP nie ponad maksimum")
	await _frames(2)
	assert_false(is_instance_valid(carcass) and not carcass.is_queued_for_deletion(), "padlina zjedzona")
	await _cleanup(f)


# --- topielec ---------------------------------------------------------------------------------------------------

func test_topielec_attacks_damage_player() -> void:
	var f := await _fixture()
	var arena := f["arena"] as TrainingArena
	var p := f["player"] as PlayerController
	var t := _spawn_near(f, &"topielec", 10, Vector3(0.0, 0.0, -9.0)) as MonsterTopielec
	await _frames(5)
	# 1) Plwocina: obrazenia i spowolnienie
	var hp0 := p.current_hp
	assert_eq(t._choose_attack(9.0) in [&"spit", &"submerge"], true, "na 9 m plwocina albo zanurzenie")
	assert_true(t.start_attack(&"spit"), "spit startuje")
	var ok := await _run_until(func() -> bool: return t.projectiles_fired > 0, 200)
	assert_true(ok, "pocisk wystrzelony po zapowiedzi")
	ok = await _run_until(func() -> bool: return int(t.attacks_landed.get(&"spit", 0)) > 0, 200)
	assert_true(ok, "plwocina trafila gracza")
	assert_lt(p.current_hp, hp0, "gracz stracil HP od plwociny")
	assert_lt(p.status_speed_scale, 1.0, "gracz spowolniony")
	ok = await _run_until(func() -> bool: return t.state != ArenaMonster.State.ATTACK, 200)
	assert_true(ok, "spit konczy sie")
	# 2) Chwyt: trzyma, ciagnie i zadaje obrazenia, pęka po obrazeniach potwora
	await _frames(30)
	p.global_position = arena.arena_to_global(Vector3(4.5, 0.1, 6.0))
	t.global_position = p.global_position + Vector3(0.0, 0.0, -1.9)
	t.velocity = Vector3.ZERO
	t.rotation.y = 0.0
	p.status_speed_scale = 1.0
	await _frames(3)
	var hp1 := p.current_hp
	assert_eq(t._choose_attack(1.9), &"grab", "z bliska chwyt")
	assert_true(t.start_attack(&"grab"), "grab startuje")
	ok = await _run_until(func() -> bool: return t.grabs_started > 0, 200)
	assert_true(ok, "chwyt zlapal gracza")
	var ticks_before := int(t.attacks_landed.get(&"grab_tick", 0))
	await _frames(90)
	assert_gt(float(int(t.attacks_landed.get(&"grab_tick", 0)) - ticks_before), 0.0, "tykniecia obrazen podczas trzymania")
	assert_lt(p.current_hp, hp1, "gracz traci HP w uchwycie")
	t.take_hit(t.max_hp * 0.09, 1, false, Vector3.BACK)
	await _frames(3)
	assert_ne(t.attack_phase, &"hold", "obrazenia przerywaja chwyt")
	ok = await _run_until(func() -> bool: return t.state != ArenaMonster.State.ATTACK, 300)
	assert_true(ok, "grab konczy sie")
	# 3) Zanurzenie i zasadzka
	await _frames(40)
	p.global_position = arena.arena_to_global(Vector3(4.5, 0.1, 8.0))
	p.rotation.y = 0.0
	t.global_position = p.global_position + Vector3(0.0, 0.0, -9.0)
	t.velocity = Vector3.ZERO
	t.set_cooldown(&"submerge", 0.0)
	await _frames(3)
	var hp2 := p.current_hp
	assert_true(t.start_attack(&"submerge"), "submerge startuje")
	ok = await _run_until(func() -> bool: return t.attack_phase == &"travel", 120)
	assert_true(ok, "potwor tonie")
	assert_false(t.is_in_group("enemies"), "pod ziemia poza grupa enemies (nie do trafienia)")
	var res := t.take_hit(10.0, 1, false, Vector3.BACK)
	assert_eq(res.get("reaction"), &"avoided", "pod ziemia nietykalny")
	ok = await _run_until(func() -> bool: return t.attack_phase == &"telegraph", 300)
	assert_true(ok, "doplynal pod gracza")
	assert_ge(float(t._marks.size()), 1.0, "krag wynurzenia znaczy miejsce")
	assert_lt(t.global_position.distance_to(p.global_position), 3.0, "zasadzka tuz przy graczu")
	ok = await _run_until(func() -> bool: return t.attack_phase == &"exposed", 200)
	assert_true(ok, "wynurzyl sie")
	assert_true(t.is_in_group("enemies"), "z powrotem w grupie enemies")
	assert_gt(float(int(t.attacks_landed.get(&"submerge", 0))), 0.0, "wybuch zasadzki trafil gracza stojacego w kregu")
	assert_lt(p.current_hp, hp2, "gracz stracil HP od zasadzki")
	assert_gt(t.damage_taken_mult, 1.0, "po wynurzeniu odsloniety")
	await _cleanup(f)


# --- reakcje na trafienia, smierc, XP ----------------------------------------------------------------------------

func test_monsters_react_die_and_grant_xp() -> void:
	var f := await _fixture()
	var arena := f["arena"] as TrainingArena
	var p := f["player"] as PlayerController
	var wc := p.weapon_controller as MeleeWeaponController
	assert_not_null(wc, "gracz ma kontroler broni")
	for k in ArenaMonster.kinds():
		var m := _spawn_near(f, k, 1, Vector3(0.0, 0.0, -2.5))
		await _frames(3)
		var hp0 := m.current_hp
		var res := m.take_hit(5.0, p.attacker_id, false, Vector3.FORWARD, p, true)
		assert_almost_eq(m.current_hp, hp0 - 5.0, 0.01, "%s: lekkie trafienie odejmuje HP" % k)
		assert_eq(res.get("reaction"), &"flinch", "%s: lekkie trafienie = drgniecie" % k)
		assert_eq(m.hits_taken, 1, "%s: licznik trafien" % k)
		var res2 := m.take_hit(5.0, p.attacker_id, true, Vector3.FORWARD, p, true)
		assert_eq(res2.get("reaction"), &"stagger", "%s: ciezkie trafienie = zachwianie" % k)
		assert_eq(m.state, ArenaMonster.State.STAGGER, "%s: stan zachwiania" % k)
		# trafienie prawdziwa sciezka broni gracza (take_hit + PerkCombat.after_hit -> XP)
		m.current_hp = 3.0
		var xp0 := p.progression.xp
		var lvl0 := p.progression.level
		var died_fired := [false]
		m.died.connect(func(_x: ArenaMonster) -> void: died_fired[0] = true)
		wc._deliver_hit(m, 50.0, false, Vector3.FORWARD)
		assert_true(m.is_dead, "%s: zabity" % k)
		assert_true(died_fired[0], "%s: sygnal died" % k)
		assert_false(m.is_in_group("enemies"), "%s: trup poza grupa enemies" % k)
		assert_true(m.is_in_group(ArenaMonster.GROUP_CORPSE), "%s: trup jako padlina" % k)
		var expect_xp := CharacterProgression.kill_xp(m)
		assert_gt(expect_xp, 0.0, "%s: kill_xp > 0" % k)
		assert_eq(p.progression.level, lvl0, "%s: bez awansu" % k)
		assert_almost_eq(p.progression.xp - xp0, expect_xp, 0.01, "%s: gracz dostal XP za zabicie" % k)
		await _frames(30)
		assert_gt(m.global_position.y, arena.global_position.y - 0.5, "%s: trup lezy na podlodze" % k)
		assert_eq(m.take_hit(5.0, 1, false, Vector3.FORWARD).get("reaction"), &"dead", "%s: trup nie przyjmuje trafien" % k)
		# kolejne XP: poziom potwora wyzszy -> wiecej XP (krzywa poziomu wroga)
		m.consume()
	var m10 := _spawn_near(f, &"ghul", 10, Vector3(0.0, 0.0, -2.5))
	var m1 := _spawn_near(f, &"ghul", 1, Vector3(3.0, 0.0, -2.5))
	assert_gt(CharacterProgression.kill_xp(m10), CharacterProgression.kill_xp(m1), "XP rosnie z poziomem potwora")
	await _cleanup(f)
