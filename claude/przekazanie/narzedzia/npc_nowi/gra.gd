extends SceneTree
# Trzy nowe postacie z tarczą i chorągwią w świetle world_map, z oczu gracza (1,56 m, FOV 78).
const OUT := "/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/gra/"
var w: WorldMapWorld

func _initialize() -> void:
	w = (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	root.add_child(w)
	for i in 40: await process_frame
	w.player.god_mode = true
	w.enemies.set_enemies_enabled(false)
	w.get_node("BasicHUD").visible = false
	w.player.visible = false
	w.player.set_physics_process(false)
	var cam := Camera3D.new()
	cam.far = 1500
	cam.fov = 78
	w.add_child(cam)
	cam.current = true
	var space := w.get_world_3d().direct_space_state
	var sun := Vector3(0.3, 0, 1)
	for l in w.find_children("*", "DirectionalLight3D", true, false):
		sun = (l as DirectionalLight3D).global_basis.z
		break
	sun.y = 0.0
	sun = sun.normalized()
	var monastery := Vector3(-60, 0, 0)
	var res := w.find_child("Mieszkancy", true, false) as MonasteryResidents
	if res != null and not res.markers().is_empty():
		monastery = res.markers()[0].global_position
	for n in root.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	if res != null:
		res.visible = false
	for n in root.find_children("*", "Label", true, false):
		(n as Label).visible = false
	var castle := (w.find_child("Zamek", true, false) as Node3D).global_position
	var dry := castle + Vector3(-30, 0, 0)
	for c: Vector2 in [Vector2(-14, 40), Vector2(-20, 34), Vector2(-6, 30), Vector2(-28, 36), Vector2(-34, 50), Vector2(0, 24), Vector2(-40, 30)]:
		var h := w.enemies.ground_height(c.x, c.y)
		var probe := space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(c.x, 30, c.y), Vector3(c.x, -30, c.y)))
		if h > 0.4 and h < 4.0 and not probe.is_empty() and absf(probe["position"].y - h) < 0.3:
			dry = Vector3(c.x, 0, c.y)
			break
	var spots := [["torsten", "martialis", Vector3(-84, 0, 33)], ["haldor", "curvata", monastery + Vector3(2.5, 0, 2.5)],
			["knut", "", Vector3(-91.0, 0, 24.5)]]
	for s: Array in spots:
		var at: Vector3 = s[2]
		var q := PhysicsRayQueryParameters3D.create(at + Vector3(0, 6, 0), at + Vector3(0, -30, 0))
		var hit := space.intersect_ray(q)
		at.y = hit["position"].y if not hit.is_empty() else w.enemies.ground_height(at.x, at.z)
		# Kierunek twarzy: do słońca, obrócony, gdy coś zasłania kamerę.
		var face := sun
		for a in [0, 35, -35, 70, -70, 110, -110, 150, -150, 180]:
			var d: Vector3 = sun.rotated(Vector3.UP, deg_to_rad(a))
			var clear := true
			for side in [-0.9, 0.0, 0.9]:
				var from: Vector3 = at + Vector3(0, 1.4, 0) + d.cross(Vector3.UP) * side
				clear = clear and space.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + d * 8.3)).is_empty()
			if clear:
				face = d
				break
		var right := Vector3.UP.cross(face)
		var rig := (load(NpcMarker.RIG_PATH) as PackedScene).instantiate() as Node3D
		w.add_child(rig)
		NpcAppearance.dress(rig, s[0], 0)
		rig.global_position = at
		rig.global_rotation.y = atan2(face.x, face.z)
		var anim := rig.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
		anim.play("Idle")
		var props: Array[Node3D] = []
		if s[1] != "":
			for item: Array in [["banner", -1.35, 1.75, -0.35, 0.0], ["shield", 0.85, 0.45, -0.05, -0.18]]:
				var n := (load("res://assets/models/heraldry/%s_%s.tscn" % [item[0], s[1]]) as PackedScene).instantiate() as Node3D
				w.add_child(n)
				n.global_position = at + right * float(item[1]) + Vector3(0, float(item[2]), 0) + face * float(item[3])
				n.global_rotation = Vector3(float(item[4]), atan2(face.x, face.z), 0)
				props.append(n)
		var variant := 0
		for shot: Array in [["1m5", 1.5, 1.22], ["3m", 3.0, 1.15], ["8m", 8.0, 1.2], ["twarz", 0.8, 1.55], ["w2", 3.0, 1.15]]:
			if shot[0] == "w2":
				NpcAppearance.dress(rig, s[0], 1)
			cam.global_position = at + face * float(shot[1]) + Vector3(0, 1.56, 0)
			cam.look_at(at + Vector3(0, float(shot[2]), 0))
			w.player.global_position = cam.global_position
			for i in 40: await process_frame
			root.get_texture().get_image().save_png(OUT + "%s_%s.png" % [s[0], shot[0]])
		print("OK ", s[0], " ", at, " ", face)
		rig.queue_free()
		for n in props:
			n.queue_free()
	quit()
