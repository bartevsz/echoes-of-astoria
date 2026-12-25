class_name BuildingMaterials
extends RefCounted

## Biblioteka materiałów budynków (materials/buildings/, generowana przez
## assets/textures/buildings/build_material_library.py). UV modeli: 1 jednostka = 2 m (box_uv w Blenderze).
## Użycie po wczytaniu modelu: BuildingMaterials.apply_to(model) albo apply_to(model, true) ze zużyciem.

const DIR := "res://materials/buildings/"

const LIBRARY: Array[String] = [
	"M_Wall_HalfTimber", "M_Wall_Fieldstone", "M_Wall_CrumblingPlaster", "M_Wall_Brick", "M_Wall_Shingle",
	"M_Roof_Slate", "M_Roof_ClayTile", "M_Roof_Shingle", "M_Roof_Thatch", "M_Roof_Metal",
	"M_Door_Oak", "M_Foundation", "M_Wattle", "M_Timber_Charred", "M_Window_Leaded",
]

## TODO(blocker: B91): modele i biblioteka nazywają dwa sloty różnie; do czasu uzgodnienia łączy je ta tabela.
## Nazwa slotu w modelu -> nazwa pliku w bibliotece, gdy się różnią.
## Slot M_Window_Leaded w modelach to same szyby (świecące płytki), a nie ściana z oknem z kafla 15.
const SLOT_ALIASES := {
	"M_HalfTimber": "M_Wall_HalfTimber",
	"M_Wall_PlasterStone": "M_Wall_CrumblingPlaster",
	"M_Window_Leaded": "M_Window_Glass",
}


## Ścieżka materiału o nazwie z biblioteki; "" gdy brak. `worn` i `triplanar` wykluczają się w plikach:
## wariant Worn ma własny przełącznik shader_parameter/triplanar.
static func path_of(mat_name: String, worn: bool = false, triplanar: bool = false) -> String:
	var p := DIR + mat_name + ".tres"
	if worn and ResourceLoader.exists(DIR + "worn/" + mat_name + "_Worn.tres"):
		p = DIR + "worn/" + mat_name + "_Worn.tres"
	elif triplanar and ResourceLoader.exists(DIR + "triplanar/" + mat_name + "_Tri.tres"):
		p = DIR + "triplanar/" + mat_name + "_Tri.tres"
	return p if ResourceLoader.exists(p) else ""


static func get_material(mat_name: String, worn: bool = false, triplanar: bool = false) -> Material:
	var p := path_of(mat_name, worn, triplanar)
	if p.is_empty():
		return null
	var m := load(p) as Material
	if worn and triplanar and m is ShaderMaterial:
		m = m.duplicate()
		(m as ShaderMaterial).set_shader_parameter("triplanar", true)
	return m


## Podmienia (surface override) materiały zastępcze M_* we wszystkich MeshInstance3D pod `root`.
## Zwraca liczbę podmienionych powierzchni; pozostałe nazwy zostają bez zmian.
static func apply_to(root: Node, worn: bool = false, triplanar: bool = false) -> int:
	var count := 0
	if root is MeshInstance3D and (root as MeshInstance3D).mesh != null:
		var mi := root as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src == null:
				continue
			var slot := src.resource_name
			var m := get_material(String(SLOT_ALIASES.get(slot, slot)), worn, triplanar)
			if m != null:
				mi.set_surface_override_material(i, m)
				count += 1
	for child in root.get_children():
		count += apply_to(child, worn, triplanar)
	return count
