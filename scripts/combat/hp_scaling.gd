class_name HpScaling
extends RefCounted

## Skalowanie HP bohatera (1–60) i przeciwnika (1–30) czytane wyłącznie z data/hp_table.json (Z1.5).
## Źródłem tabeli jest skala-hp.csv; kod nie przelicza HP ze wzoru.

const DATA_PATH := "res://data/hp_table.json"

const HERO_MIN_LEVEL: int = 1
const HERO_MAX_LEVEL: int = 60

const ENEMY_MIN_LEVEL: int = 1
const ENEMY_MAX_LEVEL: int = 30

static var _table: Dictionary = {}


static func _ensure_loaded() -> void:
	if not _table.is_empty():
		return
	var text := FileAccess.get_file_as_string(DATA_PATH)
	if text.is_empty():
		push_error("HpScaling: nie można wczytać %s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_table = parsed
	else:
		push_error("HpScaling: błędny JSON w %s" % DATA_PATH)


static func reload() -> void:
	_table.clear()
	_ensure_loaded()


## HP bohatera z tabeli data/hp_table.json (poziomy 1–60).
static func hero_max_hp(level: int) -> float:
	var lvl := clampi(level, HERO_MIN_LEVEL, HERO_MAX_LEVEL)
	_ensure_loaded()
	var levels: Dictionary = _table.get("hero", {}).get("levels", {})
	var key := str(lvl)
	if not levels.has(key):
		push_error("HpScaling: brak poziomu bohatera %s w tabeli" % key)
		return 0.0
	return float(levels[key])


## HP przeciwnika z tabeli data/hp_table.json (poziomy 1–30).
static func enemy_max_hp(level: int) -> float:
	var lvl := clampi(level, ENEMY_MIN_LEVEL, ENEMY_MAX_LEVEL)
	_ensure_loaded()
	var levels: Dictionary = _table.get("enemy", {}).get("levels", {})
	var key := str(lvl)
	if not levels.has(key):
		push_error("HpScaling: brak poziomu przeciwnika %s w tabeli" % key)
		return 0.0
	return float(levels[key])
