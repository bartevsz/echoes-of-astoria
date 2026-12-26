extends GutTest

## Zamek na world_map: scena mapy z węzłem Zamek (scenes/world/castle_grounds.tscn). Gdy world_map.tscn jeszcze go nie
## ma, test dokłada go w pamięci w tym samym miejscu, w którym wstawia go skrypt wstawiający (MIEJSCE); pliku mapy nie
## zapisuje. Sprawdza: dziurę w terenie tylko w pamięci, brak roślin w murach, przejście kapsułą gracza od startu do
## bramy i z powrotem, zalanie całego zamku z mostu (szczyt donżonu, loch, cysterna), ratunek przy upadku, załogę.

const SCENE := "res://scenes/world/world_map.tscn"
const CASTLE := "res://scenes/world/castle_grounds.tscn"
const PLAN := "res://data/world/castle_plan.json"
const YAW_DEG: float = 110.0
const MIEJSCE := Vector3(14.002261, 1.8, 61.832133)
const BRIDGE := Vector3(46.0, 0.5, 4.4)
const UNTOUCHED := ["res://scenes/world/world_map.tscn", "res://data/terrain/world"]
## Piętra wież, na które kapsuła musi dojść (nazwy z castle_plan.json); reszta pokojów sprawdzana jest wszystkie.
const KEY_ROOMS := ["dziedziniec", "wielka_sala", "donzon_szczyt", "korytarz_cel", "cela_1", "cysterna", "skarbiec"]

static var _world: WorldMapWorld = null
static var _sums: Dictionary = {}


static func _checksums() -> Dictionary:
	var out := {}
	for path: String in UNTOUCHED:
		if DirAccess.dir_exists_absolute(path):
			for f in DirAccess.get_files_at(path):
				out[path + "/" + f] = FileAccess.get_md5(path + "/" + f)
		else:
			out[path] = FileAccess.get_md5(path)
	return out


func _load_world() -> bool:
	if _world != null and is_instance_valid(_world):
		return true
	_sums = _checksums()
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	if _world.get_node_or_null("Zamek") == null:
		var z := (load(CASTLE) as PackedScene).instantiate() as Node3D
		z.name = "Zamek"
		z.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(YAW_DEG)), MIEJSCE)
		_world.add_child(z)
	tree.root.add_child(_world)
	await _frames(40)
	_world.player.god_mode = true
	_world.player.set_physics_process(false)
	_enemies(false)
	return _world.castle != null


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _enemies(on: bool) -> void:
	_world.enemies.set_enemies_enabled(on)
	if _world.castle.director != null:
		_world.castle.director.set_enemies_enabled(on)


func _at(local: Vector3) -> Vector3:
	return _world.castle.global_transform * local


func _doors() -> CastleDoors:
	return _world.castle.castle().get_node("Przejscia") as CastleDoors


func test_1_hole_only_in_memory() -> void:
	assert_true(await _load_world(), "zamek na mapie")
	var c := _world.castle
	assert_true(c.castle() != null, "instancja fort_castle.tscn")
	assert_gt(float(c.hole_pixels.size()), 3000.0, "dziura w terenie")
	var data: Object = _world.terrain3d.get("data")
	assert_true(bool(data.call("get_control_hole", _at(Vector3.ZERO))), "pod dziedzińcem jest dziura")
	var space := _world.get_world_3d().direct_space_state
	var deep := space.intersect_ray(PhysicsRayQueryParameters3D.create(_at(Vector3(2.6, -2.0, 12.5)), _at(Vector3(2.6, -6.0, 12.5)), 1))
	assert_false(deep.is_empty(), "w lochu jest posadzka")
	var gate := _doors().doors["brama_dziedziniec"] as CastleDoor
	assert_gt(gate.free_angle(gate.side), 70.0, "brama na dziedziniec otwiera się na oścież")
	# Przejazd bramy: grunt nie wystaje ponad posadzkę ani w zderzeniach, ani na obrazie (shader terenu).
	var bumps := 0
	for i in 21:
		for k in 25:
			var spot := Vector3(28.6 + i * 0.22, 0.0, -0.4 + k * 0.27)
			var h := space.intersect_ray(PhysicsRayQueryParameters3D.create(_at(spot + Vector3.UP * 0.6), _at(spot + Vector3.DOWN * 0.03), 1))
			if not h.is_empty() and not String((h["collider"] as Node).name).begins_with("Zderzenia") \
					and not h["collider"] is AnimatableBody3D and not h["collider"] is StaticBody3D:
				bumps += 1
	assert_eq(bumps, 0, "w bramie nie staje się na gruncie")
	var material: Object = _world.terrain3d.get("material")
	assert_true((material.call("get_shader_override") as Shader).code.contains("castle_inverse"), "teren nie jest rysowany nad posadzką bramy")
	assert_eq(_checksums(), _sums, "pliki mapy i terenu bez zmian")


func test_2_nothing_grows_inside() -> void:
	if not await _load_world():
		return
	var c := _world.castle
	var bad: Array[String] = []
	for n: Node in _world.find_children("*", "Node3D", true, false):
		if c == n or c.is_ancestor_of(n) or n is CharacterBody3D or n is Light3D:
			continue
		# Bez renderera MultiMesh nie oddaje położeń instancji, więc sprawdzane są węzły źródłowe (z nich robi się LOD).
		var path := String(_world.get_path_to(n))
		var mi := n as MeshInstance3D
		var plant := mi != null and mi.mesh != null and mi.mesh.resource_path.begins_with("res://assets/models/vegetation/")
		if plant or ((path.begins_with("Las/") or path.begins_with("Skaly/") or path.begins_with("Rekwizyty/")) and n.get_child_count() == 0):
			if c.inside((n as Node3D).global_position, 0.0):
				bad.append(path)
	assert_eq(bad.size(), 0, "nic z mapy w murach: %s" % [bad.slice(0, 5)])


## Kapsuła prawdziwego gracza po punktach drogi; zwraca numer punktu, na którym utknęła, albo -1.
func _walk(path: PackedVector3Array, near: float = 0.45) -> int:
	var pl := _world.player
	var dt := 1.0 / 60.0
	for i in range(1, path.size()):
		var best := INF
		var stale := 0
		while true:
			var to := path[i] - pl.global_position
			to.y = 0.0
			if to.length() < near:
				break
			var vy := -0.5 if pl.is_on_floor() else pl.velocity.y - 14.5 * dt
			pl.velocity = to.normalized() * 4.5 + Vector3(0.0, vy, 0.0)
			pl.move_and_slide()
			await tree.physics_frame
			if to.length() < best - 0.05:
				best = to.length()
				stale = 0
			else:
				stale += 1
				if stale > 120:
					return i
	return -1


func _path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var q := NavigationPathQueryParameters3D.new()
	q.map = _world.enemies.nav.map_rid()
	q.start_position = from
	q.target_position = to
	q.path_search_max_polygons = 0
	var r := NavigationPathQueryResult3D.new()
	NavigationServer3D.query_path(q, r)
	return r.path


func test_3_walk_from_start_to_courtyard_and_back() -> void:
	if not await _load_world():
		return
	_world.place_player_at_spawn()
	await _frames(20)
	var pl := _world.player
	var start := pl.global_position
	var yard := _at(Vector3(12.0, 0.0, 0.0))
	for i in 600:
		if _world.enemies.nav.bake_count > 0 and not _path(start, yard).is_empty():
			break
		await tree.physics_frame
	for d: CastleDoor in _doors().doors.values():
		if not d.secret:
			d.snap_open(true, 1 if d.free_angle(1) >= d.free_angle(-1) else -1)
	await _frames(3)
	# Droga gracza: ścieżka od wiatraka, mostek przez rzekę, schody, przedmurze, most, brama, dziedziniec.
	var path := _path(start, Vector3(-24.0, 0.3, 5.6))
	assert_false(path.is_empty(), "droga od startu do ścieżki przy wiatraku")
	if path.is_empty():
		return
	for w: Vector2 in [Vector2(-24.0, 5.6), Vector2(-22.6, 7.0), Vector2(-21.7, 9.7)]:
		path.append(Vector3(w.x, 0.0, w.y))
	for p: Vector3 in [Vector3(60.51, -1.05, -14.69), Vector3(51.3, -1.66, -1.6), Vector3(50.8, -1.52, -0.4),
			Vector3(50.8, 0.0, 3.0), Vector3(48.0, 0.0, 4.4), Vector3(34.0, 0.0, 4.4), Vector3(22.0, 0.0, 4.4)]:
		path.append(_at(p))
	path.append(yard)
	for leg: Array in [["tam", path], ["z powrotem", _reversed(path)]]:
		var stuck := await _walk(leg[1])
		var where := ""
		if stuck >= 0:
			var pl2 := _world.player
			var inv := _world.castle.global_transform.affine_inverse()
			where = " (utknięcie w układzie zamku %s, punkt drogi %s" % [inv * pl2.global_position, inv * (leg[1] as PackedVector3Array)[stuck]]
			for k in pl2.get_slide_collision_count():
				var col := pl2.get_slide_collision(k)
				where += ", %s/%s w %s" % [(col.get_collider() as Node).get_parent().name, (col.get_collider() as Node).name, inv * col.get_position()]
			where += ")"
		assert_eq(stuck, -1, "kapsuła przeszła %s%s" % [leg[0], where])


static func _reversed(p: PackedVector3Array) -> PackedVector3Array:
	var out := p.duplicate()
	out.reverse()
	return out


func test_4_whole_castle_from_the_bridge() -> void:
	if not await _load_world():
		return
	for d: CastleDoor in _doors().doors.values():
		d.snap_open(true, 1 if d.free_angle(1) >= d.free_angle(-1) else -1)
	await _frames(3)
	var plan := JSON.parse_string(FileAccess.get_file_as_string(PLAN)) as Dictionary
	var wall := PackedVector2Array()
	for q: Array in plan["obrys_muru"]:
		wall.append(Vector2(q[0], q[1]))
	var allow := func(p: Vector3) -> bool:
		return p.x < 49.3 and p.y > -4.8 and (p.y > -3.0 or Geometry2D.is_point_in_polygon(Vector2(p.x, -p.z), wall))
	var flood := CastleFlood.new()
	flood.setup(_world.castle)
	await tree.physics_frame
	flood.run(BRIDGE, allow)
	var home := flood.walked()
	var cells := {}
	for p in flood.points:
		for r: Dictionary in plan["pokoje"]:
			if CastleFlood.in_room(r, p):
				cells[r["id"]] = int(cells.get(r["id"], 0)) + 1
	var missing: Array = []
	for r: Dictionary in plan["pokoje"]:
		if int(cells.get(r["id"], 0)) == 0:
			missing.append(r["id"])
	# Zalanie omija komórki już zajęte, więc na kręconych schodach jednej wieży potrafi urwać się przed szczytem
	# (zależnie od kolejności). Brakujący pokój wieży sprawdzany jest jeszcze raz z jej parteru.
	for r: Dictionary in plan["pokoje"]:
		if r["id"] not in missing or not r.has("srodek"):
			continue
		var c := Vector3(r["srodek"][0], 0.5, -float(r["srodek"][1]))
		var tower := CastleFlood.new()
		tower.setup(_world.castle)
		await tree.physics_frame
		tower.run(c, func(p: Vector3) -> bool: return Vector2(p.x - c.x, p.z - c.z).length() < 5.2 and p.y > -0.5)
		if Array(tower.points).any(func(p: Vector3) -> bool: return CastleFlood.in_room(r, p)):
			missing.erase(r["id"])
		tower.free_body()
	assert_eq(missing, [], "pokoje bez dojścia")
	for id: String in KEY_ROOMS:
		assert_true(int(cells.get(id, 0)) > 0, "%s: dojście" % id)
	# Zeskok nie może być pułapką: z każdego miejsca lądowania da się wrócić tam, dokąd szło się bez zeskoków.
	for d: Array in flood.drops:
		if home.has(CastleFlood.key_of(d[1])):
			continue
		var again := CastleFlood.new()
		again.setup(_world.castle)
		await tree.physics_frame
		var ok := again.run(d[1], Callable(), func(p: Vector3) -> bool: return home.has(CastleFlood.key_of(p)), 20000)
		again.free_body()
		assert_true(ok, "pułapka: zeskok %s -> %s bez powrotu" % [d[0], d[1]])
	# Kapsuła pomiarowa bywa „zgubiona”, gdy krok kończy się w uskoku muru; wypadnięcie ze świata to brak czegokolwiek pod spodem.
	var space := _world.get_world_3d().direct_space_state
	var holes := flood.lost.filter(func(p: Vector3) -> bool:
		return p.x < 48.8 and space.intersect_ray(PhysicsRayQueryParameters3D.create(_at(p + Vector3.UP * 0.3), _at(p + Vector3.DOWN * 30.0), 1)).is_empty())
	assert_eq(holes.size(), 0, "wypadnięcia ze świata: %s" % [holes.slice(0, 5)])
	print("      zalanie: punktów %d, zeskoków %d" % [flood.points.size(), flood.drops.size()])
	# Prawdziwa kapsuła gracza drogami z zalania: z mostu do lochu, cysterny, skarbca i na szczyt donżonu i z powrotem.
	var pl := _world.player
	for id: String in ["cela_1", "cysterna", "skarbiec", "donzon_szczyt"]:
		var goal := -1
		for i in flood.points.size():
			for r: Dictionary in plan["pokoje"]:
				if goal < 0 and r["id"] == id and CastleFlood.in_room(r, flood.points[i]):
					goal = i
		if goal < 0:
			continue
		var trail := flood.trail(goal)
		var route := PackedVector3Array()
		for i in trail.size():
			route.append(_at(trail[i]))
		# Z powrotem nie zawsze tymi samymi śladami (zeskok do 0,3 m jest w jedną stronę): droga liczona od celu.
		var again := CastleFlood.new()
		again.setup(_world.castle)
		await tree.physics_frame
		var near_bridge := func(p: Vector3) -> bool: return p.distance_to(BRIDGE) < 1.5
		assert_true(again.run(flood.points[goal], allow, near_bridge), "%s: jest droga powrotna na most" % id)
		var home_way := PackedVector3Array()
		for i in again.points.size():
			if home_way.is_empty() and near_bridge.call(again.points[i]):
				for p in again.trail(i):
					home_way.append(_at(p))
		again.free_body()
		for leg: Array in [["tam", route], ["z powrotem", home_way]]:
			if (leg[1] as PackedVector3Array).is_empty():
				continue
			# Gracz steruje sam: raz tnie zakręt, raz trzyma się śladów co 0,25 m; wystarczy, że jednym ze sposobów przejdzie.
			var stuck := 0
			for near: float in [0.45, 0.2]:
				pl.global_position = (leg[1] as PackedVector3Array)[0] + Vector3(0.0, 0.05, 0.0)
				pl.velocity = Vector3.ZERO
				stuck = await _walk(leg[1], near)
				if stuck < 0:
					break
			var where := "" if stuck < 0 else " (w układzie zamku %s, cel %s)" % [_world.castle.global_transform.affine_inverse() * pl.global_position, _world.castle.global_transform.affine_inverse() * (leg[1] as PackedVector3Array)[stuck]]
			assert_eq(stuck, -1, "kapsuła gracza: %s %s%s" % [id, leg[0], where])
	flood.free_body()


func test_5_fall_rescue_and_underground() -> void:
	if not await _load_world():
		return
	var pl := _world.player
	var safe := _at(Vector3(12.0, 0.0, 0.0))
	_world.set("_safe_spot", safe)
	_world.set("_safe_timer", 1000.0)
	for spot: Vector3 in [Vector3(2.6, -3.9, 12.5), Vector3(9.5, -4.4, -0.5)]:
		pl.global_position = _at(spot)
		await _frames(3)
		assert_lt(pl.global_position.distance_to(_at(spot)), 0.1, "w podziemiach gracz zostaje: %s" % spot)
	pl.fpp_camera.camera.current = true
	pl.global_position = _at(Vector3(2.6, -3.9, 12.5))
	for i in 4:
		await tree.process_frame
	assert_gt(_world.castle.underground(), 0.9, "w lochu środowisko podziemne")
	assert_false(_world.castle.is_far(), "z bliska pełny zamek")
	var sun := _world.get_node("Sun") as DirectionalLight3D
	assert_eq(sun.directional_shadow_max_distance, CastleGrounds.UNDER_SUN_SHADOW_M, "w lochu krótki cień słońca")
	pl.global_position = _at(Vector3(12.0, 0.0, 0.0))
	for i in 4:
		await tree.process_frame
	assert_eq(sun.directional_shadow_max_distance, preload("res://scripts/world/lighting_rig.gd").SUN_SHADOW_MAX, "na dziedzińcu pełny zasięg cienia")
	pl.global_position = _at(Vector3(0.0, -7.0, 0.0))
	await _frames(3)
	assert_lt(pl.global_position.distance_to(safe), 0.6, "spod zamku wraca na pewne miejsce")
	_world.place_player_at_spawn()
	for i in 4:
		await tree.process_frame
	assert_eq(_world.castle.underground(), 0.0, "na powierzchni środowisko świata")
	assert_true(_world.castle.is_far(), "ze startu siatka z daleka")
	assert_eq(sun.directional_shadow_max_distance, preload("res://scripts/world/lighting_rig.gd").SUN_SHADOW_MAX, "za murami pełny zasięg cienia")


func test_6_garrison_stands_on_floors_and_is_hidden_from_the_road() -> void:
	if not await _load_world():
		return
	var c := _world.castle
	assert_eq(c.director.records.size(), 20, "posterunków")
	assert_eq(_world.enemies.nav.half_extent, 100.0, "załoga nie zmienia obszaru nawigacji świata")
	assert_eq(_world.enemies.nav.deep_water_y, -3.9, "ani progu głębokiej wody (topielce w jeziorze)")
	var space := _world.get_world_3d().direct_space_state
	var yard := _at(Vector3(12.0, 0.0, 0.0))
	var monsters := 0
	for rec: Dictionary in c.director.records:
		var p: Vector3 = rec["pos"]
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 0.6, 0.0), p + Vector3(0.0, -0.6, 0.0), 1))
		assert_false(hit.is_empty(), "%s: stoi na posadzce" % rec["name"])
		var path := _path(yard, p)
		assert_true(not path.is_empty() and path[path.size() - 1].distance_to(p) < 0.8, "%s: nawigacja dochodzi" % rec["name"])
		if rec["monster"] == &"wezoludz":
			monsters += 1
		# Ze startu, mostku i końca mostu nikt z załogi nie jest widoczny w zasięgu wzroku (25 m).
		for from: Vector3 in [_world.spawn_position(), Vector3(-12.0, 1.0, 12.0), _at(Vector3(50.0, 0.0, 4.4))]:
			var eye := from + Vector3(0.0, 1.6, 0.0)
			var head := p + Vector3(0.0, 1.6, 0.0)
			var seen := eye.distance_to(head) < 25.0 and space.intersect_ray(PhysicsRayQueryParameters3D.create(eye, head, 1)).is_empty()
			assert_false(seen, "%s widać z drogi (%s)" % [rec["name"], from])
	assert_eq(monsters, 7, "wężoludzie w podziemiach")


## Gracz staje w miejscu; wynik: którzy z grupy pojawili się, ruszyli się i podeszli albo zaatakowali.
func _visit(spot: Vector3, group: String, seconds: float) -> Dictionary:
	var d := _world.castle.director
	var pl := _world.player
	_enemies(false)
	await _frames(20)
	d.reset_layout()
	pl.global_position = _at(spot)
	_enemies(true)
	var pack := -1
	for i in d.groups.size():
		if d.groups[i]["name"] == group:
			pack = i
	var first := {}
	var out := {"spawned": 0, "moved": 0.0, "near": INF, "fight": false, "states": []}
	for i in int(seconds * 60.0):
		await tree.physics_frame
		var mine: Array[Node3D] = []
		for e: EnemyCombatant in d.active:
			if e.spawn_record >= 0 and int(d.records[e.spawn_record]["pack"]) == pack:
				mine.append(e)
		for rec: Dictionary in d.records:
			if int(rec["pack"]) == pack and rec["node"] is ArenaMonster and is_instance_valid(rec["node"]):
				mine.append(rec["node"])
		out["spawned"] = maxi(out["spawned"], mine.size())
		out["states"] = mine.map(func(e: Node3D) -> int: return e.brain if e is EnemyCombatant else e.state)
		for e in mine:
			if e is EnemyCombatant:
				out["fight"] = out["fight"] or (e as EnemyCombatant).brain == EnemyCombatant.Brain.CHASE
			else:
				out["fight"] = out["fight"] or (e as ArenaMonster).state in [ArenaMonster.State.CHASE, ArenaMonster.State.ATTACK]
			if not first.has(e):
				first[e] = e.global_position
			out["moved"] = maxf(out["moved"], e.global_position.distance_to(first[e]))
			out["near"] = minf(out["near"], e.global_position.distance_to(pl.global_position))
	return out


func test_7_garrison_spawns_patrols_and_fights() -> void:
	if not await _load_world():
		return
	# Wcześniejsze testy otworzyły wszystkie drzwi; skrzydła cel stoją wtedy w korytarzu lochu i zasłaniają widok.
	for d: CastleDoor in _doors().doors.values():
		if not d.id.begins_with("brama"):
			d.snap_open(false)
	# Patrole: gracz daleko (szczyt donżonu), załoga na dole chodzi po swoich trasach.
	var yard := await _visit(Vector3(-22.0, 28.0, 4.5), "ZAMEK_Dziedziniec", 14.0)
	assert_eq(yard["spawned"], 3, "patrol dziedzińca pojawia się")
	assert_gt(float(yard["moved"]), 3.0, "patrol dziedzińca chodzi")
	# Walka: gracz wchodzi między załogę; każda grupa ma go zauważyć i ruszyć do ataku (kusznicy nie muszą podchodzić).
	for row: Array in [["ZAMEK_Dziedziniec", Vector3(7.0, 0.0, 0.0)], ["ZAMEK_Mury", Vector3(-10.0, 8.0, 23.2)],
			["ZAMEK_Donzon", Vector3(-22.5, 20.0, 4.7)]]:
		var r := await _visit(row[1], row[0], 16.0)
		print("      %s: pojawiło się %d, najbliżej %.1f m, ruch %.1f m, stany %s" % [row[0], r["spawned"], r["near"], r["moved"], r["states"]])
		assert_gt(float(r["spawned"]), 0.0, "%s: pojawia się" % row[0])
		assert_true(r["fight"], "%s: walczy" % row[0])
	# Wężoludzie to lud Astorii: gracz staje między nimi i nikt nie atakuje.
	for row: Array in [["ZAMEK_Loch", Vector3(-3.0, -4.0, 12.5)], ["ZAMEK_Cysterna", Vector3(9.5, -4.0, -0.7)]]:
		var r := await _visit(row[1], row[0], 8.0)
		assert_eq(r["spawned"], 2, "%s: pojawiają się" % row[0])
		assert_false(r["fight"], "%s: nie atakują" % row[0])
	_enemies(false)


func test_8_leaving_restores_terrain() -> void:
	if not await _load_world():
		return
	var at := _at(Vector3.ZERO)
	var data: Object = _world.terrain3d.get("data")
	_world.player.global_position = _world.spawn_position() + Vector3(0.0, 1.0, 0.0)
	_world.set_physics_process(false)
	var material: Object = _world.terrain3d.get("material")
	_world.castle.free()
	assert_false((material.call("get_shader_override") as Shader).code.contains("castle_inverse"), "shader terenu przywrócony")
	assert_false(bool(data.call("get_control_hole", at)), "dziura cofnięta")
	assert_eq(_checksums(), _sums, "pliki mapy i terenu bez zmian po wyjściu")
	_world.free()
	_world = null
