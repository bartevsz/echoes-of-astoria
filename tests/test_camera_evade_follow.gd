extends GutTest

## Kamera FPP w uniku: małe ugięcie, przesunięcie i przechył za głową w ustalonych granicach, płynny powrót.
## Uwaga: do 24.12 test wymagał podążania 1:1 za przewrotem (opad > 0,5 m, obrót > 1,2 rad). Przewrotu już nie ma
## (23.12), a uskok ma być tłumiony, więc granice są teraz górne; dolne pilnują, że ruch w ogóle widać.

func _cam() -> FPPCamera:
	var cam := FPPCamera.new()
	cam.capture_mouse_on_ready = false
	tree.root.add_child(cam)
	return cam


func test_follows_head_dip_shift_and_tilt_within_limits() -> void:
	var cam := _cam()
	var t := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	cam.update_evade_follow(0.016, true, t)
	# Uskok w prawo: głowa schodzi o 0,15 m, przesuwa się o 0,15 m i przechyla o 6°.
	var prev := Vector3.ZERO
	for i in 15:
		t = Transform3D(Basis(Vector3.BACK, -deg_to_rad(0.4)) * t.basis, t.origin + Vector3(0.01, -0.01, 0))
		cam.update_evade_follow(0.016, true, t)
		assert_lt(cam.evade_offset.distance_to(prev), 0.03, "bez szarpnięcia w klatce")
		prev = cam.evade_offset
	assert_lt(cam.evade_offset.y, -0.03, "kamera ugina się z głową")
	assert_gt(cam.evade_offset.y, -cam.evade_max_dip - 0.001, "ugięcie w granicy")
	assert_gt(cam.evade_offset.x, 0.08, "kamera idzie w bok z głową")
	assert_gt(absf(cam.evade_rotation.z), deg_to_rad(0.8), "lekki przechył w bok")
	assert_lt(cam.evade_rotation.length(), cam.evade_max_angle + 0.001, "przechył w granicy")
	cam.queue_free()


func test_extreme_pose_stays_in_limits_and_returns_to_rest() -> void:
	var cam := _cam()
	var t := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	cam.update_evade_follow(0.016, true, t)
	# Głowa obraca się o pełny obrót i odjeżdża daleko: kamera nie może tego powtórzyć ani odkręcać.
	for i in 180:
		t = Transform3D(Basis(Vector3.RIGHT, -deg_to_rad(2.0)) * t.basis, t.origin + Vector3(0.02, -0.01, 0))
		cam.update_evade_follow(0.016, true, t)
		assert_lt(cam.evade_rotation.length(), cam.evade_max_angle + 0.001, "obrót w granicy")
		assert_lt(Vector2(cam.evade_offset.x, cam.evade_offset.z).length(), cam.evade_max_shift + 0.001, "przesunięcie w granicy")
		assert_gt(cam.evade_offset.y, -cam.evade_max_dip - 0.001, "ugięcie w granicy")
	for i in 120:
		cam.update_evade_follow(0.016, false, t)
		assert_lt(cam.evade_rotation.length(), cam.evade_max_angle + 0.001, "powrót bez kręcenia wstecz")
	assert_almost_eq(cam.evade_rotation.length(), 0.0, 0.01, "obrót wraca do zera")
	assert_almost_eq(cam.evade_offset.length(), 0.0, 0.01, "przesunięcie wraca do zera")
	cam.queue_free()


func test_disabled_keeps_camera_still() -> void:
	var cam := _cam()
	cam.evade_follow_enabled = false
	cam.update_evade_follow(0.016, true, Transform3D.IDENTITY)
	cam.update_evade_follow(0.016, true, Transform3D(Basis(Vector3.RIGHT, -1.0), Vector3(0, -1, 0)))
	assert_eq(cam.evade_offset, Vector3.ZERO)
	cam.queue_free()
