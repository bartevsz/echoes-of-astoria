extends GutTest

## Skały world_map: komplet wariantów, gęstość siatek, kolizje, materiał z mapami i wilgocią.

const SOLID := ["boulder_a", "boulder_b", "boulder_c", "slab_a", "slab_b", "outcrop_a", "outcrop_b"]
const LOOSE := ["stone_a", "scree_a", "scree_b"]


func _mesh_of(n: Node) -> MeshInstance3D:
	return n.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D


func test_variants_collisions_and_triangles() -> void:
	for name: String in SOLID + LOOSE:
		var n := (load("res://assets/models/rocks/%s.tscn" % name) as PackedScene).instantiate()
		var mi := _mesh_of(n)
		var tris: int = mi.mesh.surface_get_array_index_len(0) / 3
		assert_true(tris >= 100 and tris <= 1500, "%s: trójkąty %d" % [name, tris])
		var mat := mi.get_active_material(0) as ShaderMaterial
		assert_true(mat != null and mat.shader.resource_path == "res://shaders/rock.gdshader", "%s: materiał skały" % name)
		var box := mi.mesh.get_aabb()
		assert_lt(box.position.y, 0.0, "%s: podstawa pod linią gruntu" % name)
		var shapes := n.find_children("*", "CollisionShape3D", true, false)
		assert_eq(shapes.size() > 0, name in SOLID, "%s: kolizja" % name)
		n.free()


## Żadna skała pod węzłem Skaly nie wisi: obrys przy linii gruntu leży pod widocznym terenem.
func test_no_rock_floats_above_terrain() -> void:
	var scene := (load("res://scenes/world/world_map.tscn") as PackedScene).instantiate()
	var rocks: Array[Node3D] = []
	for n: Node in scene.get_node("Skaly").find_children("*", "Node3D", true, false):
		if n.scene_file_path.begins_with("res://assets/models/rocks/") and n.scene_file_path.get_file().get_basename() in SOLID:
			rocks.append(n as Node3D)
	assert_gt(float(rocks.size()), 20.0, "nowe skały w scenie (%d)" % rocks.size())
	assert_eq(scene.get_node("Skaly").find_children("Kamyki_*", "Node", true, false).size(), 0, "stare głazy „Kamyki_N” usunięte")
	var tree := Engine.get_main_loop() as SceneTree
	tree.root.add_child(scene)
	for i in 10:
		await tree.physics_frame
	var t3d := scene.get_node("Terrain/Terrain3D")
	var floating: Array[String] = []
	for r in rocks:
		var mi := _mesh_of(r)
		var verts: PackedVector3Array = mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var lowest := {}   # sektor -> najbardziej zewnętrzny wierzchołek przy linii gruntu modelu
		for v in verts:
			if absf(v.y) > 0.2:
				continue
			var k := int((atan2(v.z, v.x) + PI) / TAU * 8.0) % 8
			if not lowest.has(k) or Vector2(v.x, v.z).length() > Vector2(lowest[k].x, lowest[k].z).length():
				lowest[k] = v
		for v: Vector3 in lowest.values():
			var w := mi.global_transform * v
			var g := float(t3d.get("data").get_height(w))
			if w.y > g + 0.3:
				floating.append("%s: %.2f m nad terenem" % [r.name, w.y - g])
				break
	assert_eq(floating.size(), 0, "\n".join(floating))
	scene.queue_free()
