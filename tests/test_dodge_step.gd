extends GutTest

## Uskok z odbiciem i lądowaniem (uwaga G4): noga odbicia i lądowania wg kierunku, na przemian w przód i w tył,
## stopy stoją na ziemi, dystans, czas i i-frames bez zmian, garda przy każdej broni, kamera wraca do spoczynku.

const Probe := preload("res://tests/transition_probe.gd")
const DIRS: Dictionary = {&"right": Vector2(1.0, 0.0), &"left": Vector2(-1.0, 0.0), &"forward": Vector2(0.0, -1.0), &"backward": Vector2(0.0, 1.0)}
## Stopa „na ziemi”: palce nie wyżej niż tyle nad swoim najniższym położeniem [m].
const PLANTED_Y: float = 0.02
const MAX_SLIP: float = 0.035


func _track_pos(skel: Skeleton3D, anim: Animation, bone: int, t: float) -> Transform3D:
	var name := skel.get_bone_name(bone)
	var q := skel.get_bone_rest(bone).basis.get_rotation_quaternion()
	var o := skel.get_bone_rest(bone).origin
	var r := anim.find_track(NodePath("%%GeneralSkeleton:%s" % name), Animation.TYPE_ROTATION_3D)
	var p := anim.find_track(NodePath("%%GeneralSkeleton:%s" % name), Animation.TYPE_POSITION_3D)
	if r >= 0:
		q = anim.rotation_track_interpolate(r, t)
	if p >= 0:
		o = anim.position_track_interpolate(p, t)
	var local := Transform3D(Basis(q), o)
	var parent := skel.get_bone_parent(bone)
	return _track_pos(skel, anim, parent, t) * local if parent >= 0 else local


## Palce obu stóp w świecie (oś gracza) co klatkę fizyki, gdy kapsuła jedzie krzywą LocomotionState.
func _feet(a: CharacterAnimator, clip: String, dir: StringName, scale: float = 1.0) -> Array[Dictionary]:
	var loco := LocomotionState.new()
	loco.evade_scale = scale
	loco.try_trigger_evade(DIRS[dir], null)
	var anim := a.anim_player.get_animation(clip)
	var pos := Vector3.ZERO
	var out: Array[Dictionary] = []
	for i in 41:
		if i > 0:
			pos += loco.step(1.0 / 60.0, Vector2.ZERO, true, 0.0, false) / 60.0
		var row := {"pos": pos}
		for side in ["Left", "Right"]:
			var g := _track_pos(a.skeleton, anim, a.skeleton.find_bone(side + "Toes"), i / 60.0).origin
			# Szkielet patrzy w +Z, gracz w -Z (rig obrócony o 180°).
			row[side] = pos + Vector3(-g.x, g.y, -g.z)
		out.append(row)
	return out


static func _slip(rows: Array[Dictionary], side: String, from: int, to: int) -> float:
	var worst := 0.0
	var start: Vector3 = rows[from][side]
	for i in range(from, to + 1):
		var d: Vector3 = rows[i][side] - start
		worst = maxf(worst, Vector2(d.x, d.z).length())
	return worst


func _player() -> RefCounted:
	var pr = Probe.new()
	await pr.build(tree)
	return pr


func test_push_foot_by_direction_and_alternation() -> void:
	assert_eq(EvadeClips.push_foot(&"right", 1.0, 0.1, 0.1, "L", false), "L", "w prawo odbija lewa")
	assert_eq(EvadeClips.push_foot(&"left", -1.0, 0.1, 0.1, "R", false), "R", "w lewo odbija prawa")
	for d in [&"forward", &"backward"]:
		assert_eq(EvadeClips.push_foot(d, 0.0, 0.1, 0.1, "L", false), "R", "%s: na przemian" % d)
		assert_eq(EvadeClips.push_foot(d, 0.0, 0.1, 0.1, "R", false), "L", "%s: na przemian" % d)
		assert_eq(EvadeClips.push_foot(d, 0.0, 0.1, 0.25, "L", false), "L", "%s: w kroku odbija noga stojąca" % d)
		assert_eq(EvadeClips.push_foot(d, 0.0, 0.25, 0.1, "R", false), "R", "%s: w kroku odbija noga stojąca" % d)
		assert_eq(EvadeClips.push_foot(d, 0.0, 0.1, 0.25, "L", true), "R", "%s: z rzędu odbija noga, na której wylądował" % d)
		assert_eq(EvadeClips.push_foot(d, 0.7, 0.1, 0.1, "L", false), "L", "%s w prawo: lewa" % d)
		assert_eq(EvadeClips.push_foot(d, -0.7, 0.1, 0.1, "R", false), "R", "%s w lewo: prawa" % d)


func test_feet_do_not_slip_and_landing_foot_is_the_other_one() -> void:
	var pr = await _player()
	var a: CharacterAnimator = pr.p.body_animator
	for key: StringName in EvadeClips.CLIPS:
		var clip := String(EvadeClips.CLIPS[key])
		assert_true(a.has_clip(clip), clip + ": klip jest")
		var dir := StringName(String(key).get_slice("/", 0))
		var push := "Left" if String(key).ends_with("/L") else "Right"
		var land := "Right" if push == "Left" else "Left"
		for scale: float in [1.0, 1.1]:
			var rows := _feet(a, clip, dir, scale)
			var tag := "%s x%.1f" % [clip, scale]
			var push_off := _slip(rows, push, 0, 4)
			var landing := _slip(rows, land, 23, 30)
			gut_log("%s poślizg: odbicie %.3f m, lądowanie %.3f m" % [tag, push_off, landing])
			assert_lt(push_off, MAX_SLIP, "%s: stopa odbicia stoi (%.3f)" % [tag, push_off])
			assert_lt(landing, MAX_SLIP, "%s: stopa lądowania stoi (%.3f)" % [tag, landing])
			# Lot: obie stopy nad ziemią; noga lądowania dotyka ziemi pierwsza.
			var ground := minf(float((rows[0]["Left"] as Vector3).y), float((rows[0]["Right"] as Vector3).y))
			var air := 0
			var first := {"Left": 99, "Right": 99}
			for i in range(5, 41):
				var up := {}
				for side in ["Left", "Right"]:
					up[side] = float((rows[i][side] as Vector3).y) > ground + PLANTED_Y
					if i > 12 and not up[side]:
						first[side] = mini(int(first[side]), i)
				if up["Left"] and up["Right"]:
					air += 1
			assert_gt(air, 6, tag + ": jest lot")
			assert_lt(first[land], first[push], tag + ": ląduje noga przeciwna do odbicia")
			# Koniec klipu: stopy na miejscu w gardzie.
			for side in ["Left", "Right"]:
				var rest: Vector3 = (rows[40][side] - rows[40]["pos"]) - (rows[0][side] as Vector3)
				assert_lt(rest.length(), 0.03, "%s: %s stopa wraca do gardy" % [tag, side])
	await pr.free_scene()


func gut_log(text: String) -> void:
	print("    ", text)


## Czas, dystans i i-frames: 3,4 m w evade_duration, nietykalność przez pierwszą 1/3 przebiegu.
func test_distance_duration_and_iframes() -> void:
	for dir: StringName in DIRS:
		var loco := LocomotionState.new()
		loco.try_trigger_evade(DIRS[dir], null)
		assert_almost_eq(loco.evade_duration, EvadeClips.MOVE_SEC, 1e-6, "czas ruchu = czas klipu")
		var d := Vector3.ZERO
		var inv := 0
		var n := 0
		var fastest := 0.0
		while loco.is_evading() and n < 200:
			inv += 1 if loco.is_invulnerable() else 0
			var v := loco.step(1.0 / 60.0, Vector2.ZERO, true, 0.0, false)
			fastest = maxf(fastest, v.length())
			d += v / 60.0
			n += 1
		assert_almost_eq(d.length(), 3.4, 0.05, "%s: dystans" % dir)
		assert_almost_eq(float(n) / 60.0, loco.dodge_duration(), 0.02, "%s: czas" % dir)
		assert_almost_eq(float(inv) / float(n), 1.0 / 3.0, 0.04, "%s: i-frames przez pierwszą 1/3" % dir)
		assert_lt(fastest, 9.5, "%s: szczyt prędkości niższy niż dawne 12,75 m/s" % dir)
	assert_almost_eq(EvadeClips.LAND_SEC / EvadeClips.MOVE_SEC, LocomotionState.evade_land_start(), 0.03, "lądowanie w klipie i w krzywej")


## Każda broń ma klip z własną gardą: dłonie względem klatki jak w postawie, w FPP i z zewnątrz.
func test_every_weapon_keeps_its_guard() -> void:
	var pr = await _player()
	var a: CharacterAnimator = pr.p.body_animator
	var skel := a.skeleton
	var chest := skel.find_bone("UpperChest")
	for weapon: String in a.anim_map["weapons"]:
		for key in ["idle_clip", "tpp_idle_clip"]:
			var idle := String(a.anim_map["weapons"][weapon].get(key, ""))
			for base: String in EvadeClips.CLIPS.values():
				var clip := "%s+%s" % [base, idle]
				assert_true(a.has_clip(clip), clip)
				if not a.has_clip(clip):
					continue
				var ia := a.anim_player.get_animation(idle)
				var ca := a.anim_player.get_animation(clip)
				for hand in ["LeftHand", "RightHand"]:
					var h := skel.find_bone(hand)
					var want := (_track_pos(skel, ia, chest, 0.0).affine_inverse() * _track_pos(skel, ia, h, 0.0)).origin
					for t: float in [0.0, 0.15, 0.4]:
						var got := (_track_pos(skel, ca, chest, t).affine_inverse() * _track_pos(skel, ca, h, t)).origin
						if got.distance_to(want) > 0.01:
							assert_lt(got.distance_to(want), 0.01, "%s %s: garda" % [clip, hand])
	await pr.free_scene()


## W grze: kolejne uniki w przód zmieniają nogę, kamera opada, przechyla się lekko i wraca do zera.
func test_player_alternates_feet_and_camera_returns() -> void:
	var pr = await _player()
	await pr.ready_weapon(&"sword_1h")
	var p: PlayerController = pr.p
	var pushes: Array[String] = []
	var steps: Array = []
	p.body_animator.evade_step.connect(func(foot: int, landing: bool) -> void: steps.append([foot, landing]))
	for round_i in 2:
		p.locomotion.dodge_charges = 2
		p.stamina.reset()
		pr.pin.move = Vector2(0.0, -1.0)
		pr.pin.tap(&"dodge")
		await pr.wait(2)
		pr.pin.move = Vector2.ZERO
		pushes.append(p.body_animator.last_push_foot)
		await pr.wait(70)
	assert_ne(pushes[0], pushes[1], "przód: nogi na przemian")
	assert_eq(steps.size(), 4, "odbicie i lądowanie w każdym uniku")
	if steps.size() == 4:
		assert_eq(steps[0][0], -int(steps[1][0]), "ląduje druga noga")
	for dir: StringName in DIRS:
		p.locomotion.dodge_charges = 2
		p.stamina.reset()
		pr.pin.move = DIRS[dir]
		pr.pin.tap(&"dodge")
		var low := 0.0
		var high := 0.0
		var angle := 0.0
		for i in 80:
			await pr.wait(1)
			if i == 1:
				pr.pin.move = Vector2.ZERO
			low = minf(low, p.fpp_camera.evade_offset.y)
			high = maxf(high, p.fpp_camera.evade_offset.y)
			angle = maxf(angle, p.fpp_camera.evade_rotation.length())
		assert_lt(low, -0.03, "%s: ugięcie widać w kamerze" % dir)
		assert_ge(low, -p.fpp_camera.evade_max_dip - 1e-4, "%s: ugięcie w limicie" % dir)
		assert_le(high, p.fpp_camera.evade_max_lift + 1e-4, "%s: uniesienie w limicie" % dir)
		assert_le(rad_to_deg(angle), 2.21, "%s: kąt kamery mały" % dir)
		assert_almost_eq(p.fpp_camera.evade_offset.length(), 0.0, 0.002, "%s: kamera wróciła" % dir)
		assert_almost_eq(p.fpp_camera.evade_rotation.length(), 0.0, 0.002, "%s: obrót wrócił" % dir)
	await pr.free_scene()


func test_head_bob_setting_disables_dodge_camera() -> void:
	var pr = await _player()
	var p: PlayerController = pr.p
	p.fpp_camera.head_bob_enabled = false
	pr.pin.move = Vector2(1.0, 0.0)
	pr.pin.tap(&"dodge")
	for _i in 30:
		await pr.wait(1)
		assert_eq(p.fpp_camera.evade_offset, Vector3.ZERO, "wyłączone bujanie: kamera bez ruchu uniku")
	await pr.free_scene()


## Sonda próbkuje na process_frame, czyli PRZED _process: "dt" próbki i to czas ruchu widocznego dopiero w i+1
## (fizyka: w i). Po zacięciu klatki krok dzieliłby się przez zły czas; przy równych klatkach nic to nie zmienia.
static func _align_time(s: Array[Dictionary]) -> void:
	for i in range(s.size() - 1, 0, -1):
		s[i]["dt"] = maxf(float(s[i]["dt"]), float(s[i - 1]["dt"]))


## Przejścia: z marszu, z bloku i z ciosu w unik, potem w cios, blok i marsz — bez skoków dłoni.
func test_transitions_into_and_out_of_dodge() -> void:
	var pr = await _player()
	var press := func(x: StringName) -> Callable: return func() -> void: pr.pin.press(x)
	var release := func(x: StringName) -> Callable: return func() -> void: pr.pin.release(x)
	var tap := func(x: StringName) -> Callable: return func() -> void: pr.pin.tap(x)
	var walk := func() -> void: pr.pin.move = Vector2(0.0, -0.5)
	var side := func() -> void:
		pr.pin.move = Vector2(1.0, 0.0)
		pr.pin.tap(&"dodge")
	var stop := func() -> void: pr.pin.move = Vector2.ZERO
	var cases := {
		"marsz>unik>marsz": [80, {2: walk, 24: side, 26: walk, 70: stop}],
		"blok>unik>blok": [90, {2: press.call(&"blok"), 30: release.call(&"blok"), 31: side, 32: stop, 64: press.call(&"blok"), 85: release.call(&"blok")}],
		"cios>unik>cios": [110, {2: tap.call(&"attack_light"), 12: side, 13: stop, 45: tap.call(&"attack_light")}],
	}
	for weapon: StringName in [&"dagger", &"sword_1h", &"sword_2h", &"axe"]:
		for name: String in cases:
			await pr.ready_weapon(weapon)
			pr.p.locomotion.dodge_charges = 2
			var before: int = pr.p.locomotion.dodge_executions
			var s: Array[Dictionary] = await pr.record(int(cases[name][0]), cases[name][1])
			_align_time(s)
			var tag := "%s %s" % [weapon, name]
			assert_eq(pr.p.locomotion.dodge_executions, before + 1, tag + ": unik wykonany")
			assert_lt(Probe.max_hand_step(s), 0.30 if weapon == &"dagger" else 0.22, tag + ": krok dłoni")
			var seen := false
			for row in s:
				seen = seen or String(row["clip"]).begins_with("Dodge_Right_PushL")
			assert_true(seen, tag + ": klip uskoku")
			pr.pin.release_all()
			await pr.wait(30)
			assert_false(pr.p.body_animator.is_evade_clip(), tag + ": po uniku postawa albo ruch")
	await pr.free_scene()


## Przeciwnik AI (człowiek) gra ten sam uskok z własną bronią.
func test_enemy_uses_the_same_sidestep() -> void:
	var pr = await _player()
	var d := EnemyDirector.new()
	d.height_fn = func(_x: float, _z: float) -> float: return 0.0
	pr.root.add_child(d)
	await tree.process_frame
	d.build(null, pr.p)
	d._pressure_tick = 1e9
	var e := d.spawn_at(Vector3(6.0, 0.05, -6.0), PI, &"axe", 7, 3)
	await pr.wait(20)
	assert_gt(e.body_animator.play_dodge(&"left", 0.5, -1.0), 0.0)
	assert_eq(e.body_animator.last_push_foot, "R")
	assert_true(e.body_animator.get_current_clip().begins_with("Dodge_Left_PushR+"), "klip z postawą broni: " + e.body_animator.get_current_clip())
	d.active.erase(e)
	e.queue_free()
	await pr.free_scene()
