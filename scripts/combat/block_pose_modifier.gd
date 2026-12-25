class_name BlockPoseModifier
extends SkeletonModifier3D

## Poza bloku wg szkiców użytkownika (assets/concepts/animacja_blok_szkic.png „ANIMACJA BLOK” i
## animacja_blok_sztylety_szkic.png „BLOK SZTYLETY” (dziś jeden sztylet, W4). Pozostałe bronie:
## broń niemal poziomo w poprzek widoku (rękojeść w prawym dolnym rogu, czubek w lewo i lekko w górę),
## lewa dłoń otwarta przy płazie (miecze) albo na drzewcu (topór).
## Ręce ustawiane proceduralnie (IK dwóch kości) po animacji; broń zostaje na kości prawej dłoni.
## FPP: cele w układzie kamery (+X prawo, +Y góra, −Z przód). Widok z zewnątrz (przeciwnik AI): układ klatki
## piersiowej postaci, garda przed piersią i twarzą.
## Reakcje: hit (pochłonięty cios), perfect_block, guard_break, exhausted (stamina 0).

const BLEND_IN_SEC: float = 0.10
const BLEND_OUT_SEC: float = 0.14
const CANCEL_OUT_SEC: float = 0.06
## Kąt widzenia i proporcje, dla których ułożono pozy FPP (przy innych położenie boczne i pionowe się skaluje).
const REF_FOV_DEG: float = 78.0
const REF_ASPECT: float = 16.0 / 9.0
## Barki w FPP (układ kamery): przysunięte pod obiektyw, żeby ręce sięgały rogów ekranu przy każdym pochyleniu.
const FPP_SHOULDER_R := Vector3(0.22, -0.34, 0.0)
const FPP_SHOULDER_L := Vector3(-0.22, -0.34, 0.0)

## grip: punkt chwytu prawej dłoni; dir: kierunek ostrza/drzewca; fingers: kierunek palców prawej dłoni
## (obrót nadgarstka wokół rękojeści). Lewa dłoń: l_pos + l_fingers + l_palm (otwarta) albo l_slide (chwyt [m]
## wzdłuż broni od prawej dłoni).
const POSES_FPP: Dictionary = {
	&"sword_1h": {"grip": Vector3(0.335, -0.215, -0.46), "dir": Vector3(-0.955, 0.265, -0.13), "fingers": Vector3(0.1, 0.85, -0.5),
		# Nasada dłoni podpiera płaz od tyłu w dalszej części klingi: parowanie z podparciem.
		"l_pos": Vector3(-0.197, -0.170, -0.442), "l_fingers": Vector3(0.24, 0.95, -0.20), "l_palm": Vector3(0.10, 0.18, -0.98),
		"pole_l": Vector3(-0.8, -1.0, 0.1), "l_soft": true},
	&"sword_2h": {"grip": Vector3(0.335, -0.225, -0.46), "dir": Vector3(-0.945, 0.265, -0.19), "fingers": Vector3(0.1, 0.85, -0.5),
		"l_pos": Vector3(-0.335, -0.295, -0.43), "l_fingers": Vector3(0.12, 0.92, -0.38), "l_palm": Vector3(0.15, 0.3, -0.94)},
	&"axe": {"grip": Vector3(0.34, -0.265, -0.47), "dir": Vector3(-0.975, 0.16, -0.16), "fingers": Vector3(0.0, 0.9, -0.45),
		"l_slide": 0.47},
	# Sztylet (jeden, W4): ostrze skosem przed twarzą i klatką, chwyt prosty jak na szkicu „BLOK SZTYLETY”,
	# wolna lewa dłoń otwarta przy nadgarstku i nasadzie ostrza (podpora). TODO(blocker: B268)
	&"dagger": {"grip": Vector3(0.155, -0.175, -0.39), "dir": Vector3(-0.70, 0.71, -0.06), "fingers": Vector3(-0.68, -0.68, -0.27),
		"pole_r": Vector3(1.0, -0.6, 0.15), "l_pos": Vector3(-0.065, -0.285, -0.37), "l_fingers": Vector3(0.62, 0.77, -0.14),
		"l_palm": Vector3(0.45, -0.2, -0.87), "pole_l": Vector3(-1.0, -0.6, 0.15)},
}
## Widok z zewnątrz: względem klatki piersiowej (−Z przód postaci). Broń idzie skosem z dołu od prawej w górę
## w lewo przed piersią i brodą, łokcie ugięte i opuszczone. Jednoręczne: wolna pięść przy piersi; dwuręczne:
## obie dłonie na rękojeści (l_slide < 0: druga dłoń przy głowicy).
const POSES_TPP: Dictionary = {
	&"sword_1h": {"grip": Vector3(0.21, 0.04, -0.37), "dir": Vector3(-0.62, 0.77, -0.15), "fingers": Vector3(-0.6, -0.3, -0.75),
		"l_pos": Vector3(-0.21, -0.14, -0.22), "l_fingers": Vector3(0.45, 0.35, -0.82), "l_palm": Vector3(0.85, 0.0, 0.45),
		"pole_r": Vector3(0.55, -1.0, 0.2), "pole_l": Vector3(-0.55, -1.0, 0.3)},
	# Miecz dwuręczny skosem w drugą stronę (z lewej w górę w prawo): tylko tak lewa dłoń pod głowicą nie łamie
	# nadgarstka.
	&"sword_2h": {"grip": Vector3(-0.11, 0.08, -0.37), "dir": Vector3(0.6, 0.79, -0.12), "fingers": Vector3(-0.6, -0.3, -0.75),
		"l_slide": -0.17, "pole_r": Vector3(0.6, -1.0, 0.2), "pole_l": Vector3(-0.6, -1.0, 0.2)},
	&"axe": {"grip": Vector3(0.20, -0.05, -0.36), "dir": Vector3(-0.72, 0.68, -0.15), "fingers": Vector3(-0.55, -0.55, -0.63),
		"l_slide": 0.47, "pole_r": Vector3(0.6, -1.0, 0.2), "pole_l": Vector3(-0.6, -1.0, 0.2)},
	&"dagger": {"grip": Vector3(0.13, 0.03, -0.37), "dir": Vector3(-0.70, 0.70, -0.14), "fingers": Vector3(-0.62, -0.60, -0.50),
		"l_pos": Vector3(-0.09, -0.11, -0.30), "l_fingers": Vector3(0.62, 0.70, -0.36), "l_palm": Vector3(0.50, 0.0, -0.87),
		"pole_r": Vector3(0.6, -1.0, 0.2), "pole_l": Vector3(-0.6, -1.0, 0.2)},
}

## Czasy reakcji [s].
const REACT_SEC: Dictionary = {&"hit": 0.28, &"perfect_block": 0.34, &"guard_break": 0.8, &"exhausted": 0.6}
const FINGER_CHAINS: Array[String] = ["Index", "Middle", "Ring", "Little"]

var player: PlayerController = null
var weapon_controller: Node = null
var weapon_id: StringName = &""
var blocking: bool = false
## Waga pozy 0..1 (liniowa; na szkielet idzie wygładzona).
var weight: float = 0.0
var reaction: StringName = &""
var reaction_t: float = 0.0
var reaction_strength: float = 1.0
var reaction_counts: Dictionary = {}
## Udział pozy na szkielecie (wygładzona waga). Mieszanie liczone tutaj kość po kości: `influence` silnika zostaje 1,
## bo przy zmienianym położeniu barku nie wracał w pełni do animacji (skok przy wejściu i wyjściu z bloku).
var blend: float = 0.0
## Ostatnia klatka (świat): stawy lewej dłoni i punkt chwytu prawej — do testów i diagnostyki.
var last_left_points: PackedVector3Array = PackedVector3Array()
var last_right_grip: Vector3 = Vector3.ZERO
var last_left_grip: Vector3 = Vector3.ZERO
## Poza bloku (pozy lokalne kości rąk) bez mieszania z animacją.
var full_pose: Dictionary = {}

var _fade_out_sec: float = BLEND_OUT_SEC
var _breath: float = 0.0
var _arm_cache: PackedInt32Array = PackedInt32Array()


func _init() -> void:
	name = "BlockPose"
	active = false


func set_blocking(on: bool, p_weapon_id: StringName = &"") -> void:
	blocking = on
	if on:
		weapon_id = p_weapon_id
		_fade_out_sec = BLEND_OUT_SEC
		if reaction == &"exhausted" or reaction == &"guard_break":
			if _envelope() > 0.01:
				_smooth(&"block_exit")
			reaction = &""


func react(kind: StringName, strength: float = 1.0) -> void:
	if weapon_id.is_empty() or not REACT_SEC.has(kind):
		return
	# Reakcja w trakcie innej: obwiednia startuje od zera, więc przejście przez wygładzanie.
	if not reaction.is_empty() and _envelope() > 0.01:
		_smooth(&"react")
	reaction = kind
	reaction_t = 0.0
	reaction_strength = strength
	reaction_counts[kind] = int(reaction_counts.get(kind, 0)) + 1
	_fade_out_sec = BLEND_OUT_SEC


## Cios, unik, zmiana broni: blok i reakcja znikają (szybkie wygaszenie albo natychmiast).
func cancel(immediate: bool = false) -> void:
	blocking = false
	reaction = &""
	_fade_out_sec = CANCEL_OUT_SEC
	# Z wygładzaniem poza znika od razu, a ręce płyną z bloku prosto w nową akcję (cios, nowa broń).
	var smoothing := weight > 0.0 and TransitionSmoother.enabled and _animator() != null and _animator().smoother != null
	if smoothing and not immediate:
		_smooth(&"block_exit")
		weight = 0.0
		_apply_weight()
	if immediate:
		weight = 0.0
		_apply_weight()
		weapon_id = &""  # nowa broń: poza dopiero od jej pierwszego bloku


func _process(delta: float) -> void:
	if not reaction.is_empty():
		reaction_t += delta
		if reaction_t >= float(REACT_SEC[reaction]):
			reaction = &""
	var want := 1.0 if blocking else 0.0
	if not blocking and not reaction.is_empty():
		var left := float(REACT_SEC[reaction]) - reaction_t
		if left > BLEND_OUT_SEC:
			want = 1.0
	if player != null and player.is_dead:
		want = 0.0
		reaction = &""
	if weight <= 0.0 and want <= 0.0:
		return
	# Waga dochodzi do 1 dokładnie wtedy, gdy blok zaczyna chronić (block_raise w data/combat_feel.json).
	var rise := TransitionSmoother.cfg_value(weapon_id, "block_in")
	if weapon_controller != null and weapon_controller.has_method("block_raise_sec"):
		rise = float(weapon_controller.call("block_raise_sec"))
	var fall := CombatTuning.value("block", "lower_sec", 0.2) if _fade_out_sec == BLEND_OUT_SEC else _fade_out_sec
	weight = move_toward(weight, want, delta / maxf(rise if want > weight else fall, 0.01))
	_breath = fmod(_breath + delta * TAU * 0.32, TAU * 2.0)
	_apply_weight()


func _animator() -> CharacterAnimator:
	return player.body_animator if player != null else null


func _smooth(kind: StringName) -> void:
	if _animator() != null:
		_animator().smooth(kind)


func _apply_weight() -> void:
	# Bliżej liniowej niż smoothstep: ręce mają do 60 cm drogi w ok. 0,1 s, bez szczytu prędkości w środku.
	blend = lerpf(weight, smoothstep(0.0, 1.0, weight), 0.35)
	active = weight > 0.0


## Obwiednia reakcji 0..1.
func _envelope() -> float:
	if reaction.is_empty():
		return 0.0
	var dur := float(REACT_SEC[reaction])
	match reaction:
		&"guard_break":
			return smoothstep(0.0, 0.09, reaction_t) * (1.0 - smoothstep(dur * 0.45, dur, reaction_t))
		&"exhausted":
			return smoothstep(0.0, dur * 0.7, reaction_t)
		_:
			var attack := dur * 0.18
			if reaction_t < attack:
				return reaction_t / attack
			var k := (reaction_t - attack) / (dur - attack)
			return (1.0 - k) * (1.0 - k)


## Przesunięcie broni, obrót wokół kamery (Y: czubek do kamery, Z: czubek w dół) i przesunięcie lewej dłoni.
func _reaction_offsets() -> Dictionary:
	var e := _envelope() * reaction_strength
	var pos := Vector3.ZERO
	var yaw := 0.0
	var roll := 0.0
	var left := Vector3.ZERO
	match reaction:
		&"hit":
			pos = Vector3(0.005, -0.02, 0.065) * e
			yaw = 7.0 * e
			roll = 4.0 * e
			left = Vector3(0.0, -0.015, 0.05) * e
		&"perfect_block":
			pos = Vector3(-0.03, 0.06, -0.11) * e
			yaw = -14.0 * e
			roll = -19.0 * e
			left = Vector3(-0.03, 0.03, -0.04) * e
		&"guard_break":
			pos = Vector3(0.06, -0.085, 0.0) * e
			yaw = -10.0 * e
			roll = 30.0 * e
			left = Vector3(-0.08, -0.08, 0.03) * e
		&"exhausted":
			pos = Vector3(0.0, -0.13, 0.02) * e
			roll = 18.0 * e
			left = Vector3(-0.02, -0.11, 0.0) * e
	return {"pos": pos, "yaw": deg_to_rad(yaw), "roll": deg_to_rad(roll), "left": left}


func _is_fpp() -> bool:
	return player != null and player.fpp_camera != null and player.fpp_camera.camera != null


func _bone_world(skel: Skeleton3D, idx: int) -> Transform3D:
	return skel.global_transform * skel.get_bone_global_pose(idx)


func _process_modification() -> void:
	var skel := get_skeleton()
	if skel == null or player == null or weapon_id.is_empty():
		return
	var fpp := _is_fpp()
	var table: Dictionary = POSES_FPP if fpp else POSES_TPP
	if not table.has(weapon_id):
		return
	var pose: Dictionary = table[weapon_id]

	# Układ odniesienia i skala położeń (FOV bazowy, proporcje okna).
	var frame := Transform3D.IDENTITY
	var scale_xy := Vector2.ONE
	if fpp:
		var cam := player.fpp_camera.camera
		frame = cam.global_transform.orthonormalized()
		var k := tan(deg_to_rad(player.fpp_camera.base_fov) * 0.5) / tan(deg_to_rad(REF_FOV_DEG) * 0.5)
		var view := cam.get_viewport().get_visible_rect().size
		var aspect := view.x / maxf(view.y, 1.0)
		scale_xy = Vector2(clampf(k * minf(1.0, aspect / REF_ASPECT), 0.6, 1.2), clampf(k, 0.7, 1.2))
	else:
		var chest := skel.find_bone("UpperChest")
		if chest < 0:
			return
		frame = Transform3D(player.global_basis.orthonormalized(), _bone_world(skel, chest).origin)
	var place := func(v: Vector3) -> Vector3: return frame * Vector3(v.x * scale_xy.x, v.y * scale_xy.y, v.z)

	var off := _reaction_offsets()
	var breathe := Vector3(0.0, sin(_breath) * 0.004, sin(_breath * 0.5) * 0.002)
	var breathe_roll := sin(_breath + 1.1) * deg_to_rad(0.5)
	# Przy wąskim FOV dłoń nie maleje razem z układem: otwarta lewa zostaje nisko, żeby nie dotykała ostrza.
	var left_scale := Vector2(scale_xy.x, maxf(scale_xy.y, 1.0))
	var rot := Basis(frame.basis.y, float(off["yaw"])) * Basis(frame.basis.z, float(off["roll"]) + breathe_roll)

	var grip: Vector3 = place.call((pose["grip"] as Vector3) + (off["pos"] as Vector3) + breathe)
	var dir: Vector3 = (rot * (frame.basis * (pose["dir"] as Vector3))).normalized()
	var fingers: Vector3 = rot * (frame.basis * (pose["fingers"] as Vector3))
	fingers = (fingers - dir * fingers.dot(dir)).normalized()

	# Broń w świecie: +Y = ostrze, +Z = krawędź (odwrotnie do palców), więc dłoń = broń * odwrotność montażu.
	var weapon_world := Transform3D(Basis(dir.cross(-fingers), dir, -fingers), grip)
	var anim := player.body_animator
	var mount_r := Transform3D(anim.get_hand_mount_basis(true), anim.get_hand_mount_offset(true))
	var hand_r := weapon_world * mount_r.affine_inverse()
	last_right_grip = grip

	var pole_r: Vector3 = frame.basis * (pose.get("pole_r", Vector3(0.75, -0.65, 0.15)) as Vector3)
	var pole_l: Vector3 = frame.basis * (pose.get("pole_l", Vector3(-0.75, -0.65, 0.15)) as Vector3)
	# Poza z animacji (przed IK) wszystkich kości rąk, do mieszania z wagą.
	var arm_bones := _arm_bones(skel)
	var before: Array[Transform3D] = []
	for i in arm_bones:
		before.append(skel.get_bone_pose(i))
	solve_arm(skel, "Right", place.call(FPP_SHOULDER_R) if fpp else Vector3.INF, hand_r, pole_r)

	var hand_l := Transform3D.IDENTITY
	var gripping := pose.has("l_slide")
	if gripping:
		# Drugi chwyt na drzewcu: kciuk w stronę prawej dłoni, dłoń od spodu jak prawa.
		var basis_l := Basis(dir, fingers, dir.cross(fingers))
		var grip_l := grip + dir * float(pose["l_slide"])
		hand_l = Transform3D(basis_l, grip_l - basis_l * anim.get_hand_mount_offset(false))
	else:
		var y: Vector3 = (frame.basis * (pose["l_fingers"] as Vector3)).normalized()
		var z: Vector3 = frame.basis * (pose["l_palm"] as Vector3)
		z = (z - y * z.dot(y)).normalized()
		var l_pos: Vector3 = (pose["l_pos"] as Vector3) + (off["left"] as Vector3) + breathe * 0.6
		hand_l = Transform3D(Basis(y.cross(z), y, z), frame * Vector3(l_pos.x * left_scale.x, l_pos.y * left_scale.y, l_pos.z))
	solve_arm(skel, "Left", place.call(FPP_SHOULDER_L) if fpp else Vector3.INF, hand_l, pole_l)

	_pose_fingers(skel, "Right", true)
	_pose_fingers(skel, "Left", gripping, bool(pose.get("l_soft", weapon_id == &"dagger")))
	# Pełna poza kości rąk: przy broni jednoręcznej w FPP lewą rękę miesza sam `WeaponGrip` (fpp_free_hand.gd).
	for i in arm_bones:
		full_pose[i] = skel.get_bone_pose(i)
	if blend < 1.0:
		for k in arm_bones.size():
			var full := skel.get_bone_pose(arm_bones[k])
			skel.set_bone_pose_position(arm_bones[k], before[k].origin.lerp(full.origin, blend))
			skel.set_bone_pose_rotation(arm_bones[k], before[k].basis.get_rotation_quaternion().slerp(full.basis.get_rotation_quaternion(), blend))

	var pts := PackedVector3Array()
	var hand_idx := skel.find_bone("LeftHand")
	if hand_idx >= 0:
		pts.append(_bone_world(skel, hand_idx).origin)
		for chain in FINGER_CHAINS:
			for seg in ["Proximal", "Intermediate", "Distal"]:
				var i := skel.find_bone("Left" + chain + seg)
				if i >= 0:
					pts.append(_bone_world(skel, i).origin)
		var thumb := skel.find_bone("LeftThumbDistal")
		if thumb >= 0:
			pts.append(_bone_world(skel, thumb).origin)
	last_left_points = pts


func _arm_bones(skel: Skeleton3D) -> PackedInt32Array:
	if _arm_cache.is_empty():
		for i in skel.get_bone_count():
			var p := i
			while p >= 0:
				if skel.get_bone_name(p) in ["LeftShoulder", "RightShoulder"]:
					_arm_cache.append(i)
					break
				p = skel.get_bone_parent(p)
	return _arm_cache


## IK: bark (opcjonalnie przesunięty) → łokieć po stronie `pole` → nadgarstek w hand.origin, obrót dłoni z hand.
static func solve_arm(skel: Skeleton3D, side: String, shoulder_at: Vector3, hand: Transform3D, pole: Vector3) -> void:
	var i_sh := skel.find_bone(side + "Shoulder")
	var i_up := skel.find_bone(side + "UpperArm")
	var i_low := skel.find_bone(side + "LowerArm")
	var i_hand := skel.find_bone(side + "Hand")
	if i_up < 0 or i_low < 0 or i_hand < 0:
		return
	var to_skel := skel.global_transform.affine_inverse()
	if shoulder_at.is_finite() and i_sh >= 0:
		var sh := skel.get_bone_global_pose(i_sh)
		# `influence` silnika nie miesza tu położenia kości — przesunięcie barku skalowane ręcznie.
		sh.origin += to_skel * shoulder_at - skel.get_bone_global_pose(i_up).origin
		skel.set_bone_global_pose(i_sh, sh)
	var target := to_skel * hand.origin
	var hand_basis := (to_skel.basis * hand.basis).orthonormalized()
	var pole_s := (to_skel.basis * pole).normalized()

	var a := skel.get_bone_global_pose(i_up).origin
	var b := skel.get_bone_global_pose(i_low).origin
	var c := skel.get_bone_global_pose(i_hand).origin
	var l1 := a.distance_to(b)
	var l2 := b.distance_to(c)
	var to := target - a
	var d := clampf(to.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.002)
	var n := to.normalized()
	var x := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - x * x, 0.0))
	var side_dir := pole_s - n * pole_s.dot(n)
	side_dir = side_dir.normalized()
	var elbow := a + n * x + side_dir * h

	_aim_bone(skel, i_up, i_low, elbow)
	_aim_bone(skel, i_low, i_hand, a + n * d)

	# Skręt przedramienia w stronę dłoni (bez „zwiniętego cukierka” w nadgarstku).
	var low := skel.get_bone_global_pose(i_low)
	var axis := (skel.get_bone_global_pose(i_hand).origin - low.origin).normalized()
	var neutral := (low.basis * skel.get_bone_rest(i_hand).basis).orthonormalized().x
	var want := hand_basis.x
	neutral -= axis * neutral.dot(axis)
	want -= axis * want.dot(axis)
	if neutral.length() > 0.2 and want.length() > 0.2:
		low.basis = Basis(axis, neutral.normalized().signed_angle_to(want.normalized(), axis) * 0.7) * low.basis
		skel.set_bone_global_pose(i_low, low)

	var hp := skel.get_bone_global_pose(i_hand)
	hp.basis = hand_basis
	skel.set_bone_global_pose(i_hand, hp)


static func _aim_bone(skel: Skeleton3D, bone: int, child: int, at: Vector3) -> void:
	var t := skel.get_bone_global_pose(bone)
	var from := (skel.get_bone_global_pose(child).origin - t.origin).normalized()
	var to := (at - t.origin).normalized()
	if from.length_squared() < 0.5 or to.length_squared() < 0.5:
		return
	t.basis = Basis(Quaternion(from, to)) * t.basis
	skel.set_bone_global_pose(bone, t)


## fist: palce zaciśnięte na rękojeści; inaczej dłoń otwarta, lekko zgięta, palce rozstawione.
func _pose_fingers(skel: Skeleton3D, side: String, fist: bool, soft: bool = false) -> void:
	var curls: Array = [62.0, 78.0, 55.0] if fist else [8.0, 22.0, 20.0]
	var spread: Array = [0.0, 0.0, 0.0, 0.0] if fist else [9.0, 1.0, -7.0, -16.0]
	if soft and not fist:  # dłoń podpierająca klingę: palce razem, lekko zgięte, nie rozczapierzone
		curls = [16.0, 28.0, 22.0]
		spread = [3.0, 0.0, -3.0, -6.0]
	var thumb_side := -1.0 if side == "Left" else 1.0
	for f in FINGER_CHAINS.size():
		for s in 3:
			var i := skel.find_bone(side + FINGER_CHAINS[f] + ["Proximal", "Intermediate", "Distal"][s])
			if i < 0:
				continue
			var q := skel.get_bone_rest(i).basis.get_rotation_quaternion()
			# Obrót wokół Z: dodatni wychyla palce w −X.
			if s == 0:
				q = q * Quaternion(Vector3.BACK, deg_to_rad(float(spread[f]) * -thumb_side))
			skel.set_bone_pose_rotation(i, q * Quaternion(Vector3.RIGHT, deg_to_rad(float(curls[s]))))
	var thumb_curls := {"Metacarpal": 25.0, "Proximal": 30.0, "Distal": 25.0} if fist else {"Metacarpal": 0.0, "Proximal": 8.0, "Distal": 8.0}
	if soft and not fist and weapon_id == &"sword_1h":  # kciuk odchylony od płazu, nie przez klingę
		thumb_curls = {"Metacarpal": -38.0, "Proximal": -14.0, "Distal": -4.0}
	for seg in thumb_curls:
		var i := skel.find_bone(side + "Thumb" + String(seg))
		if i >= 0:
			var q := skel.get_bone_rest(i).basis.get_rotation_quaternion()
			skel.set_bone_pose_rotation(i, q * Quaternion(Vector3.RIGHT, deg_to_rad(float(thumb_curls[seg]))))
