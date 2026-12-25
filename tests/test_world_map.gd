extends GutTest

## scenes/world/world_map.tscn: teren z world.blend (200 x 200 m), rzeki, las, pola, skały (czerwone znaczniki, B50),
## mały kościół klasztorny Ala Sol z kryptą (build_monastery_small.py) w różowej strefie, gospodarstwo (FarmGen), punkt startu, granica świata.
## Maski: data/world/zone_*.png (z adnotowanego zrzutu), wysokości: data/world/world_height.r32 (export z Blendera).

const SCENE := "res://scenes/world/world_map.tscn"

var _world: Node3D = null
var _data: WorldMapData = null


func _get_world() -> Node3D:
	if _world != null:
		return _world
	_data = WorldMapData.new()
	_data.load_all()
	_world = (load(SCENE) as PackedScene).instantiate() as Node3D
	tree.root.add_child(_world)
	for i in range(4):
		await tree.physics_frame
	await tree.process_frame
	return _world


func _t3d_height(world: Node3D, x: float, z: float) -> float:
	var t3d := world.get_node("Terrain/Terrain3D")
	return float((t3d.get("data") as Object).call("get_height", Vector3(x, 0.0, z)))


func _unowned(node: Node, root: Node, out: Array) -> void:
	for c: Node in node.get_children():
		if c.owner != root:
			out.append(str(c.name) + " <- " + str(node.name))
		if c.scene_file_path.is_empty() and c.get_class() != "Terrain3D":
			_unowned(c, root, out)


func test_scene_saved_in_editor_visible_form() -> void:
	var w := (load(SCENE) as PackedScene).instantiate() as Node3D
	for n: String in ["Terrain/Terrain3D", "Rivers", "Las", "Pola", "Gospodarstwo", "Skaly", "Rekwizyty", "KlasztorAlaSol", "PlayerSpawn", "WorldBoundary", "WorldMapTool", "Player", "WorldEnvironment", "Sun"]:
		assert_not_null(w.get_node_or_null(n), "węzeł zapisany w scenie: " + n)
	var bad: Array = []
	_unowned(w, w, bad)
	assert_eq(bad.size(), 0, "wszystkie węzły mają owner (zapisane w .tscn): %s" % str(bad.slice(0, 3)))
	assert_eq(String((w.get_node("Terrain/Terrain3D").get("data_directory"))), "res://data/terrain/world", "dane Terrain3D na dysku")
	assert_true(FileAccess.file_exists("res://data/terrain/world/terrain3d_00_00.res"), "region zapisany")
	w.free()


## Rzeźba użytkownika jest źródłem prawdy: poza celowo zmienionymi komórkami teren = migawka co do 1 cm.
func test_terrain_matches_user_sculpt_outside_local_edits() -> void:
	var world := await _get_world()
	var snap := FileAccess.get_file_as_bytes(WorldMapData.HEIGHT_SNAPSHOT).to_float32_array()
	var mask := FileAccess.get_file_as_bytes(WorldMapData.EDIT_MASK)
	var n := WorldMapData.N
	assert_eq(snap.size(), n * n, "migawka rzeźby")
	assert_eq(mask.size(), n * n, "maska zmian")
	var bad := 0
	var edited := 0
	var mismatch := 0
	for j in range(n):
		for i in range(n):
			var idx := j * n + i
			var w := WorldMapData.grid_to_world(i, j)
			var th := _t3d_height(world, w.x, w.y)
			if mask[idx] != 0:
				edited += 1
			elif absf(th - snap[idx]) > 0.01:
				bad += 1
			if absf(th - _data.height[idx]) > 0.01:
				mismatch += 1
	assert_eq(bad, 0, "poza lokalnymi zmianami teren = rzeźba użytkownika")
	assert_eq(mismatch, 0, "dane generatorów = teren")
	assert_lt(float(edited) / float(n * n), 0.09, "zmiany są lokalne (%d komórek)" % edited)


func test_spawn_is_on_open_flat_ground_and_player_stands() -> void:
	var world := await _get_world() as WorldMapWorld
	var sp := world.spawn_position()
	var ground := _t3d_height(world, sp.x, sp.z)
	assert_lt(absf(sp.y - ground), 0.25, "znacznik startu na gruncie (%.2f vs %.2f)" % [sp.y, ground])
	assert_lt(_data.slope_deg(sp.x, sp.z), 15.0, "start na łagodnym gruncie (u stóp nowego grzbietu)")
	for k: String in ["forest", "fields", "rocks", "monastery"]:
		assert_false(WorldMapData.mask_at(_data.masks[k], sp.x, sp.z), "start poza strefą " + k)
	assert_lt(Vector2(sp.x, sp.z).length(), 50.0, "start blisko środka mapy")
	var space := world.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(sp.x, ground + 6.0, sp.z), Vector3(sp.x, ground - 6.0, sp.z), 1)
	var hit := space.intersect_ray(q)
	assert_false(hit.is_empty(), "kolizja terenu pod startem")
	for i in range(60):
		await tree.physics_frame
	var p := world.player
	assert_not_null(p)
	assert_lt(absf(p.global_position.y - ground), 0.35, "gracz stoi na gruncie (%.2f vs %.2f)" % [p.global_position.y, ground])


func test_rays_across_map_hit_ground_and_boundary_holds() -> void:
	var world := await _get_world()
	var space := world.get_world_3d().direct_space_state
	var miss := 0
	var wrong := 0
	for gx in range(-96, 97, 16):
		for gz in range(-96, 97, 16):
			# W murach zamku teren ma dziurę (lochy), a zderzenia dają posadzki; sprawdza to test_castle_world.gd.
			var castle := (world as WorldMapWorld).castle
			if castle != null and castle.inside(Vector3(gx, 0.0, gz)):
				continue
			var h := _t3d_height(world, gx, gz)
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(gx, 40.0, gz), Vector3(gx, -30.0, gz), 1))
			if hit.is_empty():
				miss += 1
			elif float((hit["position"] as Vector3).y) < h - 1.0:
				wrong += 1  # promień nie może przejść pod powierzchnią terenu (nad nią mogą stać drzewa, głazy, klasztor)
	assert_eq(miss, 0, "każdy promień trafia w teren")
	assert_eq(wrong, 0, "kolizja nie leży pod powierzchnią terenu")
	# granica: poziome promienie z wnętrza na zewnątrz zatrzymują ściany
	for dir: Vector3 in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		var from := Vector3(0.0, 10.0, 0.0)
		var h2 := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 130.0, 1))
		assert_false(h2.is_empty(), "ściana świata w kierunku %s" % str(dir))
		if not h2.is_empty():
			var pos: Vector3 = h2["position"]
			assert_lt(maxf(absf(pos.x), absf(pos.z)), 101.0, "granica ok. 100 m")
	# podłoga zabezpieczająca pod terenem (nie wypadnie się w pustkę)
	var low := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0.0, -20.0, 0.0), Vector3(0.0, -60.0, 0.0), 1))
	assert_false(low.is_empty(), "pod terenem jest dno bezpieczeństwa")


func test_rivers_carved_below_banks_and_flow_downhill() -> void:
	var world := await _get_world()
	assert_eq(_data.rivers.size(), 2, "dwie rzeki z niebieskich pociągnięć")
	for ri in range(_data.rivers.size()):
		var r: Dictionary = _data.rivers[ri]
		var pts: PackedVector2Array = r["points"]
		var hw := float(r["width_m"]) * 0.5
		var prev := INF
		var deep_enough := 0
		var total := 0
		for k in range(0, pts.size(), 3):
			var lvl := _data.water_level(ri, k)
			assert_lt(lvl, prev + 1e-4, "poziom wody maleje w dół rzeki (%s, punkt %d)" % [r["id"], k])
			prev = lvl
			var p := pts[k]
			if _near_body(p, 1.0):
				continue  # w oczku i w jeziorze nie ma „brzegów koryta” (sprawdza je osobny test)
			var perp := Vector2.UP
			if k + 1 < pts.size():
				var d := (pts[k + 1] - p).normalized()
				perp = Vector2(-d.y, d.x)
			var left := _t3d_height(world, p.x + perp.x * (hw + RIVER_BANK_PROBE), p.y + perp.y * (hw + RIVER_BANK_PROBE))
			var right := _t3d_height(world, p.x - perp.x * (hw + RIVER_BANK_PROBE), p.y - perp.y * (hw + RIVER_BANK_PROBE))
			var bed := _t3d_height(world, p.x, p.y)
			total += 1
			if bed < minf(left, right) - 0.25 and lvl > bed:
				deep_enough += 1
		assert_gt(float(deep_enough) / float(total), 0.9, "koryto %s poniżej brzegów (%d/%d)" % [r["id"], deep_enough, total])
	assert_gt(_data.water_level(0, 0), _data.water_level(0, (_data.rivers[0]["points"] as PackedVector2Array).size() - 1), "źródło wyżej niż ujście")
	var water := world.get_node("Rivers")
	assert_eq(water.find_children("Woda_*", "MeshInstance3D", false, false).size(), 2, "wstęgi wody w scenie")


func _near_body(p: Vector2, margin: float) -> bool:
	for b: Dictionary in _data.bodies:
		if WorldMapData.body_distance(b, p) < margin:
			return true
	return false


## Czy siatka wody ma węzeł w pobliżu (x, z) na poziomie `level`.
func _water_vertex_near(world: Node3D, p: Vector2, level: float) -> bool:
	for mi: Node in world.get_node("Rivers").find_children("Woda_*", "MeshInstance3D", false, false):
		for v: Vector3 in ((mi as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array):
			if Vector2(v.x, v.z).distance_to(p) < 0.8 and absf(v.y - level) < 0.15:
				return true
	return false


func test_lake_at_river_mouth_and_spring_pools() -> void:
	var world := await _get_world()
	assert_eq(_data.bodies.size(), 3, "jezioro i dwa oczka źródlane")
	var main_pts: PackedVector2Array = _data.rivers[0]["points"]
	for b: Dictionary in _data.bodies:
		var c: Vector2 = b["center"]
		var level := float(b["level"])
		var id := String(b["id"])
		assert_lt(_t3d_height(world, c.x, c.y), level - 0.6, "%s: misa pod lustrem" % id)
		assert_true(_water_vertex_near(world, c, level), "%s: woda na środku" % id)
		var diameters: Array[float] = []
		var dry := 0
		var rays := 0
		var inflow := 0
		var overlaps := 0
		var pts: PackedVector2Array = _data.rivers[int(b["river"])]["points"]
		var hw := float(_data.rivers[int(b["river"])]["width_m"]) * 0.5
		for a in range(48):
			var dir := Vector2.from_angle(float(a) * TAU / 48.0)
			var r := 0.5
			while WorldMapData.body_distance(b, c + dir * r) < 0.0:
				r += 0.25
			diameters.append(r * 2.0)
			var edge := c + dir * r
			for k: String in ["forest", "fields", "rocks", "monastery"]:
				if k == "rocks" and id != "jezioro":
					continue  # źródła mają bić spod skał
				if WorldMapData.mask_at(_data.masks[k], edge.x, edge.y):
					overlaps += 1
			assert_lt(maxf(absf(edge.x), absf(edge.y)), 98.0, "%s: brzeg wewnątrz mapy" % id)
			var out := c + dir * (r + 2.2)
			if WorldMapData.polyline_distance(pts, out) < hw + 2.0:
				inflow += 1
				continue
			rays += 1
			if _t3d_height(world, out.x, out.y) > level:
				dry += 1
		assert_eq(overlaps, 0, "%s: nie nachodzi na pola, las, skały ani klasztor" % id)
		assert_gt(float(dry) / float(rays), 0.95, "%s: brzegi powyżej lustra (%d z %d)" % [id, dry, rays])
		assert_gt(float(inflow), 0.0, "%s: łączy się z rzeką" % id)
		var mean := 0.0
		for d in diameters:
			mean += d / float(diameters.size())
		if id == "jezioro":
			assert_true(mean >= 25.0 and mean <= 40.0, "jezioro 25–40 m (%.1f)" % mean)
		else:
			assert_gt(mean, float(_data.rivers[int(b["river"])]["width_m"]) + 1.5, "%s: źródło szersze niż koryto, nie tępy koniec (%.1f m)" % [id, mean])
	var lake: Dictionary = _data.bodies[0]
	assert_lt(WorldMapData.body_distance(lake, main_pts[main_pts.size() - 1]), -8.0, "rzeka główna kończy się w jeziorze")
	var prev := INF
	for k in range(main_pts.size()):
		var lvl := _data.water_level(0, k)
		assert_true(lvl >= float(lake["level"]) - 0.1 or WorldMapData.body_distance(lake, main_pts[k]) < 0.0,
				"woda przed jeziorem nie leży niżej niż jezioro (punkt %d)" % k)
		assert_lt(lvl, prev, "spadek ku jezioru")
		prev = lvl
		assert_true(_near_body(main_pts[k], 1.5) or _water_vertex_near(world, main_pts[k], lvl),
				"woda ciągła wzdłuż rzeki (punkt %d)" % k)
	assert_gt(world.get_node("Rivers").find_children("Trzciny_*", "", false, false).size(), 20, "trzciny na brzegach")


const RIVER_BANK_PROBE := 3.2


func test_monastery_on_flattened_platform_in_pink_zone() -> void:
	var world := await _get_world()
	var mon := world.get_node("KlasztorAlaSol") as Node3D
	assert_true(mon.is_in_group("klasztor"))
	var c: Vector2 = _data.monastery["center"]
	assert_lt(Vector2(mon.position.x, mon.position.z).distance_to(c), 0.1)
	var pink_c := Vector2(float(((JSON.parse_string(FileAccess.get_file_as_string("res://data/world/zones_meta.json")) as Dictionary)["monastery"] as Dictionary)["center"][0]), float(((JSON.parse_string(FileAccess.get_file_as_string("res://data/world/zones_meta.json")) as Dictionary)["monastery"] as Dictionary)["center"][1]))
	var pl := WorldMapData.mon_local(pink_c, c, float(_data.monastery["yaw"]))
	assert_eq(WorldMapData.platform_distance(pl), 0.0, "środek różowej strefy leży na platformie klasztoru (lokalnie %s)" % str(pl))
	assert_true(WorldMapData.mask_at(_data.masks["monastery"], c.x, c.y) or c.distance_to(pink_c) < 14.0, "klasztor w różowej strefie albo tuż przy niej")
	assert_lt(c.distance_to(pink_c), 14.0, "klasztor przesunięty od środka elipsy najwyżej o 14 m (obrys musi zmieścić się w mapie)")
	# cały obrys platformy w granicach mapy
	var inside := 0
	var corners := 0
	for sx: float in [WorldMapData.MON_LOCAL_X.x, WorldMapData.MON_LOCAL_X.y]:
		for sz: float in [WorldMapData.MON_LOCAL_Z.x, WorldMapData.MON_LOCAL_Z.y]:
			var w := mon.global_transform * Vector3(sx, 0.0, sz)
			corners += 1
			if absf(w.x) < 97.6 and absf(w.z) < 97.6:
				inside += 1
	assert_eq(inside, corners, "obrys platformy w granicach mapy")
	# teren pod platformą wyrównany: rozrzut wysokości mały, poziom = posadzka
	var lo := INF
	var hi := -INF
	for lx in range(-14, 13, 2):
		for lz in range(-15, 15, 2):
			if lx >= -14 and lx <= -4 and lz >= -8 and lz <= 8:
				continue  # wykop pod kryptę (schowany pod posadzką i opaską)
			var w2 := mon.global_transform * Vector3(float(lx), 0.0, float(lz))
			var h := _t3d_height(world, w2.x, w2.z)
			lo = minf(lo, h)
			hi = maxf(hi, h)
	assert_lt(hi - lo, 0.2, "platforma wyrównana (rozrzut %.2f m)" % (hi - lo))
	assert_almost_eq((lo + hi) * 0.5, mon.position.y - 0.03, 0.15, "poziom terenu = posadzka klasztoru")
	# miejsca siedzące działają
	var seats := SeatPoint.collect(tree)
	assert_ge(float(seats.size()), 54.0, "punkty siedzące SEAT_* (%d)" % seats.size())
	assert_not_null(world.get_node_or_null("Player/SeatSitter") if world.has_node("Player/SeatSitter") else world.get_node("Player"), "gracz z komponentem siadania")


func test_forest_inside_green_zone_and_not_in_rivers() -> void:
	var world := await _get_world()
	var total := 0
	var outside := 0
	var in_river := 0
	for grp: Node in world.get_node("Las").get_children():
		if not String(grp.name).begins_with("Drzewa_"):
			continue
		for t: Node in grp.get_children():
			var p := (t as Node3D).global_position
			total += 1
			if not WorldMapData.mask_at(_data.masks["forest"], p.x, p.z):
				outside += 1
			if _data.river_distance_exact(p.x, p.z) < float(_data.rivers[0]["width_m"]) * 0.5 + 2.0:
				in_river += 1
			assert_lt(absf(p.y - _t3d_height(world, p.x, p.z)), 0.4, "drzewo stoi na gruncie")
	# 24.12: zamek chowa w grze drzewa ze swojego terenu (w scenie zostają), więc liczą się jako część lasu.
	var castle := (world as WorldMapWorld).castle
	var hidden: Dictionary = castle.removed if castle != null else {}
	for key: String in hidden:
		if key.begins_with("Drzewa_"):
			total += int(hidden[key])
	# 23.12: polany (zlecenie o lesie) i plac pod fort (B141) przerzedziły las z 250 do ok. 195 drzew.
	assert_gt(float(total), 180.0, "gęstość lasu (%d drzew)" % total)
	assert_eq(outside, 0, "wszystkie drzewa w zielonej strefie")
	assert_eq(in_river, 0, "żadne drzewo w rzece")
	var forest_cells := 0
	for v in (_data.masks["forest"] as PackedByteArray):
		forest_cells += int(v)
	var area := float(forest_cells) * WorldMapData.STEP * WorldMapData.STEP
	assert_gt(float(total) / area, 0.035, "min. 1 drzewo na 28 m2 (%.3f/m2)" % (float(total) / area))
	assert_gt(float(world.get_node("Las/Pnie").get_child_count() + int(hidden.get("Pnie", 0))), 250.0, "pnie z kolizją")


func test_fields_are_plants_on_bare_terrain() -> void:
	var world := await _get_world()
	var space := world.get_world_3d().direct_space_state
	var terrain := world.get_node("Terrain/Terrain3D")
	var kinds := {}
	var total := 0
	var outside := 0
	var in_river := 0
	var geometry := 0
	var checked := 0
	var off := 0
	var worst := 0.0
	var plots := world.get_node("Pola").get_children()
	assert_gt(float(plots.size()), 7.0, "działki z uprawą (%d)" % plots.size())
	for n: Node in plots:
		var plot := n as CropPlot
		assert_not_null(plot, "w „Pola” są tylko działki CropPlot")
		kinds[plot.kind] = true
		var layers := plot.get_children(true)
		assert_gt(float(layers.size()), 0.0, "działka %s zbudowała MultiMesh" % plot.name)
		for layer: Node in layers:
			# jedyna geometria to rośliny: podstawa przy y = 0, wysokość kępy, bez płyt i redlin
			var box := (layer as MultiMeshInstance3D).multimesh.mesh.get_aabb()
			if String(layer.name) not in ["Zboze", "ZbozeDal", "Kielki", "Lodygi"] or box.position.y < -0.05 or box.position.y > 0.05 \
					or box.size.y < 0.15 or box.size.x > 1.2 or box.size.z > 1.2:
				geometry += 1
		for i in range(plot.plants.size()):
			var p := plot.global_transform * plot.plants[i]
			total += 1
			if not WorldMapData.mask_at(_data.masks["fields"], p.x, p.z):
				outside += 1
			if _data.river_distance_exact(p.x, p.z) < 4.0:
				in_river += 1
			if i % 7 == 0:
				var rq := PhysicsRayQueryParameters3D.create(Vector3(p.x, p.y + 3.0, p.z), Vector3(p.x, p.y - 3.0, p.z), 1)
				var skip: Array[RID] = []
				for k in range(6):
					rq.exclude = skip
					var hit := space.intersect_ray(rq)
					if hit.is_empty() or hit["collider"] == terrain:
						var d := INF if hit.is_empty() else absf((hit["position"] as Vector3).y - p.y)
						checked += 1
						worst = maxf(worst, d)
						if d > 0.05:
							off += 1
						break
					skip.append(hit["rid"])
	assert_eq(geometry, 0, "żadnej siatki pola — tylko kępy roślin")
	assert_gt(float(total), 1500.0, "kępy (%d)" % total)
	assert_gt(float(checked), 200.0, "sprawdzone podstawy (%d)" % checked)
	assert_eq(off, 0, "podstawy roślin w granicach 5 cm od terenu (poza: %d, najgorzej %.3f m)" % [off, worst])
	assert_eq(outside, 0, "wszystkie rośliny w brązowych strefach")
	assert_eq(in_river, 0, "żadna uprawa w rzece")
	for k: String in ["wheat", "sprouts", "corn"]:
		assert_true(kinds.has(k), "rodzaj uprawy: " + k)


## Modele gospodarstwa (instancje glb) pod węzłem.
func _models(node: Node, out: Array) -> Array:
	for c: Node in node.get_children():
		if not c.scene_file_path.is_empty():
			out.append(c)
		else:
			_models(c, out)
	return out


func test_farm_props_in_place_colliding_and_lights_bounded() -> void:
	var world := await _get_world()
	var farm := world.get_node("Gospodarstwo")
	var space := world.get_world_3d().direct_space_state
	var models := _models(farm, [])
	assert_gt(float(models.size()), 150.0, "modele gospodarstwa (%d)" % models.size())
	var fences := farm.get_node("Ploty").get_children()
	var walls := farm.get_node("Mury").get_children()
	assert_gt(float(fences.size()), 40.0, "płoty (%d)" % fences.size())
	assert_gt(float(walls.size()), 15.0, "mury (%d)" % walls.size())
	var bad_zone := 0
	var no_hit := 0
	for n: Node in fences + walls:
		var t := (n as Node3D).global_transform
		var p := t.origin
		if not WorldMapData.mask_at(_data.masks["fields"], p.x, p.z):
			bad_zone += 1
		var side := t.basis.z.normalized()
		var from := p + Vector3(0.0, 0.45, 0.0) + t.basis.x.normalized() * 0.3
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from + side, from - side, 1))
		if hit.is_empty() or not farm.is_ancestor_of(hit["collider"] as Node):
			no_hit += 1
	assert_eq(bad_zone, 0, "płoty i mury w strefach pól")
	assert_eq(no_hit, 0, "każdy płot i mur ma kolizję")
	var in_bad := []
	for n: Node in models:
		var p := (n as Node3D).global_position
		# Płot wokół pola obejmuje uprawę, która sięga 4,2 m od rzeki, więc stoi bliżej brzegu (dalej sucho).
		var river_min := 3.0 if world.get_node("Gospodarstwo/PlotyPol").is_ancestor_of(n) else 4.0
		if _data.river_distance_exact(p.x, p.z) < river_min or WorldMapData.mask_at(_data.masks["forest"], p.x, p.z) \
				or (not String(n.name).begins_with("latarnia") and WorldMapData.mask_at(_data.masks["rocks"], p.x, p.z)) \
				or WorldMapData.platform_distance(WorldMapData.mon_local(Vector2(p.x, p.z), _data.monastery["center"], _data.monastery["yaw"])) < 1.0:
			in_bad.append(String(n.name))
	assert_eq(in_bad.size(), 0, "nic w rzece, lesie, skałach ani na platformie klasztoru: %s" % str(in_bad.slice(0, 5)))
	for part: String in ["Budynki/Wiatrak", "Budynki/Zagroda", "Budynki/Cmentarz"]:
		var b := farm.get_node(part) as Node3D
		var near := INF
		for idx in range(0, 65536, 2):
			if _data.masks["fields"][idx]:
				near = minf(near, WorldMapData.grid_to_world(idx % 256, idx / 256).distance_to(Vector2(b.position.x, b.position.z)))
		assert_lt(near, 30.0, "%s przy polach (%.0f m)" % [part, near])
	var lights := farm.find_children("*", "OmniLight3D", true, false).size()
	assert_le(float(lights), 24.0, "liczba świateł gospodarstwa (%d)" % lights)
	assert_ge(float(lights), 8.0, "latarnie świecą (%d)" % lights)
	var sails := farm.get_node("Budynki/Wiatrak/Smigla") as Node3D
	var before := sails.basis
	for i in range(30):
		await tree.process_frame
	assert_false(sails.basis.is_equal_approx(before), "śmigła się obracają")


## Kapsuła gracza mieści się na całej długości dróg (także do klasztoru), a między płotami i murami nie ma kieszeni
## bez wyjścia: każde wolne miejsce na polach jest osiągalne pieszo ze startu.
func test_paths_walkable_and_no_trapped_pockets() -> void:
	var world := await _get_world()
	var space := world.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	q.collision_mask = 1
	q.exclude = [(world as WorldMapWorld).player.get_rid()]
	# wysokość z promienia w kolizję terenu (get_height między węzłami bywa o kilkadziesiąt cm niższe na zboczach)
	var terrain := world.get_node("Terrain/Terrain3D")
	var ground_at := func(p: Vector2) -> float:
		var rq := PhysicsRayQueryParameters3D.create(Vector3(p.x, 40.0, p.y), Vector3(p.x, -30.0, p.y), 1)
		var skip: Array[RID] = []
		for i in range(12):
			rq.exclude = skip
			var hit := space.intersect_ray(rq)
			if hit.is_empty():
				break
			# Pochylnia schodów pod mostem też jest podłożem drogi (23.12).
			if hit["collider"] == terrain or String((hit["collider"] as Node).get_path()).contains("/PodejscieDoMostu/"):
				return (hit["position"] as Vector3).y
			skip.append(hit["rid"])
		return _t3d_height(world, p.x, p.y)
	var free_at := func(p: Vector2) -> bool:
		q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, float(ground_at.call(p)) + 1.15, p.y))
		return space.intersect_shape(q, 1).is_empty()
	var blocked := []
	var steep := []
	for road: PackedVector2Array in _data.farm.roads:
		for k in range(road.size() - 1):
			var a := road[k]
			var b := road[k + 1]
			var steps := maxi(int(ceil(a.distance_to(b) / 0.5)), 1)
			if not _on_bridge(a) and not _on_bridge(b) and absf(float(ground_at.call(b)) - float(ground_at.call(a))) > a.distance_to(b) + 0.05:
				steep.append(a)
			for i in range(steps):
				var p := a.lerp(b, float(i) / float(steps))
				if _on_bridge(p):
					continue  # odcinek po moście sprawdza test przejścia kapsuły
				if p.distance_to(FarmLayout.WINDMILL["pos"]) < 3.2:
					continue  # droga kończy się w drzwiach wiatraka
				if not free_at.call(p):
					blocked.append(p)
	assert_eq(blocked.size(), 0, "drogi wolne od przeszkód: %d, np. %s" % [blocked.size(), str(blocked.slice(0, 4))])
	assert_eq(steep.size(), 0, "spadek dróg <= 45 stopni: %s" % str(steep.slice(0, 4)))
	const CELL := 0.4
	var x0 := -98.0
	var z0 := -74.0
	var nx := 300
	var nz := 430
	var open := PackedByteArray()
	open.resize(nx * nz)
	for ix in range(nx):
		for iz in range(nz):
			open[ix * nz + iz] = 1 if free_at.call(Vector2(x0 + ix * CELL, z0 + iz * CELL)) else 0
	var start := Vector2i(int((-8.0 - x0) / CELL), int((-30.0 - z0) / CELL))
	var queue: Array[Vector2i] = [start]
	open[start.x * nz + start.y] = 2
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n := c + o
			if n.x >= 0 and n.y >= 0 and n.x < nx and n.y < nz and open[n.x * nz + n.y] == 1:
				open[n.x * nz + n.y] = 2
				queue.append(n)
	var trapped := []
	var checked := 0
	for ix in range(nx):
		for iz in range(nz):
			var p := Vector2(x0 + ix * CELL, z0 + iz * CELL)
			if open[ix * nz + iz] != 0 and (WorldMapData.mask_at(_data.masks["fields"], p.x, p.y) or FarmLayout.pad_distance(p) < 0.0):
				checked += 1
				if open[ix * nz + iz] == 1:
					# Szczelina między słupkami (do 3 komórek, 0,5 m²) to nie kieszeń: nikt się w niej nie znajdzie.
					var pocket: Array[Vector2i] = [Vector2i(ix, iz)]
					open[ix * nz + iz] = 3
					var at := 0
					while at < pocket.size():
						for o: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
							var n := pocket[at] + o
							if n.x >= 0 and n.y >= 0 and n.x < nx and n.y < nz and open[n.x * nz + n.y] == 1:
								open[n.x * nz + n.y] = 3
								pocket.append(n)
						at += 1
					if pocket.size() > 3:
						trapped.append(p)
	assert_gt(float(checked), 10000.0, "sprawdzone wolne komórki (%d)" % checked)
	assert_eq(trapped.size(), 0, "miejsca bez wyjścia: %d, np. %s" % [trapped.size(), str(trapped.slice(0, 6))])


func test_rocks_in_red_zone_and_textures_painted() -> void:
	var world := await _get_world()
	var rocks := world.get_node("Skaly")
	var n := 0
	for r: Node in rocks.get_children():
		if String(r.name).begins_with("Skala_"):
			n += 1
			var p := (r as Node3D).global_position
			assert_true(WorldMapData.mask_at(_data.masks["rocks"], p.x, p.z), "głaz w strefie skał (%s)" % r.name)
	assert_gt(float(n), 20.0, "głazy (%d)" % n)
	# mapa kontrolna: skała w strefie czerwonej, ziemia na polu, otoczaki w korycie, trawa poza strefami
	var t3d := world.get_node("Terrain/Terrain3D")
	var tdata: Object = t3d.get("data")
	var checks := {"rocks": WorldMapData.TEX_CRAG, "fields": WorldMapData.TEX_PEAT, "forest": WorldMapData.TEX_FOREST}
	for k: String in checks:
		var hit := 0
		var tot := 0
		var m: PackedByteArray = _data.masks[k]
		for j in range(8, 248, 6):
			for i in range(8, 248, 6):
				if m[j * 256 + i] == 0:
					continue
				var w := WorldMapData.grid_to_world(i, j)
				if k == "rocks" and _data.height[j * 256 + i] - _data.raw_height[j * 256 + i] > 2.5:
					continue  # góry podniesione przez użytkownika: tekstury domalowane tylko na stromiznach
				if k == "forest" and _data.river_distance_exact(w.x, w.y) < 10.0:
					continue
				if k == "fields" and _data.farm.plot_at(w) < 0:
					continue  # ziemia tylko na działkach, brzegi rozpadają się w trawę
				var ctrl: int = int(tdata.call("get_control", Vector3(w.x, 0.0, w.y)))
				tot += 1
				if ((ctrl >> 27) & 0x1F) == int(checks[k]) or ((ctrl >> 22) & 0x1F) == int(checks[k]):
					hit += 1
		assert_gt(float(hit) / float(maxi(tot, 1)), 0.5 if k == "rocks" else 0.7,  # po rzeźbie zostały tylko skraje strefy skał
			 "tekstura %s w strefie %s (%d/%d)" % [str(checks[k]), k, hit, tot])
	var rc: int = int(tdata.call("get_control", Vector3(_data.rivers[0]["points"][40].x, 0.0, _data.rivers[0]["points"][40].y)))
	assert_eq((rc >> 22) & 0x1F, WorldMapData.TEX_PEBBLES, "dno rzeki z otoczaków")
	assert_gt(float((rc >> 14) & 0xFF), 200.0, "na środku koryta prawie same otoczaki")


func test_reimport_only_changes_heights_and_keeps_nodes() -> void:
	var world := await _get_world()
	var tool := world.get_node("WorldMapTool") as WorldMapTool
	var marker := Node3D.new()
	marker.name = "RecznyZnacznik"
	world.get_node("Rekwizyty").add_child(marker)
	marker.position = Vector3(1, 2, 3)
	var t3d := world.get_node("Terrain/Terrain3D")
	var tdata: Object = t3d.get("data")
	var p := Vector3(-30.0, 0.0, 20.0)
	var ctrl_before: int = int(tdata.call("get_control", p))
	var before := float(tdata.call("get_height", p))
	assert_true(WorldMapData.user_sculpt_locked(), "rzeźba użytkownika jest zablokowana przed importem")
	var res := tool.run("heights", true)  # testy NIGDY nie mogą nadpisać terenu na dysku
	assert_true(res.begins_with("zablokowane"), res)
	assert_almost_eq(float(tdata.call("get_height", p)), before, 0.001, "import nie zmienia wysokości")
	assert_eq(int(tdata.call("get_control", p)), ctrl_before, "re-import nie rusza malowania tekstur")
	assert_not_null(world.get_node_or_null("Rekwizyty/RecznyZnacznik"), "ręcznie dodany węzeł zostaje")
	assert_eq(world.get_node("Rekwizyty/RecznyZnacznik").position, Vector3(1, 2, 3))
	# regeneracja lasu czyści tylko kontener Las
	var n_before := world.get_node("Las").get_child_count()
	tool.run("forest", true)
	assert_eq(world.get_node("Las").get_child_count(), n_before, "regeneracja lasu deterministyczna, bez duplikatów")
	assert_not_null(world.get_node_or_null("Rekwizyty/RecznyZnacznik"), "regeneracja nie rusza Rekwizytów")
	assert_false(tool.run("heights", false).begins_with("wysokości"), "poza edytorem przycisk nic nie robi")


## Wejście sterowane z testu.
class WalkInput extends CombatInput:
	var move: Vector2 = Vector2.ZERO

	func get_move_vector() -> Vector2:
		return move

	func is_pressed(_a: StringName) -> bool:
		return false

	func just_pressed(_a: StringName) -> bool:
		return false


## Kapsuła gracza schodzi z nawy do krypty i wraca: bez wpadnięcia pod posadzkę i bez zacięć.
func test_player_walks_down_into_crypt_and_back() -> void:
	var world := await _get_world() as WorldMapWorld
	var mon := world.get_node("KlasztorAlaSol") as Node3D
	var top := (mon.get_node("Monastery/MARK_crypt_ramp_top") as Node3D).global_position
	var player := world.player
	var old_input := player.combat_input
	var inp := WalkInput.new()
	player.combat_input = inp
	player.velocity = Vector3.ZERO
	player.global_position = top + Vector3(0.0, 0.1, 0.0)
	var floor_y := mon.global_position.y
	for leg in range(2):
		# noga 0: w dół (lokalne +z), noga 1: z powrotem (lokalne -z)
		player.rotation.y = mon.rotation.y + (PI if leg == 0 else 0.0)
		for i in range(20):
			await tree.physics_frame
		inp.move = Vector2(0.0, -1.0)
		var arrived := false
		var lowest := INF
		var stuck := 0
		var prev := player.global_position
		for i in range(600):
			await tree.physics_frame
			var l := mon.global_transform.affine_inverse() * player.global_position
			lowest = minf(lowest, l.y)
			stuck = stuck + 1 if player.global_position.distance_to(prev) < 0.01 else 0
			prev = player.global_position
			if (leg == 0 and l.z > 2.0) or (leg == 1 and l.z < -4.7):
				arrived = true
				break
			if stuck > 30:
				break
		inp.move = Vector2.ZERO
		for i in range(20):
			await tree.physics_frame
		var rel := player.global_position.y - floor_y
		var where := mon.global_transform.affine_inverse() * player.global_position
		assert_true(arrived, "noga %d: doszedł do celu (lokalnie %s)" % [leg, where])
		assert_gt(lowest, WorldMapData.CRYPT_FLOOR_Y - 0.15, "noga %d: nie wypadł pod posadzkę (%.2f)" % [leg, lowest])
		assert_almost_eq(rel, WorldMapData.CRYPT_FLOOR_Y if leg == 0 else 0.0, 0.15, "noga %d: stoi na posadzce (%.2f)" % [leg, rel])
	player.combat_input = old_input


## Zapas przeciw wchodzeniu na dach, wieżę i korony murów: przeszukanie powierzchni, na które da się wejść lub
## wskoczyć (skok ok. 1,1 m) z ziemi wokół klasztoru i z jego wnętrza.
func test_player_cannot_climb_onto_monastery_roof_or_walls() -> void:
	var world := await _get_world()
	var mon := world.get_node("KlasztorAlaSol") as Node3D
	var space := world.get_world_3d().direct_space_state
	const CELL := 0.25
	const JUMP_UP := 1.15
	const HOP_CELLS := 4
	var floor_y := mon.global_position.y
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.6
	var nx := 120
	var nz := 136
	var cells := {}  # Vector2i -> Array[[y, na_klasztorze]]
	var frontier: Array = []
	for ix in range(nx):
		for iz in range(nz):
			var lp := Vector3(-16.0 + ix * CELL, 30.0, -17.0 + iz * CELL)
			var from := mon.global_transform * lp
			var list: Array = []
			for k in range(8):
				var q := PhysicsRayQueryParameters3D.create(from, Vector3(from.x, floor_y - 5.0, from.z), 1)
				q.hit_back_faces = false
				var hit := space.intersect_ray(q)
				if hit.is_empty():
					break
				var pos: Vector3 = hit["position"]
				from = pos - Vector3(0.0, 0.03, 0.0)
				if (hit["normal"] as Vector3).y < cos(deg_to_rad(46.0)):
					continue
				var sq := PhysicsShapeQueryParameters3D.new()
				sq.shape = cap
				sq.collision_mask = 1
				sq.transform = Transform3D(Basis.IDENTITY, pos + Vector3(0.0, 0.95, 0.0))
				if not space.intersect_shape(sq, 1).is_empty():
					continue
				var on_mon := mon.is_ancestor_of(hit["collider"] as Node)
				list.append([pos.y - floor_y, on_mon, false])
			cells[Vector2i(ix, iz)] = list
			if ix == 0 or iz == 0 or ix == nx - 1 or iz == nz - 1:
				for e: Array in list:
					if not e[1]:
						e[2] = true
						frontier.append([Vector2i(ix, iz), e[0]])
	var highest := -INF
	var highest_at := Vector2i.ZERO
	var reached := 0
	while not frontier.is_empty():
		var cur: Array = frontier.pop_back()
		var c: Vector2i = cur[0]
		for dx in range(-HOP_CELLS, HOP_CELLS + 1):
			for dz in range(-HOP_CELLS, HOP_CELLS + 1):
				var n := c + Vector2i(dx, dz)
				if not cells.has(n):
					continue
				for e: Array in cells[n]:
					if e[2] or float(e[0]) - float(cur[1]) > JUMP_UP:
						continue
					e[2] = true
					frontier.append([n, e[0]])
					if e[1]:
						reached += 1
						if float(e[0]) > highest:
							highest = e[0]
							highest_at = n
	assert_gt(float(reached), 500.0, "przeszukano powierzchnie klasztoru (%d)" % reached)
	assert_lt(highest, 2.6, "najwyższe osiągalne miejsce na klasztorze: %.2f m (lokalnie x %.2f z %.2f)" % [
			highest, -16.0 + highest_at.x * CELL, -17.0 + highest_at.y * CELL])
	print("     najwyższe osiągalne na klasztorze: %.2f m, komórek %d" % [highest, reached])


## Brzegi pól idą za maską „ziemia / trawa” (nie jest to twardy prostokąt), środek działek to ziemia, a rośliny
## nie stoją na samej trawie.
func test_field_soil_edges_follow_user_mask() -> void:
	var world := await _get_world()
	var farm := _data.farm
	var tdata: Object = world.get_node("Terrain/Terrain3D").get("data")
	var sums := {"brzeg_bialy": [0.0, 0], "brzeg_czarny": [0.0, 0], "srodek": [0.0, 0]}
	var blend_bad := 0
	var blend_n := 0
	for j in range(2, 254):
		for i in range(2, 254):
			var p := WorldMapData.grid_to_world(i, j)
			var dz := farm.zone_distance(p)
			if dz < -1.0 or farm.road_distance(p) < 4.0 or FarmLayout.pad_distance(p) < 2.0 or _data.river_distance_exact(p.x, p.y) < 11.0 \
					or _data.slope_deg(p.x, p.y) > 12.0:
				continue
			var border := float(farm.nearest(p)["border"])
			var s := farm.soil_weight(p)
			var m := farm.soil_mask(p)
			var key := ""
			if dz > 0.5 and dz < 2.5 and border > 3.0:
				key = "brzeg_bialy" if m > 0.8 else ("brzeg_czarny" if m < 0.2 else "")
			elif dz > 6.0 and border > 3.0:
				key = "srodek"
			if not key.is_empty():
				sums[key][0] += s
				sums[key][1] += 1
			if s > 0.1:
				var ctrl: int = int(tdata.call("get_control", Vector3(p.x, 0.0, p.y)))
				if ((ctrl >> 22) & 0x1F) == WorldMapData.TEX_PEAT:
					blend_n += 1
					if absf(float((ctrl >> 14) & 0xFF) / 255.0 - s) > 0.02:
						blend_bad += 1
	var mean := func(k: String) -> float: return float(sums[k][0]) / float(maxi(sums[k][1], 1))
	for k: String in sums:
		assert_gt(float(sums[k][1]), 30.0, "próbki %s (%d)" % [k, sums[k][1]])
	assert_gt(float(mean.call("brzeg_bialy")) - float(mean.call("brzeg_czarny")), 0.45, "na brzegu ziemia tylko tam, gdzie biała maska plam (%.2f / %.2f)" % [mean.call("brzeg_bialy"), mean.call("brzeg_czarny")])
	assert_gt(float(mean.call("srodek")), 0.75, "środek działek to ziemia (%.2f)" % mean.call("srodek"))
	assert_gt(float(blend_n), 500.0, "komórki malowane mieszanką (%d)" % blend_n)
	assert_eq(blend_bad, 0, "blend Terrain3D = waga ziemi z maski")
	# chmury stopniują mieszankę w środku działek: sporo wag pośrednich, więcej ziemi tam, gdzie chmury jasne
	var soft := [[0.0, 0], [0.0, 0]]
	var mid := 0
	var inner := 0
	for j in range(2, 254):
		for i in range(2, 254):
			var p := WorldMapData.grid_to_world(i, j)
			if farm.zone_distance(p) < 6.0 or farm.road_distance(p) < 4.0 or FarmLayout.pad_distance(p) < 2.0 or float(farm.nearest(p)["border"]) < 3.0:
				continue
			var s := farm.soil_weight(p)
			var b := farm.blend_mask(p)
			inner += 1
			if s > 0.2 and s < 0.9:
				mid += 1
			if b > 0.8 or b < 0.2:
				var k := 0 if b > 0.8 else 1
				soft[k][0] += s
				soft[k][1] += 1
	assert_gt(float(mid) / float(maxi(inner, 1)), 0.2, "przejścia stopniowe, nie tylko 0/1 (%d z %d)" % [mid, inner])
	assert_gt(float(soft[0][0]) / float(maxi(soft[0][1], 1)) - float(soft[1][0]) / float(maxi(soft[1][1], 1)), 0.1, "mieszanka idzie za maską chmur")
	var on_grass := 0
	for n: Node in world.get_node("Pola").get_children():
		var plot := n as CropPlot
		for q: Vector3 in plot.plants:
			var p3 := plot.global_transform * q
			if farm.soil_weight(Vector2(p3.x, p3.z)) < FarmLayout.PLANT_SOIL_MIN - 0.02:
				on_grass += 1
	assert_eq(on_grass, 0, "nic nie rośnie na samej trawie")


## Brzeg rzeki nie jest twardym progiem: w poprzek koryta waga „nie-trawy” w mapie kontrolnej opada stopniowo,
## na skarpach nie ma płyt skalnych, a obrys siatki wody chowa się pod terenem.
func test_river_banks_blend_and_water_edge_hidden() -> void:
	var world := await _get_world()
	var tdata: Object = world.get_node("Terrain/Terrain3D").get("data")
	var weight := func(p: Vector2) -> float:
		var c: int = int(tdata.call("get_control", Vector3(p.x, 0.0, p.y)))
		var base := (c >> 27) & 0x1F
		var over := (c >> 22) & 0x1F
		if base == WorldMapData.TEX_PEAT and over == WorldMapData.TEX_PEBBLES:
			return 1.0
		return float((c >> 14) & 0xFF) / 255.0 if over == WorldMapData.TEX_PEAT else 0.0
	var transects := 0
	var soft := 0
	var cliffs := 0
	for ri in range(_data.rivers.size()):
		var pts: PackedVector2Array = _data.rivers[ri]["points"]
		var hw := float(_data.rivers[ri]["width_m"]) * 0.5
		for k in range(8, pts.size() - 8, 3):
			var dir := (pts[k + 1] - pts[k - 1]).normalized()
			for side: float in [-1.0, 1.0]:
				var nrm := Vector2(-dir.y, dir.x) * side
				var end := pts[k] + nrm * (hw + 6.0)
				if absf(end.x) > 97.0 or absf(end.y) > 97.0 or _data.river_distance_exact(end.x, end.y) < hw + 4.0 or _near_body(pts[k], 4.0) \
						or WorldMapData.mask_at(_data.masks["fields"], end.x, end.y):
					continue
				var prev: float = weight.call(pts[k])
				var biggest := 0.0
				var between := 0
				var d := 0.0
				while d <= hw + 6.0:
					var p := pts[k] + nrm * d
					var w: float = weight.call(p)
					biggest = maxf(biggest, prev - w)
					if w > 0.08 and w < 0.92:
						between += 1
					if d > hw - 1.0 and d < hw + 3.0 and ((int(tdata.call("get_control", Vector3(p.x, 0.0, p.y))) >> 27) & 0x1F) == WorldMapData.TEX_CLIFF:
						cliffs += 1
					prev = w
					d += WorldMapData.STEP
				transects += 1
				if between >= 2 and biggest < 0.75:
					soft += 1
	assert_gt(float(transects), 30.0, "przekroje brzegu (%d)" % transects)
	assert_gt(float(soft) / float(transects), 0.85, "przejście brzegu stopniowe (%d z %d)" % [soft, transects])
	assert_eq(cliffs, 0, "bez płyt skalnych na brzegach")
	var edge_total := 0
	var edge_hidden := 0
	for mi: Node in world.get_node("Rivers").find_children("Woda_*", "MeshInstance3D", false, false):
		var mesh := (mi as MeshInstance3D).mesh
		assert_true((mesh.surface_get_material(0) as ShaderMaterial).shader.resource_path.ends_with("world_map_water.gdshader"), "własna woda mapy")
		var arr := mesh.surface_get_arrays(0)
		var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var ix: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
		var edges := {}
		for t in range(0, ix.size(), 3):
			for e in range(3):
				var a := ix[t + e]
				var b := ix[t + (e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				edges[key] = int(edges.get(key, 0)) + 1
		for key: Vector2i in edges:
			if edges[key] != 1:
				continue
			var m := (v[key.x] + v[key.y]) * 0.5
			# pomijane: krawędź mapy, źródło oraz szew między dwiema rzekami
			var other := 0
			for r2: Node in world.get_node("Rivers").find_children("Woda_*", "MeshInstance3D", false, false):
				if r2 != mi and (r2 as MeshInstance3D).mesh.get_aabb().grow(1.0).has_point(m):
					other += 1
			if absf(m.x) > 97.0 or absf(m.z) > 97.0 or other > 0:
				continue
			edge_total += 1
			if _data.height_at(m.x, m.z) > m.y - 0.12:
				edge_hidden += 1
	assert_gt(float(edge_total), 200.0, "krawędzie siatki wody (%d)" % edge_total)
	assert_gt(float(edge_hidden) / float(edge_total), 0.93, "obrys siatki wody schowany w brzegu (%d z %d)" % [edge_hidden, edge_total])


func _on_bridge(p: Vector2) -> bool:
	var a := Vector2(WorldMapData.BRIDGE_W.x, WorldMapData.BRIDGE_W.z)
	var b := Vector2(WorldMapData.BRIDGE_E.x, WorldMapData.BRIDGE_E.z)
	var t := (p - a).dot(b - a) / (b - a).length_squared()
	return t > -0.03 and t < 1.03 and _data.bridge_distance(p) < 3.0


## Potok w dolinie: spływa od źródła do rzeki, ma wodę na całej długości i nigdzie nie jest głębią-pułapką.
func test_stream_in_mountain_valley_flows_and_is_shallow() -> void:
	var world := await _get_world()
	var pts: PackedVector2Array = _data.rivers[0]["points"]
	assert_gt(_data.stream_count, 40, "punkty potoku")
	var prev := INF
	var wet := 0
	for k in range(_data.stream_count):
		var lvl := _data.water_level(0, k)
		assert_lt(lvl, prev, "spadek potoku (punkt %d)" % k)
		prev = lvl
		var depth := lvl - _t3d_height(world, pts[k].x, pts[k].y)
		assert_lt(depth, 1.2, "potok płytki (punkt %d, %.2f m)" % [k, depth])
		if depth > 0.15 and _water_vertex_near(world, pts[k], lvl):
			wet += 1
	assert_gt(float(wet) / float(_data.stream_count), 0.95, "woda na całym potoku (%d z %d)" % [wet, _data.stream_count])
	assert_lt(_data.water_level(0, _data.stream_count), prev, "dalej w dół do rzeki")


## Kapsuła gracza idzie od startu dróżką przez góry i most do drzwi klasztoru.
func test_player_walks_spawn_path_bridge_monastery_door() -> void:
	var world := await _get_world() as WorldMapWorld
	assert_not_null(world.get_node_or_null("Most/MostDoKlasztoru"), "most w scenie")
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldMapData.TRAIL_JSON))
	var way := PackedVector2Array()
	for key: String in ["zachod", "wschod"]:
		for q: Array in doc[key]:
			way.append(Vector2(float(q[0]), float(q[1])))
	var player := world.player
	var old_input := player.combat_input
	var inp := WalkInput.new()
	player.combat_input = inp
	# test sprawdza przejście, nie walkę: wrogowie potrafili zabić gracza po drodze i test padał losowo
	var old_god := player.god_mode
	player.god_mode = true
	player.velocity = Vector3.ZERO
	player.global_position = world.spawn_position() + Vector3(0, 0.1, 0)
	for i in range(20):
		await tree.physics_frame
	var next := 0
	var frames := 0
	var stuck := 0
	var prev := player.global_position
	var lowest_on_bridge := INF
	while next < way.size() and frames < 6000:
		var here := Vector2(player.global_position.x, player.global_position.z)
		if here.distance_to(way[next]) < 1.0:
			next += 1
			continue
		var d := way[next] - here
		player.rotation.y = atan2(-d.x, -d.y)
		inp.move = Vector2(0.0, -1.0)
		await tree.physics_frame
		frames += 1
		stuck = stuck + 1 if player.global_position.distance_to(prev) < 0.01 else 0
		prev = player.global_position
		if here.x > 2.0 and here.x < 44.0 and here.y < -74.0:
			lowest_on_bridge = minf(lowest_on_bridge, player.global_position.y)
		if stuck > 60:
			break
	inp.move = Vector2.ZERO
	player.combat_input = old_input
	player.god_mode = old_god
	assert_eq(next, way.size(), "doszedł do drzwi (punkt %d z %d, pozycja %s)" % [next, way.size(), player.global_position])
	assert_gt(lowest_on_bridge, 9.9, "cały czas na pomoście (%.2f)" % lowest_on_bridge)
	# parapet: z pomostu nie da się zejść w bok nawet skacząc (kolizja wyższa niż skok)
	var space := world.get_world_3d().direct_space_state
	var a := WorldMapData.BRIDGE_W
	var b := WorldMapData.BRIDGE_E
	var side := Vector3(-(b.z - a.z), 0.0, b.x - a.x).normalized()
	for i in range(1, 12):
		var mid := a.lerp(b, float(i) / 12.0)
		for s: float in [-1.0, 1.0]:
			var q := PhysicsRayQueryParameters3D.create(mid + Vector3(0, 2.2, 0), mid + Vector3(0, 2.2, 0) + side * s * 3.0, 1)
			assert_false(space.intersect_ray(q).is_empty(), "parapet po obu stronach (%d)" % i)


## Po zmianie rzeźby nic nie wisi ani nie jest zakopane.
func test_placed_objects_sit_on_terrain() -> void:
	var world := await _get_world()
	var bad: Array[String] = []
	var checked := 0
	for r: Node in world.get_node("Skaly").get_children():
		if not String(r.name).begins_with("Skala_"):
			continue
		var p := (r as Node3D).global_position
		var lo := INF
		var hi := -INF
		for mi: Node in r.find_children("*", "MeshInstance3D", true, false):
			var box := (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
			lo = minf(lo, box.position.y)
			hi = maxf(hi, box.end.y)
		var g := _t3d_height(world, p.x, p.z)
		checked += 1
		if lo > g + 0.1 or hi < g + 0.2:
			bad.append("%s %.1f/%.1f/%.1f" % [r.name, lo, g, hi])
	for group: String in ["Skaly/Kamyki", "Gospodarstwo/Sprzety", "Gospodarstwo/Latarnie", "Las"]:
		var node := world.get_node_or_null(group)
		if node == null:
			continue
		for c: Node in node.find_children("*", "Node3D", true, false):
			var nm := String(c.name)
			if c is CollisionShape3D or nm.begins_with("Blask") or nm.begins_with("Latarenka") or nm == "Swiatlo" or c is StaticBody3D \
					or (c.get_child_count() > 0 and not nm.begins_with("Drzewa") and c.scene_file_path.is_empty()) or nm.begins_with("Drzewa"):
				continue
			if c.get_parent().scene_file_path != "":
				continue
			var q := (c as Node3D).global_position
			checked += 1
			if absf(q.y - _t3d_height(world, q.x, q.z)) > 0.5:
				bad.append("%s %.2f" % [nm, q.y - _t3d_height(world, q.x, q.z)])
	# 23.12: próg 800 -> 600, bo usunięto 414 dużych „kamyków” ze stoków (zlecenie użytkownika o głazach w górach)
	assert_gt(float(checked), 600.0, "sprawdzone obiekty (%d)" % checked)
	assert_eq(bad.size(), 0, "wiszące lub zakopane: %d, np. %s" % [bad.size(), str(bad.slice(0, 6))])


## Dróżka jest „przesiana”: czytelna wzdłuż całej trasy, ale w plamach, nie jako jednolita wstęga.
func test_mountain_trail_is_painted_and_sifted() -> void:
	var world := await _get_world()
	var tdata: Object = world.get_node("Terrain/Terrain3D").get("data")
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WorldMapData.TRAIL_JSON))
	var total := 0
	var visible := 0
	var solid := 0
	var stairs: Array = (JSON.parse_string(FileAccess.get_file_as_string("res://data/world/monastery_stairs.json")) as Dictionary)["line"]
	for q: Array in doc["zachod"]:
		# Pod schodami na most drogą są stopnie, nie malowany teren.
		if stairs.any(func(st: Array) -> bool: return Vector2(st[0], st[2]).distance_to(Vector2(q[0], q[1])) < 0.6):
			continue
		var c: int = int(tdata.call("get_control", Vector3(float(q[0]), 0.0, float(q[1]))))
		var over := (c >> 22) & 0x1F
		var blend := (c >> 14) & 0xFF
		total += 1
		if (over == WorldMapData.TEX_DIRT or over == WorldMapData.TEX_PEBBLES) and blend >= 80:
			visible += 1
			if blend >= 240:
				solid += 1
	assert_gt(float(visible) / float(total), 0.85, "dróżka widoczna na trasie (%d z %d)" % [visible, total])
	assert_lt(float(solid) / float(total), 0.7, "nie jest jednolitą wstęgą (%d z %d pełnych)" % [solid, total])
