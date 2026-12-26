extends GutTest

## Wężolud (scripts/ai/monster_wezoludz.gd, dane i liczby: data/monsters.json -> wezoludz): model i klipy, ogon na
## ziemi w każdym klipie i na rampie, ciosy (trafienie, blok, unik, skok nad ogonem), przerwanie i odwrót, śmierć na
## schodach, zakręt korytarza 1,6 m, spawn z markera i spokój na posterunku.

const KIND := &"wezoludz"
const CLIPS := {
	&"idle": true, &"coil": true, &"alert": true, &"walk": true, &"run": true, &"back": true, &"turn_l": true, &"turn_r": true,
	&"claws": false, &"bite": false, &"sweep": false, &"hit_light": false, &"hit_heavy": false, &"stagger": false, &"death": false,
}
## Największe dopuszczalne zagłębienie siatki w ziemię [m].
const SINK_MAX := 0.03
## Promienie ogona na końcach członów (połowa grubości siatki).
const RADII: Array[float] = [0.18, 0.17, 0.145, 0.11, 0.10, 0.095, 0.088, 0.075, 0.06, 0.05, 0.042, 0.034, 0.026, 0.02]


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _box(root: Node3D, size: Vector3, pos: Vector3, roll: float = 0.0) -> void:
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	body.position = pos
	body.rotation.z = roll
	root.add_child(body)


func _arena(player_at: Vector3) -> Dictionary:
	var root := Node3D.new()
	tree.root.add_child(root)
	_box(root, Vector3(80.0, 1.0, 80.0), Vector3(0.0, -0.5, 0.0))
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	p.position = player_at + Vector3(0.0, 0.02, 0.0)
	root.add_child(p)
	await _frames(4)
	return {"root": root, "p": p}


func _spawn(a: Dictionary, at: Vector3, yaw: float = PI, autonomous: bool = false) -> MonsterWezoludz:
	var m := ArenaMonster.spawn(a["root"], KIND, at + Vector3(0.0, 0.02, 0.0), yaw, 6, 3) as MonsterWezoludz
	m.autonomous = autonomous
	await _frames(3)
	return m


func _close(a: Dictionary) -> void:
	(a["root"] as Node3D).queue_free()
	await tree.process_frame
	await tree.process_frame


func _ground(m: Node3D, at: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 0.6, at + Vector3.DOWN * 3.0, 1)
	var hit := m.get_world_3d().direct_space_state.intersect_ray(q)
	return -INF if hit.is_empty() else (hit["position"] as Vector3).y


# --- model i klipy --------------------------------------------------------------------------------

func test_model_clips_and_markers() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 20.0))
	var m := await _spawn(a, Vector3.ZERO)
	assert_eq(m.skeleton.get_bone_count(), 27, "kości")
	for c: StringName in CLIPS:
		assert_true(m.anim.has_animation(c), "klip %s" % c)
		assert_eq(m.anim.get_animation(c).loop_mode == Animation.LOOP_LINEAR, CLIPS[c], "%s: pętla" % c)
	for marker in [&"Marker_Mouth", &"Marker_Eyes", &"Marker_Hit", &"Marker_Claw_L", &"Marker_Claw_R"]:
		assert_true(m.markers.has(marker), String(marker))
	var mi := m.visual.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var tris := 0
	for s in mi.mesh.get_surface_count():
		tris += (mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	assert_lt(tris, 16000, "budżet trójkątów: %d" % tris)
	assert_almost_eq(mi.get_aabb().end.y, 2.3, 0.12, "wysokość")
	var eyes := m.global_basis.inverse() * (m.marker_position(&"Marker_Eyes", Vector3.ZERO) - m.global_position)
	assert_lt(eyes.z, 0.0, "twarz w stronę -Z")
	assert_gt(eyes.y, 1.7, "oczy na wysokości głowy")
	for key: StringName in [&"claws", &"bite", &"sweep"]:
		var end := float(m.attack_cfg(key)["clip_sec"])
		assert_le(end, m.anim.get_animation(key).length + 0.001, "%s: atak mieści się w klipie" % key)
		for t: float in m.attack_cfg(key)["hit_times"]:
			assert_gt(t, 0.8, "%s: czytelny zamach" % key)
			assert_lt(t, end - 0.6, "%s: powrót po ciosie" % key)
	await _close(a)


## Siatka po skinningu (CPU, co drugi wierzchołek) nie wchodzi pod ziemię, a ogon na niej leży.
func test_tail_slides_on_ground_in_every_clip() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 20.0))
	var m := await _spawn(a, Vector3.ZERO)
	m.set_physics_process(false)
	m.global_position = Vector3.ZERO
	var mi := m.visual.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var arr := mi.mesh.surface_get_arrays(0)
	var verts := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var bones := arr[Mesh.ARRAY_BONES] as PackedInt32Array
	var weights := arr[Mesh.ARRAY_WEIGHTS] as PackedFloat32Array
	var per := bones.size() / verts.size()
	var bone_of: Array[int] = []
	for i in mi.skin.get_bind_count():
		var b := mi.skin.get_bind_bone(i)
		bone_of.append(b if b >= 0 else m.skeleton.find_bone(mi.skin.get_bind_name(i)))
	var tail_from := m.skeleton.find_bone("Tail05")
	var tail_to := m.skeleton.find_bone("Tail14")
	for c: StringName in CLIPS:
		var length := m.anim.get_animation(c).length
		var lowest := INF
		var lifted := 0.0
		for k in 8:
			m.state = ArenaMonster.State.ATTACK  # klip wybiera test, nie ruch
			m._play(c, 0.0)
			m.anim.seek(length * (k + 0.5) / 8.0, true)
			m._ground_ready = false
			m._animate(0.0)
			var binds: Array[Transform3D] = []
			for i in bone_of.size():
				binds.append(m.skeleton.global_transform * m.skeleton.get_bone_global_pose(bone_of[i]) * mi.skin.get_bind_pose(i))
			var under := {}  # najniższy wierzchołek każdego członu ogona
			for v in range(0, verts.size(), 2):
				var y := 0.0
				var top := 0
				for j in per:
					var w := weights[v * per + j]
					if w > 0.0:
						y += (binds[bones[v * per + j]] * verts[v]).y * w
						if w > weights[v * per + top]:
							top = j
				lowest = minf(lowest, y)
				var bone := bone_of[bones[v * per + top]]
				if bone >= tail_from and bone <= tail_to:
					under[bone] = minf(float(under.get(bone, INF)), y)
			for bone: int in under:
				lifted = maxf(lifted, under[bone])
		assert_gt(lowest, -SINK_MAX - 0.001, "%s: nic pod ziemią (%.3f m)" % [c, lowest])
		if c != &"coil" and c != &"sweep" and c != &"death":  # zwoje leżą na sobie, a bijący ogon unosi się nad ziemię
			assert_lt(lifted, 0.05, "%s: ogon leży na ziemi (%.3f m)" % [c, lifted])
	await _close(a)


## Tempo klipu wynika z prędkości ciała, więc fala stoi względem ziemi.
func test_slither_tempo_follows_speed() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 30.0))
	var m := await _spawn(a, Vector3.ZERO)
	for i in 90:
		await tree.physics_frame
		if i > 60:
			var v := Vector2(m.velocity.x, m.velocity.z).length()
			assert_eq(m.clip, &"run", "pościg")
			assert_almost_eq(m.anim.speed_scale, v / m.clip_speed(&"run"), 0.12, "tempo do prędkości %.2f" % v)
			break
	await _close(a)


# --- walka ------------------------------------------------------------------------------------------

## Wykonuje atak z `dist` m; `act` dostaje (potwór, gracz, czas do uderzenia) co klatkę. Zwraca obrażenia.
func _fight(key: StringName, dist: float, act: Callable = Callable()) -> Dictionary:
	var a := await _arena(Vector3(0.0, 0.0, dist))
	var p := a["p"] as PlayerController
	var m := await _spawn(a, Vector3.ZERO)
	m.target = p
	m.set_cooldown(&"sweep", 60.0)
	var got: Array[float] = []
	p.damage_taken.connect(func(d: float) -> void: got.append(d))
	p.max_hp = 100000.0
	p.current_hp = 100000.0
	assert_true(m.start_attack(key), "%s: start" % key)
	var hits := m.hit_times(key)
	var frames := 0
	while m.state == ArenaMonster.State.ATTACK and frames < 260:
		if act.is_valid():
			act.call(m, p, hits[0] - m.attack_t)
		await tree.physics_frame
		frames += 1
	var out := {"hits": got.duplicate(), "sum": got.reduce(func(s: float, d: float) -> float: return s + d, 0.0), "mode": m.mode,
		"misses": m.misses, "frames": frames, "landed": int(m.attacks_landed.get(key, 0)), "length": m.attack_length(key)}
	await _close(a)
	return out


func test_every_attack_hits_a_standing_player() -> void:
	for row: Array in [[&"claws", 2.1, 2], [&"bite", 3.6, 1], [&"sweep", 2.0, 1]]:
		var r := await _fight(row[0], row[1])
		assert_eq((r["hits"] as Array).size(), row[2], "%s: liczba trafień" % row[0])
		assert_eq(r["misses"], 0, "%s: bez pudła" % row[0])
		assert_ge(float(r["frames"]) / 60.0, float(r["length"]) - 0.1, "%s: pełny zamach, cios i powrót" % row[0])


func test_dodge_avoids_every_attack_and_miss_ends_in_withdraw() -> void:
	for row: Array in [[&"claws", 2.1, Vector2(0.0, 1.0)], [&"bite", 3.6, Vector2(1.0, 0.0)], [&"sweep", 2.6, Vector2(0.0, 1.0)]]:
		var state := {"done": false}
		var r := await _fight(row[0], row[1], func(m: MonsterWezoludz, p: PlayerController, left: float) -> void:
			var dir: Vector2 = row[2]
			var away := (p.global_position - m.global_position) * Vector3(1.0, 0.0, 1.0)
			var world := away.normalized() * dir.y + away.normalized().cross(Vector3.UP) * dir.x
			if left < 0.26 and not state["done"]:
				state["done"] = true
				var local := p.global_basis.inverse() * world
				assert_eq(p.locomotion.try_trigger_evade(Vector2(local.x, local.z), p.stamina), &"dodge", "%s: unik" % row[0]))
		assert_eq((r["hits"] as Array).size(), 0, "%s: unik w porę omija cios" % row[0])
		assert_eq(r["misses"], 1, "%s: pudło policzone" % row[0])
		assert_eq(r["mode"], MonsterWezoludz.Mode.WITHDRAW, "%s: po chybieniu odpełza" % row[0])


## Blok trzymany od początku zamachu osłabia lekkie cięcie szponami. Ukąszenie jest ciężkie: łamie zwykłą gardę
## (combat_feel.json -> block.heavy_breaks_guard), a blok uniesiony w ostatniej chwili (perfect block) je zatrzymuje.
func test_block_and_perfect_block() -> void:
	var open := await _fight(&"claws", 2.1)
	var guarded := await _fight(&"claws", 2.1, _hold_block.bind(INF))
	assert_gt(float(open["sum"]), 0.0, "szpony: bez bloku boli")
	assert_lt(float((guarded["hits"] as Array)[0]), float((open["hits"] as Array)[0]) * 0.8, "szpony: blok zmniejsza obrażenia")
	var bite := await _fight(&"bite", 3.6, _hold_block.bind(0.27))
	assert_eq((bite["hits"] as Array).size(), 0, "ukąszenie: perfect block zatrzymuje je w całości")


## Od `from` s przed uderzeniem obraca gracza do potwora i trzyma klawisz bloku.
func _hold_block(m: MonsterWezoludz, p: PlayerController, left: float, from: float) -> void:
	p.look_at(Vector3(m.global_position.x, p.global_position.y, m.global_position.z))
	if left > from:
		return
	var pin := p.combat_input as AiCombatInput
	if pin == null:
		pin = AiCombatInput.new()
		p.combat_input = pin
		pin.begin_frame()
		pin.press(&"blok")


## Skok w porę przenosi gracza nad bijącym ogonem.
func test_jump_clears_tail_sweep() -> void:
	var r := await _fight(&"sweep", 2.0, func(m: MonsterWezoludz, p: PlayerController, _left: float) -> void:
		var t := m.attack_t
		p.global_position.y = 0.95 if t > 1.0 and t < 1.72 else 0.02)
	assert_eq((r["hits"] as Array).size(), 0, "ogon przechodzi pod graczem")


func test_heavy_hit_interrupts_windup_but_not_the_lunge() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 2.2))
	var m := await _spawn(a, Vector3.ZERO)
	m.target = a["p"]
	m.start_attack(&"claws")
	await _frames(20)
	assert_eq(m.take_hit(5.0, 1, true, Vector3(0.0, 0.0, -1.0), a["p"])["reaction"], &"stagger", "ciężki cios przerywa zamach")
	assert_eq(m.state, ArenaMonster.State.STAGGER)
	assert_true(m.clip in [&"hit_heavy", &"stagger"], "klip zachwiania: %s" % m.clip)
	var from := m.global_position
	await _frames(70)
	assert_lt(from.distance_to(m.global_position), 2.0, "ciężkie ciało nie odlatuje od ciosu")
	assert_true(m.retreats > 0 or m.mode in [MonsterWezoludz.Mode.WITHDRAW, MonsterWezoludz.Mode.CIRCLE], "potem łapie dystans")
	(a["p"] as PlayerController).god_mode = true
	m.reset_for_spawn(Vector3(0.0, 0.02, -1.4), PI, 6, 3)
	await _frames(2)
	m.target = a["p"]
	m.start_attack(&"bite")
	while m.attack_phase == &"windup":
		await tree.physics_frame
	assert_eq(m.take_hit(5.0, 1, true, Vector3(0.0, 0.0, -1.0), a["p"])["reaction"], &"flinch", "rzutu w locie nie da się zatrzymać")
	await _close(a)


## Dłuższa walka sam na sam: krąży, atakuje różnymi ciosami, odpełza; ogon stale na ziemi.
func test_fight_circles_strikes_and_withdraws() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 9.0))
	(a["p"] as PlayerController).god_mode = true
	var m := await _spawn(a, Vector3.ZERO, PI, true)
	var seen := {}
	var lowest := INF
	for i in 60 * 30:
		await tree.physics_frame
		seen[m.mode] = true
		for q in m.tail_points().slice(1):
			lowest = minf(lowest, q.y)
	assert_true(seen.has(MonsterWezoludz.Mode.CIRCLE) and seen.has(MonsterWezoludz.Mode.COMMIT) and seen.has(MonsterWezoludz.Mode.WITHDRAW), "wszystkie tryby")
	var total := 0
	for k in m.attacks_started:
		total += int(m.attacks_started[k])
	assert_ge(total, 5, "ciosy w 30 s: %s" % m.attacks_started)
	assert_ge(m.attacks_started.size(), 2, "różne ciosy")
	assert_gt(lowest, -SINK_MAX, "ogon nad ziemią (%.3f m)" % lowest)
	await _close(a)


# --- miecz ------------------------------------------------------------------------------------------

## Uzbrojony: w spokoju miecz na plecach, w walce w prawej dłoni (chwyt kształtem docelowym); bije klingami.
func test_armed_variant_holds_sword_and_uses_its_clips() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 35.0))
	(a["p"] as PlayerController).god_mode = true
	var m := await _spawn(a, Vector3.ZERO, 0.0, false)  # tyłem i daleko: nic nie wie o graczu
	var sword := m.skeleton.find_child("Klinga", true, false) as Node3D
	var body := m.visual.find_children("Wezoludz", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var grip := body.find_blend_shape_by_name(&"chwyt_R")
	assert_false(m.armed, "w zwykłej grze szpony")
	assert_false(sword.visible)
	m.set_physics_process(false)  # spokój posterunku: bez celu, stoi
	m.state = ArenaMonster.State.IDLE
	m.set_armed(true)
	await _frames(3)
	assert_true(sword.visible)
	assert_eq(String(sword.get_parent().name), "MieczPlecy", "w spokoju na plecach")
	assert_eq(body.get_blend_shape_value(grip), 0.0)
	m.set_physics_process(true)
	m.autonomous = true
	m.target = a["p"]
	for i in 60 * 30:
		await tree.physics_frame
	assert_eq(String(sword.get_parent().name), "Miecz", "w walce w dłoni")
	assert_eq(body.get_blend_shape_value(grip), 1.0, "chwyt prawej dłoni")
	for key: StringName in m.attacks_started:
		assert_true(key == &"sweep" or String(key).begins_with("miecz_"), "uzbrojony nie bije szponami (%s)" % key)
	assert_gt(m.attacks_started.size(), 0, "atakuje: %s" % m.attacks_started)
	await _close(a)


## Każdy cios miecza da się zablokować i każdy z osobna zatrzymać perfect blockiem. Trzech ciosów kombinacji nie da
## się zbić perfect blockiem po kolei: opuszczenie i przerwa bloku (combat_feel.json) są dłuższe niż odstęp ciosów
## (TODO(blocker: B252)).
func test_every_sword_strike_can_be_blocked_and_perfect_blocked() -> void:
	for key: StringName in [&"miecz_lekki", &"miecz_ciezki", &"miecz_kombo"]:
		var open := await _sword_fight(key, -1, false)
		var guarded := await _sword_fight(key, -1, true)
		var n: int = open["strikes"]
		assert_eq((open["hits"] as Array).size(), n, "%s: bez bloku trafia każdy cios" % key)
		assert_eq((guarded["hits"] as Array).size(), n, "%s: zwykły blok nie pęka" % key)
		for i in mini((guarded["hits"] as Array).size(), (open["hits"] as Array).size()):
			assert_lt(float(guarded["hits"][i]), float(open["hits"][i]) * 0.5, "%s: blok zmniejsza cios %d" % [key, i + 1])
		for i in n:
			var perfect := await _sword_fight(key, i, false)
			assert_eq((perfect["hits"] as Array).size(), n - 1, "%s: perfect block zatrzymuje cios %d (%s)" % [key, i + 1, perfect["hits"]])


## Atak mieczem na stojącego gracza; `parry`: numer ciosu, przed którym blok idzie w górę (-1: żaden), `held`: blok stale.
func _sword_fight(key: StringName, parry: int, held: bool) -> Dictionary:
	var a := await _arena(Vector3(0.0, 0.0, 2.2))
	var p := a["p"] as PlayerController
	var m := await _spawn(a, Vector3.ZERO)
	m.target = p
	m.set_armed(true)
	var got: Array[float] = []
	p.damage_taken.connect(func(d: float) -> void: got.append(d))
	p.max_hp = 100000.0
	p.current_hp = 100000.0
	var pin := AiCombatInput.new()
	p.combat_input = pin
	assert_true(m.start_attack(key), "%s: start" % key)
	var hits := m.hit_times(key)
	var down := false
	while m.state == ArenaMonster.State.ATTACK:
		p.look_at(Vector3(m.global_position.x, p.global_position.y, m.global_position.z))
		var want := held or (parry >= 0 and m.attack_t > hits[parry] - 0.27 and m.attack_t < hits[parry] + 0.05)
		pin.begin_frame()
		if want != down:
			down = want
			if want:
				pin.press(&"blok")
			else:
				pin.release(&"blok")
		await tree.physics_frame
	var out := {"hits": got.duplicate(), "strikes": hits.size()}
	await _close(a)
	return out


# --- przodem do gracza ------------------------------------------------------------------------------

## Kąt w poziomie [st.] między przodem kości (w spoczynku -Z węzła) a kierunkiem do gracza.
func _bone_angle(m: MonsterWezoludz, p: Node3D, bone: String) -> float:
	var sk := m.skeleton
	var i := sk.find_bone(bone)
	var at_rest := sk.global_basis.inverse() * (-m.global_basis.z)
	var rest := sk.get_bone_global_rest(i).basis.orthonormalized()
	var f := sk.global_basis * (sk.get_bone_global_pose(i).basis.orthonormalized() * (rest.inverse() * at_rest))
	var to := p.global_position - m.global_position
	return rad_to_deg(absf(Vector2(f.x, f.z).angle_to(Vector2(to.x, to.z))))


## Wiersz: atak, odstęp, pierś w chwili trafienia [st.], pierś przez cały atak [st.].
func test_chest_and_face_stay_on_player_through_attacks() -> void:
	for row: Array in [[&"claws", 2.1, 20.0, 35.0], [&"bite", 3.6, 20.0, 35.0], [&"sweep", 2.0, 35.0, 45.0],
			[&"miecz_lekki", 2.2, 20.0, 40.0], [&"miecz_ciezki", 2.2, 20.0, 40.0], [&"miecz_kombo", 2.2, 20.0, 40.0]]:
		var key: StringName = row[0]
		var a := await _arena(Vector3(0.0, 0.0, row[1]))
		var p := a["p"] as PlayerController
		p.max_hp = 100000.0
		p.current_hp = 100000.0
		var m := await _spawn(a, Vector3.ZERO)
		m.target = p
		m.set_armed(String(key).begins_with("miecz_"))
		await _frames(20)
		assert_true(m.start_attack(key), "%s: start" % key)
		var hits := m.hit_times(key)
		var next := 0
		var chest := 0.0
		var face := 0.0
		var landed_at: Array[float] = []
		var frames := 0
		while m.state == ArenaMonster.State.ATTACK and frames < 260:
			var before := int(m.attacks_landed.get(key, 0))
			await tree.physics_frame
			frames += 1
			if m.state != ArenaMonster.State.ATTACK:
				break
			var c := _bone_angle(m, p, "Torso")
			chest = maxf(chest, c)
			face = maxf(face, _bone_angle(m, p, "Head"))
			if next < hits.size() and m.attack_t >= hits[next]:
				assert_lt(c, float(row[2]), "%s: pierś w chwili trafienia %d (%.0f st.)" % [key, next + 1, c])
				next += 1
			if int(m.attacks_landed.get(key, 0)) > before:
				landed_at.append(m.attack_t)
		assert_eq(next, hits.size(), "%s: wszystkie chwile sprawdzone" % key)
		assert_lt(chest, float(row[3]), "%s: pierś przez cały atak (%.0f st.)" % [key, chest])
		assert_lt(face, 30.0, "%s: twarz patrzy na gracza (%.0f st.)" % [key, face])
		assert_eq(landed_at.size(), hits.size(), "%s: trafia stojącego" % key)
		for i in mini(landed_at.size(), hits.size()):
			assert_almost_eq(landed_at[i], hits[i], 0.15, "%s: trafienie w swojej chwili" % key)
		await _close(a)


## Zgłoszenie z gry „atakuje plecami”: gracz w ruchu (krąży w sprincie, przebiega obok, unik i przewrót za plecy).
## W żadnej klatce ataku pierś ani twarz nie odwracają się dalej niż na bok (90 st.), a po urwanym albo skończonym
## ciosie potwór obraca się do gracza w ciągu 1,5 s.
func test_never_strikes_with_back_to_a_moving_player() -> void:
	for key: StringName in [&"claws", &"bite", &"sweep", &"miecz_lekki", &"miecz_ciezki", &"miecz_kombo"]:
		var dist := {&"claws": 2.1, &"bite": 3.6, &"sweep": 2.0}.get(key, 2.2) as float
		for how: StringName in [&"krazy", &"przebiega", &"unik", &"przewrot"]:
			for sg: float in [1.0, -1.0]:
				var a := await _arena(Vector3(0.0, 0.0, dist))
				var p := a["p"] as PlayerController
				p.god_mode = true
				p.set_physics_process(false)
				var m := await _spawn(a, Vector3.ZERO)
				m.target = p
				m.set_armed(String(key).begins_with("miecz_"))
				await _frames(20)
				assert_true(m.start_attack(key), "%s: start" % key)
				var r := await _run_around(m, p, m.hit_times(key)[0], how, sg)
				var tag := "%s, %s %+d" % [key, how, int(sg)]
				assert_lt(float(r["chest"]), 90.0, "%s: pierś w ataku (%.0f st.)" % [tag, r["chest"]])
				assert_lt(float(r["face"]), 90.0, "%s: twarz w ataku (%.0f st.)" % [tag, r["face"]])
				for i in 90:
					await tree.physics_frame
				if m.state != ArenaMonster.State.ATTACK:
					assert_lt(_bone_angle(m, p, "Torso"), 45.0, "%s: po ataku obraca się do gracza" % tag)
				await _close(a)


## Rusza graczem według `how`, dopóki trwa atak; zwraca największe kąty piersi i głowy w klatkach ataku.
func _run_around(m: MonsterWezoludz, p: PlayerController, hit: float, how: StringName, sg: float) -> Dictionary:
	var out := {"chest": 0.0, "face": 0.0}
	var from := Vector3.ZERO
	var t := 0.0
	while m.state == ArenaMonster.State.ATTACK and t < 5.0:
		var rel := (p.global_position - m.global_position) * Vector3(1.0, 0.0, 1.0)
		var at := p.global_position
		match how:
			&"krazy":
				at = m.global_position + rel.rotated(Vector3.UP, sg * 6.0 / maxf(rel.length(), 1.0) / 60.0)
			&"przebiega":
				if t > hit - 0.7:
					from = p.global_position if from == Vector3.ZERO else from
					at = p.global_position.move_toward(from + Vector3(sg * 1.4, 0.0, -6.0), 6.5 / 60.0)
			_:
				var span := 0.3 if how == &"unik" else 0.55
				if t > hit - span:
					from = rel if from == Vector3.ZERO else from
					at = m.global_position + from.rotated(Vector3.UP, sg * PI * 0.92 * clampf((t - hit + span) / span, 0.0, 1.0))
		p.global_position = Vector3(at.x, 0.02, at.z)
		await tree.physics_frame
		t += 1.0 / 60.0
		if m.state == ArenaMonster.State.ATTACK:
			out["chest"] = maxf(out["chest"], _bone_angle(m, p, "Torso"))
			out["face"] = maxf(out["face"], _bone_angle(m, p, "Head"))
	return out


## Przyczyna „ciągle atakuje plecami”: załoga zamku wisiała pod obróconym węzłem Zamek (110 st.), a potwory obracają
## się w kątach świata. Na prawdziwej mapie, pod reżyserem zamku, stają przodem do gracza i tak uderzają.
func test_castle_garrison_faces_and_strikes_the_player() -> void:
	var w := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(w)
	await _frames(40)
	w.enemies.set_enemies_enabled(false)
	var d: EnemyDirector = w.castle.director
	d.set_enemies_enabled(false)
	assert_true(d.global_basis.is_equal_approx(Basis.IDENTITY), "reżyser zamku bez obrotu")
	var at := (w.castle.find_child("ENEMY_Wezoludz_Z01", true, false) as Node3D).global_position
	var p := w.player
	p.god_mode = true
	p.set_physics_process(false)
	for i in 4:
		var side := Vector3(0.0, 0.0, 2.1).rotated(Vector3.UP, TAU * i / 4.0 + 0.3)
		p.global_position = at + side + Vector3(0.0, 0.05, 0.0)
		var m := ArenaMonster.spawn(d, KIND, at + Vector3(0.0, 0.02, 0.0), atan2(-side.x, -side.z), 9, 3) as MonsterWezoludz
		m.autonomous = false
		m.director = null
		m.target = p
		var key: StringName = &"claws" if i < 2 else &"miecz_kombo"
		m.set_armed(i >= 2)
		await _frames(60)
		assert_lt(_bone_angle(m, p, "Torso"), 30.0, "strona %d: stoi przodem" % i)
		assert_true(m.start_attack(key), "strona %d: atak rusza" % i)
		var worst := 0.0
		while m.state == ArenaMonster.State.ATTACK:
			p.global_position = at + side + Vector3(0.0, 0.05, 0.0)
			await tree.physics_frame
			worst = maxf(worst, _bone_angle(m, p, "Torso"))
		assert_lt(worst, 45.0, "strona %d: pierś przez cały atak (%.0f st.)" % [i, worst])
		assert_eq(m.aborted, 0, "strona %d: cios niepotrzebnie urwany" % i)
		m.queue_free()
		await tree.process_frame
	w.queue_free()
	await tree.process_frame
	await tree.process_frame


## Gracz z boku albo z tyłu: najpierw obrót, cios rusza dopiero przodem.
func test_does_not_start_attack_sideways() -> void:
	for at: Vector3 in [Vector3(2.2, 0.0, 0.0), Vector3(0.0, 0.0, -2.2), Vector3(-1.6, 0.0, 1.2)]:
		var a := await _arena(at)
		var p := a["p"] as PlayerController
		p.god_mode = true
		var m := await _spawn(a, Vector3.ZERO)
		m.target = p
		for key: StringName in [&"claws", &"bite", &"sweep"]:
			assert_false(m.start_attack(key), "%s: nie rusza, gdy gracz w %s" % [key, at])
		m.autonomous = true
		var started := false
		for i in 60 * 12:
			await tree.physics_frame
			if m.state == ArenaMonster.State.ATTACK:
				var to := (p.global_position - m.global_position) * Vector3(1.0, 0.0, 1.0)
				assert_lt(rad_to_deg((-m.global_basis.z).angle_to(to.normalized())), 40.0, "rusza przodem (%s)" % at)
				started = true
				break
		assert_true(started, "po obrocie atakuje (%s)" % at)
		await _close(a)


# --- otoczenie --------------------------------------------------------------------------------------

## Korytarz 1,6 m z zakrętem pod kątem prostym, potem rampa schodów 30 stopni i zawrotka na górze.
func test_tail_in_narrow_corridor_turn_and_on_stairs() -> void:
	var a := await _arena(Vector3(0.0, 0.0, -5.5))
	var root := a["root"] as Node3D
	var p := a["p"] as PlayerController
	p.set_physics_process(false)
	_box(root, Vector3(0.4, 5.0, 14.0), Vector3(-1.0, 2.5, -5.2))
	_box(root, Vector3(0.4, 5.0, 12.4), Vector3(1.0, 2.5, -6.2))
	_box(root, Vector3(14.0, 5.0, 0.4), Vector3(6.0, 2.5, 1.8))
	_box(root, Vector3(12.0, 5.0, 0.4), Vector3(6.8, 2.5, -0.2))
	var tilt := atan2(1.36, 2.4)
	_box(root, Vector3(Vector2(2.4, 1.36).length(), 0.2, 1.6), Vector3(5.05 + sin(tilt) * 0.1, 0.68 - cos(tilt) * 0.1, 0.8), tilt)
	_box(root, Vector3(6.0, 1.36, 1.6), Vector3(9.25, 0.68, 0.8))
	var m := await _spawn(a, Vector3(0.0, 0.0, -9.0))
	m.kind_cfg = m.kind_cfg.duplicate(true)
	m.kind_cfg["tactics"]["ring"] = 0.1  # sprawdza drogę, nie krążenie
	var wall := 0.0
	var sink := INF
	for i in 60 * 13:
		var at := m.global_position
		var way := at.z + 9.0 if at.x < 0.9 else 9.8 + at.x
		way = clampf(way + 3.2 if i < 60 * 8 else way - 3.2, 0.5, 20.5)
		p.global_position = Vector3(0.0, 0.0, -9.0 + way) if way < 9.8 else Vector3(way - 9.8, clampf((way - 13.65) / 2.4, 0.0, 1.0) * 1.36, 0.8)
		await tree.physics_frame
		var pts := m.tail_points()
		for k in range(1, pts.size()):
			var q := pts[k]
			var gap := 0.8 - absf(q.x) if q.z < 0.0 else minf(1.6 - q.z, q.x + 0.8)
			if q.z >= 0.0 and q.x > 0.8:
				gap = minf(gap, q.z)
			wall = maxf(wall, RADII[k - 1] - gap)
			sink = minf(sink, q.y - _ground(m, q))
		if i == 60 * 8 - 1:
			assert_gt(m.global_position.x, 7.0, "przeszedł zakręt i schody")
			assert_almost_eq(m.global_position.y, 1.36, 0.05, "stoi na górze")
	assert_lt(m.global_position.x, 7.0, "zawrócił w korytarzu")
	assert_lt(wall, 0.08, "ogon nie wchodzi w ściany (%.3f m)" % wall)
	assert_gt(sink, -SINK_MAX, "ogon nie wchodzi w podłogę ani rampę (%.3f m)" % sink)
	await _close(a)


## Śmierć w połowie schodów: ciało i ogon na stopniach, nic pod podłożem, nic nie odlatuje.
func test_death_on_stairs() -> void:
	var a := await _arena(Vector3(-20.0, 0.0, 0.0))
	var root := a["root"] as Node3D
	for k in 12:
		_box(root, Vector3(0.3, 0.17 * (k + 1), 5.0), Vector3(0.3 * k, 0.17 * (k + 1) * 0.5, 0.0))
	_box(root, Vector3(6.0, 2.04, 5.0), Vector3(6.45, 1.02, 0.0))
	for heavy: bool in [false, true]:
		var m := ArenaMonster.spawn(root, KIND, Vector3(2.1, 1.4, 0.0), -PI * 0.5, 6, 3) as MonsterWezoludz
		m.autonomous = false
		m.set_physics_process(false)
		m._animate(1.0 / 60.0)
		m.set_physics_process(true)
		m.take_hit(1.0e9, 1, heavy, Vector3(-1.0, 0.0, 0.0))
		assert_true(m.is_ragdolling(), "ragdoll")
		var deepest := INF
		var fastest := 0.0
		for i in 420:
			await tree.physics_frame
			if not m.is_ragdolling():
				break
			for b in m.ragdoll.bodies():
				fastest = maxf(fastest, b.linear_velocity.length())
				deepest = minf(deepest, b.global_position.y - _ground(m, b.global_position))
		assert_false(m.is_ragdolling(), "ułożył się")
		assert_gt(deepest, -0.08, "ciężki=%s: nic nie przechodzi przez stopnie (%.3f m)" % [heavy, deepest])
		assert_lt(fastest, 12.0, "ciężki=%s: ogon nie wystrzeliwuje (%.1f m/s)" % [heavy, fastest])
		m.queue_free()
		await tree.process_frame
	await _close(a)


# --- świat --------------------------------------------------------------------------------------------

func test_spawns_from_marker_and_rests_at_post() -> void:
	var a := await _arena(Vector3(30.0, 0.0, 30.0))
	var root := a["root"] as Node3D
	var p := a["p"] as PlayerController
	p.god_mode = true
	var spawns := EnemySpawns.new()
	root.add_child(spawns)
	var g := EnemyGroup.new()
	g.name = "LOK_Wezoludzie"
	g.template = "Straz"
	spawns.add_child(g)
	for i in 2:
		var mk := EnemyMarker.new()
		mk.name = "ENEMY_Wezoludz_%02d" % (i + 1)
		mk.enemy_class = "Wezoludz"
		mk.level = 9
		mk.position = Vector3(i * 4.0, 0.05, 0.0)
		g.add_child(mk)
	var d := EnemyDirector.new()
	d.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(d)
	d.build(null, p)
	d.load_layout(spawns, EnemySpawns.world_settings())
	await _frames(260)
	var found: Array[MonsterWezoludz] = []
	for rec: Dictionary in d.records:
		if rec["node"] is MonsterWezoludz:
			found.append(rec["node"])
	assert_eq(found.size(), 2, "oba z markerów")
	for m in found:
		assert_eq(m.enemy_level, 9, "poziom z markera")
		assert_gt(m.max_hp, HpScaling.enemy_max_hp(9) * 1.2, "HP gatunku")
		assert_not_null(m.post, "posterunek")
		assert_true(m.clip in [&"coil", &"idle"], "spoczywa: %s" % m.clip)
	assert_true(found.any(func(m: MonsterWezoludz) -> bool: return m.clip == &"coil"), "zwinięty na posterunku")
	p.global_position = Vector3(2.0, 0.05, 2.5)
	for i in 60 * 6:
		await tree.physics_frame
		if found.any(func(m: MonsterWezoludz) -> bool: return m.state != ArenaMonster.State.IDLE):
			break
	for m in found:
		assert_eq(m.state, ArenaMonster.State.IDLE, "lud Astorii: nie atakuje gracza")
		assert_false(m.is_in_group(&"enemies"), "nie jest celem broni")
		var hp := m.current_hp
		m.take_hit(50.0, 1, true, Vector3.FORWARD, p)
		assert_eq(m.current_hp, hp, "cios gracza go nie rani")
		assert_eq(m.state, ArenaMonster.State.IDLE, "i nie zaczyna walki")
	await _close(a)


## Uwaga D1: syk rusza na początku zamachu i cichnie długo przed ciosem, a nie razem z nim.
func test_warning_cue_starts_with_the_windup() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 2.1))
	var m := await _spawn(a, Vector3.ZERO)
	m.target = a["p"]
	var cue := m.get_node("MonsterTelegraph") as MonsterTelegraph
	var voice := MonsterWezoludz.hiss().get_length()
	for key: StringName in [&"claws", &"bite", &"sweep"]:
		m.reset_for_spawn(Vector3(0.0, 0.02, 0.0), PI, 6, 3)
		await _frames(2)
		m.target = a["p"]
		var before := cue.cue_count
		m.start_attack(key)
		await _frames(2)
		assert_eq(cue.cue_count, before + 1, "%s: syk od początku zamachu" % key)
		assert_gt(m.hit_times(key)[0] - voice / 1.1, 0.25, "%s: syk kończy się przed ciosem" % key)
	await _close(a)


func test_warning_voice_is_a_project_recording() -> void:
	var s := MonsterAwareness.growl(KIND)
	assert_eq(s, MonsterWezoludz.hiss())
	assert_not_null(s)
	assert_true(s.resource_path.begins_with("res://assets/audio/"), "plik z projektu")
