extends GutTest

## Arena-pentagram (scenes/world/pentagram_arena.tscn): zapisana geometria widoczna bez uruchamiania logiki, uklad gwiazdy
## (5 wierzcholkow co 72 stopnie, drogi i -> i+2), przejscia kapsula gracza z huba do kazdej sali i z powrotem, brak
## wypadania z planszy i blokada na zewnetrznych scianach, wrogowie sal (typ, poziom, HP z HpScaling), pusty hub z QUEST_*.

const SCENE := "res://scenes/world/pentagram_arena.tscn"
const R: float = PentagramLayout.TIP_RADIUS

var _time_scale_before: float = 1.0
var _ticks_before: int = 60
const SIM_DT: float = 1.0 / 60.0


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _fast(on: bool) -> void:
	# 8x szybciej niz w czasie rzeczywistym przy zachowaniu kroku fizyki 1/60 s (480 tickow x skala 8)
	if on:
		_time_scale_before = Engine.time_scale
		_ticks_before = Engine.physics_ticks_per_second
		Engine.physics_ticks_per_second = 480
		Engine.time_scale = 8.0
	else:
		Engine.time_scale = _time_scale_before
		Engine.physics_ticks_per_second = _ticks_before


## Scena w drzewie (z _ready); `with_player` = false usuwa gracza przed wejsciem do drzewa (czyste testy fizyki kapsuly).
func _arena(with_player: bool) -> PentagramArena:
	var a := (load(SCENE) as PackedScene).instantiate() as PentagramArena
	if not with_player:
		var p := a.get_node("Player")
		a.remove_child(p)
		p.free()
	tree.root.add_child(a)
	await _frames(3)
	return a


func _free(a: Node) -> void:
	a.queue_free()
	await tree.process_frame
	await tree.process_frame


func _count_named(n: Node, prefix: String) -> int:
	var c := 1 if String(n.name).begins_with(prefix) else 0
	for ch in n.get_children():
		c += _count_named(ch, prefix)
	return c


func _count_meta(n: Node, key: StringName) -> int:
	var c := 1 if n.has_meta(key) else 0
	for ch in n.get_children():
		c += _count_meta(ch, key)
	return c


# --- zapisana geometria (bez _ready) -----------------------------------------------------------------------------

func test_saved_geometry_visible_without_ready() -> void:
	var inst := (load(SCENE) as PackedScene).instantiate()
	assert_true(inst is PentagramArena, "korzen to PentagramArena")
	var geo := inst.get_node("Geometria")
	assert_not_null(geo, "wezel Geometria zapisany w scenie")
	var sale := geo.get_node("Sale")
	var rooms := 0
	for c in sale.get_children():
		if c is PentagramRoom:
			rooms += 1
			assert_true(c.owner == inst, "sala %s ma owner (widoczna w edytorze)" % c.name)
			assert_ge(c.get_node("Punkty").get_child_count(), 3, "sala %s ma punkty wrogow" % c.name)
			assert_not_null(c.get_node_or_null("Podloga"), "sala %s ma podloge" % c.name)
			assert_not_null(c.get_node_or_null("Panel_sali"), "sala %s ma panel sterowania" % c.name)
			assert_ge(_count_meta(c, &"arena_action"), 8, "panel sali %s ma przyciski" % c.name)
	assert_eq(rooms, 5, "5 sal treningowych")
	assert_eq(geo.get_node("Drogi").get_child_count(), 5, "5 drog")
	assert_not_null(geo.get_node("Hub/Podloga_Hub"), "podloga huba")
	assert_ge(geo.get_node("Sciany").get_child_count(), 60, "sciany sa zapisanymi wezlami")
	assert_ge(geo.get_node("Filary").get_child_count(), 20, "filary w naroznikach")
	assert_ge(geo.get_node("Pochodnie_przy_scianach").get_child_count(), 40, "pochodnie przy scianach")
	var bodies := 0
	var stack: Array[Node] = [geo]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is StaticBody3D:
			bodies += 1
		stack.append_array(n.get_children())
	assert_ge(bodies, 250, "geometria ma kolizje (StaticBody3D)")
	assert_ge(_count_meta(geo.get_node("Hub"), &"arena_action"), 30, "panele cheatow w hubie")
	assert_not_null(inst.get_node("Player"), "gracz w scenie")
	assert_not_null(inst.get_node("BasicHUD"), "HUD w scenie")
	assert_true(inst.get_node("Enemies") is EnemyDirector, "rezyser wrogow w scenie")
	assert_eq((inst.get_node("Enemies") as EnemyDirector).records.size(), 0, "rezyser bez losowych spawnow")
	inst.free()


# --- uklad gwiazdy --------------------------------------------------------------------------------------------------

func test_pentagram_layout_matches_scene() -> void:
	var tips := PentagramLayout.tips()
	assert_eq(tips.size(), 5, "5 wierzcholkow")
	for i in 5:
		var a := tips[i]
		var b := tips[(i + 1) % 5]
		assert_almost_eq(a.length(), R, 0.001, "wierzcholek %d na okregu" % i)
		assert_almost_eq(rad_to_deg(absf(a.angle_to(b))), 72.0, 0.01, "odstep 72 stopnie %d" % i)
	assert_ge(2.0 * R * sin(deg_to_rad(72.0)), 120.0, "gwiazda ma co najmniej 120 m w poprzek")
	assert_le(2.0 * R * 1.0, 160.0, "i najwyzej 160 m miedzy wierzcholkami")
	var inst := (load(SCENE) as PackedScene).instantiate()
	var geo := inst.get_node("Geometria")
	var roads := geo.get_node("Drogi").get_children()
	var touches := [0, 0, 0, 0, 0]
	for i in 5:
		var road := roads[i] as StaticBody3D
		var a := tips[i]
		var b := tips[(i + 2) % 5]
		var mid := (a + b) * 0.5
		assert_almost_eq(road.position.x, mid.x, 0.01, "srodek drogi %d x" % i)
		assert_almost_eq(road.position.z, mid.y, 0.01, "srodek drogi %d z" % i)
		var box := ((road.get_node("Kolizja") as CollisionShape3D).shape as BoxShape3D).size
		assert_almost_eq(box.x, a.distance_to(b), 0.01, "dlugosc drogi %d = cieciwa i -> i+2" % i)
		assert_almost_eq(box.z, PentagramLayout.ROAD_WIDTH, 0.001, "szerokosc drogi")
		var dir := Vector3(road.basis.x.x, 0.0, road.basis.x.z)
		var want := Vector3(b.x - a.x, 0.0, b.y - a.y).normalized()
		assert_almost_eq(absf(dir.dot(want)), 1.0, 0.0001, "kierunek drogi %d" % i)
		touches[i] += 1
		touches[(i + 2) % 5] += 1
	for i in 5:
		assert_eq(touches[i], 2, "do wierzcholka %d wchodza dwie drogi" % i)
	var sale := geo.get_node("Sale")
	for i in 5:
		var room := sale.get_child(i) as PentagramRoom
		assert_eq(room.room_index, i, "kolejnosc sal")
		assert_almost_eq(room.position.x, tips[i].x, 0.01, "sala %d w wierzcholku x" % i)
		assert_almost_eq(room.position.z, tips[i].y, 0.01, "sala %d w wierzcholku z" % i)
		var toward_hub := -Vector3(room.position.x, 0.0, room.position.z).normalized()
		assert_almost_eq((room.basis.z).dot(toward_hub), 1.0, 0.0001, "lokalne +Z sali %d wskazuje hub" % i)
	var hub := PentagramLayout.hub_polygon()
	assert_eq(hub.size(), 5, "hub to piecioboczny")
	for p in hub:
		assert_almost_eq(p.length(), PentagramLayout.hub_circumradius(), 0.001, "wierzcholek huba")
	assert_almost_eq(PentagramLayout.hub_circumradius() / R, 0.381966, 0.0001, "stosunek pieciokata wewnetrznego do gwiazdy")
	var rings := PentagramLayout.walkable_rings()
	assert_eq((rings["holes"] as Array).size(), 5, "5 pelnych trojkatow miedzy drogami")
	assert_eq(int(rings["outer_count"]), 1, "jeden spojny obszar chodzony")
	inst.free()


# --- hub pusty, QUEST_ ------------------------------------------------------------------------------------------------

func test_hub_empty_with_quest_markers() -> void:
	var inst := (load(SCENE) as PackedScene).instantiate()
	var hub := inst.get_node("Geometria/Hub")
	assert_ge(_count_named(hub, "QUEST_"), 13, "znaczniki i cokoly QUEST_*")
	var plinths := 0
	var markers := 0
	for c in hub.get_node("QUEST_Strefa").get_children():
		if String(c.name).begins_with("QUEST_Cokol_"):
			plinths += 1
		if c is Marker3D:
			markers += 1
	assert_eq(plinths, 5, "5 pustych cokolow")
	assert_eq(markers, 3, "3 wolne miejsca na NPC")
	assert_null(hub.find_child("Punkty", true, false), "hub nie ma punktow wrogow")
	for r in inst.get_node("Geometria/Sale").get_children():
		assert_false(hub.is_ancestor_of(r), "sala nie jest w hubie")
	assert_not_null(hub.get_node_or_null("PlayerSpawn"), "punkt startu gracza w hubie")
	inst.free()
	var a := await _arena(true)
	assert_eq(a.alive_total(), 0, "po starcie zadnych wrogow")
	assert_true(PentagramLayout.in_hub(Vector2(a.player.global_position.x, a.player.global_position.z)), "gracz startuje w hubie")
	await _frames(30)
	var in_hub := 0
	for e in tree.get_nodes_in_group("enemies"):
		if PentagramLayout.in_hub(Vector2((e as Node3D).global_position.x, (e as Node3D).global_position.z)):
			in_hub += 1
	assert_eq(in_hub, 0, "w hubie 0 wrogow")
	assert_eq(a.director.records.size(), 0, "rezyser nie planuje losowych spawnow")
	for r in a.rooms:
		assert_false(r.populated, "sala %s pusta, gdy gracz daleko" % r.name)
	await _free(a)


# --- kapsula gracza: hub <-> sale po drogach -------------------------------------------------------------------------------

func _walker(a: Node, pos: Vector3) -> CharacterBody3D:
	var b := CharacterBody3D.new()
	b.collision_layer = 0
	b.collision_mask = 1
	b.floor_max_angle = deg_to_rad(45.0)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	cs.shape = cap
	cs.position = Vector3(0.0, 0.88, 0.0)
	b.add_child(cs)
	a.add_child(b)
	b.global_position = pos
	return b


## Prowadzi kapsule przez punkty; zwraca {"ok", "min_y", "out_of_bounds", "stuck", "frames"}.
func _walk(b: CharacterBody3D, route: Array[Vector2], speed: float) -> Dictionary:
	var res := {"reached": 0, "min_y": INF, "out_of_bounds": 0, "stuck": false, "frames": 0}
	var dt := SIM_DT
	for wp in route:
		var anchor := b.global_position
		var since := 0
		while true:
			var flat := Vector2(wp.x - b.global_position.x, wp.y - b.global_position.z)
			if flat.length() < 0.8:
				res["reached"] += 1
				break
			var dir := flat.normalized()
			b.velocity.x = dir.x * speed
			b.velocity.z = dir.y * speed
			b.velocity.y = 0.0 if b.is_on_floor() else b.velocity.y - 20.0 * dt
			b.move_and_slide()
			await tree.physics_frame
			res["frames"] += 1
			res["min_y"] = minf(res["min_y"], b.global_position.y)
			if not PentagramLayout.is_walkable(Vector2(b.global_position.x, b.global_position.z)):
				res["out_of_bounds"] += 1
			since += 1
			if since >= 90:
				since = 0
				if b.global_position.distance_to(anchor) < 1.5:
					res["stuck"] = true
					return res
				anchor = b.global_position
			if res["frames"] > 4000:
				res["stuck"] = true
				return res
	return res


func test_capsule_walks_hub_to_every_room_and_back() -> void:
	var a := await _arena(false)
	_fast(true)
	for i in 5:
		for side in 2:
			var fwd := PentagramLayout.route(i, side)
			var route: Array[Vector2] = [fwd[1], fwd[2]]
			var back: Array[Vector2] = [fwd[1], fwd[0]]
			var b := _walker(a, Vector3(0.0, 0.05, 0.0))
			await _frames(3)
			var r1 := await _walk(b, route, 6.0)
			assert_eq(r1["reached"], 2, "sala %d (droga %d): doszedl do wierzcholka" % [i, side])
			assert_false(r1["stuck"], "sala %d (droga %d): nie utknal w drodze tam" % [i, side])
			assert_eq(r1["out_of_bounds"], 0, "sala %d (droga %d): w granicach (tam)" % [i, side])
			assert_gt(r1["min_y"], -0.3, "sala %d (droga %d): nie spadl (tam)" % [i, side])
			var tip := PentagramLayout.tip(i)
			assert_lt(Vector2(b.global_position.x, b.global_position.z).distance_to(tip), 1.0, "sala %d: stoi w srodku sali" % i)
			assert_eq(PentagramLayout.room_at(Vector2(b.global_position.x, b.global_position.z)), i, "sala %d: w obrysie sali" % i)
			var r2 := await _walk(b, back, 6.0)
			assert_eq(r2["reached"], 2, "sala %d (droga %d): wrocil do huba" % [i, side])
			assert_false(r2["stuck"], "sala %d (droga %d): nie utknal w drodze z powrotem" % [i, side])
			assert_eq(r2["out_of_bounds"], 0, "sala %d (droga %d): w granicach (z powrotem)" % [i, side])
			assert_gt(r2["min_y"], -0.3, "sala %d (droga %d): nie spadl (z powrotem)" % [i, side])
			assert_true(PentagramLayout.in_hub(Vector2(b.global_position.x, b.global_position.z)), "sala %d: znow w hubie" % i)
			b.queue_free()
	_fast(false)
	await _free(a)


# --- siatka kapsul i wyjscie poza plansze -------------------------------------------------------------------------------------

func test_grid_drop_never_falls_and_boundary_blocks() -> void:
	var a := await _arena(false)
	var space := a.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	var rect := PentagramLayout.bounds()
	var tested := 0
	var on_floor_pts := 0
	var x := rect.position.x
	while x <= rect.end.x:
		var z := rect.position.y
		while z <= rect.end.y:
			var p := Vector2(x, z)
			if PentagramLayout.is_walkable(p, 0.45):
				var q := PhysicsShapeQueryParameters3D.new()
				q.shape = cap
				q.collision_mask = 1
				q.transform = Transform3D(Basis.IDENTITY, Vector3(x, 0.88 + 9.0, z))
				q.motion = Vector3(0.0, -14.0, 0.0)
				var inside := space.intersect_shape(q, 1)
				var m := space.cast_motion(q)
				var feet_y := 9.0 - m[0] * 14.0  # wysokosc stop kapsuly po spadku z 9 m
				if not inside.is_empty() or feet_y < -2.0 or m[0] >= 0.999:
					assert_true(false, "siatka (%.0f, %.0f): kapsula nie zatrzymuje sie na geometrii (y=%.2f)" % [x, z, feet_y])
				if feet_y < 0.1:
					on_floor_pts += 1
				tested += 1
			z += 4.0
		x += 4.0
	assert_ge(tested, 500, "siatka obejmuje caly obszar chodzony (%d punktow)" % tested)
	assert_ge(on_floor_pts, int(tested * 0.8), "wiekszosc punktow siatki laduje na podlodze (%d z %d)" % [on_floor_pts, tested])
	assert_ge(PentagramLayout.bounds().size.x, 120.0, "plansza ma ponad 120 m")
	# fizyka na zywo: 60 kapsul spada z 3 m, zadna nie schodzi ponizej podlogi - 2
	_fast(true)
	var rng := RandomNumberGenerator.new()
	rng.seed = 2312
	var bodies: Array[CharacterBody3D] = []
	var guard := 0
	while bodies.size() < 60 and guard < 5000:
		guard += 1
		var p := Vector2(rng.randf_range(rect.position.x, rect.end.x), rng.randf_range(rect.position.y, rect.end.y))
		if PentagramLayout.is_walkable(p, 0.5):
			# tylko punkty bez rekwizytu pod kapsula (laduje na podlodze, nie na skrzyni)
			var q2 := PhysicsShapeQueryParameters3D.new()
			q2.shape = cap
			q2.collision_mask = 1
			q2.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, 0.88 + 3.0, p.y))
			q2.motion = Vector3(0.0, -6.0, 0.0)
			var m2 := space.cast_motion(q2)
			if space.intersect_shape(q2, 1).is_empty() and 3.0 - m2[0] * 6.0 < 0.1:
				bodies.append(_walker(a, Vector3(p.x, 3.0, p.y)))
	var min_y := INF
	var dt := SIM_DT
	for _f in 120:
		for b in bodies:
			b.velocity.y = 0.0 if b.is_on_floor() else b.velocity.y - 20.0 * dt
			b.move_and_slide()
		await tree.physics_frame
		for b in bodies:
			min_y = minf(min_y, b.global_position.y)
	assert_gt(min_y, -2.0, "zadna kapsula nie spadla ponizej podlogi - 2 m")
	for b in bodies:
		assert_lt(absf(b.global_position.y), 0.2, "kapsula stoi na podlodze")
	for b in bodies:
		b.queue_free()
	# probne wyjscie na zewnatrz przy kazdej scianie zewnetrznej i wewnetrznych (otwory)
	var rings := PentagramLayout.walkable_rings()
	var all: Array = [rings["outer"]]
	all.append_array(rings["holes"])
	var walkers: Array[Dictionary] = []
	for ring: PackedVector2Array in all:
		for k in ring.size():
			var p0 := ring[k]
			var p1 := ring[(k + 1) % ring.size()]
			if p0.distance_to(p1) < 6.0:
				continue
			var mid := (p0 + p1) * 0.5
			var nrm := (p1 - p0).normalized().orthogonal()
			if PentagramLayout.is_walkable(mid + nrm * 1.3, 0.8):
				pass
			elif PentagramLayout.is_walkable(mid - nrm * 1.3, 0.8):
				nrm = -nrm
			else:
				continue
			var start := mid + nrm * 1.3
			walkers.append({"body": _walker(a, Vector3(start.x, 0.05, start.y)), "out": -nrm, "line_a": p0, "line_n": -nrm})
	assert_ge(walkers.size(), 30, "wiele sond przy scianach (%d)" % walkers.size())
	await _frames(2)
	var min_y2 := INF
	for _f in 100:
		for w in walkers:
			var b: CharacterBody3D = w["body"]
			var o: Vector2 = w["out"]
			b.velocity.x = o.x * 7.0
			b.velocity.z = o.y * 7.0
			b.velocity.y = 0.0 if b.is_on_floor() else b.velocity.y - 20.0 * dt
			b.move_and_slide()
		await tree.physics_frame
		for w in walkers:
			min_y2 = minf(min_y2, (w["body"] as CharacterBody3D).global_position.y)
	var escaped := 0
	for w in walkers:
		var b: CharacterBody3D = w["body"]
		var pos := Vector2(b.global_position.x, b.global_position.z)
		var beyond := (pos - (w["line_a"] as Vector2)).dot(w["line_n"] as Vector2)
		if beyond > 0.02 or not PentagramLayout.is_walkable(pos):
			escaped += 1
	assert_eq(escaped, 0, "zadna sonda nie przeszla przez sciane")
	assert_gt(min_y2, -0.3, "sondy nie spadly poza plansze")
	_fast(false)
	await _free(a)


# --- wrogowie sal -------------------------------------------------------------------------------------------------------------

func test_each_room_spawns_its_enemy_types_at_level_with_scaled_hp() -> void:
	var a := await _arena(true)
	var expected_types := [[&"sword_1h", &"dagger"], [&"axe", &"sword_2h"], [&"crossbow"], [&"ghul"], [&"topielec"]]
	assert_eq(a.rooms.size(), 5, "5 sal w logice")
	for room in a.rooms:
		var want: Array = expected_types[room.room_index]
		var got: Array = []
		for t in room.enemy_types:
			if not got.has(t):
				got.append(t)
		got.sort()
		var w2 := want.duplicate()
		w2.sort()
		assert_eq(got, w2, "typy wrogow sali %s" % room.name)
		for lvl in [1, 12, 30]:
			room.set_level(lvl)
			var n := room.spawn_wave()
			assert_eq(n, room.slot_count(), "%s: komplet wrogow na poz. %d" % [room.name, lvl])
			assert_ge(n, 3, "%s: co najmniej 3 wrogow" % room.name)
			assert_eq(room.alive_count(), n, "%s: wszyscy zywi" % room.name)
			var seen: Array[StringName] = []
			for e in room.enemies:
				if e is EnemyCombatant:
					var ec := e as EnemyCombatant
					assert_true(room.enemy_types.has(ec.weapon_id), "%s: bron %s z listy sali" % [room.name, ec.weapon_id])
					assert_eq(ec.enemy_level, lvl, "%s: poziom humanoida" % room.name)
					assert_almost_eq(ec.max_hp, HpScaling.enemy_max_hp(lvl), 0.01, "%s: HP humanoida poz. %d z HpScaling" % [room.name, lvl])
					seen.append(ec.weapon_id)
				elif e is ArenaMonster:
					var m := e as ArenaMonster
					assert_true(room.enemy_types.has(m.kind), "%s: potwor %s z listy sali" % [room.name, m.kind])
					assert_eq(m.enemy_level, lvl, "%s: poziom potwora" % room.name)
					assert_almost_eq(m.max_hp, roundf(HpScaling.enemy_max_hp(lvl) * float(ArenaMonster.kind_config(m.kind)["hp_mult"])), 0.01, "%s: HP potwora poz. %d = tabela x mnoznik" % [room.name, lvl])
					seen.append(m.kind)
				assert_true((e as Node).is_in_group("enemies"), "wrog w grupie enemies")
				var p := Vector2((e as Node3D).global_position.x, (e as Node3D).global_position.z)
				assert_eq(PentagramLayout.room_at(p), room.room_index, "%s: wrog stoi w swojej sali" % room.name)
			for t in room.enemy_types:
				assert_true(seen.has(t), "%s: przywolany typ %s" % [room.name, t])
		var cleared := room.clear()
		assert_gt(cleared, 0, "%s: clear usuwa wrogow" % room.name)
		assert_eq(room.alive_count(), 0, "%s: po clear 0 zywych" % room.name)
	assert_eq(a.director.active.size(), 0, "rezyser odzyskal humanoidow")
	# poziom ponad zakres jest obciety do 30 (B41)
	a.rooms[3].set_level(99)
	assert_eq(a.rooms[3].enemy_level, 30, "poziom obciety do 30")
	# padlina w leze ghula przy fali
	var ghoul_room := a.rooms[3]
	ghoul_room.spawn_wave()
	assert_eq(tree.get_nodes_in_group(ArenaMonster.GROUP_CORPSE).size(), ghoul_room.carcasses_per_wave, "padliny dla ghula w leze")
	ghoul_room.clear()
	await _free(a)


func test_rooms_activate_by_distance_and_respawn_after_death() -> void:
	var a := await _arena(true)
	_fast(true)
	var r0 := a.rooms[0]
	r0.respawn_sec = 0.4
	a.player.global_position = r0.global_position + Vector3(0.0, 0.1, 6.0)
	await _frames(4)
	assert_true(r0.populated, "sala 0 wypelnia sie, gdy gracz sie zbliza")
	assert_eq(r0.alive_count(), r0.slot_count(), "komplet zywych po wejsciu")
	var victim: EnemyCombatant = null
	for e in r0.enemies:
		if e is EnemyCombatant:
			victim = e
			break
	assert_not_null(victim, "jest humanoid do ubicia")
	victim.take_hit(1.0e7, a.player.get_instance_id(), true, Vector3.FORWARD, a.player, false)
	await _frames(2)
	assert_true(victim.is_dead, "wrog zabity")
	assert_eq(r0.alive_count(), r0.slot_count() - 1, "jeden mniej zywy")
	await _frames(60)
	assert_eq(r0.alive_count(), r0.slot_count(), "po respawn_sec wrog wrocil na punkt")
	# auto-odnawianie wylaczone: poleglego nie odnawia
	r0.auto_respawn = false
	var v2: Node = null
	for e in r0.enemies:
		if e is EnemyCombatant and not e.is_dead:
			v2 = e
			break
	(v2 as EnemyCombatant).take_hit(1.0e7, a.player.get_instance_id(), true, Vector3.FORWARD, a.player, false)
	await _frames(60)
	assert_eq(r0.alive_count(), r0.slot_count() - 1, "bez auto-odnawiania polegly zostaje")
	# oddalenie sie czysci sale (druga strona gwiazdy)
	a.player.global_position = a.rooms[2].global_position + Vector3(0.0, 0.1, 6.0)
	await _frames(4)
	assert_false(r0.populated, "sala 0 sprzatnieta po oddaleniu")
	assert_eq(r0.alive_count(), 0, "brak wrogow w sprzatnietej sali")
	assert_true(a.rooms[2].populated, "sala 2 aktywna")
	_fast(false)
	await _free(a)


# --- przyciski ------------------------------------------------------------------------------------------------------------------

func _press_physical(a: PentagramArena, b: StaticBody3D) -> bool:
	var origin := b.global_position + b.global_basis.z * 1.8
	var picked := a.pick_interactable(origin, (b.global_position - origin).normalized())
	if picked != b:
		return false
	return a.press_button(picked)


func test_hub_and_room_buttons_work_through_physical_ray() -> void:
	var a := await _arena(true)
	var p := a.player
	var lvl0 := p.progression.level
	assert_true(_press_physical(a, a.find_button(&"level", 5)), "przycisk Poziom +5 w hubie")
	assert_eq(p.progression.level, lvl0 + 5, "poziom gracza +5")
	var learn0 := p.progression.unspent_points
	assert_true(_press_physical(a, a.find_button(&"learn", 25)), "punkty nauki +25")
	assert_eq(p.progression.unspent_points, learn0 + 25, "punkty nauki urosly")
	var str_before := p.progression.get_attribute(CharacterProgression.ALL_ATTRIBUTES[0])
	assert_true(_press_physical(a, a.find_button(&"attr", [CharacterProgression.ALL_ATTRIBUTES[0], 1])), "atrybut +1")
	assert_eq(p.progression.get_attribute(CharacterProgression.ALL_ATTRIBUTES[0]), str_before + 1, "atrybut +1 zapisany")
	p.current_hp = 1.0
	assert_true(_press_physical(a, a.find_button(&"heal", null)), "LECZ w hubie")
	assert_almost_eq(p.current_hp, p.max_hp, 0.01, "pelne HP")
	assert_true(_press_physical(a, a.find_button(&"god", null)), "niesmiertelnosc")
	assert_true(p.god_mode, "god_mode wlaczony")
	var room := a.rooms[1]
	var n := room.name
	assert_true(_press_physical(a, a.find_button(&"room_level", 5, n)), "poziom wrogow sali +5")
	assert_eq(room.enemy_level, 6, "poziom sali 6")
	assert_true(_press_physical(a, a.find_button(&"room_respawn", null, n)), "ODNOW w sali")
	assert_eq(room.alive_count(), room.slot_count(), "sala odnowiona")
	for e in room.enemies:
		assert_eq((e as EnemyCombatant).enemy_level, 6, "wrogowie na poziomie z selektora")
	assert_true(_press_physical(a, a.find_button(&"room_auto", null, n)), "przelacz auto-odnawianie")
	assert_false(room.auto_respawn, "auto-odnawianie wylaczone")
	assert_true(_press_physical(a, a.find_button(&"room_clear", null, n)), "USUN w sali")
	assert_eq(room.alive_count(), 0, "sala pusta po USUN")
	assert_true(_press_physical(a, a.find_button(&"all_level", 5)), "poziom wszystkich sal +5")
	for r in a.rooms:
		assert_ge(r.enemy_level, 6, "poziom sali %s podniesiony" % r.name)
	var cr := a.rooms[3]
	assert_true(_press_physical(a, a.find_button(&"room_carcass", null, cr.name)), "RZUC padline w leze ghula")
	assert_eq(tree.get_nodes_in_group(ArenaMonster.GROUP_CORPSE).size(), 1, "padlina na arenie")
	assert_ne(a.row_text("level", ""), "", "tekst wiersza poziomu")
	await _free(a)
