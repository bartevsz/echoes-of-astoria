extends SceneTree
func _initialize() -> void:
	for sp in ["black_wolf","bear","lynx"]:
		var s := (load("res://assets/models/wildlife/%s.glb" % sp) as PackedScene).instantiate()
		for mi: MeshInstance3D in s.find_children("*","MeshInstance3D",true,false):
			var m := mi.mesh as ArrayMesh
			print(sp," ",mi.name," surf ",m.get_surface_count()," fmt ",m.surface_get_format(0)," xf ",mi.transform, " parent ", mi.get_parent().name, " ", (mi.get_parent() as Node3D).transform, " skin ", mi.skin != null, " skel ", mi.skeleton)
			var a := m.surface_get_arrays(0)
			var v: PackedVector3Array = a[0]; var c = a[Mesh.ARRAY_COLOR]; var w = a[Mesh.ARRAY_WEIGHTS]
			print(v.size()," col ", c.size() if c != null else -1, " w ", w.size()/v.size(), " tan ", a[Mesh.ARRAY_TANGENT] != null, " mat ", m.surface_get_material(0))
			var hist := {}
			if c != null:
				for i in v.size():
					var cc: Color = c[i]
					var k := "%.1f %.1f %.1f %.1f" % [cc.r, cc.g, cc.b, cc.a]
					hist[k] = hist.get(k,0)+1
				print(hist.size(), " ", hist)
			var sk := mi.get_node(mi.skeleton) if not mi.skeleton.is_empty() else null
			var names := []
			if mi.skin:
				for i in mi.skin.get_bind_count(): names.append(str(mi.skin.get_bind_name(i)) + ":" + str(mi.skin.get_bind_bone(i)))
			print(names)
	quit()
