extends GutTest

## Testy bujania głowy kamery FPP (HeadBob, FPPCamera):
## - brak bujania w miejscu, w powietrzu, podczas uniku i po wyłączeniu,
## - pionowo kamera tylko opada, na boki waha się symetrycznie,
## - rytm zależy od drogi: po jednej długości cyklu faza wraca do początku,
## - bieg buja mocniej niż chód,
## - po zatrzymaniu bujanie płynnie wygasa,
## - w scenie bujanie przesuwa obiektyw pionowo nawet przy patrzeniu w dół.

const DT: float = 1.0 / 60.0


func _run(bob: HeadBob, seconds: float, speed: float, on_floor: bool, state: StringName) -> Dictionary:
	var min_y := 0.0
	var max_y := 0.0
	var min_x := 0.0
	var max_x := 0.0
	var steps := int(round(seconds / DT))
	for i in steps:
		var o := bob.update(DT, speed, on_floor, state)
		min_y = minf(min_y, o.y)
		max_y = maxf(max_y, o.y)
		min_x = minf(min_x, o.x)
		max_x = maxf(max_x, o.x)
	return {"min_y": min_y, "max_y": max_y, "min_x": min_x, "max_x": max_x}


func test_no_bob_when_idle_airborne_evading_or_disabled() -> void:
	var cases := [
		[0.0, true, &"idle", "w miejscu"],
		[LocomotionState.RUN_SPEED, false, &"fall", "w powietrzu"],
		[LocomotionState.RUN_SPEED, false, &"jump", "w skoku"],
		[LocomotionState.DODGE_SPEED, true, &"dodge", "podczas uniku"],
	]
	for c in cases:
		var bob := HeadBob.new()
		var r := _run(bob, 1.0, c[0], c[1], c[2])
		assert_almost_eq(r["min_y"], 0.0, 1e-6, "brak bujania pionowego %s" % c[3])
		assert_almost_eq(r["max_x"] - r["min_x"], 0.0, 1e-6, "brak bujania na boki %s" % c[3])

	var off := HeadBob.new()
	off.intensity = 0.0
	var r_off := _run(off, 1.0, LocomotionState.RUN_SPEED, true, &"run")
	assert_almost_eq(r_off["min_y"], 0.0, 1e-6, "intensywność 0 wyłącza bujanie")


func test_vertical_only_dips_and_lateral_is_symmetric() -> void:
	var bob := HeadBob.new()
	var r := _run(bob, 3.0, LocomotionState.RUN_SPEED, true, &"run")
	assert_lt(r["min_y"], -0.01, "kamera opada przy biegu")
	assert_le(r["max_y"], 1e-6, "kamera nie unosi się ponad wysokość oczu")
	assert_gt(r["max_x"], 0.005, "wahnięcie w prawo")
	assert_lt(r["min_x"], -0.005, "wahnięcie w lewo")
	assert_almost_eq(r["max_x"], -r["min_x"], 0.002, "wahnięcia na boki symetryczne")
	assert_le(-r["min_y"], HeadBob.DEFAULT_VERTICAL_AMPLITUDE * HeadBob.DEFAULT_MAX_AMPLITUDE_SCALE + 1e-6, "amplituda w limicie")


func test_phase_follows_distance_travelled() -> void:
	var bob := HeadBob.new()
	var speed := LocomotionState.WALK_SPEED
	# Po przebyciu jednej długości cyklu faza wraca do punktu wyjścia, niezależnie od prędkości.
	var t := bob.stride_length / speed
	var steps := 600
	for i in steps:
		bob.update(t / steps, speed, true, &"walk")
	var wrapped := minf(bob.phase, TAU - bob.phase)
	assert_almost_eq(wrapped, 0.0, 1e-3, "pełny cykl po jednej długości cyklu drogi")

	var fast := HeadBob.new()
	fast.update(0.1, LocomotionState.RUN_SPEED, true, &"run")
	var slow := HeadBob.new()
	slow.update(0.1, LocomotionState.WALK_SPEED, true, &"walk")
	assert_gt(fast.phase, slow.phase, "w biegu kroki są częstsze")


func test_run_bobs_more_than_walk() -> void:
	var walk := _run(HeadBob.new(), 3.0, LocomotionState.WALK_SPEED, true, &"walk")
	var run := _run(HeadBob.new(), 3.0, LocomotionState.RUN_SPEED, true, &"run")
	assert_lt(run["min_y"], walk["min_y"], "bieg opada głębiej niż chód")
	assert_gt(run["max_x"], walk["max_x"], "bieg waha się szerzej niż chód")
	var none := _run(HeadBob.new(), 1.0, LocomotionState.RUN_SPEED, true, &"sprint")
	assert_almost_eq(float(none["min_y"]), 0.0, 1e-4, "nieistniejący stan sprint nie buja kamerą")


func test_bob_fades_out_smoothly_after_stopping() -> void:
	var bob := HeadBob.new()
	_run(bob, 2.0, LocomotionState.RUN_SPEED, true, &"run")
	var w_moving := bob.weight
	assert_gt(w_moving, 0.5, "bujanie aktywne w biegu")
	bob.update(DT, 0.0, true, &"idle")
	assert_gt(bob.weight, 0.0, "pierwsza klatka po zatrzymaniu: bez skoku do zera")
	assert_lt(bob.weight, w_moving, "bujanie zaczyna wygasać")
	_run(bob, 1.5, 0.0, true, &"idle")
	assert_almost_eq(bob.weight, 0.0, 1e-6, "po zatrzymaniu bujanie wygasło")
	assert_eq(bob.offset, Vector3.ZERO, "kamera wróciła na miejsce")


func test_scene_camera_bobs_vertically_even_when_looking_down() -> void:
	var stage_packed := load("res://scenes/test_stage_1a.tscn") as PackedScene
	assert_not_null(stage_packed, "załadowano scenę testową test_stage_1a.tscn")
	if stage_packed == null:
		return
	var stage := stage_packed.instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	await tree.physics_frame

	var player := stage.get_node_or_null("Player") as PlayerController
	assert_not_null(player, "Player obecny w scenie")
	if player != null:
		var cam := player.fpp_camera
		# Z dala od manekinów: w środku sceny sonda ściany łapie ich kolizję i odsuwa obiektyw.
		player.global_position = Vector3(0.0, 0.05, 4.0)
		player.rotation = Vector3.ZERO
		cam.apply_look_delta(Vector2(0.0, 500.0), null)  # patrzenie mocno w dół
		await tree.physics_frame
		var anchor := player.global_position + Vector3(0.0, 1.48, 0.0)

		cam.head_bob.reset()
		cam.head_bob_offset = Vector3.ZERO
		var rest := cam.update_wall_collision(anchor, [player.get_rid()])

		var lowest_dy := 0.0
		var max_dz := 0.0
		for i in 90:
			cam.update_head_bob(DT, LocomotionState.RUN_SPEED, true, &"run")
			var p := cam.update_wall_collision(anchor, [player.get_rid()])
			lowest_dy = minf(lowest_dy, p.y - rest.y)
			max_dz = maxf(max_dz, absf(p.z - rest.z))
		assert_lt(lowest_dy, -0.01, "obiektyw opada przy biegu")
		assert_lt(max_dz, 1e-4, "przy patrzeniu w dół bujanie nie przesuwa kamery do przodu")

		cam.head_bob_enabled = false
		for i in 90:
			cam.update_head_bob(DT, LocomotionState.RUN_SPEED, true, &"run")
		var p_off := cam.update_wall_collision(anchor, [player.get_rid()])
		assert_almost_eq(p_off.distance_to(rest), 0.0, 1e-4, "po wyłączeniu kamera wraca na miejsce")
		assert_almost_eq(cam.camera.rotation.z, 0.0, 1e-5, "po wyłączeniu przechył roll kamery = 0")

	stage.queue_free()
	await tree.process_frame


func test_roll_tilt_and_footstep_detection() -> void:
	var bob := HeadBob.new()
	var max_roll := 0.0
	var min_roll := 0.0
	var feet_seen: Array[int] = []
	var steps := int(round(1.5 / DT))
	for _i in steps:
		bob.update(DT, LocomotionState.RUN_SPEED, true, &"run")
		max_roll = maxf(max_roll, bob.roll_angle)
		min_roll = minf(min_roll, bob.roll_angle)
		if bob.just_stepped:
			feet_seen.append(bob.last_step_foot)
	assert_gt(max_roll, 0.005, "przechył roll w jedną stronę")
	assert_lt(min_roll, -0.005, "przechył roll w drugą stronę")
	assert_true(feet_seen.has(-1) and feet_seen.has(1), "wykryto kroki lewej (-1) i prawej (+1) nogi")


func test_landing_dip_compresses_downward_and_recovers() -> void:
	var bob := HeadBob.new()
	bob.trigger_landing_dip(1.8)
	var min_dip := 0.0
	var max_dip := 0.0
	for _i in 60:
		var o := bob.update(DT, 0.0, true, &"idle")
		min_dip = minf(min_dip, o.y)
		max_dip = maxf(max_dip, o.y)
	assert_lt(min_dip, -0.015, "kamera ugina się w dół po lądowaniu")
	assert_le(max_dip, 1e-6, "ugięcie lądowania nie wypycha kamery w górę")
	assert_almost_eq(bob.offset.y, 0.0, 1e-3, "po 1.0 s ugięcie lądowania wraca płynnie do 0")
