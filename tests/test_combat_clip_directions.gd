extends GutTest

## Kierunek ciosów, postawy FPP, warstwa tułowia w ruchu i warianty ataków.
## Mierzymy BladeTip broni w dłoni w układzie gracza (-Z przód, +Y góra, +X prawo) w oknach trafień
## z data/anim_map.json na prawdziwej scenie gracza. Kamera FPP: (0, 1.56, -0.14), FOV 78°.

const CAM := Vector3(0.0, 1.56, -0.14)
const MAX_V_DEG := 39.0 + 10.0
const MAX_H_DEG := 65.0
const DAGGER_STABS := ["Dagger_Light_R", "Dagger_Light_01", "Dagger_Light_05"]
const WEAPONS := ["sword_1h", "sword_2h", "axe", "dagger"]
const ARM_BONES := ["RightUpperArm", "RightLowerArm", "RightHand", "LeftUpperArm", "LeftLowerArm", "LeftHand"]
const VS := Vector2(1152, 648)

var _player: PlayerController
var _ap: AnimationPlayer
var _body: CharacterAnimator
var _wc: MeleeWeaponController
var _stage: Node3D


func _setup() -> void:
	_stage = (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(_stage)
	await tree.physics_frame
	_player = _stage.get_node("Player") as PlayerController
	_player.set_physics_process(false)
	_wc = _player.weapon_controller
	_body = _player.body_animator
	_ap = _body.anim_player


func _teardown() -> void:
	_stage.queue_free()
	await tree.process_frame


func _seek(clip: String, frac: float) -> void:
	_ap.play(clip, 0.0)
	_ap.seek(_ap.get_animation(clip).length * clampf(frac, 0.0, 1.0), true)
	_ap.advance(0.0)
	_ap.pause()
	await tree.process_frame


func _sample(clip: String, frac: float, holder: Node3D) -> Dictionary:
	await _seek(clip, frac)
	var inv := _player.global_transform.affine_inverse()
	var t: Transform3D = inv * holder.global_transform
	var tip := holder.find_child("BladeTip", true, false) as Node3D
	return {"hand": t.origin, "tip": inv * tip.global_position, "edge": -t.basis.z.normalized(), "basis": t.basis.orthonormalized()}


func _in_view(tip: Vector3) -> bool:
	var c := tip - CAM
	return absf(rad_to_deg(atan2(c.y, -c.z))) <= MAX_V_DEG and absf(rad_to_deg(atan2(c.x, -c.z))) <= MAX_H_DEG


func _variants(base: String) -> Array:
	return (_body.anim_map.get("attack_variants", {}) as Dictionary).get(base, [base])


func _light_clips(weapon: String) -> Array:
	var out := []
	for base in _body.anim_map["weapons"][weapon]["light_clips"]:
		for v in _variants(String(base)):
			if not (v in out):
				out.append(v)
	return out


func _heavy_clips(weapon: String) -> Array:
	return _variants(String(_body.anim_map["weapons"][weapon]["heavy_release_clip"]))


func test_every_attack_variant_strikes_in_front() -> void:
	await _setup()
	var windows: Dictionary = _body.anim_map["hit_windows"]
	for weapon: String in WEAPONS:
		_wc.equip_weapon(StringName(weapon))
		await _settle()
		await tree.process_frame
		var lights := _light_clips(weapon)
		assert_eq(lights.size(), 5, "%s: 5 wariantów lekkiego ataku" % weapon)
		var heavies := _heavy_clips(weapon)
		assert_ge(heavies.size(), 3.0, "%s: ≥3 warianty ciężkiego ataku" % weapon)
		var clips: Array = lights + heavies
		if weapon == "sword_1h":
			clips.append("Parry_Counter")
		for clip: String in clips:
			assert_true(_ap.has_animation(clip), "klip %s istnieje" % clip)
			if not _ap.has_animation(clip):
				continue
			var wins: Array = windows.get(clip, [])
			assert_gt(wins.size(), 0.0, "okno trafienia dla %s" % clip)
			if clip.begins_with("Dagger_Heavy_Flurry4"):
				assert_eq(wins.size(), 4, "%s: 4 ciosy serii (O2)" % clip)
			for i in wins.size():
				var w0: float = wins[i][0]
				var w1: float = wins[i][1]
				assert_true(w0 >= 0.0 and w1 <= 1.0 and w0 < w1, "%s: poprawne okno %s" % [clip, wins[i]])
				var mid := (w0 + w1) * 0.5
				var holder: Node3D = _wc._right_weapon_node  # jeden sztylet (W4): bije tylko prawa ręka
				var label := "%s/%s okno %d" % [weapon, clip, i]
				var r: Dictionary = await _sample(clip, mid, holder)
				var tip: Vector3 = r.tip
				var hand: Vector3 = r.hand
				assert_lt(tip.z, -0.45, "%s: czubek przed postacią (z=%.2f)" % [label, tip.z])
				assert_true(_in_view(tip), "%s: czubek w kadrze kamery FPP %s" % [label, tip])
				if clip.contains("Thrust") or clip == "Sword1H_Light_05":
					assert_lt((tip - hand).normalized().z, -0.7, "%s: pchnięcie do przodu" % label)
				if weapon == "dagger" and (clip in DAGGER_STABS or (clip.begins_with("Dagger_Heavy") and i % 3 == 0)):
					assert_lt(tip.z, hand.z - 0.1, "%s: sztych przed pięścią" % label)
				if weapon == "axe":
					var r2: Dictionary = await _sample(clip, mid + 0.03, holder)
					var vel := ((r2.tip as Vector3) - tip).normalized()
					assert_gt((r.edge as Vector3).dot(vel), 0.3, "%s: krawędź topora w kierunku ruchu" % label)
					# O1: topór tnie, nie dźga — czubek nie porusza się wzdłuż trzonka.
					assert_lt(absf(vel.dot((tip - hand).normalized())), 0.7, "%s: cięcie, nie pchnięcie (O1)" % label)
				for k in 5:
					var f := lerpf(w0, w1, k / 4.0)
					var s: Dictionary = await _sample(clip, f, holder)
					assert_lt((s.hand as Vector3).z, 0.1, "%s f=%.2f: dłoń przed tułowiem" % [label, f])
	await _teardown()


func test_axe_overhead_and_slash_shape() -> void:
	await _setup()
	var windows: Dictionary = _body.anim_map["hit_windows"]
	_wc.equip_weapon(&"axe")
	await _settle()
	await tree.process_frame
	var axe: Node3D = _wc._right_weapon_node
	var aw: Array = windows["Axe_Heavy_Overhead"][0]
	var am := (float(aw[0]) + float(aw[1])) * 0.5
	var start: Dictionary = await _sample("Axe_Heavy_Overhead", 0.0, axe)
	assert_gt((start.tip as Vector3).y, 1.8, "topór startuje nad głową")
	var a1: Dictionary = await _sample("Axe_Heavy_Overhead", am, axe)
	var a2: Dictionary = await _sample("Axe_Heavy_Overhead", am + 0.03, axe)
	var at: Vector3 = a1.tip
	assert_gt(at.y, 0.6, "topór: czubek w oknie nie niżej niż 0.6")
	assert_lt(at.y, 1.4, "topór: czubek w oknie niżej niż 1.4")
	assert_lt(at.z, -0.6, "topór: cios przed postacią")
	var vel := ((a2.tip as Vector3) - at).normalized()
	assert_lt(vel.y, -0.5, "topór: ostrze leci w dół")
	assert_gt((a1.edge as Vector3).dot(vel), 0.7, "topór: krawędź w kierunku ruchu, nie trzonek")
	# Cięcie 2H z prawej: czubek przechodzi przed kamerą z prawej na lewą.
	var sw: Array = windows["TwoHand_Light_03"][0]
	var s0: Dictionary = await _sample("TwoHand_Light_03", float(sw[0]), axe)
	var s1: Dictionary = await _sample("TwoHand_Light_03", float(sw[1]), axe)
	assert_gt((s0.tip as Vector3).x, (s1.tip as Vector3).x + 0.3, "cięcie przechodzi z prawej na lewą")
	await _teardown()


## Skręt broni wokół osi trzonka (oś Y oprawki) między próbkami co 0,1 s.
func test_wrist_does_not_spin_and_2h_keeps_both_hands() -> void:
	await _setup()
	var sk := _body.skeleton
	for weapon: String in WEAPONS:
		_wc.equip_weapon(StringName(weapon))
		await _settle()
		await tree.process_frame
		var holder: Node3D = _wc._right_weapon_node
		for clip: String in _light_clips(weapon) + _heavy_clips(weapon):
			var length := _ap.get_animation(clip).length
			var steps := maxi(int(ceil(length / 0.1)), 2)
			var prev: Basis = (await _sample(clip, 0.0, holder)).basis
			var total := 0.0
			for k in range(1, steps + 1):
				var cur: Basis = (await _sample(clip, float(k) / steps, holder)).basis
				var q := (prev.inverse() * cur).get_rotation_quaternion()
				var twist := absf(rad_to_deg(2.0 * atan2(q.y, q.w)))
				twist = minf(twist, 360.0 - twist)
				assert_lt(twist, 35.0, "%s: skręt nadgarstka %.0f°/0,1 s" % [clip, twist])
				total += twist
				prev = cur
				if weapon == "sword_2h" or weapon == "axe":
					var rh := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("RightHand")).origin
					var lh := sk.global_transform * sk.get_bone_global_pose(sk.find_bone("LeftHand")).origin
					assert_le(rh.distance_to(lh), 0.30, "%s f=%d: obie dłonie na trzonku (%.2f m)" % [clip, k, rh.distance_to(lh)])
			if clip in _light_clips(weapon):
				assert_lt(total, 75.0, "%s: łączny skręt %.0f° < 75°" % [clip, total])
	await _teardown()


func test_variant_pick_never_repeats_recent_and_covers_all() -> void:
	await _setup()
	_body.set_rng_seed(1234)
	var variants: Dictionary = _body.anim_map["attack_variants"]
	var history := int(_body.anim_map.get("attack_variant_history", 2))
	for base: String in variants:
		var opts: Array = variants[base]
		var seen := {}
		var last: Array = []
		for i in 50:
			var v := _body.pick_attack_variant(base, opts)
			var keep := mini(history, opts.size() - 1)
			assert_false(v in last.slice(maxi(last.size() - keep, 0)), "%s: %s nie powtarza ostatnich %d" % [base, v, keep])
			last.append(v)
			seen[v] = true
		assert_eq(seen.size(), opts.size(), "%s: w 50 losowaniach wszystkie warianty" % base)
	for weapon: String in WEAPONS:
		var c := _body.pick_light_attack_clip(StringName(weapon))
		assert_true(_body.has_clip(c), "pick_light_attack_clip(%s) = %s istnieje" % [weapon, c])
	await _teardown()


func _arm_rotations() -> Dictionary:
	var sk := _body.skeleton
	var out := {}
	for b: String in ARM_BONES:
		out[b] = sk.get_bone_pose_rotation(sk.find_bone(b))
	return out


func _max_angle_deg(a: Dictionary, b: Dictionary) -> float:
	var m := 0.0
	for k in a:
		m = maxf(m, rad_to_deg((a[k] as Quaternion).angle_to(b[k] as Quaternion)))
	return m


func test_variants_start_and_end_in_guard_pose() -> void:
	await _setup()
	for weapon: String in WEAPONS:
		var idle := String(_body.anim_map["weapons"][weapon]["idle_clip"])
		await _seek(idle, 0.0)
		var guard := _arm_rotations()
		for v: String in _light_clips(weapon):
			await _seek(v, 0.0)
			assert_lt(_max_angle_deg(_arm_rotations(), guard), 4.0, "%s: początek = garda %s" % [v, idle])
			await _seek(v, 1.0)
			assert_lt(_max_angle_deg(_arm_rotations(), guard), 4.0, "%s: koniec = garda %s" % [v, idle])
		for v: String in _heavy_clips(weapon):
			await _seek(v, 1.0)
			assert_lt(_max_angle_deg(_arm_rotations(), guard), 4.0, "%s: koniec = garda %s" % [v, idle])
	await _teardown()


func _weapon_metrics(cam: Camera3D, n: Node3D) -> Dictionary:
	var inv := cam.global_transform.affine_inverse()
	var f := 0.5 * VS.y / tan(deg_to_rad(cam.fov) * 0.5)
	var pts := []
	for mi: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false):
		var a: AABB = mi.get_aabb()
		for k in 8:
			pts.append(inv * (mi.global_transform * a.get_endpoint(k)))
	var vis := 0
	var rmin := Vector2(1e9, 1e9)
	var rmax := -rmin
	for lc: Vector3 in pts:
		if lc.z >= -0.01:
			continue
		var sp := Vector2(VS.x * 0.5 + lc.x / -lc.z * f, VS.y * 0.5 - lc.y / -lc.z * f)
		if Rect2(Vector2.ZERO, VS).has_point(sp):
			vis += 1
		rmin = rmin.min(sp)
		rmax = rmax.max(sp)
	rmin = rmin.clamp(Vector2.ZERO, VS)
	rmax = rmax.clamp(Vector2.ZERO, VS)
	var tipn := n.find_child("BladeTip", true, false) as Node3D
	var basen := n.find_child("BladeBase", true, false) as Node3D
	var dmin := 9.0
	for k in 11:
		var lc: Vector3 = inv * basen.global_position.lerp(tipn.global_position, k / 10.0)
		if lc.z >= -0.01:
			continue
		dmin = minf(dmin, Vector2(lc.x / -lc.z * f, lc.y / -lc.z * f).length() / VS.y)
	return {
		"vis": float(vis) / maxf(pts.size(), 1.0),
		"cover": maxf((rmax - rmin).x, 0.0) * maxf((rmax - rmin).y, 0.0) / (VS.x * VS.y),
		"center": (rmin + rmax) * 0.5 / VS,
		"blade_dist": dmin,
		"grip": inv * n.global_position,
		"edge": (inv.basis * -n.global_transform.basis.z).normalized(),
	}


func _check_guard(label: String, m: Dictionary, right_side: bool) -> void:
	assert_lt((m.grip as Vector3).z, -0.30, "%s: chwyt ≥0,30 m przed kamerą (%s)" % [label, m.grip])
	assert_ge(float(m.vis), 0.6, "%s: ≥60%% broni w kadrze (%.2f)" % [label, m.vis])
	assert_gt(float(m.blade_dist), 0.2, "%s: ostrze nie przecina środka ekranu (%.2f)" % [label, m.blade_dist])
	assert_lt(float(m.cover), 0.26, "%s: broń zajmuje mało kadru (%.2f)" % [label, m.cover])
	var c: Vector2 = m.center
	assert_gt(c.y, 0.5, "%s: broń w dolnej połowie kadru" % label)
	if right_side:
		assert_gt(c.x, 0.5, "%s: broń w prawej połowie kadru" % label)
	else:
		assert_lt(c.x, 0.5, "%s: broń w lewej połowie kadru" % label)


func test_fpp_guard_poses_frame_the_weapon() -> void:
	await _setup()
	var cam: Camera3D = _player.fpp_camera.camera
	for weapon: String in WEAPONS:
		_wc.equip_weapon(StringName(weapon))
		await _settle()
		await tree.process_frame
		await _seek(String(_body.anim_map["weapons"][weapon]["idle_clip"]), 0.0)
		var m := _weapon_metrics(cam, _wc._right_weapon_node)
		_check_guard(weapon, m, true)
		if weapon == "axe":
			assert_gt((m.edge as Vector3).dot(Vector3.FORWARD), 0.7, "topór: krawędź do przodu w postawie")
	await _teardown()


func test_heavy_attacks_keep_weapon_in_frame() -> void:
	await _setup()
	var cam: Camera3D = _player.fpp_camera.camera
	for weapon: String in WEAPONS:
		_wc.equip_weapon(StringName(weapon))
		await _settle()
		await tree.process_frame
		for clip: String in _heavy_clips(weapon):
			var in_frame := 0
			for k in 11:
				await _seek(clip, k / 10.0)
				var vv := float(_weapon_metrics(cam, _wc._right_weapon_node).vis)
				if OS.get_environment("CLIP_DEBUG") != "":
					print("    vis ", clip, " ", k, " ", vv)
				if vv >= 0.25:
					in_frame += 1
			assert_ge(in_frame, 7.0, "%s: broń w kadrze w ≥60%% próbek (%d/11)" % [clip, in_frame])
	await _teardown()


func test_locomotion_keeps_weapon_guard_on_upper_body() -> void:
	await _setup()
	var cam: Camera3D = _player.fpp_camera.camera
	for weapon: String in WEAPONS:
		_wc.equip_weapon(StringName(weapon))
		await _settle()
		await tree.process_frame
		var idle := String(_body.anim_map["weapons"][weapon]["idle_clip"])
		await _seek(idle, 0.0)
		var guard := _arm_rotations()
		for state: StringName in [&"walk", &"run"]:
			_body.cancel_action_clip()
			_body.play_locomotion(state)
			var clip := _body.get_current_clip()
			assert_true(clip.ends_with("+" + idle), "%s/%s: warstwa tułowia z %s (%s)" % [weapon, state, idle, clip])
			for f in [0.0, 0.25, 0.5, 0.75]:
				await _seek(clip, f)
				assert_lt(_max_angle_deg(_arm_rotations(), guard), 6.0, "%s/%s f=%.2f: ręce w gardzie" % [weapon, state, f])
				var m := _weapon_metrics(cam, _wc._right_weapon_node)
				assert_ge(float(m.vis), 0.6, "%s/%s f=%.2f: broń w kadrze (%.2f)" % [weapon, state, f, m.vis])
	await _teardown()


## Zmiana broni trwa chwilę (broń idzie z dłonią): pomiar dopiero po niej.
func _settle() -> void:
	await tree.create_timer(0.8).timeout
