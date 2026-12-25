class_name HpTableGenerator
extends RefCounted

## Generator data/hp_table.json bezpośrednio z pliku data/skala-hp.csv (Z1.5).
## Nie przelicza HP ze wzoru ln(L!) — przepisuje wyłącznie wartości z CSV.

const DEFAULT_CSV_PATH := "res://data/skala-hp.csv"
const DEFAULT_JSON_PATH := "res://data/hp_table.json"


static func parse_csv_text(csv_text: String) -> Dictionary:
	var hero_levels: Dictionary = {}
	var hero_steps: Dictionary = {}
	var enemy_levels: Dictionary = {}
	var enemy_steps: Dictionary = {}
	var ratios: Dictionary = {}

	var hero_min := 0
	var hero_max := 0
	var enemy_min := 0
	var enemy_max := 0

	var lines := csv_text.split("\n", false)
	for i in range(lines.size()):
		var line := lines[i].strip_edges()
		if line.is_empty():
			continue
		if i == 0 and line.begins_with("Poziom"):
			continue
		var cols := line.split(",", true)
		if cols.size() < 2:
			continue
		var lvl_str := cols[0].strip_edges()
		if not lvl_str.is_valid_int():
			continue
		var lvl := int(lvl_str)
		var key := str(lvl)

		var hero_hp_str := cols[1].strip_edges()
		if hero_hp_str.is_valid_int():
			hero_levels[key] = int(hero_hp_str)
			hero_min = lvl if hero_min == 0 else mini(hero_min, lvl)
			hero_max = maxi(hero_max, lvl)

		if cols.size() > 2 and cols[2].strip_edges().is_valid_int():
			hero_steps[key] = int(cols[2].strip_edges())

		if cols.size() > 3 and cols[3].strip_edges().is_valid_int():
			enemy_levels[key] = int(cols[3].strip_edges())
			enemy_min = lvl if enemy_min == 0 else mini(enemy_min, lvl)
			enemy_max = maxi(enemy_max, lvl)

		if cols.size() > 4 and cols[4].strip_edges().is_valid_int():
			enemy_steps[key] = int(cols[4].strip_edges())

		if cols.size() > 5 and cols[5].strip_edges().is_valid_float():
			ratios[key] = float(cols[5].strip_edges())

	return {
		"version": "2026-12-21",
		"source": "data/skala-hp.csv",
		"hero": {
			"min_level": hero_min,
			"max_level": hero_max,
			"levels": hero_levels,
			"steps": hero_steps,
		},
		"enemy": {
			"min_level": enemy_min,
			"max_level": enemy_max,
			"levels": enemy_levels,
			"steps": enemy_steps,
			"enemy_to_hero_ratio": ratios,
		},
	}


static func generate_from_csv(csv_path: String = DEFAULT_CSV_PATH, json_path: String = DEFAULT_JSON_PATH) -> Dictionary:
	var csv_text := FileAccess.get_file_as_string(csv_path)
	if csv_text.is_empty():
		push_error("HpTableGenerator: pusty lub brak pliku %s" % csv_path)
		return {}
	var data := parse_csv_text(csv_text)
	var out := FileAccess.open(json_path, FileAccess.WRITE)
	if out == null:
		push_error("HpTableGenerator: nie można zapisać %s" % json_path)
		return {}
	out.store_string(JSON.stringify(data, "  ") + "\n")
	out.close()
	return data
