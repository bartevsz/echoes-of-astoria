extends GutTest

## Modele ryb rzecznych (umowa claude/ryby.md): wymiary, budżet trójkątów, rzut UV i kolory wierzchołków.

const DIR := "res://assets/models/wildlife/fish/"
const SPECIES := {
	"pstrag": {"length": 0.28, "tris": 700, "lod_tris": 120},
	"lipien": {"length": 0.32, "tris": 700, "lod_tris": 120},
	"strzebla": {"length": 0.08, "tris": 160, "lod_tris": 40},
}


func _mesh_of(path: String) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var inst := (load(path) as PackedScene).instantiate()
	var found := inst.find_children("*", "MeshInstance3D", true, false)
	var mesh: Mesh = (found[0] as MeshInstance3D).mesh if found.size() == 1 else null
	inst.free()
	return mesh


## Wywołuje check(id, etykieta, siatka, dane, czy_lod) dla wszystkich sześciu plików.
func _each(check: Callable) -> void:
	for id: String in SPECIES:
		for lod: bool in [false, true]:
			var label := id + ("_lod1" if lod else "")
			var mesh := _mesh_of(DIR + label + ".glb")
			assert_not_null(mesh, "%s: jedna siatka w pliku" % label)
			if mesh != null:
				check.call(id, label, mesh, SPECIES[id], lod)


func test_single_surface_and_triangle_budget() -> void:
	_each(func(id: String, label: String, mesh: Mesh, d: Dictionary, lod: bool) -> void:
		assert_eq(mesh.get_surface_count(), 1, "%s: jeden slot materiału" % label)
		var mat := mesh.surface_get_material(0)
		assert_not_null(mat, "%s ma materiał" % label)
		if mat != null:
			assert_eq(mat.resource_name, "M_Fish_" + id, "%s: nazwa slotu" % label)
			assert_eq((mat as BaseMaterial3D).cull_mode, BaseMaterial3D.CULL_DISABLED, "%s: płetwy widoczne z obu stron" % label)
		var idx := mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array
		assert_le(idx.size() / 3.0, float(d["lod_tris"] if lod else d["tris"]), "%s: budżet trójkątów" % label)
		assert_gt(idx.size() / 3.0, 20.0, "%s nie jest pusty" % label)
	)


func test_length_and_nose_towards_minus_z() -> void:
	_each(func(_id: String, label: String, mesh: Mesh, d: Dictionary, _lod: bool) -> void:
		var box := mesh.get_aabb()
		var length: float = d["length"]
		assert_almost_eq(box.size.z, length, length * 0.05, "%s: długość wzdłuż Z" % label)
		assert_lt(box.size.y, length * 0.5, "%s: grzbiet i brzuch mieszczą się w UV" % label)
		assert_lt(box.size.x, length * 0.3, "%s: szerokość z płetwami" % label)
		assert_lt(box.position.z, 0.0, "%s: nos przed środkiem ciężkości" % label)
		assert_gt(box.end.z, -box.position.z, "%s: środek ciężkości bliżej nosa niż końca ogona" % label)
		# nos jest przy -Z: tam B = 0, a na końcu ogona (+Z) B = 1
		var arr := mesh.surface_get_arrays(0)
		var pos := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
		var col := arr[Mesh.ARRAY_COLOR] as PackedColorArray
		for i in pos.size():
			if is_equal_approx(pos[i].z, box.position.z):
				assert_lt(col[i].b, 0.02, "%s: nos ma B = 0" % label)
	)


func test_uv_is_linear_side_projection() -> void:
	_each(func(_id: String, label: String, mesh: Mesh, d: Dictionary, _lod: bool) -> void:
		var arr := mesh.surface_get_arrays(0)
		var pos := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
		var uv := arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array
		assert_eq(uv.size(), pos.size(), "%s ma UV" % label)
		var nose := mesh.get_aabb().position.z
		var length: float = d["length"]
		var worst := 0.0
		for i in mini(uv.size(), pos.size()):
			worst = maxf(worst, absf(uv[i].x - (pos[i].z - nose) / length))
			worst = maxf(worst, absf(uv[i].y - (0.5 - pos[i].y / (0.5 * length))))
		assert_lt(worst, 0.003, "%s: U liniowo od nosa do ogona, V z wysokości, grzbiet u góry" % label)
	)


func test_vertex_colours_carry_occlusion_membrane_and_distance() -> void:
	_each(func(_id: String, label: String, mesh: Mesh, _d: Dictionary, lod: bool) -> void:
		var arr := mesh.surface_get_arrays(0)
		assert_not_null(arr[Mesh.ARRAY_COLOR], "%s ma kolory wierzchołków" % label)
		if arr[Mesh.ARRAY_COLOR] == null:
			return
		var col := arr[Mesh.ARRAY_COLOR] as PackedColorArray
		var uv := arr[Mesh.ARRAY_TEX_UV] as PackedVector2Array
		var body := 0
		var fins := 0
		var mixed := 0
		var dark := 1.0
		var worst_b := 0.0
		for i in col.size():
			body += int(col[i].g < 0.01)
			fins += int(col[i].g > 0.99)
			mixed += int(col[i].g >= 0.01 and col[i].g <= 0.99)
			dark = minf(dark, col[i].r)
			worst_b = maxf(worst_b, absf(col[i].b - uv[i].x))
		assert_gt(body, 8, "%s: tułów ma G = 0" % label)
		assert_gt(fins, 8, "%s: błony mają G = 1" % label)
		assert_eq(mixed, 0, "%s: G tylko 0 albo 1" % label)
		assert_lt(worst_b, 0.006, "%s: B to odległość od nosa" % label)
		assert_gt(dark, 0.2, "%s: okluzja nie gasi barwy" % label)
		if not lod:
			assert_lt(dark, 0.75, "%s: okluzja jest policzona, nie stała" % label)
	)


func test_body_is_smooth_solid_and_symmetric() -> void:
	_each(func(_id: String, label: String, mesh: Mesh, d: Dictionary, _lod: bool) -> void:
		var arr := mesh.surface_get_arrays(0)
		var pos := arr[Mesh.ARRAY_VERTEX] as PackedVector3Array
		var nrm := arr[Mesh.ARRAY_NORMAL] as PackedVector3Array
		var col := arr[Mesh.ARRAY_COLOR] as PackedColorArray
		var idx := arr[Mesh.ARRAY_INDEX] as PackedInt32Array
		var half_l := 0.0
		var half_r := 0.0
		var inward := 0
		var smooth_tris := 0
		for t in range(0, idx.size(), 3):
			var a := idx[t]
			var b := idx[t + 1]
			var c := idx[t + 2]
			if col[a].g > 0.5:
				continue
			half_r = maxf(half_r, pos[a].x)
			half_l = maxf(half_l, -pos[a].x)
			# Godot: przednia ściana ma kolejność zgodną z ruchem wskazówek zegara
			var face := (pos[c] - pos[a]).cross(pos[b] - pos[a])
			inward += int(face.dot(nrm[a] + nrm[b] + nrm[c]) < 0.0)
			smooth_tris += int(nrm[a].dot(nrm[b]) < 0.999 or nrm[a].dot(nrm[c]) < 0.999)
		var length: float = d["length"]
		assert_almost_eq(half_l, half_r, length * 0.002, "%s: tułów symetryczny" % label)
		assert_gt(half_r, length * 0.04, "%s: tułów ma grubość" % label)
		assert_eq(inward, 0, "%s: ściany tułowia i oczu na zewnątrz" % label)
		assert_gt(smooth_tris, 20, "%s: gładkie cieniowanie" % label)
	)
