extends GutTest

## Ruch i zachowania potworów (scripts/ai/monster_{gait,idle,calm,ground_mark}.gd, arena_monster.gd): stopy bez
## poślizgu na płaskim i na zboczu, zmienny bezruch, spokojne zajęcia i ich przerwanie, pasek HP gasnący pod
## ziemią, animowany przezroczysty krąg, wycofanie po ataku i droga odrzutu zgodna z danymi.

const Mark := preload("res://scripts/ai/monster_ground_mark.gd")
const EnemyBarsScript := preload("res://scripts/ui/enemy_bars.gd")
const DT := 1.0 / 60.0
## Największa prędkość stopy podporowej względem gruntu [m/s].
const SLIP_MAX := 0.05


func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


func _arena(player_at: Vector3 = Vector3(0.0, 0.0, 30.0), slope_deg: float = 0.0) -> Dictionary:
	var root := Node3D.new()
	tree.root.add_child(root)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(80.0, 1.0, 80.0)
	cs.shape = shape
	body.add_child(cs)
	body.rotation.z = deg_to_rad(slope_deg)
	body.position = -body.basis.y * 0.5
	root.add_child(body)
	var p := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	p.position = player_at + Vector3(0.0, 0.05, 0.0)
	root.add_child(p)
	await _frames(4)
	return {"root": root, "p": p}


func _spawn(a: Dictionary, kind: StringName, at: Vector3 = Vector3.ZERO, yaw: float = 0.0) -> ArenaMonster:
	var m := ArenaMonster.spawn(a["root"], kind, at + Vector3(0.0, 0.05, 0.0), yaw, 6, 3)
	m.autonomous = false
	await _frames(3)
	return m


func _close(a: Dictionary) -> void:
	(a["root"] as Node3D).queue_free()
	await tree.process_frame
	await tree.process_frame


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func test_planted_feet_do_not_slide_on_flat_and_slope() -> void:
	for slope: float in [0.0, 12.0]:
		for c: Array in [[&"topielec", 1.5], [&"topielec", 3.3], [&"ghul", 2.0], [&"ghul", 5.4]]:
			var a := await _arena(Vector3(0.0, 0.0, 30.0), slope)
			var m := await _spawn(a, c[0], Vector3(-6.0, -6.0 * tan(deg_to_rad(slope)), 0.0), -PI / 2.0)
			m.set_physics_process(false)
			var last := {}
			var slip := 0.0
			var lifted := 0
			var from := m.global_position
			for f in 150:
				await tree.physics_frame
				m._clock += DT
				m.face_dir(Vector3.RIGHT, DT)
				m.set_walk(Vector3.RIGHT, c[1])
				m._move(DT)
				m._animate(DT)
				if f < 40:
					from = m.global_position
					continue
				for leg in m.gait.legs:
					var at: Vector3 = m.gait.contact_point(leg)
					if not leg.down:
						last.erase(leg.side)
						lifted += 1
						continue
					if last.has(leg.side):
						slip = maxf(slip, _flat(at, last[leg.side]) / DT)
					last[leg.side] = at
			var tag := "%s %.1f m/s, zbocze %.0f" % [c[0], c[1], slope]
			assert_gt(_flat(m.global_position, from), 1.0, tag + ": potwór idzie")
			assert_gt(float(lifted), 20.0, tag + ": stopy są przenoszone")
			assert_lt(slip, SLIP_MAX, tag + ": poślizg stopy podporowej")
			await _close(a)


func test_idle_has_several_gestures() -> void:
	for kind: StringName in [&"topielec", &"ghul"]:
		var a := await _arena()
		var m := await _spawn(a, kind)
		m.set_physics_process(false)
		for _i in 60 * 60:
			m.idle.tick(DT, true)
		var distinct := {}
		for g: StringName in m.idle.history:
			distinct[g] = true
		assert_ge(float(distinct.size()), 3.0, "%s: różne gesty w bezruchu (%s)" % [kind, distinct.keys()])
		for i in range(1, m.idle.history.size()):
			assert_ne(m.idle.history[i], m.idle.history[i - 1], "%s: ten sam gest dwa razy z rzędu" % kind)
		await _close(a)


func test_calm_activities_start_at_water_and_break_off_on_hit() -> void:
	var w := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(w)
	await _frames(8)
	var d := w.enemies
	w.player.god_mode = true
	w.player.set_physics_process(false)
	d.set_physics_process(false)
	d.set_enemies_enabled(false)
	w.player.global_position = Vector3(-8.0, 5.0, -30.0)
	for c: Array in [[&"squat", "ENEMY_Topielec_04"], [&"drink", "ENEMY_Topielec_01"], [&"splash", "ENEMY_Topielec_03"]]:
		var idx := -1
		for i in d.records.size():
			if d.records[i]["name"] == c[1]:
				idx = i
		var m: ArenaMonster = d._spawn_monster(idx, d.records[idx]["pos"])
		var nav: Variant = d.nav
		d.nav = null
		await _frames(10)
		m.calm._hit_side = 0
		assert_true(m.calm.force(m, c[0], 0), "%s: jest miejsce" % c[0])
		for _i in 1200:
			await tree.physics_frame
			if m.calm.w >= 0.99:
				break
		assert_ge(m.calm.w, 0.99, "%s: zajęcie się rozkręca" % c[0])
		if c[0] == &"splash":
			assert_gt(m.calm.depth(m, m.global_position.x, m.global_position.z), 0.7, "splash: w wodzie po pas")
		m.take_hit(1.0, w.player.attacker_id, false, Vector3.FORWARD)
		assert_eq(m.calm.phase, m.calm.Phase.RISE, "%s: cios przerywa" % c[0])
		await _frames(30)
		assert_lt(m.calm.w, 0.3, "%s: wyprostowany w pół sekundy" % c[0])
		d.nav = nav
		d.monsters.erase(m)
		m.queue_free()
		await _frames(3)
	w.queue_free()
	await tree.process_frame
	await tree.process_frame


func test_hp_bar_hides_while_submerged() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 6.0))
	var m := await _spawn(a, &"topielec", Vector3.ZERO, PI)
	m.set_physics_process(false)
	var cam := Camera3D.new()
	(a["root"] as Node3D).add_child(cam)
	cam.position = Vector3(0.0, 1.6, 6.0)
	cam.current = true
	var bars: Control = EnemyBarsScript.new()
	tree.root.add_child(bars)
	bars.set("player", a["p"])
	await tree.process_frame
	bars.call("note_hit", m)
	for _i in 30:
		bars.call("advance", DT)
	assert_true(bars.call("is_bar_shown", m), "pasek widoczny nad ziemią")
	m.set("_submerged", true)
	assert_true(m.is_concealed(), "zanurzony = ukryty")
	for _i in 30:
		bars.call("advance", DT)
	assert_false(bars.call("is_bar_shown", m), "pod ziemią bez paska")
	m.set("_submerged", false)
	bars.call("note_hit", m)
	for _i in 30:
		bars.call("advance", DT)
	assert_true(bars.call("is_bar_shown", m), "po wynurzeniu pasek wraca")
	bars.queue_free()
	await _close(a)


func test_ground_mark_is_animated_and_translucent() -> void:
	var a := await _arena()
	var m := await _spawn(a, &"topielec")
	var mark := m.make_ground_mark(Vector3(3.0, 0.0, 0.0), 2.0, Color(0.3, 0.3, 0.2), Mark.STYLE_WATER, 1.0) as Mark
	var code: String = (mark.material_override as ShaderMaterial).shader.code
	assert_true(code.contains("blend_mix") and code.contains("ALPHA"), "przezroczysty")
	assert_true(code.contains("age * turn"), "warstwy kręcą się w czasie")
	assert_true(mark.particles != null, "cząstki")
	for _i in 6:
		await tree.process_frame
	var p0 := mark.progress
	var age0 := mark.age
	for _i in 10:
		await tree.process_frame
	assert_gt(mark.age, age0, "czas płynie")
	assert_ge(mark.progress, p0, "krąg rośnie")
	m.free_mark(mark)
	assert_true(mark.closing, "gaśnie płynnie, nie znika od razu")
	for _i in 2000:
		await tree.process_frame
		if not is_instance_valid(mark):
			break
	assert_false(is_instance_valid(mark), "po zgaśnięciu zwolniony")
	await _close(a)


func test_withdraws_after_close_attack_and_comes_back() -> void:
	var a := await _arena(Vector3(0.0, 0.0, 1.8))
	var p := a["p"] as PlayerController
	p.god_mode = true
	p.set_physics_process(false)
	var m := await _spawn(a, &"ghul", Vector3.ZERO, PI)
	m.target = p
	m.state = ArenaMonster.State.CHASE
	assert_true(m.start_attack(&"frenzy"), "szał startuje")
	for _i in 600:
		await tree.physics_frame
		if m.attack_key == &"":
			break
	assert_true(m.is_withdrawing(), "po serii odchodzi")
	var far := 0.0
	var faced := 1.0
	for _i in 150:
		await tree.physics_frame
		far = maxf(far, m.flat_dist_to_target())
		faced = minf(faced, (-m.global_basis.z).dot(m.flat_dir_to_target()))
	assert_gt(far, 3.5, "poza zasięgiem broni")
	assert_lt(far, 6.0, "nie ucieka bez końca")
	assert_gt(faced, 0.6, "twarzą do gracza")
	var near := INF
	for _i in 420:
		await tree.physics_frame
		near = minf(near, m.flat_dist_to_target())
	assert_lt(near, 3.0, "wraca do walki")
	await _close(a)


func test_knockback_travel_matches_data() -> void:
	var decel := ArenaMonster.common("knockback_decel", 14.0)
	for kind: StringName in [&"ghul", &"topielec", &"wezoludz"]:
		for heavy: bool in [false, true]:
			var a := await _arena()
			var m := await _spawn(a, kind)
			await _frames(10)
			m.set_physics_process(false)  # sam ruch bez pościgu za graczem
			m.velocity = Vector3.ZERO
			var from := m.global_position
			m.take_hit(1.0, 1, heavy, Vector3.RIGHT)
			for _i in 90:
				await tree.physics_frame
				m._desired_vel = Vector3.ZERO
				m._move(DT)
			var v := ArenaMonster.common("knockback_heavy" if heavy else "knockback_light", 1.6)
			v *= float((m.kind_cfg.get("tactics", {}) as Dictionary).get("knockback_mult", 1.0))
			assert_almost_eq(_flat(m.global_position, from), v * v / (2.0 * decel), 0.03, "%s %s: droga odrzutu" % [kind, "ciężki" if heavy else "lekki"])
			await _close(a)
