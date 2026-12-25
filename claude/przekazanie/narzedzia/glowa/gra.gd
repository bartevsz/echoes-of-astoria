extends SceneTree
# Głowa wężoluda oczami gracza (1,56 m, FOV 78): dzień na moście i loch zamku. OUT
func _initialize() -> void:
	_run()

func _shot(path: String) -> void:
	for i in 24: await process_frame
	root.get_texture().get_image().save_png(path)

func _run() -> void:
	await process_frame
	root.size = Vector2i(1280, 720)
	var out := OS.get_environment("OUT")
	DirAccess.make_dir_recursive_absolute(out)
	var w: Node = (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for i in 30: await process_frame
	w.player.god_mode = true
	w.enemies.set_enemies_enabled(false)
	w.get_node("BasicHUD").visible = false
	w.player.visible = false
	w.player.set_physics_process(false)
	for n in root.find_children("*", "Label", true, false): n.visible = false
	var cam := Camera3D.new()
	cam.far = 1200
	cam.fov = 78
	w.add_child(cam)
	cam.current = true
	var sun: Array = w.find_children("*", "DirectionalLight3D", true, false)
	var z: Vector3 = sun[0].global_basis.z
	var day_dir := Vector3(z.x, 0, z.z).normalized().rotated(Vector3.UP, 0.5)
	var bridge := Vector3(49.65329, 2.288208, -71.04672)
	bridge.y = w.enemies.ground_height(bridge.x, bridge.z)
	var castle := w.get_node("Zamek") as Node3D
	var places := [["dzien", bridge, day_dir], ["loch", castle.global_transform * Vector3(3.6, -4.0, 12.5), (castle.global_basis * Vector3(-1, 0, 0)).normalized()]]
	for place: Array in places:
		var tag: String = place[0]
		var at: Vector3 = place[1]
		var dir: Vector3 = place[2]
		var yaw := atan2(-dir.x, -dir.z)
		var m: Node3D = load("res://scripts/ai/arena_monster.gd").spawn(w, &"wezoludz", at, yaw, 9, 3)
		m.set_physics_process(false)
		for d: float in [2.0, 4.0, 8.0]:
			var pos := at + dir * d
			w.player.global_position = pos
			cam.global_position = pos + Vector3(0, 1.56, 0)
			cam.look_at(at + Vector3(0, 1.75 if d < 3.0 else 1.4, 0))
			for i in 120: await process_frame
			var rows := [["idle", 0.5, 0]]
			if d < 3.0:
				rows = [["idle", 0.5, 0], ["idle", 0.5, 35], ["idle", 0.5, 90], ["alert", 0.8, 15], ["bite", 1.1, 20], ["claws", 0.95, 10]]
			for row: Array in rows:
				m.rotation.y = yaw + deg_to_rad(row[2])
				m.state = 2
				m._play(StringName(row[0]), 0.0)
				m.anim.seek(row[1], true)
				m._ground_ready = false
				m._animate(0.0)
				await _shot("%s/%s_%dm_%s_%d.png" % [out, tag, int(d), row[0], row[2]])
		# śmierć jak w grze: ragdoll, oglądana z 2,5 m
		m.rotation.y = yaw
		m.state = 0
		m.set_physics_process(true)
		m.take_hit(1.0e9, 1, false, -dir.rotated(Vector3.UP, 0.6))
		for i in 240: await physics_frame
		var head: Vector3 = m.marker_position(&"Marker_Eyes", at)
		cam.global_position = head + dir * 1.6 + Vector3(0, 1.4, 0)
		cam.look_at(head)
		await _shot("%s/%s_smierc.png" % [out, tag])
		m.queue_free()
		await process_frame
	quit()
