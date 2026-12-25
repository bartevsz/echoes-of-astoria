class_name ArmorMaterials
extends RefCounted

## Metale i zbroje z materials/armor/ (assets/textures/armor/build_armor_library.py), proceduralne.
## UV siatek w METRACH (1 UV = 1 m): skalę kafla ustawia sam materiał. Sloty w modelach nazywają się
## jak materiały (M_Metal_*). Kolor wierzchołków mnoży albedo (przetarcia, okluzja, brud).
## Rzemienie: materials/leather/M_Leather_DarkOiled.tres. Opis użycia: materials/armor/README.md.

const DIR := "res://materials/armor/"

const LIBRARY: Array[String] = [
	"M_Metal_WroughtIron", "M_Metal_BlackenedSteel", "M_Metal_WornPlate", "M_Metal_Chainmail",
	"M_Metal_TarnishedBronze", "M_Metal_Brass", "M_Metal_AgedGold",
]


static func get_material(mat_name: String) -> StandardMaterial3D:
	var p := DIR + mat_name + ".tres"
	return load(p) as StandardMaterial3D if ResourceLoader.exists(p) else null


## Podmienia (surface override) sloty M_Metal_* pod `root`. Zwraca liczbę powierzchni.
static func apply_to(root: Node) -> int:
	var count := 0
	if root is MeshInstance3D and (root as MeshInstance3D).mesh != null:
		var mi := root as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src != null and LIBRARY.has(src.resource_name):
				mi.set_surface_override_material(i, get_material(src.resource_name))
				count += 1
	for child in root.get_children():
		count += apply_to(child)
	return count
