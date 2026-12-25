extends GutTest

## 23.12: płoty wokół pól (Gospodarstwo/PlotyPol, dane data/world/field_fences.json, narzędzie build_field_fences.gd):
## słupki w ziemi, ścieżki wolne, w każdym polu zostawione przejście. Pętla wokół pola 3 jest ręczną pracą użytkownika.

const SCENE := "res://scenes/world/world_map.tscn"
const POST_DEPTH_M: float = 0.65  # tyle słupka modelu jest poniżej jego zera

var _world: WorldMapWorld = null


func _get_world() -> WorldMapWorld:
	if _world != null and is_instance_valid(_world):
		return _world
	_world = (load(SCENE) as PackedScene).instantiate() as WorldMapWorld
	tree.root.add_child(_world)
	for i in 4:
		await tree.physics_frame
	_world.enemies.set_enemies_enabled(false)
	_world.wildlife.set_wildlife_enabled(false)
	return _world


func _ground(p: Vector3) -> float:
	return float((_world.terrain3d.get("data") as Object).call("get_height", Vector3(p.x, 0.0, p.z)))


func test_every_post_stands_in_the_ground() -> void:
	var w := await _get_world()
	var data := JSON.parse_string(FileAccess.get_file_as_string("res://data/world/field_fences.json")) as Dictionary
	var fields := w.get_node("Gospodarstwo/PlotyPol").get_children()
	assert_eq(fields.size(), (data["fields"] as Array).size(), "obwiedzione pola")
	var fences: Array[Node] = []
	for field: Node in fields:
		fences.append_array(field.get_children())
	assert_gt(float(fences.size()), 300.0, "odcinki (%d)" % fences.size())
	fences.append_array(w.get_node("Gospodarstwo/Ploty").get_children())
	var hanging := []
	for f: Node in fences:
		var t := (f as Node3D).global_transform
		for x: float in [-0.95, 0.95]:
			var p := t * Vector3(x, 0.0, 0.0)
			# Dolny koniec słupka co najmniej 0,3 m pod ziemią.
			if p.y - POST_DEPTH_M > _ground(p) - 0.3:
				hanging.append("%s %.2f" % [f.get_parent().name + "/" + f.name, p.y - _ground(p)])
	assert_eq(hanging.size(), 0, "słupki wiszące: %s" % str(hanging.slice(0, 6)))


func test_fence_model_has_deep_posts() -> void:
	var f := (load("res://assets/models/farm/fence.glb") as PackedScene).instantiate() as Node3D
	tree.root.add_child(f)
	var low := INF
	var high := -INF
	for m: Node in f.find_children("*", "MeshInstance3D", true, false):
		var box := (m as MeshInstance3D).global_transform * (m as MeshInstance3D).get_aabb()
		low = minf(low, box.position.y)
		high = maxf(high, box.end.y)
	assert_almost_eq(low, -POST_DEPTH_M, 0.03, "spód słupka")
	assert_almost_eq(high, 1.2, 0.04, "wysokość nad ziemią bez zmian")
	f.free()


func test_paths_stay_clear_and_gates_are_open() -> void:
	var w := await _get_world()
	var space := w.get_world_3d().direct_space_state
	var group := w.get_node("Gospodarstwo/PlotyPol")
	var cap := CapsuleShape3D.new()
	cap.radius = 0.4
	cap.height = 1.4
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = cap
	q.collision_mask = 1
	var blocked := []
	var free_at := func(p: Vector2) -> bool:
		var g := _ground(Vector3(p.x, 0.0, p.y))
		q.transform = Transform3D(Basis.IDENTITY, Vector3(p.x, g + 0.95, p.y))
		for hit: Dictionary in space.intersect_shape(q, 8):
			if group.is_ancestor_of(hit["collider"] as Node):
				return false
		return true
	var paths := JSON.parse_string(FileAccess.get_file_as_string("res://data/world/paths.json")) as Dictionary
	for path: Dictionary in paths["paths"]:
		for v: Array in path["points"]:
			if not free_at.call(Vector2(v[0], v[1])):
				blocked.append("%s %s" % [path["name"], str(v)])
	assert_eq(blocked.size(), 0, "ścieżki przecięte płotem: %s" % str(blocked.slice(0, 5)))
	var shut := []
	var data := JSON.parse_string(FileAccess.get_file_as_string("res://data/world/field_fences.json")) as Dictionary
	for field: Dictionary in data["fields"]:
		assert_gt(float((field["gates"] as Array).size()), 0.0, "pole %d ma przejście" % int(field["plot"]))
		for g: Array in field["gates"]:
			if not free_at.call(Vector2(g[0], g[1])):
				shut.append(str(g))
	assert_eq(shut.size(), 0, "zamknięte przejścia: %s" % str(shut))
	_world.queue_free()
	_world = null
