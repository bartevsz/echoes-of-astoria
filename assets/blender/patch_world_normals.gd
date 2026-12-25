extends SceneTree
## Jednorazowo dopisuje mapy normalne do zasobów poza glb: siatek roślinności (.res) i materiałów pentagramu (.tres).
## godot --headless --path . -s assets/blender/patch_world_normals.gd


func _initialize() -> void:
	var W: GDScript = load("res://scripts/world/world_normals.gd")
	for f in DirAccess.get_files_at("res://assets/models/vegetation"):
		if f.get_extension() != "res":
			continue
		var path := "res://assets/models/vegetation/" + f
		var mesh := load(path) as Mesh
		if mesh == null:
			continue
		var n := 0
		for i in mesh.get_surface_count():
			if W.dress(mesh.surface_get_material(i), f):
				n += 1
		if n > 0:
			print(f, " ", n, " save=", ResourceSaver.save(mesh, path))
	for f in DirAccess.get_files_at("res://scenes/world/pentagram/materials"):
		var path := "res://scenes/world/pentagram/materials/" + f
		var m := load(path) as Material
		if W.dress(m, f.get_basename()):
			print(f, " save=", ResourceSaver.save(m, path))
	quit()
