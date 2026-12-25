extends GutTest

## Chwyt broni (23.12): dłonie na rękojeści w FPP gracza i u przeciwnika (widok z zewnątrz), w całych klipach
## i w przejściach. Progi z audytu (przed poprawką: nadgarstek 90–125°, druga dłoń do 37 cm od chwytu):
## - środek dłoni od powierzchni rękojeści ≤ 5 mm (wyliczany z promienia rękojeści danej broni),
## - stawy palców nie wchodzą w rękojeść głębiej niż 6 mm i średnio odstają nie więcej niż 6 mm,
## - załamanie nadgarstka (przedramię–dłoń) ≤ 65° w 95% klatek (ok. 60° to granica naturalnego zgięcia,
##   5° zapasu na skrajne klatki klipów, np. przeładowanie kuszy),
## - druga dłoń przy broni dwuręcznej ≤ 10 mm od rękojeści, gdy ma ją trzymać,
## - zamknięta dłoń nie kręci się wokół rękojeści: obrót dłoni wokół osi broni zmienia się w stanie najwyżej
##   o 4° i o 2° na klatkę (przed poprawką do 280° w stanie i 14° na klatkę), pochylenie w stanie o 10°,
## - przedramiona w FPP nie podchodzą pod obiektyw: przy patrzeniu w dół i na wprost co najmniej LENS_MIN_M,
## - broń zostaje dokładnie tam, gdzie prowadziła ją poza (≤ 1 mm): tory ostrzy i okna trafień bez zmian.

const WEAPONS: Array[String] = ["dagger", "sword_1h", "sword_2h", "axe", "crossbow"]
const TWO_HANDED: Array[String] = ["sword_2h", "axe", "crossbow"]
const PALM_MAX_M: float = 0.005
const PEN_MAX_M: float = 0.006
const GAP_MAX_M: float = 0.006
const WRIST_MAX_DEG: float = 65.0
const OFF_MAX_M: float = 0.01
const MOVED_MAX_M: float = 0.001
const ROLL_RANGE_MAX_DEG: float = 4.0
const ROLL_STEP_MAX_DEG: float = 2.0
const TILT_RANGE_MAX_DEG: float = 10.0
## Druga dłoń na broni dwuręcznej celowo obraca się wokół rękojeści (mniej złamany nadgarstek): inne granice.
const OFF_ROLL_RANGE_MAX_DEG: float = 181.0
const OFF_ROLL_STEP_MAX_DEG: float = 10.0
const LENS_MIN_M: float = 0.16
const TPP_MOVED_MAX_M: float = 0.45
const SEED: int = 1
## Pięść przeciwnika: skóra każdego członu palca 0–6 mm od rękojeści (promień z siatki broni), 3 mm luzu na
## wciśnięcie; opuszka kciuka przylega do palca wskazującego (≤ 6 mm).
const FIST_GAP_MAX_M: float = 0.006
const FIST_PEN_MAX_M: float = 0.003
const THUMB_GAP_MAX_M: float = 0.006


## Zapamiętuje, gdzie poza wejściowa (przed chwytem) prowadzi broń.
class Probe extends SkeletonModifier3D:
	var socket: Node3D = null
	var expected: Transform3D = Transform3D.IDENTITY
	var holder: Node3D = null

	func _process(_delta: float) -> void:
		# Po wszystkich modyfikatorach ruchu (blok, kusza, przejścia), tuż przed chwytem.
		var parent := get_parent()
		var grip := parent.get_node_or_null("WeaponGrip")
		if grip != null and get_index() != grip.get_index() - 1:
			parent.move_child(self, -1)
			parent.move_child(grip, -1)

	func _process_modification() -> void:
		var skel := get_skeleton()
		holder = null
		for c in socket.get_children():
			if c is Node3D and (c as Node3D).visible and String(c.name) == "RightWeaponModel" and c.has_meta(&"anim_mount"):
				holder = c
		if holder != null:
			expected = skel.get_bone_global_pose(skel.find_bone("RightHand")) * (holder.get_meta(&"anim_mount") as Transform3D)


var _fighter: PlayerController
var _pin: AiCombatInput
var _probe: Probe
var _weapon: String = ""
var _state: String = ""
var _data: Dictionary = {}
var _angles: Dictionary = {}  # klucz -> {last, acc, lo, hi, step, tlo, thi}
var _lens: Dictionary = {}  # stan -> najmniejsza odległość przedramion od obiektywu [m]


func test_grip_fpp_player() -> void:
	await _run(false)


func test_grip_third_person_enemy() -> void:
	await _run(true)


## Klipy bez broni (postój, patrol, zauważenie): dłoń ułożona jak w klipie, broń w niej, ostrzem w przód i w dół
## (przed poprawką nadgarstek wykręcał się za biodro, a ostrze wisiało za nogami).
func test_grip_enemy_unarmed_clips() -> void:
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as PlayerController
	stage.add_child(e)
	e.global_position = Vector3(0, 0.05, 2)
	e.set_physics_process(false)
	await tree.physics_frame
	var anim := e.body_animator
	var sk := anim.skeleton
	var seen: Array = []  # [nadgarstek°, dłoń–rękojeść m, kierunek ostrza] z ostatniej klatki
	var sample := func() -> void:
		var right := _holder(anim.get_right_hand_socket())
		if right == null or right.get_child_count() == 0:
			return
		var hand := sk.get_bone_global_pose(sk.find_bone("RightHand"))
		var fore := (hand.origin - sk.get_bone_global_pose(sk.find_bone("RightLowerArm")).origin).normalized()
		var frame := hand * right.transform * (right.get_child(0) as Node3D).transform
		var axis := frame.basis.y.normalized()
		var palm := hand * Vector3(0.0, 0.092, 0.018) - frame.origin
		var radius := float(anim.anim_map["grips"][String(e.weapon_controller.equipped_weapon_id)]["radius"])
		seen.clear()
		seen.append_array([rad_to_deg(fore.angle_to(hand.basis.y.normalized())),
				absf((palm - axis * palm.dot(axis)).length() - radius), axis])
	sk.skeleton_updated.connect(sample)
	for w: String in ["sword_1h", "sword_2h", "axe"]:
		e.weapon_controller.equip_weapon(StringName(w))
		for clip: String in ["Hum_Idle_Calm_01", "Hum_Patrol_Walk_01", "Hum_Spot_Enemy_01"]:
			anim.play_action_clip(clip, 1.0, true)
			for i in 40:
				await tree.physics_frame
				await tree.process_frame
			assert_eq(seen.size(), 3, "%s %s: są próbki" % [w, clip])
			if seen.size() < 3:
				continue
			assert_lt(float(seen[0]), WRIST_MAX_DEG, "%s %s: nadgarstek" % [w, clip])
			assert_lt(float(seen[1]), PALM_MAX_M, "%s %s: dłoń na rękojeści" % [w, clip])
			var blade: Vector3 = seen[2]
			assert_gt(blade.z, 0.3, "%s %s: ostrze w przód (%s)" % [w, clip, blade])
			assert_lt(blade.y, 0.2, "%s %s: ostrze nie sterczy w górę (%s)" % [w, clip, blade])
	sk.skeleton_updated.disconnect(sample)
	stage.queue_free()
	await tree.process_frame


func _run(tpp: bool) -> void:
	_data.clear()
	_angles.clear()
	_lens.clear()
	var stage := (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(stage)
	await tree.physics_frame
	var player := stage.get_node("Player") as PlayerController
	for n in stage.get_children():
		if String(n.name).begins_with("Mannequin"):
			n.queue_free()
	if tpp:
		player.queue_free()
		var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as PlayerController
		stage.add_child(e)
		e.global_position = Vector3(0, 0.05, 2)
		e.set_physics_process(false)  # bez mózgu AI: przyciski podaje test
		_fighter = e
		_pin = e.combat_input as AiCombatInput
	else:
		_fighter = player
		_pin = AiCombatInput.new()
		player.combat_input = _pin
		player.set_process_unhandled_input(false)
	_fighter.god_mode = true
	_fighter.body_animator.set_rng_seed(SEED)  # warianty ciosów powtarzalne
	await _frames(10)
	var wc: Node = _fighter.weapon_controller
	var sk := _fighter.body_animator.skeleton
	_probe = Probe.new()
	_probe.socket = _fighter.body_animator.get_right_hand_socket()
	sk.add_child(_probe)
	sk.skeleton_updated.connect(_sample)

	for w in WEAPONS:
		_weapon = w
		_fighter.stamina.reset()
		wc.equip_weapon(StringName(w))
		await _frames(60)
		await _record("idle", 30)
		_pin.move = Vector2(0, -1)
		await _record("walk", 30)
		_pin.move = Vector2.ZERO
		await _frames(30)
		if w == "crossbow":
			_pin.press(&"attack_heavy")
			await _record("aim", 40)
			_pin.tap(&"attack_light")
			await _record("reload", 160)
			_pin.release(&"attack_heavy")
			await _frames(120)
		else:
			_pin.tap(&"attack_light")
			await _record("light", 50)
			await _frames(30)
			_fighter.stamina.reset()
			_pin.press(&"attack_heavy")
			await _record("charge", 45)
			_pin.release(&"attack_heavy")
			await _record("heavy", 60)
			await _frames(40)
			_pin.press(&"blok")
			await _record("block", 30)
			_pin.release(&"blok")
			await _record("block_exit", 20)
		_fighter.stamina.reset()
		_pin.move = Vector2(1, 0)
		_pin.tap(&"dodge")
		await _record("evade", 30)
		_pin.move = Vector2.ZERO
		await _frames(40)
		if not tpp:
			# Patrzenie w dół do oporu (zgłoszenie: przedramiona wypełniają ekran).
			_look(FPPCamera.MIN_PITCH_RAD)
			await _record("down_idle", 30)
			_pin.move = Vector2(0, -1)
			await _record("down_walk", 30)
			_pin.move = Vector2.ZERO
			await _frames(20)
			_fighter.stamina.reset()
			_pin.tap(&"attack_light")
			await _record("down_light", 50)
			if w != "crossbow":
				await _frames(30)
				_pin.press(&"blok")
				await _record("down_block", 30)
				_pin.release(&"blok")
			await _frames(60)
			_look(0.0)

	sk.skeleton_updated.disconnect(_sample)
	_verify("fpp" if not tpp else "tpp")
	stage.queue_free()
	await tree.process_frame


func _look(pitch: float) -> void:
	_fighter.fpp_camera.pitch = pitch
	_fighter.fpp_camera.rotation.x = pitch


## Obrót dłoni wokół osi rękojeści (w układzie broni) i pochylenie osi rękojeści w dłoni.
func _track_angles(key: String, hand: Basis, weapon: Basis) -> void:
	var w := weapon.orthonormalized()
	var h := hand.orthonormalized()
	var roll := rad_to_deg(atan2(h.z.dot(w.z), h.z.dot(w.x)))
	var tilt := rad_to_deg(h.x.angle_to(w.y))
	var full := "%s/%s %s" % [_weapon, _state, key]
	if not _angles.has(full):
		_angles[full] = {"last": roll, "acc": 0.0, "lo": 0.0, "hi": 0.0, "step": 0.0, "tlo": tilt, "thi": tilt,
				"frame": Engine.get_process_frames()}
		return
	var d: Dictionary = _angles[full]
	var delta := wrapf(roll - float(d.last), -180.0, 180.0)
	d.acc += delta
	d.last = roll
	d.lo = minf(d.lo, d.acc)
	d.hi = maxf(d.hi, d.acc)
	if Engine.get_process_frames() - int(d.frame) <= 1:
		d.step = maxf(d.step, absf(delta))
	d.frame = Engine.get_process_frames()
	d.tlo = minf(d.tlo, tilt)
	d.thi = maxf(d.thi, tilt)


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame
		_pin.begin_frame()


func _record(state: String, n: int) -> void:
	_state = state
	await _frames(n)
	_state = ""


func _put(metric: String, value: float) -> void:
	var key := "%s/%s %s" % [_weapon, _state, metric]
	(_data.get_or_add(key, []) as Array).append(value)


func _holder(socket: Node) -> Node3D:
	for c in socket.get_children():
		var n := String(c.name)
		if c is Node3D and (c as Node3D).visible and n.ends_with("WeaponModel") and not n.begins_with("Old"):
			return c
	return null


func _sample() -> void:
	if _state.is_empty():
		return
	var anim := _fighter.body_animator
	var sk := anim.skeleton
	var right := _holder(anim.get_right_hand_socket())
	if right == null or right.get_child_count() == 0:
		return
	if _fighter.fpp_camera != null and _fighter.fpp_camera.camera != null and not anim.third_person:
		var eye := sk.global_transform.affine_inverse() * _fighter.fpp_camera.camera.global_position
		for side: String in ["Right", "Left"]:
			var e := sk.get_bone_global_pose(sk.find_bone(side + "LowerArm")).origin
			var h := sk.get_bone_global_pose(sk.find_bone(side + "Hand")).origin
			for k in [0.0, 0.25, 0.5, 0.75]:
				var key := "%s/%s" % [_weapon, _state]
				_lens[key] = minf(float(_lens.get(key, 9.0)), eye.distance_to(e.lerp(h, k)))
	if _probe.holder != right:
		return
	var bone := func(n: String) -> Transform3D: return sk.get_bone_global_pose(sk.find_bone(n))
	var weapon: Transform3D = bone.call("RightHand") * right.transform
	_put("moved", weapon.origin.distance_to(_probe.expected.origin))
	var model := right.get_child(0) as Node3D
	var cfg: Dictionary = anim.anim_map["grips"][_weapon]
	var radius := float(cfg["radius"])
	var two := _weapon in TWO_HANDED
	for side: String in ["Right", "Left"]:
		if side == "Left" and not two and _weapon != "dagger":
			continue
		var frame: Transform3D = weapon * model.transform
		var origin := frame * Vector3(0.0, 0.0, float(cfg.get("grip_z", 0.0)))
		var r := radius
		var off := side == "Left" and two
		if side == "Left":
			if off:
				var grip := anim.find_child("WeaponGrip", true, false) as WeaponGripModifier
				if grip.left_weight < 0.999:
					continue  # dłoń ma prawo być gdzie indziej (blok mieczem, przeładowanie, przejście)
				var gl := model.find_child("GripLeft", true, false) as Node3D
				origin = frame * Vector3(gl.position.x, 0.0, gl.position.z)
				r = float(cfg.get("left_radius", radius))
			else:
				var lh := _holder(anim.get_left_hand_socket())
				if lh == null:
					continue
				frame = (bone.call("LeftHand") as Transform3D) * lh.transform * (lh.get_child(0) as Node3D).transform
				origin = frame.origin
		var axis := frame.basis.y.normalized()
		var dist := func(p: Vector3) -> float: return (p - origin - axis * (p - origin).dot(axis)).length()
		var hand: Transform3D = bone.call(side + "Hand")
		var pre := "off_" if off else ""
		_track_angles(side, hand.basis, frame.basis)
		_put(pre + "palm", absf(dist.call(hand * Vector3(0.0, 0.092, 0.018)) - r))
		var pen := 0.0
		var gap := 0.0
		for f in ["Index", "Middle", "Ring", "Little"]:
			for seg in ["Intermediate", "Distal"]:
				var d: float = dist.call((bone.call(side + f + seg) as Transform3D).origin)
				pen = maxf(pen, r + 0.006 - d)
				gap += maxf(0.0, d - r - 0.016) / 8.0
		_put(pre + "pen", pen)
		_put(pre + "gap", gap)
		if anim.third_person and _weapon != "crossbow":
			var grip_mod := anim.find_child("WeaponGrip", true, false) as WeaponGripModifier
			var gl2 := model.find_child("GripLeft", true, false) as Node3D
			var y := gl2.position.y if off else float(cfg.get("grip_y", 0.0))
			var mesh_r := grip_mod.handle_radius(model, y, gl2.position.z if off else 0.0, r)
			var fist := _fist_gaps(sk, side, origin, axis, mesh_r)
			_put(pre + "fistgap", fist.x)
			_put(pre + "fistpen", fist.y)
			_put(pre + "thumb", fist.z)
		var forearm := (hand.origin - (bone.call(side + "LowerArm") as Transform3D).origin).normalized()
		_put(pre + "wrist", rad_to_deg(forearm.angle_to(hand.basis.y.normalized())))


## (największa szczelina skóry palca od rękojeści, największe wciśnięcie, odstęp kciuka od wskazującego) [m].
func _fist_gaps(sk: Skeleton3D, side: String, origin: Vector3, axis: Vector3, radius: float) -> Vector3:
	var pose := func(n: String) -> Transform3D: return sk.get_bone_global_pose(sk.find_bone(side + n))
	var gap := 0.0
	var pen := 0.0
	for f in ["Index", "Middle", "Ring", "Little"]:
		for k in 3:
			var from: Transform3D = pose.call(f + ["Proximal", "Intermediate", "Distal"][k])
			var to: Vector3 = (pose.call(f + ["Intermediate", "Distal"][k]) as Transform3D).origin if k < 2 \
					else from * Vector3(0.0, 0.028, 0.0)
			var near := INF
			for i in 9:
				var q := from.origin.lerp(to, i / 8.0) - origin
				near = minf(near, (q - axis * q.dot(axis)).length())
			var skin := near - radius - WeaponGripModifier.ENEMY_SEG_RADIUS_M[k]
			gap = maxf(gap, skin)
			pen = maxf(pen, -skin)
	var tip: Vector3 = (pose.call("ThumbDistal") as Transform3D) * Vector3(0.0, 0.028, 0.0)
	# Kciuk też nie wchodzi w rękojeść.
	for k in 2:
		var from := (pose.call(["ThumbProximal", "ThumbDistal"][k]) as Transform3D).origin
		var to: Vector3 = (pose.call("ThumbDistal") as Transform3D).origin if k == 0 else tip
		for i in 9:
			var q := from.lerp(to, i / 8.0) - origin
			pen = maxf(pen, radius + WeaponGripModifier.ENEMY_THUMB_SEG_M[k + 1] - (q - axis * q.dot(axis)).length())
	var near := INF
	for f in ["Index", "Middle"]:
		var mid: Vector3 = (pose.call(f + "Intermediate") as Transform3D).origin
		var dist_t: Transform3D = pose.call(f + "Distal")
		for seg: Array in [[mid, dist_t.origin], [dist_t.origin, dist_t * Vector3(0.0, 0.028, 0.0)]]:
			near = minf(near, tip.distance_to(Geometry3D.get_closest_point_to_segment(tip, seg[0], seg[1])))
	var thumb := maxf(0.0, near - WeaponGripModifier.ENEMY_SEG_RADIUS_M[1] - WeaponGripModifier.ENEMY_THUMB_RADIUS_M)
	return Vector3(gap, pen, thumb)


func _verify(view: String) -> void:
	# Widok z zewnątrz (G1) układa broń pod anatomię (TppArmSolver, przesunięte gardy i ciosy), więc nie leży ona
	# dokładnie tam, gdzie prowadzi ją klip; zostaje granica, żeby trafienia były tam, gdzie widać ostrze.
	var limits := {"moved": TPP_MOVED_MAX_M if view == "tpp" else MOVED_MAX_M, "palm": PALM_MAX_M, "pen": PEN_MAX_M, "gap": GAP_MAX_M,
			"wrist": WRIST_MAX_DEG, "off_palm": OFF_MAX_M, "off_pen": PEN_MAX_M + 0.002, "off_gap": GAP_MAX_M,
			"off_wrist": WRIST_MAX_DEG}
	for pre: String in ["", "off_"]:
		limits[pre + "fistgap"] = FIST_GAP_MAX_M
		limits[pre + "fistpen"] = FIST_PEN_MAX_M
		limits[pre + "thumb"] = THUMB_GAP_MAX_M
	var worst := {}
	for key: String in _data:
		var metric := key.get_slice(" ", 1)
		var values: Array = _data[key]
		values.sort()
		var p95: float = values[values.size() * 95 / 100]
		assert_lt(p95, float(limits[metric]), "%s %s: p95 %.4f" % [view, key, p95])
		worst[metric] = maxf(float(worst.get(metric, 0.0)), p95)
	print("     ", view, " najgorsze p95: ", worst)
	var roll_worst := {}
	for key: String in _angles:
		var d: Dictionary = _angles[key]
		var span := float(d.hi) - float(d.lo)
		var off_hand := key.ends_with(" Left") and key.get_slice("/", 0) in ["sword_2h", "axe"]
		assert_lt(span, OFF_ROLL_RANGE_MAX_DEG if off_hand else ROLL_RANGE_MAX_DEG, "%s %s: zakres obrotu wokół rękojeści %.1f°" % [view, key, span])
		assert_lt(float(d.step), OFF_ROLL_STEP_MAX_DEG if off_hand else ROLL_STEP_MAX_DEG, "%s %s: skok obrotu %.1f°/klatkę" % [view, key, d.step])
		assert_lt(float(d.thi) - float(d.tlo), TILT_RANGE_MAX_DEG, "%s %s: zmiana pochylenia chwytu" % [view, key])
		if off_hand:
			roll_worst["druga_zakres"] = maxf(float(roll_worst.get("druga_zakres", 0.0)), span)
			continue
		roll_worst["zakres"] = maxf(float(roll_worst.get("zakres", 0.0)), span)
		roll_worst["krok"] = maxf(float(roll_worst.get("krok", 0.0)), float(d.step))
		roll_worst["pochylenie"] = maxf(float(roll_worst.get("pochylenie", 0.0)), float(d.thi) - float(d.tlo))
	print("     ", view, " obrót chwytu: ", roll_worst)
	if not _lens.is_empty():
		var near := 9.0
		for key: String in _lens:
			assert_gt(float(_lens[key]), LENS_MIN_M, "%s %s: przedramię przy obiektywie %.3f m" % [view, key, _lens[key]])
			near = minf(near, float(_lens[key]))
		print("     ", view, " przedramię–obiektyw min: ", near, " ", _lens)
	for w in WEAPONS:
		assert_true(_data.has("%s/idle palm" % w), "%s %s: są próbki" % [view, w])
	for w in TWO_HANDED:
		assert_true(_data.has("%s/idle off_palm" % w), "%s %s: druga dłoń na rękojeści w spoczynku" % [view, w])
		assert_true(_data.has("%s/walk off_palm" % w), "%s %s: druga dłoń na rękojeści w chodzie" % [view, w])
