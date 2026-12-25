extends GutTest

## Zwierzęta (24.12, uwagi G3, A1–A4, A6, A9–A12): zachowania naturalne (wejście, pętla, wyjście, przerwanie),
## budzenie przy skradaniu i marszu, niedźwiedź przy pniu, łapy nie toną i nie ślizgają się w chodzie.

func _frames(n: int) -> void:
	for _i in n:
		await tree.physics_frame


## Symulacja przyspieszona ×4 (240 kroków fizyki na sekundę, delta jak przy 60 Hz) — dla długich scen AI.
func _fast(on: bool) -> void:
	Engine.physics_ticks_per_second = 240 if on else 60
	Engine.time_scale = 4.0 if on else 1.0


## Arena: płaska podłoga 300 × 300 m, gracz w (0, 0, 0) patrzący w -Z, reżyser zwierząt bez terenu.
func _arena(god: bool = true) -> Dictionary:
	var root := Node3D.new()
	root.name = "WildlifeArena"
	tree.root.add_child(root)
	var floor_body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300.0, 1.0, 300.0)
	col.shape = box
	col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(col)
	root.add_child(floor_body)
	var player := (load("res://scenes/player/player.tscn") as PackedScene).instantiate() as PlayerController
	root.add_child(player)
	var director := WildlifeDirector.new()
	director.show_stats = false
	director.height_fn = func(_x: float, _z: float) -> float: return 0.0
	root.add_child(director)
	await tree.process_frame
	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.god_mode = god
	director.build(null, player)
	await _frames(2)
	return {"root": root, "player": player, "director": director, "floor": floor_body}


func _cleanup(a: Dictionary) -> void:
	_fast(false)
	(a["root"] as Node).queue_free()
	await tree.process_frame


func _spawn(a: Dictionary, sp: StringName, pos: Vector3, yaw: float, pack: int = -1) -> WildlifeActor:
	var d := a["director"] as WildlifeDirector
	return d.spawn_at(sp, pos, yaw, 1234 + int(pos.x * 7.0 + pos.z * 13.0), pack)


func _flat(p: Vector3, q: Vector3) -> float:
	return Vector2(p.x - q.x, p.z - q.z).length()


const ALL: Array[StringName] = [&"black_wolf", &"deer", &"lynx", &"bear", &"goat"]
const EXPECTED := {
	"mark": ["black_wolf", "lynx"], "squat": ["lynx", "bear"], "howl": ["black_wolf"], "groom": ["black_wolf", "lynx"],
	"ear_scratch": ["black_wolf", "bear"], "wash": ["lynx"], "sleep": ["bear", "lynx"], "tree_scratch": ["bear"],
	"stand_two": ["bear"], "track": ["black_wolf"],
}


## Zwierzę przy pniu (walec r = 0.35 m w (0, z)); gracz daleko.
func _setup(sp: StringName) -> Dictionary:
	var a := await _arena()
	(a["player"] as PlayerController).global_position = Vector3(0.0, 0.05, 30.0)
	var body := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.35
	cyl.height = 4.0
	cs.shape = cyl
	cs.position.y = 2.0
	body.add_child(cs)
	(a["root"] as Node).add_child(body)
	body.position = Vector3(0.0, 0.0, -4.0)
	var w := _spawn(a, sp, Vector3(0.5, 0.05, 0.0), 0.0)
	w.site_fn = func(_p: Vector3, _r: float) -> Array[Dictionary]:
		return [{"pos": Vector3(0.0, 0.0, -4.0), "radius": 0.35, "body": body}] as Array[Dictionary]
	w.natural_enabled = false
	await _frames(20)
	a["w"] = w
	return a


func test_behaviours_listed_for_species() -> void:
	for id: String in EXPECTED:
		for sp in ALL:
			assert_eq(WildlifeActor.natural_ids(sp).has(StringName(id)), (EXPECTED[id] as Array).has(String(sp)), "%s / %s" % [id, sp])


func test_every_behaviour_starts_loops_and_ends() -> void:
	_fast(true)
	for id: String in EXPECTED:
		for sp: String in EXPECTED[id]:
			var a := await _setup(StringName(sp))
			var w := a["w"] as WildlifeActor
			var d: Dictionary = WildlifeActor.natural_cfg()["behaviours"][id]
			d["loop"] = [1.0, 1.0] if id == "sleep" else d["loop"]
			assert_true(w.start_natural(StringName(id)), "%s / %s rusza" % [sp, id])
			var seen: Array[StringName] = []
			var frames := 0
			while w.state == WildlifeActor.State.NATURAL and frames < 2400:
				var c := w.natural_clip()
				if c != &"" and (seen.is_empty() or seen[-1] != c):
					seen.append(c)
					assert_true(w.has_clip(c), "%s: klip %s w modelu" % [sp, c])
				await _frames(1)
				frames += 1
			var main := String(d["clip"])
			var loop: StringName = StringName(main)
			if d.has("sit_clip") and seen.has(StringName(String(d["sit_clip"]))):
				loop = StringName(String(d["sit_clip"]))
			assert_true(seen.has(loop), "%s / %s: pętla (%s)" % [sp, id, seen])
			if id != "track":
				assert_true(seen.has(StringName(String(loop) + "_In")), "%s / %s: wejście" % [sp, id])
				assert_true(seen.has(StringName(String(loop) + "_Out")), "%s / %s: wyjście" % [sp, id])
			assert_eq(w.state, WildlifeActor.State.IDLE, "%s / %s: koniec w bezczynności (%s)" % [sp, id, seen])
			await _cleanup(a)
			_fast(true)
	_fast(false)


## Bez wywołań z zewnątrz: spokojne zwierzę samo wybiera zachowania i nie powtarza w kółko jednego.
func test_calm_animals_pick_behaviours_by_themselves() -> void:
	_fast(true)
	for sp: StringName in [&"black_wolf", &"lynx", &"bear"]:
		var a := await _setup(sp)
		var w := a["w"] as WildlifeActor
		w.natural_enabled = true
		var frames := 0
		while w.natural_log.size() < 2 and frames < 6000:
			await _frames(10)
			frames += 10
		assert_true(w.natural_log.size() >= 2 and w.natural_log[0] != w.natural_log[1], "%s sam: %s w %d klatkach" % [sp, w.natural_log, frames])
		await _cleanup(a)
		_fast(true)
	_fast(false)


func test_damage_and_threat_interrupt_with_exit() -> void:
	for case: Array in [["sleep", "bear", &"Stand_Up"], ["groom", "black_wolf", &"Sit_Up"], ["stand_two", "bear", &"Stand_Two_Out"]]:
		var a := await _setup(StringName(String(case[1])))
		var w := a["w"] as WildlifeActor
		assert_true(w.start_natural(StringName(String(case[0]))), "start %s" % case[0])
		var main := String(WildlifeActor.natural_cfg()["behaviours"][case[0]]["clip"])
		var frames := 0
		while w.natural_clip() != StringName(main) and frames < 900:
			await _frames(1)
			frames += 1
		assert_eq(w.natural_clip(), StringName(main), "%s w pętli" % case[0])
		w.oneshot_log.clear()
		w.take_hit(5.0, 1, false, Vector3(0.0, 0.0, 1.0), a["player"])
		assert_true(w.state != WildlifeActor.State.NATURAL, "%s: obrażenia przerywają od razu" % case[0])
		await _frames(150)
		assert_true(w.oneshot_log.has(case[2]), "%s: przejście %s (%s)" % [case[0], case[2], w.oneshot_log])
		await _cleanup(a)


func test_sleeping_wakes_later_when_player_sneaks() -> void:
	for case: Array in [[0.0, 6.5, false], [0.0, 3.0, true], [3.5, 8.0, true]]:
		var a := await _setup(&"lynx")
		var w := a["w"] as WildlifeActor
		var p := a["player"] as PlayerController
		assert_true(w.start_natural(&"sleep"), "ryś zasypia")
		var frames := 0
		while w.natural_clip() != &"Sleep" and frames < 900:
			await _frames(1)
			frames += 1
		p.set_physics_process(false)
		p.velocity = Vector3(0.0, 0.0, -float(case[0]))
		p.global_position = w.global_position + Vector3(0.0, 0.0, float(case[1]))
		await _frames(30)
		assert_eq(not w.is_sleeping(), case[2], "prędkość %s m/s, %s m: pobudka %s" % case)
		await _cleanup(a)


## Łapy przednie przy korze, tułów przodem do pnia.
func test_bear_aligned_to_trunk() -> void:
	var a := await _setup(&"bear")
	var w := a["w"] as WildlifeActor
	assert_true(w.start_natural(&"tree_scratch"), "niedźwiedź idzie do pnia")
	var frames := 0
	while w.natural_clip() != &"Tree_Scratch" and frames < 1500:
		await _frames(1)
		frames += 1
	assert_eq(w.natural_clip(), &"Tree_Scratch", "drapanie")
	await _frames(30)
	var to := Vector3(0.0, 0.0, -4.0) - w.global_position
	to.y = 0.0
	var fwd := -w.global_transform.basis.z
	assert_true(rad_to_deg(fwd.angle_to(to.normalized())) < 7.0, "przodem do pnia: %.1f°" % rad_to_deg(fwd.angle_to(to.normalized())))
	var want := 0.35 + float(WildlifeActor.anim_meta(&"bear", &"Tree_Scratch").get("trunk_dist", 0.95))
	assert_almost_eq(to.length(), want, 0.12, "odległość od pnia")
	var skel := w.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	for side: String in ["L", "R"]:
		var i := skel.find_bone("leg_front_%s_toe" % side)
		var tip := skel.global_transform * skel.get_bone_global_pose(i).origin
		var gap := Vector2(tip.x, tip.z + 4.0).length() - 0.35
		assert_true(gap > -0.06 and gap < 0.3, "łapa %s przy korze: %.2f m" % [side, gap])
		assert_true(tip.y > 0.6, "łapa %s wysoko: %.2f m" % [side, tip.y])
	await _cleanup(a)


## Chód, kłus i bieg po płaskim: łapa w podporze (przy ziemi) stoi w miejscu, palce nie toną ponad 3 cm.
func test_foot_slip_and_sinking_limits() -> void:
	for sp in ALL:
		var a := await _setup(sp)
		var w := a["w"] as WildlifeActor
		w.set_physics_process(false)
		w.set_process(false)
		w.set_anim_update_rate(0.0)
		var skel := w.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
		var meta: Dictionary = WildlifeActor.anim_config()["species"][String(sp)]["feet"]
		for gait: StringName in [&"Walk", &"Trot", &"Run"]:
			if not w.has_clip(gait):
				continue
			var speed := w.clip_ground_speed(gait)
			w.global_position = Vector3(10.0, 0.0, 40.0)
			w.velocity = Vector3.ZERO
			w.feet.reset()
			w._play_anim(gait, true)
			w._move_speed = speed
			var prev := {}
			var slip := 0.0
			var n := 0
			var sink := 0.0
			for f in 150:
				w.global_position.z -= speed / 60.0
				w._process(1.0 / 60.0)
				for key: String in meta:
					var bone := skel.find_bone("leg_%s_%s_toe" % ["front" if key[0] == "F" else "back", key[1]])
					var tip := skel.global_transform * (skel.get_bone_global_pose(bone) * Vector3(0.0, float(meta[key]["toe_len"]), 0.0))
					var h := tip.y - float(meta[key]["tip"][1])
					if f > 30:
						sink = minf(sink, tip.y)
						if h < 0.012 and prev.has(key) and float(prev[key][1]) < 0.012:
							slip += _flat(tip, prev[key][0]) * 60.0
							n += 1
					prev[key] = [tip, h]
				if f % 30 == 0:
					await _frames(1)
			var mean := slip / maxf(n, 1)
			var lim := speed * (0.12 if gait == &"Walk" or gait == &"Trot" else 0.2)
			print("      %s %s: %.2f m/s, poślizg %.3f m/s (%d próbek), najniższe palce %.3f m" % [sp, gait, speed, mean, n, sink])
			assert_true(n > 10 and mean < lim, "%s %s: poślizg %.3f < %.3f (%d)" % [sp, gait, mean, lim, n])
			assert_true(sink >= -0.03, "%s %s: palce %.3f m" % [sp, gait, sink])
		await _cleanup(a)
