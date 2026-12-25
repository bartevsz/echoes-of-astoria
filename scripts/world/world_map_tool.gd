@tool
class_name WorldMapTool
extends Node

## Narzędzie edytora dla scenes/world/world_map.tscn (reguły §14: żadnej pracy w _process ani przy ładowaniu sceny,
## każdy przycisk to @export bool; generatory czyszczą TYLKO własny kontener: Rivers, Las, Pola, Skaly; „farm”: Gospodarstwo).
##
## Teren rzeźbiony w Godocie (Terrain3D) jest źródłem prawdy. „regenerate_*” dopasowują obiekty do BIEŻĄCEGO terenu
## (i kasują ręczne przesunięcia we własnym kontenerze). Dopóki istnieje data/world/user_sculpt.lock,
## „reimport_heights” i „repaint_textures_from_masks” niczego nie nadpisują — NIE importuj ponownie z Blendera.
## Po rzeźbieniu w pobliżu klasztoru „place_monastery” stawia go na wysokości z planu, nie na nowej rzeźbie.

@export var reimport_heights: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("heights")
@export var regenerate_rivers: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("rivers")
@export var regenerate_forest: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("forest")
@export var regenerate_fields: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("fields")
@export var regenerate_farm: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("farm")
@export var regenerate_rocks: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("rocks")
@export var place_monastery: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("monastery")
@export var repaint_textures_from_masks: bool = false:
	set(v):
		if v and Engine.is_editor_hint() and is_inside_tree():
			_run.call_deferred("paint")
## Zabezpieczenie dla „repaint_textures_from_masks” (nadpisuje ręczne malowanie).
@export var potwierdzam_nadpisanie_malowania: bool = false
@export var terrain3d_path: NodePath = NodePath("../Terrain/Terrain3D")


func _run(what: String) -> void:
	var msg := run(what)
	print("WorldMapTool[%s]: %s" % [what, msg])
	if what == "paint":
		potwierdzam_nadpisanie_malowania = false


## Ta sama logika co przyciski (testy wywołują z force_editor). Zwraca opis wyniku.
func run(what: String, force_editor: bool = false) -> String:
	if not (Engine.is_editor_hint() or force_editor):
		return "pominięto (tylko edytor)"
	var root := get_parent() as Node3D
	var t3d := get_node_or_null(terrain3d_path) as Node3D
	if root == null or t3d == null:
		return "brak korzenia sceny albo Terrain3D"
	var data := WorldMapData.new()
	if not data.load_all():
		return "brak danych w data/world (uruchom export_world_heightmap.py)"
	match what:
		"heights":
			if WorldMapData.user_sculpt_locked():
				return "zablokowane: teren wyrzeźbiony w Godocie jest źródłem prawdy (data/world/user_sculpt.lock)"
			data.import_heights_only(t3d)
			return "wysokości zaktualizowane i zapisane w data/terrain/world — zapisz scenę (Ctrl+S)"
		"paint":
			if not potwierdzam_nadpisanie_malowania:
				return "zaznacz „potwierdzam_nadpisanie_malowania”"
			if WorldMapData.user_sculpt_locked():
				return "zablokowane: import nadpisałby wyrzeźbiony teren (data/world/user_sculpt.lock)"
			data.import_all(t3d)
			return "tekstury odmalowane z masek"
		"rivers":
			return "rzeki: %d" % WorldMapGen.generate_rivers(root, data)
		"forest":
			return str(WorldMapGen.generate_forest(root, t3d, data))
		"fields":
			return "kępy upraw: %d" % FarmGen.generate_fields(root, t3d, data)
		"farm":
			return "modele gospodarstwa: %d" % FarmGen.generate_farm(root, t3d, data)
		"rocks":
			return "głazy: %d" % WorldMapGen.generate_rocks(root, t3d, data)
		"monastery":
			var m := WorldMapGen.place_monastery(root, data)
			return "klasztor: %s" % ("ustawiony" if m != null else "BŁĄD")
	return "nieznane polecenie"
