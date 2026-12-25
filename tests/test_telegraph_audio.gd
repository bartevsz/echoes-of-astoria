extends GutTest

## Telegraf: margines zapowiedzi liczony w klatkach fizyki (od startu dźwięku do otwarcia okna trafienia),
## jeden głośny dźwięk na grupę, cisza po przerwaniu i śmierci, magistrala i przyciszanie.

const WEAPONS: Array[StringName] = [&"axe", &"sword_2h", &"sword_1h", &"dagger"]


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _arena() -> Dictionary:
	TelegraphAudio.recent.clear()
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(120.0, 1.0, 120.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.make_current()
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	return {"root": root, "d": director}


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame
	await tree.process_frame


## Przeciwnik bez własnego myślenia: test sam zaczyna ataki (telegraf i kontroler broni działają normalnie).
func _puppet(a: Dictionary, weapon: StringName, x: float = 0.0) -> EnemyCombatant:
	var e := (a["d"] as EnemyDirector).spawn_at(Vector3(x, 0.0, -6.0), 0.0, weapon, 6, 7)
	e.weapon_switching = false
	await _frames(20)
	e.set_physics_process(false)
	e.ai.release_all()
	(e.weapon_controller as MeleeWeaponController).interrupt_attack()
	e.body_animator.cancel_action_clip(true)
	await _frames(20)
	return e


## Wykonuje atak i zwraca {cue, open} w klatkach fizyki (-1 = nie wystąpiło).
func _attack(e: EnemyCombatant, kind: String) -> Dictionary:
	var wc := e.weapon_controller as MeleeWeaponController
	e.stamina.current = e.stamina.max_stamina
	var opened: Array[int] = [-1]
	var on_window := func(active: bool, _i: int) -> void:
		if active and opened[0] < 0:
			opened[0] = Engine.get_physics_frames()
	e.body_animator.hit_window_changed.connect(on_window)
	var count := e.telegraph.cue_count
	var start := Engine.get_physics_frames()
	match kind:
		"light":
			assert_true(wc.try_start_light_attack(), "lekki cios ruszył")
		"heavy":
			if wc.equipped_weapon_id == &"dagger":
				assert_true(wc.try_start_dagger_flurry(), "seria ruszyła")
			else:
				e.ai.press(&"attack_heavy")
				e._heavy_hold = 0.7
				assert_true(wc.try_begin_heavy_charge(), "ładowanie ruszyło")
		_:
			var acfg: Dictionary = EnemyCombatant.bcfg("attacks").get(kind, {})
			var clip := e.body_animator.resolve_behaviour_clip(StringName(kind), wc.equipped_weapon_id)
			assert_true(wc.try_start_behaviour_attack(clip, bool(acfg.get("heavy", false)), 1.0), kind + " ruszył")
	for i in 150:
		await tree.physics_frame
		if e._heavy_hold > 0.0:
			e._heavy_hold -= 1.0 / 60.0
			if e._heavy_hold <= 0.0:
				e.ai.release(&"attack_heavy")
		if opened[0] >= 0:
			break
	e.body_animator.hit_window_changed.disconnect(on_window)
	var cue := int(e.telegraph.last_cue.get("frame", -1)) if e.telegraph.cue_count > count else -1
	var out := {"cue": cue, "open": opened[0], "start": start, "n": e.telegraph.cue_count - count,
		"info": e.telegraph.last_cue.duplicate()}
	await _frames(90)
	wc.interrupt_attack()
	e.body_animator.cancel_action_clip(true)
	await _frames(20)
	return out


func test_data_and_streams() -> void:
	var c := TelegraphAudio.config()
	for k: String in ["light", "heavy"]:
		var r: Array = c["lead_range"][k]
		var v := float(c["lead_sec"][k])
		assert_true(v >= float(r[0]) and v <= float(r[1]), "margines %s w zakresie" % k)
	for key: String in c["sounds"]:
		var s := TelegraphAudio.stream(key)
		assert_not_null(s, key)
		if s is AudioStreamRandomizer:
			assert_almost_eq((s as AudioStreamRandomizer).random_pitch, 1.05, 0.001, "rozrzut wysokości")
			for i in (s as AudioStreamRandomizer).streams_count:
				assert_not_null((s as AudioStreamRandomizer).get_stream(i), key)
	assert_eq(TelegraphAudio.class_of(&"axe"), "thug")
	assert_eq(TelegraphAudio.class_of(&"dagger"), "rogue")
	assert_eq(TelegraphAudio.class_of(&"sword_1h"), "bandit")


func test_lead_per_weapon_and_attack() -> void:
	var a := await _arena()
	var rows: Array[String] = []
	for weapon in WEAPONS:
		var e := await _puppet(a, weapon)
		var kinds: Array[String] = ["light", "heavy"]
		for key: String in EnemyCombatant.bcfg("attacks"):
			var clip := e.body_animator.resolve_behaviour_clip(StringName(key), weapon)
			if not key.begins_with("_") and not clip.is_empty() and not e.body_animator.get_hit_windows(clip).is_empty():
				kinds.append(key)
		for kind in kinds:
			var r := await _attack(e, kind)
			assert_true(r["open"] >= 0, "%s %s: okno trafienia" % [weapon, kind])
			assert_eq(r["n"], 1, "%s %s: jedna zapowiedź na atak" % [weapon, kind])
			if r["open"] < 0 or r["cue"] < 0:
				continue
			var heavy := String(r["info"]["kind"]) == "heavy"
			var want := TelegraphAudio.lead_sec(heavy)
			var lead := float(r["open"] - r["cue"]) / 60.0
			var total := float(r["open"] - r["start"]) / 60.0
			# Zamach krótszy niż margines: dźwięk od pierwszej klatki (ładowanie liczy się do zamachu).
			var short := total < want - 0.034
			rows.append("%-9s %-16s %-6s zapas %.3f s  (cel %.2f, od startu ataku do trafienia %.3f) %s"
				% [weapon, kind, "cięż." if heavy else "lekki", lead, want, total, "ZA KRÓTKI ZAMACH" if short else ""])
			if short:
				assert_gt(lead, total - 0.06, "%s %s: dźwięk od początku krótkiego zamachu" % [weapon, kind])
			else:
				var range_s: Array = TelegraphAudio.config()["lead_range"]["heavy" if heavy else "light"]
				assert_true(lead >= float(range_s[0]) - 0.025 and lead <= float(range_s[1]) + 0.025,
					"%s %s: zapas %.3f s w zakresie %s" % [weapon, kind, lead, str(range_s)])
	print("\n".join(rows))
	print("braki (zamach krótszy niż margines): ", TelegraphAudio.shortfalls)
	await _cleanup(a)


func test_one_loud_cue_per_group() -> void:
	var a := await _arena()
	var first := await _puppet(a, &"axe", -2.0)
	var second := await _puppet(a, &"axe", 2.0)
	var third := await _puppet(a, &"axe", 0.0)
	TelegraphAudio.recent.clear()
	for e: EnemyCombatant in [first, second, third]:
		e.stamina.current = e.stamina.max_stamina
		(e.weapon_controller as MeleeWeaponController).try_start_light_attack()
	await _frames(60)
	var loud := 0
	for e: EnemyCombatant in [first, second, third]:
		assert_eq(e.telegraph.cue_count, 1, "każdy zapowiada")
		loud += 1 if bool(e.telegraph.last_cue["loud"]) else 0
	assert_eq(loud, 1, "jeden głośny na grupę")
	var f := Engine.get_physics_frames()
	TelegraphAudio.recent.clear()
	assert_almost_eq(TelegraphAudio.register(1, Vector3.ZERO, "a", f), 0.0, 0.001)
	assert_lt(TelegraphAudio.register(2, Vector3.ZERO, "a", f + 8), -6.0, "w oknie 150 ms ściszony")
	assert_almost_eq(TelegraphAudio.register(3, Vector3.ZERO, "a", f + 20), 0.0, 0.001, "po oknie znów głośny")
	await _cleanup(a)


func test_silence_after_interrupt_and_death() -> void:
	var a := await _arena()
	var e := await _puppet(a, &"axe")
	var wc := e.weapon_controller as MeleeWeaponController
	for case_name: String in ["przerwanie", "śmierć"]:
		e.ai.press(&"attack_heavy")
		e._heavy_hold = 0.6
		e.stamina.current = e.stamina.max_stamina
		assert_true(wc.try_begin_heavy_charge())
		var count := e.telegraph.cue_count
		for i in 90:
			await tree.physics_frame
			if e._heavy_hold > 0.0:
				e._heavy_hold -= 1.0 / 60.0
				if e._heavy_hold <= 0.0:
					e.ai.release(&"attack_heavy")
			if e.telegraph.cue_count > count:
				break
		await _frames(3)
		assert_true(e.telegraph.is_sounding(), case_name + ": zapowiedź gra")
		if case_name == "przerwanie":
			e._heavy_hold = 0.0
			e.ai.release_all()
			wc.interrupt_attack()
			e.body_animator.cancel_action_clip(true)
		else:
			e.take_hit(1.0e7, 1, true, Vector3.FORWARD)
			assert_true(e.is_dead)
		await _frames(3)
		assert_false(e.telegraph.is_sounding(), case_name + ": cisza")
		e._heavy_hold = 0.0
		e.ai.release_all()
		await _frames(30)
		assert_eq(e.telegraph.cue_count, count + 1, case_name + ": brak kolejnych")
		assert_false(e.telegraph.is_sounding(), case_name + ": nadal cisza")
	await _cleanup(a)


## Atak specjalny: zapowiedź rusza już w przygotowaniu, więc ma pełny margines ciężkiego.
func test_special_attack_is_announced_during_windup() -> void:
	var a := await _arena()
	for weapon in WEAPONS:
		var e := await _puppet(a, weapon)
		var wc := e.weapon_controller as MeleeWeaponController
		var opened: Array[int] = [-1]
		e.body_animator.hit_window_changed.connect(func(active: bool, _i: int) -> void:
			if active and opened[0] < 0:
				opened[0] = Engine.get_physics_frames())
		e.stamina.current = e.stamina.max_stamina
		e.brain = EnemyCombatant.Brain.CHASE
		e.tactic = EnemyCombatant.Tactic.WINDUP_SPECIAL
		e._tactic_t = 1.1
		for i in 180:
			await tree.physics_frame
			if e.tactic == EnemyCombatant.Tactic.WINDUP_SPECIAL:
				e._tactic_t -= 1.0 / 60.0
				if e._tactic_t <= 0.0:
					e._start_special_attack(wc, &"attack_special")
					e.tactic = EnemyCombatant.Tactic.PRESS
			if opened[0] >= 0:
				break
		var lead := float(opened[0] - int(e.telegraph.last_cue.get("frame", opened[0]))) / 60.0
		print("%-9s attack_special po przygotowaniu: zapas %.3f s" % [weapon, lead])
		assert_eq(e.telegraph.cue_count, 1, "%s: jedna zapowiedź" % weapon)
		assert_true(lead >= 1.1, "%s: ostrzeżenie od początku przygotowania, zapas %.3f s" % [weapon, lead])
		e.global_position.x += 50.0
	await _cleanup(a)


## Ładowanie przerwane: ostrzeżenie (zabrzmiało na jego początku) milknie od razu. Ładowanie zbyt krótkie,
## żeby wyszedł cios: bez ostrzeżenia.
func test_no_cue_for_cancelled_charge() -> void:
	var a := await _arena()
	var e := await _puppet(a, &"sword_1h")
	var wc := e.weapon_controller as MeleeWeaponController
	e.ai.press(&"attack_heavy")
	e._heavy_hold = 0.9
	e.stamina.current = e.stamina.max_stamina
	assert_true(wc.try_begin_heavy_charge())
	await _frames(10)
	wc.interrupt_attack()
	e._heavy_hold = 0.0
	e.ai.release_all()
	await _frames(3)
	assert_eq(e.telegraph.cue_count, 1, "ostrzeżenie na początku ładowania")
	assert_false(e.telegraph.is_sounding(), "przerwane: cisza")
	await _frames(60)
	assert_eq(e.telegraph.cue_count, 1)
	e.stamina.current = e.stamina.max_stamina
	e.ai.press(&"attack_heavy")
	e._heavy_hold = 0.2
	assert_true(wc.try_begin_heavy_charge())
	await _frames(10)
	e.ai.release_all()
	e._heavy_hold = 0.0
	await _frames(30)
	assert_eq(e.telegraph.cue_count, 1, "za krótkie ładowanie: bez ostrzeżenia")
	wc.interrupt_attack()
	await _cleanup(a)


func test_bus_and_ducking() -> void:
	TelegraphAudio.ensure_buses()
	var bus := AudioServer.get_bus_index(&"Telegraf")
	assert_true(bus >= 0, "magistrala telegraf")
	for n: StringName in [&"Muzyka", &"Otoczenie"]:
		var i := AudioServer.get_bus_index(n)
		assert_true(i >= 0, str(n))
		var c := AudioServer.get_bus_effect(i, 0) as AudioEffectCompressor
		assert_not_null(c, "kompresor " + str(n))
		assert_eq(c.sidechain, &"Telegraf", "przyciszany przez telegraf")
	var layout := load("res://default_bus_layout.tres") as AudioBusLayout
	assert_not_null(layout)
	var a := await _arena()
	var e := await _puppet(a, &"dagger")
	for n: String in ["TelegrafCue", "TelegrafGlos", "TelegrafPetla", "TelegrafKroki"]:
		assert_eq((e.get_node(n) as AudioStreamPlayer3D).bus, &"Telegraf", n)
	await _cleanup(a)


func test_warning_shout_and_step_profiles() -> void:
	var a := await _arena()
	var e := await _puppet(a, &"axe")
	e.telegraph.warn()
	await _frames(3)
	assert_true((e.get_node("TelegrafGlos") as AudioStreamPlayer3D).playing, "okrzyk")
	var thug := AudioStreamPlayer3D.new()
	var rogue := AudioStreamPlayer3D.new()
	thug.set_meta(&"step_profile", TelegraphAudio.class_cfg(&"axe")["step"])
	rogue.set_meta(&"step_profile", TelegraphAudio.class_cfg(&"dagger")["step"])
	(a["root"] as Node).add_child(thug)
	(a["root"] as Node).add_child(rogue)
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var t := WorldSFX.play_3d_footstep(thug, Vector3.ZERO, &"run", [] as Array[int], rng)
	rng.seed = 5
	var r := WorldSFX.play_3d_footstep(rogue, Vector3.ZERO, &"run", [] as Array[int], rng)
	assert_gt(float(t["volume_db"]), float(r["volume_db"]) + 5.0, "Zbir głośniejszy")
	assert_lt(thug.pitch_scale, rogue.pitch_scale, "Zbir niżej")
	await _cleanup(a)


func test_crossbow_draw_click_and_whoosh() -> void:
	var a := await _arena()
	var e := await _puppet(a, &"crossbow")
	var wc := e.weapon_controller as MeleeWeaponController
	var loop := e.get_node("TelegrafPetla") as AudioStreamPlayer3D
	wc.set_bolt_state(false)
	assert_true(wc.start_reload(), "przeładowanie")
	await _frames(10)
	assert_true(loop.playing, "pętla naciągania")
	var p0 := loop.pitch_scale
	var v0 := loop.volume_db
	await _frames(60)
	assert_gt(loop.pitch_scale, p0 + 0.05, "ton rośnie")
	assert_gt(loop.volume_db, v0 + 1.0, "głośność rośnie")
	for i in 240:
		if wc.bolt_loaded:
			break
		await tree.physics_frame
	await _frames(3)
	assert_false(loop.playing, "koniec pętli")
	assert_eq((e.get_node("TelegrafCue") as AudioStreamPlayer3D).stream, TelegraphAudio.stream("click"), "klik")
	var sys := BoltProjectiles.get_or_create(e)
	var b := sys.spawn_bolt(Vector3(0, 1.5, -6), Vector3(0, 0, 60), wc, e, 1, 3.5, 1.0, wc._right_weapon_node)
	var whoosh := b.node.get_node("Whoosh") as AudioStreamPlayer3D
	assert_true(whoosh.playing, "świst od wystrzału")
	assert_eq(whoosh.doppler_tracking, AudioStreamPlayer3D.DOPPLER_TRACKING_PHYSICS_STEP, "Doppler")
	sys.play_sound_at(&"shot", Vector3.ZERO)
	assert_eq(sys._audio[(sys._audio_idx - 1) % sys._audio.size()].bus, &"Telegraf", "trzask cięciwy")
	await _frames(240)
	assert_false(whoosh.playing, "cisza po locie")
	await _cleanup(a)


func test_indicator_and_blind_test() -> void:
	var ind := ThreatIndicator.new()
	tree.root.add_child(ind)
	await tree.process_frame
	assert_false(ind.enabled, "domyślnie wyłączony")
	assert_almost_eq(ThreatIndicator.relative_angle(Transform3D.IDENTITY, Vector3(5, 0, 0)), PI * 0.5, 0.01, "w prawo")
	assert_almost_eq(ThreatIndicator.relative_angle(Transform3D.IDENTITY, Vector3(0, 0, -5)), 0.0, 0.01, "przed")
	ind.queue_free()
	var scene := (load("res://scenes/tools/telegraf_test.tscn") as PackedScene).instantiate()
	tree.root.add_child(scene)
	await tree.process_frame
	for i in 20:
		scene.answer((KEY_1 + scene.who) as Key)
		scene.answer(scene.WHERE[scene.where][2])
	assert_eq(scene.score_who, 20)
	assert_eq(scene.score_where, 20)
	scene.queue_free()
	await tree.process_frame


## Chwila, od której nagranie słychać (-20 dB od własnego szczytu): czytane z pliku .wav (PCM 16 bit).
static func _onset(file: String) -> float:
	var b := FileAccess.get_file_as_bytes(TelegraphAudio.SOUND_DIR + file + ".wav")
	var at := 12
	var rate := 44100
	var channels := 1
	while at + 8 <= b.size():
		var id := b.slice(at, at + 4).get_string_from_ascii()
		var size := b.decode_u32(at + 4)
		if id == "fmt ":
			channels = b.decode_u16(at + 10)
			rate = b.decode_u32(at + 12)
		elif id == "data":
			var peak := 1
			for i in range(at + 8, mini(at + 8 + size, b.size()) - 1, 2):
				peak = maxi(peak, absi(b.decode_s16(i)))
			for i in range(at + 8, mini(at + 8 + size, b.size()) - 1, 2):
				if absi(b.decode_s16(i)) * 10 > peak:
					return float((i - at - 8) / (2 * channels)) / float(rate)
		at += 8 + size + (size & 1)
	return 1.0e9


## Najgorszy wariant klucza dźwięku (losowany), po zmianie wysokości.
static func _key_onset(key: String, pitch: float) -> float:
	var worst := 0.0
	for f: String in (TelegraphAudio.config()["sounds"] as Dictionary).get(key, []):
		worst = maxf(worst, _onset(f))
	return worst / pitch


## D1: przed oknem trafienia każdego ciężkiego ciosu słychać ostrzeżenie co najmniej lead_sec.heavy wcześniej
## (od słyszalnego początku nagrania, z opóźnieniem wyjścia dźwięku). Najkrótsze możliwe ładowanie AI.
func test_heavy_warning_is_audible_well_before_the_hit() -> void:
	var a := await _arena()
	var latency := float(ProjectSettings.get_setting("audio/driver/output_latency", 15)) / 1000.0
	var rows: Array[String] = []
	for weapon in WEAPONS:
		var e := await _puppet(a, weapon)
		var wc := e.weapon_controller as MeleeWeaponController
		var kinds: Array[String] = ["heavy"]
		for key: String in ["attack_jump", "attack_charge", "attack_slam", "attack_special", "attack_finisher"]:
			var clip := e.body_animator.resolve_behaviour_clip(StringName(key), weapon)
			if not clip.is_empty() and not e.body_animator.get_hit_windows(clip).is_empty():
				kinds.append(key)
		for kind in kinds:
			var opened: Array[int] = [-1]
			var on_window := func(active: bool, _i: int) -> void:
				if active and opened[0] < 0:
					opened[0] = Engine.get_physics_frames()
			e.body_animator.hit_window_changed.connect(on_window)
			e.stamina.current = e.stamina.max_stamina
			var count := e.telegraph.cue_count
			var cue := -1
			var onset := 0.0
			if kind == "heavy" and weapon != &"dagger":
				e.ai.press(&"attack_heavy")
				e._heavy_hold = MeleeWeaponController.MIN_HEAVY_CHARGE_SEC + 0.05
				assert_true(wc.try_begin_heavy_charge(), "ładowanie ruszyło")
			elif kind == "heavy":
				assert_true(wc.try_start_dagger_flurry(), "seria ruszyła")
			else:
				var acfg: Dictionary = EnemyCombatant.bcfg("attacks").get(kind, {})
				var clip := e.body_animator.resolve_behaviour_clip(StringName(kind), weapon)
				assert_true(wc.try_start_behaviour_attack(clip, bool(acfg.get("heavy", false)), 1.0), kind + " ruszył")
			for i in 200:
				await tree.physics_frame
				if e._heavy_hold > 0.0:
					e._heavy_hold -= 1.0 / 60.0
					if e._heavy_hold <= 0.0:
						e.ai.release(&"attack_heavy")
				if cue < 0 and e.telegraph.cue_count > count:
					var info := e.telegraph.last_cue
					cue = int(info["frame"])
					var pitch := float(TelegraphAudio.class_cfg(weapon).get("pitch", 1.0))
					onset = _key_onset(String(info["key"]), pitch)
					if not String(info["voice"]).is_empty():
						onset = minf(onset, _key_onset(String(info["voice"]), pitch))
				if opened[0] >= 0:
					break
			e.body_animator.hit_window_changed.disconnect(on_window)
			assert_true(cue >= 0 and opened[0] >= 0, "%s %s: zapowiedź i okno" % [weapon, kind])
			var lead := float(opened[0] - cue) / 60.0 - onset - latency
			rows.append("D1 %-9s %-16s słyszalnie %.2f s przed trafieniem (start dźwięku %.2f, cisza nagrania %.2f)"
				% [weapon, kind, lead, float(opened[0] - cue) / 60.0, onset])
			assert_true(lead >= TelegraphAudio.lead_sec(true) - 0.02, "%s %s: ostrzeżenie %.2f s" % [weapon, kind, lead])
			await _frames(90)
			e._heavy_hold = 0.0
			e.ai.release_all()
			wc.interrupt_attack()
			e.body_animator.cancel_action_clip(true)
			await _frames(30)
	print("\n".join(rows))
	await _cleanup(a)


## Szarża: ostrzeżenie na początku przygotowania (przed biegiem), zaniechana szarża ucina dźwięk.
func test_charge_is_warned_at_windup_start_and_abort_silences() -> void:
	var a := await _arena()
	var e := await _puppet(a, &"axe")
	e.brain = EnemyCombatant.Brain.CHASE
	e.tactic = EnemyCombatant.Tactic.WINDUP_CHARGE
	await _frames(2)
	assert_eq(e.telegraph.cue_count, 1, "ostrzeżenie od razu")
	assert_eq(String(e.telegraph.last_cue["key"]), "warn_heavy")
	assert_true(e.telegraph.is_sounding(), "gra")
	e.tactic = EnemyCombatant.Tactic.CHARGE_RUN
	await _frames(3)
	assert_eq(e.telegraph.cue_count, 1, "bieg nie powtarza ostrzeżenia")
	e.tactic = EnemyCombatant.Tactic.APPROACH
	await _frames(3)
	assert_false(e.telegraph.is_sounding(), "zaniechana szarża: cisza")
	await _cleanup(a)
