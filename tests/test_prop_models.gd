extends GutTest

## Modele rekwizytów 3D (18 modeli PBR .glb) — siatki do ręcznego ustawiania w scenach świata.

const EXPECTED_PROPS := [
	"barrel",
	"crate",
	"chest",
	"wooden_bench",
	"stone_bench",
	"grain_sacks",
	"firewood_pile",
	"stone_brazier",
	"runestone",
	"wheelbarrow",
	"anvil_stump",
	"chopping_block",
	"cart_wheel",
	"signpost",
	"wooden_fence",
	"cauldron",
	"weapon_rack",
	"amphora",
]


func _find_mesh(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for ch: Node in node.get_children():
		var m := _find_mesh(ch)
		if m != null:
			return m
	return null


func test_all_18_prop_models_exist_with_valid_mesh() -> void:
	for pid: String in EXPECTED_PROPS:
		var path := "res://assets/models/props/%s.glb" % pid
		assert_true(ResourceLoader.exists(path), "model %s istnieje" % path)
		var packed := load(path) as PackedScene
		assert_not_null(packed, "załadowano %s" % path)
		if packed == null:
			continue
		var inst := packed.instantiate()
		var mesh := _find_mesh(inst)
		assert_not_null(mesh, "%s zawiera geometrię Mesh" % pid)
		if mesh != null:
			assert_gt(float(mesh.get_surface_count()), 0.0, "%s ma >= 1 powierzchnię" % pid)
			var aabb := mesh.get_aabb()
			assert_gt(aabb.size.y, 0.2, "%s ma niezerową wysokość" % pid)
			assert_almost_eq(aabb.position.y, 0.0, 0.06, "%s ma podstawę w Y=0" % pid)
			if pid in ["barrel", "amphora", "cauldron", "grain_sacks", "stone_brazier"]:
				var smooth_tris := 0
				for s_idx in range(mesh.get_surface_count()):
					var arrs := mesh.surface_get_arrays(s_idx)
					var nrms := arrs[Mesh.ARRAY_NORMAL] as PackedVector3Array
					var idxs := arrs[Mesh.ARRAY_INDEX] as PackedInt32Array
					if idxs.size() >= 3:
						for ti in range(0, idxs.size() - 2, 3):
							var n0 := nrms[idxs[ti]]
							var n1 := nrms[idxs[ti + 1]]
							var n2 := nrms[idxs[ti + 2]]
							if n0.dot(n1) < 0.999 or n0.dot(n2) < 0.999:
								smooth_tris += 1
					else:
						for ti in range(0, nrms.size() - 2, 3):
							if nrms[ti].dot(nrms[ti + 1]) < 0.999 or nrms[ti].dot(nrms[ti + 2]) < 0.999:
								smooth_tris += 1
				assert_gt(float(smooth_tris), 0.0, "dekoracja %s ma gładkie cieniowanie normalnych" % pid)
		inst.free()
