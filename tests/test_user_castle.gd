extends GutTest

## Zamek użytkownika w Z-01 (Untitled.glb → refine_user_castle.py → castle_user.glb, 22–23.12).

const SCENE := "res://assets/models/structures/castle_user.glb"


func test_model_has_parts_materials_and_markers() -> void:
	var packed := load(SCENE) as PackedScene
	assert_not_null(packed, "castle_user.glb wczytany")
	if packed == null:
		return
	var c := packed.instantiate() as Node3D
	tree.root.add_child(c)
	for part: String in ["Walls", "Keep", "Merlons", "GateArch", "GateDoors", "Gallery", "KeepCrown", "Details"]:
		assert_not_null(c.find_child(part, true, false), "część %s" % part)
	var mats := {}
	var shapes := 0
	var stack: Array[Node] = [c]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
			var mesh := (n as MeshInstance3D).mesh
			for i in range(mesh.get_surface_count()):
				var m := mesh.surface_get_material(i)
				if m != null:
					mats[m.resource_name] = true
		if n is CollisionShape3D:
			shapes += 1
	for key: String in ["castle_stone", "cobblestone", "hamlet_timber", "dark_timber_beam", "forged_iron", "warm_window", "roof_slate"]:
		assert_true(mats.has(key), "materiał %s" % key)
	assert_ge(shapes, 6, "kolizje z modelu (mury, donżon, blanki, brama, wrota, galeria, fundament)")
	assert_not_null(c.get_node_or_null("MARK_gate"), "znacznik bramy")
	var lights := 0
	for ch in c.get_children():
		if String(ch.name).begins_with("LIGHT_"):
			lights += 1
	assert_ge(lights, 4, "punkty świateł")
	c.queue_free()


func test_z01_in_world_walkable_gate_gallery_and_lights() -> void:
	var terrain := TerraIncognitaTerrain.new()
	terrain.set("mesh_step", 8)
	tree.root.add_child(terrain)
	await tree.physics_frame
	await tree.physics_frame
	var m := terrain.dressing.locations_root.get_node("Z-01") as Node3D
	var castle := m.get_node_or_null("Castle") as Node3D
	assert_not_null(castle, "Z-01 ma zamek użytkownika")
	if castle == null:
		terrain.queue_free()
		return
	var z02 := terrain.dressing.locations_root.get_node("Z-02")
	assert_null(z02.get_node_or_null("Castle"), "Z-02 zostaje przy zastępniku")
	var lights := 0
	for ch in m.get_children():
		if String(ch.name).begins_with("Light_"):
			lights += 1
	assert_ge(lights, 4, "światła zamku")
	var space := castle.get_world_3d().direct_space_state
	var xf := castle.global_transform
	# dziedziniec (Blender x=6, y=7 → Godot x=6, z=-7) i podłoga przy bramie
	var court := space.intersect_ray(PhysicsRayQueryParameters3D.create(xf * Vector3(6, 20, -7), xf * Vector3(6, -10, -7)))
	assert_false(court.is_empty(), "dziedziniec ma podłogę")
	if not court.is_empty():
		assert_almost_eq(court.position.y - m.global_position.y, 0.1, 0.6, "dziedziniec na wysokości gruntu")
	# przejazd bramy na wysokości 1,2 m: wolny do środka dziedzińca
	var gate := space.intersect_ray(PhysicsRayQueryParameters3D.create(xf * Vector3(26, 1.2, -0.2), xf * Vector3(8, 1.2, -0.2)))
	assert_true(gate.is_empty(), "brama przejezdna")
	# korona nad bramą (most na murze) ~7 m
	var arch := space.intersect_ray(PhysicsRayQueryParameters3D.create(xf * Vector3(14, 20, -0.2), xf * Vector3(14, 2, -0.2)))
	assert_false(arch.is_empty(), "łuk bramy łączy chodnik na murach")
	# kapsuła gracza wchodzi po schodach na galerię
	var body := CharacterBody3D.new()
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.36
	cap.height = 1.76
	cs.shape = cap
	cs.position.y = 0.88
	body.add_child(cs)
	terrain.add_child(body)
	var foot := castle.get_node_or_null("LIGHT_torch_stair")
	assert_null(foot, "węzły LIGHT_ zamienione na światła")
	var path: Array[Vector3] = []
	for k in range(20):
		var mk := castle.get_node_or_null("MARK_path_%02d" % k) as Node3D
		if mk != null:
			path.append(mk.global_position)
	assert_ge(path.size(), 5, "trasa schodów w modelu")
	if path.size() < 5:
		terrain.queue_free()
		return
	body.global_position = path[0] + Vector3(0, 0.15, 0)
	var start_y := body.global_position.y
	var max_y := start_y
	var wp := 1
	for i in range(900):
		if wp >= path.size():
			break
		var to := path[wp] - body.global_position
		to.y = 0.0
		if to.length() < 0.6:
			wp += 1
			continue
		var dir := to.normalized()
		body.velocity = Vector3(dir.x * 3.5, body.velocity.y - 9.8 / 60.0, dir.z * 3.5)
		body.move_and_slide()
		if body.is_on_floor():
			body.velocity.y = 0.0
		max_y = maxf(max_y, body.global_position.y)
	assert_gt(max_y - start_y, 4.5, "kapsuła weszła po schodach na podest (%.2f m, punkt %d/%d)" % [max_y - start_y, wp, path.size()])
	terrain.queue_free()
	await tree.process_frame
