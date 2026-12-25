extends GutTest

## Jaskinia J-17 (scripts/world/cave_j17.gd, assets/models/caves/): położenie w świecie, wylot na gruncie
## i dziury Terrain3D, kolizje (gracz dochodzi z zewnątrz do komory głównej i legowiska bez spadania),
## światła wewnątrz pod skałą, podłoże kroków (kamień / mokro), klimat wnętrza i haki AI.

var _world: TerraIncognitaWorld = null


func _get_world() -> TerraIncognitaWorld:
	if _world != null:
		return _world
	var packed := load("res://scenes/world/start_region.tscn") as PackedScene
	_world = packed.instantiate() as TerraIncognitaWorld
	tree.root.add_child(_world)
	await tree.physics_frame
	await tree.process_frame
	await tree.physics_frame
	return _world


func _cave(world: TerraIncognitaWorld) -> CaveJ17:
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	return terrain.cave_j17


func _ray(world: Node3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, 1)
	return world.get_world_3d().direct_space_state.intersect_ray(q)


func test_layout_and_control_patch() -> void:
	var lay := CaveJ17.load_layout()
	assert_false(lay.is_empty(), "jest cave_j17_layout.json")
	assert_true(ResourceLoader.exists(CaveJ17.GLB_PATH), "jest cave_j17.glb")
	var data := TerrainData.new()
	data.load_from_disk()  # układ jaskini i dziury są w siatce wyspy (źródło wycinka)
	var loc := data.find_location("J-17")
	var origin := CaveJ17._v3(lay["origin"])
	assert_lt(origin.distance_to(data.location_world_position(loc)), 0.3, "początek jaskini = pozycja lokacji J-17")
	var holes: Array = lay.get("hole_px", [])
	assert_gt(float(holes.size()), 4.0, "wylot ma dziury w Terrain3D")
	assert_lt(float(holes.size()), 80.0, "dziury tylko w wylocie (wnętrze pod terenem)")
	var bytes := FileAccess.get_file_as_bytes("res://data/terrain/terra_incognita_control.r32")
	var patched := CaveJ17.patch_control_bytes(bytes, data.width)
	assert_eq(patched.size(), bytes.size(), "rozmiar mapy kontrolnej bez zmian")
	var px: Array = holes[0]
	var off := (int(px[1]) * data.width + int(px[0])) * 4
	assert_true((patched.decode_u32(off) & CaveJ17.HOLE_BIT) != 0, "bit dziury ustawiony")
	assert_eq(bytes.decode_u32(off) & CaveJ17.HOLE_BIT, 0, "oryginał (plik) nietknięty")
	# Wnętrze (poza wylotem) leży pod terenem: strop co najmniej 0,5 m pod powierzchnią.
	var g: Dictionary = lay["grid"]
	var bx := CaveJ17._v3(lay["basis_x"])
	var bz := CaveJ17._v3(lay["basis_z"])
	var bad := 0
	for i in range(int(g["nx"])):
		for k in range(int(g["nz"])):
			var c: Variant = g["ceil"][i * int(g["nz"]) + k]
			var lz := float(g["z0"]) + float(k)
			if c == null or lz < 14.0:
				continue
			var lx := float(g["x0"]) + float(i)
			var w := origin + bx * lx + bz * lz
			if float(c) + origin.y > data.height_at_world(w.x, w.z) - 0.5:
				bad += 1
	assert_eq(bad, 0, "strop wnętrza pod terenem")


func test_cave_in_world_with_entrance_on_ground() -> void:
	var world: TerraIncognitaWorld = await _get_world()
	var cave := _cave(world)
	assert_not_null(cave, "TerraIncognitaTerrain (tryb sceny) buduje CaveJ17")
	if cave == null:
		return
	assert_true(cave.built, "jaskinia zbudowana")
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var loc_pos := terrain.data.location_world_position(terrain.data.find_location("J-17"))
	assert_lt(cave.global_position.distance_to(loc_pos), 0.5, "jaskinia na pozycji J-17")
	assert_gt(float(cave.collision_triangles), 5000.0, "kolizja trójkątowa skały")
	# Wylot na gruncie: dno przy wylocie i przed nim na wysokości terenu.
	for key: String in ["outside", "mouth"]:
		var p := cave.world_point(key)
		var hit := _ray(world, p + Vector3.UP * 3.0, p + Vector3.DOWN * 3.0)
		assert_false(hit.is_empty(), "grunt pod punktem %s" % key)
		if not hit.is_empty():
			assert_almost_eq((hit["position"] as Vector3).y, terrain.get_height_at(p.x, p.z), 0.35, "%s na poziomie terenu" % key)
	# Dziury w Terrain3D nad rampą: bit dziury w danych, a z dna tunelu w górę nie trafia się w teren.
	if terrain.terrain3d != null:
		var t3d_data: Object = terrain.terrain3d.get("data")
		var holes_ok := 0
		var terrain_hits := 0
		for px: Array in cave.layout["hole_px"]:
			var xz := terrain.data.px_to_world(Vector2(float(px[0]), float(px[1])) - terrain.data.slice_src_offset)
			var w := Vector3(xz.x, 0.0, xz.y)
			if bool(t3d_data.call("get_control_hole", w)):
				holes_ok += 1
			var fl := cave.ground_floor_at(w.x, w.z)
			if is_nan(fl):
				continue
			var up := _ray(world, Vector3(w.x, fl + 0.4, w.z), Vector3(w.x, fl + 9.0, w.z))
			if not up.is_empty() and up["collider"] != cave.body:
				terrain_hits += 1
		assert_eq(holes_ok, cave.layout["hole_px"].size(), "Terrain3D ma dziury nad wylotem")
		assert_eq(terrain_hits, 0, "w wylocie nad dnem tylko skała jaskini (bez kolizji terenu)")
	var mid := cave.world_point("tunnel_mid")
	var hit_mid := _ray(world, mid + Vector3.UP * 1.5, mid + Vector3.DOWN * 3.0)
	assert_true(not hit_mid.is_empty() and hit_mid["collider"] == cave.body, "dno tunelu z kolizją jaskini")
	# Zapisana lokacja J-17: bez starych głazów w tunelu, z pochodnią i etykietą.
	var marker := terrain.get_locations_root().get_node("J-17")
	assert_not_null(marker.get_node_or_null("Code"), "etykieta J-17 zostaje")
	assert_not_null(marker.get_node_or_null("Light_CaveTorch_0"), "pochodnia przy wejściu zostaje")


func test_chamber_collision_lights_and_surface() -> void:
	var world: TerraIncognitaWorld = await _get_world()
	var cave := _cave(world)
	if cave == null:
		assert_true(false, "brak jaskini")
		return
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	for key: String in ["chamber", "lair"]:
		var p := cave.world_point(key)
		var down := _ray(world, p + Vector3.UP * 2.0, p + Vector3.DOWN * 3.0)
		assert_true(not down.is_empty() and down["collider"] == cave.body, "%s: dno z kolizją" % key)
		if not down.is_empty():
			assert_almost_eq((down["position"] as Vector3).y, p.y, 0.45, "%s: dno na wysokości z układu" % key)
		var up := _ray(world, p + Vector3.UP * 1.0, p + Vector3.UP * 30.0)
		assert_true(not up.is_empty() and up["collider"] == cave.body, "%s: strop skalny nad głową" % key)
		if not up.is_empty():
			var ceil_y := (up["position"] as Vector3).y
			assert_gt(ceil_y - p.y, 3.0, "%s: wysokość ≥ 3 m" % key)
			assert_lt(ceil_y, terrain.get_height_at(p.x, p.z), "%s: strop pod terenem" % key)
		assert_almost_eq(cave.interior_factor(p + Vector3.UP * 1.6), 1.0, 0.01, "%s: pełny klimat wnętrza" % key)
	assert_eq(cave.interior_factor(cave.world_point("outside") + Vector3.UP * 1.6), 0.0, "na zewnątrz bez klimatu wnętrza")
	# Komora główna ~15–25 m.
	var c := cave.world_point("chamber")
	var span := 0.0
	for sgn: float in [-1.0, 1.0]:
		var dir := cave.global_transform.basis.x * sgn
		var hit := _ray(world, c + Vector3.UP * 1.5, c + Vector3.UP * 1.5 + dir * 30.0)
		span += 30.0 if hit.is_empty() else ((hit["position"] as Vector3) - (c + Vector3.UP * 1.5)).length()
	assert_gt(span, 15.0, "komora główna ≥ 15 m szerokości")
	assert_lt(span, 26.0, "komora główna ≤ 26 m szerokości")
	# Bełt kuszy wbija się w skalną ścianę komory.
	var sys := BoltProjectiles.new()
	world.add_child(sys)
	var eye := c + Vector3.UP * 1.6
	var wall_dir := -cave.global_transform.basis.x
	var wall_hit := _ray(world, eye, eye + wall_dir * 30.0)
	sys.spawn_bolt(eye, wall_dir * 62.0, null, null, 1, 0.0, 12.0)
	for _i in 30:
		await tree.physics_frame
	assert_eq(sys.world_hits, 1, "bełt trafił skałę jaskini")
	if not wall_hit.is_empty():
		assert_lt(sys.last_stuck_position.distance_to(wall_hit["position"] as Vector3), 0.5, "bełt wbity w ścianę komory")
	sys.queue_free()
	# Światła: pochodnie, ognisko z cieniem, kryształy — wszystkie we wnętrzu, pod terenem.
	assert_ge(float(cave.lights.size()), 8.0, "co najmniej 8 świateł we wnętrzu")
	var shadowed := 0
	for l: OmniLight3D in cave.lights:
		var lp := l.global_position
		assert_lt(lp.y, terrain.get_height_at(lp.x, lp.z), "%s pod powierzchnią terenu" % l.name)
		assert_true(l.distance_fade_enabled, "%s zanika z odległością" % l.name)
		if l.shadow_enabled:
			shadowed += 1
	assert_ge(float(shadowed), 1.0, "ognisko rzuca cienie")
	assert_gt(float(cave.crystal_count), 8.0, "kryształy we wnętrzu")
	assert_eq(cave.probes.size(), 3, "3 ReflectionProbe (tunel, komora, legowisko)")
	# Podłoże kroków.
	assert_eq(WorldSFX.detect_surface_static(c), &"stone", "kroki w komorze: kamień")
	assert_eq(WorldSFX.detect_surface_static(cave.world_point("pond")), &"wet", "przy oczku wody: mokro")
	# Ograniczony zasięg rysowania wnętrza.
	var interior := cave.model.get_node_or_null("CaveInterior") as MeshInstance3D
	assert_not_null(interior, "siatka CaveInterior")
	if interior != null:
		assert_gt(interior.visibility_range_end, 0.0, "wnętrze ma visibility_range")
		assert_le(interior.visibility_range_end, 200.0, "wnętrze znika z daleka")
		assert_eq(interior.layers, CaveJ17.INTERIOR_LAYER, "wnętrze na własnej warstwie")
	var sun := world.get_node("Sun") as DirectionalLight3D
	assert_eq(sun.light_cull_mask & CaveJ17.INTERIOR_LAYER, 0, "słońce nie oświetla wnętrza")


func test_walk_from_outside_into_main_chamber_and_lair() -> void:
	var world: TerraIncognitaWorld = await _get_world()
	var cave := _cave(world)
	if cave == null:
		assert_true(false, "brak jaskini")
		return
	# Kapsuła jak gracz (r 0,36 m, h 1,76 m) idzie po punktach trasy; grawitacja i ślizg po kolizji.
	var walker := CharacterBody3D.new()
	walker.collision_layer = 0
	walker.collision_mask = 1
	walker.floor_snap_length = 0.6
	walker.floor_max_angle = deg_to_rad(46.0)
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	cs.shape = cap
	cs.position = Vector3(0.0, 0.88, 0.0)
	walker.add_child(cs)
	world.add_child(walker)
	var start := cave.world_point("outside")
	walker.global_position = start + Vector3.UP * 0.3
	var route_local := [Vector3(0.0, 0.0, 0.5), Vector3(-0.4, 0.0, 8.0), Vector3(-1.8, 0.0, 15.0), Vector3(-3.0, 0.0, 22.5),
		Vector3(-4.2, 0.0, 29.5), Vector3(-6.5, 0.0, 36.0), cave.local_point("chamber"),
		Vector3(-15.5, 0.0, 41.0), Vector3(-21.0, 0.0, 38.5), Vector3(-26.0, 0.0, 34.5), cave.local_point("lair")]
	var reached: Array[bool] = []
	var min_margin := 99.0
	var dt := 1.0 / 60.0
	var idx := 0
	var steps := 0
	while idx < route_local.size() and steps < 2400:
		var target: Vector3 = cave.global_transform * (route_local[idx] as Vector3)
		var to := Vector3(target.x - walker.global_position.x, 0.0, target.z - walker.global_position.z)
		if to.length() < 1.0:
			reached.append(true)
			idx += 1
			continue
		var v := to.normalized() * 4.5
		walker.velocity.x = v.x
		walker.velocity.z = v.z
		walker.velocity.y = -0.1 if walker.is_on_floor() else walker.velocity.y - 9.8 * dt
		walker.move_and_slide()
		var fl := cave.ground_floor_at(walker.global_position.x, walker.global_position.z)
		if not is_nan(fl):
			min_margin = minf(min_margin, walker.global_position.y - fl)
		steps += 1
		if steps % 40 == 0:
			await tree.physics_frame
	assert_eq(idx, route_local.size(), "kapsuła gracza doszła z zewnątrz do komory głównej i legowiska (%d/%d punktów)" % [idx, route_local.size()])
	assert_gt(min_margin, -0.5, "nie przeleciała przez dno (min. %.2f m nad dnem)" % min_margin)
	var lair := cave.world_point("lair")
	assert_lt(Vector2(walker.global_position.x - lair.x, walker.global_position.z - lair.z).length(), 1.5, "stoi w legowisku")
	walker.queue_free()


func test_ai_height_hooks_and_cleanup() -> void:
	var world: TerraIncognitaWorld = await _get_world()
	var cave := _cave(world)
	if cave != null:
		assert_true(cave.hooks_installed, "haki świata zainstalowane")
		var c := cave.world_point("chamber")
		assert_almost_eq(cave.ground_floor_at(c.x, c.z), c.y, 0.3, "dno komory dla AI")
		if world.wildlife != null:
			var h := float(world.wildlife.height_fn.call(c.x, c.z))
			assert_almost_eq(h, c.y, 0.3, "zwierzęta w komorze nie są wypychane na łąkę")
		if world.enemies != null and world.enemies.nav != null:
			var m := cave.world_point("mouth") + cave.global_transform.basis.z * 6.0
			var hn := float(world.enemies.nav.height_fn.call(m.x, m.z))
			var fl := cave.ground_floor_at(m.x, m.z)
			if cave.nav_floor_at(m.x, m.z) == cave.nav_floor_at(m.x, m.z):
				assert_almost_eq(hn, fl, 0.3, "nawigacja w wylocie po dnie tunelu")
			else:
				assert_true(true, "punkt poza dziurą")
		# Nawigacja: region wnętrza + łącznik z siatką AI wokół gracza — ścieżka z placu do komory i legowiska.
		if world.enemies != null and world.enemies.nav != null and world.player != null:
			var nav := world.enemies.nav
			world.player.global_position = cave.world_point("tunnel_mid") + Vector3.UP
			nav.last_center = Vector3.INF
			var t0 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t0 < 30000:
				await tree.physics_frame
				if cave.nav_ready and nav.bake_count > 0 and not nav.baking and nav.last_center.distance_to(world.player.global_position) < 50.0:
					break
			await tree.physics_frame
			await tree.physics_frame
			assert_true(cave.nav_ready, "siatka nawigacji wnętrza wypieczona")
			# Mapa nawigacji synchronizuje się asynchronicznie (po długim zestawie z opóźnieniem) — czekamy na połączenie.
			var t1 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t1 < 15000:
				var probe := NavigationServer3D.map_get_path(nav.map_rid(), cave.world_point("outside"), cave.world_point("lair"), true)
				if probe.size() > 0 and probe[probe.size() - 1].distance_to(cave.world_point("lair")) < 1.0:
					break
				await tree.physics_frame
			for key: String in ["chamber", "lair"]:
				var to := cave.world_point(key)
				var path := NavigationServer3D.map_get_path(nav.map_rid(), cave.world_point("outside"), to, true)
				var end := path[path.size() - 1] if path.size() > 0 else Vector3.INF
				assert_lt(end.distance_to(to), 1.0, "AI: ścieżka z placu przed wylotem do %s" % key)
	else:
		assert_true(false, "brak jaskini")
	_world.queue_free()
	_world = null
	await tree.process_frame
