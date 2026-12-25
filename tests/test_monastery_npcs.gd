extends GutTest

## Mieszkańcy klasztoru Ala Sol (węzeł Mieszkancy): dziewięć twarzy z assets/concepts/npc_twarze.png,
## stroje w jednej powierzchni, stanowiska bez kolizji i z dala od straży, zachowania, markery wrogów.

const SCENE := "res://scenes/world/world_map.tscn"
const GUARD_DISTANCE_M := 15.0
const MAX_TRIS := 18000

var _world: WorldMapWorld = null


func _get_world() -> WorldMapWorld:
	if _world != null and is_instance_valid(_world):
		return _world
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(_world)
	for i in 10:
		await tree.physics_frame
	await tree.process_frame
	return _world


func _residents() -> MonasteryResidents:
	return (await _get_world()).get_node("Mieszkancy") as MonasteryResidents


func test_faces_layers_triangles_and_no_white_skin() -> void:
	assert_eq(NpcAppearance.ids().size(), 9, "dziewięć postaci")
	var parsed: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(NpcAppearance.LAYERS_PATH))
	var layers: Array = parsed["layers"]
	var faces := {}
	for id: String in NpcAppearance.ids():
		faces[int(NpcAppearance.config(id)["face"])] = true
		var tone := Color(String(parsed["skin"][id]))
		assert_lt(tone.get_luminance(), 0.8, "%s: skóra nie jest biała" % id)
		for v in NpcAppearance.variant_count(id):
			var m := NpcAppearance.composed(id, v)
			assert_eq(m.size(), 2, "%s/%d: strój" % [id, v])
			if m.is_empty():
				continue
			var mesh := m[0] as ArrayMesh
			assert_eq(mesh.get_surface_count(), 1, "%s/%d: jedna powierzchnia" % [id, v])
			var arrays := mesh.surface_get_arrays(0)
			var tris := (arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
			assert_true(tris >= 3000 and tris <= MAX_TRIS, "%s/%d: %d trójkątów" % [id, v, tris])
			var used := {}
			var bright := 0
			var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
			for i in uv2.size():
				var layer := int(round(uv2[i].y))
				used[layer] = true
				if layer >= 0 and layer < layers.size() and String(layers[layer]["name"]).begins_with("M_Skin_"):
					var mean: Array = layers[layer]["mean_linear"]
					var c := colours[i].srgb_to_linear()
					var k := float(layers[layer]["boost"])
					var out := Color(c.r * float(mean[0]) * k, c.g * float(mean[1]) * k, c.b * float(mean[2]) * k)
					if out.linear_to_srgb().get_luminance() > 0.85:
						bright += 1
			assert_eq(bright, 0, "%s/%d: brak prawie białej skóry" % [id, v])
			var names := []
			for layer: int in used:
				assert_true(layer >= 0 and layer < layers.size(), "%s: warstwa %d istnieje" % [id, layer])
				names.append(String(layers[layer]["name"]))
			assert_true("M_Face_" + id in names, "%s: malowana twarz" % id)
	assert_eq(faces.size(), 9, "każdy kafel konceptu raz")
	var mat := load(NpcAppearance.OUTFIT_MATERIAL) as ShaderMaterial
	assert_true(mat.get_shader_parameter("albedo_tex") is TextureLayered)
	assert_eq((mat.get_shader_parameter("albedo_tex") as TextureLayered).get_layers(), 36)


func test_placement_every_face_on_floor_clear_and_far_from_guards() -> void:
	var world := await _get_world()
	var residents := await _residents()
	var markers := residents.markers()
	assert_true(markers.size() >= 9 and markers.size() <= 14, "%d stanowisk" % markers.size())
	var seen := {}
	var space := world.get_world_3d().direct_space_state
	var excl: Array[RID] = [world.player.get_rid()]
	var enemies: Array[Vector2] = []
	for g in (world.get_node("Wrogowie") as EnemySpawns).groups():
		for m in g.markers():
			enemies.append(Vector2(m.global_position.x, m.global_position.z))
		for p in g.patrol_nodes():
			enemies.append(Vector2(p.global_position.x, p.global_position.z))
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.5
	for m in markers:
		seen[m.villager] = true
		var points: Array[Vector3] = [m.global_position]
		var wps := m.waypoints()
		for i in wps.size():
			var a := wps[i].global_position
			var b := wps[(i + 1) % wps.size()].global_position
			for k in 30:
				points.append(a.lerp(b, k / 29.0))
		var nearest := INF
		var blocked := 0
		var floating := 0
		for p in points:
			for e in enemies:
				nearest = minf(nearest, e.distance_to(Vector2(p.x, p.z)))
			var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(p + Vector3(0, 0.4, 0),
					p + Vector3(0, -0.4, 0), 1, excl))
			if hit.is_empty() or absf((hit["position"] as Vector3).y - p.y) > 0.1:
				floating += 1
			if m.seat.is_empty():
				var q := PhysicsShapeQueryParameters3D.new()
				q.shape = cap
				q.transform = Transform3D(Basis.IDENTITY, p + Vector3(0, 0.95, 0))
				q.exclude = excl
				if not space.intersect_shape(q, 1).is_empty():
					blocked += 1
		assert_ge(nearest, GUARD_DISTANCE_M, "%s: %.1f m od wrogów" % [m.name, nearest])
		assert_eq(floating, 0, "%s: stoi na podłożu" % m.name)
		assert_eq(blocked, 0, "%s: nie w ścianie ani meblu" % m.name)
	assert_eq(seen.size(), 9, "każda twarz co najmniej raz")


func test_behaviours_run_and_residents_do_not_interfere() -> void:
	var world := await _get_world()
	var residents := await _residents()
	var cam := Node3D.new()
	tree.root.add_child(cam)
	cam.global_position = (world.get_node("KlasztorAlaSol") as Node3D).global_position + Vector3(0, 3, 0)
	residents.tracked_camera = cam
	var start := {}
	for a in residents.actors:
		start[a] = a.global_position
	var moved := {}
	for i in 450:
		residents._process(1.0 / 30.0)  # 15 s gry niezależnie od tempa klatek headless
		for a in residents.actors:
			moved[a] = maxf(float(moved.get(a, 0.0)), a.global_position.distance_to(start[a]))
		if i % 15 == 0:
			await tree.process_frame
	var kinds := {}
	for m in residents.markers():
		var a := residents.actor_of(String(m.name))
		assert_not_null(a, "%s: postać" % m.name)
		if a == null:
			continue
		kinds[a.behavior] = true
		assert_eq(a.behavior, m.behavior, "%s: zachowanie z markera" % m.name)
		for clip in m.clips:
			assert_true(a.anim.has_animation(clip), "%s: klip %s" % [m.name, clip])
		assert_not_null(a.find_child(NpcAppearance.BODY_NODE, true, false), "%s: strój" % m.name)
		assert_true(a.anim.is_playing() or a.anim.current_animation_position > 0.0, "%s: animacja" % m.name)
		assert_false(a.is_in_group("player") or a.is_in_group("enemies"), "%s: nie jest celem wrogów" % m.name)
		assert_eq(a.find_children("*", "CollisionObject3D", true, false).size(), 0, "%s: nie blokuje drogi" % m.name)
		if m.behavior == NpcActor.Behavior.SIT:
			assert_true(String(a.anim.current_animation).begins_with("Sitting"), "%s: siedzi" % m.name)
		if m.behavior == NpcActor.Behavior.WANDER:
			assert_gt(float(moved[a]), 1.0, "%s: chodzi" % m.name)
			assert_almost_eq(a.global_position.y, m.global_position.y, 0.01, "%s: po posadzce" % m.name)
	assert_ge(float(kinds.size()), 4.0, "różne zachowania")
	var taken := 0
	for s in SeatPoint.collect(tree):
		if s.has_meta(SeatPoint.OCCUPIED_META):
			taken += 1
	assert_eq(taken, 2, "zajęte ławy")
	for s in SeatPoint.collect(tree):
		if s.has_meta(SeatPoint.OCCUPIED_META):
			var sitter := residents.actor_of(String(s.get_meta(SeatPoint.OCCUPIED_META)))
			assert_lt(sitter.global_position.distance_to(SeatPoint.floor_position(s)), 0.02, "%s siedzi na swojej ławie" % s.name)
	cam.global_position += Vector3(residents.active_distance + 80.0, 0, 0)
	await tree.process_frame
	await tree.process_frame
	for a in residents.actors:
		assert_false(a.visible, "%s: ukryty z daleka" % a.name)


func test_enemy_markers_and_world_subtrees_intact() -> void:
	var world := await _get_world()
	var count := 0
	for g in (world.get_node("Wrogowie") as EnemySpawns).groups():
		count += g.markers().size()
	assert_eq(count, 44, "44 markery wrogów (B141)")
	for node in ["Terrain", "Rivers", "Las", "Pola", "Skaly", "Rekwizyty", "WorldBoundary", "Gospodarstwo",
			"KlasztorAlaSol", "Most", "Player"]:
		assert_not_null(world.get_node_or_null(node), "węzeł %s" % node)
