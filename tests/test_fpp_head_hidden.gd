extends GutTest

## O15 i B160: w widoku FPP głowa i szyja są ukryte przez cały czas (także w animacjach), dłonie i tułów
## zostają; cień rzuca pełna postać z głową w tej samej pozie; po śmierci widać całą postać, po ożywieniu
## głowa znów jest ukryta.
## Pozę czytamy w sygnale skeleton_updated: w Godot 4.8 wynik modyfikatorów jest widoczny przy skinningu,
## a potem Skeleton3D przywraca pozę z animacji.

var _scales: Dictionary = {}


func test_head_hidden_during_animation_hands_visible() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	var body := player.body_animator
	var sk := body.skeleton
	assert_true(body.hide_head_before_camera, "ukrywanie głowy włączone")

	var shadow := sk.get_parent().get_node("ShadowSkeleton") as Skeleton3D
	var shadow_meshes := shadow.find_children("*", "MeshInstance3D", false, false)
	var own_meshes := sk.find_children("Player*", "MeshInstance3D", false, false)
	assert_eq(shadow_meshes.size(), own_meshes.size(), "każda siatka ma kopię cienia")
	for mi: MeshInstance3D in shadow_meshes:
		assert_eq(mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY, "%s tylko cień" % mi.name)
	for mi: MeshInstance3D in own_meshes:
		assert_eq(mi.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "%s bez drugiego cienia" % mi.name)

	var hidden := ["Neck", "Head"]
	var visible := ["RightHand", "LeftHand", "Chest"]
	var sample := func() -> void:
		for bone in hidden + visible:
			var idx := sk.find_bone(bone)
			_scales[bone] = sk.get_bone_global_pose(idx).basis.get_scale().x if idx >= 0 else -1.0
		# Różnica pozy dłoni liczona tu, bo poza sygnałem szkielet ma już pozę bez modyfikatorów (IK, blok).
		var h := sk.find_bone("RightHand")
		_scales["shadow_diff"] = shadow.get_bone_global_pose(h).basis.get_rotation_quaternion().angle_to(
				sk.get_bone_global_pose(h).basis.get_rotation_quaternion())
	sk.skeleton_updated.connect(sample)

	for clip in [body.resolve_locomotion_clip("run"), "Sword_Heavy_Thrust", "Axe_Heavy_Overhead"]:
		body.anim_player.play(clip)
		_scales.clear()
		for i in 5:
			await tree.process_frame
		for bone in hidden:
			assert_ge(float(_scales.get(bone, -1.0)), 0.0, "kość %s istnieje" % bone)
			assert_lt(float(_scales.get(bone, 1.0)), 0.01, "%s ukryta w klipie %s" % [bone, clip])
		for bone in visible:
			assert_gt(float(_scales.get(bone, 0.0)), 0.5, "%s widoczna w klipie %s" % [bone, clip])

		var head := sk.find_bone("Head")
		assert_gt(shadow.get_bone_global_pose(head).basis.get_scale().x, 0.99, "cień ma głowę: %s" % clip)
		assert_lt(float(_scales.get("shadow_diff", 9.0)), 0.02,
				"cień w tej samej pozie: %s" % clip)

	# Śmierć: kamera poza ciałem, głowa widoczna.
	# Względem gracza: śmiertelny cios go odrzuca, więc pozycja w świecie się zmienia.
	var eye := player.to_local(player.fpp_camera.camera.global_position)
	player.take_hit(1.0e7, 0, true, Vector3.BACK, null, false)
	assert_true(player.is_dead, "gracz nie żyje")
	# Bez czyszczenia próbek: po końcu klipu upadku szkielet stoi i nie wysyła już sygnału, liczy się ostatnia poza.
	await tree.create_timer(1.4).timeout
	for i in 3:
		await tree.process_frame
	for bone in hidden:
		assert_gt(float(_scales.get(bone, 0.0)), 0.5, "%s widoczna po śmierci" % bone)
	assert_gt(player.to_local(player.fpp_camera.camera.global_position).distance_to(eye), 1.0, "kamera odsunięta od ciała")

	player.revive()
	for i in 5:
		await tree.process_frame
	_scales.clear()
	for i in 3:
		await tree.process_frame
	for bone in hidden:
		assert_lt(float(_scales.get(bone, 1.0)), 0.01, "%s znów ukryta po ożywieniu" % bone)
	assert_lt(player.to_local(player.fpp_camera.camera.global_position).distance_to(eye), 0.5, "kamera z powrotem w oczach")


	sk.skeleton_updated.disconnect(sample)

	stage.queue_free()
	await tree.process_frame
