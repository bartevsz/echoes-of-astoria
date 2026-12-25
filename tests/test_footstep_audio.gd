extends GutTest

## Testy urozmaiconego, przyciszonego systemu dźwięków kroków dla gracza i NPC-ów (WorldSFX + NpcActor).


func test_multiple_distinct_variants_per_surface() -> void:
	var surfaces: Array[StringName] = [&"grass", &"dirt", &"stone", &"wet"]
	for surf: StringName in surfaces:
		var count := WorldSFX.get_variant_count(surf)
		assert_ge(float(count), 6.0, "podłoże %s ma co najmniej 6 wariantów kroków" % surf)
		var key := StringName("step_" + String(surf))
		var arr: Array = WorldSFX._wavs[key]
		var sizes := {}
		for i in range(arr.size()):
			var w := arr[i] as AudioStreamWAV
			assert_not_null(w, "wariant %d dla %s jest AudioStreamWAV" % [i, surf])
			assert_gt(float(w.data.size()), 1000.0, "wariant %d dla %s ma niepuste próbki PCM" % [i, surf])
			# Sprawdź, że sąsiednie warianty nie są identycznymi kopiami binarnymi.
			if i > 0:
				var prev_w := arr[i - 1] as AudioStreamWAV
				assert_true(w.data != prev_w.data, "wariant %d różni się od %d (%s)" % [i, i - 1, surf])
			sizes[w.data.size()] = true
		assert_ge(float(sizes.size()), 3.0, "warianty dla %s mają zróżnicowane długości" % surf)


func test_random_variant_avoids_rapid_repetition() -> void:
	var sfx := WorldSFX.new()
	tree.root.add_child(sfx)
	await tree.process_frame

	var history: Array[int] = []
	var seen := {}
	for _i in range(40):
		sfx.play_footstep_at(Vector3(0.0, 0.3, 0.0), &"walk")
		var idx := sfx.last_variant_index
		assert_ge(float(idx), 0.0, "wylosowano poprawny indeks wariantu")
		if history.size() >= 1:
			assert_ne(idx, history[history.size() - 1], "brak natychmiastowego powtórzenia tego samego kroku")
		if history.size() >= 2:
			assert_ne(idx, history[history.size() - 2], "brak szybkiego powtórzenia po 1 kroku")
		history.append(idx)
		seen[idx] = true

	assert_ge(float(seen.size()), 5.0, "losowanie wykorzystuje różne warianty (nie tylko 1–2)")
	sfx.queue_free()
	await tree.process_frame


func test_footstep_volumes_are_subtle_and_below_combat_sfx() -> void:
	var sfx := WorldSFX.new()
	tree.root.add_child(sfx)
	await tree.process_frame

	sfx.play_footstep_at(Vector3(0.0, 5.0, 0.0), &"walk")
	var walk_db := sfx.last_volume_db
	assert_le(walk_db, -19.0, "krok chodu gracza jest wyraźnie ściszony (<= -19 dB)")
	assert_lt(walk_db, WorldSFX.SWING_VOLUME_DB - 12.0, "krok chodu jest znacznie cichszy od świstu broni")

	sfx.play_footstep_at(Vector3(0.0, 5.0, 0.0), &"run")
	var run_db := sfx.last_volume_db
	assert_le(run_db, -16.5, "krok biegu gracza jest subtelny (<= -16.5 dB)")

	assert_gt(run_db, walk_db, "bieg jest głośniejszy od spokojnego chodu")
	assert_false("PLAYER_SPRINT_VOLUME_DB" in sfx, "brak głośności sprintu (sprint usunięty 22.12)")

	assert_le(WorldSFX.NPC_WALK_VOLUME_DB, -21.0, "kroki NPC-ów są bardzo delikatne (<= -21 dB)")
	sfx.queue_free()
	await tree.process_frame


func test_npc_synchronized_3d_footsteps_and_distance_culling() -> void:
	var model := load(VillageNpcs.MODEL_PATH) as PackedScene
	assert_not_null(model, "model NPC załadowany")
	var npc := NpcActor.new()
	npc.behavior_weights = [100, 0, 0, 0, 0, 0, 0, 0, 0]  # wyłącznie WANDER
	npc.footsteps_enabled = true
	tree.root.add_child(npc)
	npc.setup(model, 42, 18.0)
	npc.global_position = Vector3(0.0, 5.0, 0.0)

	var variants: Array[int] = []
	npc.footstep_played.connect(func(_surf: StringName, variant: int) -> void:
		variants.append(variant)
	)

	# Symuluj ~3.0 s chodu przy słuchaczu 3 m obok NPC (deterministyczne przesuwanie animacji).
	var near_listener := Vector3(3.0, 5.0, 0.0)
	for _i in range(60):
		npc.anim.advance(0.05)
		npc.tick(0.05, near_listener)

	assert_ge(float(npc.footstep_count), 3.0, "idący NPC emituje kroki zsynchronizowane z animacją")
	assert_le(npc.last_footstep_volume_db, -18.0, "krok 3D NPC-a jest cichy i subtelny")
	for i in range(1, variants.size()):
		assert_ne(variants[i], variants[i - 1], "NPC nie powtarza tego samego wariantu krok po kroku")

	# Daleki słuchacz (> NPC_MAX_DISTANCE): brak zbędnych dźwięków.
	var before_far := npc.footstep_count
	var far_listener := Vector3(60.0, 5.0, 0.0)
	for _i in range(40):
		npc.anim.advance(0.05)
		npc.tick(0.05, far_listener)
	assert_eq(npc.footstep_count, before_far, "daleki NPC nie generuje dźwięków kroków")

	# Zatrzymanie (TALK): brak kroków nawet blisko słuchacza.
	npc.behavior = NpcActor.Behavior.TALK
	npc._time_left = 10.0
	npc._loop_pool = NpcActor.LOOP_CLIPS[NpcActor.Behavior.TALK]
	var before_idle := npc.footstep_count
	for _i in range(30):
		npc.anim.advance(0.05)
		npc.tick(0.05, near_listener)
	assert_eq(npc.footstep_count, before_idle, "stojący NPC nie odtwarza kroków")

	npc.queue_free()
	await tree.process_frame
