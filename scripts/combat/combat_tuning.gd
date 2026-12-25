class_name CombatTuning
extends RefCounted

## Strojenie walki (24.12): tempo ciosów, bufor wejścia, okna anulowania, blok, siła uderzenia per broń.
## Wszystkie liczby w data/combat_feel.json (sekcje tempo, input, block, impact, camera); TODO(blocker: B38).
## Brak wpisu = bezpieczna wartość domyślna z wywołania, więc testy i stare dane działają bez zmian.

const PATH := "res://data/combat_feel.json"
static var _cfg: Dictionary = {}
static var _loaded: bool = false


static func load_config(force: bool = false) -> void:
	if _loaded and not force:
		return
	_loaded = true
	var text := FileAccess.get_file_as_string(PATH)
	var parsed: Variant = JSON.parse_string(text) if not text.is_empty() else null
	_cfg = parsed if parsed is Dictionary else {}


static func section(name: String) -> Dictionary:
	load_config()
	return _cfg.get(name, {}) as Dictionary


static func value(sec: String, key: String, fallback: float) -> float:
	return float(section(sec).get(key, fallback))


## Wpis broni w sekcji (tempo, impact): domyślny wpis "default" gdy brak wpisu dla danej broni.
static func weapon(sec: String, weapon_id: StringName, key: String, fallback: float) -> float:
	var s := section(sec)
	var w: Dictionary = s.get(String(weapon_id), s.get("default", {})) as Dictionary
	return float(w.get(key, fallback))
