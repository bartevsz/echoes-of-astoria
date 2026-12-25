extends GutTest

## Rozmowy: wizemy z polskiego tekstu, zamykanie ust, przywracanie postaci po rozmowie, ręce poza tułowiem,
## nietknięte nogi i komplet danych wykonania dla każdej kwestii zadania.

const QUEST := "res://data/quests/syn_garbatej.json"
const PERF := "res://data/dialogue/performance_syn_garbatej.json"
const WHO := {"garbata": "jagna", "aleksandr": "jarek"}


func _vis(text: String) -> Array:
	return DialogueVisemes.phonemes(text).map(func(p: Dictionary) -> StringName: return p["v"])


func test_polish_clusters_give_one_viseme() -> void:
	for cluster: String in ["sz", "cz", "rz", "dz", "dź", "dż"]:
		assert_eq(_vis(cluster), [&"SZ"], cluster)
	assert_eq(_vis("ch"), [&"E"], "ch")
	assert_eq(_vis("dzia"), [&"SZ", &"A"], "dzi + samogłoska to dwie głoski")
	assert_eq(_vis("sia"), [&"SZ", &"A"], "i zmiękczające nie jest sylabą")
	assert_eq(_vis("ąę"), [&"A", &"E"], "samogłoski nosowe")
	assert_eq(_vis("mbp"), [&"MBP", &"MBP", &"MBP"])
	assert_eq(_vis("fw"), [&"FV", &"FV"])
	assert_eq(_vis("uóo"), [&"O", &"O", &"O"])
	assert_eq(DialogueVisemes.syllables("Witaj, [i]Avalae![/i]").size(), 6, "znaczniki kursywy nie są czytane")


func test_timeline_follows_text_and_closes() -> void:
	var text := "Dziecko, pomóż mi! Ja biedna kobiecina, nie ma już mojego męża, a teraz bóstwa odbierają mi syna!"
	var line := DialogueVisemes.timeline(text, 45.0)
	var length := DialogueVisemes.duration(line)
	assert_almost_eq(length, text.length() / 45.0, 0.5, "usta trwają tyle co odsłanianie tekstu")
	assert_eq(line[-1]["v"], DialogueVisemes.REST, "koniec z zamkniętymi ustami")
	var vowels := line.filter(func(s: Dictionary) -> bool: return s["v"] in [&"A", &"E", &"O"]).size()
	var rate := vowels / length
	assert_true(rate > 3.0 and rate < 6.5, "tempo sylab %.1f/s" % rate)
	assert_true(line.filter(func(s: Dictionary) -> bool: return s["v"] == DialogueVisemes.REST).size() >= 3, "pauzy na interpunkcji")
	assert_gt(DialogueVisemes.duration(DialogueVisemes.timeline("Witaj", 45.0)), 0.25, "krótka kwestia też ma ruch ust")


func test_every_line_has_entry_with_existing_gestures() -> void:
	var quest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(QUEST))
	var perf: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PERF))
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DialoguePerformer.GESTURES_PATH))
	for talk: String in quest["dialogs"]:
		var entries: Array = quest["dialogs"][talk]
		for i in entries.size():
			var entry: Dictionary = DialoguePerformer.entry_of("syn_garbatej", talk, i)
			assert_false(entry.is_empty(), "wpis %s/%d" % [talk, i])
			var cues: Array = (entry.get("cues", []) as Array).duplicate()
			assert_false(cues.is_empty(), "gest %s/%d" % [talk, i])
			cues.append_array((entry.get("listener", {}) as Dictionary).get("cues", []))
			for cue: Array in cues:
				assert_true(lib["gestures"].has(cue[1]), "gest %s istnieje" % cue[1])
			var prose := DialogueRunner.prose(entries[i]["lines"])
			assert_eq(DialoguePerformer.entry_index(entries, prose), i, "numer kwestii z tekstu")
		assert_eq((perf[talk] as Dictionary).size(), entries.size(), "bez nadmiarowych wpisów " + talk)
	for g: String in lib["gestures"]:
		for key: Dictionary in lib["gestures"][g]["keys"]:
			for side: String in ["L", "R"]:
				if key.has(side):
					assert_true(lib["hands"].has(key[side]), "%s: poza dłoni %s" % [g, key[side]])


func _actor(who: String) -> Node3D:
	if who == "ekbert":
		var a := CharacterAnimator.new()
		a.hide_head_before_camera = false
		tree.root.add_child(a)
		a.anim_player.play(a.resolve_locomotion_clip("idle"))
		a.rig_instance.rotation.y = 0.0
		return a
	var rig := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate() as Node3D
	tree.root.add_child(rig)
	NpcAppearance.dress(rig, WHO[who], 1)
	(rig.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer).play("Idle")
	return rig


func _frames(perf: DialoguePerformer, seconds: float) -> void:
	for i in int(seconds * 30.0):
		perf.advance(1.0 / 30.0)


func test_mouth_closes_after_text_and_after_finish_line() -> void:
	var actor := _actor("garbata")
	await tree.process_frame
	var perf := DialoguePerformer.new()
	tree.root.add_child(perf)
	perf.set_process(false)
	perf.setup(actor, null, "garbata")
	assert_eq(perf.face_nodes().size(), 1, "twarz dialogowa")
	var mesh := perf.face_nodes()[0].mesh as ArrayMesh
	assert_eq(mesh.get_blend_shape_count(), DialogueFaceRig.SHAPES.size())
	assert_eq(String(mesh.surface_get_name(mesh.get_surface_count() - 1)), "usta", "wnętrze ust")
	var mouth := func() -> float:
		var sum := 0.0
		for v in DialoguePerformer.VISEMES:
			sum += perf.weight(v)
		return sum
	perf.say("Mama ma ładne jabłka, a tata patrzy.", 45.0)
	var top := 0.0
	for i in 30:
		perf.advance(1.0 / 30.0)
		top = maxf(top, mouth.call())
	assert_gt(top, 0.5, "usta się ruszają")
	_frames(perf, 2.0)
	assert_lt(mouth.call(), 0.02, "zamknięte po końcu tekstu")
	assert_false(perf.speaking)
	perf.say("Mama ma ładne jabłka, a tata patrzy.", 45.0)
	_frames(perf, 0.2)
	perf.finish_line()
	_frames(perf, 0.35)
	assert_lt(mouth.call(), 0.02, "zamknięte po prawym przycisku")
	perf.end()
	perf.queue_free()
	actor.queue_free()


func test_end_restores_character_exactly() -> void:
	for who: String in ["garbata", "aleksandr", "ekbert"]:
		var actor := _actor(who)
		await tree.process_frame
		await tree.process_frame
		var sk := actor.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var anim := actor.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
		anim.pause()
		var meshes := {}
		for mi: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
			var mats: Array = []
			for s in mi.get_surface_override_material_count():
				mats.append(mi.get_surface_override_material(s))
			meshes[mi] = [mi.mesh, mats]
		var poses: Array[Transform3D] = []
		for i in sk.get_bone_count():
			poses.append(sk.get_bone_pose(i))
		var clip := String(anim.assigned_animation)
		var children := sk.get_child_count()
		var perf := DialoguePerformer.new()
		tree.root.add_child(perf)
		perf.setup(actor, null, who)
		assert_eq(perf.face_nodes().size(), 1, "twarz " + who)
		perf.say("Zaginął pewnie w lesie.", 45.0, DialoguePerformer.entry_of("syn_garbatej", "aleksandr", 3))
		for i in 20:
			await tree.process_frame
		perf.end()
		for mi: MeshInstance3D in meshes:
			assert_true(mi.mesh == meshes[mi][0], "siatka " + who)
			for s in mi.get_surface_override_material_count():
				assert_true(mi.get_surface_override_material(s) == meshes[mi][1][s], "materiał " + who)
		var moved := 0
		for i in sk.get_bone_count():
			if not sk.get_bone_pose(i).is_equal_approx(poses[i]):
				moved += 1
		assert_eq(moved, 0, "kości " + who)
		assert_eq(String(anim.assigned_animation), clip, "klip " + who)
		assert_false(anim.is_playing(), "klip zatrzymany jak przed rozmową " + who)
		assert_eq(sk.get_child_count(), children, "bez dodanych węzłów " + who)
		perf.queue_free()
		actor.queue_free()


## Przód tułowia (z włosami i ozdobami na nim) z siatki w pozie spoczynkowej: komórki 4×4 cm (x, y).
func _torso(actor: Node3D) -> Dictionary:
	var out := {}
	var sk := actor.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	for mi: MeshInstance3D in actor.find_children("*", "MeshInstance3D", true, false):
		if mi.skin == null:
			continue
		var torso := {}
		for i in mi.skin.get_bind_count():
			var n := String(mi.skin.get_bind_name(i))
			if n.is_empty():
				n = sk.get_bone_name(mi.skin.get_bind_bone(i))
			if n in ["Hips", "Spine", "Chest", "UpperChest"]:
				torso[i] = true
		for s in mi.mesh.get_surface_count():
			var a := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = a[Mesh.ARRAY_WEIGHTS]
			@warning_ignore("integer_division")
			var per := bones.size() / verts.size()
			for i in verts.size():
				var share := 0.0
				for k in per:
					if torso.has(bones[i * per + k]):
						share += weights[i * per + k]
				var p := verts[i]
				if share > 0.8 and p.y > 0.98 and p.y < 1.50 and absf(p.x) < 0.13:
					var cell := Vector2i(floori(p.x / 0.04), floori(p.y / 0.04))
					out[cell] = maxf(float(out.get(cell, 0.0)), p.z)
	return out


func test_gestures_keep_hands_out_of_torso_and_feet_still() -> void:
	var lib: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DialoguePerformer.GESTURES_PATH))
	for pair: Array in [["garbata", "g_"], ["aleksandr", "a_"], ["ekbert", "e_"]]:
		var who: String = pair[0]
		var actor := _actor(who)
		await tree.process_frame
		var torso := _torso(actor)
		assert_gt(float(torso.size()), 8.0, "tułów " + who)
		var perf := DialoguePerformer.new()
		tree.root.add_child(perf)
		perf.setup(actor, null, who)
		perf.set_process(false)
		var sk := perf.skeleton
		var anim := actor.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
		anim.pause()
		var seen := {}
		var grab := func() -> void:
			var chest := sk.find_bone("UpperChest")
			var back := sk.get_bone_global_rest(chest) * sk.get_bone_global_pose(chest).affine_inverse()
			for side: String in ["Left", "Right"]:
				for n: String in ["Hand", "IndexIntermediate", "MiddleDistal", "LittleIntermediate", "ThumbDistal"]:
					var i := sk.find_bone(side + n)
					if i >= 0:
						seen[side + n] = back * sk.get_bone_global_pose(i).origin
			seen["feet"] = [sk.get_bone_global_pose(sk.find_bone("LeftFoot")).origin,
					sk.get_bone_global_pose(sk.find_bone("RightFoot")).origin]
		perf.body.modification_processed.connect(grab)
		await tree.process_frame
		await tree.process_frame
		var feet: Array = seen.get("feet", [])
		var gestures: Array = [""]
		for g: String in lib["gestures"]:
			if g.begins_with(pair[1]):
				gestures.append(g)
		for g: String in gestures:
			perf.listen({} if g.is_empty() else {"cues": [[0.0, g]]})
			for k: Dictionary in (lib["gestures"][g]["keys"] if not g.is_empty() else [{"t": 0.0}]):
				perf.listen({} if g.is_empty() else {"cues": [[0.0, g]]})
				perf.advance(float(k["t"]) + 0.05)
				perf.body.snap()
				await tree.process_frame
				await tree.process_frame
				var worst := 0.0
				var where := ""
				for n: String in seen:
					if n == "feet":
						continue
					var p: Vector3 = seen[n]
					var cell := Vector2i(floori(p.x / 0.04), floori(p.y / 0.04))
					if torso.has(cell) and float(torso[cell]) - p.z > worst:
						worst = float(torso[cell]) - p.z
						where = n
				assert_lt(worst, 0.012, "%s %s: %s w tułowiu o %.3f m" % [who, g, where, worst])
				for f in 2:
					assert_lt((seen["feet"][f] as Vector3).distance_to(feet[f]), 0.004, "%s %s: stopa w miejscu" % [who, g])
		perf.end()
		perf.queue_free()
		actor.queue_free()
