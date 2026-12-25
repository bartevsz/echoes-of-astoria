extends GutTest

## Chata drwala na world_map. Gdy world_map.tscn jeszcze jej nie ma, test dokłada instancję w pamięci w miejscu
## MIEJSCE (plik mapy bez zmian). Kapsuła gracza: ze ścieżki przez drzwi (F) do środka i z powrotem, dookoła domu;
## teren pod podłogą, obejście przez nawigację i brak obiektów świata w obrysie.

const SCENE := "res://scenes/world/world_map.tscn"
const HUT := "res://scenes/world/woodcutter_hut.tscn"
const MIEJSCE := Vector3(-94.5, 0.03, 22.0)
const YAW_DEG: float = 113.0

static var _world: WorldMapWorld = null


func _hut() -> WoodcutterHut:
	return _world.find_children("*", "WoodcutterHut", true, false)[0] as WoodcutterHut


func _load_world() -> void:
	if _world != null and is_instance_valid(_world):
		return
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	if _world.find_child("ChataDrwala*", true, false) == null:
		var h := (load(HUT) as PackedScene).instantiate() as Node3D
		h.transform = Transform3D(Basis(Vector3.UP, deg_to_rad(YAW_DEG)), MIEJSCE)
		_world.add_child(h)
	tree.root.add_child(_world)
	await _frames(40)
	_world.player.god_mode = true
	_world.player.set_physics_process(false)
	_world.enemies.set_enemies_enabled(false)
	if _world.castle != null and _world.castle.director != null:
		_world.castle.director.set_enemies_enabled(false)


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _at(x: float, z: float, y: float = 0.0) -> Vector3:
	return _hut().global_transform * Vector3(x, y, z)


func _place(x: float, z: float) -> void:
	var p := _at(x, z)
	_world.player.velocity = Vector3.ZERO
	_world.player.global_position = Vector3(p.x, maxf(p.y, _world.enemies.ground_height(p.x, p.z)) + 0.3, p.z)
	for i in 40:
		_world.player.velocity = Vector3(0.0, -3.0, 0.0)
		_world.player.move_and_slide()
		await tree.physics_frame


## Idzie po punktach (układ chaty: x i z) prawdziwym sterowaniem gracza: obrót ku punktowi i wciśnięty ruch naprzód
## (`strength` 0,45 = chód, 1,0 = bieg). -1 = doszedł, inaczej numer punktu, przed którym utknął.
func _walk(points: Array, strength: float = 1.0) -> int:
	var pl := _world.player
	var stuck := -1
	pl.set_physics_process(true)
	for i in points.size():
		var goal := _at(points[i].x, points[i].y)
		var best := INF
		var stale := 0
		while true:
			var to := goal - pl.global_position
			to.y = 0.0
			if to.length() < 0.25:
				break
			pl.rotation.y = atan2(-to.x, -to.z)
			Input.action_press("move_forward", strength if to.length() > 0.5 else minf(strength, 0.45))
			await tree.physics_frame
			if to.length() < best - 0.04:
				best = to.length()
				stale = 0
			else:
				stale += 1
				if stale > 120:
					stuck = i
					break
		if stuck >= 0:
			break
	Input.action_release("move_forward")
	await _frames(20)
	pl.set_physics_process(false)
	return stuck


func _face(x: float, z: float) -> void:
	var to := _at(x, z) - _world.player.global_position
	_world.player.rotation.y = atan2(-to.x, -to.z)
	var cam := _world.player.fpp_camera.camera
	cam.look_at(Vector3(_at(x, z).x, _world.player.global_position.y + 1.3, _at(x, z).z))
	await _frames(3)


func test_1_path_door_inside_and_back() -> void:
	await _load_world()
	assert_eq(_world.find_children("*", "WoodcutterHut", true, false).size(), 1, "jedna chata: ta z mapy")
	var hut := _hut()
	hut.door.snap_open(false)
	await _place(1.45, 4.0)
	assert_eq(await _walk([Vector2(1.45, 1.0)]), 0, "zamknięte drzwi zatrzymują kapsułę")
	await _place(1.45, 3.6)
	await _face(1.45, 2.2)
	assert_true(hut.can_use(), "drzwi w zasięgu i w polu widzenia")
	_world.player.interact_requested.emit()
	await _frames(90)
	assert_true(hut.door.is_open(), "F otwiera drzwi")
	for speed: float in [0.45, 1.0]:
		assert_eq(await _walk([Vector2(1.45, 2.6), Vector2(1.45, 1.2), Vector2(0.2, 0.4)], speed), -1,
				"ze ścieżki do środka, nacisk %.2f" % speed)
		assert_almost_eq(_world.player.global_position.y, hut.global_position.y + 0.087, 0.08, "stoi na podłodze")
		assert_eq(await _walk([Vector2(1.45, 1.2), Vector2(1.45, 2.6), Vector2(1.45, 4.2)], speed), -1,
				"ze środka na zewnątrz, nacisk %.2f" % speed)
	assert_eq(await _walk([Vector2(1.45, 0.8), Vector2(-1.9, -0.9)]), -1, "wolne miejsce obok schodów")
	await _walk([Vector2(1.45, 1.2), Vector2(1.45, 4.0)])
	await _face(1.45, 2.2)
	hut.use()
	await _frames(90)
	assert_true(hut.door.is_closed(), "F zamyka drzwi")


func test_2_walk_around_the_house() -> void:
	await _load_world()
	var ring := [Vector2(-3.75, 3.35), Vector2(-3.75, -2.85), Vector2(3.75, -2.85), Vector2(3.6, 2.75)]
	await _place(1.45, 4.2)
	assert_eq(await _walk(ring + [Vector2(1.45, 4.2)]), -1, "dookoła domu")
	ring.reverse()
	assert_eq(await _walk(ring + [Vector2(1.45, 4.2)]), -1, "dookoła domu w drugą stronę")


func test_3_terrain_stays_under_the_floor() -> void:
	await _load_world()
	var data := _world.terrain3d.get("data") as Object
	var highest := -INF
	for i in range(-12, 13):
		for j in range(-9, 10):
			var p := _at(i * 0.25, j * 0.25)
			highest = maxf(highest, float(data.call("get_height", p)) - p.y)
	assert_lt(highest, 0.075, "grunt poniżej podłogi w siatce 0,25 m (najwyżej %.3f m nad początkiem)" % highest)


func test_4_navigation_goes_around_the_house() -> void:
	await _load_world()
	var nav := _world.enemies.nav
	var from := _at(-5.0, 1.0)
	var to := _at(5.0, 1.0)
	nav.update_center(from)
	var path := PackedVector3Array()
	for i in 600:
		await tree.physics_frame
		if nav.bake_count > 0:
			var q := NavigationPathQueryParameters3D.new()
			q.map = nav.map_rid()
			q.start_position = from
			q.target_position = to
			q.path_search_max_polygons = 0
			var r := NavigationPathQueryResult3D.new()
			NavigationServer3D.query_path(q, r)
			path = r.path
			if not path.is_empty():
				break
	assert_gt(path.size(), 1, "jest ścieżka obok domu")
	if path.size() < 2:
		return
	assert_lt(path[path.size() - 1].distance_to(to), 2.0, "ścieżka dochodzi na drugą stronę")
	var through := 0
	for i in range(1, path.size()):
		for k in 20:
			var p := path[i - 1].lerp(path[i], k / 20.0)
			if _hut().covers(p.x, p.z, -0.1):
				through += 1
	assert_eq(through, 0, "ścieżka nie przechodzi przez dom")


func test_5_nothing_of_the_world_in_the_footprint() -> void:
	await _load_world()
	var hut := _hut()
	var inside: Array[String] = []
	for holder: String in ["Las", "Skaly", "Rekwizyty", "Wioska", "Gospodarstwo", "Wrogowie", "Miejsca"]:
		for n: Node in _world.get_node(holder).find_children("*", "Node3D", true, false):
			var at := (n as Node3D).global_position
			if at != Vector3.ZERO and hut.covers(at.x, at.z, 0.2):
				inside.append(str(_world.get_path_to(n)))
	assert_eq(inside, [] as Array[String], "drzewa, płoty, rzeczy i posterunki poza obrysem")
	# Niewidzialne ściany granicy świata nie mogą przecinać domu.
	for wall: CollisionShape3D in _world.get_node("WorldBoundary").get_children():
		if wall.name == "Dno":
			continue
		var half := (wall.shape as BoxShape3D).size * 0.5
		var cut := 0
		for x: float in [-3.14, 3.14]:
			for z: float in [-2.27, 2.51]:
				var local := wall.global_transform.affine_inverse() * _at(x, z, 1.0)
				if absf(local.x) <= half.x and absf(local.z) <= half.z:
					cut += 1
		assert_eq(cut, 0, "granica świata %s nie przecina domu" % wall.name)


## Trasy przez schody (układ chaty: x, z): przed pierwszym stopniem, bieg przy ścianie, zabiegi, bieg górny, poddasze.
const STAIR_MID := [Vector2(-2.57, 0.75), Vector2(-2.57, -1.25), Vector2(-2.47, -1.62), Vector2(-2.13, -1.77),
		Vector2(-1.2, -1.77), Vector2(-0.55, -1.55)]
const STAIR_WALL := [Vector2(-2.75, 0.75), Vector2(-2.75, -1.3), Vector2(-2.68, -1.88), Vector2(-2.13, -2.0),
		Vector2(-1.2, -1.95), Vector2(-0.55, -1.6)]
## Lekko w poręcz i słup (kapsuła ślizga się po nich).
const STAIR_RAIL := [Vector2(-2.6, 0.75), Vector2(-2.55, -0.5), Vector2(-2.52, -1.3), Vector2(-2.4, -1.62),
		Vector2(-2.13, -1.7), Vector2(-1.2, -1.7), Vector2(-0.55, -1.5)]


func _level() -> float:
	return _world.player.global_position.y - _hut().global_position.y


func test_6_stairs_up_and_down() -> void:
	await _load_world()
	var loft := 2.487
	for route: Array in [STAIR_MID, STAIR_WALL, STAIR_RAIL]:
		for speed: float in [0.45, 1.0]:
			var name := "%s, nacisk %.2f" % [["środkiem", "przy ścianie", "przy poręczy"][[STAIR_MID, STAIR_WALL, STAIR_RAIL].find(route)], speed]
			await _place(route[0].x, route[0].y)
			assert_eq(await _walk(route.slice(1), speed), -1, "w górę " + name)
			assert_almost_eq(_level(), loft, 0.08, "na poddaszu " + name)
			var back := route.duplicate()
			back.reverse()
			assert_eq(await _walk(back.slice(1), speed), -1, "w dół " + name)
			assert_almost_eq(_level(), 0.087, 0.08, "na dole " + name)


func test_7_loft_edges_and_low_sides() -> void:
	await _load_world()
	await _place(STAIR_MID[0].x, STAIR_MID[0].y)
	await _walk(STAIR_MID.slice(1))
	assert_eq(await _walk([Vector2(-0.3, -0.6), Vector2(-0.3, 0.4), Vector2(0.6, 0.3), Vector2(2.0, 0.0)]), -1, "po poddaszu")
	# Napieranie na balustradę, ścianki kolankowe i szczyt: gracz zostaje na poddaszu i może odejść.
	for push: Array in [[Vector2(-0.4, 0.5), Vector2(-3.0, 0.5)], [Vector2(0.0, -0.3), Vector2(-3.0, -0.9)],
			[Vector2(0.0, 0.3), Vector2(0.0, 3.0)], [Vector2(2.0, 0.3), Vector2(2.0, -3.0)], [Vector2(2.2, 0.3), Vector2(4.0, 0.3)]]:
		await _walk([push[0]])
		await _walk([push[1]])
		var local := _hut().global_transform.affine_inverse() * _world.player.global_position
		assert_almost_eq(_level(), loft_height(), 0.08, "nie spada z poddasza przy %s" % push[1])
		assert_true(local.x > -0.9 and local.x < 2.8 and absf(local.z) < 1.55 or local.z > -1.9 and local.x < 0.0,
				"zatrzymany przed niskim bokiem: %s" % local)
		assert_eq(await _walk([push[0]]), -1, "nie utknął po napieraniu na %s" % push[1])


func loft_height() -> float:
	return 2.487


func after_all() -> void:
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	_world = null
