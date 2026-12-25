class_name CrossbowFppModifier
extends SkeletonModifier3D

## Poza kuszy w FPP (23.12). Kusza jest ustawiana w układzie KAMERY (biodro, celowanie, przeładowanie),
## a obie ręce idą za nią dwukostnym IK. Układ dłoni względem broni pochodzi z bieżącego klipu, więc
## klipy przeładowania i strzału dalej poruszają rękami, ale nie wciągają kuszy w obiektyw.
## Działa po TransitionSmootherze (dodany później). Pozy: data/weapons.json → crossbow.fpp,
## punkty w metrach w układzie kamery (+X prawo, +Y góra, -Z przód): tip = grot bełtu, nock = osada bełtu.
## TODO(blocker: B150): pozy, odrzut i rozciągnięcie barków do akceptacji użytkownika.

const RELOAD_BLEND_SEC: float = 0.22
const RECOIL_DECAY: float = 11.0
const RECOIL_BACK_M: float = 0.035
const RECOIL_PITCH_DEG: float = 2.5
const DIP_DROP_M: float = 0.3
const ARM_REACH: float = 0.97
## Płynne wejście i zejście nakładki (zmiana broni, śmierć), żeby ręce nie przeskakiwały.
const FADE_SEC: float = 0.3
## Po uniku dłoń podpierająca jeszcze przez chwilę trzyma ostatni układ (klip uniku wygasa).
const EVADE_HOLD_SEC: float = 0.4
## Największa zmiana układu lewej dłoni względem kuszy w jednej klatce.
const REL_STEP_M: float = 0.09

var player: PlayerController = null
var controller: Node = null
var animator: CharacterAnimator = null

var _reload_w: float = 0.0
var _recoil: float = 0.0
var _rel_left: Transform3D = Transform3D.IDENTITY
var _has_rel: bool = false
var _weight: float = 0.0
var _evade_hold: float = 0.0
## Ostatnie cele dłoni w układzie kamery (zejście nakładki po schowaniu kuszy).
var _last_right: Transform3D = Transform3D.IDENTITY
var _last_left: Transform3D = Transform3D.IDENTITY
## Układ modelu kuszy (świat) z ostatniej klatki — diagnostyka i testy.
var last_weapon_world: Transform3D = Transform3D.IDENTITY
var applied: bool = false

var _bones: Dictionary = {}  # nazwa kości -> indeks
var _model: Node3D = null  # model, dla którego znaleziono punkty poniżej
var _muzzle: Node3D = null
var _nock: Node3D = null


func _bone(skel: Skeleton3D, n: String) -> int:
	if not _bones.has(n):
		_bones[n] = skel.find_bone(n)
	return _bones[n]


func kick() -> void:
	_recoil = 1.0


func _process(delta: float) -> void:
	var reloading := controller != null and bool(controller.get("reloading"))
	_reload_w = move_toward(_reload_w, 1.0 if reloading else 0.0, delta / RELOAD_BLEND_SEC)
	_recoil *= exp(-RECOIL_DECAY * delta)
	_evade_hold = maxf(0.0, _evade_hold - delta)
	if animator != null and animator.current_priority == CharacterAnimator.P_EVADE:
		_evade_hold = EVADE_HOLD_SEC
	_weight = move_toward(_weight, 1.0 if _wanted() else 0.0, delta / FADE_SEC)


func _wanted() -> bool:
	return _holder() != null and player != null and not player.is_dead \
			and animator != null and not animator.is_weapon_holstered()


func _holder() -> Node3D:
	if controller == null or not bool(controller.call("is_ranged_equipped")):
		return null
	var h: Variant = controller.get("_right_weapon_node")
	if not is_instance_valid(h) or not (h as Node3D).visible or (h as Node3D).get_child_count() == 0:
		return null
	return h as Node3D


static func _cfg_vec(cfg: Dictionary, pose: String, key: String, fallback: Vector3) -> Vector3:
	var v: Variant = (cfg.get(pose, {}) as Dictionary).get(key)
	if v is Array and (v as Array).size() == 3:
		return Vector3(float(v[0]), float(v[1]), float(v[2]))
	return fallback


## Układ modelu w kamerze: grot w tip, rowek od nock do tip, przechył roll_deg.
func _pose(cfg: Dictionary, pose: String, tip_model: Vector3, fwd_model: Vector3, tip_def: Vector3, nock_def: Vector3) -> Transform3D:
	var tip := _cfg_vec(cfg, pose, "tip", tip_def)
	var nock := _cfg_vec(cfg, pose, "nock", nock_def)
	var f := (tip - nock).normalized()
	var roll := deg_to_rad(float((cfg.get(pose, {}) as Dictionary).get("roll_deg", 0.0)))
	var up := (Vector3.UP - f * f.dot(Vector3.UP)).normalized().rotated(f, roll)
	# Model: przód = fwd_model (+Y), rowek na bełt w stronę -Z.
	var up_m := (Vector3.FORWARD - fwd_model * fwd_model.dot(Vector3.FORWARD)).normalized()
	var from := Basis(fwd_model.cross(up_m), fwd_model, up_m)
	var to := Basis(f.cross(up), f, up)
	var b := to * from.transposed()
	return Transform3D(b, tip - b * tip_model)


func _process_modification() -> void:
	applied = false
	var skel := get_skeleton()
	if skel == null or player == null or player.fpp_camera == null or player.fpp_camera.camera == null:
		return
	var cam: Camera3D = player.fpp_camera.camera
	var rh := _bone(skel, "RightHand")
	var lh := _bone(skel, "LeftHand")
	if rh < 0 or lh < 0:
		return
	var to_skel := skel.global_transform.affine_inverse() * cam.global_transform
	if not _wanted():
		# Kusza schowana: dłonie płynnie wracają z ostatniej pozy do klipu.
		_has_rel = false
		if _weight > 0.0 and player != null and not player.is_dead:
			_blend_arms(skel, to_skel, rh, lh)
		return
	var holder := _holder()
	var model := holder.get_child(0) as Node3D
	if model == null:
		return
	if model != _model or not is_instance_valid(_muzzle) or not is_instance_valid(_nock):
		_model = model
		_muzzle = model.find_child("Muzzle", true, false) as Node3D
		_nock = model.find_child("BoltNock", true, false) as Node3D
	var muzzle := _muzzle
	var nock := _nock
	if muzzle == null or nock == null:
		return

	# Montaż prowadzący broń (WeaponGripModifier przestawia holder na układ z prawdziwego chwytu).
	var mount: Transform3D = holder.get_meta(&"anim_mount", holder.transform) * model.transform
	var anim_weapon := skel.get_bone_global_pose(rh) * mount
	# Klip uniku nie jest klipem kuszy: dłoń podpierająca zostaje tam, gdzie trzymała łoże.
	var rel := anim_weapon.affine_inverse() * skel.get_bone_global_pose(lh)
	if not _has_rel:
		_rel_left = rel
		_has_rel = true
	elif _evade_hold <= 0.0:
		var step := _rel_left.origin.distance_to(rel.origin)
		_rel_left = _rel_left.interpolate_with(rel, minf(1.0, REL_STEP_M / maxf(step, 0.0001)))

	var cfg: Dictionary = WeaponDatabase.get_def(controller.get("equipped_weapon_id")).get("fpp", {})
	var fwd_m := (muzzle.position - nock.position).normalized()
	var tip_m := muzzle.position + fwd_m * float(cfg.get("bolt_tip_past_muzzle", 0.0415))
	var a := smoothstep(0.0, 1.0, float(controller.get("aim_weight")))
	var pose := _pose(cfg, "hip", tip_m, fwd_m, Vector3(0.11, -0.13, -0.86), Vector3(0.17, -0.19, -0.5))
	pose = pose.interpolate_with(_pose(cfg, "ads", tip_m, fwd_m, Vector3(0.0, -0.006, -0.9), Vector3(0.0, -0.04, -0.54)), a)
	pose = pose.interpolate_with(_pose(cfg, "reload", tip_m, fwd_m, Vector3(0.07, -0.09, -0.78), Vector3(0.14, -0.23, -0.48)),
		smoothstep(0.0, 1.0, _reload_w))

	# Odrzut po strzale (obrót wokół punktu chwytu) i cofnięcie.
	if _recoil > 0.001:
		var pivot := pose.origin
		var rot := Basis(Vector3.RIGHT, deg_to_rad(RECOIL_PITCH_DEG) * _recoil)
		pose = Transform3D(rot * pose.basis, pivot + Vector3(0.0, 0.0, RECOIL_BACK_M * _recoil))
	# Lekkie kołysanie z kroku (w celowaniu zerowe) i opuszczenie przy zmianie broni.
	pose.origin -= player.fpp_camera.head_bob_offset * 0.25 * (1.0 - a)
	var sm := animator.smoother
	if sm != null and sm.is_dipping():
		var s := sin(PI * sm.get_dip_progress())
		pose.origin.y -= DIP_DROP_M * s * s

	var target := to_skel * pose
	var from_cam := to_skel.affine_inverse()
	_last_right = from_cam * (target * mount.affine_inverse())
	_last_left = from_cam * (target * _rel_left)
	_blend_arms(skel, to_skel, rh, lh)
	last_weapon_world = skel.global_transform * target
	applied = true


## Dłonie między klipem a ostatnimi celami kuszy (waga _weight).
func _blend_arms(skel: Skeleton3D, to_skel: Transform3D, rh: int, lh: int) -> void:
	var w := smoothstep(0.0, 1.0, _weight)
	var right := skel.get_bone_global_pose(rh).interpolate_with(to_skel * _last_right, w)
	var left := skel.get_bone_global_pose(lh).interpolate_with(to_skel * _last_left, w)
	_solve_arm(skel, "Right", right, to_skel.basis * Vector3(0.7, -1.0, 0.25))
	_solve_arm(skel, "Left", left, to_skel.basis * Vector3(-0.7, -1.0, 0.25))


## Dwukostne IK; gdy cel jest poza zasięgiem, bark wysuwa się w jego stronę (bark jest za obiektywem).
func _solve_arm(skel: Skeleton3D, side: String, hand: Transform3D, pole: Vector3) -> void:
	var s := _bone(skel, side + "Shoulder")
	var u := _bone(skel, side + "UpperArm")
	var l := _bone(skel, side + "LowerArm")
	var h := _bone(skel, side + "Hand")
	if s < 0 or u < 0 or l < 0 or h < 0:
		return
	var upper := skel.get_bone_global_pose(u)
	var a := upper.origin.distance_to(skel.get_bone_global_pose(l).origin)
	var b := skel.get_bone_global_pose(l).origin.distance_to(skel.get_bone_global_pose(h).origin)
	var to := hand.origin - upper.origin
	var excess := to.length() - (a + b) * ARM_REACH
	if excess > 0.0:
		var sh := skel.get_bone_global_pose(s)
		sh.origin += to.normalized() * excess
		skel.set_bone_global_pose(s, sh)
		upper = skel.get_bone_global_pose(u)
	SkeletonIKUtil.aim_bone(skel, u, l, SkeletonIKUtil.middle_joint(upper.origin, hand.origin, a, b, pole))
	SkeletonIKUtil.aim_bone(skel, l, h, hand.origin)
	skel.set_bone_global_pose(h, hand)
