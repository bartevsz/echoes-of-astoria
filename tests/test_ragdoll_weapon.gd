extends GutTest

## 24.12: broń w dłoni trupa (ragdoll) leży na ziemi, a nie w niej; po powrocie z puli wraca do chwytu.


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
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
	return {"root": root, "player": player, "director": director}


func _close(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _spawn(a: Dictionary, weapon: StringName, x: float = 0.0) -> EnemyCombatant:
	return (a["director"] as EnemyDirector).spawn_at(Vector3(x, 0.05, -30.0), 0.0, weapon)


## Najniższy narożnik siatek broni w świecie [m]; podłoga areny ma y = 0.
func _lowest(holder: Node3D) -> float:
	var lowest := INF
	for mesh: MeshInstance3D in holder.find_children("*", "MeshInstance3D", true, false):
		var box := mesh.get_aabb()
		for i in 8:
			lowest = minf(lowest, (mesh.global_transform * box.get_endpoint(i)).y)
	return lowest


func test_weapon_of_a_corpse_lies_on_the_ground() -> void:
	var a := await _arena()
	var n := 0
	for weapon: StringName in [&"dagger", &"dagger", &"dagger", &"sword_1h", &"axe"]:
		var e := _spawn(a, weapon, n * 4.0)
		await _frames(2)
		var wc := e.weapon_controller as MeleeWeaponController
		var holder: Node3D = wc._right_weapon_node
		var dir := Vector3(sin(n * 1.3), 0.0, cos(n * 1.3))
		e.take_hit(e.max_hp * 10.0, 1, n % 2 == 0, dir, a["player"] as Node, false)
		# Chwyt z chwili śmierci (przy broni dwuręcznej różni się od montażowego).
		var rest := holder.transform
		await _frames(150)
		await tree.process_frame
		assert_true(e.body_animator.is_ragdolling(), "ragdoll")
		assert_gt(_lowest(holder), -0.02, "%s %d: broń nad ziemią" % [weapon, n])
		e.body_animator.stop_ragdoll()
		# Przy toporze chwyt ustawia co klatkę WeaponGripModifier (druga dłoń), więc nie ma stałego wzorca.
		if weapon != &"axe":
			assert_true(holder.transform.is_equal_approx(rest), "%s %d: chwyt przywrócony" % [weapon, n])
		n += 1
	await _close(a)
