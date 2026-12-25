extends GutTest

## Śmierć potworów jako ragdoll (każdy gatunek z data/monsters.json): pchnięcie w kierunku ciosu, ułożenie na
## podłożu, długości kości bez zmian, koniec symulacji i czysty powrót po reset_for_spawn.

const SLOPE_DEG := 18.0


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _floor(slope_deg: float = 0.0) -> Node3D:
	var root := Node3D.new()
	tree.root.add_child(root)
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60.0, 1.0, 60.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(col)
	body.rotation.x = deg_to_rad(slope_deg)
	root.add_child(body)
	return root


func _monster(root: Node3D, kind: StringName) -> ArenaMonster:
	var m := ArenaMonster.spawn(root, kind, Vector3(0.0, 0.05, 0.0), 0.0, 5)
	m.autonomous = false
	await _frames(20)
	return m


## Długości kości po spoczynku względem pozy spoczynkowej: największa różnica (miednica ma przesunięcie).
func _length_error(m: ArenaMonster) -> float:
	var sk := m.skeleton
	var worst := 0.0
	for i in sk.get_bone_count():
		if sk.get_bone_parent(i) < 0 or sk.get_bone_name(i) in ["Pelvis", "Tongue"]:  # język wężoluda wysuwa się w klipach
			continue
		worst = maxf(worst, absf(sk.get_bone_pose_position(i).length() - sk.get_bone_rest(i).origin.length()))
	return worst


## Rozjechanie stawów w trakcie symulacji: odległość kości od miejsca, które wyznacza jej symulowany rodzic.
func _joint_gap(m: ArenaMonster) -> float:
	var sk := m.skeleton
	var world: Dictionary = {}
	for b in m.ragdoll.bodies():
		world[sk.find_bone(String(b.bone_name))] = m.ragdoll.bone_world(b)
	var worst := 0.0
	for i: int in world:
		var up := sk.get_bone_parent(i)
		if world.has(up):
			var want: Vector3 = (world[up] as Transform3D) * sk.get_bone_rest(i).origin
			worst = maxf(worst, want.distance_to((world[i] as Transform3D).origin))
	return worst


## Najniżej położona kość nad podłożem (ujemne = pod nim).
func _lowest_above_ground(m: ArenaMonster) -> float:
	var sk := m.skeleton
	var space := m.get_world_3d().direct_space_state
	var out := INF
	for i in sk.get_bone_count():
		if sk.get_bone_name(i) in ["Root", "ClothF", "ClothB"]:
			continue
		var at := (sk.global_transform * sk.get_bone_global_pose(i)).origin
		var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 3.0, at + Vector3.DOWN * 3.0, 1)
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			out = minf(out, at.y - (hit["position"] as Vector3).y)
	return out


func _pelvis(m: ArenaMonster) -> Vector3:
	var sk := m.skeleton
	return (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Pelvis"))).origin


func _die_and_check(kind: StringName, dir: Vector3, heavy: bool, slope: float) -> void:
	var root := _floor(slope)
	var m := await _monster(root, kind)
	var start := _pelvis(m)
	var label := "%s %s skos %d" % [kind, "ciężki" if heavy else "lekki", int(slope)]
	m.take_hit(1.0e9, 1, heavy, dir)
	assert_true(m.is_ragdolling(), label + ": ragdoll po śmierci")
	var only_world := true
	for b in m.ragdoll.bodies():
		only_world = only_world and b.collision_mask == 1 and (b.collision_layer & 7) == 0
	assert_true(only_world, label + ": ragdoll koliduje tylko ze światem")
	var gap := 0.0
	var frames := 0
	while m.is_ragdolling() and frames < 420:
		await tree.physics_frame
		frames += 1
		if m.is_ragdolling():
			gap = maxf(gap, _joint_gap(m))
	await _frames(2)
	assert_false(m.is_ragdolling(), label + ": symulacja wyłączona")
	assert_true(m.ragdoll.frozen, label + ": poza zapisana w kościach")
	var moved := _pelvis(m) - start
	var along := moved.dot(dir)
	assert_gt(along, 0.0, label + ": upadek w kierunku ciosu (%.2f m)" % along)
	assert_lt(Vector2(moved.x, moved.z).length(), 2.5, label + ": ciało nie odlatuje (%.2f m)" % moved.length())
	assert_lt(moved.y, -0.3, label + ": miednica opadła (%.2f m)" % moved.y)
	var low := _lowest_above_ground(m)
	assert_gt(low, -0.06, label + ": nic pod podłożem (%.3f m)" % low)
	assert_lt(gap, 0.08, label + ": stawy się nie rozjeżdżają (%.3f m)" % gap)
	assert_lt(_length_error(m), 0.001, label + ": długości kości bez zmian")
	var pose := _pelvis(m)
	await _frames(30)
	assert_lt(_pelvis(m).distance_to(pose), 0.001, label + ": po spoczynku nic się nie rusza")
	assert_true(m.is_in_group(ArenaMonster.GROUP_CORPSE), label + ": trup dla żerowania")
	assert_lt(Vector2(m.global_position.x - pose.x, m.global_position.z - pose.z).length(), 0.05, label + ": węzeł pod ciałem")
	print("     %s: spoczynek %.2f s, stawy %.3f m, najniżej %.3f m, w kierunku ciosu %.2f m" % [label, m.ragdoll.time, gap, low, along])
	m.reset_for_spawn(Vector3(0.0, 0.05, 0.0), 0.0, 5)
	await _frames(20)
	assert_false(m.is_ragdolling(), label + ": po resecie bez ragdolla")
	assert_false(m.ragdoll.frozen, label + ": po resecie poza z animacji")
	assert_lt(_length_error(m), 0.001, label + ": po resecie długości kości")
	assert_gt(_pelvis(m).y, 0.6, label + ": po resecie stoi")
	root.queue_free()
	await tree.process_frame


func test_death_light_hit_every_kind() -> void:
	for kind in ArenaMonster.kinds():
		await _die_and_check(kind, Vector3(0.0, 0.0, 1.0), false, 0.0)


func test_death_heavy_hit_from_side_every_kind() -> void:
	for kind in ArenaMonster.kinds():
		await _die_and_check(kind, Vector3(1.0, 0.0, 0.0), true, 0.0)


func test_death_on_slope_every_kind() -> void:
	for kind in ArenaMonster.kinds():
		await _die_and_check(kind, Vector3(0.0, 0.0, 1.0), false, SLOPE_DEG)


func test_reset_during_simulation_and_consume_leave_nothing() -> void:
	var root := _floor()
	var m := await _monster(root, &"topielec")
	m.take_hit(1.0e9, 1, true, Vector3(0.0, 0.0, -1.0))
	await _frames(5)
	m.reset_for_spawn(Vector3(0.0, 0.05, 0.0), 0.0, 5)
	await _frames(20)
	assert_false(m.is_ragdolling())
	assert_false(m.is_dead)
	assert_gt(_pelvis(m).y, 0.6, "po resecie w trakcie symulacji stoi")
	m.take_hit(1.0e9, 1, false, Vector3(0.0, 0.0, -1.0))
	await _frames(3)
	assert_true(m.is_ragdolling(), "drugi raz ten sam egzemplarz")
	m.consume()
	await _frames(2)
	assert_eq(root.find_children("*", "PhysicalBone3D", true, false).size(), 0, "nic nie zostaje po usunięciu")
	root.queue_free()
	await tree.process_frame


func test_status_damage_death_uses_ragdoll() -> void:
	var root := _floor()
	var m := await _monster(root, &"ghul")
	m.apply_status_damage(1.0e9, &"bleed", null)
	await _frames(2)
	assert_true(m.is_dead)
	assert_true(m.is_ragdolling(), "śmierć od krwawienia też ragdollem")
	root.queue_free()
	await tree.process_frame
