extends GutTest

## Zapowiedź ataku potwora: dźwięk rusza od razu na początku zamachu (D1), przerwany atak i śmierć go wyciszają.

func _monster(kind: StringName) -> ArenaMonster:
	var m := (load(String(ArenaMonster.kind_config(kind)["script"])) as GDScript).new() as ArenaMonster
	m.kind = kind
	m.autonomous = false
	tree.root.add_child(m)
	return m


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func test_cue_starts_with_windup_and_stops_when_interrupted() -> void:
	var lead := TelegraphAudio.lead_sec(true)
	for kind: StringName in ArenaMonster.kinds():
		var m := _monster(kind)
		m.set_physics_process(false)  # sam zegar zapowiedzi, bez ruchu i AI
		await _frames(2)
		var t := m.get_node("MonsterTelegraph") as MonsterTelegraph
		assert_not_null(t, "%s: węzeł zapowiedzi" % kind)
		m.attack_key = &"proba"
		m.attack_telegraph.emit(&"proba", lead + 0.4)
		var start := Engine.get_physics_frames()
		while t.cue_count == 0 and Engine.get_physics_frames() - start < 90:
			await tree.physics_frame
		var waited := float(Engine.get_physics_frames() - start) / Engine.physics_ticks_per_second
		assert_lt(waited, 0.06, "%s: dźwięk %.2f s po starcie zamachu" % [kind, waited])
		assert_true(t.is_playing(), "%s: gra" % kind)
		assert_eq((m.get_node("TelegrafPotwora") as AudioStreamPlayer3D).bus, TelegraphAudio.BUS)
		m.attack_key = &""
		await _frames(3)
		assert_false(t.is_playing(), "%s: przerwany atak milknie" % kind)
		# Śmierć przed zapowiedzią: nic nie zagra.
		m.attack_key = &"proba"
		m.attack_telegraph.emit(&"proba", lead + 0.3)
		await _frames(3)
		m.is_dead = true
		await _frames(3)
		assert_false(t.is_playing(), "%s: śmierć ucina zapowiedź" % kind)
		m.queue_free()
	await tree.process_frame


func test_group_only_first_is_loud() -> void:
	TelegraphAudio.recent.clear()
	var a := _monster(&"ghul")
	var b := _monster(&"ghul")
	await _frames(2)
	for m: ArenaMonster in [a, b]:
		m.set_physics_process(false)
		m.attack_key = &"proba"
		m.attack_telegraph.emit(&"proba", TelegraphAudio.lead_sec(true))
	await _frames(4)
	var loud := 0
	for m: ArenaMonster in [a, b]:
		if (m.get_node("TelegrafPotwora") as AudioStreamPlayer3D).volume_db > -1.0:
			loud += 1
	assert_eq(loud, 1, "jeden głośny warkot z grupy")
	a.queue_free()
	b.queue_free()
	await tree.process_frame


## Każdy atak potwora z uderzeniem daje od startu do trafienia co najmniej lead_sec.heavy.
func test_every_monster_attack_is_announced_long_enough() -> void:
	var lead := TelegraphAudio.lead_sec(true)
	var rows: Array[String] = []
	for kind: StringName in ArenaMonster.kinds():
		var m := _monster(kind)
		m.set_physics_process(false)
		await _frames(2)
		for key: String in (ArenaMonster.kind_config(kind).get("attacks", {}) as Dictionary):
			var tth: float = m._time_to_hit(StringName(key))
			if tth < 0.0:
				continue
			rows.append("D1 %s %s %.2f s" % [kind, key, tth])
			assert_true(tth >= lead + 0.05, "%s %s: %.2f s" % [kind, key, tth])
		m.queue_free()
	assert_true(float((ArenaMonster.kind_config(&"topielec")["attacks"]["submerge"] as Dictionary)["telegraph"]) >= lead + 0.05, "zasadzka")
	print("\n".join(rows))
	await tree.process_frame
