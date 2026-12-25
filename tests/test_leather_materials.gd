extends "res://tests/test_building_materials.gd"

## Biblioteka skór: te same sprawdziany co dla budynków (mapy, POT, szwy, kolor) oraz LeatherMaterials
## na modelach przeciwników (sloty M_Leather_*). Testy budynków dziedziczone z bazy przechodzą tu drugi raz na danych skór.

const ENEMIES := "res://assets/models/enemies/%s.glb"


func _entries() -> Dictionary:
	return (JSON.parse_string(FileAccess.get_file_as_string("res://data/materials/leather_palette.json")) as Dictionary)["tiles"]


func _sheet_path() -> String:
	return "res://assets/concepts/tekstury_skory_atlas.png"


func test_fifteen_materials_have_maps() -> void:
	assert_eq(LeatherMaterials.LIBRARY.size(), 9)
	for n in LeatherMaterials.LIBRARY:
		var m := LeatherMaterials.get_material(n) as StandardMaterial3D
		assert_not_null(m, n)
		if m == null:
			continue
		assert_not_null(m.albedo_texture, n + " albedo")
		assert_true(m.normal_enabled and m.normal_texture != null, n + " normal")
		assert_not_null(m.roughness_texture, n + " roughness")
		for worn in [true, false]:
			var c := LeatherMaterials.character_material(n, worn, 0.5)
			assert_true(c.shader != null and c.get_shader_parameter("normal_tex") != null, n + " character")


func _expected_colour_checks() -> int:
	return 9


func test_apply_to_swaps_model_slots() -> void:
	for kind: StringName in [&"bandit", &"rogue", &"thug"]:
		var model: Node = (load(ENEMIES % kind) as PackedScene).instantiate()
		assert_gt(LeatherMaterials.apply_to(model), 1, "%s: sloty skóry" % kind)
		assert_gt(LeatherMaterials.apply_to(model, true, 1.0), 1, "%s: wariant z brudem" % kind)
		model.free()
