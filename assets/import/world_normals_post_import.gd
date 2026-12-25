@tool
extends EditorScenePostImport

## Dokłada mapy normalne materiałom modelu, które ich nie mają (scripts/world/world_normals.gd).


func _post_import(scene: Node) -> Object:
	# farma i rekwizyty stoją na dworze: płaskie kolory dostają shader z deszczem; wnętrza (klasztor) nie
	var path := get_source_file()
	var outdoor := path.begins_with("res://assets/models/farm/") or path.begins_with("res://assets/models/props/")
	load("res://scripts/world/world_normals.gd").dress_tree(scene, outdoor)
	return scene
