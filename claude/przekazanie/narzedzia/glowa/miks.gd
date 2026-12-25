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
	var S := OS.get_environment("S")
	var files := {"jego": "/home/bartevsz/echoes-archiwum-2026-12-25/wezoludz_glowa/przed/wezoludz.glb",
		"m65": S + "/glowa/mix/m65/wezoludz.glb", "m50": S + "/glowa/mix/m50/wezoludz.glb",
		"m35": S + "/glowa/mix/m35/wezoludz.glb", "nowa": S + "/glowa/mix/m0.glb"}
	var yaw := atan2(-day_dir.x, -day_dir.z)
	var pos := bridge + day_dir * 2.0
	w.player.global_position = pos
	cam.global_position = pos + Vector3(0, 1.56, 0)
	cam.look_at(bridge + Vector3(0, 1.95, 0))
	# ta sama kamera gracza, tylko w większej rozdzielczości, żeby głowa miała dość pikseli
	var vp := SubViewport.new()
	vp.size = Vector2i(3200, 1800)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_4X
	vp.world_3d = root.find_world_3d()
	root.add_child(vp)
	var big := Camera3D.new()
	big.far = cam.far
	big.fov = cam.fov
	vp.add_child(big)
	big.global_transform = cam.global_transform
	big.current = true
	for i in 180: await process_frame
	for key: String in files:
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		assert(doc.append_from_file(files[key], st) == OK)
		var m: Node3D = doc.generate_scene(st)
		w.add_child(m)
		m.global_position = bridge
		var anim: AnimationPlayer = m.find_children("*", "AnimationPlayer", true, false)[0]
		for shot: Array in [["przod", "idle", 0.5, 0], ["skos", "idle", 0.5, 35], ["bok", "idle", 0.5, 90], ["paszcza", "bite", 1.1, 20]]:
			anim.play(shot[1])
			anim.pause()
			anim.seek(shot[2], true)
			m.rotation.y = yaw + deg_to_rad(shot[3])
			for i in 30: await process_frame
			# kadr wokół głowy (w paszczy i z boku głowa zmienia miejsce)
			var sk: Skeleton3D = m.find_children("*", "Skeleton3D", true, false)[0]
			var at: Vector3 = sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Head")).origin
			var c := big.unproject_position(at + Vector3(0, 0.15, 0))
			for i in 24: await process_frame
			vp.get_texture().get_image().save_png("%s/%s_%s.png" % [out, key, shot[0]])
			var f := FileAccess.open("%s/%s_%s.txt" % [out, key, shot[0]], FileAccess.WRITE)
			f.store_string("%d %d" % [int(c.x), int(c.y)])
		m.queue_free()
		await process_frame
	quit()
