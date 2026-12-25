extends GutTest

## Futro zwierząt i włosy postaci (scripts/vfx): anatomia długości włosa, progi LOD, sprężyna stabilna
## przy 30 i 144 kl./s oraz po teleportacji, brak rosnącej liczby obiektów, wyciszenie po śmierci.


func _wolf() -> WildlifeActor:
	FurCoat.quality_override = "high"
	var a := WildlifeActor.new()
	tree.root.add_child(a)
	a.setup_species(&"black_wolf", 3)
	a.set_physics_process(false)
	return a


func _done(a: WildlifeActor) -> void:
	a.queue_free()
	FurCoat.quality_override = ""
	await tree.process_frame


func test_wolf_gets_fur_and_off_quality_removes_it() -> void:
	var a := _wolf()
	assert_true(a.fur != null, "wilk ma futro")
	assert_true(a.fur.shell.mesh.get_surface_count() == 1, "siatka powłok")
	assert_true(a.fur.fins != null, "kosmyki na sylwetce")
	assert_eq(a.fur.shell.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "powłoki bez cieni")
	await _done(a)
	FurCoat.quality_override = "off"
	var b := WildlifeActor.new()
	tree.root.add_child(b)
	b.setup_species(&"black_wolf", 3)
	assert_true(b.fur == null, "jakość off = dzisiejszy materiał")
	await _done(b)


func test_fur_length_follows_anatomy() -> void:
	var a := _wolf()
	var mi := a.fur.shell
	var arrays := mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var c0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var box := mi.mesh.get_aabb()
	var paws := 0.0
	var nose := 0.0
	var tail := 0.0
	var mane := 0.0
	for i in verts.size():
		var p := verts[i]
		var l := c0[i * 4 + 3]
		if p.y < 0.02:
			paws = maxf(paws, l)
		if p.z < box.position.z + 0.04 and p.y > 0.6:
			nose = maxf(nose, l)
		if p.z > box.end.z - 0.25 and p.y > 0.3:
			tail = maxf(tail, l)
		if p.z < -0.25 and p.z > -0.5 and p.y > 0.75:
			mane = maxf(mane, l)
	assert_lt(paws, 0.001, "łapy bez futra")
	assert_lt(nose, 0.006, "kufa gładka")
	assert_gt(tail, 0.04, "puszysty ogon")
	assert_gt(mane, 0.035, "kryza na karku")
	await _done(a)


func test_lod_tiers_by_distance() -> void:
	var a := _wolf()
	var coat := a.fur
	assert_eq(coat.tier_for_distance(3.0), FurCoat.Tier.FULL)
	assert_eq(coat.tier_for_distance(15.0), FurCoat.Tier.HALF)
	assert_eq(coat.tier_for_distance(40.0), FurCoat.Tier.OFF)
	coat.set_tier(FurCoat.Tier.OFF)
	assert_false(coat.shell.visible)
	coat.set_tier(FurCoat.Tier.HALF)
	assert_true(coat.shell.visible and coat.fins.visible)
	await _done(a)


func _run(a: WildlifeActor, fps: float, seconds: float, speed: float) -> float:
	var peak := 0.0
	var dt := 1.0 / fps
	for i in int(seconds * fps):
		a.global_position += Vector3(speed * dt, 0.0, 0.0)
		a.fur.simulate(dt)
		peak = maxf(peak, a.fur.sway.length())
	return peak


func test_spring_stable_at_30_and_144_fps() -> void:
	var a := _wolf()
	a.fur.set_process(false)
	var ends: Array[Vector3] = []
	for fps: float in [30.0, 144.0]:
		a.fur.reset()
		a.global_position = Vector3(0.0, 2.0, 0.0)
		var peak := _run(a, fps, 2.0, 6.0)
		assert_lt(peak, FurCoat.MAX_SWAY + 0.001, "ugięcie ograniczone przy %d" % int(fps))
		assert_gt(a.fur.sway.length(), 0.1, "włos zostaje w tyle w biegu")
		assert_lt(a.fur.sway.x, 0.0, "przeciwnie do ruchu")
		ends.append(a.fur.sway)
		_run(a, fps, 3.0, 0.0)
		assert_lt(a.fur.sway.length(), 0.03, "po zatrzymaniu się uspokaja")
	assert_lt(ends[0].distance_to(ends[1]), 0.05, "ten sam wynik przy 30 i 144")
	await _done(a)


func test_teleport_does_not_fling_fur() -> void:
	var a := _wolf()
	a.fur.set_process(false)
	a.global_position = Vector3(0.0, 2.0, 0.0)
	_run(a, 60.0, 0.5, 2.0)
	a.global_position = Vector3(200.0, 2.0, -90.0)
	a.fur.simulate(1.0 / 60.0)
	assert_eq(a.fur.sway, Vector3.ZERO, "teleport zeruje sprężynę")
	a.fur.simulate(0.5)
	assert_lt(a.fur.sway.length(), 0.05, "długa klatka bez wystrzału")
	await _done(a)


func test_dead_wolf_keeps_fur_and_stops_simulation() -> void:
	var a := _wolf()
	a.fur.set_process(false)
	_run(a, 60.0, 0.5, 5.0)
	a.take_hit(10000.0, 0, true, Vector3.RIGHT)
	assert_true(a.is_dead)
	_run(a, 60.0, 4.0, 0.0)
	assert_true(a.fur.settled, "symulacja wyłączona")
	assert_eq(a.fur.sway, Vector3.ZERO)
	assert_almost_eq(a.fur_aggression(), 0.0, 0.001)
	a.fur.set_tier(FurCoat.Tier.FULL)
	assert_true(a.fur.shell.visible, "futro zostaje")
	a.reset_for_spawn(Vector3(1.0, 0.0, 1.0), 0.0, 4)
	assert_false(a.fur.settled, "nowe życie z puli")
	await _done(a)


func test_no_object_growth_per_frame() -> void:
	var a := _wolf()
	var cam := Camera3D.new()
	tree.root.add_child(cam)
	cam.current = true
	cam.global_position = Vector3(0.0, 1.5, 3.0)
	for i in 5:
		await tree.process_frame
	var nodes := Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
	var objects := Performance.get_monitor(Performance.OBJECT_COUNT)
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	for i in 200:
		a.fur._process(1.0 / 60.0)
	assert_eq(Performance.get_monitor(Performance.OBJECT_NODE_COUNT), nodes, "bez nowych węzłów")
	assert_eq(Performance.get_monitor(Performance.OBJECT_COUNT), objects, "bez nowych obiektów")
	assert_eq(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT), orphans, "bez sierot")
	cam.queue_free()
	await _done(a)
