class_name AttackBodyModifier
extends SkeletonModifier3D

## Praca całego ciała w atakach wręcz (klipy obracają tylko klatkę i ręce). Zamach: biodra i tułów cofają się
## od ciosu, ciężar na tylnej nodze, ugięte kolana. Uderzenie: biodra prowadzą, potem kręgosłup i klatka,
## ciężar na przednią nogę. Potem wybieg i powrót. Kierunek z toru dłoni w klipie (cięcie w bok, z góry,
## pchnięcie). Dłonie (więc broń, hitboxy i zasięgi) zostają dokładnie tam, gdzie dawał je klip; stopy też,
## tylna stopa trzyma miejsce w świecie przy kroku w przód. W marszu nogi biorą krok z lokomocji.
## Stoi przed WeaponGripModifier (ten sam przestawia się na koniec). Biblioteki klipów nie zmienia.
## Parametry: data/attack_body.json.

const DATA_PATH := "res://data/attack_body.json"
## Widok z oczu: te kości nie mogą wyjść przed miejsce z klipu (klatka i barki wchodziłyby w obiektyw).
const FPP_FRONT_BONES: Array[String] = ["Neck", "UpperChest", "LeftShoulder", "RightShoulder", "LeftUpperArm", "RightUpperArm"]
const LEG_BONES: Array[String] = ["UpperLeg", "LowerLeg", "Foot", "Toes"]

## Wyłącznik do pomiarów „przed/po”.
static var enabled: bool = true
static var _cfg: Dictionary = {}
## klip -> {x, down, fwd}: kierunek ruchu prawej dłoni w oknie trafienia.
static var _dirs: Dictionary = {}

var animator: CharacterAnimator = null
## Waga całej warstwy 0..1 i stan obwiedni (-1 zamach, +1 uderzenie) — do testów.
var weight: float = 0.0
var drive: float = 0.0
## Koszt ostatniego przeliczenia [µs].
var last_usec: int = 0

var _b: Dictionary = {}  # nazwa kości -> indeks
var _k: Vector3 = Vector3.ZERO  # biodra, kręgosłup, klatka
var _clip: String = ""
var _start: float = 0.0
var _pos: float = 0.0
var _dir: Dictionary = {}
var _weapon: String = ""
var _mult: float = 1.0
var _basic: bool = true
var _feet_world: Dictionary = {}
var _feet_out: Dictionary = {}  # ostatnio pokazane stopy (świat): nowy cios w łańcuchu nie przeskakuje
var _release: float = INF  # koniec okien trafienia bieżącego klipu
var _flurry_clip: bool = false
var _attacking: bool = false
var _rear: String = "Right"
var _walk_phase: float = 0.0
var _walk_w: float = 0.0
var _walk_clip: String = ""
var _walk_tracks: Array = []  # [kość, ścieżka]
var _limbs: Array[Dictionary] = []  # ręce i nogi: stałe wpisy, co klatkę zmienia się tylko goal i pole


static func config() -> Dictionary:
	if _cfg.is_empty():
		var f := FileAccess.open(DATA_PATH, FileAccess.READ)
		if f != null:
			_cfg = JSON.parse_string(f.get_as_text()) as Dictionary
	return _cfg


func _init() -> void:
	name = "AttackBody"


func _bone(skel: Skeleton3D, n: String) -> int:
	if not _b.has(n):
		_b[n] = skel.find_bone(n)
	return _b[n]


static func _smooth(u: float) -> float:
	var x := clampf(u, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)


## Obwiednia zamachu w czasie klipu: 0 → -1 (zamach) → +1 (uderzenie i wybieg) → 0.
static func envelope(pos: float, start: float, first: float, last: float, length: float) -> float:
	var c := config()
	var coil := start + (first - start) * float(c.get("coil_at", 0.6))
	var hit := first + (last - first) * float(c.get("drive_at", 0.6))
	var end := last + (length - last) * float(c.get("recover_keep", 0.8))
	if pos <= coil:
		return -_smooth((pos - start) / maxf(coil - start, 0.001))
	if pos <= hit:
		return -1.0 + 2.0 * _smooth((pos - coil) / maxf(hit - coil, 0.001))
	if pos <= last:
		return 1.0
	return 1.0 - _smooth((pos - last) / maxf(end - last, 0.001))


## Kierunek prawej dłoni od początku do końca okien trafienia (przestrzeń szkieletu: +X lewo, +Z przód).
func _swing_dir(skel: Skeleton3D, clip: String) -> Dictionary:
	if _dirs.has(clip):
		return _dirs[clip]
	var anim := animator.anim_player.get_animation(clip)
	var w := animator.get_hit_windows(clip)
	var out := {"x": 1.0, "down": 0.0, "fwd": 0.0}
	if anim != null and not w.is_empty():
		var tracks := {}
		for t in anim.get_track_count():
			var path := anim.track_get_path(t)
			if path.get_subname_count() > 0:
				tracks["%d/%s" % [anim.track_get_type(t), path.get_subname(0)]] = t
		var hand := _bone(skel, "RightHand")
		var d := _track_pose(skel, anim, tracks, hand, float((w[w.size() - 1] as Array)[1]) * anim.length).origin \
			- _track_pose(skel, anim, tracks, hand, float((w[0] as Array)[0]) * anim.length).origin
		out = {"x": clampf(d.x / 0.15, -1.0, 1.0), "down": clampf(-d.y / 0.2, 0.0, 1.0), "fwd": clampf(d.z / 0.2, 0.0, 1.0)}
	_dirs[clip] = out
	return out


func _track_pose(skel: Skeleton3D, anim: Animation, tracks: Dictionary, bone: int, t: float) -> Transform3D:
	var rest := skel.get_bone_rest(bone)
	var bone_name := skel.get_bone_name(bone)
	var q := rest.basis.get_rotation_quaternion()
	var o := rest.origin
	var rk := "%d/%s" % [Animation.TYPE_ROTATION_3D, bone_name]
	var pk := "%d/%s" % [Animation.TYPE_POSITION_3D, bone_name]
	if tracks.has(rk):
		q = anim.rotation_track_interpolate(tracks[rk], t)
	if tracks.has(pk):
		o = anim.position_track_interpolate(tracks[pk], t)
	var parent := skel.get_bone_parent(bone)
	var local := Transform3D(Basis(q), o)
	return _track_pose(skel, anim, tracks, parent, t) * local if parent >= 0 else local


## Klip, którym warstwa ma teraz sterować: {clip, charge, release}; puste = brak ataku.
func _attack_clip() -> Dictionary:
	if animator == null or animator.anim_player == null or not animator.is_playing_action_clip() \
			or animator.is_weapon_holstered() or animator.current_priority != CharacterAnimator.P_ATTACK:
		return {}
	var clip := animator.get_current_clip()
	var weapon := String(animator.transition_weapon)
	var w: Dictionary = (animator.anim_map.get("weapons", {}) as Dictionary).get(weapon, {})
	if not clip.is_empty() and clip == String(w.get("heavy_charge_clip", "")):
		return {"clip": clip, "charge": true, "release": String(w.get("heavy_release_clip", ""))}
	if clip.is_empty() or animator.get_hit_windows(clip).is_empty():
		return {}
	return {"clip": clip, "charge": false}


func _process_modification_with_delta(delta: float) -> void:
	var skel := get_skeleton()
	if skel == null or animator == null:
		return
	var dt := minf(delta, 0.1)
	if not enabled or not (config().get("weapons", {}) as Dictionary).has(String(animator.transition_weapon)):
		weight = 0.0
		_k = Vector3.ZERO
		_clip = ""
		return
	var attack := _attack_clip()
	if attack.is_empty() and weight <= 0.0:
		_clip = ""
		return
	var t0 := Time.get_ticks_usec()
	var c := config()
	var target := Vector3.ZERO
	_attacking = not attack.is_empty()
	if not attack.is_empty():
		var before := _clip
		target = _targets(skel, attack)
		if weight <= 0.0:
			_feet_out.clear()
		if weight <= 0.0 or before != _clip:
			_capture_feet(skel)
	var step := float(c.get("rate_per_sec", 14.0)) * dt
	_k = Vector3(move_toward(_k.x, target.x, step), move_toward(_k.y, target.y, step), move_toward(_k.z, target.z, step))
	weight = move_toward(weight, 0.0 if attack.is_empty() else 1.0, dt / maxf(float(c.get("fade_sec", 0.16)), 0.01))
	drive = _k.z
	_apply(skel, dt)
	last_usec = Time.get_ticks_usec() - t0


func _targets(skel: Skeleton3D, attack: Dictionary) -> Vector3:
	var clip := String(attack["clip"])
	var ap := animator.anim_player
	var pos := ap.current_animation_position
	var charge := bool(attack["charge"])
	_weapon = String(animator.transition_weapon)
	if clip != _clip or pos < _pos - 0.001:
		_clip = clip
		_start = pos
		var ref := String(attack.get("release", "")) if charge else clip
		_dir = _swing_dir(skel, ref)
		var windows := [] if charge else animator.get_hit_windows(clip)
		_release = INF if windows.is_empty() else float(windows[windows.size() - 1][1]) * ap.current_animation_length
		_flurry_clip = windows.size() > 1
		var key := animator.clip_key(clip)
		var wcfg: Dictionary = (animator.anim_map.get("weapons", {}) as Dictionary).get(_weapon, {})
		_basic = not (animator.anim_map.get("behaviour_meta", {}) as Dictionary).has(clip)
		var heavy := charge or clip.begins_with(String(wcfg.get("heavy_release_clip", "?")))
		_mult = float(config().get("heavy_mult" if heavy else "light_mult", 1.0))
		if not _basic:
			_mult *= float(config().get("behaviour_mult", 0.5))
			for s: String in config().get("behaviour_skip", []):
				if key.contains(s) or clip.to_lower().contains(s):
					_mult = 0.0
	_pos = pos
	if charge:
		# Napinanie: zamach narasta przez minimalny czas ładowania i trwa.
		var u := -_smooth(pos / MeleeWeaponController.MIN_HEAVY_CHARGE_SEC)
		return Vector3(u, u, u)
	var length := ap.current_animation_length
	var w := animator.get_hit_windows(clip)
	var leads: Dictionary = config().get("lead_sec", {})
	var speed := ap.speed_scale
	var out := Vector3.ZERO
	var i := 0
	for part: String in ["hips", "spine", "chest"]:
		var p := pos + float(leads.get(part, 0.0)) * speed
		if w.size() > 1:
			out[i] = _flurry(p, w, length)
		else:
			out[i] = envelope(p, _start, float(w[0][0]) * length, float(w[0][1]) * length, length)
		i += 1
	return out


## Seria (kilka okien): skręt na przemian, po jednym ruchu na każde pchnięcie.
func _flurry(pos: float, windows: Array, length: float) -> float:
	var prev_t := _start
	var prev_v := 0.0
	for i in windows.size():
		var mid := (float(windows[i][0]) + float(windows[i][1])) * 0.5 * length
		var v := 1.0 if i % 2 == 0 else -0.6
		if i == 0:
			if pos <= mid:
				return envelope(pos, _start, float(windows[0][0]) * length, mid, length)
		elif pos <= mid:
			return lerpf(prev_v, v, _smooth((pos - prev_t) / maxf(mid - prev_t, 0.001)))
		prev_t = mid
		prev_v = v
	return prev_v * (1.0 - _smooth((pos - prev_t) / maxf(length - prev_t, 0.001)))


func _capture_feet(skel: Skeleton3D) -> void:
	_feet_world.clear()
	var z := {}
	for side: String in ["Left", "Right"]:
		var p := skel.get_bone_global_pose(_bone(skel, side + "Foot")).origin
		_feet_world[side] = _feet_out.get(side, skel.global_transform * p)
		z[side] = p.z
	_rear = "Right" if float(z["Right"]) <= float(z["Left"]) else "Left"


func _turn(skel: Skeleton3D, bone: int, rot: Basis, move: Vector3 = Vector3.ZERO) -> void:
	var t := skel.get_bone_global_pose(bone)
	t.basis = rot * t.basis
	t.origin += move
	skel.set_bone_global_pose(bone, t)


## Wektor od linii początek–koniec do stawu środkowego (strona, w którą zgina się kończyna).
func _bend(skel: Skeleton3D, upper: int, lower: int, end: int) -> Vector3:
	var a := skel.get_bone_global_pose(upper).origin
	var mid := skel.get_bone_global_pose(lower).origin - a
	var line := (skel.get_bone_global_pose(end).origin - a).normalized()
	return mid - line * mid.dot(line)


## Wpisy kończyn budowane raz; false, gdy szkielet nie ma którejś kości.
func _limbs_ready(skel: Skeleton3D) -> bool:
	if _limbs.is_empty():
		for s: String in ["Left", "Right"]:
			for chain: Array in [["UpperLeg", "LowerLeg", "Foot"], ["UpperArm", "LowerArm", "Hand"]]:
				_limbs.append({"side": s, "leg": chain[2] == "Foot", "u": _bone(skel, s + String(chain[0])),
					"l": _bone(skel, s + String(chain[1])), "e": _bone(skel, s + String(chain[2])),
					"goal": Transform3D.IDENTITY, "pole": Vector3.ZERO})
	for limb: Dictionary in _limbs:
		if int(limb["u"]) < 0 or int(limb["l"]) < 0 or int(limb["e"]) < 0:
			return false
	return true


func _apply(skel: Skeleton3D, dt: float) -> void:
	var owner_body := animator.get_parent() as PlayerController
	var walk := _walk_amount(owner_body)
	_walk_w = move_toward(_walk_w, walk.x, dt * 6.0)
	var w := weight
	var p: Dictionary = (config().get("weapons", {}) as Dictionary).get(_weapon, {})
	if p.is_empty() or w <= 0.001:
		return
	var fpp: Dictionary = config().get("fpp", {}) if not animator.third_person else {}
	var x := float(_dir.get("x", 1.0))
	var down := float(_dir.get("down", 0.0))
	var fwd := float(_dir.get("fwd", 0.0))
	var side := -1.0 if x < -0.3 else 1.0
	var yaw_amount := side * (1.0 if _flurry_clip else maxf(absf(x), 0.55)) * w * _mult * float(fpp.get("yaw", 1.0))
	var yaw_h := deg_to_rad(float(p["hips_yaw"])) * yaw_amount * _k.x
	var yaw_s := deg_to_rad(float(p["spine_yaw"])) * yaw_amount * _k.y
	var yaw_c := deg_to_rad(float(p["chest_yaw"])) * yaw_amount * _k.z
	# Pochylenie (+ do przodu): odchylenie przy zamachu z góry, skłon w uderzeniu z góry i w pchnięciu.
	var pitch_amp := deg_to_rad(float(p["pitch"])) * w * _mult * float(fpp.get("pitch", 1.0))
	var pitch := pitch_amp * _k.y * (0.3 + 0.7 * (down if _k.y < 0.0 else maxf(down, fwd)))
	var strength := w * _mult
	var crouch := float(p["crouch"]) * strength * float(fpp.get("crouch", 1.0)) * (0.55 * absf(_k.x) + 0.45 * maxf(_k.x, 0.0))
	var shift := float(p["shift"]) * strength * _k.x
	var offset := Vector3(side * shift * 0.4, -crouch, shift * float(fpp.get("shift", 1.0)))

	# Stan z klipu: dłonie i stopy zostają w tych miejscach.
	if not _limbs_ready(skel):
		return
	var limbs := _limbs
	for limb: Dictionary in limbs:
		limb["goal"] = skel.get_bone_global_pose(limb["e"])
		limb["pole"] = _bend(skel, limb["u"], limb["l"], limb["e"])
	if _walk_w > 0.001:
		_blend_walk(skel, owner_body, walk.y, dt)
		for limb: Dictionary in limbs:
			if bool(limb["leg"]):
				limb["goal"] = skel.get_bone_global_pose(limb["e"])  # waga kroku jest już w _blend_walk
	_move_feet(skel, limbs, owner_body)

	var front: Array = []
	if not animator.third_person:
		for n: String in FPP_FRONT_BONES:
			front.append(skel.get_bone_global_pose(_bone(skel, n)).origin)
	var neck := _bone(skel, "Neck")
	var neck_basis := skel.get_bone_global_pose(neck).basis if neck >= 0 else Basis.IDENTITY
	var hips := _bone(skel, "Hips")
	_turn(skel, hips, Basis(Vector3.UP, yaw_h), offset)
	var turned := Basis(Vector3.UP, yaw_h + yaw_s)
	_turn(skel, _bone(skel, "Spine"), Basis(turned * Vector3.RIGHT, pitch * 0.6) * Basis(Vector3.UP, yaw_s))
	var all := Basis(Vector3.UP, yaw_h + yaw_s + yaw_c)
	_turn(skel, _bone(skel, "Chest"), Basis(all * Vector3.RIGHT, pitch * 0.4) * Basis(Vector3.UP, yaw_c))
	# Głowa dalej patrzy tam, gdzie w klipie.
	if neck >= 0:
		var n := skel.get_bone_global_pose(neck)
		n.basis = neck_basis
		skel.set_bone_global_pose(neck, n)

	if not front.is_empty():
		var ahead := 0.0
		for i in front.size():
			var at := skel.get_bone_global_pose(_bone(skel, FPP_FRONT_BONES[i])).origin
			ahead = maxf(ahead, at.z - (front[i] as Vector3).z)
		if ahead > 0.0:
			_turn(skel, hips, Basis.IDENTITY, Vector3(0.0, 0.0, -ahead))

	# Nogi: biodra niżej, gdy stopa byłaby poza zasięgiem.
	var drop := 0.0
	for limb: Dictionary in limbs:
		if not bool(limb["leg"]):
			continue
		var a := skel.get_bone_global_pose(limb["u"]).origin
		var reach := a.distance_to(skel.get_bone_global_pose(limb["l"]).origin) \
			+ skel.get_bone_global_pose(limb["l"]).origin.distance_to(skel.get_bone_global_pose(limb["e"]).origin)
		var d := a - (limb["goal"] as Transform3D).origin
		var flat := Vector2(d.x, d.z).length()
		drop = maxf(drop, d.y - sqrt(maxf(reach * reach * 0.9999 - flat * flat, 0.0)))
	if drop > 0.0:
		_turn(skel, hips, Basis.IDENTITY, Vector3(0.0, -minf(drop, 0.2), 0.0))
	for limb: Dictionary in limbs:
		if bool(limb["leg"]):
			SkeletonIKUtil.solve(skel, limb["u"], limb["l"], limb["e"], limb["goal"], (limb["pole"] as Vector3) + Vector3(0.0, 0.0, 0.05), 0.00001)
		else:
			_reach_hand(skel, limb)


## Dłoń wraca dokładnie tam, gdzie prowadził ją klip; gdy ramię nie sięga, wysuwa się bark.
func _reach_hand(skel: Skeleton3D, limb: Dictionary) -> void:
	var goal: Transform3D = limb["goal"]
	var a := skel.get_bone_global_pose(limb["u"]).origin
	var b := skel.get_bone_global_pose(limb["l"]).origin
	var reach := a.distance_to(b) + b.distance_to(skel.get_bone_global_pose(limb["e"]).origin)
	var to := goal.origin - a
	var excess := to.length() - reach * 0.999
	if excess > 0.0:
		var shoulder := _bone(skel, String(limb["side"]) + "Shoulder")
		_turn(skel, shoulder, Basis.IDENTITY, to.normalized() * excess)
	SkeletonIKUtil.solve(skel, limb["u"], limb["l"], limb["e"], goal, limb["pole"] as Vector3, 0.00001)


## Tylna stopa trzyma miejsce w świecie (krok w przód nie ciągnie jej po ziemi), przednia unosi się w kroku.
func _move_feet(skel: Skeleton3D, limbs: Array, body: PlayerController) -> void:
	if body == null or not _basic or _feet_world.is_empty():
		return
	var world_to_skel := skel.global_transform.affine_inverse()
	var speed := Vector2(body.velocity.x, body.velocity.z).length()
	var lift := clampf((speed - 0.4) / 1.2, 0.0, 1.0) * float(config().get("step_lift", 0.08)) * weight * (1.0 - _walk_w)
	for limb: Dictionary in limbs:
		if not bool(limb["leg"]):
			continue
		var goal: Transform3D = limb["goal"]
		if String(limb["side"]) == _rear:
			var locked := world_to_skel * (_feet_world[_rear] as Vector3)
			var drag := (locked - goal.origin) * Vector3(1.0, 0.0, 1.0)
			drag = drag.limit_length(float(config().get("foot_drag_max", 0.25)))
			# Po wybiegu stopa dochodzi krokiem na swoje miejsce.
			# Przy rozpoczęciu przesunięcie jest zerowe, więc blokada od razu pełna (bez przeskoku).
			var after := _pos >= _release
			var hold := (1.0 - _walk_w) * (weight if not _attacking else (maxf(_k.x, 0.0) if after else 1.0))
			goal.origin += drag * hold
			if after:
				goal.origin.y += sin(PI * clampf(hold, 0.0, 1.0)) * 0.05
		else:
			goal.origin.y += lift
		limb["goal"] = goal
		_feet_out[limb["side"]] = skel.global_transform * goal.origin


## (waga kroku 0..1, prędkość marszu) — tylko gdy postać sama idzie (nie krok ciosu ani odrzut).
func _walk_amount(body: PlayerController) -> Vector2:
	if body == null:
		return Vector2.ZERO
	var intent := 0.0
	if body is EnemyCombatant:
		intent = (body as EnemyCombatant).ai.move.length()
	elif body.combat_input != null:
		intent = body.combat_input.get_move_vector().length()
	var speed := Vector2(body.velocity.x, body.velocity.z).length()
	if intent < 0.1:
		return Vector2(0.0, speed)
	var c := config()
	var from := float(c.get("walk_from", 0.3))
	return Vector2(clampf((speed - from) / maxf(float(c.get("walk_full", 1.2)) - from, 0.01), 0.0, 1.0), speed)


## Nogi z klipu chodu (odczyt ścieżek, bez zmian w bibliotece), faza wg przebytej drogi.
func _blend_walk(skel: Skeleton3D, body: PlayerController, speed: float, dt: float) -> void:
	var state: StringName = &"run" if speed > 3.0 else &"walk"
	var clip := animator.resolve_locomotion_clip(String(state))
	var anim := animator.anim_player.get_animation(clip) if animator.has_clip(clip) else null
	if anim == null or anim.length <= 0.01:
		return
	if clip != _walk_clip:
		_walk_clip = clip
		_walk_tracks.clear()
		for t in anim.get_track_count():
			var path := anim.track_get_path(t)
			if anim.track_get_type(t) != Animation.TYPE_ROTATION_3D or path.get_subname_count() == 0:
				continue
			var n := String(path.get_subname(0))
			for part in LEG_BONES:
				if n.ends_with(part) and skel.find_bone(n) >= 0:
					_walk_tracks.append([skel.find_bone(n), t])
	var back := body != null and (body.velocity.dot(body.global_transform.basis.z) > 0.3)
	var rate := speed / maxf(animator.get_gait_nominal_speed(state), 0.5)
	_walk_phase = fposmod(_walk_phase + dt * rate * (-1.0 if back else 1.0), anim.length)
	for t: Array in _walk_tracks:
		var bone: int = t[0]
		skel.set_bone_pose_rotation(bone, skel.get_bone_pose_rotation(bone).slerp(
			anim.rotation_track_interpolate(t[1], _walk_phase), _walk_w))
