extends SceneTree

## Eksport markerów przeciwników z world_map.tscn do data/world/enemy_markers.json (tylko odczyt sceny).
## godot --headless --path . -s res://scripts/tools/export_enemy_markers.gd


func _init() -> void:
	var scene := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	var spawns := scene.get_node_or_null("Wrogowie") as EnemySpawns
	if spawns == null:
		push_error("Brak węzła Wrogowie w world_map.tscn")
		scene.free()
		quit(1)
		return
	var err := spawns.save_json()
	print("Eksport markerów: %s (%s)" % [EnemySpawns.MARKERS_PATH, error_string(err)])
	scene.free()
	quit(0 if err == OK else 1)
