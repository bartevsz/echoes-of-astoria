extends GutTest

## world_map: wioska przy Zagrodzie (domy, płoty, mieszkańcy, bezpieczna enklawa), las z polanami i zagajnikami,
## sieć ścieżek (nakładka przylegająca do terenu, przejście kapsuły gracza od startu do celów).

const SCENE := "res://scenes/world/world_map.tscn"
const HOUSES := ["Dom_Kamienny", "Dom_Strzecha", "Chata", "Dom_Dlugi"]

var _world: WorldMapWorld = null


func _get_world() -> WorldMapWorld:
	if _world != null and is_instance_valid(_world):
		return _world
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(_world)
	for i in 8:
		await tree.physics_frame
	_world.player.god_mode = true
	_world.enemies.set_enemies_enabled(false)
	_world.wildlife.set_wildlife_enabled(false)
	return _world


func _json(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _h(w: Node3D, x: float, z: float) -> float:
	return float((w.get_node("Terrain/Terrain3D").get("data") as Object).call("get_height", Vector3(x, 0.0, z)))


func test_village_built_with_library_materials_and_collisions() -> void:
	var w := await _get_world()
	for n: String in HOUSES:
		var house := w.get_node_or_null("Wioska/Domy/" + n) as Node3D
		assert_not_null(house, "dom " + n)
		if house == null:
			continue
		assert_gt(float(house.find_children("*", "StaticBody3D", true, false).size()), 0.0, "%s: kolizja" % n)
		var textured := 0
		for mi: MeshInstance3D in house.find_children("*", "MeshInstance3D", true, false):
			for i in mi.mesh.get_surface_count():
				var m := mi.get_surface_override_material(i)
				if m != null and String(m.resource_path).begins_with(BuildingMaterials.DIR):
					textured += 1
		assert_ge(float(textured), 4.0, "%s: materiały biblioteki (%d)" % [n, textured])
		assert_eq(house.visibility_parent, NodePath(""), "domy nie są chowane")
	assert_not_null(w.get_node_or_null("Wioska/Domy/Studnia"), "studnia")
	assert_gt(float(w.get_node("Wioska/Ploty").get_child_count()), 15.0, "płoty")
	assert_gt(float(w.get_node("Wioska/Sprzety").get_child_count()), 8.0, "sprzęty")


func test_village_is_safe_enclave() -> void:
	var w := await _get_world()
	var centres: Array[Vector2] = [Vector2(-22.0, -62.0)]
	for n: Node3D in w.get_node("Wioska/Domy").get_children():
		centres.append(Vector2(n.global_position.x, n.global_position.z))
	var nearest := INF
	for g in (w.get_node("Wrogowie") as EnemySpawns).groups():
		var pts: Array[Node3D] = []
		pts.append_array(g.markers())
		pts.append_array(g.patrol_nodes())
		for m in pts:
			for c in centres:
				nearest = minf(nearest, c.distance_to(Vector2(m.global_position.x, m.global_position.z)))
	assert_ge(nearest, 18.0, "wrogowie z dala od wioski (%.1f m)" % nearest)


func test_villagers_stand_on_ground_outside_walls() -> void:
	var w := await _get_world()
	var people := w.get_node("Wioska/Ludnosc") as MonasteryResidents
	assert_eq(people.markers().size(), 5, "pięcioro mieszkańców")
	assert_eq(people.actors.size(), 5, "postacie w grze")
	var space := w.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.5
	var bad: Array = []
	for m in people.markers():
		var p := m.global_position
		if absf(p.y - _h(w, p.x, p.z)) > 0.1:
			bad.append("%s nie na gruncie" % m.name)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = cap
		q.transform = Transform3D(Basis.IDENTITY, p + Vector3(0, 1.0, 0))
		q.exclude = [w.player.get_rid()]
		if not space.intersect_shape(q, 1).is_empty():
			bad.append("%s w przeszkodzie" % m.name)
		for wp in m.waypoints():
			if absf(wp.global_position.y - p.y) > 0.2:
				bad.append("%s: spacer po nierównym" % m.name)
	assert_eq(bad.size(), 0, str(bad))


func test_forest_has_glades_groves_and_trunks() -> void:
	var w := await _get_world()
	var trees: Array[Vector2] = []
	for g: Node in w.get_node("Las").get_children():
		for c: Node in g.get_children():
			if String(g.name).begins_with("Drzewa_") or String(c.name).begins_with("Drzewo_"):
				trees.append(Vector2((c as Node3D).position.x, (c as Node3D).position.z))
	assert_eq(w.get_node("Las/Pnie").get_child_count(), trees.size(), "kolizja pod każdym drzewem")
	assert_gt(float(w.get_node("Las/Zagajniki").get_child_count()), 100.0, "zagajniki poza zieloną strefą")
	var layout := _json("res://data/world/forest_layout.json")
	for gl: Array in layout["glades"]:
		var inside := 0
		for t in trees:
			if t.distance_to(Vector2(gl[0], gl[1])) < float(gl[2]) - 0.5:
				inside += 1
		assert_eq(inside, 0, "polana %s bez drzew" % str(gl))
	var data := WorldMapData.new()
	data.load_all()
	var bad := 0
	for c: Node in w.get_node("Las/Zagajniki").get_children():
		var p := (c as Node3D).position
		# Krzewy i kamienie mogą rosnąć na skale za klasztorem (23.12), drzewa nie.
		for k: String in ["fields", "rocks", "monastery"] if String(c.name).begins_with("Drzewo_") else ["fields", "monastery"]:
			if WorldMapData.mask_at(data.masks[k], p.x, p.z):
				bad += 1
	assert_eq(bad, 0, "nowe zagajniki nie wchodzą w pola, skały ani klasztor")


func test_path_mesh_lies_on_terrain() -> void:
	var w := await _get_world()
	var mi := w.get_node_or_null("Sciezki/Siec") as MeshInstance3D
	assert_not_null(mi, "nakładka ścieżek")
	var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	assert_gt(float(verts.size()), 5000.0, "wierzchołki (%d)" % verts.size())
	var off := 0
	for v in verts:
		if absf(v.y - _h(w, v.x, v.z) - 0.035) > 0.02:
			off += 1
	assert_eq(off, 0, "ścieżki przylegają do terenu (nieaktualne po rzeźbieniu — uruchom builder)")


func test_paths_walkable_by_player_capsule() -> void:
	var w := await _get_world()
	var space := w.get_world_3d().direct_space_state
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.5
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	q.collision_mask = 1
	var terrain := w.get_node("Terrain/Terrain3D")
	q.exclude = [w.player.get_rid()]
	var layout := _json("res://data/world/paths.json")
	var names := {}
	var blocked: Array = []
	var steep: Array = []
	var deep := 0
	for path: Dictionary in layout["paths"]:
		names[path["name"]] = true
		var pts: Array = path["points"]
		for i in pts.size() - 1:
			var a := Vector2(pts[i][0], pts[i][1])
			var b := Vector2(pts[i + 1][0], pts[i + 1][1])
			var n := maxi(int(ceil(a.distance_to(b) / 0.4)), 1)
			for k in n:
				var p := a.lerp(b, float(k) / float(n))
				var y := _h(w, p.x, p.y)
				q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, y + 1.2, p.y))
				for hit in space.intersect_shape(q, 4):
					if hit["collider"] != terrain:
						blocked.append("%s %s %s" % [path["name"], p, (hit["collider"] as Node).get_path()])
						break
				var p2 := p + (b - a).normalized() * 1.2  # spadek mierzony na długości kroku, nie na jednej krawędzi siatki
				if absf(_h(w, p2.x, p2.y) - y) > 1.2:
					steep.append("%s %s" % [path["name"], p])
				if w.wildlife.water_depth(p.x, p.y) > 1.2:
					deep += 1
	for n: String in ["droga_wioska", "do_zagrody", "wiatrak", "cmentarz", "most", "nad_jezioro", "do_lasu"]:
		assert_true(names.has(n), "ścieżka " + n)
	assert_eq(blocked.size(), 0, "wolne od przeszkód: %d, np. %s" % [blocked.size(), str(blocked.slice(0, 5))])
	assert_eq(steep.size(), 0, "bez stromizn > 45 st.: %s" % str(steep.slice(0, 5)))
	assert_eq(deep, 0, "bez głębokiej wody")
	w.queue_free()
	_world = null
	await tree.process_frame
