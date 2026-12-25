extends GutTest

## Szczątki Jansona (assets/blender/generate_quest_remains.py): budżet, plama przy gruncie, niska łagodna kolizja.

const MODEL := "res://assets/models/quests/szczatki_mysliwego.glb"
const MAX_TRIS := 18000


func test_remains_budget_size_and_low_collision() -> void:
	assert_true(ResourceLoader.exists(MODEL), "model szczątków")
	var root := (load(MODEL) as PackedScene).instantiate() as Node3D
	var tris := 0
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := (n as MeshInstance3D).mesh
		for s in mesh.get_surface_count():
			tris += (mesh.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	assert_true(tris >= 3000 and tris <= MAX_TRIS, "%d trójkątów" % tris)
	var body := root.find_child("Szczatki", true, false) as MeshInstance3D
	assert_not_null(body, "ciało")
	assert_lt(body.get_aabb().end.y, 0.35, "leży na ziemi")
	assert_gt(body.get_aabb().position.y, -0.05, "nie pod ziemią")
	var stain := root.find_child("Plama", true, false) as MeshInstance3D
	assert_not_null(stain, "plama")
	assert_lt(stain.get_aabb().end.y, 0.02, "plama płaska")
	var tracks := root.find_child("Slady", true, false) as MeshInstance3D
	assert_not_null(tracks, "ślady")
	assert_lt(tracks.get_aabb().end.y, 0.03, "ślady płaskie")
	var shapes := root.find_children("*", "CollisionShape3D", true, false)
	assert_eq(shapes.size(), 1, "jedna bryła kolizji")
	var shape := (shapes[0] as CollisionShape3D).shape as ConvexPolygonShape3D
	assert_not_null(shape, "bryła wypukła")
	for p in shape.points:
		assert_lt(p.y, 0.14, "kolizja niska")
	root.free()
