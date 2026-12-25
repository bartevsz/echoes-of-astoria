extends SceneTree

## Składa scenes/world/woodcutter_hut.tscn: model z assets/models/woodcutter_hut/, sprzęty wnętrza i obejścia.
## Po zmianie pliku chaty: najpierw assets/blender/generate_woodcutter_hut.py, import, potem ten skrypt:
##   godot --headless --path . -s res://scripts/tools/build_woodcutter_hut.gd

const OUT := "res://scenes/world/woodcutter_hut.tscn"
const M := "res://assets/models/"

var _root: Node3D


func _init() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/woodcutter_hut.json"))
	var floor_y := float(data["floor_z"])
	_root = Node3D.new()
	_root.name = "ChataDrwala"
	_root.set_script(load("res://scripts/world/woodcutter_hut.gd"))
	_put(_root, "Model", "woodcutter_hut/woodcutter_hut", Vector3.ZERO)

	# Lewy tylny narożnik zajmują schody, więc na dole przed nimi jest wolno. Reszta sprzętów później.
	var loft_y := float(data["stair"]["loft_z"])
	var inside := _group("Wnetrze")
	_put(inside, "Stol", "castle/props/warden_table", Vector3(2.62, floor_y, 0.15), 90.0)
	_put(inside, "Zydel", "castle/props/bench_low", Vector3(1.95, floor_y, -0.1), 100.0)
	_put(inside, "Zar", "village/woodpile", Vector3(1.17, floor_y - 0.01, -1.22), 0.0, Vector3(0.36, 0.22, 0.3))
	_put(inside, "Drwa", "village/woodpile", Vector3(2.45, floor_y, -1.75), 0.0, Vector3(0.75, 0.75, 0.75))
	_put(inside, "Kufer", "castle/props/chest_iron", Vector3(2.7, loft_y, -0.45), -90.0)
	_put(inside, "Lampka", "castle/props/candles_cluster", Vector3(2.68, loft_y + 0.65, -0.45))
	_put(inside, "Latarnia", "castle/props/lantern_hanging", Vector3(float(data["door"][0]) - 0.42, 2.3,
			-float(data["outer"][0][1]) + 0.24), 0.0, Vector3(0.6, 0.6, 0.6))

	var scene := PackedScene.new()
	scene.pack(_root)
	var err := ResourceSaver.save(scene, OUT)
	print("[chata] ", OUT, " ", error_string(err))
	_root.free()
	quit(0 if err == OK else 1)


func _group(node_name: String) -> Node3D:
	var g := Node3D.new()
	g.name = node_name
	_root.add_child(g)
	g.owner = _root
	return g


## Instancja modelu; `block` to wymiary bryły zderzenia dla modeli bez własnej.
func _put(parent: Node3D, node_name: String, model: String, at: Vector3, yaw: float = 0.0, scale: Vector3 = Vector3.ONE,
		block: Vector3 = Vector3.ZERO) -> void:
	var n := (load(M + model + ".glb") as PackedScene).instantiate() as Node3D
	n.name = node_name
	parent.add_child(n)
	n.owner = _root
	n.position = at
	n.rotation_degrees.y = yaw
	n.scale = scale
	if block != Vector3.ZERO:
		var body := StaticBody3D.new()
		body.name = node_name + "Kolizja"
		parent.add_child(body)
		body.owner = _root
		body.position = at
		body.rotation_degrees.y = yaw
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = block
		cs.shape = box
		cs.position.y = block.y * 0.5
		body.add_child(cs)
		cs.owner = _root
