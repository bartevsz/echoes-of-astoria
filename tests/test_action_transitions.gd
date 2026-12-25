extends GutTest

## Płynne przejścia między akcjami (TransitionSmoother): ciągłość dłoni i broni, niezmienione okna trafień,
## priorytety przerywania i zmiana broni. Scenariusze (komórki macierzy przejść): tests/transition_probe.gd.

const Probe := preload("res://tests/transition_probe.gd")
const MELEE: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe"]
## Największy dozwolony krok dłoni w klatce 1/60 s. Unoszenie bloku w ≤ 0,12 s to do ok. 60 cm drogi lewej dłoni
## (ok. 17 cm w klatce), ciosy sztyletu są jeszcze szybsze.
const MAX_STEP: float = 0.22
## Sztylet: pusta / druga ręka ma ok. 45 cm do przebycia przed oknem trafienia otwieranym po ok. 0,08 s.
const MAX_STEP_DAGGER: float = 0.30
const CONTINUITY: Array[String] = [
	"idle>light", "light>light(combo)", "light>heavy_charge", "idle>charge>heavy>idle", "block>light", "light>block",
	"idle>block>idle", "block>perfect>block", "block>guard_break>idle", "block>exhausted>idle", "light>dodge",
	"dodge>light", "dodge>block", "jump>light", "idle>weapon_switch", "block>weapon_switch", "hit>block", "light>death",
]


func _probe() -> RefCounted:
	TransitionSmoother.enabled = true
	var pr = Probe.new()
	await pr.build(tree)
	return pr


func _check_scenario(pr: RefCounted, weapon: StringName, name: String) -> void:
	var s: Array[Dictionary] = await pr.run_scenario(weapon, name)
	var tag := "%s %s" % [weapon, name]
	var step: float = Probe.max_hand_step(s)
	assert_lt(step, MAX_STEP_DAGGER if weapon == &"dagger" else MAX_STEP, tag + ": krok dłoni")
	var sp: Array[String] = Probe.spikes(s)
	assert_true(sp.is_empty(), "%s: skoki %s" % [tag, ", ".join(sp)])


func test_continuity_sword_and_dagger() -> void:
	var pr = await _probe()
	for w in [&"sword_1h", &"dagger"]:
		for name in CONTINUITY:
			await _check_scenario(pr, w, name)
	await pr.free_scene()


func test_continuity_two_handed() -> void:
	var pr = await _probe()
	for w in [&"sword_2h", &"axe"]:
		for name in CONTINUITY:
			await _check_scenario(pr, w, name)
	await pr.free_scene()


func test_continuity_crossbow() -> void:
	var pr = await _probe()
	for name in pr.scenarios(&"crossbow"):
		if name != "idle>death":
			await _check_scenario(pr, &"crossbow", name)
	await pr.free_scene()


## Okna trafień otwierają się w tej samej chwili co bez wygładzania, a w oknie pozą rządzi już sam klip.
func test_hit_window_timing_unchanged() -> void:
	var pr = await _probe()
	for w in MELEE:
		for name in ["idle>light", "block>light", "idle>charge>heavy>idle"]:
			var first: Array[int] = []
			var count: Array[int] = []
			for on in [false, true]:
				TransitionSmoother.enabled = on
				await pr.ready_weapon(w)
				pr.p.body_animator.set_rng_seed(7)
				var sc: Array = pr.scenarios(w)[name]
				var s: Array[Dictionary] = await pr.record(int(sc[1]), sc[2])
				var f := -1
				var c := 0
				for i in s.size():
					if s[i]["window"]:
						c += 1
						if f < 0:
							f = i
				first.append(f)
				count.append(c)
			var tag := "%s %s" % [w, name]
			assert_ge(float(first[1]), 0.0, tag + ": okno trafienia jest")
			assert_le(absf(float(first[1] - first[0])), 2.0, "%s: otwarcie okna %d / %d" % [tag, first[0], first[1]])
			assert_le(absf(float(count[1] - count[0])), 3.0, "%s: długość okna %d / %d" % [tag, count[0], count[1]])
	TransitionSmoother.enabled = true
	await pr.free_scene()


func test_smoothing_ends_before_hit_window_and_keeps_costs() -> void:
	var pr = await _probe()
	for w in MELEE:
		await pr.ready_weapon(w)
		var st0: float = pr.p.stamina.current
		assert_true(pr.wc.try_start_light_attack(), "%s: cios" % w)
		assert_almost_eq(st0 - pr.p.stamina.current, 3.0 if w == &"dagger" else 7.0, 1e-3, "%s: koszt ciosu (sztylet tańszy, W5)" % w)
		var seen := false
		for i in 60:
			await pr.wait(1)
			if pr.wc.hitbox_active:
				seen = true
				assert_false(pr.p.body_animator.smoother.is_blending(), "%s: w oknie trafienia bez mieszania" % w)
				break
		assert_true(seen, "%s: okno" % w)
	await pr.free_scene()


func test_per_weapon_parameters_heavier_is_slower() -> void:
	for key in ["attack", "chain", "recover", "block_out", "switch"]:
		assert_lt(TransitionSmoother.cfg_value(&"dagger", key), TransitionSmoother.cfg_value(&"sword_1h", key), "sztylet ostrzejszy: " + key)
		assert_lt(TransitionSmoother.cfg_value(&"sword_1h", key), TransitionSmoother.cfg_value(&"sword_2h", key), "2H cięższy: " + key)
		assert_le(TransitionSmoother.cfg_value(&"sword_2h", key), TransitionSmoother.cfg_value(&"axe", key), "topór najcięższy: " + key)
	for w in MELEE:
		assert_le(TransitionSmoother.cfg_value(w, "block_in"), 0.12, "%s: blok responsywny" % w)


func test_weapon_switch_swaps_model_mid_dip_and_attack_finishes_it() -> void:
	var pr = await _probe()
	await pr.ready_weapon(&"sword_1h")
	var old: Node3D = pr.wc._right_weapon_node
	pr.wc.equip_weapon(&"axe", true)
	assert_eq(pr.wc.equipped_weapon_id, &"axe", "logika zmienia broń od razu")
	await pr.wait(2)
	assert_true(is_instance_valid(old) and old.visible, "stara broń widoczna na początku dołka")
	assert_false(pr.wc._right_weapon_node.visible)
	await pr.wait(30)
	assert_false(is_instance_valid(old), "stara broń usunięta")
	assert_true(pr.wc._right_weapon_node.visible, "nowa broń widoczna")
	pr.wc.equip_weapon(&"sword_2h", true)
	await pr.wait(2)
	pr.wc.try_start_light_attack()
	assert_true(pr.wc._right_weapon_node.visible, "cios w trakcie zmiany: nowa broń od razu")
	await pr.free_scene()


func test_interrupt_priorities() -> void:
	var pr = await _probe()
	await pr.ready_weapon(&"sword_1h")
	var a: CharacterAnimator = pr.p.body_animator
	# Unik przerywa cios (P_EVADE po anulowaniu), przejście zaczyna się od widocznej pozy.
	pr.wc.try_start_light_attack()
	await pr.wait(6)
	pr.pin.tap(&"dodge")
	await pr.wait(3)
	assert_eq(a.current_priority, CharacterAnimator.P_EVADE, "unik przerywa cios")
	assert_false(pr.wc.is_swinging())
	await pr.wait(40)
	# Reakcja (P_HIT) zdejmuje gardę i nie da się jej przerwać ciosem.
	pr.pin.press(&"blok")
	await pr.wait(10)
	assert_true(pr.wc.is_blocking())
	a.play_reaction(&"hit_heavy", &"sword_1h")
	await pr.wait(3)
	assert_false(pr.wc.is_blocking(), "trafienie ma pierwszeństwo przed blokiem")
	assert_false(pr.wc.can_block())
	assert_eq(a.current_priority, CharacterAnimator.P_HIT)
	assert_eq(a.play_action_clip("Sword_Idle", 1.0, false, CharacterAnimator.P_ATTACK), 0.0, "cios nie przerywa reakcji")
	# Śmierć przerywa wszystko; ożywienie nie miesza z pozy śmierci.
	assert_gt(a.play_reaction(&"death"), 0.0)
	assert_eq(a.current_priority, CharacterAnimator.P_DEATH)
	pr.p.revive()
	assert_false(a.smoother.is_blending(), "po ożywieniu bez przejścia")
	await pr.free_scene()


## Przeciwnik AI (ten sam szkielet): wejście w cios i w blok bez skoków.
func test_enemy_transitions_are_continuous() -> void:
	var pr = await _probe()
	var d := EnemyDirector.new()
	d.height_fn = func(_x: float, _z: float) -> float: return 0.0
	pr.root.add_child(d)
	await tree.process_frame
	d.build(null, pr.p)
	d._pressure_tick = 1e9
	for w in MELEE:
		var e := d.spawn_at(Vector3(6.0, 0.05, -6.0), PI, w, 7, 3)
		e.weapon_switching = false
		await pr.wait(10)
		e.set_physics_process(false)
		var wc := e.weapon_controller as MeleeWeaponController
		wc.set_physics_process(false)
		wc.equip_weapon(w)
		e.body_animator.cancel_action_clip(true)
		await pr.wait(50)
		var prev := Vector3.INF
		var worst := 0.0
		for i in 70:
			if i == 5:
				wc._begin_block()
			if i == 30:
				wc.end_block()
			if i == 45:
				wc.try_start_light_attack()
			await tree.physics_frame
			await tree.process_frame
			var here: Vector3 = e.global_transform.affine_inverse() * e.body_animator.right_hand_socket.global_position
			if prev.is_finite() and not wc.hitbox_active:
				worst = maxf(worst, here.distance_to(prev) / 60.0 / maxf(tree.root.get_process_delta_time(), 1.0 / 60.0))
			prev = here
		assert_lt(worst, MAX_STEP_DAGGER if w == &"dagger" else MAX_STEP, "%s (przeciwnik): krok dłoni" % w)
		assert_gt(float(e.body_animator.smoother.request_count), 0.0, "%s: wygładzanie działa na przeciwniku" % w)
		d.active.erase(e)  # reżyser nie może trzymać zwolnionego węzła (engaged_count co klatkę)
		e.queue_free()
		await tree.process_frame
	await pr.free_scene()
