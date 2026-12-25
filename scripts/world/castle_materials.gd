class_name CastleMaterials
extends RefCounted

## Materiały zamku: sloty M_Castle_* z modeli dostają materials/castle/<slot>.tres (surface override), pozostałe
## M_* idą przez BuildingMaterials. Sloty spoza bibliotek (farm_*, Prop*) zostają takie, jak w modelu.
## Użycie po wczytaniu modelu: CastleMaterials.apply_to(model).

const DIR := "res://materials/castle/"
const PREFIX := "M_Castle_"

static var _cache: Dictionary = {}


static func get_material(slot: String) -> Material:
	if _cache.has(slot):
		return _cache[slot]
	var path := DIR + slot + ".tres"
	var m: Material = null
	if ResourceLoader.exists(path):
		m = load(path) as Material
	_cache[slot] = m
	return m


## Podmienia materiały pod `root` (razem z nim). Zwraca liczbę podmienionych powierzchni.
## `missing` zbiera nazwy slotów zamku, dla których nie ma jeszcze pliku.
static func apply_to(root: Node, missing: Dictionary = {}) -> int:
	return _castle(root, missing) + BuildingMaterials.apply_to(root)


static func _castle(node: Node, missing: Dictionary) -> int:
	var count := 0
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		for i in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(i)
			if src == null or not src.resource_name.begins_with(PREFIX):
				continue
			var m := get_material(src.resource_name)
			if m == null:
				missing[src.resource_name] = true
			else:
				mi.set_surface_override_material(i, m)
				count += 1
	for child in node.get_children():
		count += _castle(child, missing)
	return count
