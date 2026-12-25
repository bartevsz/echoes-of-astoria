extends SceneTree
# Koszt GPU futra: 3D w 2560x1440, mediana z 90 klatek; konfiguracje na przemian, dwa przebiegi.
var w: Node
var cam: Camera3D
var wolves: Array = []

func spawn(n: int, dist: float, c: Vector3, sd: Vector3) -> void:
	var side := Vector3(-sd.z, 0, sd.x)
	for k in n:
		var a := WildlifeActor.new()
		w.add_child(a)
		a.setup_species(&"black_wolf", 3 + k)
		var p := c + side * ((k % 3) - (1 if n > 1 else 0)) * 1.3 - sd * float(k / 3) * 1.3
		p.y = w.enemies.ground_height(p.x, p.z)
		a.global_position = p
		a.rotation.y = atan2(-side.x, -side.z)
		a.set_physics_process(false)
		wolves.append(a)
	var from := c + sd * dist
	from.y = w.enemies.ground_height(from.x, from.z) + 1.56
	cam.global_position = from
	w.player.global_position = from - Vector3(0, 1.56, 0)
	cam.look_at(c + Vector3(0, 0.6, 0))

func measure() -> Vector2:
	for i in 40: await process_frame
	var gpu: Array[float] = []
	var cpu: Array[float] = []
	var rid := root.get_viewport_rid()
	for i in 90:
		await process_frame
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
	gpu.sort(); cpu.sort()
	return Vector2(gpu[45], cpu[45])

func _initialize() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	w = (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for i in 30: await process_frame
	w.player.god_mode = true; w.enemies.set_enemies_enabled(false); w.get_node("BasicHUD").visible = false; w.player.visible = false; w.player.set_physics_process(false)
	for n in w.find_children("*", "Node", true, false):
		if n is WildlifeDirector:
			n.process_mode = Node.PROCESS_MODE_DISABLED; n.set("visible", false)
	cam = Camera3D.new(); cam.far = 1500; cam.fov = 78; w.add_child(cam); cam.current = true
	root.scaling_3d_scale = 1.6
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	var sd := Vector3(0.53, 0, 0.848)
	var c := Vector3(-8, 0, -30)
	print("rozmiar 3D ", root.size * 1.6)
	for scene: Array in [["1 wilk 3 m", 1, 3.0], ["3 wilki 3 m", 3, 3.0], ["6 wilkow 4 m", 6, 4.0], ["wataha 5 z 15 m", 5, 15.0]]:
		var res := {"off": [], "medium": [], "high": []}
		var prims := {}
		for pass_i in 2:
			for q: String in ["off", "medium", "high"]:
				FurCoat.quality_override = q
				spawn(scene[1], scene[2], c, sd)
				res[q].append(await measure())
				prims[q] = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
				for a in wolves: a.queue_free()
				wolves.clear()
				await process_frame
		for q: String in res:
			var g: float = (res[q][0].x + res[q][1].x) * 0.5
			var off: float = (res["off"][0].x + res["off"][1].x) * 0.5
			print(scene[0], " | ", q, " | gpu %.2f ms (+%.2f) [%.2f %.2f] | cpu %.2f | prim %d" % [g, g - off, res[q][0].x, res[q][1].x, (res[q][0].y + res[q][1].y) * 0.5, prims[q]])
	quit()
