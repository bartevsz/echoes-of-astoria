class_name EnemyFootwork
extends RefCounted

## Kroki bojowe przeciwników przy prędkości wycofania (24.12, uwaga I1): w ośmiu kierunkach,
## twarzą do gracza. Klipy walk_back / strafe_* z pakietu mają ok. 0,4 m/s, więc przy szybszym ruchu stopy by jechały.
## Tu tułów, ręce i broń biorą postawę TPP broni (weapons.<broń>.tpp_idle_clip), a nogi liczy kinematyka odwrotna:
## w fazie podporu stopa cofa się względem ciała dokładnie z prędkością ruchu, w fazie przenoszenia wraca łukiem.
## Klipy powstają raz (wspólna biblioteka animacji), przy pierwszym przeciwniku, zwykle w puli przy wczytaniu świata.
## Liczby: data/ai_enemies.json → behaviour.footwork (TODO(blocker: B264)).

const LIB_META := &"enemy_footwork_ready"
const KEYS: Array[StringName] = [&"step_back", &"step_back_left", &"step_back_right", &"step_left", &"step_right",
	&"step_forward", &"step_forward_left", &"step_forward_right"]
const FALLBACK_SPEED := 2.4
const LEGS: Array[String] = ["Left", "Right"]


## Klucz kroku dla kierunku ruchu w osiach postaci (x: prawo, y: tył); &"" = brak ruchu.
static func key_for(local: Vector2) -> StringName:
	if local.length_squared() < 0.0001:
		return &""
	var back := rad_to_deg(atan2(absf(local.x), local.y))  # 0 = tył, 90 = bok, 180 = przód
	if back < 25.0:
		return &"step_back"
	if back > 155.0:
		return &"step_forward"
	var side := "right" if local.x > 0.0 else "left"
	return StringName(("step_back_" if back < 68.0 else ("step_" if back < 112.0 else "step_forward_")) + side)


static func clip_name(weapon: String, key: StringName) -> String:
	return "Footwork_%s_%s" % [weapon, key]


## Dokłada klipy do biblioteki (raz) i wpisuje je do słowników zachowań tej postaci.
static func setup(an: CharacterAnimator, cfg: Dictionary) -> void:
	if an == null or an.anim_player == null or an.skeleton == null:
		return
	var lib := an.anim_player.get_animation_library(&"")
	if lib == null:
		return
	var weapons: Dictionary = an.anim_map.get("weapons", {})
	if not lib.has_meta(LIB_META):
		lib.set_meta(LIB_META, true)
		for w: String in weapons:
			var idle := String((weapons[w] as Dictionary).get("tpp_idle_clip", ""))
			if not an.has_clip(idle):
				continue
			var guard := _sample(an.skeleton, lib.get_animation(idle))
			for key in KEYS:
				lib.add_animation(clip_name(w, key), _build(an.skeleton, lib.get_animation(idle), guard, key, cfg))
	if not an.anim_map.has("behaviour_clips"):
		an.anim_map["behaviour_clips"] = {}
	if not an.anim_map.has("behaviour_meta"):
		an.anim_map["behaviour_meta"] = {}
	for w: String in weapons:
		for key in KEYS:
			var clip := clip_name(w, key)
			if an.has_clip(clip):
				(an.anim_map["behaviour_clips"] as Dictionary)["%s@%s" % [key, w]] = [clip]
				(an.anim_map["behaviour_meta"] as Dictionary)[clip] = {"loop": true, "weapon_safe": true, "speed": speed_of(key, cfg), "weapon": w}


static func _dir_cfg(key: StringName, cfg: Dictionary) -> Dictionary:
	var section := "back"
	if key == &"step_left" or key == &"step_right":
		section = "side"
	elif String(key).begins_with("step_forward"):
		section = "forward"
	return cfg.get(section, {}) as Dictionary


## Prędkość, przy której klip nie ślizga stóp [m/s].
static func speed_of(key: StringName, cfg: Dictionary) -> float:
	return float(_dir_cfg(key, cfg).get("speed", FALLBACK_SPEED))


## Kierunek ruchu w osiach szkieletu (przód +Z, lewa strona +X).
static func _skeleton_dir(key: StringName) -> Vector3:
	match key:
		&"step_back_left":
			return Vector3(1.0, 0.0, -1.0).normalized()
		&"step_back_right":
			return Vector3(-1.0, 0.0, -1.0).normalized()
		&"step_left":
			return Vector3(1.0, 0.0, 0.0)
		&"step_right":
			return Vector3(-1.0, 0.0, 0.0)
		&"step_forward":
			return Vector3(0.0, 0.0, 1.0)
		&"step_forward_left":
			return Vector3(1.0, 0.0, 1.0).normalized()
		&"step_forward_right":
			return Vector3(-1.0, 0.0, 1.0).normalized()
	return Vector3(0.0, 0.0, -1.0)


## Pozy lokalne kości w chwili 0 klipu (kości bez ścieżki: spoczynek).
static func _sample(sk: Skeleton3D, anim: Animation) -> Array[Transform3D]:
	var out: Array[Transform3D] = []
	for i in sk.get_bone_count():
		out.append(sk.get_bone_rest(i))
	for t in anim.get_track_count():
		var path := anim.track_get_path(t)
		if path.get_subname_count() == 0:
			continue
		var b := sk.find_bone(String(path.get_subname(0)))
		if b < 0:
			continue
		if anim.track_get_type(t) == Animation.TYPE_ROTATION_3D:
			out[b].basis = Basis(anim.rotation_track_interpolate(t, 0.0))
		elif anim.track_get_type(t) == Animation.TYPE_POSITION_3D:
			out[b].origin = anim.position_track_interpolate(t, 0.0)
	return out


static func _global(sk: Skeleton3D, pose: Array[Transform3D], bone: int) -> Transform3D:
	var g := pose[bone]
	var p := sk.get_bone_parent(bone)
	while p >= 0:
		g = pose[p] * g
		p = sk.get_bone_parent(p)
	return g


static func _build(sk: Skeleton3D, idle: Animation, guard: Array[Transform3D], key: StringName, cfg: Dictionary) -> Animation:
	var dc := _dir_cfg(key, cfg)
	var speed := speed_of(key, cfg)
	var cycle := float(dc.get("cycle_sec", 0.56))
	var duty := clampf(float(dc.get("duty", 0.5)), 0.3, 0.7)
	var lift := float(dc.get("lift", 0.09))
	var crouch := float(dc.get("crouch", 0.05))
	var bob := float(dc.get("bob", 0.018))
	var lean := deg_to_rad(float(dc.get("lean_deg", 4.0)))
	var sway := deg_to_rad(float(dc.get("sway_deg", 4.0)))
	var stance_scale := float(dc.get("stance_scale", 0.7))
	var frames := maxi(8, int(cfg.get("keys", 16)))
	var dir := _skeleton_dir(key)
	var amp := speed * cycle * duty * 0.5

	var hips := sk.find_bone("Hips")
	var spine := sk.find_bone("Spine")
	var tracks := {}
	var out := Animation.new()
	out.length = cycle
	out.loop_mode = Animation.LOOP_LINEAR
	for t in idle.get_track_count():
		var path := idle.track_get_path(t)
		var ty := idle.track_get_type(t)
		if path.get_subname_count() == 0 or (ty != Animation.TYPE_ROTATION_3D and ty != Animation.TYPE_POSITION_3D):
			continue
		var b := sk.find_bone(String(path.get_subname(0)))
		if b < 0:
			continue
		var nt := out.add_track(ty)
		out.track_set_path(nt, path)
		tracks["%d:%d" % [b, ty]] = nt
	# Rytm: przy ruchu w bok pierwsza idzie noga po stronie kierunku.
	var lead := 0.0 if dir.x >= 0.0 else 0.5
	var foot0 := {}
	var foot_basis := {}
	for leg in LEGS:
		var g := _global(sk, guard, sk.find_bone(leg + "Foot"))
		foot0[leg] = Vector3(g.origin.x, g.origin.y, g.origin.z * stance_scale)
		foot_basis[leg] = g.basis
	for k in frames + 1:
		var u := float(k % frames) / float(frames)
		var time := cycle * float(k) / float(frames)
		var pose := guard.duplicate() as Array[Transform3D]
		# Biodra niżej, lekki ruch pionowy dwa razy na cykl, skręt za krokiem; kręgosłup oddaje skręt, broń zostaje na celu.
		var yaw := sin(TAU * (u + lead)) * sway
		pose[hips].origin.y -= crouch + bob * cos(2.0 * TAU * u)
		var hp := sk.get_bone_parent(hips)
		var pre := _global(sk, pose, hp).basis.orthonormalized() if hp >= 0 else Basis.IDENTITY
		var twist := pre.inverse() * Basis(Vector3.UP, yaw) * Basis(Vector3.UP.cross(dir).normalized(), -lean) * pre
		pose[hips].basis = twist * pose[hips].basis
		var hb := _global(sk, pose, hips).basis.orthonormalized()
		pose[spine].basis = hb.inverse() * Basis(Vector3.UP, -yaw) * hb * pose[spine].basis
		for leg in LEGS:
			var ph := fposmod(u + lead + (0.0 if leg == "Left" else 0.5), 1.0)
			var target: Vector3 = foot0[leg]
			var pitch := 0.0
			if ph < duty:
				# Podpór: stopa cofa się względem ciała ze stałą prędkością.
				target += dir * lerpf(amp, -amp, ph / duty)
			else:
				var s := (ph - duty) / (1.0 - duty)
				target += dir * lerpf(-amp, amp, s * s * (3.0 - 2.0 * s))
				target.y += lift * sin(PI * s)
				pitch = deg_to_rad(float(dc.get("toe_deg", 16.0))) * sin(PI * s)
			_solve_leg(sk, pose, leg, target, Basis(Vector3.RIGHT, pitch) * (foot_basis[leg] as Basis))
		for id: String in tracks:
			var b := int(id.get_slice(":", 0))
			if int(id.get_slice(":", 1)) == Animation.TYPE_ROTATION_3D:
				out.rotation_track_insert_key(tracks[id], time, pose[b].basis.get_rotation_quaternion())
			else:
				out.position_track_insert_key(tracks[id], time, pose[b].origin)
	return out


## Kinematyka odwrotna dwóch kości: kostka w `ankle`, kolano w dotychczasowej płaszczyźnie zgięcia, stopa z obrotem `foot`.
static func _solve_leg(sk: Skeleton3D, pose: Array[Transform3D], leg: String, ankle: Vector3, foot: Basis) -> void:
	var ul := sk.find_bone(leg + "UpperLeg")
	var ll := sk.find_bone(leg + "LowerLeg")
	var ft := sk.find_bone(leg + "Foot")
	var g_ul := _global(sk, pose, ul)
	var g_ll := g_ul * pose[ll]
	var g_ft := g_ll * pose[ft]
	var h := g_ul.origin
	var a := h.distance_to(g_ll.origin)
	var b := g_ll.origin.distance_to(g_ft.origin)
	var to := ankle - h
	var d := clampf(to.length(), absf(a - b) + 0.01, (a + b) * 0.998)
	var n := to.normalized()
	# Kolano zawsze w przód (+Z), lekko na zewnątrz jak w postawie broni.
	var pole := g_ll.origin - h
	pole = pole - n * pole.dot(n) + Vector3(0.0, 0.0, 0.05)
	pole = (pole - n * pole.dot(n)).normalized()
	var x := (a * a + d * d - b * b) / (2.0 * d)
	var knee := h + n * x + pole * sqrt(maxf(a * a - x * x, 0.0))
	var end := h + n * d
	var r1 := Basis(Quaternion((g_ll.origin - h).normalized(), (knee - h).normalized()))
	var ul_b := r1 * g_ul.basis
	var parent_b := _global(sk, pose, sk.get_bone_parent(ul)).basis
	pose[ul].basis = parent_b.inverse() * ul_b
	var ll_b := ul_b * pose[ll].basis
	var r2 := Basis(Quaternion((ll_b * pose[ft].origin).normalized(), (end - knee).normalized()))
	ll_b = r2 * ll_b
	pose[ll].basis = ul_b.inverse() * ll_b
	pose[ft].basis = ll_b.inverse() * foot
