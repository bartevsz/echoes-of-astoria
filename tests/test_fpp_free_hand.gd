extends GutTest

## Wolna lewa ręka w FPP przy broni jednoręcznej (25.12): prosty nadgarstek, łokieć poniżej dłoni, przedramię
## w kadrze (nie sama pięść), miecz bez zajęcia chowa dłoń, brak przeskoków przy ciosie i bloku.

var _last: Dictionary = {}


func _arena() -> Dictionary:
	tree.root.size = Vector2i(1280, 720)
	HitStop.reset()
	HitStop.enabled = false
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60.0, 1.0, 60.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var pin := AiCombatInput.new()
	player.combat_input = pin
	player.set_process_unhandled_input(false)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	var skel := player.body_animator.skeleton
	_last = {}
	for c in skel.get_children():
		if c is WeaponGripModifier:
			c.modification_processed.connect(_grab.bind(player))
	return {"root": root, "p": player, "pin": pin}


## Układ ręki po wszystkich modyfikatorach, w układzie kamery.
func _grab(player: PlayerController) -> void:
	var skel := player.body_animator.skeleton
	var inv := player.fpp_camera.camera.global_transform.affine_inverse() * skel.global_transform
	for bone: String in ["LeftLowerArm", "LeftHand"]:
		_last[bone] = inv * skel.get_bone_global_pose(skel.find_bone(bone))


func _frames(a: Dictionary, n: int, stats: Dictionary = {}) -> void:
	var pin := a["pin"] as AiCombatInput
	for _i in n:
		var before: Vector3 = (_last["LeftHand"] as Transform3D).origin if _last.has("LeftHand") else Vector3.INF
		await tree.physics_frame
		await tree.process_frame
		pin.begin_frame()
		if before.is_finite() and not stats.is_empty():
			stats["jump"] = maxf(stats["jump"], before.distance_to((_last["LeftHand"] as Transform3D).origin))


func _wrist_deg() -> float:
	var h: Transform3D = _last["LeftHand"]
	return rad_to_deg((h.origin - (_last["LeftLowerArm"] as Transform3D).origin).angle_to(h.basis.y))


func _below_screen(a: Dictionary, at: Vector3) -> bool:
	var cam := (a["p"] as PlayerController).fpp_camera.camera
	return -at.y > tan(deg_to_rad(cam.fov) * 0.5) * -at.z


func test_dagger_guard_is_a_whole_arm() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	p.weapon_controller.equip_weapon(&"dagger")
	await _frames(a, 60)
	for move: Vector2 in [Vector2.ZERO, Vector2(0.0, -0.45), Vector2(0.0, -1.0)]:
		pin.move = move
		await _frames(a, 30)
		var h: Transform3D = _last["LeftHand"]
		var e: Transform3D = _last["LeftLowerArm"]
		assert_lt(_wrist_deg(), 45.0, "nadgarstek prawie prosty (%s)" % move)
		assert_gt(h.origin.y - e.origin.y, 0.08, "łokieć poniżej dłoni (%s)" % move)
		assert_false(_below_screen(a, h.origin), "dłoń w kadrze (%s)" % move)
		assert_true(_below_screen(a, e.origin), "łokieć poza kadrem, przedramię wchodzi od dołu (%s)" % move)
	pin.move = Vector2.ZERO
	(a["root"] as Node).queue_free()


func test_sword_free_hand_hidden_until_used_without_jumps() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var pin := a["pin"] as AiCombatInput
	p.weapon_controller.equip_weapon(&"sword_1h")
	await _frames(a, 60)
	assert_true(_below_screen(a, (_last["LeftHand"] as Transform3D).origin), "bez zajęcia: dłoń poza kadrem")
	var stats := {"jump": 0.0}
	pin.tap(&"attack_light")
	await _frames(a, 60, stats)
	assert_lt(stats["jump"], 0.06, "cios: bez przeskoku dłoni")
	stats["jump"] = 0.0
	pin.press(&"blok")
	await _frames(a, 30, stats)
	assert_false(_below_screen(a, (_last["LeftHand"] as Transform3D).origin), "blok: dłoń podpiera klingę")
	assert_lt(_wrist_deg(), 45.0, "blok: nadgarstek")
	pin.release(&"blok")
	await _frames(a, 45, stats)
	assert_lt(stats["jump"], 0.09, "blok: bez przeskoku dłoni")
	assert_true(_below_screen(a, (_last["LeftHand"] as Transform3D).origin), "po bloku znowu poza kadrem")
	(a["root"] as Node).queue_free()
