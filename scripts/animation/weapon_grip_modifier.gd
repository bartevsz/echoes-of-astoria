class_name WeaponGripModifier
extends SkeletonModifier3D

## Chwyt broni: dłonie układane na rękojeści po wszystkich innych modyfikatorach (klip, blok, kusza, przejścia).
## Tor broni się NIE zmienia: broń zostaje dokładnie tam, gdzie dawała ją poza (kość dłoni * dotychczasowy
## montaż), więc okna trafień, hitboxy i zasięgi są te same. Dłoń ma na rękojeści STAŁY obrót i pochylenie
## (na broń i dłoń, data/anim_map.json → grips), więc nie kręci się wokół niej; nadgarstek odciążają łokieć,
## skręt przedramienia i bark. Holdery broni są ustawiane wprost, więc `influence` musi zostać 1.0. Palce zamykają się na średnicy rękojeści, druga dłoń trzyma broń dwuręczną.

const FreeHand := preload("res://scripts/animation/fpp_free_hand.gd")
const UNARMED_PREFIX := "Hum_"  # klipy zachowań bez broni
const CARRY_SPEED := 4.0
## Kierunek ostrza przy noszeniu (przestrzeń szkieletu, przód +Z) i największy skręt przedramienia do niego.
const CARRY_DIR := Vector3(0.45, -0.5, 1.0)
const CARRY_HAND_OFFSET := Vector3(0.1, 0.03, 0.08)  # x: na zewnątrz
const CARRY_TWIST_DEG := 90.0
const FINGERS: Array[String] = ["Index", "Middle", "Ring", "Little"]
const SEGMENTS: Array[String] = ["Proximal", "Intermediate", "Distal"]
## Połowa grubości palca, długość opuszki, odległość powierzchni dłoni od osi kości (z siatki rąk).
const PLAYER_SEG_RADIUS_M: Array[float] = [0.011, 0.011, 0.011]
## Siatki przeciwników (generate_enemy_archetypes.py → add_hands): promienie członów palców i kciuka.
const ENEMY_SEG_RADIUS_M: Array[float] = [0.0138, 0.013, 0.011]
const ENEMY_THUMB_RADIUS_M: float = 0.0155
const ENEMY_THUMB_SEG_M: Array[float] = [0.0165, 0.015, 0.012]
## Zakres kciuka względem pozy spoczynkowej: (zgięcie, odwiedzenie) dla śródręcza, członu bliższego i dalszego.
const THUMB_MIN_DEG: Array[float] = [-50.0, -60.0, -15.0, -25.0, -10.0, -10.0]
const THUMB_MAX_DEG: Array[float] = [70.0, 60.0, 80.0, 25.0, 90.0, 10.0]
const ENEMY_GAP_M: float = 0.0015  # cel odstępu skóry palca od rękojeści
## Pięść bez broni: palce wokół cienkiej, wyobrażonej rękojeści.
const EMPTY_FIST_RADIUS_M: float = 0.002
const TIP_M: float = 0.028
const PALM_M: float = 0.018
const PALM_Y_M: float = 0.092
const CURL_MAX_DEG: Array[float] = [95.0, 105.0, 85.0]
const LEFT_WEIGHT_SPEED: float = 3.0
## Przejście między chwytami przy zmianie broni (bez przeskoku rąk).
const SWITCH_FADE_SEC: float = 0.22
## Kolejność zmiennych: obrót wokół rękojeści, pochylenie, obrót łokcia, bark w bok, bark w dół [°, °, °, m, m],
## przesunięcie drugiej dłoni po rękojeści [m].
## Dozwolone „poddanie” pochylenia chwytu [°]; obrót wokół rękojeści jest stały.
const TILT_GIVE_DEG: float = 4.0
## Przedramię bliżej obiektywu niż tyle [m] zasłania widok (kara w doborze łokcia i barku).
const LENS_CLEAR_M: float = 0.36
const ROLL := 0
const TILT := 1
const SWIVEL := 2
const SH_X := 3
const SH_Y := 4
const SLIDE := 5
## Druga dłoń na drzewcu / długiej rękojeści obraca się wokół jej osi (w granicach ±left_swing_deg z anim_map
## "grips" od chwytu bazowego) i wybiera stronę łokcia tak, żeby nadgarstek był jak najmniej złamany; obrót najwyżej
## o SECOND_ROLL_STEP_DEG na klatkę.
const SECOND_ROLL_STEP_DEG: float = 9.0
const SECOND_SWIVEL_DEG: float = 115.0
## Widok z zewnątrz: czas wejścia w układ ciosu i jak blisko gardy klipu cios przechodzi w gardę TPP.
const STRIKE_FADE_SEC: float = 0.12
const GUARD_NEAR_M: float = 0.16
const GUARD_NEAR_DEG: float = 45.0
const FREE_HAND_MOTION: float = 0.6
const RUN_LIFT_M: float = 0.18
const SECOND_ROLL_STEP_TPP_DEG: float = 9.0  # druga dłoń obraca się wokół trzonka najwyżej o tyle na klatkę
const STEP: Array[float] = [0.0, 1.0, 6.0, 0.015, 0.015, 0.012]

var animator: CharacterAnimator = null

var _state: Dictionary = {}  # strona -> PackedFloat32Array zmiennych
var _finger_cache: Dictionary = {}  # klucz -> {kość: Quaternion}
var _last_fingers: Dictionary = {}  # strona -> ostatnio pokazany układ palców
var _arm_idx: Dictionary = {}  # strona -> indeksy kości ręki
var _chest: int = -2
## Promień rękojeści zależy tylko od pliku modelu i miejsca: wspólny dla wszystkich postaci (0 = nie znaleziono).
static var _radii: Dictionary = {}
var _weapon: String = ""
var _left_w: float = 0.0
var _last: Dictionary = {}  # kość -> Transform3D: ostatnia poza rąk po chwycie
## Waga noszenia broni w klipach bez broni (Hum_*): 0 = broń prowadzi klip walki, 1 = broń leży w dłoni z klipu.
var carry_weight: float = 0.0
var _from: Dictionary = {}
var _from_offset: Dictionary = {}
var _fade: float = 0.0
var _slide_block: float = 0.0
var _base_roll: Dictionary = {}
var _lens: Vector3 = Vector3.INF  # obiektyw FPP w przestrzeni szkieletu
var _arms: TppArmSolver = null  # układ rąk widzianych z zewnątrz
var _strike_w: float = 0.0
var _run_w: float = 0.0
var _guard_cache: Dictionary = {}
## Ostatni układ (diagnostyka i testy): waga chwytu drugiej dłoni.
var left_weight: float = 0.0
## Wolna lewa ręka w FPP przy broni jednoręcznej.
var free_hand := FreeHand.new()


func _init() -> void:
	name = "WeaponGrip"


func _enter_tree() -> void:
	var parent := get_parent()
	if parent != null and not parent.child_order_changed.is_connected(_keep_last):
		parent.child_order_changed.connect(_keep_last, CONNECT_DEFERRED)


## Zawsze ostatni: inne modyfikatory (wygładzanie przy bloku) przestawiają się w trakcie klatki, a jedna klatka
## wygładzania po chwycie zapisuje w nim ułożenie rąk po chwycie i przy następnej akcji dłoń skacze.
func _keep_last() -> void:
	var parent := get_parent()
	if parent != null and get_index() < parent.get_child_count() - 1:
		parent.move_child(self, -1)


## Ragdoll wyłącza ten modyfikator: palce zostają w ostatnim układzie jako poza bazowa (animacja stoi).
func freeze_fingers() -> void:
	var skel := get_skeleton()
	if skel == null:
		return
	for side: String in _last_fingers:
		var pose: Dictionary = _last_fingers[side]
		for bone: int in pose:
			skel.set_bone_pose_rotation(bone, pose[bone])


func _holder(socket: Node) -> Node3D:
	if socket == null:
		return null
	var hidden: Node3D = null
	for c in socket.get_children():
		if c is Node3D and String(c.name).contains("Weapon") and c.get_child_count() > 0:
			if (c as Node3D).visible:
				return c
			hidden = c
	return hidden


func _process_modification_with_delta(delta: float) -> void:
	var skel := get_skeleton()
	if skel == null or animator == null or animator.is_weapon_holstered():
		return
	var right_holder := _holder(animator.get_right_hand_socket())
	if right_holder == null:
		return  # chwila bez modelu przy zmianie broni: pamiętamy poprzednią, żeby przeniknąć ręce
	var model := right_holder.get_child(0) as Node3D
	var weapon := model.scene_file_path.get_file().get_basename()
	if weapon.is_empty():
		weapon = "crossbow"
	var cfg: Dictionary = (animator.anim_map.get("grips", {}) as Dictionary).get(weapon, {})
	if cfg.is_empty():
		return
	var dt := minf(delta, 0.1)
	var p := _player()
	_lens = Vector3.INF
	if not animator.third_person and p != null and p.fpp_camera != null and p.fpp_camera.camera != null:
		_lens = skel.global_transform.affine_inverse() * p.fpp_camera.camera.global_position
	var first := weapon != _weapon
	var equipped := _weapon.is_empty()
	if first:
		_weapon = weapon
		_state.clear()
		_from = _last.duplicate()
		# Tylko widoczna zmiana w rękach gracza (dołek przy zmianie broni) wymaga przenikania.
		_fade = 1.0 if not equipped and _player() != null and not animator.third_person else 0.0
		_left_w = 0.0
		free_hand.reset()

	# Obie bronie liczone z pozy wejściowej, zanim którakolwiek ręka się ruszy.
	var right_arm := _arm_bones(skel, "Right")
	var left_arm := _arm_bones(skel, "Left")
	if right_arm.has(-1) or left_arm.has(-1) or _chest < 0:
		return
	var rh := right_arm[3]
	var lh := left_arm[3]
	var right_world := skel.get_bone_global_pose(rh) * _anim_mount(right_holder)
	var left_in := skel.get_bone_global_pose(lh)
	var left_holder := _holder(animator.get_left_hand_socket())
	var left_world := Transform3D.IDENTITY
	if left_holder != null:
		left_world = left_in * _anim_mount(left_holder)

	var radius := float(cfg.get("radius", 0.016))
	if animator.third_person and weapon != "crossbow":
		radius = handle_radius(model, float(cfg.get("grip_y", 0.0)), 0.0, radius)
	var tilt := float(cfg.get("tilt_deg", 12.0))
	var grip_y := float(cfg.get("grip_y", 0.0))
	var crossbow := weapon == "crossbow"
	# Klipy bez broni (postój, patrol, zauważenie…) układają dłoń dowolnie, więc broń prowadzona tym ułożeniem
	# wykręcała nadgarstek za biodro. W nich dłoń zostaje jak w klipie, a broń układa się w niej.
	var clip := String(animator.anim_player.current_animation)
	if not clip.is_empty():
		var want_carry := 1.0 if animator.third_person and clip.begins_with(UNARMED_PREFIX) and not animator.is_blocking() else 0.0
		carry_weight = want_carry if first else move_toward(carry_weight, want_carry, dt * CARRY_SPEED)
	if carry_weight > 0.0:
		var w := smoothstep(0.0, 1.0, carry_weight)
		var style := "stock" if crossbow else "fist"
		right_world = right_world.interpolate_with(_carried(_carry_hand(skel, "Right", cfg, style), "Right",
				Vector3(0.0, grip_y, float(cfg.get("grip_z", 0.0))), radius, tilt, cfg, style), w)
		if left_holder != null:
			left_world = left_world.interpolate_with(_carried(_carry_hand(skel, "Left", cfg, "fist"), "Left", Vector3(0.0, grip_y, 0.0),
					radius, tilt, cfg, "fist"), w)
	if not _lens.is_finite():
		right_world = _third_person(skel, model, cfg, weapon, right_world, left_in, radius, tilt, dt, first)
		right_holder.transform = skel.get_bone_global_pose(rh).affine_inverse() * right_world
		return
	_place_hand(skel, "Right", right_world, Vector3(0.0, grip_y, float(cfg.get("grip_z", 0.0))), radius, tilt, cfg, first,
			"stock" if crossbow else "fist")
	_close_hand(skel, "Right", cfg, radius, tilt, 1.0, crossbow, "stock" if crossbow else "fist")

	if left_holder != null:
		_place_hand(skel, "Left", left_world, Vector3(0.0, grip_y, 0.0), radius, tilt, cfg, first, "fist")
		_close_hand(skel, "Left", cfg, radius, tilt, 1.0, false, "fist")
		left_weight = 1.0
	else:
		_grip_second_hand(skel, model, cfg, weapon, right_world, left_in, radius, tilt, dt, first)
		if FreeHand.WEAPONS.has(weapon):
			free_hand.update(skel, p, animator, weapon, dt)
	# Holdery względem dłoni ułożonej na broni: broń dokładnie tam, gdzie prowadziła ją poza. Przed przenikaniem,
	# żeby przy zmianie broni szła razem z dłonią, a nie wisiała bez niej w docelowym miejscu.
	right_holder.transform = skel.get_bone_global_pose(rh).affine_inverse() * right_world
	if left_holder != null:
		left_holder.transform = skel.get_bone_global_pose(lh).affine_inverse() * left_world
	_cross_fade(skel, dt)
	_hide_bare_weapon(skel, model, p, rh)


## Zmiana broni: w dołku dłoń bywa już pod ekranem, a długie ostrze jeszcze w kadrze. Wtedy broni nie widać.
func _hide_bare_weapon(skel: Skeleton3D, model: Node3D, p: PlayerController, rh: int) -> void:
	var out := false
	if animator.smoother != null and animator.smoother.is_dipping():
		var cam := p.fpp_camera.camera
		var at := cam.global_transform.affine_inverse() * (skel.global_transform * skel.get_bone_global_pose(rh).origin)
		out = at.y + 0.05 < -tan(deg_to_rad(cam.fov) * 0.5) * maxf(-at.z, 0.05)
	model.visible = not out


# --- widok z zewnątrz (przeciwnik, okno postaci) --------------------------------------------------------

## Układ rąk widoczny z zewnątrz (G1): anatomiczny bark i łokieć, tułów poza zasięgiem rąk i broni, prosty
## nadgarstek (TppArmSolver). Broń może przy tym lekko zmienić miejsce i kierunek; zwraca jej nowy układ.
func _third_person(skel: Skeleton3D, model: Node3D, cfg: Dictionary, weapon: String, start: Transform3D,
		left_in: Transform3D, radius: float, tilt: float, dt: float, first: bool) -> Transform3D:
	if _arms == null:
		_arms = TppArmSolver.new()
		_arms.setup(skel)
	if first:
		_arms.refresh_profile()
	_arms.begin_frame()
	var crossbow := weapon == "crossbow"
	var style := "stock" if crossbow else "fist"
	var point := Vector3(0.0, float(cfg.get("grip_y", 0.0)), float(cfg.get("grip_z", 0.0)))
	var tilt_r := float(cfg.get("tilt_tpp_deg", cfg.get("tilt_deg", tilt)))
	var v := PackedFloat32Array([float(cfg.get("roll_tpp_deg", cfg.get("roll_deg", 0.0))), 0.0, 0.0, 0.0, 0.0, 0.0])
	_state["Right"] = v
	_base_roll["Right"] = v[ROLL]
	var world := _outside_pose(skel, start, cfg, weapon, dt, first)
	var lying := animator.current_priority >= CharacterAnimator.P_KNOCKDOWN and animator.is_playing_action_clip()

	# Druga dłoń: na broni (waga 0..1) albo wolna, jak w klipie, jadąca razem z klatką.
	var grip_left := model.find_child("GripLeft", true, false) as Node3D
	var second := grip_left != null and weapon in ["sword_2h", "axe", "crossbow"]
	if second:
		# Bieg oburącz: broń wyżej, poza zasięgiem unoszonych ud.
		var clip := animator.anim_player.current_animation
		var running := 1.0 if clip.begins_with("Jog") or clip.begins_with("Sprint") else 0.0
		_run_w = running if first else move_toward(_run_w, running, dt * 5.0)
		world.origin += Vector3.UP * RUN_LIFT_M * smoothstep(0.0, 1.0, _run_w)
	var left_radius := float(cfg.get("left_radius", radius))
	var left_point := Vector3.ZERO
	if second:
		if animator.third_person and not crossbow:
			left_radius = handle_radius(model, grip_left.position.y, grip_left.position.z, left_radius)
		left_point = model.transform * grip_left.position
		left_point.y += float(cfg.get("left_slide_tpp", 0.0))
		_second_weight(cfg, weapon, left_point, left_in, world, dt, first)
		if cfg.has("block_slide"):
			left_point.y = lerpf(left_point.y, float(cfg["block_slide"]), smoothstep(0.0, 1.0, _slide_block))
	else:
		_left_w = 0.0
	left_weight = _left_w
	var hold := smoothstep(0.0, 1.0, _left_w)
	var chest := _chest
	var free_local := skel.get_bone_global_pose(chest).affine_inverse() * left_in
	var second_style := "support" if crossbow else "second"
	var targets := {"Right": _hand_for("Right", world, point, radius, tilt_r, style, v)}
	if hold > 0.5:
		targets["Left"] = _second_hand(world, left_point, left_radius, tilt, cfg, second_style, first, true)
	if not lying:
		var wrists := {}
		for side: String in targets:
			wrists[side] = (targets[side] as Transform3D).origin
		_arms.lean_to(wrists, dt, first)
	world.origin += _arms.weapon_offset(targets, dt, first)
	var hand := _hand_for("Right", world, point, radius, tilt_r, style, v)
	# Nadgarstek ponad granicą: obraca się broń w dłoni razem z nią, wokół chwytu.
	for it in 4:
		var fix := _arms.wrist_fix("Right", hand)
		if fix.is_equal_approx(Quaternion.IDENTITY):
			break
		var at := world * point
		world.basis = Basis(fix) * world.basis
		world.origin += at - world * point
		hand = _hand_for("Right", world, point, radius, tilt_r, style, v)
	# Druga dłoń na trzonku z nadgarstkiem ponad granicą: broń obraca się wokół chwytu prawej dłoni (część drogi).
	if hold > 0.5 and second_style == "second":
		for it in 2:
			var fix := _arms.wrist_fix("Left", _second_hand(world, left_point, left_radius, tilt, cfg, second_style, first))
			if fix.is_equal_approx(Quaternion.IDENTITY):
				break
			var at := world * point
			world.basis = Basis(Quaternion.IDENTITY.slerp(fix, 0.7)) * world.basis
			world.origin += at - world * point
			hand = _hand_for("Right", world, point, radius, tilt_r, style, v)
	_arms.place("Right", hand, dt, first)
	_close_hand(skel, "Right", cfg, radius, tilt_r, 1.0, crossbow, style)

	if not second and _strike_w > 0.0:
		free_local = _free_strike(skel, weapon, free_local)
	if carry_weight > 0.0 and hold < 1.0:
		# Broń niesiona w jednej ręce (bieg): druga nie zostaje w miejscu chwytu, tylko wraca do luźnej gardy.
		free_local = free_local.orthonormalized().interpolate_with(_relaxed_left(skel, free_local), carry_weight)
	var left := skel.get_bone_global_pose(chest) * free_local
	left = left.orthonormalized()
	left = _arms.free_hand("Left", left)
	for it in 2:  # wolna dłoń: nadgarstek też w granicach
		left.basis = Basis(_arms.wrist_fix("Left", left)) * left.basis
	if hold > 0.0:
		left = left.interpolate_with(_second_hand(world, left_point, left_radius, tilt, cfg, second_style, first), hold)
	_arms.place("Left", left, dt, first)
	if hold > 0.0:
		_close_hand(skel, "Left", cfg, left_radius, tilt, hold, false, second_style)
	if animator.third_person and hold < 1.0:
		_loose_fist(skel, 1.0 - hold)
	return world


## Klipy ciosów są ułożone pod kamerę FPP (dłonie na wysokości oczu). Z zewnątrz garda takiego klipu ma być
## tą samą gardą co postój TPP, a sam cios idzie na wysokości klatki piersiowej, nie szyi (strike_shift).
## Postój TPP dostaje poprawkę guard_shift / guard_turn_deg z anim_map → grips.
func _outside_pose(skel: Skeleton3D, start: Transform3D, cfg: Dictionary, weapon: String, dt: float, first: bool) -> Transform3D:
	var clip := animator.get_current_clip()
	var want := 1.0 if animator.current_priority == CharacterAnimator.P_ATTACK and animator.is_playing_action_clip() \
			and _is_strike_clip(clip) else 0.0
	_strike_w = want if first else move_toward(_strike_w, want, dt / STRIKE_FADE_SEC)
	var chest := skel.get_bone_global_pose(_chest)
	chest.basis = chest.basis.orthonormalized()
	var local := chest.affine_inverse() * start
	var fix_pos := _vec(cfg.get("guard_shift", null))
	var fix_rot := Quaternion.from_euler(_vec(cfg.get("guard_turn_deg", null)) * (PI / 180.0))
	var idle_w := (1.0 - carry_weight) * (1.0 - animator.get_block_blend())
	var idle_pos := local.origin + fix_pos * idle_w
	var idle_rot := Quaternion.IDENTITY.slerp(fix_rot, idle_w) * local.basis.get_rotation_quaternion()
	if _strike_w > 0.0:
		var w := smoothstep(0.0, 1.0, _strike_w)
		var g := _guards(skel, weapon)
		var pos := local.origin + _vec(cfg.get("strike_shift", null))
		var rot := local.basis.get_rotation_quaternion()
		if not g.is_empty():
			var from: Transform3D = g[0]
			var to: Transform3D = g[1]
			var turn := (to.basis * from.basis.inverse()).get_rotation_quaternion()
			var off := local.origin.distance_to(from.origin) / GUARD_NEAR_M
			var ang := rot.angle_to(from.basis.get_rotation_quaternion()) / deg_to_rad(GUARD_NEAR_DEG)
			var near := exp(-off * off - ang * ang)
			pos = pos.lerp(local.origin + to.origin - from.origin + fix_pos, near)
			rot = Quaternion.IDENTITY.slerp(fix_rot * turn, near) * rot
		idle_pos = idle_pos.lerp(pos, w)
		idle_rot = idle_rot.slerp(rot, w)
	return chest * Transform3D(Basis(idle_rot), idle_pos)


static func _vec(v: Variant) -> Vector3:
	return Vector3(float(v[0]), float(v[1]), float(v[2])) if v is Array and (v as Array).size() == 3 else Vector3.ZERO


func _is_strike_clip(clip: String) -> bool:
	return not clip.ends_with("_TPP") and (clip.contains("_Light_") or clip.contains("_Heavy_")) and not clip.contains("_Hit_")


## Cios z klipu pod widok z oczu trzyma wolną dłoń wyprostowaną przed kamerą. Z zewnątrz zostaje ona przy
## gardzie TPP i porusza się jak w klipie, tylko krócej.
func _free_strike(skel: Skeleton3D, weapon: String, now: Transform3D) -> Transform3D:
	var key := weapon + "/wolna"
	if not _guard_cache.has(key):
		var info: Dictionary = (animator.anim_map.get("weapons", {}) as Dictionary).get(weapon, {})
		var out: Array = []
		for clip_key: String in ["idle_clip", "tpp_idle_clip"]:
			var clip := String(info.get(clip_key, ""))
			if animator.has_clip(clip):
				var an := animator.anim_player.get_animation(clip)
				var chest := _clip_bone(skel, an, "UpperChest")
				chest.basis = chest.basis.orthonormalized()
				out.append(chest.affine_inverse() * _clip_bone(skel, an, "LeftHand"))
		_guard_cache[key] = out if out.size() == 2 else []
	var g: Array = _guard_cache[key]
	if g.is_empty():
		return now
	var fpp: Transform3D = g[0]
	var tpp: Transform3D = g[1]
	var turn := (now.basis * fpp.basis.inverse()).get_rotation_quaternion()
	var to := Transform3D(Basis(Quaternion.IDENTITY.slerp(turn, FREE_HAND_MOTION)) * tpp.basis,
			tpp.origin + (now.origin - fpp.origin) * FREE_HAND_MOTION)
	return now.orthonormalized().interpolate_with(to.orthonormalized(), smoothstep(0.0, 1.0, _strike_w))


## Lewa dłoń z postawy TPP sztyletu (wolna ręka przed biodrem), względem górnej klatki.
func _relaxed_left(skel: Skeleton3D, fallback: Transform3D) -> Transform3D:
	if not _guard_cache.has("luzna"):
		var info: Dictionary = (animator.anim_map.get("weapons", {}) as Dictionary).get("dagger", {})
		var clip := String(info.get("tpp_idle_clip", ""))
		if not animator.has_clip(clip):
			return fallback.orthonormalized()
		var an := animator.anim_player.get_animation(clip)
		var chest := _clip_bone(skel, an, "UpperChest")
		chest.basis = chest.basis.orthonormalized()
		_guard_cache["luzna"] = (chest.affine_inverse() * _clip_bone(skel, an, "LeftHand")).orthonormalized()
	return _guard_cache["luzna"]


## [garda FPP, garda TPP]: układ broni względem górnej klatki w pierwszej klatce obu postojów.
func _guards(skel: Skeleton3D, weapon: String) -> Array:
	if _guard_cache.has(weapon):
		return _guard_cache[weapon]
	var info: Dictionary = (animator.anim_map.get("weapons", {}) as Dictionary).get(weapon, {})
	var out: Array = []
	for key: String in ["idle_clip", "tpp_idle_clip"]:
		var clip := String(info.get(key, ""))
		if animator.has_clip(clip):
			var an := animator.anim_player.get_animation(clip)
			var chest := _clip_bone(skel, an, "UpperChest")
			chest.basis = chest.basis.orthonormalized()
			out.append(chest.affine_inverse() * _clip_bone(skel, an, "RightHand") * _anim_mount(_holder(animator.get_right_hand_socket())))
	_guard_cache[weapon] = out if out.size() == 2 else []
	return _guard_cache[weapon]


## Poza kości w pierwszej klatce klipu (przestrzeń szkieletu).
static func _clip_bone(skel: Skeleton3D, an: Animation, bone: String) -> Transform3D:
	var chain: Dictionary = {}
	var i := skel.find_bone(bone)
	while i >= 0:
		chain[skel.get_bone_name(i)] = skel.get_bone_rest(i)
		i = skel.get_bone_parent(i)
	for t in an.get_track_count():
		var path := an.track_get_path(t)
		if path.get_subname_count() == 0 or not chain.has(String(path.get_subname(0))):
			continue
		var n := String(path.get_subname(0))
		var x: Transform3D = chain[n]
		if an.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			x.basis = Basis(an.rotation_track_interpolate(t, 0.0))
		elif an.track_get_type(t) == Animation.TYPE_POSITION_3D:
			x.origin = an.position_track_interpolate(t, 0.0)
		chain[n] = x
	var out := Transform3D.IDENTITY
	for n: String in chain:  # od kości do korzenia
		out = (chain[n] as Transform3D) * out
	return out


## Luźna pięść wolnej dłoni przeciwnika zamiast rozczapierzonych palców.
func _loose_fist(skel: Skeleton3D, weight: float) -> void:
	if not _finger_cache.has("free"):  # raz: rozwiązywanie kciuka jest za drogie na każdą klatkę
		_finger_cache["free"] = _fist_fingers(skel, "Left", Vector3(0.0, PALM_Y_M, PALM_M + EMPTY_FIST_RADIUS_M),
				Vector3(1.0, -0.35, 0.0).normalized(), EMPTY_FIST_RADIUS_M, false)
	var fist: Dictionary = _finger_cache["free"]
	for bone: int in fist:
		skel.set_bone_pose_rotation(bone, skel.get_bone_pose_rotation(bone).slerp(fist[bone], weight))


## Druga dłoń na broni: obrót wokół trzonka w granicach left_swing_tpp_deg, najlepszy dla nadgarstka i łokcia.
func _second_hand(weapon: Transform3D, point: Vector3, radius: float, tilt: float, cfg: Dictionary, style: String,
		at_once: bool, advance: bool = false) -> Transform3D:
	var base := float(cfg.get("left_roll_tpp_deg", cfg.get("left_roll_deg", 0.0)))
	var swing := float(cfg.get("left_swing_tpp_deg", cfg.get("left_swing_deg", 0.0)))
	var tilt_l := float(cfg.get("left_tilt_deg", tilt))
	_base_roll["Left"] = base
	var v: PackedFloat32Array = _state.get("Left", PackedFloat32Array())
	if v.is_empty():
		v = PackedFloat32Array([base, 0.0, 0.0, 0.0, 0.0, 0.0])
	if swing > 0.0 and (advance or at_once):  # obrót dłoni wybierany raz na klatkę
		var now := v[ROLL]
		var span := swing if at_once else SECOND_ROLL_STEP_TPP_DEG
		var best := now
		var best_c := INF
		for k in range(-4, 5) if at_once else range(-1, 2):
			var roll := clampf((base if at_once else now) + span * k / (4.0 if at_once else 1.0), base - swing, base + swing)
			v[ROLL] = roll
			var hand := _hand_for("Left", weapon, point, radius, tilt_l, style, v)
			var c := _arms.quick_cost("Left", hand) + (0.0 if at_once else 0.02 * absf(k))
			if c < best_c:
				best_c = c
				best = roll
		v[ROLL] = best
	_state["Left"] = v
	return _hand_for("Left", weapon, point, radius, tilt_l, style, v)


## Czy i jak mocno druga dłoń trzyma broń (przeładowanie, powalenie, noszenie, blok).
func _second_weight(cfg: Dictionary, weapon: String, _point: Vector3, _left_in: Transform3D, _world: Transform3D,
		dt: float, first: bool) -> void:
	var want := 1.0
	if animator.current_priority == CharacterAnimator.P_KNOCKDOWN:
		want = 0.0
	elif weapon == "crossbow" and animator.is_reloading():
		# Dłoń ciągnie cięciwę i sięga po bełt jak w klipie, a przy łożu wraca na nie.
		want = 0.0
	if cfg.has("block_slide"):
		var block := animator.get_block_blend()
		_slide_block = block if first else move_toward(_slide_block, block, dt * 4.0)
	want *= 1.0 - carry_weight
	_left_w = want if first else move_toward(_left_w, want, dt * LEFT_WEIGHT_SPEED)


## Dłoń w przedłużeniu przedramienia z klipu, obrócona samym skrętem przedramienia tak, żeby ostrze szło w przód
## i w dół. Obrotu dłoni z klipu nie używamy: w klipach Hum_* prawy nadgarstek jest złamany o ok. 130°.
func _carry_hand(skel: Skeleton3D, side: String, cfg: Dictionary, style: String) -> Transform3D:
	var bones := _arm_bones(skel, side)
	var hand := skel.get_bone_global_pose(bones[3])
	var low := skel.get_bone_global_pose(bones[2])
	var axis := (hand.origin - low.origin).normalized()
	hand.basis = (low.basis * skel.get_bone_rest(bones[3]).basis).orthonormalized()
	hand.basis = Basis(Quaternion(hand.basis.y.normalized(), axis)) * hand.basis
	var blade := _carried(hand, side, Vector3.ZERO, 0.015, float(cfg.get("tilt_deg", 12.0)), cfg, style).basis.y
	# W przestrzeni szkieletu prawa strona postaci to -X: ostrze i dłoń lekko na zewnątrz, poza sylwetkę tułowia.
	var out := -1.0 if side == "Right" else 1.0
	hand.origin += CARRY_HAND_OFFSET * Vector3(out, 1.0, 1.0)
	var want := (CARRY_DIR * Vector3(out, 1.0, 1.0)).normalized()
	blade -= axis * blade.dot(axis)
	want -= axis * want.dot(axis)
	if blade.length() < 0.1 or want.length() < 0.1:
		return hand
	var angle := clampf(blade.normalized().signed_angle_to(want.normalized(), axis),
			-deg_to_rad(CARRY_TWIST_DEG), deg_to_rad(CARRY_TWIST_DEG))
	hand.basis = Basis(axis, angle) * hand.basis
	return hand


## Położenie broni leżącej w dłoni ułożonej tak jak w klipie (odwrotność _hand_for przy stałym chwycie).
func _carried(hand: Transform3D, side: String, point: Vector3, radius: float, tilt: float, cfg: Dictionary,
		style: String) -> Transform3D:
	var key := "" if side == "Right" else "left_"
	var roll := float(cfg.get(key + "roll_tpp_deg", cfg.get(key + "roll_deg", 0.0)))
	var v := PackedFloat32Array([roll, 0.0, 0.0, 0.0, 0.0, 0.0])
	var in_weapon := _hand_for(side, Transform3D.IDENTITY, point, radius, float(cfg.get(key + "tilt_deg", tilt)), style, v)
	return hand.orthonormalized() * in_weapon.affine_inverse()


func _cross_fade(skel: Skeleton3D, dt: float) -> void:
	var bones: Array[int] = []
	for side in ["Right", "Left"]:
		bones.append_array(_arm_bones(skel, side))
	if _fade >= 1.0:
		# Różnica liczona raz, przy zmianie: potem tylko wygasa, więc nie przeskakuje, gdy poza klipu się obraca.
		_from_offset.clear()
		for i in bones:
			if not _from.has(i):
				continue
			var old: Transform3D = _from[i]
			var d := (old.basis.get_rotation_quaternion() * skel.get_bone_pose_rotation(i).inverse()).normalized()
			_from_offset[i] = [-d if d.w < 0.0 else d, old.origin - skel.get_bone_pose_position(i)]
	if _fade > 0.0:
		_fade = maxf(0.0, _fade - dt / SWITCH_FADE_SEC)
		var w := smoothstep(0.0, 1.0, _fade)
		for i in _from_offset:
			var off: Array = _from_offset[i]
			skel.set_bone_pose_position(i, skel.get_bone_pose_position(i) + (off[1] as Vector3) * w)
			skel.set_bone_pose_rotation(i, Quaternion.IDENTITY.slerp(off[0], w) * skel.get_bone_pose_rotation(i))
	for i in bones:
		_last[i] = skel.get_bone_pose(i)


## Druga dłoń na broni dwuręcznej (waga zależy od bloku, przeładowania, powalenia).
func _grip_second_hand(skel: Skeleton3D, model: Node3D, cfg: Dictionary, weapon: String, right_world: Transform3D,
		left_in: Transform3D, radius: float, tilt: float, dt: float, first: bool) -> void:
	var crossbow := weapon == "crossbow"
	var grip_left := model.find_child("GripLeft", true, false) as Node3D
	if grip_left == null:
		left_weight = 0.0
		return
	var left_radius := float(cfg.get("left_radius", radius))
	if animator.third_person and not crossbow:
		left_radius = handle_radius(model, grip_left.position.y, grip_left.position.z, left_radius)
	var point: Vector3 = model.transform * grip_left.position
	var want := 1.0
	var block := animator.get_block_blend()
	if animator.current_priority == CharacterAnimator.P_KNOCKDOWN:
		want = 0.0
	elif crossbow:
		# Przeładowanie i gesty z klipu: dłoń odchodzi od łoża i płynnie wraca.
		var palm := left_in * Vector3(0.0, PALM_Y_M, PALM_M)
		want = 1.0 - smoothstep(0.14, 0.3, palm.distance_to(right_world * point))
		if animator.is_reloading():
			want = 0.0
		elif animator.third_person:
			want = 1.0  # klipy TPP noszą kuszę z opuszczoną lewą ręką: dłoń wraca pod łoże
	elif cfg.has("block_slide"):
		# Płynnie: przy cięciu z bloku waga pozy znika w jednej klatce, dłoń nie może przeskoczyć po trzonku.
		_slide_block = block if first else move_toward(_slide_block, block, dt * 4.0)
		point.y = lerpf(point.y, float(cfg["block_slide"]), smoothstep(0.0, 1.0, _slide_block))
	elif not (animator.third_person and weapon == "sword_2h"):  # przeciwnik trzyma miecz dwuręczny oburącz
		want = 1.0 - block  # blok mieczem: lewa dłoń otwarta przy płazie (szkic użytkownika)
	# Pierwsza klatka broni: od razu (przeskok zakrywa przenikanie); upadek puszcza broń, martwe ciało ją trzyma.
	want *= 1.0 - carry_weight  # noszenie w jednej ręce: druga zostaje jak w klipie
	_left_w = want if first else move_toward(_left_w, want, dt * LEFT_WEIGHT_SPEED)
	left_weight = _left_w
	if _left_w <= 0.001:
		return
	var bones := _arm_bones(skel, "Left")
	var before: Array[Transform3D] = []
	for i in bones:
		before.append(skel.get_bone_pose(i))
	_place_hand(skel, "Left", right_world, point, left_radius, tilt, cfg, first, "support" if crossbow else "second")
	var w := smoothstep(0.0, 1.0, _left_w)
	if w < 1.0:
		for k in bones.size():
			var full := skel.get_bone_pose(bones[k])
			skel.set_bone_pose_position(bones[k], before[k].origin.lerp(full.origin, w))
			skel.set_bone_pose_rotation(bones[k], before[k].basis.get_rotation_quaternion().slerp(
					full.basis.get_rotation_quaternion(), w))
	_close_hand(skel, "Left", cfg, left_radius, tilt, w, false, "support" if crossbow else "second")


## Zamyka palce na rękojeści, w 3D na osi takiej, jak naprawdę leży w dłoni.
func _close_hand(skel: Skeleton3D, side: String, cfg: Dictionary, radius: float, tilt: float, weight: float,
		trigger: bool, style: String) -> void:
	var v: PackedFloat32Array = _state.get(side, PackedFloat32Array())
	if v.is_empty():
		return
	# Obrót wokół rękojeści nie zmienia jej położenia w dłoni, więc palce liczone dla chwytu bazowego.
	var v_q := PackedFloat32Array([float(_base_roll.get(side, v[ROLL])), snappedf(v[TILT], 2.0), 0.0, 0.0, 0.0, 0.0])
	var key := "%s/%.4f/%.0f/%.0f/%s/%s" % [side, radius, v_q[ROLL], v_q[TILT], style, trigger]
	if not _finger_cache.has(key):
		var base := float(cfg.get("tilt_deg" if side == "Right" else "left_tilt_deg", tilt))
		var hand := _hand_for(side, Transform3D.IDENTITY, Vector3.ZERO, radius, base, style, v_q)
		var inv := hand.affine_inverse()
		_finger_cache[key] = _fist_fingers(skel, side, inv.origin, (inv.basis * Vector3.UP).normalized(), radius, trigger)
	var pose: Dictionary = _finger_cache[key]
	_last_fingers[side] = pose
	for bone: int in pose:
		var q: Quaternion = pose[bone]
		if weight < 1.0:
			q = skel.get_bone_pose_rotation(bone).slerp(q, weight)
		skel.set_bone_pose_rotation(bone, q)


static func _to_axis(p: Vector3, center: Vector3, axis: Vector3) -> float:
	var d := p - center
	return (d - axis * d.dot(axis)).length()


## Pięść na walcu (oś `axis` przez `center`, promień `radius`) w przestrzeni kości Hand: każdy człon zgina się,
## aż jego skóra dojdzie do rękojeści; kciuk zamyka się na palcu wskazującym. Zwraca {kość: obrót}.
func _fist_fingers(skel: Skeleton3D, side: String, center: Vector3, axis: Vector3, radius: float,
		trigger: bool) -> Dictionary:
	var out: Dictionary = {}
	var hand := _arm_bones(skel, side)[3]
	var thick := ENEMY_SEG_RADIUS_M if animator.third_person else PLAYER_SEG_RADIUS_M
	var to_hand := skel.get_bone_global_rest(hand).affine_inverse()
	var index_line: Array[Vector3] = []  # wskazujący i środkowy: po (środkowy staw, dalszy, koniec)
	for f in FINGERS.size():
		var bones: Array[int] = []
		for seg in SEGMENTS:
			bones.append(skel.find_bone(side + FINGERS[f] + seg))
		if bones.has(-1):
			continue
		var parent := to_hand * skel.get_bone_global_rest(skel.get_bone_parent(bones[0]))
		for k in 3:
			var rest := skel.get_bone_rest(bones[k])
			var reach_to := radius + thick[k] + ENEMY_GAP_M
			var tip := skel.get_bone_rest(bones[k + 1]).origin if k < 2 else Vector3(0.0, TIP_M, 0.0)
			var best := 0.0
			var best_err := INF
			var curl := 0.0
			# Mały palec ma knykieć daleko od skośnej rękojeści: musi zgiąć się mocniej, żeby jej dotknąć.
			while curl <= CURL_MAX_DEG[k] + (30.0 if FINGERS[f] == "Little" and k == 0 else 10.0):
				var x := parent * Transform3D(rest.basis * Basis(Vector3.RIGHT, deg_to_rad(curl)), rest.origin)
				var near := INF
				for t in [0.25, 0.5, 0.75, 1.0]:
					near = minf(near, _to_axis(x * (tip * t), center, axis))
				var err := absf(near - reach_to)
				if err < best_err:
					best_err = err
					best = curl
				if near <= reach_to:
					break  # skóra dotyka rękojeści
				curl += 2.0
			if trigger and f == 0:
				best = [18.0, 40.0, 20.0][k]  # wskazujący na spuście
			var q := rest.basis.get_rotation_quaternion() * Quaternion(Vector3.RIGHT, deg_to_rad(best))
			out[bones[k]] = q
			parent = parent * Transform3D(Basis(q), rest.origin)
			if f <= 1 and k >= 1:
				index_line.append(parent.origin)
				if k == 2:
					index_line.append(parent * Vector3(0.0, TIP_M, 0.0))

	if animator.third_person:
		_fist_thumb(skel, side, to_hand, center, axis, radius, index_line, out)
	else:
		_wrap_thumb(skel, side, to_hand, radius, out)
	return out


## Kciuk w widoku z oczu: kolejne człony celują w punkty wokół rękojeści, więc obejmuje ją od góry, od strony
## wskazującego (szukanie najmniejszego kosztu z _fist_thumb zostawiało go w FPP wyprostowanego).
func _wrap_thumb(skel: Skeleton3D, side: String, to_hand: Transform3D, radius: float, out: Dictionary) -> void:
	var s := 1.0 if side == "Right" else -1.0
	var reach := radius + PLAYER_SEG_RADIUS_M[0]
	var cz := PALM_M + radius
	var targets: Array[Vector3] = [
		Vector3(s * 0.050, 0.062, 0.034 + radius * 0.4),
		Vector3(s * 0.042, PALM_Y_M - 0.006, cz + reach * 0.95),
		Vector3(s * 0.010, PALM_Y_M + 0.010, cz + reach),
	]
	var bones: Array[int] = []
	for seg in ["ThumbMetacarpal", "ThumbProximal", "ThumbDistal"]:
		bones.append(skel.find_bone(side + seg))
	if bones.has(-1):
		return
	var parent := to_hand * skel.get_bone_global_rest(skel.get_bone_parent(bones[0]))
	for k in 3:
		var current := parent * skel.get_bone_rest(bones[k])
		var want := (targets[k] - current.origin).normalized()
		var turned := Basis(Quaternion(current.basis.y.normalized(), want)) * current.basis
		out[bones[k]] = (parent.basis.inverse() * turned).orthonormalized().get_rotation_quaternion()
		parent = Transform3D(turned, current.origin)


## Kciuk: szukamy zgięcia i odwiedzenia trzech członów tak, żeby nie wchodził w rękojeść, a opuszka leżała na
## wskazującym (pięść zamknięta, bez „kółka” i bez kciuka w drzewcu).
func _fist_thumb(skel: Skeleton3D, side: String, to_hand: Transform3D, center: Vector3, axis: Vector3, radius: float,
		index_line: Array[Vector3], out: Dictionary) -> void:
	var bones: Array[int] = []
	for seg in ["ThumbMetacarpal", "ThumbProximal", "ThumbDistal"]:
		bones.append(skel.find_bone(side + seg))
	if bones.has(-1) or index_line.size() < 6:
		return
	var root := to_hand * skel.get_bone_global_rest(skel.get_bone_parent(bones[0]))
	var angles := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
	var best := _thumb_cost(skel, bones, root, angles, center, axis, radius, index_line)
	# Kilka punktów startowych, bo jeden kierunek schodzenia utyka po złej stronie rękojeści.
	for start: Array in [[40.0, 0.0], [0.0, 40.0], [0.0, -40.0], [40.0, 40.0], [40.0, -40.0]]:
		var trial := PackedFloat32Array([start[0], start[1], start[0], 0.0, start[0], 0.0])
		var cost := _thumb_cost(skel, bones, root, trial, center, axis, radius, index_line)
		if cost < best:
			best = cost
			angles = trial
	for step: float in [24.0, 12.0, 6.0, 3.0, 1.5]:
		var improved := true
		var guard := 0
		while improved and guard < 8:
			improved = false
			guard += 1
			for k in angles.size():
				for dir: float in [1.0, -1.0]:
					var old := angles[k]
					angles[k] = clampf(old + step * dir, THUMB_MIN_DEG[k], THUMB_MAX_DEG[k])
					var cost := _thumb_cost(skel, bones, root, angles, center, axis, radius, index_line)
					if cost < best - 0.001:
						best = cost
						improved = true
						break
					angles[k] = old
	for k in 3:
		out[bones[k]] = _thumb_quat(skel, bones[k], angles[k * 2], angles[k * 2 + 1])


func _thumb_quat(skel: Skeleton3D, bone: int, curl: float, spread: float) -> Quaternion:
	return skel.get_bone_rest(bone).basis.get_rotation_quaternion() \
			* Quaternion(Vector3.BACK, deg_to_rad(spread)) * Quaternion(Vector3.RIGHT, deg_to_rad(curl))


func _thumb_cost(skel: Skeleton3D, bones: Array[int], root: Transform3D, angles: PackedFloat32Array,
		center: Vector3, axis: Vector3, radius: float, index_line: Array[Vector3]) -> float:
	var parent := root
	var cost := 0.0
	var tip := Vector3.ZERO
	for k in 3:
		var x := parent * Transform3D(Basis(_thumb_quat(skel, bones[k], angles[k * 2], angles[k * 2 + 1])),
				skel.get_bone_rest(bones[k]).origin)
		var end := skel.get_bone_rest(bones[k + 1]).origin if k < 2 else Vector3(0.0, TIP_M, 0.0)
		for t: float in [0.33, 0.66, 1.0]:
			var q := x * (end * t)
			cost += pow(maxf(0.0, radius + ENEMY_THUMB_SEG_M[k] + ENEMY_GAP_M - _to_axis(q, center, axis)) / 0.003, 2.0)
		tip = x * end
		parent = x
	var near := INF
	for i in [0, 1, 3, 4]:
		near = minf(near, tip.distance_to(Geometry3D.get_closest_point_to_segment(tip, index_line[i], index_line[i + 1])))
	cost += pow(maxf(0.0, near - ENEMY_SEG_RADIUS_M[1] - ENEMY_THUMB_RADIUS_M * 0.7) / 0.003, 2.0)
	for a in angles:
		cost += pow(a / 90.0, 2.0) * 0.15
	return cost


## Promień rękojeści z siatki broni na wysokości `y` (przekrój, najszersza warstwa = oplot); `z` = przesunięcie osi.
func handle_radius(model: Node3D, y: float, z: float, fallback: float) -> float:
	var key := "%s/%.3f/%.3f" % [model.scene_file_path, y, z]
	var shared := not model.scene_file_path.is_empty()
	if shared and _radii.has(key):
		return _radii[key] if float(_radii[key]) > 0.0 else fallback
	var best := 0.0
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		var xf := Transform3D.IDENTITY
		var n: Node = mi
		while n != null and n != model:
			if n is Node3D:
				xf = (n as Node3D).transform * xf
			n = n.get_parent()
		for surface in mi.mesh.get_surface_count():
			var arrays := mi.mesh.surface_get_arrays(surface)
			var vert: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			if vert.is_empty() or mi.mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var idx := PackedInt32Array()
			if arrays[Mesh.ARRAY_INDEX] != null:
				idx = arrays[Mesh.ARRAY_INDEX]
			else:  # siatka bez indeksów: wierzchołki po trzy
				idx.resize(vert.size() - vert.size() % 3)
				for i in idx.size():
					idx[i] = i
			var lo := Vector2(9, 9)
			var hi := Vector2(-9, -9)
			for t in range(0, idx.size(), 3):
				for e in 3:
					var a := xf * vert[idx[t + e]]
					var b := xf * vert[idx[t + (e + 1) % 3]]
					if (a.y - y) * (b.y - y) < 0.0:
						var p := a.lerp(b, (y - a.y) / (b.y - a.y))
						lo = lo.min(Vector2(p.x, p.z - z))
						hi = hi.max(Vector2(p.x, p.z - z))
			var half := (hi - lo) * 0.5
			# Tylko przekroje rękojeści (bez jelca i ostrza, szerszych niż dłoń obejmie).
			if half.x > 0.006 and half.y > 0.006 and maxf(half.x, half.y) < 0.03:
				best = maxf(best, (half.x + half.y) * 0.5)
	if shared:
		_radii[key] = best
	return best if best > 0.0 else fallback


## Montaż, z którym poza (klipy, blok, kusza) prowadzi broń; holder dostaje potem układ z prawdziwego chwytu.
func _anim_mount(holder: Node3D) -> Transform3D:
	if not holder.has_meta(&"anim_mount"):
		holder.set_meta(&"anim_mount", holder.transform)
	return holder.get_meta(&"anim_mount")


func _player() -> PlayerController:
	return animator.get_parent() as PlayerController


func _arm_bones(skel: Skeleton3D, side: String) -> Array[int]:
	if _chest == -2:
		_chest = skel.find_bone("UpperChest")
	if not _arm_idx.has(side):
		var out: Array[int] = []
		for n in ["Shoulder", "UpperArm", "LowerArm", "Hand"]:
			out.append(skel.find_bone(side + n))
		_arm_idx[side] = out
	return _arm_idx[side]


## Układ dłoni (kość Hand) w przestrzeni szkieletu dla rękojeści `point` broni `weapon` i zmiennych v.
## style: fist (ostrze od strony kciuka), second (druga dłoń na drzewcu), stock (szyjka kolby), support (łoże).
func _hand_for(side: String, weapon: Transform3D, point: Vector3, radius: float, tilt: float, style: String,
		v: PackedFloat32Array) -> Transform3D:
	var s := 1.0 if side == "Right" else -1.0
	var w := weapon.basis.orthonormalized()
	var at := weapon * (point + Vector3(0.0, v[SLIDE], 0.0))
	# Kolumny: osie dłoni (X w poprzek, Y palce, Z wnętrze) wyrażone osiami broni.
	var local: Basis
	match style:
		"stock":
			local = Basis(w.y, w.z, w.x)
		"support":
			local = Basis(-w.y, -w.x, -w.z)
		_:
			# Jak montaż: ostrze w stronę kciuka, palce przeciwnie do krawędzi (+Z broni).
			# flip: druga dłoń podchwytem od dołu (kciuk ku głowicy), gdy tak leży nadgarstek.
			var x := w.y * s * (-1.0 if style == "flip" else 1.0)
			var y := -w.z
			local = Basis(x, y, x.cross(y))
	local = Basis(w.y, deg_to_rad(v[ROLL])) * local
	# Rękojeść biegnie skośnie przez dłoń: od strony kciuka wyżej.
	var t := deg_to_rad(tilt + v[TILT]) * s
	var hand_basis := local * Basis(Vector3.BACK, -t)
	var center := Vector3(0.0, PALM_Y_M, PALM_M + radius)
	return Transform3D(hand_basis, at - hand_basis * center)


func _place_hand(skel: Skeleton3D, side: String, weapon: Transform3D, point: Vector3, radius: float, tilt: float,
		cfg: Dictionary, first: bool, style: String) -> void:
	var bones := _arm_bones(skel, side)
	var shoulder := skel.get_bone_global_pose(bones[0])
	var a := skel.get_bone_global_pose(bones[1]).origin
	var b := skel.get_bone_global_pose(bones[2]).origin
	var c := skel.get_bone_global_pose(bones[3]).origin
	var l1 := a.distance_to(b)
	var l2 := b.distance_to(c)
	var s := 1.0 if side == "Right" else -1.0
	# Łokieć z klipu; w przestrzeni szkieletu postać patrzy w +Z, jej prawa strona to -X.
	var stock := style in ["stock", "support"]
	var pole := _pole(b - a, c - a, s, stock)
	# Widok z zewnątrz (przeciwnik, podgląd w oknie postaci): bark prawie bez przesunięcia.
	var fpp := _lens.is_finite()
	var room := 0.08 if fpp else 0.11
	var lo := PackedFloat32Array([0.0, -TILT_GIVE_DEG, -80.0, -room, -room, 0.0])
	var hi := PackedFloat32Array([0.0, TILT_GIVE_DEG, 80.0, room, room * 0.5, 0.0])
	# Stały obrót i pochylenie chwytu tej broni i dłoni (kusza z zewnątrz może mieć własny układ łoża).
	var key := "" if side == "Right" else "left_"
	var roll := float(cfg.get(key + "roll_deg", 0.0))
	if not fpp:
		roll = float(cfg.get(key + "roll_tpp_deg", roll))
	lo[ROLL] = roll
	hi[ROLL] = roll
	_base_roll[side] = roll
	tilt = float(cfg.get(key + "tilt_deg", tilt))
	match style:
		"support":
			lo[SLIDE] = -0.07
			hi[SLIDE] = 0.05
		"second":
			lo[SLIDE] = -float(cfg.get("slide_down", 0.04))
			hi[SLIDE] = float(cfg.get("slide_up", 0.05))
			lo[SWIVEL] = -SECOND_SWIVEL_DEG
			hi[SWIVEL] = SECOND_SWIVEL_DEG

	var v: PackedFloat32Array = _state.get(side, PackedFloat32Array())
	var iterations := 2  # dwa kroki na klatkę: nadąża za szybkimi ciosami
	if v.is_empty() or first:
		v = PackedFloat32Array([roll, 0.0, 0.0, 0.0, 0.0, 0.0])
		iterations = 24
	# Zakres obrotu z danych broni; z zewnątrz może być inny (miecz dwuręczny w FPP go nie potrzebuje).
	var swing := float(cfg.get("left_swing_deg", 0.0))
	if not fpp:
		swing = float(cfg.get("left_swing_tpp_deg", swing))
	if style == "second" and swing > 0.0:
		_swing_second(side, weapon, point, radius, tilt, style, v, a, l1, l2, pole, iterations > 2, swing)
		lo[ROLL] = v[ROLL]
		hi[ROLL] = v[ROLL]
	var current := _cost(side, weapon, point, radius, tilt, style, v, a, l1, l2, pole)
	for it in iterations:
		for k in v.size():
			if hi[k] - lo[k] <= 0.0:
				continue
			for dir: float in [1.0, -1.0]:
				var old := v[k]
				v[k] = clampf(old + STEP[k] * dir, lo[k], hi[k])
				var cost := _cost(side, weapon, point, radius, tilt, style, v, a, l1, l2, pole)
				if cost < current - 0.002:
					current = cost
					break
				v[k] = old
	_state[side] = v
	var hand := _hand_for(side, weapon, point, radius, tilt, style, v)
	var root := a + Vector3(v[SH_X] * s * -1.0, v[SH_Y], 0.0)
	var to := hand.origin - root
	# Poza zasięgiem ramienia: bark wysuwa się w stronę dłoni.
	var excess := to.length() - (l1 + l2) * 0.985
	if excess > 0.0:
		root += to.normalized() * excess
	shoulder.origin += root - a
	skel.set_bone_global_pose(bones[0], shoulder)
	a = skel.get_bone_global_pose(bones[1]).origin
	var elbow := _elbow(a, hand.origin, l1, l2, pole, v[SWIVEL] * s)
	SkeletonIKUtil.aim_bone(skel, bones[1], bones[2], elbow)
	SkeletonIKUtil.aim_bone(skel, bones[2], bones[3], hand.origin)
	# Skręt przedramienia w stronę dłoni (bez „skręconego cukierka” w nadgarstku).
	var low := skel.get_bone_global_pose(bones[2])
	var axis := (skel.get_bone_global_pose(bones[3]).origin - low.origin).normalized()
	var neutral := (low.basis * skel.get_bone_rest(bones[3]).basis).orthonormalized().x
	var want := hand.basis.x
	neutral -= axis * neutral.dot(axis)
	want -= axis * want.dot(axis)
	if neutral.length() > 0.2 and want.length() > 0.2:
		low.basis = Basis(axis, neutral.normalized().signed_angle_to(want.normalized(), axis) * 0.65) * low.basis
		skel.set_bone_global_pose(bones[2], low)
	var pose := skel.get_bone_global_pose(bones[3])
	pose.basis = hand.basis
	skel.set_bone_global_pose(bones[3], pose)


## Obrót drugiej dłoni i łokieć: przegląd siatki, potem ograniczony krok w stronę najlepszego (zmienia `v`).
func _swing_second(side: String, weapon: Transform3D, point: Vector3, radius: float, tilt: float, style: String,
		v: PackedFloat32Array, a: Vector3, l1: float, l2: float, pole: Vector3, at_once: bool, swing: float) -> void:
	var base := float(_base_roll.get(side, 0.0))
	var best := INF
	var best_roll := v[ROLL]
	var best_swivel := v[SWIVEL]
	var t := v.duplicate()
	for r in range(-8, 9):
		t[ROLL] = base + swing * r / 8.0
		var turn := t[ROLL] - v[ROLL]
		for k in range(-3, 4):
			t[SWIVEL] = SECOND_SWIVEL_DEG * k / 3.0
			var cost := _cost(side, weapon, point, radius, tilt, style, t, a, l1, l2, pole) \
					+ pow(turn / 150.0, 2.0) + pow((t[SWIVEL] - v[SWIVEL]) / 200.0, 2.0)
			if cost < best:
				best = cost
				best_roll = t[ROLL]
				best_swivel = t[SWIVEL]
	var delta := best_roll - v[ROLL]
	v[ROLL] += delta if at_once else clampf(delta, -SECOND_ROLL_STEP_DEG, SECOND_ROLL_STEP_DEG)
	v[SWIVEL] += (best_swivel - v[SWIVEL]) if at_once else clampf(best_swivel - v[SWIVEL], -STEP[SWIVEL], STEP[SWIVEL])


## Kierunek łokcia: z klipu, z przewagą w dół i na zewnątrz. Kusza: łokcie nisko (przyrządy odsłonięte).
func _pole(upper: Vector3, reach: Vector3, s: float, stock: bool) -> Vector3:
	var line := reach.normalized()
	var pole := upper - line * upper.dot(line)
	return pole.normalized() + (Vector3(-0.3 * s, -1.4, -0.2) if stock else Vector3(-0.6 * s, -0.8, -0.2))


func _elbow(a: Vector3, target: Vector3, l1: float, l2: float, pole: Vector3, swivel_deg: float) -> Vector3:
	return SkeletonIKUtil.middle_joint(a, target, l1, l2, pole, swivel_deg, 0.01, 0.002)


## Koszt układu: załamanie nadgarstka przede wszystkim, potem nienaturalne ułożenie ręki i zasłanianie obiektywu.
func _cost(side: String, weapon: Transform3D, point: Vector3, radius: float, tilt: float, style: String,
		v: PackedFloat32Array, a: Vector3, l1: float, l2: float, pole: Vector3) -> float:
	var s := 1.0 if side == "Right" else -1.0
	var hand := _hand_for(side, weapon, point, radius, tilt, style, v)
	var root := a + Vector3(v[SH_X] * s * -1.0, v[SH_Y], 0.0)
	var to := hand.origin - root
	var excess := maxf(0.0, to.length() - (l1 + l2) * 0.985)
	if excess > 0.0:
		root += to.normalized() * excess
	var elbow := _elbow(root, hand.origin, l1, l2, pole, v[SWIVEL] * s)
	var bend := (hand.origin - elbow).angle_to(hand.basis.y)
	var cost := pow(bend / deg_to_rad(32.0), 2.0)
	cost += pow(maxf(0.0, bend - deg_to_rad(50.0)) / deg_to_rad(10.0), 2.0)
	cost += pow(v[TILT] / 28.0, 2.0) * 0.3 + pow(v[SWIVEL] / 70.0, 2.0) * 0.25
	cost += (pow(v[SH_X], 2.0) + pow(v[SH_Y], 2.0)) * 12.0 + pow(excess / 0.06, 2.0)
	cost += pow(v[SLIDE] / 0.06, 2.0) * 0.2
	var drop := 0.16 if style in ["stock", "support"] else 0.02
	cost += pow(maxf(0.0, elbow.y - root.y + drop) / 0.1, 2.0)
	if _lens.is_finite():
		for k in [0.0, 0.34, 0.67]:
			var near := maxf(0.0, LENS_CLEAR_M - _lens.distance_to(elbow.lerp(hand.origin, k)))
			cost += pow(near / 0.12, 2.0)
	return cost
