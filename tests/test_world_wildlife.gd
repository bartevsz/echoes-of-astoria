extends GutTest

## Dzikie zwierzęta na world_map: stanowiska (liczebność, siedliska, odstęp od wrogów, wioski i klasztoru),
## pojawianie się na gruncie, zakazane obszary (wioska, klasztor, głęboka woda), patrole watah, ucieczka jeleni.

const SCENE := "res://scenes/world/world_map.tscn"
const MARKER_DISTANCE := 15.0

var _world: WorldMapWorld = null


func _get_world() -> WorldMapWorld:
	if _world != null and is_instance_valid(_world):
		return _world
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(_world)
	await _frames(8)
	_world.player.god_mode = true
	_world.enemies.set_enemies_enabled(false)
	return _world


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _enemy_points() -> Array[Vector2]:
	var out: Array[Vector2] = []
	for g: Dictionary in (JSON.parse_string(FileAccess.get_file_as_string(EnemySpawns.MARKERS_PATH)) as Dictionary)["groups"]:
		for m: Dictionary in g["markers"]:
			out.append(Vector2(m["pos"][0], m["pos"][2]))
		for p: Array in g["patrol"]:
			out.append(Vector2(p[0], p[2]))
	return out


func test_populations_and_placement() -> void:
	var w := await _get_world()
	var d := w.wildlife
	assert_not_null(d, "WorldMapWildlife w świecie")
	var counts := d.species_counts()
	assert_eq(int(counts.get(&"deer", 0)), 11, "jelenie w trzech stadach")
	assert_eq(int(counts.get(&"black_wolf", 0)), 5, "dwie watahy")
	assert_eq(int(counts.get(&"bear", 0)), 2, "dwa niedźwiedzie przy ruinie obok fortu")
	assert_eq(int(counts.get(&"lynx", 0)), 1, "jeden ryś")
	assert_eq(int(counts.get(&"goat", 0)), 3, "kozy na skałach")
	var enemies := _enemy_points()
	var bad: Array = []
	for r in d.records:
		var p: Vector3 = r["pos"]
		var q := Vector2(p.x, p.z)
		var nearest := INF
		for e in enemies:
			nearest = minf(nearest, e.distance_to(q))
		if nearest < MARKER_DISTANCE:
			bad.append("%s %.0f m od wroga" % [r["group"], nearest])
		if d.is_blocked(p.x, p.z):
			bad.append("%s w wiosce, klasztorze albo wodzie" % r["group"])
	assert_eq(bad.size(), 0, "stanowiska: %s" % str(bad))


func test_spawn_on_ground_and_enclaves_closed() -> void:
	var w := await _get_world()
	var d := w.wildlife
	var failed: Array = []
	for i in d.records.size():
		if d.records[i]["node"] != null:
			continue
		var a := d.spawn_record(i)
		if a == null:
			failed.append(d.records[i]["group"])
		await tree.physics_frame
	assert_eq(failed.size(), 0, "każde stanowisko ma wolny grunt: %s" % str(failed))
	for a in d.active:
		assert_true(a.blocked_fn.is_valid() and a.ground_height_fn.is_valid(), "%s zna teren" % a.name)
		assert_lt(absf(a.global_position.y - d.ground_height(a.global_position.x, a.global_position.z)), 0.8, "%s na gruncie" % a.name)
	assert_true(d.is_blocked(-36.0, -50.0), "wioska zamknięta")
	assert_true(d.is_blocked(-22.0, -62.0), "zagroda zamknięta")
	assert_true(d.is_blocked(64.0, -73.0), "klasztor zamknięty")
	# na granicy wioski zwierzę nie dostaje kierunku do środka
	var deer: WildlifeActor = null
	for a in d.active:
		if a.species_id == &"deer":
			deer = a
			break
	assert_not_null(deer, "jeleń aktywny")
	deer.set_physics_process(false)
	var edge := Vector2(-36.0, -50.0) + Vector2(-1.0, 1.0).normalized() * 31.5
	deer.global_position = Vector3(edge.x, d.ground_height(edge.x, edge.y), edge.y)
	var inward := Vector3(1.0, 0.0, -1.0).normalized()
	assert_false(deer.terrain_dir_ok(inward, 3.0), "kierunek do wioski odrzucony")
	assert_true(deer.terrain_dir_ok(-inward, 3.0) or deer.terrain_dir_ok(Vector3(inward.z, 0.0, -inward.x), 3.0), "jest droga obok")


func test_pack_patrol_moves_territory_and_deer_flee() -> void:
	var w := await _get_world()
	var d := w.wildlife
	var wolf: WildlifeActor = null
	var deer: WildlifeActor = null
	for i in d.records.size():
		var rec: Dictionary = d.records[i]
		if rec["node"] == null:
			d.spawn_record(i)
		var a: WildlifeActor = rec["node"]
		if a == null:
			continue
		if rec["group"] == "wilki_poludnie" and wolf == null:
			wolf = a
		if rec["group"] == "jelenie_wschod" and deer == null:
			deer = a
	assert_not_null(wolf, "wilk")
	assert_not_null(deer, "jeleń")
	var before := wolf.home_pos
	d.advance_patrols()
	assert_gt(wolf.home_pos.distance_to(before), 8.0, "wataha zmienia miejsce")
	# gracz przy stadzie: jeleń czujny albo ucieka
	d.set_physics_process(false)
	var p := w.player
	var dp := deer.global_position
	p.global_position = Vector3(dp.x - 7.0, d.ground_height(dp.x - 7.0, dp.z) + 0.3, dp.z)
	deer.set_physics_process(true)
	var reacted := false
	for i in 180:
		await tree.physics_frame
		if deer.state == WildlifeActor.State.FLEE or deer.state == WildlifeActor.State.ALERT:
			reacted = true
			break
	assert_true(reacted, "jeleń reaguje na gracza")
	w.queue_free()
	_world = null
	await tree.process_frame
