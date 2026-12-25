extends GutTest

## Postać gracza: manekin UAL 1 z klipami ruchu i walki z character_rig_clips.glb
## (Low Poly Girl wycofana 21.12 na prośbę użytkownika). Plik jest retargetowany przy imporcie
## na SkeletonProfileHumanoid (assets/retarget/quaternius_ual1_bone_map.tres).


func _clip_names_from_anim_map(anim_map: Dictionary) -> Array[String]:
	var names: Array[String] = []
	for wid: String in anim_map.get("weapons", {}):
		var w: Dictionary = anim_map["weapons"][wid]
		for k in ["idle_clip", "heavy_charge_clip", "heavy_release_clip"]:
			if not String(w.get(k, "")).is_empty():
				names.append(String(w[k]))
		for c in w.get("light_clips", []):
			names.append(String(c))
	for c: String in anim_map.get("hit_windows", {}):
		names.append(c)
	return names


func test_player_is_mannequin_with_all_combat_clips() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	var body := player.body_animator
	assert_not_null(body.skeleton, "szkielet postaci")
	if body.skeleton != null:
		assert_eq(String(body.skeleton.name), "GeneralSkeleton", "szkielet po retargetingu")
		assert_eq(String(body.anim_map.get("rig_scene", "")), "res://assets/models/character_rig_clips.glb", "model manekina UAL 1")
		assert_lt(body.skeleton.find_bone("Jaw"), 0, "to nie jest model Low Poly Girl")
		assert_eq(body.right_hand_socket.bone_name, "RightHand", "broń w prawej dłoni")
		assert_eq(body.left_hand_socket.bone_name, "LeftHand", "broń w lewej dłoni")

	# Klipy ruchu przez ten sam mechanizm co gra (nazwa główna albo zapasowa, np. Godot usuwa końcówkę _Loop).
	for key: String in body.anim_map.get("locomotion_clips", {}):
		if not key.ends_with("_fallback"):
			assert_false(body.resolve_locomotion_clip(key).is_empty(), "klip ruchu %s dostępny" % key)
	for clip in _clip_names_from_anim_map(body.anim_map):
		assert_true(body.has_clip(clip), "klip %s dostępny" % clip)

	# Klip walki faktycznie porusza dłonią postaci (ścieżki pasują do jej szkieletu).
	var ap := body.anim_player
	var hand := body.skeleton.find_bone("RightHand")
	var a := ap.get_animation("Sword_Heavy_Thrust")
	ap.play("Sword_Heavy_Thrust")
	ap.seek(a.length * 0.1, true)
	var p0 := body.skeleton.get_bone_global_pose(hand).origin
	ap.seek(a.length * 0.6, true)
	var p1 := body.skeleton.get_bone_global_pose(hand).origin
	assert_gt(p0.distance_to(p1), 0.05, "pchnięcie przesuwa prawą dłoń")

	stage.queue_free()
	await tree.process_frame


func test_weapon_mount_compensates_retarget_hand_roll() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	var body := player.body_animator
	var wc := player.weapon_controller as MeleeWeaponController
	wc.equip_weapon(&"dagger")
	var r_holder := body.get_right_hand_socket().get_node_or_null("RightWeaponModel") as Node3D
	var l_holder := body.get_left_hand_socket().get_node_or_null("LeftWeaponModel") as Node3D
	assert_not_null(r_holder, "sztylet w prawej dłoni")
	assert_null(l_holder, "jeden sztylet (W4): w lewej dłoni nic")
	if r_holder != null:
		# Zmierzone 21.12: po retargetingu kość dłoni jest obrócona o ±90° wokół własnej osi Y.
		assert_almost_eq(rad_to_deg(r_holder.basis.get_euler().y), 90.0, 0.5, "poprawka prawej dłoni +90°")
	stage.queue_free()
	await tree.process_frame
