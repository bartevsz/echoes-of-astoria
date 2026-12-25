extends GutTest

## Poza bloku FPP wg szkicu (assets/concepts/animacja_blok_szkic.png) i koszt trzymania bloku na sekundę.

const DT := 1.0 / 60.0
const SWORDS: Array[StringName] = [&"sword_1h", &"sword_2h"]
const MELEE: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe"]


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame
	await tree.process_frame
	await tree.process_frame


func _arena() -> Dictionary:
	tree.root.size = Vector2i(1280, 720)
	HitStop.reset()
	HitStop.enabled = false
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(60.0, 1.0, 60.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var pin := AiCombatInput.new()
	player.combat_input = pin
	player.set_process_unhandled_input(false)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	await _frames(3)
	var attacker := Node3D.new()
	root.add_child(attacker)
	attacker.global_position = Vector3(0.0, 0.05, -2.0)
	return {"root": root, "p": player, "pin": pin, "wc": player.weapon_controller, "attacker": attacker}


func _cleanup(a: Dictionary) -> void:
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _block(a: Dictionary, on: bool, frames: int = 2) -> void:
	var pin := a["pin"] as AiCombatInput
	pin.begin_frame()
	if on:
		pin.press(&"blok")
	else:
		pin.release(&"blok")
	# Sygnał physics_frame wyprzedza _physics_process: dwie klatki, żeby wciśnięcie zostało przeczytane.
	await tree.physics_frame
	await tree.physics_frame
	pin.begin_frame()
	await _frames(frames)


func _equip(a: Dictionary, weapon: StringName) -> void:
	(a["wc"] as MeleeWeaponController).equip_weapon(weapon)
	await _frames(40)


func _cam(a: Dictionary) -> Camera3D:
	return (a["p"] as PlayerController).fpp_camera.camera


## Punkt świata w układzie kamery.
func _local(a: Dictionary, world: Vector3) -> Vector3:
	return _cam(a).global_transform.affine_inverse() * world


## Położenie na ekranie 16:9: (-1..1, -1..1), +x prawo, +y góra.
func _ndc(a: Dictionary, world: Vector3) -> Vector2:
	var p := _local(a, world)
	var half := tan(deg_to_rad(_cam(a).fov) * 0.5) * -p.z
	return Vector2(p.x / (half * 16.0 / 9.0), p.y / half)


func _marker(a: Dictionary, name: String) -> Vector3:
	var wc := a["wc"] as MeleeWeaponController
	return (wc._right_weapon_node.find_child(name, true, false) as Node3D).global_position


func _min_left_distance(a: Dictionary) -> float:
	var wc := a["wc"] as MeleeWeaponController
	var base := _marker(a, "BladeBase")
	var tip := _marker(a, "BladeTip")
	var best := INF
	for pt in wc.block_pose.last_left_points:
		best = minf(best, pt.distance_to(Geometry3D.get_closest_point_to_segment(pt, base, tip)))
	return best


func test_sword_pose_matches_sketch() -> void:
	var a := await _arena()
	var wc := a["wc"] as MeleeWeaponController
	for w in SWORDS:
		await _equip(a, w)
		await _block(a, true, 16)
		assert_true(wc.is_blocking(), "%s: blok" % w)
		assert_almost_eq(wc.block_pose.blend, 1.0, 1e-3, "%s: poza w pełni" % w)
		var dir := _cam(a).global_basis.inverse() * (_marker(a, "BladeTip") - _marker(a, "BladeBase")).normalized()
		assert_lt(rad_to_deg(dir.angle_to(Vector3.LEFT)), 20.0, "%s: ostrze w poprzek ekranu" % w)
		assert_gt(dir.y, 0.1, "%s: czubek w lewo i w górę" % w)
		var hilt := _ndc(a, _marker(a, "GripRight"))
		var tip := _ndc(a, _marker(a, "BladeTip"))
		assert_true(hilt.x > 0.2 and hilt.y < -0.2, "%s: rękojeść w prawym dolnym rogu %s" % [w, hilt])
		assert_true(tip.x < -0.3 and tip.y > -0.2, "%s: czubek w lewej górnej części %s" % [w, tip])
		var left := _ndc(a, wc.block_pose.last_left_points[0])
		assert_true(left.x < -0.15 and left.y < -0.3, "%s: lewa dłoń w lewym dolnym rogu %s" % [w, left])
		# Środek ekranu (celownik) czysty: ostrze przechodzi pod nim.
		var base := _ndc(a, _marker(a, "BladeBase"))
		var at_center := base.lerp(tip, clampf(base.x / (base.x - tip.x), 0.0, 1.0))
		assert_lt(at_center.y, -0.12, "%s: ostrze pod celownikiem %s" % [w, at_center])
		await _block(a, false, 20)
	await _cleanup(a)


func test_no_intersection_reach_and_near_plane_at_fov_and_pitch_extremes() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	for w in MELEE:
		await _equip(a, w)
		p.stamina.reset()
		await _block(a, true, 16)
		for cfg in [[78.0, 0.0], [60.0, 0.0], [95.0, 0.0], [78.0, 60.0], [78.0, -60.0], [83.0, 0.0]]:
			p.stamina.reset()
			p.fpp_camera.base_fov = cfg[0]
			_cam(a).fov = cfg[0]
			p.fpp_camera.pitch = deg_to_rad(cfg[1])
			p.fpp_camera.rotation.x = deg_to_rad(cfg[1])
			await _frames(4)
			var tag := "%s fov %d pitch %d" % [w, int(cfg[0]), int(cfg[1])]
			assert_lt(_marker(a, "GripRight").distance_to(wc.block_pose.last_right_grip), 0.03, tag + ": prawa ręka sięga chwytu")
			for pt in wc.block_pose.last_left_points:
				assert_lt(_local(a, pt).z, -0.2, tag + ": lewa dłoń przed płaszczyzną bliską")
			assert_lt(_local(a, _marker(a, "GripRight")).z, -0.2, tag + ": prawa dłoń przed płaszczyzną bliską")
			# Topór: lewa dłoń trzyma drzewce (nie ostrze); pozostałe: dłoń otwarta obok płazu.
			assert_gt(_min_left_distance(a), 0.06 if w == &"axe" else 0.03, tag + ": lewa dłoń nie przecina ostrza")
		p.fpp_camera.base_fov = 78.0
		_cam(a).fov = 78.0
		p.fpp_camera.pitch = 0.0
		p.fpp_camera.rotation.x = 0.0
		await _block(a, false, 20)
	await _cleanup(a)


## Punkt przecięcia rzutów dwóch odcinków: (ułamek na pierwszym, ułamek na drugim).
func _cross_2d(p: Vector2, p2: Vector2, q: Vector2, q2: Vector2) -> Vector2:
	var r := p2 - p
	var s := q2 - q
	var den := r.cross(s)
	if absf(den) < 1e-6:
		return Vector2(-1.0, -1.0)
	return Vector2((q - p).cross(s) / den, (q - p).cross(r) / den)


func test_dagger_block_single_blade_with_support() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	await _equip(a, &"dagger")
	await _block(a, true, 16)
	assert_true(wc.is_blocking())
	assert_null(p.body_animator.get_left_hand_socket().get_node_or_null("LeftWeaponModel"), "jeden sztylet: lewa dłoń pusta")
	for cfg in [[78.0, 0.0], [60.0, 0.0], [95.0, 0.0], [78.0, 60.0], [78.0, -60.0]]:
		p.stamina.reset()
		p.fpp_camera.base_fov = cfg[0]
		_cam(a).fov = cfg[0]
		p.fpp_camera.pitch = deg_to_rad(cfg[1])
		p.fpp_camera.rotation.x = deg_to_rad(cfg[1])
		await _frames(4)
		var tag := "fov %d pitch %d" % [int(cfg[0]), int(cfg[1])]
		var holder: Node3D = wc._right_weapon_node
		var base := (holder.find_child("BladeBase", true, false) as Node3D).global_position
		var tip := (holder.find_child("BladeTip", true, false) as Node3D).global_position
		var b := _ndc(a, base)
		var t := _ndc(a, tip)
		assert_true(b.x > 0.0 and t.x < 0.0, tag + ": ostrze w poprzek widoku, z prawej w lewo (%s %s)" % [b, t])
		assert_gt(t.y, b.y + 0.1, tag + ": czubek nad jelcem")
		for mi: MeshInstance3D in holder.find_children("*", "MeshInstance3D", true, false):
			for k in 8:
				assert_lt(_local(a, mi.global_transform * mi.get_aabb().get_endpoint(k)).z, -0.15, tag + ": sztylet przed płaszczyzną bliską")
		assert_lt(_marker(a, "GripRight").distance_to(wc.block_pose.last_right_grip), 0.03, tag + ": prawa ręka sięga chwytu")
		var support := 9.0
		for point: Vector3 in wc.block_pose.last_left_points:
			support = minf(support, point.distance_to(Geometry3D.get_closest_point_to_segment(point, wc.block_pose.last_right_grip, tip)))
		assert_gt(support, 0.012, tag + ": wolna dłoń nie przenika ostrza (%.3f m)" % support)
		assert_lt(support, 0.13, tag + ": wolna dłoń wspiera zasłonę (%.3f m)" % support)
	p.fpp_camera.base_fov = 78.0
	_cam(a).fov = 78.0
	p.fpp_camera.pitch = 0.0
	p.fpp_camera.rotation.x = 0.0
	await _cleanup(a)


func test_blend_in_time_and_release() -> void:
	var a := await _arena()
	var wc := a["wc"] as MeleeWeaponController
	await _equip(a, &"sword_1h")
	var rest_tip := _local(a, _marker(a, "BladeTip"))
	var pin := a["pin"] as AiCombatInput
	pin.begin_frame()
	pin.press(&"blok")
	await tree.physics_frame
	await tree.physics_frame
	pin.begin_frame()
	var t := 0.0
	while wc.block_pose.weight < 1.0 and t < 1.0:
		await tree.process_frame
		t += tree.root.get_process_delta_time()
	# Poza dochodzi do pełnej wtedy, gdy blok zaczyna chronić (block_raise w combat_feel.json, ustala „walka”).
	assert_le(t, wc.block_raise_sec() + 2.0 * DT, "wejście w blok (zmierzone %.3f s)" % t)
	assert_ge(t, wc.block_raise_sec() - 2.0 * DT, "poza nie wyprzedza ochrony (zmierzone %.3f s)" % t)
	assert_le(BlockPoseModifier.BLEND_IN_SEC, 0.12)
	await _block(a, false, 30)
	assert_false(wc.is_blocking())
	assert_almost_eq(wc.block_pose.blend, 0.0, 1e-4, "poza zdjęta")
	assert_false(wc.block_pose.active)
	assert_lt(_local(a, _marker(a, "BladeTip")).distance_to(rest_tip), 0.15, "broń wraca do postawy")
	await _cleanup(a)


func test_hit_perfect_block_and_guard_break_reactions() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	var attacker := a["attacker"] as Node3D
	await _equip(a, &"sword_1h")
	# Perfect block: cios tuż po tym, jak garda zaczęła chronić.
	await _block(a, true, 1)
	for _i in 40:
		if wc.is_guard_up():
			break
		await _frames(1)
	p.take_hit(20.0, 9, false, Vector3(0, 0, 1), attacker, true)
	assert_eq(int(wc.block_pose.reaction_counts.get(&"perfect_block", 0)), 1, "perfect block: mocne odbicie ostrzem")
	await _frames(40)
	# Pochłonięty cios: odrzut w stronę kamery.
	p.stamina.reset()
	var z0 := _local(a, _marker(a, "GripRight")).z
	p.take_hit(10.0, 9, false, Vector3(0, 0, 1), attacker, false)
	assert_eq(int(wc.block_pose.reaction_counts.get(&"hit", 0)), 1, "odrzut po zablokowanym ciosie")
	await _frames(3)
	assert_gt(_local(a, _marker(a, "GripRight")).z, z0 + 0.02, "ostrze cofa się do kamery")
	await _frames(30)
	# Złamana garda: broń w dół i w bok, potem powrót.
	var y0 := _local(a, _marker(a, "BladeTip")).y
	p.take_hit(30.0, 9, true, Vector3(0, 0, 1), attacker, false)
	assert_false(wc.is_blocking())
	assert_eq(int(wc.block_pose.reaction_counts.get(&"guard_break", 0)), 1, "reakcja złamanej gardy")
	await _frames(12)
	assert_lt(_local(a, _marker(a, "BladeTip")).y, y0 - 0.15, "ostrze zbite w dół")
	await _frames(70)
	assert_almost_eq(wc.block_pose.blend, 0.0, 1e-4, "po reakcji wraca do postawy")
	await _cleanup(a)


func test_holding_block_costs_nothing_and_stops_regen() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	await _equip(a, &"sword_1h")
	p.stamina.reset()
	p.stamina.current = 60.0
	await _block(a, true, 0)
	var s0 := p.stamina.current
	for _i in 240:
		await tree.physics_frame
	assert_true((a["wc"] as MeleeWeaponController).is_blocking(), "blok trzymany 4 s")
	assert_almost_eq(p.stamina.current, s0, 1e-3, "samo trzymanie bloku: bez kosztu i bez regeneracji")
	await _block(a, false, 0)
	for _i in 60:
		await tree.physics_frame
	assert_gt(p.stamina.current, s0 + 5.0, "po puszczeniu regeneracja")
	await _cleanup(a)


func test_guard_drops_at_zero_stamina_and_needs_threshold() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	await _equip(a, &"sword_1h")
	p.stamina.reset()
	await _block(a, true, 40)
	p.stamina.current = CombatTuning.value("block", "stamina_light", 9.0)  # starcza dokładnie na jeden cios
	assert_true(wc.is_blocking())
	assert_eq(p.take_hit(10.0, 9, false, Vector3(0, 0, 1), a["attacker"], false)["reaction"], &"blocked")
	await _frames(3)
	assert_false(wc.is_blocking(), "blok opada przy 0 staminy")
	assert_eq(wc.guard_exhausted_count, 1)
	assert_eq(wc.guard_break_count, 0, "to nie jest złamanie gardy")
	assert_eq(wc.block_pose.reaction, &"exhausted", "poza opuszcza się")
	p.stamina.current = 14.0
	await _block(a, false, 60)  # przerwa po bloku (lower_sec + cooldown_sec), żeby próg był jedyną przeszkodą
	await _block(a, true)
	assert_false(wc.is_blocking(), "poniżej progu nie da się unieść gardy")
	p.stamina.current = 20.0
	await _block(a, false)
	await _block(a, true)
	assert_true(wc.is_blocking(), "powyżej progu blok wraca")
	# Cios w świeżo opuszczoną gardę łamie ją.
	await _block(a, false, 60)
	p.stamina.reset()
	await _block(a, true, 40)
	p.stamina.current = CombatTuning.value("block", "stamina_light", 9.0)
	p.take_hit(10.0, 9, false, Vector3(0, 0, 1), a["attacker"], false)
	await _frames(3)
	assert_false(wc.is_blocking())
	var res := p.take_hit(10.0, 9, false, Vector3(0, 0, 1), a["attacker"], false)
	assert_eq(res["reaction"], &"guard_break", "trafienie w opadłą gardę")
	await _cleanup(a)


func test_ai_cannot_hold_guard_on_low_stamina_and_crossbow_has_no_block() -> void:
	var a := await _arena()
	var p := a["p"] as PlayerController
	var wc := a["wc"] as MeleeWeaponController
	await _equip(a, &"sword_1h")
	p.team_group = &"przeciwnicy_test"
	p.stamina.current = 12.0
	assert_false(wc.can_block(), "AI opuszcza gardę przy niskiej staminie")
	p.stamina.current = 40.0
	assert_true(wc.can_block())
	p.team_group = &"player"
	await _equip(a, &"crossbow")
	await _block(a, true)
	assert_false(wc.is_blocking(), "kusza nie blokuje")
	await _cleanup(a)
