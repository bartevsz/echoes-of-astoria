extends GutTest

## B141 (decyzja użytkownika 23.12): klasztor bez wrogów, opuszczony fort z bandytami, legowisko niedźwiedzi,
## topielce przy wodzie, jaskinia ghuli jako osobne wnętrze (cave_gate.gd, cave_ghuls.tscn).

const SCENE := "res://scenes/world/world_map.tscn"
const MONASTERY := Vector2(65.0, -74.0)


func _open() -> WorldMapWorld:
	var w := (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(w)
	await _frames(8)
	w.player.god_mode = true
	return w


func _close(w: Node) -> void:
	w.queue_free()
	await tree.process_frame
	await tree.process_frame


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _groups() -> Array:
	return (JSON.parse_string(FileAccess.get_file_as_string(EnemySpawns.MARKERS_PATH)) as Dictionary)["groups"]


func _group(name: String) -> Dictionary:
	for g: Dictionary in _groups():
		if g["name"] == name:
			return g
	return {}


func test_monastery_is_free_of_enemies() -> void:
	for g: Dictionary in _groups():
		for m: Dictionary in g["markers"]:
			assert_gt(Vector2(m["pos"][0], m["pos"][2]).distance_to(MONASTERY), 38.0, "%s z dala od klasztoru" % m["name"])
		for p: Array in g["patrol"]:
			assert_gt(Vector2(p[0], p[2]).distance_to(MONASTERY), 38.0, "trasa %s z dala od klasztoru" % g["name"])


func test_group_compositions() -> void:
	var fort: Array = _group("LOK_Fort")["markers"]
	assert_true(fort.size() >= 4 and fort.size() <= 7, "straż fortu 4–7")
	for name: String in ["LOK_Jezioro", "LOK_Staw"]:
		var ms: Array = _group(name)["markers"]
		assert_true(ms.size() >= 2 and ms.size() <= 4, "%s: stado 2–4" % name)
		for m: Dictionary in ms:
			assert_eq(m["class"], "Topielec")
	var ghouls: Array = _group("LOK_Ghule_Wylot")["markers"]
	assert_true(ghouls.size() >= 2 and ghouls.size() <= 3, "ghule na zewnątrz 2–3")
	for g: Dictionary in _groups():
		var kinds := {}
		for m: Dictionary in g["markers"]:
			kinds[m["class"] in ["Ghul", "Topielec"]] = true
		assert_eq(kinds.size(), 1, "%s: ludzie i potwory osobno" % g["name"])


## Kapsuła gracza przechodzi z drogi przez bramę na dziedziniec fortu i dochodzi do wylotu jaskini.
func test_player_walks_into_fort_and_to_cave() -> void:
	var w := await _open()
	w.enemies.set_enemies_enabled(false)
	var p := w.player
	var pin := AiCombatInput.new()
	p.combat_input = pin
	p.set_process_unhandled_input(false)
	for route: Array in [[Vector2(73.6, 41.5), Vector2(74, 46), Vector2(75.5, 50.0)], [Vector2(35.5, 20.5), Vector2(38, 16.5), Vector2(38, 14.6)]]:
		var a: Vector2 = route[0]
		p.global_position = Vector3(a.x, w.enemies.ground_height(a.x, a.y) + 0.2, a.y)
		p.velocity = Vector3.ZERO
		for i in range(1, route.size()):
			var goal: Vector2 = route[i]
			var t := 0
			while Vector2(p.global_position.x, p.global_position.z).distance_to(goal) > 0.7 and t < 300:
				var to := goal - Vector2(p.global_position.x, p.global_position.z)
				p.rotation.y = atan2(-to.x, -to.y)
				pin.move = Vector2(0.0, -1.0)
				await tree.physics_frame
				t += 1
			pin.move = Vector2.ZERO
			assert_lt(t, 300, "gracz dochodzi do %s (stoi w %s)" % [goal, p.global_position])
	var gate := w.find_children("*", "CaveGate", true, false)[0] as CaveGate
	p.rotation.y = 0.0
	assert_true(gate.can_use(), "przy wylocie działa F")
	await _close(w)


func test_cave_round_trip_and_death() -> void:
	var w := await _open()
	var p := w.player
	var gate := w.find_children("*", "CaveGate", true, false)[0] as CaveGate
	var outside := gate.global_position + Vector3(0.0, 0.3, 2.0)
	p.global_position = outside
	p.rotation.y = 0.0
	await _frames(3)
	gate.use()
	for i in 240:
		if gate.inside and not gate._busy:
			break
		await tree.physics_frame
	assert_true(gate.inside, "F wprowadza do jaskini")
	assert_eq(w.enemies.active.size() + w.enemies.monsters.size(), 0, "wrogowie na zewnątrz wstrzymani")
	await _frames(30)
	var floor_y := gate.cave.ground_floor_at(p.global_position.x, p.global_position.z)
	assert_almost_eq(p.global_position.y, floor_y, 0.6, "gracz stoi na dnie")
	assert_eq(gate.director.monsters.size(), 0, "ghule czekają na wejście w głąb")
	var chamber := gate.interior_origin + Vector3(-5.0, -7.6, 37.0)
	p.global_position = chamber
	await _frames(120)
	assert_eq(gate.director.monsters.size(), 6, "sześć ghuli w środku")
	assert_gt(gate.director.nav.navigation_mesh.get_polygon_count(), 20, "nawigacja z trójkątów skały")
	for m in gate.director.monsters:
		assert_almost_eq(m.global_position.y, gate.cave.ground_floor_at(m.global_position.x, m.global_position.z), 0.9, "%s na dnie" % m.name)
	var victim := gate.director.monsters[0]
	victim.take_hit(1.0e7, p.attacker_id, true, Vector3.FORWARD, p)
	# Drugi ginie, a jego trup znika przed wyjściem (audyt 25.12: wyjście wywracało się na zwolnionym węźle).
	var eaten := gate.director.monsters[1]
	eaten.take_hit(1.0e7, p.attacker_id, true, Vector3.FORWARD, p)
	eaten.consume()
	await _frames(3)
	gate.leave()
	await _frames(4)
	assert_false(gate.inside)
	assert_lt(p.global_position.distance_to(gate.global_position), 6.0, "powrót przed wylot")
	assert_false(w.enemies.suspended, "wrogowie na zewnątrz wracają")
	assert_true(w.find_children("*", "DirectionalLight3D", true, false).any(func(l: Node3D) -> bool: return l.visible), "słońce znów świeci")
	gate.enter()
	p.global_position = chamber
	await _frames(120)
	assert_eq(gate.director.monsters.size(), 4, "obaj pokonani zostają pokonani")
	# śmierć w środku: gracz wraca na start, jaskinia się resetuje
	p.god_mode = false
	p.brief_invulnerability_timer = 0.0
	p.take_hit(1.0e7, 1, true, Vector3.FORWARD, null, false)
	assert_true(p.is_dead)
	for i in 600:
		if not p.is_dead and not gate.inside:
			break
		await tree.physics_frame
	assert_false(p.is_dead, "gracz ożywa")
	assert_false(gate.inside, "poza jaskinią")
	assert_lt(Vector2(p.global_position.x, p.global_position.z).distance_to(Vector2(-8.0, -30.0)), 3.0, "na starcie")
	p.god_mode = true
	gate.enter()
	p.global_position = chamber
	await _frames(120)
	assert_eq(gate.director.monsters.size(), 6, "po śmierci gracza komplet")
	await _close(w)
