extends SceneTree
# Głowa wężoluda oczami gracza (1,56 m, FOV 78): dzień na moście i loch zamku. OUT
func _initialize() -> void:
	_run()

func _shot(path: String) -> void:
	for i in 24: await process_frame
	root.get_texture().get_image().save_png(path)

func _run() -> void:
	await process_frame
	root.size = Vector2i(1920, 1080)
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
	var files := {"1przed": "/home/bartevsz/echoes-archiwum-2026-12-25/wezoludz_glowa/przed/wezoludz.glb",
		"2obecna": "/home/bartevsz/echoes-archiwum-2026-12-25/wezoludz_glowa/z_nowym_kapturem/wezoludz.glb",
		"3nowa": "%s/waz2/out/wezoludz.glb" % OS.get_environment("S")}
	var yaw := atan2(-day_dir.x, -day_dir.z)
	for key: String in files:
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		assert(doc.append_from_file(files[key], st) == OK)
		var m: Node3D = doc.generate_scene(st)
		w.add_child(m)
		m.global_position = bridge
		var anim: AnimationPlayer = m.find_children("*", "AnimationPlayer", true, false)[0]
		anim.play("idle")
		anim.pause()
		anim.seek(0.5, true)
		for d: float in [2.0, 6.0]:
			var pos := bridge + day_dir * d
			w.player.global_position = pos
			cam.global_position = pos + Vector3(0, 1.56, 0)
			cam.look_at(bridge + Vector3(0, 1.95, 0))
			for i in 90: await process_frame
			for a: int in [0, 35, 90, 180]:
				m.rotation.y = yaw + deg_to_rad(a)
				await _shot("%s/%s_%dm_%03d.png" % [out, key, int(d), a])
		m.queue_free()
		await process_frame
	quit()
