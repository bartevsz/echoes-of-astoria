extends GutTest

## Nowi mieszkańcy (węzeł NowiMieszkancy, scripts/world/folk_residents.gd) w miejscach z
## data/npc_folk_placement.json: komplet z podpisami, stopy na ziemi, wyłączanie z daleka i bezpieczeństwo
## wobec wrogów i wilków. Gdy węzła nie ma jeszcze w world_map.tscn, test buduje go z pliku miejsc.

const PLACEMENT := "res://data/npc_folk_placement.json"
const MIN_ENEMY_M: float = 15.0


func _build(world: Node3D) -> FolkResidents:
	var found := world.get_node_or_null("NowiMieszkancy") as FolkResidents
	if found != null:
		return found
	var res := FolkResidents.new()
	res.name = "NowiMieszkancy"
	res.active_distance = 70.0
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PLACEMENT))
	for m: Dictionary in data["markers"]:
		var marker := NpcMarker.new()
		marker.name = "NPC_%s" % m["villager"]
		marker.villager = m["villager"]
		marker.variant = int(m["variant"])
		marker.clips = PackedStringArray(m["clips"])
		var p: Array = m["position"]
		marker.position = Vector3(p[0], p[1], p[2])
		marker.rotation.y = deg_to_rad(float(m["yaw_deg"]))
		res.add_child(marker)
	world.add_child(res)
	return res


func test_eighteen_residents_grounded_culled_and_away_from_enemies() -> void:
	var world := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(world)
	for i in 30:
		await tree.physics_frame
	world.enemies.set_enemies_enabled(false)
	var res := _build(world)
	for i in 5:
		await tree.physics_frame
	assert_eq(res.actors.size(), 18, "18 aktorów")
	assert_eq(res.name_tags.size(), 18, "18 podpisów")

	var space := world.get_world_3d().direct_space_state
	for a in res.actors:
		var at := a.global_position
		var q := PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.6, 0), at + Vector3(0, -2.0, 0))
		q.exclude = [world.player.get_rid()]
		var hit := space.intersect_ray(q)
		assert_true(not hit.is_empty() and absf((hit["position"] as Vector3).y - at.y) < 0.06, "%s: stopy na ziemi" % a.name)
		# Wrogowie celują tylko w gracza, zwierzęta w gracza i zwierzęta: postać nie może być żadnym z nich.
		assert_false(a.is_in_group(&"player") or a.is_in_group(&"enemies"), "%s: poza grupami celów" % a.name)
		assert_eq(a.find_children("*", "CollisionObject3D", true, false).size(), 0, "%s: bez kolizji i trafień" % a.name)

	var posts: Array[Vector3] = []
	for g in (world.get_node("Wrogowie") as EnemySpawns).groups():
		for m in g.markers():
			posts.append(m.global_position)
		for p in g.patrol_nodes():
			posts.append(p.global_position)
	var wolf_spots := world.get_node_or_null("SynGarbatej/Wilki_stanowiska")
	if wolf_spots != null:
		for n in wolf_spots.get_children():
			posts.append((n as Node3D).global_position)
	for a in res.actors:
		var nearest := INF
		for p in posts:
			nearest = minf(nearest, Vector2(a.global_position.x - p.x, a.global_position.z - p.z).length())
		assert_ge(nearest, MIN_ENEMY_M, "%s: %.1f m od posterunku, patrolu lub stanowiska wilków" % [a.name, nearest])

	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	res.tracked_camera = cam
	cam.global_position = res.actors[0].global_position + Vector3(400, 2, 0)
	for i in 3:
		await tree.process_frame
	var off := 0
	for a in res.actors:
		off += int(not a.visible and not a.anim.active)
	assert_eq(off, 18, "z daleka ukryte i bez animacji")
	var tags := 0
	for t in res.name_tags:
		tags += int(t.visible)
	assert_eq(tags, 0, "z daleka bez podpisów")
	cam.global_position = res.actors[0].global_position + Vector3(3, 1.6, 3)
	for i in 3:
		await tree.process_frame
	assert_true(res.actors[0].visible and res.actors[0].anim.active, "z bliska widoczny i animowany")
	world.queue_free()
	await tree.process_frame
