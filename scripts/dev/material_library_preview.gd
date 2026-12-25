extends Node3D

## Podgląd biblioteki materiałów: 15 próbek (ściana / połać / drzwi) w oświetleniu mapy świata,
## rząd z przodu to te same materiały w wariancie ze zużyciem. Geometria z UV jak w modelach (1 UV = 2 m).

const STEP_X := 3.6


func _ready() -> void:
	var names := BuildingMaterials.LIBRARY
	for i in names.size():
		var x := (i % 5 - 2) * STEP_X
		@warning_ignore("integer_division")
		var row := i / 5
		_sample(names[i], Vector3(x, row * 4.0, -row * 3.0), false)
		_sample(names[i], Vector3(x + 22.0, row * 4.0, -row * 3.0), true)
	_quad(Vector3(-14, 0, 8), Vector3(48, 0, 0), Vector3(0, 0, -22), BuildingMaterials.get_material("M_Foundation"))


func _sample(mat_name: String, at: Vector3, worn: bool) -> void:
	var mat := BuildingMaterials.get_material(mat_name, worn)
	if mat_name.contains("_Roof_"):
		_quad(at + Vector3(-1.6, 0, 0), Vector3(3.2, 0, 0), Vector3(0, 1.2, 0), BuildingMaterials.get_material("M_Wall_Fieldstone", worn))
		_quad(at + Vector3(-1.7, 1.2, 0.5), Vector3(3.4, 0, 0), Vector3(0, 1.9, -2.1), mat)
	elif mat_name == "M_Door_Oak":
		_quad(at + Vector3(-1.6, 0, 0), Vector3(3.2, 0, 0), Vector3(0, 3.0, 0), BuildingMaterials.get_material("M_Wall_Fieldstone", worn))
		_quad(at + Vector3(-1.25, 0, 0.02), Vector3(1.1, 0, 0), Vector3(0, 2.2, 0), mat)
		_quad(at + Vector3(0.15, 0, 0.02), Vector3(1.2, 0, 0), Vector3(0, 2.2, 0),
			BuildingMaterials.get_material("M_Door_Oak_Panel"), true)
	else:
		_quad(at + Vector3(-1.6, 0, 0), Vector3(3.2, 0, 0), Vector3(0, 3.0, 0), mat)
		if mat_name == "M_Window_Leaded":
			_quad(at + Vector3(1.68, 0.4, 0.05), Vector3(0.3, 0, 0), Vector3(0, 1.0, 0),
				BuildingMaterials.get_material("M_Window_Glass"))
	var label := Label3D.new()
	label.text = mat_name + (" (worn)" if worn else "")
	label.font_size = 48
	label.pixel_size = 0.005
	label.position = at + Vector3(0, -0.25, 0.6)
	add_child(label)


## Prostokąt: `o` lewy dolny róg, `right` i `up` krawędzie. `unit_uv` = UV 0..1 (skrzydło drzwi).
func _quad(o: Vector3, right: Vector3, up: Vector3, mat: Material, unit_uv: bool = false) -> void:
	var u := 1.0 if unit_uv else right.length() / 2.0
	var v := 1.0 if unit_uv else up.length() / 2.0
	var pts := [o, o + up, o + up + right, o, o + up + right, o + right]
	var uvs := [Vector2(0, v), Vector2(0, 0), Vector2(u, 0), Vector2(0, v), Vector2(u, 0), Vector2(u, v)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 6:
		st.set_normal(right.cross(up).normalized())
		st.set_uv(uvs[i])
		st.add_vertex(pts[i] - o)
	st.generate_tangents()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.position = o
	add_child(mi)
