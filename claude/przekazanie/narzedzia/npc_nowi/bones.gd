extends SceneTree
func _initialize() -> void:
	var rig := (load(NpcMarker.RIG_PATH) as PackedScene).instantiate()
	for sk in rig.find_children("*", "Skeleton3D", true, false):
		var s := sk as Skeleton3D
		var n := []
		for i in mini(s.get_bone_count(), 12): n.append(s.get_bone_name(i))
		print(rig.name, " ", s.get_path() if s.is_inside_tree() else s.name, " ", s.get_bone_count(), " ", n)
	for id in ["torsten", NpcAppearance.ids()[0]]:
		var m := NpcAppearance.composed(id, 0)
		var sk2 := m[1] as Skin
		var b := []
		for i in mini(sk2.get_bind_count(), 8): b.append([sk2.get_bind_name(i), sk2.get_bind_bone(i)])
		print(id, " ", sk2.get_bind_count(), " ", b)
	quit()
