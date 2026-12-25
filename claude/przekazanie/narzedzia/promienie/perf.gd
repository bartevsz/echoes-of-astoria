extends SceneTree
# pomiar GPU; SHOTS = JSON [{n, sp:"c"|"w", eye:[..], at:[..]}]; "c" = układ planu zamku (x, y, z podłogi+oko), "w" = świat (y nad gruntem).
# OUT = katalog; FX=0 wyłącza moduł LightShafts.
var w: WorldMapWorld
var cam: Camera3D

func conv(s: Dictionary, v: Array) -> Vector3:
	if s["sp"] == "c":
		return w.castle.castle().global_transform * Vector3(v[0], v[2], -v[1])
	return Vector3(v[0], v[1] + w.enemies.ground_height(v[0], v[2]), v[2])

func _initialize() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	w = (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	root.add_child(w)
	for i in 40: await process_frame
	w.player.god_mode = true; w.enemies.set_enemies_enabled(false); w.get_node("BasicHUD").visible = false; w.player.visible = false; w.player.set_physics_process(false)
	for n in root.find_children("*", "Label", true, false): n.visible = false
	for n in root.find_children("*", "Label3D", true, false): n.visible = false
	cam = Camera3D.new(); cam.far = 1500; cam.fov = 78; w.add_child(cam); cam.current = true
	print("zamek ", w.castle.castle().global_transform, " slonce ", w.get_node("Sun").global_transform.basis.z)
	var fx := w.get_node_or_null("LightShafts") as LightShafts
	print("snopy ", fx.shafts.size() if fx != null else -1)
	root.scaling_3d_scale = 2560.0 / 1920.0
	var rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for s: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("SHOTS"))):
		var eye := conv(s, s["eye"])
		cam.global_position = eye
		w.player.global_position = eye - Vector3(0, 1.56, 0)
		cam.look_at(conv(s, s["at"]))
		for i in 90: await process_frame
		var res := {false: [], true: []}
		for p in 3:
			for on: bool in [false, true]:
				fx.enabled = on
				for i in 24: await process_frame
				var g: Array[float] = []
				for i in 40:
					await process_frame
					g.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
				g.sort()
				res[on].append(g[20])
		var off: Array = res[false]; off.sort()
		var onn: Array = res[true]; onn.sort()
		print("POMIAR %s | bez %.2f | z %.2f | roznica %.2f ms | bez %s z %s | snopy %d" % [s["n"], off[1], onn[1], onn[1] - off[1], off, onn, fx.shafts.filter(func(e: Dictionary) -> bool: return e["mesh"].visible).size()])
	quit()
