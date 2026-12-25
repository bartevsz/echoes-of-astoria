extends SceneTree
# SHOTS = JSON [{n, sp:"c"|"w", eye:[..], at:[..]}]; "c" = układ planu zamku (x, y, z podłogi+oko), "w" = świat (y nad gruntem).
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
	var out := OS.get_environment("OUT")
	var n := 0
	for s: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("SHOTS"))):
		var count := int(s["klatki"])
		for f in count + 40:
			var t := smoothstep(0.0, 1.0, clampf(float(f - 40) / (count - 1), 0.0, 1.0))
			var eye := conv(s, s["eye"]).lerp(conv(s, s["eye2"]), t)
			cam.global_position = eye
			w.player.global_position = eye - Vector3(0, 1.56, 0)
			cam.look_at(conv(s, s["at"]).lerp(conv(s, s["at2"]), t))
			await process_frame
			if f >= 40:
				root.get_texture().get_image().save_jpg(out + "/f%04d.jpg" % n, 0.93)
				n += 1
	quit()
