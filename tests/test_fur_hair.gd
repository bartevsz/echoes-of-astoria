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


func test_prewarm_builds_fur_before_first_wolf() -> void:
	FurCoat.quality_override = "high"
	FurCoat.clear_caches()
	var rig := (load(String(WildlifeActor.species_config(&"black_wolf").get("model", ""))) as PackedScene).instantiate() as Node3D
	tree.root.add_child(rig)
	assert_true(FurCoat.prewarm(rig, &"black_wolf"), "futro zbudowane z góry")
	var built := FurMesh._cache.size()
	rig.queue_free()
	var a := _wolf()
	assert_eq(FurMesh._cache.size(), built, "pierwszy wilk niczego nie buduje")
	await _done(a)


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


func _jagna() -> Array:
	FurCoat.quality_override = "high"
	var rig := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate() as Node3D
	tree.root.add_child(rig)
	var body := NpcAppearance.dress(rig, "jagna", 0)
	var plain := NpcAppearance.composed("jagna", 0)[0] as Mesh
	var sim := body.get_node_or_null("HairSim") as HairSim
	return [rig, body, plain, sim]


func _end(rig: Node) -> void:
	rig.queue_free()
	FurCoat.quality_override = ""
	await tree.process_frame


func test_hair_sway_keeps_todays_look() -> void:
	var made := _jagna()
	var body: MeshInstance3D = made[1]
	var plain: ArrayMesh = made[2]
	var sim: HairSim = made[3]
	assert_true(sim != null, "Jagna ma włosy")
	assert_eq(body.mesh.get_surface_count(), 1, "bez dodatkowego draw calla")
	var before := plain.surface_get_arrays(0)
	var after := (body.mesh as ArrayMesh).surface_get_arrays(0)
	for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
		assert_true(before[slot] == after[slot], "kanał %d bez zmian" % slot)
	# normalne wracają z ponownego pakowania siatki z błędem rzędu ułamka stopnia
	var worst := 1.0
	var normals: PackedVector3Array = before[Mesh.ARRAY_NORMAL]
	for i in normals.size():
		worst = minf(worst, normals[i].dot((after[Mesh.ARRAY_NORMAL] as PackedVector3Array)[i]))
	assert_gt(worst, 0.999, "normalne bez zmian")
	var verts: PackedVector3Array = after[Mesh.ARRAY_VERTEX]
	var colours: PackedColorArray = after[Mesh.ARRAY_COLOR]
	var old: PackedColorArray = before[Mesh.ARRAY_COLOR]
	var tip := 0.0
	var head := 0.0
	var tint := 0.0
	for i in verts.size():
		tip = maxf(tip, colours[i].a)
		if verts[i].y > HairMesh.ROOT_Y:
			head = maxf(head, colours[i].a)
		tint = maxf(tint, absf(colours[i].r - old[i].r) + absf(colours[i].g - old[i].g) + absf(colours[i].b - old[i].b))
	assert_gt(tip, 0.5, "końce pasm się bujają")
	assert_lt(head, 0.26, "przy twarzy i pod kapturem włosy stoją (poza drganiem brody)")
	assert_lt(tint, 0.001, "barwy bez zmian")
	var material := (body.mesh as ArrayMesh).surface_get_material(0) as ShaderMaterial
	var source := plain.surface_get_material(0) as ShaderMaterial
	var fragment := source.shader.code.substr(source.shader.code.find("void fragment()"))
	assert_true(material.shader.code.contains(fragment), "dzisiejszy fragment materiału")
	assert_true(material.shader.code.contains("hair_motion("), "ruch dołożony w vertex()")
	assert_eq(material.resource_name, source.resource_name, "nazwa materiału (mimika rozmowy)")
	assert_true(material.get_shader_parameter("albedo_tex") == source.get_shader_parameter("albedo_tex"), "ta sama tekstura")
	sim.set_near(false)
	assert_eq(body.mesh, plain, "daleko dzisiejsza siatka")
	var foreign := ArrayMesh.new()
	body.mesh = foreign
	sim.set_near(true)
	assert_eq(body.mesh, foreign, "cudzej siatki (głowa rozmowy) nie podmienia")
	await _end(made[0])


func test_dress_attaches_hair_only_to_villagers_with_hair() -> void:
	FurCoat.quality_override = "high"
	var listed: Dictionary = FurCoat.data()["hair"]["villagers"]
	for id: String in NpcAppearance.ids() + NpcAppearance.folk_ids():
		var rig := (load("res://assets/models/character_rig_clips.glb") as PackedScene).instantiate() as Node3D
		tree.root.add_child(rig)
		for variant in NpcAppearance.variant_count(id):
			var body := NpcAppearance.dress(rig, id, variant)
			var sim := body.get_node_or_null("HairSim") as HairSim
			assert_eq(sim != null, listed.has(id), "%s/%d włosy" % [id, variant])
			if sim == null:
				assert_eq(body.mesh, NpcAppearance.composed(id, variant)[0], "%s: strój bez zmian" % id)
		rig.queue_free()
	FurCoat.quality_override = ""
	await tree.process_frame


func test_hair_moves_with_the_character() -> void:
	var made := _jagna()
	var rig: Node3D = made[0]
	var sim: HairSim = made[3]
	sim.set_process(false)
	var cam := Camera3D.new()
	tree.root.add_child(cam)
	cam.current = true
	cam.position = Vector3(0.0, 1.5, 1.5)
	var peak := 0.0
	for i in 30:
		rig.position.x = sin(i * 0.3) * 0.2
		sim._process(1.0 / 30.0)
		peak = maxf(peak, sim.sway.length())
	assert_gt(peak, 0.01, "ruch postaci buja włosami (kości głowy i piersi znalezione)")
	cam.queue_free()
	await _end(rig)


func test_hair_never_enters_head_or_torso() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var a := Vector3(0.0, 1.0, 0.0)
	var b := Vector3(0.0, 1.55, 0.0)
	var worst := 0.0
	for i in 2000:
		var rest := Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(0.9, 1.7), rng.randf_range(-0.3, 0.3))
		var moved := rest + Vector3(rng.randf_range(-0.1, 0.1), rng.randf_range(-0.05, 0.05), rng.randf_range(-0.1, 0.1))
		var out := HairSim.constrain(rest, moved, a, b, 0.16)
		var axis_rest := rest.distance_to(Geometry3D.get_closest_point_to_segment(rest, a, b))
		var axis_out := out.distance_to(Geometry3D.get_closest_point_to_segment(out, a, b))
		worst = maxf(worst, minf(axis_rest, 0.16) - axis_out)
	assert_lt(worst, 0.002, "kosmyk nie wchodzi w tułów głębiej niż w spoczynku")


func test_hair_spring_fps_teleport_and_death() -> void:
	var made := _jagna()
	var sim: HairSim = made[3]
	sim.set_process(false)
	var ends: Array[Vector3] = []
	for fps: float in [30.0, 144.0]:
		sim.set_near(false)
		var anchor := Vector3(0.0, 1.6, 0.0)
		var dt := 1.0 / fps
		for i in int(fps * 1.5):
			anchor.x += 2.0 * dt
			sim.simulate(anchor, dt)
			assert_lt(sim.sway.length(), sim.max_sway + 0.001)
		ends.append(sim.sway)
	assert_gt(ends[0].length(), 0.01, "w ruchu włosy zostają w tyle")
	assert_lt(ends[0].distance_to(ends[1]), 0.01, "ten sam wynik przy 30 i 144")
	sim.simulate(Vector3(80.0, 1.6, 10.0), 1.0 / 60.0)
	assert_eq(sim.sway, Vector3.ZERO, "teleport zeruje")
	sim.dead = true
	for i in 240:
		sim.simulate(Vector3(80.0, 1.6, 10.0), 1.0 / 60.0)
	assert_eq(sim.sway, Vector3.ZERO, "po śmierci stoi")
	await _end(made[0])


func test_haystacks_share_straw_and_follow_quality() -> void:
	FurCoat.quality_override = "high"
	var world := Node3D.new()
	tree.root.add_child(world)
	var model := load(StrawCoat.MODEL) as PackedScene
	var stacks: Array[Node] = []
	for i in 2:
		var stack := model.instantiate()
		world.add_child(stack)
		stacks.append(stack)
	var bodies := world.find_children("*", "CollisionShape3D", true, false).size()
	assert_eq(StrawCoat.apply(world), 2, "oba stogi w słomie")
	var a: Array = stacks[0].get_meta(StrawCoat.META, [])
	var b: Array = stacks[1].get_meta(StrawCoat.META, [])
	assert_eq(a.size(), 3, "bliska, dalsza i kępki")
	assert_true((a[0] as MeshInstance3D).mesh == (b[0] as MeshInstance3D).mesh, "jedna siatka na wszystkie stogi")
	assert_true((a[2] as MeshInstance3D).material_override == (b[2] as MeshInstance3D).material_override, "wspólny materiał")
	assert_gt((a[0] as MeshInstance3D).visibility_range_end, 0.0, "LOD z odległości")
	assert_eq(world.find_children("*", "CollisionShape3D", true, false).size(), bodies, "kolizje bez zmian")
	FurCoat.quality_override = "off"
	StrawCoat.refresh_all()
	assert_false(stacks[0].has_meta(StrawCoat.META), "niska jakość: dzisiejszy stóg")
	assert_true(stacks[0].find_children("Straw*", "MeshInstance3D", true, false).is_empty(), "bez dodatkowych siatek")
	FurCoat.quality_override = ""
	world.queue_free()
	await tree.process_frame
