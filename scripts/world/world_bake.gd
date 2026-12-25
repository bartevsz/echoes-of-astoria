@tool
class_name WorldBake
extends Node3D

## Narzędzie edytora: „piecze” lokacje (miasta M-xx, zamki Z-xx, jaskinie J-xx, zamek użytkownika w Z-01)
## do węzła LokacjeZapisane w scenie świata, żeby były widoczne i edytowalne w edytorze Godot.
## Roślinność, trawa, rekwizyty i głazy nigdy nie są pieczone.
## Zasady: claude/podzial-agentow.md §14 — nic nie uruchamia się samo przy ładowaniu sceny ani w _process;
## generowanie tylko po kliknięciu przycisku (generuj_lokacje) w edytorze albo wywołaniu z testu.
##
## Użycie: zaznacz węzeł WorldBake w start_region.tscn, w Inspektorze zaznacz „Generuj lokacje”,
## poczekaj kilka–kilkanaście sekund, zapisz scenę (Ctrl+S). „Wyczysc lokacje” opróżnia kontener
## (po zapisaniu gra wraca do generowania lokacji w czasie działania).
##
## TODO(blocker: B37): po ręcznym przesunięciu lokacji teren (place z data/terrain/locations.json),
## place roślinności, NPC wiosek (VillageNpcs), wrogowie/zwierzęta (unikanie
## lokacji) i landmarki nadal czytają pozycje z locations.json — przesunięcie o więcej niż kilka metrów
## rozjedzie je z zapisanym węzłem.

const DEFAULT_MESH_DIR := "res://scenes/world/baked_start_region"

## Przycisk: zbuduj lokacje do kontenera i zapisz siatki do katalogu zasobów.
@export var generuj_lokacje: bool = false:
	set(value):
		if value and Engine.is_editor_hint() and is_inside_tree():
			_generate_deferred.call_deferred()
## Przycisk: usuń wszystkie wygenerowane lokacje z kontenera.
@export var wyczysc_lokacje: bool = false:
	set(value):
		if value and Engine.is_editor_hint() and is_inside_tree():
			_clear_deferred.call_deferred()
## Kontener zapisanych lokacji (domyślnie rodzeństwo: ../LokacjeZapisane).
@export var kontener_path: NodePath = NodePath("../LokacjeZapisane")
## Katalog zewnętrznych siatek i materiałów (.res).
@export_dir var katalog_zasobow: String = DEFAULT_MESH_DIR
## Plik meta danych terenu; puste = cała wyspa (terra_incognita_meta.json). Wycinek: data/terrain/start_region/meta.json.
@export_file("*.json") var meta_path: String = ""
## Kontener POI (opcjonalny): gdy istnieje, piecze też znaczniki punktów zainteresowania.
@export var poi_kontener_path: NodePath = NodePath("")


func _generate_deferred() -> void:
	var n := generate_locations()
	print("WorldBake: zapisano %d lokacji. Zapisz scenę (Ctrl+S)." % n)


func _clear_deferred() -> void:
	var n := clear_locations()
	print("WorldBake: usunięto %d lokacji. Zapisz scenę (Ctrl+S)." % n)


## Ta sama funkcja co przycisk. Poza edytorem nic nie robi, chyba że `force_editor` (testy).
## `owner_root` null = edytowana scena; `save_files` = czy zapisywać siatki do `katalog_zasobow`.
func generate_locations(force_editor: bool = false, owner_root: Node = null, save_files: bool = true) -> int:
	if not (Engine.is_editor_hint() or force_editor):
		return 0
	var container := get_node_or_null(kontener_path) as Node3D
	if container == null:
		push_error("WorldBake: brak kontenera %s" % String(kontener_path))
		return 0
	if owner_root == null and get_tree() != null:
		owner_root = get_tree().edited_scene_root
	if owner_root == null:
		return 0
	var data := TerrainData.new()
	var loaded := data.load_from_disk(meta_path) if not meta_path.is_empty() else data.load_from_disk()
	if not loaded:
		return 0
	var dressing := WorldDressing.new()
	var n := dressing.bake_locations(data, container, owner_root, katalog_zasobow if save_files else "")
	if not poi_kontener_path.is_empty():
		var poi_container := get_node_or_null(poi_kontener_path) as Node3D
		if poi_container != null:
			dressing.bake_pois(data, poi_container, owner_root)
	dressing.free()
	return n


func clear_locations(force_editor: bool = false) -> int:
	if not (Engine.is_editor_hint() or force_editor):
		return 0
	var container := get_node_or_null(kontener_path) as Node3D
	if container == null:
		return 0
	var n := container.get_child_count()
	for child: Node in container.get_children():
		container.remove_child(child)
		child.free()
	return n
