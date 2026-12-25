extends SceneTree
## Składa assets/models/rocks/<nazwa>.tscn z <nazwa>.glb: siatka + wspólny materiał + kolizja wypukła
## (rumosz bez kolizji). Uruchomienie: godot --headless --path . -s res://assets/blender/build_rock_scenes.gd

const DIR := "res://assets/models/rocks/"
const SOLID := ["boulder_a", "boulder_b", "boulder_c", "slab_a", "slab_b", "outcrop_a", "outcrop_b"]
const LOOSE := ["stone_a", "scree_a", "scree_b"]


func _initialize() -> void:
	var material := load(DIR + "rock_material.tres") as Material
	var rubble := load(DIR + "rubble_material.tres") as Material
	for name: String in SOLID + LOOSE:
		var glb := (load(DIR + name + ".glb") as PackedScene).instantiate()
		var mesh := (glb.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D).mesh
		glb.free()
		var body: Node3D = StaticBody3D.new() if name in SOLID else Node3D.new()
		body.name = name
		if body is StaticBody3D:
			(body as StaticBody3D).collision_mask = 3
		var mi := MeshInstance3D.new()
		mi.name = "Mesh"
		mi.mesh = mesh
		mi.material_override = rubble if name in LOOSE else material
		mi.visibility_range_end = 320.0 if name in SOLID else 110.0
		body.add_child(mi)
		mi.owner = body
		if name in SOLID:
			var shape := CollisionShape3D.new()
			shape.name = "CollisionShape3D"
			shape.shape = mesh.create_convex_shape(true, false)
			body.add_child(shape)
			shape.owner = body
		var packed := PackedScene.new()
		packed.pack(body)
		print(name, " save=", ResourceSaver.save(packed, DIR + name + ".tscn"), " aabb=", mesh.get_aabb())
		body.free()
	quit()
