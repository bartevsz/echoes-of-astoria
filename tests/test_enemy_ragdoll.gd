extends GutTest

## 23.12: strój wrogów zamiast manekina NPC, śmierć jako ragdoll (fizyka kości, pchnięcie w kierunku ciosu,
## bez kolizji z graczem), powalenie klipem upadku ze śmierci z płynnym wstawaniem, sprzątanie z puli.


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	var root := Node3D.new()
	root.name = "RagdollArena"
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


func test_enemy_wears_outfit_instead_of_mannequin() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -20.0), 0.0, WeaponDatabase.AXE)
	var e2 := d.spawn_at(Vector3(4.0, 0.05, -20.0), 0.0, WeaponDatabase.SWORD_2H)
	await _frames(2)
	assert_eq(e.appearance.archetype, &"thug", "topór → zbir")
	assert_eq(e.body_animator.skeleton.find_children("Mannequin", "MeshInstance3D", false, false).size(), 0, "bez manekina")
	for enemy: EnemyCombatant in [e, e2]:
		assert_eq(enemy.appearance.body.mesh, EnemyAppearance.composed(&"thug", enemy.appearance.variant)[0],
				"siatka wariantu wspólna dla wrogów")
	var npc := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate()
	assert_eq(npc.find_children("Mannequin", "MeshInstance3D", true, false).size(), 1, "manekin NPC nietknięty")
	npc.free()
	(a["root"] as Node).queue_free()
	await tree.process_frame


func test_death_is_physics_ragdoll_pushed_by_hit() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -10.0), 0.0, WeaponDatabase.SWORD_1H)
	await _frames(3)
	var skel := e.body_animator.skeleton
	var hips := skel.find_bone("Hips")
	var hips0 := (skel.global_transform * skel.get_bone_global_pose(hips)).origin
	var start_pos := e.global_position
	# Cios od strony gracza (z +Z) pcha w -Z.
	e.take_hit(e.max_hp * 10.0, 1, true, Vector3(0.0, 0.0, -1.0), a["player"] as Node, false)
	await _frames(2)
	assert_true(e.is_dead, "martwy")
	assert_true(e.body_animator.is_ragdolling(), "ciało pod fizyką (ragdoll)")
	var sim := e.body_animator.ragdoll
	assert_ge(sim.get_child_count(), 10, "kości ragdolla na tułowiu, głowie i kończynach")
	var pb := sim.get_child(0) as PhysicalBone3D
	assert_eq(pb.collision_mask, 1, "ragdoll koliduje tylko ze światem")
	assert_eq(pb.collision_layer & 1, 0, "gracz i broń przechodzą przez ciało")
	# Poza po modyfikatorach (ragdoll) jest dostępna tylko w sygnale skeleton_updated.
	var seen := {"p": Vector3.INF}
	var cb := func() -> void: seen["p"] = (skel.global_transform * skel.get_bone_global_pose(hips)).origin
	skel.skeleton_updated.connect(cb)
	await _frames(150)
	await tree.process_frame
	skel.skeleton_updated.disconnect(cb)
	var hips1: Vector3 = seen["p"]
	assert_ne(hips1, Vector3.INF, "szkielet aktualizowany przez ragdoll")
	assert_lt(hips1.y, hips0.y - 0.5, "biodra opadły na ziemię (%.2f → %.2f)" % [hips0.y, hips1.y])
	assert_gt(hips1.y, -0.05, "ciało leży na podłodze, nie pod nią")
	assert_lt(hips1.z - start_pos.z, 0.05, "upadek w kierunku ciosu (-Z)")
	var max_spread := 0.0
	for c in sim.get_children():
		max_spread = maxf(max_spread, (c as Node3D).global_position.distance_to(hips1))
	assert_lt(max_spread, 1.4, "stawy trzymają kończyny przy ciele")
	assert_ne(e.body_animator.anim_player.is_playing(), true, "animacja śmierci nie gra")
	# Powrót z puli: kości znów pod animacją.
	e.reset_for_spawn(Vector3(0.0, 0.05, -10.0), 0.0, WeaponDatabase.SWORD_1H, 1, 7)
	await _frames(2)
	assert_false(e.body_animator.is_ragdolling(), "po odrodzeniu bez ragdolla")
	assert_false(e.is_dead, "żywy po odrodzeniu")
	(a["root"] as Node).queue_free()
	await tree.process_frame


func test_collapse_clip_from_death_animations_for_knockdown() -> void:
	var a := await _arena()
	var d := a["director"] as EnemyDirector
	var e := d.spawn_at(Vector3(0.0, 0.05, -10.0), 0.0, WeaponDatabase.SWORD_1H)
	await _frames(2)
	var an := e.body_animator
	var death_clips: Array = []
	for k in ["death", "death_knees_fall", "death_stagger_fall"]:
		death_clips.append_array((an.anim_map.get("reactions", {}) as Dictionary).get(k, []))
		death_clips.append_array((an.anim_map.get("behaviours", {}) as Dictionary).get(k, []))
	var found := 0
	for key in [&"knockdown_front", &"knockdown_back"]:
		for _i in 12:
			var c := an.pick_collapse_clip(key, WeaponDatabase.SWORD_1H)
			if c.is_empty():
				continue
			found += 1
			assert_true(c.begins_with("Hum_Death") or c in death_clips, "%s z klipów śmierci (%s)" % [key, c])
	assert_gt(found, 0, "co najmniej jeden klip śmierci pasuje do wstawania")
	(a["root"] as Node).queue_free()
	await tree.process_frame
