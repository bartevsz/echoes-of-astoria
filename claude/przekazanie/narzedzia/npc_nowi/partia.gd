extends SceneTree
# Partia postaci (env CHARS="a,b,c") w świetle world_map, z oczu gracza (1,56 m, FOV 78).
const S := "/tmp/claude-1000/-home-bartevsz-echoes-of-astoria/b0166c66-c83b-46f9-90b3-bf1843d34197/scratchpad/npc_nowi/gra/"

func _initialize() -> void:
	var w := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate() as WorldMapWorld
	root.add_child(w)
	for i in 40: await process_frame
	w.player.god_mode = true
	w.enemies.set_enemies_enabled(false)
	w.player.visible = false
	w.player.set_physics_process(false)
	for n in root.find_children("*", "CanvasLayer", true, false): (n as CanvasLayer).visible = false
	for n in root.find_children("*", "Label", true, false): (n as Label).visible = false
	var res := w.find_child("Mieszkancy", true, false) as MonasteryResidents
	var monastery := res.markers()[0].global_position + Vector3(2.5, 0, 2.5)
	res.visible = false
	var space := w.get_world_3d().direct_space_state
	var cam := Camera3D.new()
	cam.far = 1500
	cam.fov = 78
	w.add_child(cam)
	cam.current = true
	var face := Vector3(0.53, 0.0, 0.848)
	for id: String in OS.get_environment("CHARS").split(","):
		var at := Vector3(-89.0, 0, 28.0)
		if NpcAppearance.config(id).get("group", "") == "klasztor":
			at = monastery
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(at + Vector3(0, 6, 0), at + Vector3(0, -30, 0)))
		if not hit.is_empty(): at.y = hit["position"].y
		var rig := (load(NpcMarker.RIG_PATH) as PackedScene).instantiate() as Node3D
		w.add_child(rig)
		NpcAppearance.dress(rig, id, 0)
		rig.global_position = at
		rig.global_rotation.y = atan2(face.x, face.z)
		(rig.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer).play("Idle")
		for shot: Array in [["twarz", 0.8, 1.55], ["1m5", 1.5, 1.22], ["3m", 3.0, 1.15], ["8m", 8.0, 1.2], ["w2", 2.0, 1.1], ["tyl", -2.0, 1.1]]:
			if shot[0] == "w2":
				NpcAppearance.dress(rig, id, 1)
			cam.global_position = at + face * float(shot[1]) + Vector3(0, 1.56, 0)
			cam.look_at(at + Vector3(0, float(shot[2]), 0))
			w.player.global_position = cam.global_position
			for i in 24: await process_frame
			root.get_texture().get_image().save_png(S + "%s_%s.png" % [id, shot[0]])
		print("OK ", id)
		rig.queue_free()
	quit()
