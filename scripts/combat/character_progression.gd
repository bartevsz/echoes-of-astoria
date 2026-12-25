class_name CharacterProgression
extends RefCounted

## Progresja postaci gracza wg dokumentów użytkownika Zdolności.md i Perki.md (22.12.2026),
## zastępuje Z1.7 (7 cech 10–100, 30 punktów przy kreacji, +10 za poziom) — decyzje użytkownika 22.12:
## - poziom postaci 1–50, za każdy awans 5 punktów nauki (razem 245),
## - 7 zdolności od 10 (start) do 70: Sprawność, Siła, Atletyka (główne) oraz Aparycja, Budowa,
##   Koncentracja, Wiara (z drzewkami perków); 1 punkt nauki = +1 poziom zdolności,
## - perki: wymagany poziom zdolności, kolejność w gałęzi, koszt w punktach nauki (data/perks.json),
## - doświadczenie za pokonanych przeciwników i zwierzęta (data/abilities.json, sekcja xp).
## Wzór obrażeń (system walki): STR = Siła, U = Sprawność przeskalowana 1–70 → 0–100 (jedna dla 1H i 2H).
## Dane: data/abilities.json, data/perks.json. Liczby bez źródła w dokumentach: TODO(blocker: B35).

signal changed
signal xp_changed(xp: float, xp_to_next: float)
signal leveled_up(new_level: int, points_gained: int)
signal perk_unlocked(perk_id: StringName)

const ABILITIES_PATH := "res://data/abilities.json"
const PERKS_PATH := "res://data/perks.json"

const ABILITY_SPRAWNOSC := &"sprawnosc"
const ABILITY_SILA := &"sila"
const ABILITY_ATLETYKA := &"atletyka"
const ABILITY_APARYCJA := &"aparycja"
const ABILITY_BUDOWA := &"budowa"
const ABILITY_KONCENTRACJA := &"koncentracja"
const ABILITY_WIARA := &"wiara"

## Zgodność ze wzorem obrażeń (CombatFormulas: STR i U).
const ATTR_STR := ABILITY_SILA
const ATTR_U := ABILITY_SPRAWNOSC

const ALL_ATTRIBUTES: Array[StringName] = [
	ABILITY_SPRAWNOSC, ABILITY_SILA, ABILITY_ATLETYKA,
	ABILITY_APARYCJA, ABILITY_BUDOWA, ABILITY_KONCENTRACJA, ABILITY_WIARA,
]
const ATTRIBUTE_COUNT: int = 7
const MIN_LEVEL: int = 1

static var _abilities_cfg: Dictionary = {}
static var _perks_cfg: Dictionary = {}
## perk_id → {ability, branch, index, def}
static var _perk_index: Dictionary = {}

var level: int = MIN_LEVEL
var xp: float = 0.0
var unspent_points: int = 0
## Punkty perków: 1 za każdy awans (Zdolności (2).md, 23.12); osobne od punktów nauki.
var perk_points: int = 0
## Łączna liczba zdobytych punktów nauki (do kontroli: 245 na poziomie 50).
var total_points_earned: int = 0

var _abilities: Dictionary = {}
var _unlocked: Dictionary = {}
## Zagregowane statystyki perków (op add/set) — przeliczane przy odblokowaniu.
var _perk_stats: Dictionary = {}


func _init() -> void:
	reset()


# --- dane ----------------------------------------------------------------------------------------

static func abilities_config() -> Dictionary:
	if _abilities_cfg.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(ABILITIES_PATH))
		_abilities_cfg = parsed if parsed is Dictionary else {}
	return _abilities_cfg


static func perks_config() -> Dictionary:
	if _perks_cfg.is_empty():
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PERKS_PATH))
		_perks_cfg = parsed if parsed is Dictionary else {}
		_perk_index.clear()
		var abil: Dictionary = _perks_cfg.get("abilities", {})
		for ab: String in abil:
			var branches: Dictionary = abil[ab]
			for br: String in branches:
				var perks: Array = (branches[br] as Dictionary).get("perks", [])
				for i in perks.size():
					var def: Dictionary = perks[i]
					_perk_index[StringName(String(def.get("id", "")))] = {
						"ability": StringName(ab), "branch": StringName(br), "index": i, "def": def,
					}
	return _perks_cfg


static func placeholder(key: String, fallback: Variant) -> Variant:
	return (abilities_config().get("placeholders", {}) as Dictionary).get(key, fallback)


static func max_character_level() -> int:
	return int(abilities_config().get("max_character_level", 50))


static func points_per_level() -> int:
	return int(abilities_config().get("points_per_level", 5))


static func perk_points_per_level() -> int:
	return int(abilities_config().get("perk_points_per_level", 1))


static func ability_start() -> int:
	return int(abilities_config().get("ability_start", 10))


static func ability_max() -> int:
	return int(abilities_config().get("ability_max", 70))


static func ability_name(ability: StringName) -> String:
	var ab: Dictionary = (abilities_config().get("abilities", {}) as Dictionary).get(String(ability), {})
	return String(ab.get("name", String(ability)))


static func ability_description(ability: StringName) -> String:
	var ab: Dictionary = (abilities_config().get("abilities", {}) as Dictionary).get(String(ability), {})
	return String(ab.get("description", ""))


static func ability_per_level(ability: StringName, key: String) -> float:
	var ab: Dictionary = (abilities_config().get("abilities", {}) as Dictionary).get(String(ability), {})
	return float((ab.get("per_level", {}) as Dictionary).get(key, 0.0))


static func perk_cost() -> int:
	return int(perks_config().get("cost_points", 1))


static func all_perk_ids() -> Array[StringName]:
	perks_config()
	var out: Array[StringName] = []
	for k: StringName in _perk_index:
		out.append(k)
	return out


static func perk_info(perk_id: StringName) -> Dictionary:
	perks_config()
	return _perk_index.get(perk_id, {})


## Gałęzie perków zdolności: {"A": {"name", "perks": [...]}, ...} (pusta dla zdolności głównych).
static func perk_branches(ability: StringName) -> Dictionary:
	return (perks_config().get("abilities", {}) as Dictionary).get(String(ability), {})


## Doświadczenie potrzebne do awansu z poziomu L na L+1 (TODO(blocker: B35): krzywa bez liczb w dokumentach).
static func xp_for_next_level(lvl: int) -> float:
	var x: Dictionary = abilities_config().get("xp", {})
	return roundf(float(x.get("next_level_base", 100.0)) * pow(float(maxi(lvl, 1)), float(x.get("next_level_exponent", 1.6))))


# --- stan ----------------------------------------------------------------------------------------

func reset() -> void:
	level = MIN_LEVEL
	xp = 0.0
	unspent_points = 0
	perk_points = 0
	total_points_earned = 0
	_abilities.clear()
	_unlocked.clear()
	_perk_stats.clear()
	for attr: StringName in ALL_ATTRIBUTES:
		_abilities[attr] = ability_start()
	changed.emit()


func has_attribute(attr: StringName) -> bool:
	return _abilities.has(attr)


func get_attribute(attr: StringName) -> int:
	return int(_abilities.get(attr, 0))


func get_all_attributes() -> Dictionary:
	return _abilities.duplicate()


## Wydaje punkty nauki na zdolność (1 punkt = +1 poziom, maksimum 70).
func allocate_attribute(attr: StringName, amount: int = 1) -> bool:
	if amount <= 0 or not has_attribute(attr) or amount > unspent_points:
		return false
	var current := int(_abilities[attr])
	if current + amount > ability_max():
		return false
	_abilities[attr] = current + amount
	unspent_points -= amount
	changed.emit()
	return true


func is_max_level() -> bool:
	return level >= max_character_level()


func xp_to_next() -> float:
	return 0.0 if is_max_level() else xp_for_next_level(level)


## Dodaje doświadczenie; nadwyżka przechodzi na kolejne poziomy (do 50). Zwraca liczbę awansów.
func add_xp(amount: float) -> int:
	if amount <= 0.0 or is_max_level():
		return 0
	xp += amount
	var gained := 0
	while not is_max_level() and xp >= xp_for_next_level(level):
		xp -= xp_for_next_level(level)
		_advance_level()
		gained += 1
	if is_max_level():
		xp = 0.0
	xp_changed.emit(xp, xp_to_next())
	if gained > 0:
		changed.emit()
	return gained


## Awans o podaną liczbę poziomów bez doświadczenia (tryb testowy / skrypty). +5 punktów nauki za poziom.
func level_up(levels: int = 1) -> bool:
	if levels <= 0 or level + levels > max_character_level():
		return false
	for _i in levels:
		_advance_level()
	xp = 0.0
	xp_changed.emit(xp, xp_to_next())
	changed.emit()
	return true


func _advance_level() -> void:
	level += 1
	var pts := points_per_level()
	unspent_points += pts
	perk_points += perk_points_per_level()
	total_points_earned += pts
	leveled_up.emit(level, pts)


## Doświadczenie za pokonanie celu: przeciwnik AI wg poziomu, zwierzę wg gatunku (TODO(blocker: B35)).
static func kill_xp(victim: Object) -> float:
	var x: Dictionary = abilities_config().get("xp", {})
	if victim == null:
		return 0.0
	if "species_id" in victim:
		var sp := String(victim.get("species_id"))
		return float((x.get("species", {}) as Dictionary).get(sp, x.get("species_default", 20.0)))
	var lvl := 1
	if "enemy_level" in victim:
		lvl = int(victim.get("enemy_level"))
	# 23.12: ta sama krzywa co awans (100·L^1.6), podzielona przez liczbę zabójstw na poziom (B38).
	var kills := maxf(float(x.get("enemy_kills_per_level", 12.0)), 1.0)
	return roundf(xp_for_next_level(maxi(lvl, 1)) / kills)


# --- umiejętność broni (wzór obrażeń) ------------------------------------------------------------

## U do wzoru B = 1 + (3·STR + 2·U)/384: Sprawność 1–70 przeskalowana liniowo na 0–100 (decyzja 22.12).
## Jedna wartość dla 1H i 2H (Sprawność zastępuje osobne U_1H i U_2H z Z1.4).
func get_weapon_skill(_category: StringName = &"") -> int:
	var map: Dictionary = ((abilities_config().get("abilities", {}) as Dictionary).get("sprawnosc", {}) as Dictionary).get("weapon_skill_u", {})
	var src: Array = map.get("from", [1, 70])
	var dst: Array = map.get("to", [0, 100])
	var s := float(get_attribute(ABILITY_SPRAWNOSC))
	var t := clampf((s - float(src[0])) / maxf(float(src[1]) - float(src[0]), 1.0), 0.0, 1.0)
	return int(round(lerpf(float(dst[0]), float(dst[1]), t)))


## Próg Siły dla ciężkiej broni (data/abilities.json heavy_weapon_strength; TODO(blocker: B35)).
static func strength_required(weapon_id: StringName) -> int:
	var req: Dictionary = abilities_config().get("heavy_weapon_strength", {})
	return int(req.get(String(weapon_id), 0))


func can_use_weapon(weapon_id: StringName) -> bool:
	return get_attribute(ABILITY_SILA) >= strength_required(weapon_id)


# --- perki ---------------------------------------------------------------------------------------

func is_perk_unlocked(perk_id: StringName) -> bool:
	return _unlocked.has(perk_id)


func unlocked_perks() -> Array[StringName]:
	var out: Array[StringName] = []
	for k: StringName in _unlocked:
		out.append(k)
	return out


## Powód, dla którego perka nie można odblokować ("" = można).
func perk_block_reason(perk_id: StringName) -> String:
	var info := perk_info(perk_id)
	if info.is_empty():
		return "nieznany perk"
	if is_perk_unlocked(perk_id):
		return "odblokowany"
	var def: Dictionary = info["def"]
	var need := int(def.get("level", 0))
	var ability: StringName = info["ability"]
	if get_attribute(ability) < need:
		return "wymaga: %s %d" % [ability_name(ability), need]
	var idx := int(info["index"])
	if idx > 0:
		var prev_def: Dictionary = ((perk_branches(ability).get(String(info["branch"]), {}) as Dictionary).get("perks", []) as Array)[idx - 1]
		if not is_perk_unlocked(StringName(String(prev_def.get("id", "")))):
			return "wymaga perka: %s" % String(prev_def.get("name", ""))
	if perk_points < perk_cost():
		return "brak punktów perków (%d)" % perk_cost()
	return ""


func can_unlock_perk(perk_id: StringName) -> bool:
	return perk_block_reason(perk_id).is_empty()


func unlock_perk(perk_id: StringName) -> bool:
	if not can_unlock_perk(perk_id):
		return false
	perk_points -= perk_cost()
	_unlocked[perk_id] = true
	_recompute_perk_stats()
	perk_unlocked.emit(perk_id)
	changed.emit()
	return true


## Statystyka z odblokowanych perków. add sumuje się; set zastępuje (wygrywa perk późniejszy w gałęzi).
func perk_stat(stat: String, fallback: float = 0.0) -> float:
	return float(_perk_stats.get(stat, fallback))


func has_perk_stat(stat: String) -> bool:
	return _perk_stats.has(stat)


func _recompute_perk_stats() -> void:
	_perk_stats.clear()
	var sets: Dictionary = {}  # stat → [order, value]
	for pid: StringName in _unlocked:
		var info := perk_info(pid)
		if info.is_empty():
			continue
		var order := int(info["index"])
		for eff: Dictionary in (info["def"] as Dictionary).get("effects", []):
			var stat := String(eff.get("stat", ""))
			var value := float(eff.get("value", 0.0))
			if String(eff.get("op", "add")) == "set":
				if not sets.has(stat) or int(sets[stat][0]) <= order:
					sets[stat] = [order, value]
			else:
				_perk_stats[stat] = float(_perk_stats.get(stat, 0.0)) + value
	for stat: String in sets:
		_perk_stats[stat] = float(sets[stat][1])


# --- efekty zdolności (pochodne dla walki, ruchu i staminy) --------------------------------------

## Mnożnik prędkości ruchu (Atletyka: +0,25% za poziom).
func move_speed_scale() -> float:
	return 1.0 + ability_per_level(ABILITY_ATLETYKA, "move_speed") * float(get_attribute(ABILITY_ATLETYKA))


## Mnożnik dystansu uniku i przewrotu (Atletyka: +1% za poziom).
func dodge_distance_scale() -> float:
	return 1.0 + ability_per_level(ABILITY_ATLETYKA, "dodge_distance") * float(get_attribute(ABILITY_ATLETYKA))


## Mnożnik czasu regeneracji kondycji (Atletyka: −0,05% za poziom; dotyczy odliczania i tempa).
func stamina_regen_time_scale() -> float:
	return maxf(0.1, 1.0 + ability_per_level(ABILITY_ATLETYKA, "stamina_regen_time") * float(get_attribute(ABILITY_ATLETYKA)))


## Mnożnik maksymalnej kondycji (Budowa C1: +15%).
func max_stamina_scale() -> float:
	return 1.0 + perk_stat("max_stamina")


## Mnożnik tempa regeneracji kondycji (Budowa C2: +20%; Atletyka skraca czas regeneracji).
func stamina_regen_rate_scale() -> float:
	return (1.0 + perk_stat("stamina_regen")) / stamina_regen_time_scale()


## Redukcja wszystkich obrażeń (Budowa: 0,7% za poziom).
func damage_reduction_all() -> float:
	return ability_per_level(ABILITY_BUDOWA, "damage_reduction") * float(get_attribute(ABILITY_BUDOWA))


## Ochrona przed obrażeniami magicznymi i żywiołów (Wiara: 0,7% za poziom).
func magic_protection() -> float:
	return ability_per_level(ABILITY_WIARA, "magic_protection") * float(get_attribute(ABILITY_WIARA))


## Mnożnik otrzymywanych obrażeń wg typu ("physical", "fire", "ice", "magic").
## last_stand_active: Budowa A3 (Niezłomność) aktywna w tej walce.
func incoming_damage_scale(damage_type: StringName, last_stand_active: bool = false) -> float:
	var red := damage_reduction_all()
	if damage_type == &"physical":
		red += perk_stat("physical_reduction")
		if last_stand_active:
			red += perk_stat("last_stand_reduction")
	else:
		red += magic_protection()
	var cap := float(placeholder("damage_reduction_cap", 0.8))
	return 1.0 - clampf(red, 0.0, cap)


## Skuteczność efektów ogłuszenia i powalenia na postaci (Budowa C3: −25%).
func cc_duration_scale() -> float:
	return clampf((1.0 - perk_stat("cc_resistance")) * debuff_duration_scale(), 0.0, 1.0)


## Czas trwania negatywnych efektów na postaci (Budowa D1: −15%).
func debuff_duration_scale() -> float:
	return clampf(1.0 - perk_stat("debuff_duration_reduction"), 0.0, 1.0)


## Skuteczność ogłuszenia, spowolnienia i osłabienia na postaci (Budowa D2: −25%).
func debuff_effect_scale() -> float:
	return clampf(1.0 - perk_stat("debuff_effect_reduction"), 0.0, 1.0)


## Szansa na całkowite uniknięcie negatywnego efektu (Budowa D3 15%, D4 „do 30%”).
func debuff_avoid_chance() -> float:
	return clampf(perk_stat("debuff_avoid_chance"), 0.0, 1.0)


## Krwawienie (Koncentracja E): {chance, pct_per_sec, sec}; pusty słownik bez perka.
func bleed_params() -> Dictionary:
	if not has_perk_stat("bleed_chance"):
		return {}
	return {"chance": perk_stat("bleed_chance"), "pct_per_sec": perk_stat("bleed_pct_per_sec"), "sec": perk_stat("bleed_sec", 30.0)}


## Koncentracja D1: przeładowanie w ruchu, podczas uniku i przewrotu.
func can_reload_while_moving() -> bool:
	return perk_stat("reload_while_moving") > 0.0


## Budowa B4: blokowanie strzał tarczą (system tarczy: B29).
func shield_blocks_projectiles() -> bool:
	return perk_stat("shield_blocks_projectiles") > 0.0


## Szansa na trafienie krytyczne (Koncentracja 0,7% za poziom + perki Precyzji).
func crit_chance() -> float:
	return clampf(ability_per_level(ABILITY_KONCENTRACJA, "crit_chance") * float(get_attribute(ABILITY_KONCENTRACJA)) + perk_stat("crit_chance"), 0.0, 1.0)


## Mnożnik obrażeń krytycznych: bazowy (TODO(blocker: B35)) × (1 + premie perków Trafień krytycznych).
func crit_multiplier(base_multiplier: float = -1.0) -> float:
	var base := base_multiplier if base_multiplier > 0.0 else float(placeholder("crit_base_multiplier", 1.5))
	return base * (1.0 + perk_stat("crit_damage"))


## Mnożnik cen u handlarzy (Aparycja: 1% korzystniejsze ceny za poziom; TODO(blocker: B35) limit).
## buying = true: cena zakupu maleje; false: cena sprzedaży rośnie.
func price_multiplier(buying: bool = true) -> float:
	var d := clampf(ability_per_level(ABILITY_APARYCJA, "price_discount") * float(get_attribute(ABILITY_APARYCJA)), 0.0, float(placeholder("price_discount_cap", 0.7)))
	return 1.0 - d if buying else 1.0 + d


## Szansa perswazji w dialogu (Aparycja A; 0 bez perka).
func persuasion_chance() -> float:
	return perk_stat("persuasion_chance")


## Premia do obrażeń towarzysza (Aparycja B1 dla płci przeciwnej, B2 dla wszystkich).
func companion_damage_bonus(opposite_sex: bool) -> float:
	return perk_stat("companion_damage_all") + (perk_stat("companion_damage_opposite_sex") if opposite_sex else 0.0)


## Szansa zastraszenia grupy przeciwników (Aparycja C; 0 bez perka).
func intimidate_chance() -> float:
	return perk_stat("intimidate_chance")


## Zakres poziomów potworów, które mogą walczyć u boku postaci (Wiara A); [0, 0] bez perka.
func tame_level_range() -> Vector2i:
	if not has_perk_stat("tame_level_max"):
		return Vector2i.ZERO
	return Vector2i(int(perk_stat("tame_level_min", 1.0)), int(perk_stat("tame_level_max")))
