@tool
class_name StartRegionTool
extends Node

## Narzędzie edytora dla start_region.tscn (reguły §14: żadnej pracy w _process ani przy ładowaniu sceny).
## „Przytnij teren z wyspy” NADPISUJE rzeźbę/malowanie terenu danymi wyspy — wymaga zaznaczenia potwierdzenia.
## Lokacje i POI przebudowuje węzeł WorldBake (przyciski „Generuj lokacje” / „Wyczysc lokacje”).

@export var przytnij_teren_z_wyspy: bool = false:
	set(value):
		if value and Engine.is_editor_hint() and is_inside_tree():
			_crop_deferred.call_deferred()
## Zabezpieczenie: bez zaznaczenia przycisk nic nie robi (nadpisałby Twoją rzeźbę terenu).
@export var potwierdzam_nadpisanie_terenu: bool = false
@export var terrain3d_path: NodePath = NodePath("../Terrain/Terrain3D")


func _crop_deferred() -> void:
	var ok := crop_and_import()
	print("StartRegionTool: przycięcie terenu %s" % ("OK — zapisz scenę (Ctrl+S)" if ok else "nieudane"))
	potwierdzam_nadpisanie_terenu = false


## Ta sama funkcja co przycisk. `force_editor` tylko dla testów.
func crop_and_import(force_editor: bool = false) -> bool:
	if not (Engine.is_editor_hint() or force_editor):
		return false
	if not potwierdzam_nadpisanie_terenu:
		push_warning("StartRegionTool: zaznacz „Potwierdzam nadpisanie terenu”, aby przyciąć teren z wyspy.")
		return false
	var t3d := get_node_or_null(terrain3d_path) as Node3D
	if t3d == null:
		return false
	var meta := StartRegionCrop.crop_data()
	if meta.is_empty():
		return false
	return StartRegionCrop.import_into_terrain3d(t3d)
