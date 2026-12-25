class_name WeaponDatabase
extends RefCounted

## Dane broni wczytywane z data/weapons.json (system-walki.md sekcja 3, Z1.4).

const DATA_PATH := "res://data/weapons.json"

const DAGGER := &"dagger"
const SWORD_1H := &"sword_1h"
const SWORD_2H := &"sword_2h"
const AXE := &"axe"
## Broń dystansowa (B20 zamknięte 22.12: kusza). Parametry strzału w data/weapons.json — TODO(blocker: B25).
const CROSSBOW := &"crossbow"

const CATEGORY_1H := &"1H"
const CATEGORY_2H := &"2H"

# TODO(blocker: B10): A0 miecza 2H domyślnie 150.0 (dolna granica zbioru B_high; arkusz podaje środek 174.5).
const SWORD_2H_DEFAULT_A0: float = 150.0

static var _cache: Dictionary = {}


static func _ensure_loaded() -> void:
	if not _cache.is_empty():
		return
	var text := FileAccess.get_file_as_string(DATA_PATH)
	if text.is_empty():
		push_error("WeaponDatabase: nie można wczytać %s" % DATA_PATH)
		return
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_cache = parsed
	else:
		push_error("WeaponDatabase: błędny JSON w %s" % DATA_PATH)


static func reload() -> void:
	_cache.clear()
	_ensure_loaded()


static func has_weapon(id: StringName) -> bool:
	_ensure_loaded()
	var weapons: Dictionary = _cache.get("weapons", {})
	return weapons.has(String(id))


static func get_def(id: StringName) -> Dictionary:
	_ensure_loaded()
	var weapons: Dictionary = _cache.get("weapons", {})
	var key := String(id)
	if not weapons.has(key):
		push_error("WeaponDatabase: nieznana broń '%s'" % key)
		return {}
	return weapons[key]


static func get_default_a0(id: StringName) -> float:
	var def := get_def(id)
	if def.is_empty():
		return 0.0
	if id == SWORD_2H:
		# TODO(blocker: B10): wartość A0 miecza 2H = 150.0 (edytowalna w data/weapons.json).
		return float(def.get("a0_default", SWORD_2H_DEFAULT_A0))
	return float(def.get("a0_default", def.get("a0_mid", 0.0)))


static func get_attack_speed(id: StringName) -> float:
	var def := get_def(id)
	return float(def.get("attack_speed", 1.0))


static func get_category(id: StringName) -> StringName:
	var def := get_def(id)
	return StringName(String(def.get("category", "1H")))


## Broń dystansowa (strzał bełtem zamiast zamachu z oknem trafienia).
static func is_ranged(id: StringName) -> bool:
	if not has_weapon(id):
		return false
	return bool(get_def(id).get("ranged", false))


## Liczbowy parametr broni z data/weapons.json (np. reload_sec, bolt_speed) z wartością domyślną.
static func get_param(id: StringName, key: String, fallback: float) -> float:
	if not has_weapon(id):
		return fallback
	return float(get_def(id).get(key, fallback))


static func ids() -> Array[StringName]:
	_ensure_loaded()
	var result: Array[StringName] = []
	var weapons: Dictionary = _cache.get("weapons", {})
	for k in weapons.keys():
		result.append(StringName(k))
	return result


static func is_valid_skill(u: int) -> bool:
	return u >= 0 and u <= 100


static func validate_skill_pair(u_1h: int, u_2h: int) -> bool:
	return is_valid_skill(u_1h) and is_valid_skill(u_2h)


static func select_skill_for_weapon(id: StringName, u_1h: int, u_2h: int) -> int:
	var cat := get_category(id)
	var raw_u := u_2h if cat == CATEGORY_2H else u_1h
	return clampi(raw_u, 0, 100)


static func skill_tiers() -> Array:
	_ensure_loaded()
	return _cache.get("skill_tiers", [])
