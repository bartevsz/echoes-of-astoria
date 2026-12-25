extends GutTest

## Klipy TPP przeciwników AI (widok z zewnątrz): postawy weapons.<id>.tpp_idle_clip, reakcje na trafienie
## (reactions.hit_light / hit_heavy, także weapons.<id>.reactions) i śmierć (reactions.death).
## Mierzymy na prawdziwej scenie gracza: ten sam rig, AnimationPlayer i oprawka broni co u przeciwnika.
## Układ gracza: -Z przód, +Y góra, +X prawo; podłoże y = 0 pod stopami gracza.

const WEAPONS := ["sword_1h", "sword_2h", "axe", "dagger"]
const TWO_HANDED := ["sword_2h", "axe"]
const TORSO_RX := 0.16
const TORSO_RZ := 0.12
const POSE_BONES := ["Hips", "Neck", "Head", "RightHand", "LeftHand", "RightFoot", "LeftFoot", "RightLowerArm", "LeftLowerArm"]

var _stage: Node3D
var _player: PlayerController
var _body: CharacterAnimator
var _ap: AnimationPlayer
var _sk: Skeleton3D
var _wc: MeleeWeaponController
var _skin_data: Array = []


func _setup() -> void:
	_stage = (load("res://scenes/test_stage_1a.tscn") as PackedScene).instantiate() as Node3D
	tree.root.add_child(_stage)
	await tree.physics_frame
	_player = _stage.get_node("Player") as PlayerController
	_player.set_physics_process(false)
	_wc = _player.weapon_controller
	_body = _player.body_animator
	_ap = _body.anim_player
	_sk = _body.skeleton
	_skin_data.clear()
	for mi: MeshInstance3D in _sk.find_children("*", "MeshInstance3D", true, false):
		if mi.skin == null:
			continue
		var arr := mi.mesh.surface_get_arrays(0)
		_skin_data.append([mi, arr[Mesh.ARRAY_VERTEX], arr[Mesh.ARRAY_BONES], arr[Mesh.ARRAY_WEIGHTS]])


func _teardown() -> void:
	_stage.queue_free()
	await tree.process_frame


func _seek(clip: String, t: float) -> void:
	_ap.play(clip, 0.0)
	_ap.seek(clampf(t, 0.0, _ap.get_animation(clip).length), true)
	_ap.advance(0.0)
	_ap.pause()
	await tree.process_frame


## Po zmianie broni WeaponGripModifier przez 0,22 s przenika ręce ze starej pozy; mierzymy dopiero potem.
func _settle_grip() -> void:
	# Czas, nie liczba klatek: bez okna klatki są bardzo krótkie i przenikanie jeszcze trwało przy pomiarze.
	var t := 0.0
	var i := 0
	while t < 0.4 or i < 20:
		await tree.process_frame
		t += tree.root.get_process_delta_time()
		i += 1


## Punkt w układzie gracza.
func _local(p: Vector3) -> Vector3:
	return _player.global_transform.affine_inverse() * p


func _bone(bone_name: String) -> Vector3:
	return _local((_sk.global_transform * _sk.get_bone_global_pose(_sk.find_bone(bone_name))).origin)


func _pose() -> Dictionary:
	var out := {}
	for b: String in POSE_BONES:
		out[b] = _bone(b)
	return out


func _pose_diff(a: Dictionary, b: Dictionary) -> float:
	var d := 0.0
	for k in a:
		d = maxf(d, (a[k] as Vector3).distance_to(b[k]))
	return d


## Najniższy i najwyższy wierzchołek skórowanej siatki (y w układzie gracza), co drugi wierzchołek.
func _skinned_y_range() -> Vector2:
	var lo := 1e9
	var hi := -1e9
	var inv := _player.global_transform.affine_inverse()
	for d: Array in _skin_data:
		var mi: MeshInstance3D = d[0]
		var skin: Skin = mi.skin
		var mats := []
		for b in skin.get_bind_count():
			var bn := skin.get_bind_name(b)
			var bi := _sk.find_bone(bn) if bn != "" else skin.get_bind_bone(b)
			mats.append(inv * mi.global_transform * _sk.get_bone_global_pose(bi) * skin.get_bind_pose(b))
		var verts: PackedVector3Array = d[1]
		var bones: PackedInt32Array = d[2]
		var weights: PackedFloat32Array = d[3]
		var nb := bones.size() / verts.size()
		for i in range(0, verts.size(), 2):
			var w := Vector3.ZERO
			for k in nb:
				if weights[i * nb + k] > 0.0:
					w += ((mats[bones[i * nb + k]] as Transform3D) * verts[i]) * weights[i * nb + k]
			lo = minf(lo, w.y)
			hi = maxf(hi, w.y)
	return Vector2(lo, hi)


func _weapon_min_y() -> float:
	var lo := 1e9
	for sock: Node3D in [_body.get_right_hand_socket(), _body.get_left_hand_socket()]:
		if sock == null:
			continue
		for mi: MeshInstance3D in sock.find_children("*", "MeshInstance3D", true, false):
			if not mi.is_visible_in_tree():
				continue
			var bb: AABB = mi.get_aabb()
			for k in 8:
				lo = minf(lo, _local(mi.global_transform * bb.get_endpoint(k)).y)
	return lo


## Odległość punktu od osi tułowia (elipsa RX × RZ wokół Hips→Neck); < 1 = w środku tułowia.
func _torso_r(p: Vector3) -> float:
	var hb := _bone("Hips")
	var nk := _bone("Neck")
	var up := (nk - hb).normalized()
	var rt := _bone("RightUpperArm") - _bone("LeftUpperArm")
	rt = (rt - up * rt.dot(up)).normalized()
	var bk := rt.cross(up)
	var d := p - hb
	var h := d.dot(up)
	if h < -0.05 or h > (nk - hb).length():
		return 9.0
	return Vector2(d.dot(rt) / TORSO_RX, d.dot(bk) / TORSO_RZ).length()


## Odległość punktu przed osią tułowia (Hips→Neck) na jego wysokości, wzdłuż -Z gracza.
func _front_of_torso(p: Vector3) -> float:
	var hb := _bone("Hips")
	var up := (_bone("Neck") - hb).normalized()
	var ax := hb + up * (p - hb).dot(up)
	return ax.z - p.z


## Przedramiona (bez samego łokcia) i ostrze broni w prawej dłoni poza tułowiem.
func _min_clip_r() -> float:
	var r := 9.0
	for sd: String in ["Right", "Left"]:
		var e := _bone(sd + "LowerArm")
		var hd := _bone(sd + "Hand")
		for t in range(1, 6):
			r = minf(r, _torso_r(e.lerp(hd, t / 5.0)))
	var h: Node3D = _wc._right_weapon_node
	var base := h.find_child("BladeBase", true, false) as Node3D
	var tip := h.find_child("BladeTip", true, false) as Node3D
	if base != null and tip != null:
		for t in 11:
			r = minf(r, _torso_r(_local(base.global_position.lerp(tip.global_position, t / 10.0))))
	return r


## Lewa dłoń broni dwuręcznej: odległość punktu chwytu lewej dłoni od osi trzonka (m).
func _left_off_haft() -> float:
	var h: Node3D = _wc._right_weapon_node
	var ls: Node3D = _body.get_left_hand_socket()
	# Środek chwytu lewej dłoni wg WeaponGripModifier (wnętrze dłoni + promień rękojeści) i oś przez GripLeft.
	var cfg: Dictionary = _body.anim_map["grips"][String(_wc.equipped_weapon_id)]
	var lg := _local(ls.global_transform * Vector3(0.0, 0.092, 0.018 + float(cfg["radius"])))
	var o := _local((h.find_child("GripLeft", true, false) as Node3D).global_position)
	var ax := (_player.global_transform.basis.inverse() * h.global_transform.basis.y).normalized()
	var d := lg - o
	return (d - ax * d.dot(ax)).length()


func test_tpp_idle_holds_weapon_in_front_without_clipping() -> void:
	await _setup()
	for weapon: String in WEAPONS:
		var wd: Dictionary = _body.anim_map["weapons"][weapon]
		var clip := String(wd.get("tpp_idle_clip", ""))
		assert_true(_ap.has_animation(clip), "%s: tpp_idle_clip %s istnieje" % [weapon, clip])
		assert_ne(clip, String(wd["idle_clip"]), "%s: postawa FPP gracza zostaje osobnym klipem" % weapon)
		if not _ap.has_animation(clip):
			continue
		_wc.equip_weapon(StringName(weapon))
		await _settle_grip()
		var length := _ap.get_animation(clip).length
		await _seek(clip, 0.0)
		var p0 := _pose()
		for frac: float in [0.0, 0.25, 0.5, 0.75]:
			await _seek(clip, length * frac)
			var h: Node3D = _wc._right_weapon_node
			var hand := _local(h.global_position)
			var tip := _local((h.find_child("BladeTip", true, false) as Node3D).global_position)
			# Biodra klipów UAL leżą ~0,15 m za początkiem układu, więc mierzymy względem osi tułowia na wysokości dłoni.
			var fwd := _front_of_torso(hand)
			assert_gt(fwd, 0.15, "%s %.2f: dłoń z bronią przed tułowiem (%.2f m przed osią)" % [clip, frac, fwd])
			assert_lt(tip.z, hand.z - 0.15, "%s %.2f: ostrze skierowane do przodu" % [clip, frac])
			assert_gt(tip.y, hand.y, "%s %.2f: ostrze w górę, nie w ziemię" % [clip, frac])
			assert_ge(_min_clip_r(), 1.0, "%s %.2f: przedramiona i ostrze nie wchodzą w tułów" % [clip, frac])
			if weapon in TWO_HANDED:
				assert_lt(_left_off_haft(), 0.04, "%s %.2f: lewa dłoń na trzonku" % [clip, frac])
			if weapon == "dagger":
				assert_null(_wc._right_weapon_node.get_parent().get_parent().get_node_or_null("LeftHandSocket/LeftWeaponModel"), "dagger: jeden sztylet (W4)")
			var yr := _skinned_y_range()
			assert_almost_eq(yr.x, 0.0, 0.03, "%s %.2f: stopy na ziemi (min y=%.3f)" % [clip, frac, yr.x])
		await _seek(clip, length)
		assert_lt(_pose_diff(p0, _pose()), 0.01, "%s: pętla bez skoku (koniec = początek)" % clip)
	await _teardown()


func _check_hit_clip(clip: String, guard: String, kind: String, weapon: String) -> void:
	assert_true(_ap.has_animation(clip), "klip reakcji %s istnieje" % clip)
	if not _ap.has_animation(clip):
		return
	var length := _ap.get_animation(clip).length
	if kind == "hit_light":
		assert_true(length >= 0.3 and length <= 0.45, "%s: lekkie trafienie 0,3–0,45 s (%.2f)" % [clip, length])
	else:
		assert_true(length >= 0.6 and length <= 0.8, "%s: zachwianie 0,6–0,8 s (%.2f)" % [clip, length])
	await _seek(guard, 0.0)
	var g := _pose()
	await _seek(clip, 0.0)
	assert_lt(_pose_diff(g, _pose()), 0.02, "%s: zaczyna się postawą %s" % [clip, guard])
	await _seek(clip, length)
	assert_lt(_pose_diff(g, _pose()), 0.02, "%s: kończy się postawą %s" % [clip, guard])
	var peak := 0.0
	for k in range(1, 8):
		await _seek(clip, length * k / 8.0)
		peak = maxf(peak, (_bone("Head") - (g["Head"] as Vector3)).length())
		if weapon in TWO_HANDED:
			assert_lt(_left_off_haft(), 0.04, "%s: lewa dłoń zostaje na trzonku" % clip)
		assert_ge(_min_clip_r(), 1.0, "%s: przedramiona i ostrze poza tułowiem" % clip)
	assert_gt(peak, 0.04 if kind == "hit_light" else 0.08, "%s: widoczne odrzucenie głowy/tułowia (%.2f m)" % [clip, peak])


func test_hit_reactions_contract_and_guard_pose() -> void:
	await _setup()
	var reactions: Dictionary = _body.anim_map.get("reactions", {})
	for kind: String in ["hit_light", "hit_heavy", "death"]:
		assert_gt((reactions.get(kind, []) as Array).size(), 0.0, "reactions.%s nie jest puste" % kind)
	assert_ge((reactions.get("death", []) as Array).size(), 2.0, "co najmniej 2 warianty śmierci")
	_wc.equip_weapon(&"sword_1h")
	await _settle_grip()
	var guard_1h := String(_body.anim_map["weapons"]["sword_1h"]["tpp_idle_clip"])
	for kind: String in ["hit_light", "hit_heavy"]:
		for clip in reactions.get(kind, []):
			await _check_hit_clip(String(clip), guard_1h, kind, "sword_1h")
	for weapon: String in WEAPONS:
		var wd: Dictionary = _body.anim_map["weapons"][weapon]
		var per: Dictionary = wd.get("reactions", {})
		_wc.equip_weapon(StringName(weapon))
		await _settle_grip()
		for kind: String in ["hit_light", "hit_heavy"]:
			assert_gt((per.get(kind, []) as Array).size(), 0.0, "weapons.%s.reactions.%s" % [weapon, kind])
			for clip in per.get(kind, []):
				await _check_hit_clip(String(clip), String(wd["tpp_idle_clip"]), kind, weapon)
	await _teardown()


func test_death_clips_end_lying_still_above_ground() -> void:
	await _setup()
	var deaths: Array = (_body.anim_map.get("reactions", {}) as Dictionary).get("death", [])
	var ends: Array[Vector3] = []
	for clip_v in deaths:
		var clip := String(clip_v)
		assert_true(_ap.has_animation(clip), "klip śmierci %s istnieje" % clip)
		if not _ap.has_animation(clip):
			continue
		var length := _ap.get_animation(clip).length
		assert_true(length >= 1.0 and length <= 2.0, "%s: 1–2 s (%.2f)" % [clip, length])
		for k in 17:
			await _seek(clip, length * k / 16.0)
			var yk := _skinned_y_range()
			assert_ge(yk.x, -0.01, "%s %.2f: nic pod ziemią (min y=%.3f)" % [clip, k / 16.0, yk.x])
		await _seek(clip, length - 0.15)
		var before_end := _pose()
		await _seek(clip, length)
		var end := _pose()
		assert_lt(_pose_diff(before_end, end), 0.005, "%s: ostatnie 0,15 s leży bez ruchu" % clip)
		var yr := _skinned_y_range()
		assert_lt(yr.x, 0.05, "%s: ciało dotyka ziemi (min y=%.3f)" % [clip, yr.x])
		assert_lt(yr.y, 0.65, "%s: leży (najwyższy punkt %.2f m)" % [clip, yr.y])
		assert_lt((end["Hips"] as Vector3).y, 0.30, "%s: miednica przy ziemi" % clip)
		assert_lt((end["LeftFoot"] as Vector3).y, 0.35, "%s: lewa stopa przy ziemi" % clip)
		assert_lt((end["RightFoot"] as Vector3).y, 0.35, "%s: prawa stopa przy ziemi" % clip)
		assert_lt((end["Head"] as Vector3).y, 0.35, "%s: głowa przy ziemi" % clip)
		ends.append(end["Hips"] as Vector3)
		for weapon: String in WEAPONS:
			_wc.equip_weapon(StringName(weapon))
			await tree.create_timer(0.8).timeout  # broń przy zmianie idzie razem z dłonią
			var lo := 1e9
			for k in 17:
				await _seek(clip, length * k / 16.0)
				lo = minf(lo, _weapon_min_y())
			assert_ge(lo, -0.01, "%s + %s: broń nie wchodzi w ziemię (min y=%.3f)" % [clip, weapon, lo])
	# Warianty kończą się w różnych miejscach (w tył, w przód, na bok).
	for i in ends.size():
		for j in range(i + 1, ends.size()):
			assert_gt(ends[i].distance_to(ends[j]), 0.3, "warianty śmierci %d i %d różne" % [i, j])
	await _teardown()


## Przeciwnik używa reakcji swojej broni (weapons.<id>.reactions), a nie globalnych klipów miecza 1H.
func test_enemy_reaction_uses_weapon_specific_clips() -> void:
	var root := Node3D.new()
	tree.root.add_child(root)
	var e := (load("res://scenes/enemies/enemy_combatant.tscn") as PackedScene).instantiate() as EnemyCombatant
	root.add_child(e)
	e.reset_for_spawn(Vector3.ZERO, 0.0, WeaponDatabase.CROSSBOW, 1, 77)
	e.set_physics_process(false)
	await tree.process_frame
	var anim := e.body_animator
	var per: Dictionary = (anim.anim_map["weapons"]["crossbow"] as Dictionary).get("reactions", {})
	for kind: String in ["hit_light", "hit_heavy", "death"]:
		assert_gt(anim.play_reaction(StringName(kind), &"crossbow"), 0.0, "reakcja %s kuszy gra" % kind)
		assert_true((per.get(kind, []) as Array).has(anim.get("_current_action_clip")), "%s z puli kuszy" % kind)
	# Bez broni: globalna pula.
	var glob: Dictionary = anim.anim_map.get("reactions", {})
	anim.play_reaction(&"death")
	assert_true((glob.get("death", []) as Array).has(anim.get("_current_action_clip")), "bez broni: globalne śmierci")
	root.queue_free()
	await tree.process_frame
