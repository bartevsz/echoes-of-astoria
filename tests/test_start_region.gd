extends GutTest

## scenes/world/start_region.tscn: wycinek 512 x 512 m wyspy (zapisany Terrain3D, woda, lokacje, POI w scenie),
## systemy działania ograniczone do wycinka (gracz, NPC, wrogowie, zwierzęta, mapa, J-17).

const SCENE := "res://scenes/world/start_region.tscn"
const META := "res://data/terrain/start_region/meta.json"
const TOWNS := ["M-02", "M-03", "M-05", "M-06", "M-07", "M-11", "M-12"]
const CAVES := ["J-04", "J-10", "J-13", "J-16", "J-17", "J-19", "J-21", "J-28"]

var _world: Node3D = null


func _get_world() -> Node3D:
	if _world != null:
		return _world
	var packed := load(SCENE) as PackedScene
	_world = packed.instantiate() as Node3D
	tree.root.add_child(_world)
	await tree.physics_frame
	await tree.process_frame
	await tree.physics_frame
	return _world


func _unowned(node: Node, root: Node, out: Array) -> void:
	for c: Node in node.get_children():
		if c.owner != root:
			out.append(c.get_path())
		if c.scene_file_path.is_empty():
			_unowned(c, root, out)


func test_scene_is_editor_visible_without_runtime() -> void:
	# Samo wczytanie sceny (bez drzewa i bez _ready) ma już teren, wodę, lokacje i POI.
	var world := (load(SCENE) as PackedScene).instantiate()
	assert_false(world.get_script() == null, "korzeń ma skrypt")
	assert_false(String(world.get_script().resource_path).is_empty(), "skrypt z pliku")
	var t3d := world.get_node_or_null("Terrain/Terrain3D")
	assert_not_null(t3d, "zapisany węzeł Terrain3D")
	assert_eq(String(t3d.get("data_directory")), "res://data/terrain/start_region", "katalog danych regionów")
	assert_not_null(t3d.get("material"), "zapisany materiał Terrain3D")
	assert_not_null(t3d.get("assets"), "zapisane zasoby Terrain3D (tekstury i siatki)")
	var assets: Object = t3d.get("assets")
	assert_eq(int(assets.call("get_texture_count")), 13, "13 tekstur terenu")
	assert_ge(float(assets.call("get_mesh_count")), 25.0, "siatki do malowania: skały, roślinność, rekwizyty")
	assert_not_null(world.get_node_or_null("Terrain/Water"), "zapisana woda")
	var loc := world.get_node("LokacjeZapisane")
	assert_eq(loc.get_child_count(), 16, "16 zapisanych lokacji wycinka")
	for code: String in TOWNS + ["Z-03"] + CAVES:
		var m := loc.get_node_or_null(code)
		assert_not_null(m, "lokacja %s" % code)
		if m != null:
			assert_eq(m.owner, world, "%s ma owner" % code)
	assert_null(loc.get_node_or_null("Z-01"), "zamek użytkownika (Z-01) poza wycinkiem")
	var missing: Array = []
	_unowned(loc, world, missing)
	assert_eq(missing.size(), 0, "każdy węzeł lokacji ma owner (%s)" % str(missing.slice(0, 3)))
	assert_eq(world.get_node("PunktyZainteresowania").get_child_count(), 8, "8 POI w wycinku")
	assert_not_null(world.get_node_or_null("PunktyZainteresowania/przystan_rzeczna"), "POI startowe")
	# Roślinność i rekwizyty ręczne: brak generatorów w scenie.
	for nm in ["PropDecorator", "GroundFoliage", "IslandLandmarks", "WorldDressing"]:
		assert_null(world.find_child(nm, true, false), "brak generatora %s" % nm)
	world.free()


func test_terrain3d_regions_extent_and_heights_match_island() -> void:
	var world := await _get_world()
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	assert_not_null(terrain.terrain3d, "Terrain3D w trybie sceny")
	var d: Object = terrain.terrain3d.get("data")
	assert_eq(int(d.call("get_region_count")), 4, "4 regiony 256 m = 512 m x 512 m")
	var hr: Vector2 = d.call("get_height_range")
	assert_gt(hr.y, hr.x, "dane wysokości w regionach")
	assert_almost_eq(terrain.data.world_size_x, 512.5, 1.0, "okno ~512 m")
	var island := TerrainData.new()
	assert_true(island.load_from_disk(), "dane wyspy")
	var checked := 0
	for p: Vector2 in [Vector2(0, 0), Vector2(100, -60), Vector2(-150, 120), Vector2(200, 200), Vector2(-220, -180), Vector2(-60, -180)]:
		var sw := terrain.data.world_to_source_world(p.x, p.y)
		var expected := island.height_at_world(sw.x, sw.y)
		assert_almost_eq(terrain.get_height_at(p.x, p.y), expected, 0.5, "dane wycinka = wyspa w %s" % str(p))
		var h3: float = d.call("get_height", Vector3(p.x, 0.0, p.y))
		assert_false(is_nan(h3), "Terrain3D ma wysokość w %s" % str(p))
		assert_almost_eq(h3, expected, 0.5, "Terrain3D = wyspa w %s" % str(p))
		checked += 1
	assert_eq(checked, 6)


func test_player_spawns_on_ground_near_origin() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var sp := terrain.get_poi_position(terrain.data.spawn_poi_id)
	assert_lt(Vector2(sp.x, sp.z).length(), 40.0, "start blisko początku układu wycinka")
	var player := world.player
	assert_not_null(player, "gracz")
	var ph := terrain.get_height_at(player.global_position.x, player.global_position.z)
	assert_lt(absf(player.global_position.y - ph), 4.0, "gracz przy gruncie (%.2f vs %.2f)" % [player.global_position.y, ph])
	await tree.physics_frame
	await tree.physics_frame
	var q := PhysicsRayQueryParameters3D.create(player.global_position + Vector3.UP * 2.0, player.global_position + Vector3.DOWN * 6.0, 1)
	assert_false(world.get_world_3d().direct_space_state.intersect_ray(q).is_empty(), "kolizja terenu pod graczem")


func test_actors_stay_inside_slice() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var half := 256.0
	assert_not_null(world.villagers, "wioskowi NPC")
	assert_gt(float(world.villagers.actors.size()), 5.0, "NPC w zapisanych miasteczkach")
	for a in world.villagers.actors:
		assert_true(absf(a.global_position.x) <= half and absf(a.global_position.z) <= half, "NPC w wycinku")
	assert_not_null(world.enemies, "EnemyDirector")
	assert_gt(float(world.enemies.records.size()), 0.0, "plan wrogów")
	var bad := 0
	for r: Dictionary in world.enemies.records:
		var p: Vector3 = r["pos"]
		if absf(p.x) > half or absf(p.z) > half:
			bad += 1
	assert_eq(bad, 0, "wrogowie tylko w wycinku")
	assert_not_null(world.wildlife, "WildlifeDirector")
	assert_gt(float(world.wildlife.records.size()), 0.0, "plan zwierząt")
	bad = 0
	for r: Dictionary in world.wildlife.records:
		var p2: Vector3 = r["pos"]
		if absf(p2.x) > half or absf(p2.z) > half:
			bad += 1
	assert_eq(bad, 0, "zwierzęta tylko w wycinku")
	assert_not_null(world.enemies.nav, "nav baker")
	assert_true(world.enemies.nav.obstacle_root == world, "nav czyta kolizje zapisanej sceny")


func test_scene_is_source_of_truth_for_positions() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var marker := world.get_node("LokacjeZapisane/M-02") as Node3D
	var from_data := terrain.data.location_world_position(terrain.data.find_location("M-02"))
	assert_lt(Vector2(from_data.x - marker.position.x, from_data.z - marker.position.z).length(), 0.5, "dane zsynchronizowane z węzłem")
	# Ręczne przesunięcie w edytorze = to, czego używa gra (przy ponownym starcie sceny).
	var packed := load(SCENE) as PackedScene
	var w2 := packed.instantiate()
	(w2.get_node("LokacjeZapisane/M-02") as Node3D).position += Vector3(7.0, 0.0, -5.0)
	tree.root.add_child(w2)
	await tree.physics_frame
	var t2 := w2.get_node("Terrain") as TerraIncognitaTerrain
	var p2 := t2.data.location_world_position(t2.data.find_location("M-02"))
	assert_lt(Vector2(p2.x - (marker.position.x + 7.0), p2.z - (marker.position.z - 5.0)).length(), 0.6, "pozycja z przesuniętego węzła")
	w2.queue_free()


func test_j17_enterable_in_slice() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var cave := terrain.cave_j17
	assert_not_null(cave, "CaveJ17")
	if cave == null:
		return
	assert_true(cave.built, "jaskinia zbudowana")
	var loc := terrain.data.location_world_position(terrain.data.find_location("J-17"))
	assert_lt(cave.global_position.distance_to(loc), 0.6, "jaskinia na pozycji J-17 wycinka")
	assert_true(absf(loc.x) < 256.0 and absf(loc.z) < 256.0, "J-17 w wycinku")
	# Dziura w Terrain3D nad wylotem (z mapy kontrolnej zapisanej w regionach).
	var d: Object = terrain.terrain3d.get("data")
	var holes := 0
	for px: Array in cave.layout["hole_px"]:
		var w := terrain.data.px_to_world(Vector2(float(px[0]), float(px[1])) - terrain.data.slice_src_offset)
		if bool(d.call("get_control_hole", Vector3(w.x, 0.0, w.y))):
			holes += 1
	assert_eq(holes, cave.layout["hole_px"].size(), "Terrain3D ma dziury nad wylotem J-17")
	var marker := world.get_node("LokacjeZapisane/J-17")
	assert_not_null(marker.get_node_or_null("Light_CaveTorch_0"), "pochodnia przy wejściu")
	# Kapsuła dochodzi z zewnątrz do komory głównej.
	var walker := CharacterBody3D.new()
	walker.collision_layer = 0
	walker.collision_mask = 1
	walker.floor_snap_length = 0.6
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	cs.shape = cap
	cs.position = Vector3(0.0, 0.88, 0.0)
	walker.add_child(cs)
	world.add_child(walker)
	walker.global_position = cave.world_point("outside") + Vector3.UP * 0.3
	var route := [Vector3(0.0, 0.0, 0.5), Vector3(-0.4, 0.0, 8.0), Vector3(-1.8, 0.0, 15.0), Vector3(-3.0, 0.0, 22.5),
		Vector3(-4.2, 0.0, 29.5), Vector3(-6.5, 0.0, 36.0), cave.local_point("chamber")]
	var idx := 0
	var steps := 0
	var dt := 1.0 / 60.0
	while idx < route.size() and steps < 2400:
		var target: Vector3 = cave.global_transform * (route[idx] as Vector3)
		var to := Vector3(target.x - walker.global_position.x, 0.0, target.z - walker.global_position.z)
		if to.length() < 1.0:
			idx += 1
			continue
		var v := to.normalized() * 4.5
		walker.velocity.x = v.x
		walker.velocity.z = v.z
		walker.velocity.y = -0.1 if walker.is_on_floor() else walker.velocity.y - 9.8 * dt
		walker.move_and_slide()
		steps += 1
		if steps % 40 == 0:
			await tree.physics_frame
	assert_eq(idx, route.size(), "kapsuła gracza weszła do komory J-17 (%d/%d)" % [idx, route.size()])
	walker.queue_free()


func test_world_map_shows_slice() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var overlay := world.get_node("WorldMapOverlay") as WorldMapOverlay
	assert_eq(overlay.icon_count(), 16, "mapa: ikony 16 lokacji wycinka")
	assert_true(overlay.map_rect.texture is AtlasTexture, "mapa pokazuje fragment karty wyspy")
	assert_lt(overlay.map_size_px.x, 500.0, "fragment karty (~330 px), nie cała wyspa")
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var sp := terrain.get_poi_position(terrain.data.spawn_poi_id)
	var mp := overlay.world_to_map_px(sp.x, sp.z)
	assert_true(mp.x > 0.0 and mp.y > 0.0 and mp.x < overlay.map_size_px.x and mp.y < overlay.map_size_px.y, "start na mapie wycinka")
	var surf := WorldSFX.detect_surface_static(Vector3(0.0, 5.0, 0.0))
	assert_true(surf in [&"grass", &"dirt", &"wet", &"stone"], "podłoże kroków z mapy wycinka")


# --- klasztor Ala Sol ---------------------------------------------------------------------------

const MON_CENTER := Vector2(-19.4, 3.5)
const MON_HALF := Vector2(64.6, 49.5)


func _mon_local_xz(mon: Node3D, w: Vector3) -> Vector2:
	var l := mon.global_transform.affine_inverse() * w
	return Vector2(l.x, l.z) - MON_CENTER


func test_monastery_saved_node_placement_and_exclusions() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var mon := world.get_node_or_null("KlasztorAlaSol") as Node3D
	assert_not_null(mon, "klasztor jako zapisany węzeł sceny")
	if mon == null:
		return
	assert_eq(mon.owner, world, "klasztor ma owner")
	assert_not_null(mon.get_node_or_null("Monastery"), "instancja ala_sol_monastery.glb")
	assert_true(mon.get_node("Monastery").scene_file_path.ends_with("ala_sol_monastery.glb"), "to model klasztoru")
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var sp := terrain.get_poi_position(terrain.data.spawn_poi_id)
	var dist := Vector2(mon.position.x - sp.x, mon.position.z - sp.z).length()
	assert_gt(dist, 60.0, "klasztor dalej niż 60 m od startu")
	assert_lt(dist, 260.0, "klasztor w wycinku, niedaleko startu (%.0f m; TODO(blocker: B40))" % dist)
	# Wejście (lokalne −Z) skierowane w stronę startu.
	var fwd := -mon.global_transform.basis.z
	var to_spawn := Vector3(sp.x - mon.position.x, 0.0, sp.z - mon.position.z).normalized()
	assert_gt(Vector3(fwd.x, 0.0, fwd.z).normalized().dot(to_spawn), 0.98, "wejście zwrócone do startu")
	# Nie nachodzi na lokacje ani POI.
	var overlaps := 0
	for list in [world.get_node("LokacjeZapisane"), world.get_node("PunktyZainteresowania")]:
		for m: Node in list.get_children():
			var l := _mon_local_xz(mon, (m as Node3D).global_position)
			if absf(l.x) < MON_HALF.x + 8.0 and absf(l.y) < MON_HALF.y + 8.0:
				overlaps += 1
	assert_eq(overlaps, 0, "brak nakładania na lokacje i POI")
	# Teren pod obrysem wyrównany (±0,3 m od posadzki), poza wodą.
	var worst := 0.0
	for i in range(9):
		for j in range(7):
			var lp := MON_CENTER + Vector2(lerpf(-MON_HALF.x, MON_HALF.x, i / 8.0), lerpf(-MON_HALF.y, MON_HALF.y, j / 6.0))
			var w := mon.global_transform * Vector3(lp.x, 0.0, lp.y)
			worst = maxf(worst, absf(terrain.get_height_at(w.x, w.z) - mon.position.y))
	assert_lt(worst, 0.3, "teren wyrównany pod obrysem (max odchyłka %.2f m)" % worst)
	# PROP_* jako wyłączone kształty, bez zdublowanych znaczników w instancji.
	var props := 0
	for c: Node in mon.get_node("Body").get_children():
		if String(c.name).begins_with("PROP_"):
			props += 1
			assert_true((c as CollisionShape3D).disabled, "%s wyłączony" % c.name)
	assert_ge(float(props), 6.0, "kształty PROP_ klasztoru")
	for n: Node in mon.get_node("Monastery").get_children():
		assert_false(String(n.name).begins_with("LIGHT_") or String(n.name).begins_with("PROP_"), "brak zdublowanego %s" % n.name)
	# Światła: prawdziwe OmniLight3D; świece nawy na wysokości świec.
	var lights := 0
	var nave := 0
	for h: Node in mon.get_children():
		if String(h.name).begins_with("Light_"):
			lights += 1
			assert_not_null(h.get_node_or_null("Light") as OmniLight3D, "%s ma OmniLight3D" % h.name)
			if String(h.name).contains("nave"):
				nave += 1
				assert_gt((h as Node3D).position.y, 1.5, "świeca nawy podniesiona do wysokości świec")
	assert_eq(lights, 19, "19 świateł klasztoru (8 nawa, 9 krużganek, 2 bramne)")
	assert_eq(nave, 8, "8 świateł nawy")
	# Wykluczenie spawnu: wrogowie i zwierzęta nie startują pod klasztorem.
	var bad := 0
	for recs in [world.enemies.records, world.wildlife.records]:
		for r: Dictionary in recs:
			var p: Vector3 = r["pos"]
			var l2 := _mon_local_xz(mon, p)
			if absf(l2.x) < MON_HALF.x and absf(l2.y) < MON_HALF.y:
				bad += 1
	assert_eq(bad, 0, "brak spawnu wrogów i zwierząt pod klasztorem")
	assert_gt(float(terrain.data.extra_avoid.size()), 5.0, "obrys klasztoru w punktach wykluczenia")


func test_monastery_portal_clear_and_walkable_from_spawn() -> void:
	var world := await _get_world() as TerraIncognitaWorld
	var mon := world.get_node("KlasztorAlaSol") as Node3D
	var space := world.get_world_3d().direct_space_state
	# Promień przez bramę (wejście z zewnątrz do nawy): wolny.
	var a := mon.global_transform * Vector3(21.6, 1.2, -52.0)
	var b := mon.global_transform * Vector3(21.6, 1.2, -28.0)
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, 1))
	assert_true(hit.is_empty(), "portal przejezdny (promień przez bramę wolny)")
	# Posadzka pod wejściem i w nawie ma kolizję na wysokości posadzki.
	for lp: Vector3 in [Vector3(21.6, 0.0, -43.1), Vector3(21.6, 0.0, -20.0)]:
		var w := mon.global_transform * lp
		var f := space.intersect_ray(PhysicsRayQueryParameters3D.create(w + Vector3.UP * 1.0, w + Vector3.DOWN * 3.0, 1))
		assert_false(f.is_empty(), "posadzka w %s" % str(lp))
		if not f.is_empty():
			assert_almost_eq(float((f["position"] as Vector3).y), mon.position.y, 0.6, "posadzka na poziomie klasztoru")
	# Kapsuła gracza idzie od startu do wejścia i w głąb nawy.
	var terrain := world.get_node("Terrain") as TerraIncognitaTerrain
	var sp := terrain.get_poi_position(terrain.data.spawn_poi_id)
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
	walker.global_position = Vector3(sp.x, terrain.get_height_at(sp.x, sp.z) + 0.3, sp.z)
	var route: Array[Vector3] = [mon.global_transform * Vector3(21.6, 0.0, -75.0), mon.global_transform * Vector3(21.6, 0.0, -48.0),
		mon.global_transform * Vector3(21.6, 0.0, -38.0), mon.global_transform * Vector3(21.6, 0.0, -27.0)]
	var idx := 0
	var steps := 0
	var dt := 1.0 / 60.0
	while idx < route.size() and steps < 9000:
		var target := route[idx]
		var to := Vector3(target.x - walker.global_position.x, 0.0, target.z - walker.global_position.z)
		if to.length() < 1.2:
			idx += 1
			continue
		var v := to.normalized() * 5.0
		walker.velocity.x = v.x
		walker.velocity.z = v.z
		walker.velocity.y = -0.1 if walker.is_on_floor() else walker.velocity.y - 9.8 * dt
		walker.move_and_slide()
		steps += 1
		if steps % 60 == 0:
			await tree.physics_frame
	assert_eq(idx, route.size(), "kapsuła doszła od startu do wnętrza klasztoru (%d/%d punktów)" % [idx, route.size()])
	var inside := _mon_local_xz(mon, walker.global_position)
	assert_true(absf(inside.x) < MON_HALF.x and absf(inside.y) < MON_HALF.y, "kapsuła stoi wewnątrz obrysu")
	assert_almost_eq(walker.global_position.y, mon.position.y, 1.2, "na posadzce")
	walker.queue_free()
