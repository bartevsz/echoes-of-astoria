extends GutTest

## Praca całego ciała w atakach (AttackBodyModifier) i nowe tempo zamachu.
## Sonda przed warstwą zapisuje pozę z klipu, sygnał skeleton_updated pozę końcową.

const WEAPONS: Array[StringName] = [&"dagger", &"sword_1h", &"sword_2h", &"axe"]


class Probe extends SkeletonModifier3D:
	var frame: Dictionary = {}

	func _process_modification() -> void:
		var s := get_skeleton()
		for n: String in ["Hips", "Spine", "Chest", "RightHand", "LeftHand", "LeftFoot", "RightFoot", "LeftLowerLeg", "RightLowerLeg",
				"Neck", "UpperChest"]:
			frame[n] = s.get_bone_global_pose(s.find_bone(n))


func _frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func _arena() -> Node3D:
	var root := Node3D.new()
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(80.0, 1.0, 80.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	return root


## Gracz z podstawionym wejściem.
func _player(root: Node3D) -> Dictionary:
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(p)
	var input := AiCombatInput.new()
	p.combat_input = input
	p.set_process_unhandled_input(false)
	p.god_mode = true
	await _frames(5)
	return {"p": p, "in": input}


func _equip(p: PlayerController, w: StringName) -> void:
	p.weapon_controller.equip_weapon(w)
	await _frames(70)


## Wykonuje atak i zbiera po klatce: pozę z klipu (in), końcową (out), broń przed i po, pozycję w klipie.
func _record(p: PlayerController, input: AiCombatInput, heavy: bool, frames: int = 80) -> Array:
	var wc := p.weapon_controller as MeleeWeaponController
	var anim := p.body_animator
	var skel := anim.skeleton
	var probe := Probe.new()
	skel.add_child(probe)
	skel.move_child(probe, skel.get_node("AttackBody").get_index())
	var out: Array = []
	var grab := func() -> void:
		var holder: Node3D = null
		for c in anim.get_right_hand_socket().get_children():
			if String(c.name).contains("Weapon") and c.get_child_count() > 0 and (c as Node3D).visible:
				holder = c
		if holder == null or probe.frame.is_empty():
			return
		var mount: Transform3D = holder.get_meta(&"anim_mount", holder.transform)
		var f := {"in": probe.frame.duplicate(), "out": {}, "clip": anim.get_current_clip(),
			"weapon_in": (probe.frame["RightHand"] as Transform3D) * mount,
			"weapon_out": skel.get_bone_global_pose(skel.find_bone("RightHand")) * holder.transform,
			"skel": skel.global_transform, "swing": wc.is_busy_attacking()}
		for n: String in probe.frame:
			f["out"][n] = skel.get_bone_global_pose(skel.find_bone(n))
		out.append(f)
	skel.skeleton_updated.connect(grab)
	p.stamina.reset()
	if heavy and wc.equipped_weapon_id == &"dagger":
		input.press(&"attack_heavy")
		for i in 3:
			await tree.physics_frame
			input.begin_frame()
		input.release(&"attack_heavy")
	elif heavy:
		input.press(&"attack_heavy")
		for i in 36:
			await tree.physics_frame
			input.begin_frame()
		input.release(&"attack_heavy")
	else:
		input.tap(&"attack_light")
	for i in frames:
		await tree.physics_frame
		input.begin_frame()
	skel.skeleton_updated.disconnect(grab)
	probe.queue_free()
	await _frames(30)
	return out


static func _range_deg(rec: Array, which: String, bone: String) -> float:
	var m := 0.0
	if rec.is_empty():
		return 0.0
	var q0: Quaternion = (rec[0][which][bone] as Transform3D).basis.get_rotation_quaternion()
	for f: Dictionary in rec:
		m = maxf(m, rad_to_deg(q0.angle_to((f[which][bone] as Transform3D).basis.get_rotation_quaternion())))
	return m


static func _travel(rec: Array, which: String, bone: String) -> float:
	var m := 0.0
	for f: Dictionary in rec:
		m = maxf(m, (f[which][bone] as Transform3D).origin.distance_to((rec[0][which][bone] as Transform3D).origin))
	return m


func test_whole_body_takes_part_and_weapon_path_is_unchanged() -> void:
	# Wygładzanie działa po pracy ciała: wyłączone, żeby mierzyć tylko AttackBody i chwyt.
	TransitionSmoother.enabled = false
	var root := _arena()
	var a := await _player(root)
	var p: PlayerController = a["p"]
	for w in WEAPONS:
		await _equip(p, w)
		for heavy: bool in [false, true]:
			var rec := await _record(p, a["in"], heavy)
			var name_s := "%s %s" % [w, "ciężki" if heavy else "lekki"]
			assert_gt(float(rec.size()), 30.0, name_s + ": próbki")
			# Widok z oczu: szyja i klatka nie wychodzą w obiektyw przed miejsce z klipu (+Z = przód).
			var ahead := 0.0
			for f: Dictionary in rec:
				for n: String in ["Neck", "UpperChest"]:
					ahead = maxf(ahead, (f["out"][n] as Transform3D).origin.z - (f["in"][n] as Transform3D).origin.z)
			assert_lt(ahead, 0.03, name_s + ": klatka nie wchodzi w kamerę")
			var hips_in := _range_deg(rec, "in", "Hips")
			var hips := _range_deg(rec, "out", "Hips")
			var spine := _range_deg(rec, "out", "Spine")
			var move := _travel(rec, "out", "Hips") * 100.0
			var knee := maxf(_travel(rec, "out", "LeftLowerLeg"), _travel(rec, "out", "RightLowerLeg")) * 100.0
			var path := 0.0
			var turn := 0.0
			for f: Dictionary in rec:
				var x: Transform3D = f["weapon_in"]
				var y: Transform3D = f["weapon_out"]
				path = maxf(path, x.origin.distance_to(y.origin))
				turn = maxf(turn, rad_to_deg(x.basis.get_rotation_quaternion().angle_to(y.basis.get_rotation_quaternion())))
			print("%-18s biodra %2.0f° (klip %.0f°) kręgosłup %2.0f° klatka %2.0f° biodra %4.1f cm kolano %4.1f cm | broń: %.1f mm %.2f°"
				% [name_s, hips, hips_in, spine, _range_deg(rec, "out", "Chest"), move, knee, path * 1000.0, turn])
			assert_gt(hips, 5.0, name_s + ": biodra pracują")
			assert_gt(spine, 8.0, name_s + ": kręgosłup pracuje")
			assert_gt(knee, 2.0, name_s + ": kolana pracują")
			assert_lt(path, 0.003, name_s + ": tor broni bez zmian")
			assert_lt(turn, 0.3, name_s + ": kąt broni bez zmian")
	TransitionSmoother.enabled = true
	root.queue_free()
	await tree.process_frame


## Stopy: bez kroku w przód zostają tam, gdzie w klipie; przy kroku tylna trzyma miejsce w świecie.
func test_feet_do_not_slide() -> void:
	var root := _arena()
	var a := await _player(root)
	var p: PlayerController = a["p"]
	for w in WEAPONS:
		await _equip(p, w)
		p.global_position = Vector3(0.0, 0.05, 0.0)
		await _frames(5)
		var rec := await _record(p, a["in"], false)
		var rear := "RightFoot"
		if (rec[0]["out"]["RightFoot"] as Transform3D).origin.z > (rec[0]["out"]["LeftFoot"] as Transform3D).origin.z:
			rear = "LeftFoot"
		var start_body: Vector3 = (rec[0]["skel"] as Transform3D).origin
		var first: Vector3 = (rec[0]["skel"] as Transform3D) * (rec[0]["out"][rear] as Transform3D).origin
		var drift := 0.0
		var body := 0.0
		# Zamach i cięcie: pierwsze 0,3 s ataku.
		for i in mini(18, rec.size()):
			var at: Vector3 = (rec[i]["skel"] as Transform3D) * (rec[i]["out"][rear] as Transform3D).origin
			drift = maxf(drift, Vector2(at.x - first.x, at.z - first.z).length())
			body = maxf(body, (rec[i]["skel"] as Transform3D).origin.distance_to(start_body))
		print("%-9s tylna stopa: przesunięcie %.1f cm (postać %.1f cm)" % [w, drift * 100.0, body * 100.0])
		assert_lt(drift, maxf(body * 0.5, 0.05), "%s: tylna stopa nie jedzie z ciałem" % w)
	root.queue_free()
	await tree.process_frame


## Atak w marszu: nogi idą, a nie stoją z klipu ciosu.
func test_legs_walk_while_attacking() -> void:
	var root := _arena()
	var a := await _player(root)
	var p: PlayerController = a["p"]
	await _equip(p, &"sword_1h")
	var input: AiCombatInput = a["in"]
	input.move = Vector2(0.0, -1.0)
	await _frames(20)
	var rec := await _record(p, input, false, 40)
	var swing := 0.0
	for side: String in ["LeftFoot", "RightFoot"]:
		var lo := INF
		var hi := -INF
		for f: Dictionary in rec:
			if bool(f["swing"]):
				var z := (f["out"][side] as Transform3D).origin.z
				lo = minf(lo, z)
				hi = maxf(hi, z)
		swing = maxf(swing, hi - lo)
	print("marsz w czasie ciosu: wymach stopy %.0f cm" % (swing * 100.0))
	assert_gt(swing, 0.15, "nogi wykonują kroki")
	root.queue_free()
	await tree.process_frame


## Przeciwnik (widok z zewnątrz): ta sama warstwa, broń bez zmian.
func test_enemy_body_takes_part() -> void:
	var root := _arena()
	var director := EnemyDirector.new()
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	for w in WEAPONS:
		var e := director.spawn_at(Vector3(0.0, 0.0, 0.0), 0.0, w, 6, 3)
		e.weapon_switching = false
		await _frames(20)
		e.set_physics_process(false)
		(e.weapon_controller as MeleeWeaponController).interrupt_attack()
		e.body_animator.cancel_action_clip(true)
		e.ai.release_all()
		await _frames(30)
		var rec := await _record(e, e.ai, false)
		var path := 0.0
		for f: Dictionary in rec:
			path = maxf(path, (f["weapon_in"] as Transform3D).origin.distance_to((f["weapon_out"] as Transform3D).origin))
		var body := e.body_animator.skeleton.get_node("AttackBody") as AttackBodyModifier
		var hips := _range_deg(rec, "out", "Hips")
		print("wróg %-9s biodra %2.0f° kręgosłup %2.0f° biodra %4.1f cm | broń %.1f mm | koszt %d µs" % [w, hips,
			_range_deg(rec, "out", "Spine"), _travel(rec, "out", "Hips") * 100.0, path * 1000.0, body.last_usec])
		assert_gt(hips, 6.0, "%s: biodra" % w)
		# Widok z zewnątrz (G1): układ rąk (TppArmSolver, gardy i ciosy TPP w WeaponGrip) celowo przesuwa broń,
		# więc pilnowana jest tylko granica, żeby trafienie było tam, gdzie widać ostrze.
		assert_lt(path, 0.45, "%s: tor broni" % w)
		e.global_position.x += 30.0
	root.queue_free()
	await tree.process_frame


## Tempo: czas od startu ciosu do okna trafienia w przedziałach briefu; okna na tym samym miejscu klipu.
func test_windup_times() -> void:
	var root := _arena()
	var a := await _player(root)
	var p: PlayerController = a["p"]
	var input: AiCombatInput = a["in"]
	var anim := p.body_animator
	var wc := p.weapon_controller as MeleeWeaponController
	for w in WEAPONS:
		await _equip(p, w)
		for heavy: bool in [false, true]:
			p.stamina.reset()
			if heavy and w == &"dagger":
				input.press(&"attack_heavy")
			elif heavy:
				input.press(&"attack_heavy")
				for i in 36:
					await tree.physics_frame
					input.begin_frame()
				input.release(&"attack_heavy")
			else:
				input.tap(&"attack_light")
			var t := -1
			var cancel := -1
			var total := 0
			for i in 150:
				await tree.physics_frame
				input.begin_frame()
				if i == 3:
					input.release(&"attack_heavy")
				if wc.is_swinging() and t < 0:
					t = 0
				if t >= 0 and wc.is_swinging():
					total += 1
					if wc.hitbox_active and t >= 0 and cancel < 0:
						cancel = total
				if t == 0 and not wc.is_swinging():
					break
			var hit := float(cancel) / 60.0
			print("%-9s %-6s do trafienia %.3f s, cały cios %.3f s" % [w, "ciężki" if heavy else "lekki", hit, total / 60.0])
			var lo := 0.2
			var hi := 0.34
			# Seria sztyletu: od 24.12 data/combat_feel.json heavy_windup_sec 0.22 (było 0.4), więc przedział ogólny.
			assert_true(hit >= lo - 0.035 and hit <= hi + 0.035, "%s: zamach %.3f s" % [w, hit])
			await _frames(40)
	assert_eq(anim.get_hit_windows("Axe_Light_01"), [[0.477, 0.614]], "okna bez zmian")
	root.queue_free()
	await tree.process_frame
