class_name LeatherMaterials
extends RefCounted

## Skóry z materials/leather/ (assets/textures/leather/build_leather_library.py).
## UV siatek w METRACH (1 UV = 1 m): skalę kafla ustawia sam materiał.
## Sloty w modelach nazywają się jak materiały (M_Leather_*).

const DIR := "res://materials/leather/"

const LIBRARY: Array[String] = [
	"M_Leather_Worn", "M_Leather_Studded", "M_Leather_Patched", "M_Leather_DarkOiled", "M_Leather_Suede",
	"M_Leather_Quilted", "M_Leather_Cracked", "M_Leather_Woven", "M_Leather_Scarred",
]


## StandardMaterial3D (worn = false) albo ShaderMaterial z brudem (worn = true); null dla obcej nazwy.
static func get_material(mat_name: String, worn: bool = false) -> Material:
	var p := DIR + ("worn/%s_Worn.tres" % mat_name if worn else mat_name + ".tres")
	return load(p) as Material if ResourceLoader.exists(p) else null


## Kopia wariantu shaderowego z odcieniem z kolorów wierzchołków (`tint` 0..1).
## Parametr "tex_mean" to średni liniowy kolor tekstury.
static func character_material(mat_name: String, worn: bool, tint: float) -> ShaderMaterial:
	var p := DIR + ("worn/%s_Worn.tres" % mat_name if worn else "character/%s_Char.tres" % mat_name)
	var m := (load(p) as ShaderMaterial).duplicate() as ShaderMaterial
	m.set_shader_parameter("tint_amount", tint)
	return m


## Podmienia (surface override) sloty M_Leather_* pod `root`. Zwraca liczbę powierzchni.
## `tint` > 0 i `worn`: odcień z kolorów wierzchołków (jak w assets/models/enemies/*.glb).
static func apply_to(root: Node, worn: bool = false, tint: float = 0.0) -> int:
	var count := 0
	if root is MeshInstance3D and (root as MeshInstance3D).mesh != null:
		var mi := root as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src == null or not LIBRARY.has(src.resource_name):
				continue
			var m: Material = character_material(src.resource_name, true, tint) if worn else get_material(src.resource_name)
			mi.set_surface_override_material(i, m)
			count += 1
	for child in root.get_children():
		count += apply_to(child, worn, tint)
	return count
