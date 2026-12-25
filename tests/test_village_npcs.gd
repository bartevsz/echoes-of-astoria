extends GutTest

## Mieszkańcy osad: NPC na każdym placu M-xx i w wioskach z karty, na gruncie, bez czarów i tańca,
## a animowane są tylko osady blisko gracza.

func test_villagers_in_every_town_on_ground_and_culled_by_distance() -> void:
	var terrain := TerraIncognitaTerrain.new()
	terrain.use_terrain3d = false
	terrain.spawn_dressing = false
	terrain.build_collision = false
	tree.root.add_child(terrain)
	var v := VillageNpcs.new()
	tree.root.add_child(v)
	v.build(terrain)
	var towns := 0
	for loc: Dictionary in terrain.data.locations:
		if String(loc["type"]) == "town":
			towns += 1
	var villages := 0
	for poi: Dictionary in terrain.data.poi_list:
		if String(poi["type"]) == "village":
			villages += 1
	assert_eq(v.settlements.size(), towns + villages, "osada na każde M-xx i wioskę z karty")
	assert_gt(float(v.actors.size()), float(towns * 5), "mieszkańcy w osadach")
	for a in v.actors:
		var gp := a.global_position
		assert_true(gp.y >= terrain.get_height_at(gp.x, gp.z) - 0.01, "stopy nie wchodzą w grunt")
		assert_lt(gp.y - terrain.get_height_at(gp.x, gp.z), 0.6, "NPC nie wisi w powietrzu")
		assert_eq(int(a.behavior_weights[NpcActor.Behavior.SPELL]), 0, "bez czarów")
	# Kamera przy pierwszej osadzie: tylko pobliskie osady aktywne.
	var cam := Node3D.new()
	tree.root.add_child(cam)
	cam.global_position = v.settlements[0].global_position + Vector3(5, 2, 5)
	v.tracked_camera = cam
	await tree.process_frame
	await tree.process_frame
	assert_true(v.is_settlement_active(v.settlements[0]), "osada przy graczu aktywna")
	var far_inactive := 0
	for node in v.settlements:
		if node.global_position.distance_to(cam.global_position) > v.active_distance + 10.0 and not v.is_settlement_active(node):
			far_inactive += 1
	assert_gt(float(far_inactive), 3.0, "dalekie osady uśpione")
	cam.queue_free()
	v.queue_free()
	terrain.queue_free()
	await tree.process_frame
