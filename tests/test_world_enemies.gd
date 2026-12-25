extends GutTest

## Przeciwnicy na scenes/world/world_map.tscn: markery węzła Wrogowie (LOK_/ENEMY_), eksport JSON,
## rozmieszczenie, pojawianie się z markerów, wyzwalacze obozów, śmierć gracza, oddalenie, brak odradzania,
## prędkości klas, szablony Fala i Jaskinia.

const SCENE := "res://scenes/world/world_map.tscn"
const SPAWN := Vector2(-8.0, -30.0)
const FORT_GATE := Vector2(74.0, 46.0)
## Lokacja → pasmo poziomów (strefa: start 5–6, pola i gospodarstwo 6–7, las i jezioro 7–8, góry 8–9, fort 8–10).
const BANDS := {
	"LOK_Droga": [5, 6], "LOK_Pustkowie_Zachodnie": [5, 6], "LOK_Wiatrak": [6, 7], "LOK_Pola_Patrol": [6, 7],
	"LOK_Pola_Oboz": [6, 7], "LOK_Jezioro": [7, 8], "LOK_Las_Oboz": [7, 8], "LOK_Las_Patrol": [7, 8],
	"LOK_Las_Samotnik": [7, 8], "LOK_Gory_Zachod": [8, 9], "LOK_Wschodnia_Polana": [8, 9], "LOK_Gran": [8, 9],
	"LOK_Fort": [8, 10], "LOK_Staw": [5, 6], "LOK_Ghule_Wylot": [7, 8],
}


func _data() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(EnemySpawns.MARKERS_PATH))


func _markers() -> Array:
	var out: Array = []
	for g: Dictionary in _data()["groups"]:
		for m: Dictionary in g["markers"]:
			var e := m.duplicate()
			e["group"] = g
			out.append(e)
	return out


func _xz(a: Array) -> Vector2:
	return Vector2(float(a[0]), float(a[2]))


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _open_world() -> Dictionary:
	var world := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	await _frames(6)
	world.player.god_mode = true
	return {"world": world, "d": world.enemies, "p": world.player}


func _close(a: Dictionary) -> void:
	(a["world"] as Node).queue_free()
	await tree.process_frame
	await tree.process_frame


func _place(a: Dictionary, x: float, z: float) -> void:
	var p := a["p"] as PlayerController
	var d := a["d"] as EnemyDirector
	p.global_position = Vector3(x, d.ground_height(x, z) + 0.3, z)
	p.velocity = Vector3.ZERO


func _index(d: EnemyDirector, marker: String) -> int:
	for i in d.records.size():
		if d.records[i]["name"] == marker:
			return i
	return -1


func _group_records(d: EnemyDirector, group: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for rec in d.records:
		if d.groups[int(rec["pack"])]["name"] == group:
			out.append(rec)
	return out


func _kill(e: PlayerController) -> void:
	e.god_mode = false
	e.brief_invulnerability_timer = 0.0
	e.take_hit(1.0e7, 1, true, Vector3.FORWARD, null, false)


func test_scene_markers_and_json_in_sync() -> void:
	var scene := (load(SCENE) as PackedScene).instantiate()
	var spawns := scene.get_node_or_null("Wrogowie") as EnemySpawns
	assert_not_null(spawns, "węzeł Wrogowie")
	var exported: Variant = JSON.parse_string(JSON.stringify(spawns.to_data()))
	assert_eq(exported, _data(), "enemy_markers.json zgodny ze sceną (uruchom export_enemy_markers.gd)")
	var names := {}
	var rx := RegEx.create_from_string("^ENEMY_(Bandyta|Lotr|Zbir|Ghul|Topielec|Wezoludz)_\\d+$")
	for g in spawns.groups():
		assert_true(String(g.name).begins_with("LOK_"), "grupa LOK_: %s" % g.name)
		assert_eq(g.owner, scene, "owner grupy %s" % g.name)
		for m in g.markers():
			var hit := rx.search(String(m.name))
			assert_true(hit != null and hit.get_string(1) == m.enemy_class, "nazwa ENEMY_<Klasa>_<nr>: %s (%s)" % [m.name, m.enemy_class])
			assert_false(names.has(m.name), "unikalna nazwa %s" % m.name)
			assert_eq(m.owner, scene, "owner markera %s" % m.name)
			assert_true(m.weapon == "auto" or String(m.resolved_weapon()) == m.weapon, "broń pasuje do klasy: %s" % m.name)
			names[m.name] = true
		if g.template in EnemyGroup.TRIGGER_TEMPLATES:
			assert_true(g.trigger() != null and g.trigger_radius() > 0.0, "wyzwalacz Area3D: %s" % g.name)
		if g.template == "Patrol":
			assert_ge(g.patrol_nodes().size(), 2, "punkty PATROL_n: %s" % g.name)
		if g.template == "Samotnik":
			assert_eq(g.markers().size(), 1, "samotnik: %s" % g.name)
		assert_true(g.template != "Jaskinia" and g.template != "Fala", "na mapie świata bez jaskiń i fal: %s" % g.name)
	assert_true(names.size() >= 30 and names.size() <= 50, "30–50 markerów: %d" % names.size())
	scene.free()


func test_levels_in_bands_and_guards() -> void:
	for g: Dictionary in _data()["groups"]:
		var band: Array = BANDS.get(g["name"], [])
		assert_false(band.is_empty(), "znana lokacja %s" % g["name"])
		if band.is_empty():
			continue
		assert_eq([int(g["band"][0]), int(g["band"][1])], band, "pasmo %s" % g["name"])
		for m: Dictionary in g["markers"]:
			var l := int(m["level"])
			assert_true(l >= band[0] and l <= band[1], "%s: poziom %d w paśmie %s" % [m["name"], l, band])
			assert_true(absi(l - int(g["level"])) <= 1, "%s: poziom grupy ±1" % m["name"])
	for post: Array in [[FORT_GATE, 6.0]]:
		var n := 0
		for m: Dictionary in _markers():
			if m["template"] == "Straz" and _xz(m["pos"]).distance_to(post[0]) <= float(post[1]):
				n += 1
		assert_ge(n, 2, "straż przy %s" % post[0])


func test_markers_on_land_and_away_from_spawn() -> void:
	var wd := WorldMapData.new()
	wd.load_all()
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	var points: Array = []
	for g: Dictionary in _data()["groups"]:
		for m: Dictionary in g["markers"]:
			points.append([m["name"], m["pos"]])
		for i in (g["patrol"] as Array).size():
			points.append(["%s PATROL_%d" % [g["name"], i + 1], g["patrol"][i]])
	# Topielce stoją i brodzą przy brzegu — ich grupy nie podlegają warunkom „poza wodą”.
	var waders: Array[String] = []
	for g: Dictionary in _data()["groups"]:
		for m: Dictionary in g["markers"]:
			if m["class"] == "Topielec":
				waders.append(m["name"])
				waders.append(g["name"])
	for entry: Array in points:
		var w := _xz(entry[1])
		assert_gt(w.distance_to(SPAWN), 25.0, "%s: poza 25 m od startu" % entry[0])
		assert_almost_eq(float(entry[1][1]), d.ground_height(w.x, w.y), 0.2, "%s: na wysokości terenu" % entry[0])
		var water := WorldMapData.polyline_distance(PackedVector2Array(WorldMapData.STREAM_PTS), w)
		for r in wd.rivers:
			water = minf(water, WorldMapData.polyline_distance(r["points"], w))
		for b in wd.bodies:
			water = minf(water, WorldMapData.body_distance(b, w))
		if String(entry[0]).get_slice(" ", 0) in waders:
			continue
		assert_gt(water, 4.0, "%s: poza korytem rzeki i jeziorem" % entry[0])
		assert_gt(d.ground_height(w.x, w.y), -3.0, "%s: nad wodą" % entry[0])
	await _close(a)


func test_director_spawns_every_marker_on_navmesh() -> void:
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	assert_not_null(d, "reżyser na world_map")
	assert_eq(d.records.size(), _markers().size(), "rekord na marker (bez plan_spawns)")
	assert_false(d.respawn_enabled, "bez odradzania")
	assert_eq(int(d.cfg("pressure_min_engaged", -1.0)), 0, "bez presji")
	await _frames(30)
	for e in d.active:
		assert_gt(Vector2(e.global_position.x, e.global_position.z).distance_to(SPAWN), 25.0, "nikt w 25 m od startu")
	for rec in d.records:
		if rec["trigger"]:
			assert_eq(rec["state"], &"dormant", "obóz czeka na wyzwalacz: %s" % rec["name"])
	for i in 600:
		if d.nav.bake_count > 0:
			break
		await tree.physics_frame
	assert_gt(float(d.nav.bake_count), 0.0, "siatka nawigacji wypieczona")
	# Mapa nawigacji składa regiony w tle (z zamkiem są dwa duże); pod obciążeniem 10 klatek to za mało.
	await _frames(120)
	var map := d.nav.map_rid()
	var from := Vector3(SPAWN.x, d.ground_height(SPAWN.x, SPAWN.y), SPAWN.y)
	for rec in d.records:
		var pos: Vector3 = rec["pos"]
		var path := NavigationServer3D.map_get_path(map, from, pos, true)
		assert_true(not path.is_empty() and Vector2(path[-1].x - pos.x, path[-1].z - pos.z).length() < 1.5, "droga od startu do %s" % rec["name"])
	d.set_physics_process(false)
	for e in d.active.duplicate():
		d._release(e)
	for i in d.records.size():
		await tree.physics_frame  # ciało z puli przenosi się w serwerze fizyki dopiero w kroku
		var e := d.spawn_record(i)
		var kind: StringName = d.records[i].get("monster", &"")
		if kind != &"":
			var m := d.records[i]["node"] as ArenaMonster
			assert_not_null(m, "marker pojawia potwora: %s" % d.records[i]["name"])
			if m != null:
				assert_eq(m.enemy_level, int(d.records[i]["level"]), "poziom z markera")
				var hp := roundf(float(EnemyDirector.tier_for_level(m.enemy_level)["hp"]) * float(ArenaMonster.kind_config(kind)["hp_mult"]))
				assert_almost_eq(m.current_hp, hp, 0.5, "pełne HP z drabinki x gatunek")
				m.set_physics_process(false)
			continue
		assert_not_null(e, "marker pojawia przeciwnika: %s" % d.records[i]["name"])
		if e == null:
			continue
		var pos: Vector3 = d.records[i]["pos"]
		assert_lt(Vector2(e.global_position.x - pos.x, e.global_position.z - pos.z).length(), 0.1, "w markerze: %s" % d.records[i]["name"])
		assert_eq(e.weapon_id, d.records[i]["weapon"], "broń z markera")
		assert_eq(e.enemy_level, int(d.records[i]["level"]), "poziom z markera")
		assert_almost_eq(e.current_hp, float(EnemyDirector.tier_for_level(e.enemy_level)["hp"]), 0.5, "pełne HP z drabinki")
		assert_eq(e.brain == EnemyCombatant.Brain.PATROL, d.records[i]["template"] == "Patrol", "patrol tylko z szablonu: %s" % d.records[i]["name"])
		e.set_physics_process(false)
	await _close(a)


func test_camp_trigger() -> void:
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	var camp := _group_records(d, "LOK_Wiatrak")
	assert_eq(camp.size(), 4, "obóz przy wiatraku")
	await _frames(30)
	assert_true(camp[0]["node"] == null, "przed wejściem w wyzwalacz nikogo")
	_place(a, -30.0, -12.0)  # w promieniu 40 m od środka obozu, ok. 28 m od niego
	await _frames(90)
	var sleeping := 0
	for rec in camp:
		assert_eq(rec["state"], &"active", "obóz się pojawił: %s" % rec["name"])
		var e: EnemyCombatant = rec["node"]
		if e != null and e.dozing:
			sleeping += 1
	assert_ge(sleeping, 1, "obóz drzemie (poza wartownikiem)")
	await _close(a)


func test_no_respawn_and_far_release_keeps_hp() -> void:
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	_place(a, -52.0, -12.0)
	await _frames(90)
	var idx := _index(d, "ENEMY_Zbir_01")
	assert_true(idx >= 0, "marker samotnika")
	var rec: Dictionary = d.records[idx]
	assert_eq(rec["state"], &"active", "samotnik aktywny")
	var e: EnemyCombatant = rec["node"]
	var hp := e.max_hp * 0.4
	e.current_hp = hp
	_place(a, 80.0, 85.0)  # daleko za despawn_radius
	await _frames(40)
	assert_eq(rec["state"], &"dormant", "daleki wraca do puli")
	assert_almost_eq(float(rec["hp"]), hp, 0.5, "HP zapamiętane")
	_place(a, -52.0, -12.0)
	await _frames(90)
	e = rec["node"]
	assert_not_null(e, "pojawia się ponownie")
	assert_almost_eq(e.current_hp, hp, 0.5, "HP bez zmian po oddaleniu")
	assert_lt(e.global_position.distance_to(rec["pos"]), 1.5, "na posterunku")
	_kill(e)
	e.corpse_time = 100.0
	await _frames(40)
	assert_eq(rec["state"], &"dead", "pokonany")
	d._clock += 100000.0
	await _frames(60)
	assert_eq(rec["state"], &"dead", "nie odradza się")
	assert_true(rec["node"] == null, "brak ciała zastępczego")
	d.set_enemies_enabled(false)
	d.set_enemies_enabled(true)
	await _frames(40)
	assert_eq(rec["state"], &"dead", "przełącznik F7 nie wskrzesza")
	await _close(a)


func test_player_death_resets_world() -> void:
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	var p := a["p"] as PlayerController
	_place(a, -30.0, -12.0)
	await _frames(90)
	var camp := _group_records(d, "LOK_Wiatrak")
	var killed: Dictionary = camp[0]
	var hurt: Dictionary = camp[1]
	assert_not_null(killed["node"], "obóz aktywny")
	assert_not_null(hurt["node"], "obóz aktywny")
	(hurt["node"] as EnemyCombatant).current_hp = 7.0
	var victim: EnemyCombatant = killed["node"]
	_kill(victim)
	victim.corpse_time = 100.0
	await _frames(40)
	assert_eq(killed["state"], &"dead", "poległy przed śmiercią gracza")
	_kill(p)
	assert_true(p.is_dead, "gracz poległ")
	await _frames(int((EnemyDirector.PLAYER_RESPAWN_SEC + 0.7) * 60.0))
	assert_false(p.is_dead, "gracz odrodzony")
	assert_lt(Vector2(p.global_position.x, p.global_position.z).distance_to(SPAWN), 1.0, "na starcie")
	for rec in d.records:
		assert_true(rec["state"] != &"dead", "polegli wracają: %s" % rec["name"])
		assert_lt(float(rec["hp"]), 0.0, "bez zapamiętanych obrażeń: %s" % rec["name"])
		if rec["node"] != null:
			var e: EnemyCombatant = rec["node"]
			assert_almost_eq(e.current_hp, e.max_hp, 0.5, "pełne HP: %s" % rec["name"])
	for g in d.groups:
		assert_false(g["triggered"], "wyzwalacz od nowa: %s" % g["name"])
	p.god_mode = true
	_place(a, -30.0, -12.0)
	await _frames(90)
	for rec in camp:
		assert_eq(rec["state"], &"active", "obóz wraca w komplecie: %s" % rec["name"])
		var e: EnemyCombatant = rec["node"]
		if e != null:
			assert_false(e.is_dead, "żywy")
			assert_almost_eq(e.current_hp, e.max_hp, 0.5, "pełne HP")
	await _close(a)


func test_leash_returns_to_post() -> void:
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	_place(a, -52.0, -12.0)
	await _frames(90)
	var rec: Dictionary = d.records[_index(d, "ENEMY_Zbir_01")]
	var e: EnemyCombatant = rec["node"]
	assert_not_null(e, "samotnik aktywny")
	e.current_hp = 50.0
	e.on_ally_call((a["p"] as Node3D).global_position, null)
	e.brain = EnemyCombatant.Brain.CHASE
	e.target = a["p"]
	_place(a, -52.0, 30.0)  # 66 m od posterunku (-52, -36), w zasięgu despawn
	await _frames(30)
	assert_true(e.brain == EnemyCombatant.Brain.RETURN or e.brain == EnemyCombatant.Brain.IDLE, "wraca na posterunek i porzuca pościg (stan %d)" % e.brain)
	assert_true(e.target == null, "cel porzucony")
	assert_almost_eq(e.current_hp, 50.0, 0.5, "HP bez zmian")
	await _close(a)


func test_speed_multipliers() -> void:
	var a := await _open_world()
	var d := a["d"] as EnemyDirector
	var p := a["p"] as PlayerController
	d.set_physics_process(false)
	var expected := {WeaponDatabase.DAGGER: 1.0, WeaponDatabase.CROSSBOW: 0.8, WeaponDatabase.SWORD_1H: 0.8, WeaponDatabase.AXE: 0.6, WeaponDatabase.SWORD_2H: 0.6}
	assert_false(p.locomotion is EnemyLocomotion, "gracz bez limitu")
	for w: StringName in expected:
		var e := d.spawn_at(Vector3(-52.0, d.ground_height(-52.0, -36.0) + 0.05, -36.0), 0.0, w, 6, 3)
		e.set_physics_process(false)
		var cap := float(expected[w]) * LocomotionState.RUN_SPEED
		assert_true(e.locomotion is EnemyLocomotion, "%s: lokomocja przeciwnika" % w)
		var v := Vector3.ZERO
		for i in 60:
			v = e.locomotion.step(1.0 / 60.0, Vector2(0.0, -1.0), true, 0.0, false)
		assert_almost_eq(v.length(), cap, 0.02, "%s: prędkość biegu" % w)
		for i in 60:
			v = e.locomotion.step(1.0 / 60.0, Vector2(0.0, -0.6), true, 0.0, false)
		assert_le(v.length(), cap + 0.001, "%s: chód nie przekracza limitu" % w)
		d._release(e)
	await _close(a)


## Fala i Jaskinia nie mają miejsc na mapie świata — sprawdzenie na płaskiej scenie testowej.
func test_wave_and_cave_templates() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	shape.shape = box
	shape.position.y = -0.5
	floor_body.add_child(shape)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	player.position = Vector3(30.0, 0.05, 30.0)  # przed dodaniem: inaczej wyzwalacz widzi ciało w (0, 0, 0)
	root.add_child(player)
	player.god_mode = true
	var spawns := EnemySpawns.new()
	root.add_child(spawns)
	for template: String in ["Fala", "Jaskinia"]:
		var g := EnemyGroup.new()
		g.name = "LOK_" + template
		g.template = template
		g.position = Vector3(0.0, 0.0, 0.0 if template == "Fala" else -28.0)
		spawns.add_child(g)
		for i in 2:
			var m := EnemyMarker.new()
			m.name = "ENEMY_Bandyta_%s%d" % [template, i]
			m.wave = i + 1
			m.position = Vector3(float(i) * 3.0, 0.05, 0.0)
			g.add_child(m)
		var area := Area3D.new()
		var cs := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 10.0
		cs.shape = sphere
		area.add_child(cs)
		g.add_child(area)
	var d := EnemyDirector.new()
	d.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(d)
	d.build(null, player)
	d.load_layout(spawns, EnemySpawns.world_settings())
	await _frames(40)
	assert_eq(d.active.size(), 0, "przed wyzwalaczem pusto")
	player.global_position = Vector3(4.0, 0.05, 4.0)
	await _frames(60)
	var wave := _group_records(d, "LOK_Fala")
	assert_eq(wave[0]["state"], &"active", "pierwsza fala")
	assert_eq(wave[1]["state"], &"dormant", "druga czeka")
	var first: EnemyCombatant = wave[0]["node"]
	_kill(first)
	await _frames(60)
	assert_eq(wave[1]["state"], &"active", "druga fala po pokonaniu pierwszej")
	assert_almost_eq(float(d.groups[1]["return_radius"]), 10.0, 0.01, "jaskinia trzyma się swojego promienia")
	root.queue_free()
	await tree.process_frame
	await tree.process_frame
