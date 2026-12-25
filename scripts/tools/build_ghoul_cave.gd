extends SceneTree

## Zapisuje scenes/world/cave_ghuls.tscn: wnętrze jaskini (GhoulCave) i grupę LOK_Jaskinia_Ghuli z markerami na dnie.
## Nadpisuje scenę tylko z OVERWRITE=1. Składy i poziomy: TODO(blocker: B211).
## Uruchomienie: godot --headless --path . -s res://scripts/tools/build_ghoul_cave.gd

const TARGET := "res://scenes/world/cave_ghuls.tscn"
## [nazwa, poziom, x, z] w układzie jaskini; komora główna przy ognisku i legowisko w głębi (dowódca).
const GHULS := [["ENEMY_Ghul_11", 7, -8.0, 38.0], ["ENEMY_Ghul_12", 7, -13.5, 41.0], ["ENEMY_Ghul_13", 7, -10.0, 34.5],
	["ENEMY_Ghul_14", 8, -30.5, 29.5], ["ENEMY_Ghul_15", 8, -32.0, 32.5], ["ENEMY_Ghul_16", 9, -34.5, 30.0]]


func _initialize() -> void:
	await process_frame
	if ResourceLoader.exists(TARGET) and OS.get_environment("OVERWRITE") != "1":
		print("jest już %s (OVERWRITE=1 nadpisuje)" % TARGET)
		quit(1)
		return
	var probe := GhoulCave.new()
	root.add_child(probe)
	var scene := Node3D.new()
	scene.name = "JaskiniaGhuli"
	var cave := Node3D.new()
	cave.set_script(load("res://scripts/world/ghoul_cave.gd"))
	_add(scene, cave, scene, "Jaskinia")
	var spawns := EnemySpawns.new()
	_add(scene, spawns, scene, "Wrogowie")
	var g := EnemyGroup.new()
	g.template = "Jaskinia"
	g.level = 8
	g.level_min = 7
	g.level_max = 9
	_add(spawns, g, scene, "LOK_Jaskinia_Ghuli")
	for row: Array in GHULS:
		var m := EnemyMarker.new()
		m.enemy_class = "Ghul"
		m.level = int(row[1])
		var at := Vector3(row[2], 0.0, row[3])
		at.y = probe.ground_floor_at(at.x, at.z)
		assert(not is_nan(at.y))
		m.position = at
		m.rotation.y = atan2(at.x + 1.8, at.z - 15.0)  # twarzą do tunelu
		_add(g, m, scene, String(row[0]))
		print(row[0], " ", at)
	var area := Area3D.new()
	area.position = Vector3(-17.0, -7.5, 34.0)
	var cs := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 25.0
	cs.shape = sphere
	_add(g, area, scene, "Wyzwalacz")
	_add(area, cs, scene, "Ksztalt")
	var packed := PackedScene.new()
	var err := packed.pack(scene)
	if err == OK:
		err = ResourceSaver.save(packed, TARGET)
	print("zapis %s: %s" % [TARGET, error_string(err)])
	scene.free()
	probe.free()
	quit(0 if err == OK else 1)


func _add(parent: Node, node: Node, owner_root: Node, node_name: String) -> void:
	node.name = node_name
	parent.add_child(node)
	node.owner = owner_root
