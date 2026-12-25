extends GutTest

## Testy Fazy 2 oraz zasobów Przed Fazą 2 (Z2.1, Z2.2, Z2.3, Z2.5):
## - modele broni .glb, punkty chwytu i orientacja ostrza topora do przodu,
## - klipy animacji w character_rig_clips.glb oraz kości dłoni RightHand / LeftHand (po retargetingu),
## - stamina: okna 3 s i 5 s, reset odliczania każdą akcją, skok przy 0 staminy, zwrot staminy < 0.45 s,
## - unik (i-frames w pierwszej 1/3) vs przewrót (brak i-frames), Alt+A -> Alt+D = dwa uniki (O11),
## - kamera FPP z kolizją ze ścianą i dłonie w kadrze.


func test_weapon_models_grips_and_axe_forward_blade() -> void:
	var specs := {
		"res://assets/models/dagger.glb": ["GripRight", "BladeBase", "BladeTip"],
		"res://assets/models/sword_1h.glb": ["GripRight", "BladeBase", "BladeTip"],
		"res://assets/models/sword_2h.glb": ["GripRight", "GripLeft", "BladeBase", "BladeTip"],
		"res://assets/models/axe.glb": ["GripRight", "GripLeft", "BladeBase", "BladeTip"],
	}
	for path: String in specs:
		assert_true(ResourceLoader.exists(path), "istnieje model %s" % path)
		var packed := load(path) as PackedScene
		assert_not_null(packed, "załadowano PackedScene %s" % path)
		if packed == null:
			continue
		var inst := packed.instantiate() as Node3D
		var needed: Array = specs[path]
		for marker_name: String in needed:
			var found := inst.find_child(marker_name, true, false) as Node3D
			assert_not_null(found, "%s zawiera punkt %s" % [path, marker_name])

		if path.ends_with("axe.glb"):
			var grip_r := inst.find_child("GripRight", true, false) as Node3D
			var blade_tip := inst.find_child("BladeTip", true, false) as Node3D
			if grip_r != null and blade_tip != null:
				# W glTF (+Y w górę, -Z do przodu) krawędź ostrza topora jest wysunięta w -Z względem drzewca.
				assert_lt(blade_tip.position.z, grip_r.position.z - 0.1, "ostrze topora skierowane do przodu (-Z)")
		inst.free()


func test_stamina_timers_with_action_resets_z2_5() -> void:
	# 22.12 (decyzja użytkownika): maksimum 200, niższe koszty, szybsza regeneracja, bez sprintu.
	var stam := StaminaSystem.new()
	var mx := StaminaSystem.MAX_STAMINA
	var dn := StaminaSystem.REGEN_DELAY_NORMAL
	var dd := StaminaSystem.REGEN_DELAY_DEPLETED
	var rg := StaminaSystem.REGEN_PER_SEC
	assert_almost_eq(mx, 100.0, 1e-5, "baza 100 staminy na poziomie 1")
	assert_almost_eq(stam.current, mx, 1e-5, "start z pełną staminą")
	assert_lt(StaminaSystem.COST_LIGHT_ATTACK, 12.0, "lekki cios tańszy niż 12")
	assert_lt(StaminaSystem.COST_HEAVY_CHARGE_PER_SEC, 25.0, "ładowanie ciężkiego tańsze niż 25/s")
	assert_lt(StaminaSystem.COST_DODGE, 10.0, "unik tańszy niż 10")
	assert_le(mx / rg, 10.0, "pełna regeneracja najwyżej w 10 s")

	# 1) Akcja uruchamia odliczanie; każda akcja resetuje je od nowa.
	assert_true(stam.try_consume(StaminaSystem.COST_LIGHT_ATTACK), "lekki cios")
	var after_hit := mx - StaminaSystem.COST_LIGHT_ATTACK
	assert_almost_eq(stam.current, after_hit, 1e-5, "koszt lekkiego ciosu")
	assert_almost_eq(stam.regen_timer, dn, 1e-5, "odliczanie normalne")
	stam.update(dn * 0.5)
	assert_almost_eq(stam.current, after_hit, 1e-5, "brak regeneracji w trakcie odliczania")
	assert_true(stam.try_consume(StaminaSystem.COST_DODGE), "unik w trakcie odliczania")
	assert_almost_eq(stam.current, after_hit - StaminaSystem.COST_DODGE, 1e-5, "koszt uniku")
	assert_almost_eq(stam.regen_timer, dn, 1e-5, "unik zresetował odliczanie")
	stam.update(dn * 0.5)
	assert_true(stam.begin_heavy_charge(), "start ładowania RMB")
	stam.tick_heavy_charge(0.2)
	stam.commit_heavy_charge()
	assert_almost_eq(stam.regen_timer, dn, 1e-5, "ładowanie RMB resetuje odliczanie")
	assert_false("tick_sprint" in stam, "brak sprintu w systemie staminy")

	# Po odliczaniu rusza regeneracja (najpierw zejście poniżej maksimum o więcej niż 1 s regeneracji).
	assert_true(stam.try_consume(40.0), "duży wydatek staminy")
	var before_regen := stam.current
	stam.update(dn)
	assert_almost_eq(stam.current, before_regen, 1e-5, "na granicy odliczania jeszcze bez przyrostu")
	stam.update(1.0)
	assert_almost_eq(stam.current, before_regen + rg, 1e-4, "regeneracja REGEN_PER_SEC/s")

	# 2) Spadek do zera wymusza dłuższe odliczanie; akcja przy zerze resetuje je.
	assert_true(stam.try_consume(stam.current), "wyczerpanie staminy do 0")
	assert_almost_eq(stam.regen_timer, dd, 1e-5, "po spadku do 0 odliczanie dłuższe")
	stam.update(dd - 0.5)
	assert_almost_eq(stam.current, 0.0, 1e-5, "przed końcem odliczania brak regeneracji")
	assert_true(stam.consume_jump(), "skok przy 0 staminy działa")
	assert_almost_eq(stam.regen_timer, dd, 1e-5, "akcja przy 0 resetuje odliczanie")
	stam.update(dd)
	stam.update(1.5)
	assert_almost_eq(stam.current, rg * 1.5, 1e-4, "po odliczaniu regeneracja 1,5 s")

	# 3) Zwrot staminy przy puszczeniu RMB przed 0.45 s (O3).
	var pre_charge := stam.current
	assert_true(stam.begin_heavy_charge(), "start krótkiego ładowania")
	stam.tick_heavy_charge(0.30)
	assert_lt(stam.current, pre_charge, "stamina pobrana podczas trzymania RMB")
	stam.cancel_heavy_charge_with_refund()
	assert_almost_eq(stam.current, pre_charge, 1e-4, "stamina wraca przy puszczeniu przed 0.45 s (O3)")


func test_dodge_iframes_third_and_alt_a_alt_d_two_dodges_z2_1_z2_3() -> void:
	var loco := LocomotionState.new()
	var stam := StaminaSystem.new()

	# Alt bez kierunku -> unik do tyłu, i-frames tylko przez pierwszą 1/3 czasu (24.12: 0.50 s -> < 0.1667 s, B266).
	var kind1 := loco.try_trigger_evade(Vector2.ZERO, stam)
	assert_eq(kind1, &"dodge", "sam Alt uruchamia unik")
	assert_eq(loco.evade_dir, LocomotionState.EvadeDir.BACKWARD, "sam Alt = unik do tyłu")
	assert_true(loco.is_invulnerable(), "i-frames aktywne na początku uniku (0%)")

	loco.step(0.10, Vector2.ZERO, true, 0.0, false)
	assert_true(loco.is_invulnerable(), "i-frames aktywne w 0.10 s (< 1/3 z 0.50 s)")

	loco.step(0.10, Vector2.ZERO, true, 0.0, false) # 0.20 s = 40% > 1/3
	assert_false(loco.is_invulnerable(), "i-frames wyłączone po pierwszej 1/3 animacji uniku (O18)")

	# Dokończ pierwszy unik.
	loco.step(0.30, Vector2.ZERO, true, 0.0, false)
	assert_eq(loco.state, LocomotionState.State.IDLE, "powrót do IDLE po 0.50 s")

	# O11 / B11: Alt + A (lewo), potem Alt + D (prawo) od lądowania -> dwa uniki.
	var loco2 := LocomotionState.new()
	var stam2 := StaminaSystem.new()
	var d_left := loco2.try_trigger_evade(Vector2(-1.0, 0.0), stam2)
	assert_eq(d_left, &"dodge", "Alt+A = pierwszy unik")
	assert_eq(loco2.evade_dir, LocomotionState.EvadeDir.LEFT, "kierunek w lewo")
	loco2.step(0.38, Vector2.ZERO, true, 0.0, false)
	var d_right := loco2.try_trigger_evade(Vector2(1.0, 0.0), stam2)
	assert_eq(d_right, &"dodge", "Alt+A, potem Alt+D = drugi unik, nie przewrót (O11)")
	assert_eq(loco2.state, LocomotionState.State.DODGE, "stan to DODGE")
	assert_eq(loco2.evade_dir, LocomotionState.EvadeDir.RIGHT, "kierunek drugiego uniku w prawo")
	assert_eq(loco2.dodge_executions, 2, "wykonano 2 uniki")

	# 23.12: przewrotu nie ma. Drugi Alt w TYM SAMYM kierunku to kolejny unik, ale dopiero od lądowania poprzedniego (24.12: 72%).
	var loco3 := LocomotionState.new()
	var stam3 := StaminaSystem.new()
	assert_eq(loco3.try_trigger_evade(Vector2(-1.0, 0.0), stam3), &"dodge", "1x Alt+A = unik")
	loco3.step(0.10, Vector2.ZERO, true, 0.0, false)
	assert_eq(loco3.try_trigger_evade(Vector2(-1.0, 0.0), stam3), &"", "zbyt wcześnie na kolejny unik")
	loco3.step(0.28, Vector2.ZERO, true, 0.0, false)
	assert_eq(loco3.try_trigger_evade(Vector2(-1.0, 0.0), stam3), &"dodge", "2x Alt+A przy lądowaniu = drugi unik")
	assert_eq(loco3.state, LocomotionState.State.DODGE, "stan DODGE")
	assert_eq(loco3.dodge_executions, 2)
	assert_true(loco3.is_invulnerable(), "i-frames na początku drugiego uniku")
	assert_almost_eq(stam3.current, StaminaSystem.MAX_STAMINA - 2.5 * StaminaSystem.COST_DODGE, 1e-4, "drugi unik z rzędu kosztuje 1,5× (W1)")
	assert_false("ROLL" in LocomotionState.State, "brak stanu ROLL")


func test_locomotion_states_and_heavy_charge_72_percent_z2_1() -> void:
	var loco := LocomotionState.new()
	var v_idle := loco.step(0.016, Vector2.ZERO, true, 0.0, false)
	assert_eq(loco.state, LocomotionState.State.IDLE, "IDLE")
	assert_almost_eq(v_idle.length(), 0.0, 1e-5, "prędkość 0 w IDLE")
	assert_false("SPRINT" in LocomotionState.State, "brak stanu SPRINT (usunięty 22.12)")

	# Płynne przyspieszenie: pierwsza klatka nie daje pełnej prędkości, po 0,5 s jest pełna.
	var v_first := loco.step(0.016, Vector2(0.0, -1.0), true, 0.0, false)
	assert_eq(loco.state, LocomotionState.State.RUN, "RUN")
	assert_gt(v_first.length(), 0.0, "ruch od pierwszej klatki")
	assert_lt(v_first.length(), LocomotionState.RUN_SPEED * 0.5, "bez skoku prędkości w pierwszej klatce")
	var v_run := Vector3.ZERO
	for _i in 30:
		v_run = loco.step(0.016, Vector2(0.0, -1.0), true, 0.0, false)
	assert_almost_eq(v_run.length(), LocomotionState.RUN_SPEED, 1e-3, "pełna prędkość biegu po 0,5 s")

	# Chód (słabe wychylenie) i płynne hamowanie do chodu.
	var v_walk := Vector3.ZERO
	for _i in 30:
		v_walk = loco.step(0.016, Vector2(0.0, -0.5), true, 0.0, false)
	assert_eq(loco.state, LocomotionState.State.WALK, "WALK")
	assert_almost_eq(v_walk.length(), LocomotionState.WALK_SPEED * 0.5, 1e-3, "chód")

	# Podczas ładowania ciężkiego ataku 72% prędkości chodu (O14).
	var v_charge := Vector3.ZERO
	for _i in 30:
		v_charge = loco.step(0.016, Vector2(0.0, -1.0), true, 0.0, true)
	assert_eq(loco.state, LocomotionState.State.WALK, "ładowanie RMB wymusza WALK")
	assert_almost_eq(v_charge.length(), LocomotionState.WALK_SPEED * 0.72, 1e-3, "72% prędkości chodu (O14)")

	# Zatrzymanie: płynne hamowanie do zera.
	var v_stop := loco.step(0.016, Vector2.ZERO, true, 0.0, false)
	assert_gt(v_stop.length(), 0.0, "hamowanie nie jest natychmiastowe")
	for _i in 20:
		v_stop = loco.step(0.016, Vector2.ZERO, true, 0.0, false)
	assert_almost_eq(v_stop.length(), 0.0, 1e-4, "zatrzymanie po 0,3 s")

	# Skok i spadanie.
	var v_jump := Vector3.ZERO
	for _i in 10:
		v_jump = loco.step(0.016, Vector2(0.0, -1.0), false, 3.0, false)
	assert_eq(loco.state, LocomotionState.State.JUMP, "JUMP gdy w powietrzu z v_y > 0")
	assert_gt(v_jump.length(), 0.0, "kontrola w powietrzu")
	loco.step(0.016, Vector2.ZERO, false, -2.5, false)
	assert_eq(loco.state, LocomotionState.State.FALL, "FALL gdy v_y < 0")


func test_fpp_scene_camera_wall_collision_and_hands_z2_2_z2_3() -> void:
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
		assert_not_null(player.body_animator, "FPPBody obecne")
		assert_not_null(player.body_animator.get_right_hand_socket(), "kość RightHand podpięta")
		assert_not_null(player.body_animator.get_left_hand_socket(), "kość LeftHand podpięta")

		# Sprawdź, że wymagane klipy z Blendera istnieją w AnimationPlayer.
		for clip in ["Dodge_Fwd", "Dodge_Back", "Dodge_Left", "Dodge_Right", "Weapon_Draw", "Weapon_Holster", "Sword_Heavy_Thrust", "Axe_Heavy_Overhead", "Dagger_Heavy_Flurry4", "Parry_Counter"]:
			assert_true(player.body_animator.has_clip(clip), "klip %s dostępny w AnimationPlayer" % clip)

		# Wyciąganie i chowanie broni (Z2.3).
		assert_gt(player.body_animator.play_holster_weapon(), 0.0, "animacja chowania broni działa")
		assert_true(player.body_animator.is_weapon_holstered(), "stan schowanej broni")
		assert_gt(player.body_animator.play_draw_weapon(), 0.0, "animacja wyciągania broni działa")
		assert_false(player.body_animator.is_weapon_holstered(), "stan wyciągniętej broni")

		# Test kolizji kamery FPP ze ścianą NorthWall (z = -8.0, grubość 0.6 -> powierzchnia na z = -7.7).
		player.global_position = Vector3(0.0, 0.05, -7.66)
		player.rotation = Vector3.ZERO
		await tree.physics_frame
		var anchor := player.global_position + Vector3(0.0, 1.48, 0.0)
		var cam_pos := player.fpp_camera.update_wall_collision(anchor, [player.get_rid()])
		assert_gt(player.fpp_camera.last_wall_pushback, 0.01, "kamera odsunięta od ściany przy kontakcie")
		assert_gt(cam_pos.z, -7.70, "obiektyw kamery nie przenika powierzchni ściany (z > -7.70)")

	stage.queue_free()
	await tree.process_frame
