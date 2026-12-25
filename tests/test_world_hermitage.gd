extends GutTest

## Pustelnia mnichów pod mostem, schody na most, zawał w wąwozie przy północnej krawędzi i szczelność granicy mapy.

const SCENE := "res://scenes/world/world_map.tscn"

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


func _h(w: WorldMapWorld, x: float, z: float) -> float:
	return float((w.terrain3d.get("data") as Object).call("get_height", Vector3(x, 0.0, z)))


## Pcha gracza prosto w danym kierunku (kroki ruchu z kolizją, bez wejścia z klawiatury); zwraca pozycję końcową.
func _push(w: WorldMapWorld, from: Vector3, dir: Vector3, steps: int) -> Vector3:
	var p := w.player
	p.global_position = from
	await tree.physics_frame
	var fall := 0.0
	for i in steps:
		fall = 0.0 if p.is_on_floor() else fall - 0.33
		p.velocity = dir * 5.0 + Vector3(0.0, fall, 0.0)
		p.move_and_slide()
		if i % 6 == 0:
			await tree.physics_frame
	return p.global_position


func test_cells_stand_on_ground_with_materials_collision_and_monks() -> void:
	var w := await _get_world()
	var place := w.get_node_or_null("Miejsca/Pustelnia")
	assert_not_null(place, "pustelnia")
	var cells: Array[Node3D] = []
	for n: Node3D in place.get_children():
		if String(n.name).begins_with("cell_"):
			cells.append(n)
	assert_eq(cells.size(), 4, "cztery cele")
	for c in cells:
		assert_false(c.find_children("*", "StaticBody3D", true, false).is_empty(), "%s: kolizja" % c.name)
		var front := c.global_position + c.global_basis.z * 2.7
		var step := c.global_position.y - _h(w, front.x, front.z)
		assert_true(step > -0.25 and step < 0.35, "%s: próg przy gruncie (%.2f)" % [c.name, step])
		var textured := 0
		for mi: MeshInstance3D in c.find_children("*", "MeshInstance3D", true, false):
			for i in mi.mesh.get_surface_count():
				var m := mi.get_surface_override_material(i)
				if m != null and String(m.resource_path).begins_with(BuildingMaterials.DIR):
					textured += 1
		assert_ge(float(textured), 4.0, "%s: materiały biblioteki" % c.name)
	var monks := place.get_node("Mnisi") as MonasteryResidents
	assert_eq(monks.actors.size(), 3, "trzech mieszkańców")
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.5
	for m in monks.markers():
		var p := m.global_position
		assert_lt(absf(p.y - _h(w, p.x, p.z)), 0.1, "%s na gruncie" % m.name)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = cap
		q.transform = Transform3D(Basis.IDENTITY, p + Vector3(0, 1.0, 0))
		q.exclude = [w.player.get_rid()]
		assert_true(w.get_world_3d().direct_space_state.intersect_shape(q, 1).is_empty(), "%s nie stoi w przeszkodzie" % m.name)
	var nearest := INF
	for g in (w.get_node("Wrogowie") as EnemySpawns).groups():
		var pts: Array[Node3D] = []
		pts.append_array(g.markers())
		pts.append_array(g.patrol_nodes())
		for m in pts:
			nearest = minf(nearest, Vector2(m.global_position.x - 1.2, m.global_position.z + 64.9).length())
	assert_ge(nearest, 25.0, "wrogowie z dala od pustelni (%.1f m)" % nearest)


func test_stairs_walkable_up_and_down() -> void:
	var w := await _get_world()
	assert_not_null(w.get_node_or_null("Miejsca/PodejscieDoMostu/Schody"), "schody")
	var line: Array = (JSON.parse_string(FileAccess.get_file_as_string("res://data/world/monastery_stairs.json")) as Dictionary)["line"]
	var bad := 0
	for q: Array in line:
		if float(q[1]) < _h(w, q[0], q[2]) - 0.01:
			bad += 1
	assert_eq(bad, 0, "stopnie nie wchodzą pod teren (po rzeźbieniu policzyć schody od nowa)")
	var p := w.player
	p.set_physics_process(false)
	for up: bool in [true, false]:
		var way: Array = line.duplicate()
		if not up:
			way.reverse()
		p.global_position = Vector3(way[0][0], float(way[0][1]) + 0.15, way[0][2])
		await tree.physics_frame
		var next := 0
		var fall := 0.0
		var off := 0.0
		for i in 900:
			var here := Vector2(p.global_position.x, p.global_position.z)
			while next < way.size() and here.distance_to(Vector2(way[next][0], way[next][2])) < 0.5:
				off = maxf(off, absf(p.global_position.y - float(way[next][1])))
				next += 1
			if next >= way.size():
				break
			var d := (Vector2(way[next][0], way[next][2]) - here).normalized() * 4.0
			fall = 0.0 if p.is_on_floor() else fall - 0.33
			p.velocity = Vector3(d.x, fall, d.y)
			p.move_and_slide()
			if i % 6 == 0:
				await tree.physics_frame
		assert_eq(next, way.size(), "%s: cały bieg schodów (%s)" % ["w górę" if up else "w dół", p.global_position])
		assert_lt(off, 0.6, "stopy przy stopniach (%.2f)" % off)
	p.set_physics_process(true)


func test_map_edge_is_sealed_and_fall_returns_player() -> void:
	var w := await _get_world()
	var p := w.player
	p.set_physics_process(false)
	w.set_physics_process(false)  # najpierw same ściany, bez zabezpieczenia
	var starts: Array = []
	for x in range(-96, 97, 8):
		starts.append([Vector2(x, -96), Vector3(0, 0, -1)])
		starts.append([Vector2(x, 96), Vector3(0, 0, 1)])
		starts.append([Vector2(-96, x), Vector3(-1, 0, 0)])
		starts.append([Vector2(96, x), Vector3(1, 0, 0)])
	for x in range(33, 55):
		starts.append([Vector2(x, -96.5), Vector3(0, 0, -1)])
	starts.append([Vector2(46, -97), Vector3(0, 0, -1)])  # tu gracz wypadał pod mapę
	var out: Array = []
	for s: Array in starts:
		var at: Vector2 = s[0]
		# Start na tym, co leży najwyżej (skały zawału stoją nad gruntem).
		var ray := PhysicsRayQueryParameters3D.create(Vector3(at.x, 45.0, at.y), Vector3(at.x, -20.0, at.y), 1)
		ray.exclude = [p.get_rid()]
		var hit := w.get_world_3d().direct_space_state.intersect_ray(ray)
		var y := float((hit["position"] as Vector3).y) if not hit.is_empty() else _h(w, at.x, at.y)
		var q := await _push(w, Vector3(at.x, y + 0.2, at.y), s[1], 70)
		var g := _h(w, clampf(q.x, -99.9, 99.9), clampf(q.z, -99.9, 99.9))
		if maxf(absf(q.x), absf(q.z)) > 99.6 or q.y < g - 0.4:
			out.append("%s -> %s (grunt %.1f)" % [at, q, g])
	assert_eq(out.size(), 0, "nikt nie wychodzi za mapę ani pod grunt: %s" % str(out.slice(0, 4)))
	# Zabezpieczenie: gracz pod terenem wraca na ostatnie pewne miejsce.
	w.set_physics_process(true)
	p.set_physics_process(true)
	w.place_player_at_spawn()
	for i in 60:
		await tree.physics_frame
	var safe := p.global_position
	p.global_position = Vector3(46.6, -20.0, -98.0)
	for i in 4:
		await tree.physics_frame
	assert_lt(p.global_position.distance_to(safe), 1.0, "powrót na bezpieczne miejsce (%s)" % p.global_position)


func test_view_past_the_edge_has_no_gap() -> void:
	var w := await _get_world()
	var rim := w.get_node_or_null("Okolica/Krawedz") as MeshInstance3D
	assert_not_null(rim, "pas łączący teren z okolicą")
	assert_null(rim.mesh.surface_get_arrays(0)[Mesh.ARRAY_BONES])
	var bad := 0
	var verts: PackedVector3Array = rim.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var edge := 0
	for v in verts:
		if maxf(absf(v.x), absf(v.z)) < 99.9:
			edge += 1
			if v.y > _h(w, clampf(v.x, -99.9, 99.9), clampf(v.z, -99.9, 99.9)) + 0.25:
				bad += 1
	assert_gt(float(edge), 700.0, "pas zaczyna się na całym obwodzie (%d)" % edge)
	assert_eq(bad, 0, "i nie wystaje nad teren")
	w.queue_free()
	_world = null
	await tree.process_frame
