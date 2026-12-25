extends GutTest

## Test wydajności tłumu NPC: scena się buduje, liczba NPC rośnie i maleje, zachowania są różne,
## a ramp zapisuje wiersze pomiarów.

func _scene() -> NpcStressTest:
	var s := (load("res://scenes/world/npc_stress_test.tscn") as PackedScene).instantiate() as NpcStressTest
	s.initial_count = 0
	tree.root.add_child(s)
	return s


func test_count_up_and_down_and_varied_behaviors() -> void:
	var s := _scene()
	s.set_count(60)
	assert_eq(s.actors.size(), 60, "60 NPC")
	assert_eq(s.crowd_root.get_child_count(), 60)
	for i in 30:
		await tree.process_frame
	var kinds := {}
	var clips := {}
	var playing := 0
	for a in s.actors:
		kinds[a.behavior] = true
		clips[String(a.anim.current_animation)] = true
		# Klip jednorazowy może skończyć się dokładnie w tej klatce (wznowienie w następnym ticku).
		if a.anim.is_playing() or a.behavior == NpcActor.Behavior.SIT:
			playing += 1
	assert_ge(float(playing), float(s.actors.size()) * 0.9, "prawie wszyscy NPC animowani")
	assert_ge(float(kinds.size()), 5.0, "co najmniej 5 różnych zachowań")
	assert_ge(float(clips.size()), 8.0, "co najmniej 8 różnych klipów naraz")
	s.set_count(20)
	await tree.process_frame
	assert_eq(s.actors.size(), 20, "zmniejszenie do 20")
	s.queue_free()
	await tree.process_frame


func test_wanderers_move_and_stay_in_arena() -> void:
	var s := _scene()
	s.set_count(40)
	var start := {}
	for a in s.actors:
		start[a] = a.position
	for i in 120:
		await tree.process_frame
	var moved := 0
	for a in s.actors:
		if a.position.distance_to(start[a]) > 0.5:
			moved += 1
		assert_lt(Vector2(a.position.x, a.position.z).length(), s.arena_radius() + 4.0, "NPC w obrębie placu")
	assert_gt(float(moved), 3.0, "część NPC się przemieszcza")
	s.queue_free()
	await tree.process_frame


func test_ramp_records_rows() -> void:
	var s := _scene()
	s.ramp_step_seconds = 0.3
	s.ramp_warmup_seconds = 0.05
	var counts: Array[int] = [5, 10]
	s.start_ramp(counts)
	for i in 120:
		await tree.process_frame
		if not s.ramp_active:
			break
	assert_false(s.ramp_active, "ramp zakończony")
	assert_eq(s.ramp_rows.size(), 2, "wiersz na każdy krok")
	assert_eq(int(s.ramp_rows[1]["npc"]), 10)
	assert_gt(float(s.ramp_rows[0]["frame_ms_avg"]), 0.0)
	s.queue_free()
	await tree.process_frame
