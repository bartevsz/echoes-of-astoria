extends GutTest

## G1: ręce i broń oglądane z zewnątrz nie wchodzą w tułów (pomiar: tests/arm_clearance.gd, strój z siatki).
## W4: jeden sztylet. Widok z oczu gracza nie korzysta z układu TppArmSolver.
## Granice to stan po poprawce z 24.12 z małym zapasem; „dwurecz” w ciosach to znane resztki (ramię na zbroi).

const Clearance = preload("res://tests/arm_clearance.gd")
const CALM: Array[String] = ["idle", "walk", "run", "block"]
## Głębokość [m]: [ramię, przedramię, dłoń, broń].
const LIMITS_CALM := {"upper": 0.10, "fore": 0.03, "hand": 0.02, "weapon": 0.02}
const LIMITS_ONE := {"upper": 0.12, "fore": 0.03, "hand": 0.02, "weapon": 0.02}
const LIMITS_TWO := {"upper": 0.27, "fore": 0.24, "hand": 0.22, "weapon": 0.18}
const SHOULDER_MAX_M: float = 0.06

var _worst: Dictionary = {}
var _state: String = ""
var _probe: RefCounted = null
var _pin: AiCombatInput = null


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame
		_pin.begin_frame()


func _sample() -> void:
	if _state.is_empty():
		return
	var m: Dictionary = _probe.measure()
	m["shoulder_R"] = _probe.joints("Right").shoulder
	m["shoulder_L"] = _probe.joints("Left").shoulder
	var d: Dictionary = _worst.get_or_add(_state, {})
	for k: String in m:
		d[k] = maxf(float(d.get(k, -9.0)), float(m[k]))


func _record(state: String, n: int) -> void:
	_state = state
	await _frames(n)
	_state = ""


func test_enemy_arms_stay_out_of_torso() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	stage.get_node("Player").queue_free()
	for n in stage.get_children():
		if String(n.name).begins_with("Mannequin"):
			n.queue_free()
	HitStop.enabled = false
	for weapon: String in ["dagger", "sword_1h", "sword_2h", "axe", "crossbow"]:
		var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as PlayerController
		stage.add_child(e)
		e.global_position = Vector3(0, 0.05, 2)
		e.set_physics_process(false)
		e.god_mode = true
		_pin = e.combat_input as AiCombatInput
		e.body_animator.set_rng_seed(1)
		e.weapon_controller.equip_weapon(StringName(weapon))
		await _frames(40)
		if weapon == "dagger":
			assert_null(e.body_animator.get_left_hand_socket().get_node_or_null("LeftWeaponModel"), "jeden sztylet (W4)")
		_probe = Clearance.new()
		_probe.setup(e.body_animator)
		_worst.clear()
		e.body_animator.skeleton.skeleton_updated.connect(_sample)
		e.body_animator.play_locomotion(&"idle")
		await _frames(20)
		await _record("idle", 30)
		e.body_animator.play_locomotion(&"walk")
		await _frames(12)
		await _record("walk", 30)
		e.body_animator.play_locomotion(&"run")
		await _frames(12)
		await _record("run", 30)
		e.body_animator.play_locomotion(&"idle")
		await _frames(20)
		if weapon == "crossbow":
			_pin.press(&"attack_heavy")
			await _record("aim", 40)
			_pin.tap(&"attack_light")
			await _record("reload", 160)
			_pin.release(&"attack_heavy")
		else:
			e.stamina.reset()
			_pin.tap(&"attack_light")
			await _record("light", 40)
			await _frames(25)
			e.stamina.reset()
			_pin.press(&"attack_heavy")
			await _record("charge", 45)
			_pin.release(&"attack_heavy")
			await _record("heavy", 55)
			await _frames(40)
			e.stamina.reset()
			_pin.press(&"blok")
			await _record("block", 40)
			_pin.release(&"blok")
		e.body_animator.skeleton.skeleton_updated.disconnect(_sample)
		var two := weapon in ["sword_2h", "axe"]
		for state: String in _worst:
			var limits: Dictionary = LIMITS_CALM if state in CALM else (LIMITS_TWO if two else LIMITS_ONE)
			var d: Dictionary = _worst[state]
			for k: String in d:
				var part := k.get_slice("_", 0)
				var limit: float = SHOULDER_MAX_M if part == "shoulder" else float(limits[part])
				if weapon == "crossbow" and state == "reload" and part in ["hand", "weapon"]:
					limit = 0.10  # naciąg: łoże oparte o brzuch
				assert_le(float(d[k]), limit, "%s %s %s: %.3f m" % [weapon, state, k, d[k]])
		e.queue_free()
		await tree.process_frame
	HitStop.enabled = true
	stage.queue_free()
	await tree.process_frame


func test_fpp_does_not_use_outside_solver() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	for weapon: String in ["dagger", "sword_1h", "sword_2h", "axe", "crossbow"]:
		player.weapon_controller.equip_weapon(StringName(weapon))
		for i in 20:
			await tree.process_frame
		var grip := player.body_animator.find_child("WeaponGrip", true, false) as WeaponGripModifier
		assert_null(grip.get("_arms"), "%s: widok z oczu bez układu TPP" % weapon)
	stage.queue_free()
	await tree.process_frame
